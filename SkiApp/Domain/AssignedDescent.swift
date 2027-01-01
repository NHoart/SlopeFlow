import Foundation
import simd

extension PisteProfile {
    /// Only for sessions already belonging to this piste. Keep the strict
    /// extractor as the fast path and as the sole input to auto-recognition.
    static func assignedTraces(_ session: SkiSession, analysis: Analysis) throws(Exclusion) -> [Trace] {
        do {
            return [try extract(session, analysis: analysis)]
        } catch {
            guard session.pisteID != nil, error != .noGPS, error != .noDescent,
                  let report = TurnEstimator.report(for: session, analysis: analysis),
                  let first = report.descents.first, let last = report.descents.last,
                  report.descents.allSatisfy({ $0.interval != nil })
            else { throw error }

            let legs = session.legs
            var locations: [UUID: (leg: Int, index: Int)] = [:]
            for (leg, points) in legs.enumerated() {
                for (i, point) in points.enumerated() {
                    guard locations[point.id] == nil else { throw .gaps }
                    locations[point.id] = (leg, i)
                }
            }
            guard let start = locations[first.segment.startPointID], let end = locations[last.segment.endPointID],
                  locations.count == session.points.count,
                  session.gaps.allSatisfy({ gap in
                      if let to = gap.to { return to >= gap.from }
                      return gap.from >= legs[end.leg][end.index].timestamp
                  })
            else { throw .gaps }

            // Only ignore breaks beyond the run if the separated fixes
            // stay near the boundary. A missing approach/exit is ambiguous.
            for i in legs.indices where i < start.leg || i > end.leg {
                let boundary = i < start.leg ? legs[start.leg][start.index] : legs[end.leg][end.index]
                guard legs[i].allSatisfy({ offset(boundary, $0) <= 35 }) else { throw .gaps }
            }

            var outside = 0.0
            var previousDescent: UUID?
            var afterLift = Set<UUID>()
            var lift = false
            for segment in analysis.segments {
                if segment.effective == .descent {
                    if lift { afterLift.insert(segment.id) }
                    previousDescent = segment.id
                    lift = false
                    continue
                }
                guard let a = locations[segment.startPointID], let b = locations[segment.endPointID],
                      a.leg == b.leg, a.index < b.index else { throw .incomplete }
                let section = legs[a.leg][a.index...b.index]
                let meters = section.dropFirst().reduce(0) { $0 + $1.distanceDeltaM }
                let gain = section.dropFirst().reduce(0) { $0 + max(0, $1.measuredChange ?? 0) }
                let loss = section.dropFirst().reduce(0) { $0 + max(0, -($1.measuredChange ?? 0)) }
                if let previousDescent, previousDescent != last.id {
                    if segment.effective == .lift {
                        // A lift edit in the middle of a downhill stretch
                        // cannot turn its two fragments into separate runs.
                        guard gain >= 10, loss <= 3, meters >= 40 else { throw .multiple }
                        lift = true
                    } else {
                        guard meters == 0, section.allSatisfy({ offset(section.first!, $0) <= 5 })
                        else { throw .multiple }
                    }
                } else if segment.effective != .lift {
                    let elapsed = section.last!.timestamp.timeIntervalSince(section.first!.timestamp)
                    let returnUphill = previousDescent == last.id && segment.effective == .unknown && gain >= 10
                        && loss <= 3 && meters <= 2 * elapsed
                    if !returnUphill { outside += meters }
                }
            }
            guard outside <= min(40, 0.1 * analysis.metrics.distanceM) else { throw .incomplete }

            var traces: [Trace] = []
            var run = MeasuredRun()
            var previousLeg: Int?
            for group in report.continuousDescents {
                guard let a = locations[group.first!.segment.startPointID],
                      let b = locations[group.last!.segment.endPointID],
                      a.leg == b.leg, a.index < b.index else { throw .incomplete }
                let section = legs[a.leg][a.index...b.index]
                if afterLift.contains(group[0].id) {
                    traces.append(try run.trace(session: session, original: error))
                    run = MeasuredRun()
                }
                if let previous = run.points.last, let previousLeg {
                    let next = section.first!
                    let elapsed = next.timestamp.timeIntervalSince(previous.timestamp)
                    guard elapsed > 0 else { throw .gaps }
                    if previousLeg == a.leg {
                        guard offset(previous, next) <= 5 else { throw .multiple }
                    } else {
                        guard a.leg == previousLeg + 1, elapsed <= 15, offset(previous, next) <= 120,
                              offset(previous, next) <= 55 * elapsed + 12 else { throw .gaps }
                        run.hasLegBreak = true
                        run.missingSeconds += elapsed
                        run.gapSeconds += elapsed
                    }
                    run.breaks.insert(run.points.count)
                }
                try run.append(section)
                run.descents += group
                previousLeg = a.leg
            }
            traces.append(try run.trace(session: session, original: error))
            guard traces.reduce(0, { $0 + $1.seconds }) <= analysis.metrics.rideSeconds + 0.001
            else { throw error }
            return traces
        }
    }

    // A manually assigned recording can prove a run without proving a
    // typical length or time. Evaluate each fragment independently. Never
    // use this fallback to recognize, extend or select a reference route.
    static func interruptedTrace(_ session: SkiSession, analysis: Analysis, piste: Piste) -> Trace? {
        let legs = session.legs
        guard session.automaticPiste != true, session.pisteID == piste.id,
              analysis.metrics.runCount == 1, legs.count > 1,
              legs.reduce(0, { $0 + $1.count }) == session.points.count,
              Set(session.points.map(\.id)).count == session.points.count,
              !session.gaps.contains(where: { ($0.to ?? .distantFuture) < $0.from }),
              let report = TurnEstimator.report(for: session, analysis: analysis),
              let first = report.descents.first, let last = report.descents.last,
              let start = first.interval?.start, let end = last.interval?.end,
              let origin = piste.referenceRoute.first?.first
        else { return nil }

        let source = legs.elementsEqual(piste.referenceRoute) { leg, route in
            leg.elementsEqual(route) { $0.latitude == $1.latitude && $0.longitude == $1.longitude }
        }
        let reference = PisteProfilePath(piste.referenceRoute.first!.map {
            PisteProfilePath.position($0, from: origin)
        })
        var parts = [[TrackPoint]]()
        var breaks = IndexSet()
        var count = 0
        var distance = 0.0, seconds = 0.0
        var previousLeg: Int?
        var cursor = 0
        for group in report.continuousDescents {
            guard let a = group.first?.segment.startPointID, let b = group.last?.segment.endPointID,
                  let leg = legs.firstIndex(where: { $0.contains { $0.id == a } }),
                  let i = legs[leg].firstIndex(where: { $0.id == a }),
                  let j = legs[leg].firstIndex(where: { $0.id == b }), i < j,
                  previousLeg != leg else { return nil }
            let fixes = legs[leg][i...j]
            let duration = fixes.last!.timestamp.timeIntervalSince(fixes.first!.timestamp)
            let meters = fixes.dropFirst().reduce(0) { $0 + $1.distanceDeltaM }
            let loss = fixes.dropFirst().reduce(0) { $0 - ($1.measuredChange ?? 0) }
            let line = fixes.map { PisteProfilePath.position(
                .init(latitude: $0.latitude, longitude: $0.longitude), from: origin) }
            let path = PisteProfilePath(line)
            let accurate = fixes.filter { $0.horizontalAccuracyM <= 12 }.count
            let supported = fixes.indices.dropFirst().dropFirst().filter {
                (GPSFilter.speedWindowMedian(fixes[$0 - 2], fixes[$0 - 1], fixes[$0]) ?? 0) >= 2
            }.count
            guard duration >= 15, meters >= 60, loss >= 6, (2...55).contains(meters / duration),
                  offset(fixes.first!, fixes.last!) >= 40, (0.8...1.35).contains(path.length / meters),
                  accurate >= 3, accurate * 2 >= fixes.count || supported >= 5,
                  source || (piste.referenceRoute.count == 1 && path.followsPart(of: reference, cursor: &cursor))
            else { return nil }
            // Only high-quality uninterrupted intervals can supply a sample.
            let moving = MovingTime.intervals(in: fixes)
            if !parts.isEmpty { breaks.insert(count) }
            for k in fixes.indices.dropFirst() {
                let x = fixes[k - 1], y = fixes[k]
                let step = offset(x, y)
                let dt = y.timestamp.timeIntervalSince(x.timestamp)
                guard step <= 55 * dt + x.horizontalAccuracyM + y.horizontalAccuracyM else { return nil }
                if dt > 4 || step > 50 || max(x.horizontalAccuracyM, y.horizontalAccuracyM) > 20 {
                    breaks.insert(count + k - i)
                }
                if moving.contains(k - 1) {
                    seconds += dt
                    distance += y.distanceDeltaM
                }
            }
            parts.append(Array(fixes))
            previousLeg = leg
            count += fixes.count
        }
        guard parts.count > 1 || !session.gaps.isEmpty,
              analysis.metrics.distanceM >= 100, seconds <= analysis.metrics.rideSeconds + 0.001
        else { return nil }
        let coverage = seconds / max(1, end.timeIntervalSince(start))
        let metrics = seconds >= 16 && distance >= 100 && (2...55).contains(distance / seconds)
            && parts.joined().allSatisfy { $0.horizontalAccuracyM <= 12 }
        return Trace(
            id: .init(sessionID: session.id, startPointID: first.segment.startPointID,
                      endPointID: last.segment.endPointID),
            segmentIDs: report.descents.map(\.id), points: parts.flatMap { $0 },
            seconds: seconds, distanceM: distance, descentM: nil,
            turns: nil, partialTurns: report.partialCount,
            evidence: .init(breaks: breaks, timeCoverage: coverage, weight: coverage,
                            hasMetrics: metrics, complete: false))
    }

    private static func offset(_ a: TrackPoint, _ b: TrackPoint) -> Double {
        simd_length(PisteProfilePath.position(.init(latitude: b.latitude, longitude: b.longitude),
                                               from: .init(latitude: a.latitude, longitude: a.longitude)))
    }

    private struct MeasuredRun {
        var descents: [TurnReport.Descent] = []
        var points: [TrackPoint] = []
        var loss = 0.0
        var totalDistance = 0.0
        var hasLegBreak = false
        var longestBreak = 0.0
        var breaks = IndexSet()
        var missingSeconds = 0.0
        var gapSeconds = 0.0
        var seconds = 0.0
        var distance = 0.0
        var measuredPath = 0.0
        var recorded = 0.0
        var supported = 0.0
        var quality = 0.0
        var gain = 0.0

        mutating func append(_ fixes: ArraySlice<TrackPoint>) throws(Exclusion) {
            let moving = MovingTime.intervals(in: fixes)
            var waiting = 0.0
            var pendingBatch = false
            for i in fixes.indices.dropFirst() {
                let a = fixes[i - 1], b = fixes[i]
                let step = offset(a, b)
                let dt = b.timestamp.timeIntervalSince(a.timestamp)
                let accuracy = max(a.horizontalAccuracyM, b.horizontalAccuracyM)
                totalDistance += b.distanceDeltaM
                loss += max(0, -(b.measuredChange ?? 0))
                gain += max(0, b.measuredChange ?? 0)
                guard gain <= 10 else { throw .incomplete }
                let continuous = dt <= 4 && step <= 50 && !b.startsLeg
                let reliable = continuous && MovingTime.reliable(a, b)
                // A long confirmed rest within a corrected descent must
                // neither dilute its speed nor boost its GPS coverage.
                if reliable && !moving.contains(i - 1) {
                    waiting = 0
                    continue
                }
                if !continuous || accuracy > 20 {
                    guard dt <= 15, step <= 120 else { throw .gaps }
                    longestBreak = max(longestBreak, dt)
                    gapSeconds += dt
                    breaks.insert(points.count + i - fixes.startIndex)
                } else {
                    measuredPath += step
                    recorded += b.distanceDeltaM
                    supported += dt
                    // A moderately uncertain fix can support the course, but
                    // never earns the same vote as two accurate endpoints.
                    let meanAccuracy = (a.horizontalAccuracyM + b.horizontalAccuracyM) / 2
                    quality += dt * min(1, 8 / max(1, meanAccuracy))
                }
                if !reliable {
                    missingSeconds += dt
                    pendingBatch = b.distanceDeltaM == 0
                    waiting = 0
                    continue
                }
                waiting = b.distanceDeltaM == 0 ? waiting + dt : 0
                guard waiting < 12 else { throw .incomplete }
                // A zero delta can defer several fixes into the next positive
                // distance. Drop that batch if its anchor predates the hole.
                if pendingBatch {
                    missingSeconds += dt
                    pendingBatch = b.distanceDeltaM == 0
                } else {
                    seconds += dt
                    distance += b.distanceDeltaM
                }
            }
            points.append(contentsOf: fixes)
        }

        func trace(session: SkiSession, original: Exclusion) throws(Exclusion) -> Trace {
            let duration = seconds + missingSeconds
            let coverage = seconds / max(1, duration)
            let accurate = points.filter { $0.horizontalAccuracyM <= 12 }.count
            // Short, independently confirmed descents can lose a large
            // fraction to just one sparse fix. Require real vertical loss,
            // a majority of good fixes and measured motion on this run.
            // Never extend this allowance to a break between GPS legs.
            let short = (20...45).contains(duration) && missingSeconds > 0
                && longestBreak <= 7.5 && loss - gain >= 15 && totalDistance >= 150
                && accurate * 2 > points.count && supported >= 12
                && seconds >= 10 && distance >= 60 && coverage >= 0.35
                && !hasLegBreak
            let support = supported + gapSeconds
            guard gapSeconds <= (short ? 0.45 : 0.15) * support,
                  short || supported >= 16, recorded >= (short ? 60 : 100),
                  measuredPath >= recorded * 0.8, measuredPath <= recorded * 1.35,
                  (2...55).contains(recorded / supported), accurate * 5 >= points.count * 2,
                  quality >= 0.55 * supported
            else { throw original }
            let metrics = (short || (seconds >= 16 && distance >= 100 && coverage >= 0.5))
                && (2...55).contains(distance / seconds)
            guard missingSeconds > 0 || metrics else { throw original }
            let complete = missingSeconds == 0 && metrics && abs(distance - totalDistance) < 0.001
            let heights = complete && points.allSatisfy {
                $0.altitudeM?.isFinite == true && $0.verticalAccuracyM.map { (0...10).contains($0) } == true
            } && points.dropFirst(3).allSatisfy { $0.measuredChange != nil }
            let report = TurnReport(descents: descents, hasBreaks: !complete)
            return Trace(
                id: .init(sessionID: session.id, startPointID: points.first!.id, endPointID: points.last!.id),
                segmentIDs: descents.map(\.id), points: points, seconds: seconds,
                distanceM: distance, descentM: heights ? loss : nil,
                turns: report.total, partialTurns: report.partialCount,
                evidence: .init(breaks: breaks, timeCoverage: coverage,
                                weight: complete ? 1 : quality / supported * coverage,
                                hasMetrics: metrics, complete: complete))
        }
    }
}
