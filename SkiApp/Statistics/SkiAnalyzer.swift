import Foundation

struct SkiAnalyzer: SessionAnalyzer {
    private func legs(_ session: SkiSession) -> [ClassifiedLeg] {
        session.legs.filter { $0.count > 1 }.map { ClassifiedLeg($0, overrides: session.overrides) }
    }

    func analyze(_ session: SkiSession) -> Analysis {
        var segments: [Segment] = []
        var total = Totals()
        let legs = legs(session)
        let index = RunIndex(session: session, legs: legs)
        for leg in legs {
            segments += leg.sections.map(\.segment)
            leg.visit(index) { interval in
                total.add(interval, seconds: interval.seconds)
            }
        }
        return Analysis(segments: segments, metrics: total.metrics)
    }

    func days(_ sessions: [SkiSession]) -> [DaySummary] {
        statistics(sessions, includeDetails: false).days.map(\.summary)
    }

    func statistics(_ sessions: [SkiSession], includeDetails: Bool = true) -> SkiStatistics {
        var days: [SkiStatistics.Day.ID: Totals] = [:]
        var runs: [SkiStatistics.Day.ID: [RunIndex.Run: Totals]] = [:]
        var all = Totals()
        for session in sessions where session.endedAt != nil {
            var calendar = Calendar(identifier: .gregorian)
            let zone = TimeZone(identifier: session.timeZoneID)
            if let zone { calendar.timeZone = zone }
            var bounds: DateInterval?
            let legs = legs(session)
            let index = RunIndex(session: session, legs: legs)
            for leg in legs {
                leg.visit(index, estimateTurns: includeDetails) { interval in
                    if includeDetails { all.add(interval, seconds: interval.seconds) }
                    guard zone != nil else { return }
                    var cursor = interval.start
                    while cursor < interval.end {
                        if cursor >= (bounds?.end ?? .distantPast) {
                            bounds = calendar.dateInterval(of: .day, for: cursor)
                        }
                        guard let bounds, bounds.end > cursor else { return }
                        let key = SkiStatistics.Day.ID(start: bounds.start, zone: session.timeZoneID)
                        let limit = min(interval.end, bounds.end)
                        let seconds = limit.timeIntervalSince(cursor)
                        let first = cursor == interval.start
                        days[key, default: Totals()].add(interval, seconds: seconds, includesStart: first)
                        if includeDetails, let run = interval.run {
                            runs[key, default: [:]][run, default: Totals()].add(
                                interval, seconds: seconds, includesStart: first)
                        }
                        cursor = limit
                    }
                }
            }
        }
        let sorted = days.keys.sorted {
            $0.start == $1.start ? $0.zone < $1.zone : $0.start > $1.start
        }
        return SkiStatistics(all: all.summary, days: sorted.map { key in
            let series = (runs[key] ?? [:]).sorted { a, b in
                if a.key.start == b.key.start { return a.key.session.uuidString < b.key.session.uuidString }
                return a.key.start < b.key.start
            }
            return .init(id: key, values: days[key]!.summary, runs: series.map { $0.value.summary })
        })
    }
}

struct SkiStatistics: Equatable, Sendable {
    struct Values: Equatable, Sendable {
        let metrics: Metrics
        let partialCount: Int
        let incomplete: Bool
        let turns: Int?
        let incompleteTurns: Bool
        let incompleteHeight: Bool
        let incompletePeak: Bool
    }

    struct Day: Identifiable, Equatable, Sendable {
        struct ID: Hashable, Sendable {
            let start: Date
            let zone: String
        }
        let id: ID
        let values: Values
        let runs: [Values]
        var summary: DaySummary {
            DaySummary(dayStart: id.start, timeZoneID: id.zone, metrics: values.metrics)
        }
    }

    let all: Values
    let days: [Day]
}

private struct Interval {
    let start: Date
    let point: TrackPoint
    let kind: SegmentKind
    let moving: Bool
    let run: RunIndex.Run?
    let partial: Bool
    let turns: Int
    let incompleteTurns: Bool
    let missingHeight: Bool
    let median: Double?

    var end: Date { point.timestamp }
    var seconds: Double { end.timeIntervalSince(start) }
}

extension ClassifiedLeg {
    fileprivate func visit(_ index: RunIndex, estimateTurns: Bool = false, _ consume: (Interval) -> Void) {
        // A correction may split a descent into adjacent sections. Keep
        // their original IDs and peak windows, but assess motion together.
        var moving = IndexSet()
        var start: Int?
        for (range, segment) in sections {
            if segment.effective == .descent {
                if start == nil { start = range.lowerBound }
            } else if let first = start {
                moving.formUnion(MovingTime.intervals(in: points[first...range.lowerBound]))
                start = nil
            }
        }
        if let start { moving.formUnion(MovingTime.intervals(in: points[start...])) }
        for (range, segment) in sections {
            let run = index.runs[segment.id]
            let estimate = estimateTurns && run != nil
                ? TurnEstimator.estimate(points[range.lowerBound...range.upperBound]) : nil
            let turns = Dictionary(grouping: estimate?.indices ?? [], by: { $0 })
            let partial = run.map(index.partial.contains) ?? false
            for i in range {
                // A window centred on i belongs to the day of this interval's start.
                let descent = run != nil
                let median =
                    descent && i > range.lowerBound
                    ? GPSFilter.speedWindowMedian(points[i - 1], points[i], points[i + 1]) : nil
                consume(
                    Interval(
                        start: points[i].timestamp, point: points[i + 1], kind: segment.effective,
                        moving: moving.contains(i), run: run, partial: partial,
                        turns: turns[i]?.count ?? 0, incompleteTurns: estimate?.incomplete ?? true,
                        missingHeight: points[i + 1].altitudeM == nil
                            || (i >= 2 && points[i + 1].measuredChange == nil),
                        median: median))
            }
        }
    }
}

private struct Totals {
    var time = 0.0
    var distance = 0.0
    var movingDistance = 0.0
    var down: Double?
    var up: Double?
    var peak: Double?
    var runs = 0
    var partialCount = 0
    var incomplete = false
    var turns = 0
    var incompleteTurns = false
    var incompleteHeight = false
    var observed = Set<RunIndex.Run>()
    var confirmed = Set<RunIndex.Run>()

    mutating func add(_ interval: Interval, seconds: Double, includesStart: Bool = true) {
        let share = seconds / interval.seconds
        switch interval.kind {
        case .descent:
            guard let run = interval.run else { return }
            observed.insert(run)
            incomplete = incomplete || interval.partial
            incompleteTurns = incompleteTurns || interval.incompleteTurns
            incompleteHeight = incompleteHeight || interval.missingHeight
            let meters = interval.point.distanceDeltaM * share
            distance += meters
            if interval.moving {
                time += seconds
                movingDistance += meters
            }
            if let change = interval.point.measuredChange {
                down = (down ?? 0) + max(0, -change) * share
            }
            if includesStart {
                if interval.start == run.start {
                    runs += 1
                    if interval.partial { partialCount += 1 }
                }
                turns += interval.turns
                if let median = interval.median {
                    confirmed.insert(run)
                    peak = max(peak ?? median, median)
                }
            }
        case .lift:
            if let change = interval.point.measuredChange {
                up = (up ?? 0) + max(0, change) * share
            }
        case .pause, .unknown: break
        }
    }

    var summary: SkiStatistics.Values {
        let missing = incompleteTurns || incomplete
        return .init(metrics: metrics, partialCount: partialCount, incomplete: incomplete,
                     turns: observed.isEmpty || (missing && turns == 0) ? nil : turns,
                     incompleteTurns: missing, incompleteHeight: incompleteHeight || incomplete,
                     incompletePeak: incomplete || observed != confirmed)
    }

    var metrics: Metrics {
        Metrics(
            rideSeconds: time, distanceM: distance, descentM: down, ascentM: up,
            averageMps: time > 0 && movingDistance > 0 ? movingDistance / time : nil,
            confirmedMaxMps: peak, runCount: runs)
    }
}
