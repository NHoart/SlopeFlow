import Foundation

/// A read-only snapshot. Each trace represents one ride. Its original points
/// are ordered for comparison only. Renderers must respect the marked breaks.
struct PisteProfile: Equatable, Sendable {
    struct Trace: Identifiable, Equatable, Sendable {
        struct ID: Hashable, Sendable {
            let sessionID: UUID
            let startPointID: UUID
            let endPointID: UUID
        }
        let id: ID
        let segmentIDs: [UUID]
        let points: [TrackPoint]
        let seconds: Double
        let distanceM: Double
        let descentM: Double?
        let turns: Int?
        var partialTurns: Int? = nil
        var evidence: Evidence?

        struct Evidence: Equatable, Sendable {
            // Indices of fixes which cannot be connected to their predecessor.
            let breaks: IndexSet
            let timeCoverage: Double
            let weight: Double
            let hasMetrics: Bool
            let complete: Bool
        }
        var isPartial: Bool { evidence?.complete == false }
        var weight: Double { evidence?.weight ?? 1 }
        var hasMetrics: Bool { evidence?.hasMetrics ?? true }
    }

    enum Exclusion: Error, CaseIterable {
        case noGPS, gaps, noDescent, multiple, incomplete, quality, route, duration
    }

    let pisteID: UUID
    let traces: [Trace]
    let excluded: [UUID: Exclusion]
    let uncertainBounds: Bool
    // Not samples for statistics, route selection or width estimates. A
    // shorter assigned descent can still witness a local interruption.
    var surfaceCandidates: [Trace] = []

    var complete: [Trace] { traces.filter { !$0.isPartial } }
    var partial: [Trace] { traces.filter(\.isPartial) }
    var isProvisional: Bool { complete.count < 2 || uncertainBounds }
    var includedSessionCount: Int { Set(traces.map(\.id.sessionID)).count }
    var sessionCount: Int { includedSessionCount + excluded.count }

    // Never mix totals with lower bounds. Partial observations can still
    // contribute to the map when a complete sample supplies the statistics.
    var samples: [Trace] { complete.isEmpty ? partial.filter(\.hasMetrics) : complete }
    var medianSeconds: Double? { weightedMedian(\.seconds) }
    var medianDistanceM: Double? { weightedMedian(\.distanceM) }
    var medianDescentM: Double? { Self.median(complete.compactMap(\.descentM)) }
    var medianTurns: Double? { Self.median(complete.compactMap(\.turns).map(Double.init)) }

    private func weightedMedian(_ key: KeyPath<Trace, Double>) -> Double? {
        let sorted = samples.sorted { $0[keyPath: key] < $1[keyPath: key] }
        let half = sorted.reduce(0) { $0 + $1.weight } / 2
        var total = 0.0
        for (i, sample) in sorted.enumerated() {
            total += sample.weight
            if abs(total - half) < 1e-9, i + 1 < sorted.count {
                return (sample[keyPath: key] + sorted[i + 1][keyPath: key]) / 2
            }
            if total > half { return sample[keyPath: key] }
        }
        return nil
    }

    var averageMps: Double? {
        let seconds = samples.reduce(0) { $0 + $1.seconds * $1.weight }
        guard seconds > 0 else { return nil }
        return samples.reduce(0) { $0 + $1.distanceM * $1.weight } / seconds
    }

    private static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? sorted[mid - 1] / 2 + sorted[mid] / 2 : sorted[mid]
    }

    private struct Candidate {
        let trace: Trace
        let path: PisteProfilePath
        let isSource: Bool

        var hasMissingPath: Bool {
            trace.isPartial && trace.evidence?.breaks.isEmpty == false
        }

        func matches(_ other: Candidate) -> Bool {
            guard path.matches(other.path) else { return false }
            if trace.isPartial || other.trace.isPartial { return true }
            // Different carving lines can have different lengths. Reject
            // inconsistent reported distances relative to their own lines.
            let a = trace.distanceM / path.length
            let b = other.trace.distanceM / other.path.length
            return max(a, b) <= 1.2 * min(a, b)
        }
    }

    static func calculate(
        for piste: Piste, sessions: [SkiSession], analyzer: any SessionAnalyzer
    ) -> Self {
        var excluded: [UUID: Exclusion] = [:]
        var candidates: [Candidate] = []
        var interrupted: [Trace] = []
        var descents: [UUID: [Segment]] = [:]
        let reference = piste.referenceRoute.first ?? []
        let origin = reference.first ?? Piste.Coordinate(latitude: 0, longitude: 0)
        var seen = Set<UUID>()
        for session in sessions where session.endedAt != nil && session.pisteID == piste.id {
            guard seen.insert(session.id).inserted else { continue }
            let analysis = analyzer.analyze(session)
            descents[session.id] = analysis.segments.filter { $0.effective == .descent }
            do throws(Exclusion) {
                let traces = try assignedTraces(session, analysis: analysis)
                // Compare the entire coordinate sequence only to identify
                // the source. Its actual descent supplies the comparison path.
                let source = session.legs.elementsEqual(piste.referenceRoute) { leg, route in
                    leg.elementsEqual(route) { $0.latitude == $1.latitude && $0.longitude == $1.longitude }
                }
                var runs: [Candidate] = []
                for trace in traces {
                    let path = PisteProfilePath(trace: trace, from: origin)
                    guard path.hasEnoughMovement(maxStep: trace.isPartial ? 120 : 50),
                          trace.isPartial || (path.length >= trace.distanceM * 0.8 && path.length <= trace.distanceM * 1.35)
                    else { throw Exclusion.quality }
                    let run = Candidate(trace: trace, path: path, isSource: source)
                    // Never let a mixed reference select an arbitrary branch.
                    guard runs.allSatisfy({ run.matches($0) }) else { throw Exclusion.multiple }
                    runs.append(run)
                }
                candidates += runs
            } catch {
                if error == .gaps, let trace = interruptedTrace(session, analysis: analysis, piste: piste) {
                    interrupted.append(trace)
                } else {
                    excluded[session.id] = error
                }
            }
        }

        // Stable priority, including when a replay has identical coordinates.
        candidates.sort {
            if $0.isSource != $1.isSource { return $0.isSource }
            if $0.trace.weight != $1.trace.weight { return $0.trace.weight > $1.trace.weight }
            if $0.path.length != $1.path.length { return $0.path.length > $1.path.length }
            if $0.trace.id.sessionID != $1.trace.id.sessionID {
                return $0.trace.id.sessionID.uuidString < $1.trace.id.sessionID.uuidString
            }
            return $0.trace.id.startPointID.uuidString < $1.trace.id.startPointID.uuidString
        }
        let catalog = PisteProfilePath(reference.map { PisteProfilePath.position($0, from: origin) })
        let hasSource = candidates.first?.isSource == true
        var closeToSource = Set<Trace.ID>()
        var accepted: [Candidate] = []
        for candidate in candidates {
            // Missing stations on one line can veto a different turn on
            // another. Only waive that secondary comparison when BOTH runs
            // independently follow the same fixed source in a tighter corridor.
            // Never propagate trust via a previously admitted alternative.
            if let source = accepted.first, source.isSource, source.trace.hasMetrics,
               (source.trace.evidence?.timeCoverage ?? 1) >= 0.75,
               candidate.trace.hasMetrics, !candidate.isSource,
               candidate.path.matches(source.path, closeToSource: true) {
                closeToSource.insert(candidate.trace.id)
            }
            guard hasSource || (piste.referenceRoute.count == 1 && candidate.path.matchingSpan(in: catalog) != nil),
                accepted.allSatisfy({ other in
                    if (candidate.hasMissingPath || other.hasMissingPath),
                       closeToSource.contains(candidate.trace.id), closeToSource.contains(other.trace.id) {
                        return true
                    }
                    return candidate.matches(other)
                })
            else {
                excluded[candidate.trace.id.sessionID] = .route
                continue
            }
            accepted.append(candidate)
        }
        var traces = accepted.map(\.trace) + interrupted.sorted {
            $0.id.sessionID.uuidString < $1.id.sessionID.uuidString
        }
        let full = traces.filter { !$0.isPartial }
        if full.count >= 3, let typical = median(full.map(\.seconds)) {
            traces.removeAll {
                guard !$0.isPartial else { return false }
                guard $0.seconds < typical / 2.5 || $0.seconds > typical * 2.5 else { return false }
                excluded[$0.id.sessionID] = .duration
                return true
            }
        }
        // A rejected sibling does not make an included recording an exclusion.
        for trace in traces { excluded[trace.id.sessionID] = nil }
        let uncertain = !hasSource && accepted.contains { !$0.path.matches(catalog) }
        var result = Self(pisteID: piste.id, traces: traces, excluded: excluded, uncertainBounds: uncertain)
        guard !traces.isEmpty, !excluded.isEmpty else { return result }
        for session in sessions where session.pisteID == piste.id && session.endedAt != nil && excluded[session.id] != nil {
            guard let segments = descents.removeValue(forKey: session.id) else { continue }
            // Use the same leg boundaries as the route, including explicit
            // gaps without a startsLeg flag. Never borrow an approach or lift.
            for leg in session.legs {
                for segment in segments {
                    guard let a = leg.firstIndex(where: { $0.id == segment.startPointID }),
                          let b = leg.firstIndex(where: { $0.id == segment.endPointID }),
                          b - a >= 5 else { continue }
                    let id = Trace.ID(sessionID: session.id, startPointID: leg[a].id, endPointID: leg[b].id)
                    result.surfaceCandidates.append(Trace(id: id, segmentIDs: [segment.id], points: Array(leg[a...b]),
                        seconds: leg[b].timestamp.timeIntervalSince(leg[a].timestamp),
                        distanceM: leg[(a + 1)...b].reduce(0) { $0 + $1.distanceDeltaM }, descentM: nil, turns: nil))
                }
            }
        }
        result.surfaceCandidates.sort { $0.id.startPointID.uuidString < $1.id.startPointID.uuidString }
        return result
    }

    // Strict contract shared with PisteRecognition. Recovery is deliberately
    // confined to calculate(), after the completed ride's assignment check.
    static func extract(_ session: SkiSession, analysis: Analysis) throws(Exclusion) -> Trace {
        guard !session.points.isEmpty else { throw .noGPS }
        guard let report = TurnEstimator.report(for: session, analysis: analysis), !report.hasBreaks
        else { throw .gaps }
        let groups = report.continuousDescents
        guard let group = groups.first, let first = group.first, let last = group.last else { throw .noDescent }
        guard groups.count == 1 else { throw .multiple }
        guard group.allSatisfy({ $0.interval != nil }),
            let start = session.points.firstIndex(where: { $0.id == first.segment.startPointID }),
            let end = session.points.firstIndex(where: { $0.id == last.segment.endPointID }),
            start < end
        else { throw .incomplete }

        let points = session.points[start...end]
        let metrics = analysis.metrics
        guard zip(points, points.dropFirst()).allSatisfy({ MovingTime.reliable($0, $1) })
        else { throw .quality }
        // Verify the analyzer against the exact same measured intervals.
        // A corrected continuous descent can contain confirmed stops.
        let moving = MovingTime.intervals(in: points)
        let seconds = moving.reduce(0.0) {
            $0 + points[$1 + 1].timestamp.timeIntervalSince(points[$1].timestamp)
        }
        guard seconds >= 16, metrics.distanceM >= 100, (2...55).contains(metrics.distanceM / seconds),
            abs(metrics.rideSeconds - seconds) < 0.001
        else { throw .incomplete }

        // A substantial unclassified approach or exit can be a missing
        // part of this run. A classified lift is allowed outside the run.
        var uncovered = 0.0
        var index = 0
        for segment in analysis.segments {
            while index < session.points.count - 1 && session.points[index].id != segment.endPointID {
                index += 1
                if segment.effective == .unknown || segment.effective == .pause {
                    uncovered += session.points[index].distanceDeltaM
                }
            }
        }
        guard uncovered <= min(40, 0.1 * metrics.distanceM) else { throw .incomplete }
        var stationary = 0.0
        var gain = 0.0
        for (a, b) in zip(points, points.dropFirst()) {
            let elapsed = b.timestamp.timeIntervalSince(a.timestamp)
            stationary = b.distanceDeltaM == 0 ? stationary + elapsed : 0
            gain += max(0, b.measuredChange ?? 0)
            guard stationary < 12, gain <= 10 else { throw .incomplete }
        }
        // GPSFilter needs three valid fixes to establish a height anchor.
        // Never present a fragmentary descent sum as a whole-run value.
        let hasHeights = points.allSatisfy {
            $0.altitudeM?.isFinite == true && $0.verticalAccuracyM.map { (0...10).contains($0) } == true
        } && points.dropFirst(3).allSatisfy { $0.measuredChange != nil }
        return Trace(
            id: .init(sessionID: session.id, startPointID: first.segment.startPointID,
                      endPointID: last.segment.endPointID),
            segmentIDs: group.map(\.id), points: Array(points), seconds: seconds,
            distanceM: metrics.distanceM, descentM: hasHeights ? metrics.descentM : nil,
            turns: report.total, partialTurns: report.partialCount)
    }
}
