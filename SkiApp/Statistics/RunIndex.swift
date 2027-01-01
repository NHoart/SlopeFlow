import Foundation

/// A run is a counting boundary only. Timing, peaks, turns and the route
/// still operate on the original, disjoint measured sections.
struct RunIndex {
    struct Run: Hashable {
        let session: UUID
        let start: Date
    }

    private(set) var runs: [UUID: Run] = [:]
    private(set) var partial = Set<Run>()

    init(session: SkiSession, legs: [ClassifiedLeg]) {
        var current: Run?
        var interrupted = false
        for (number, leg) in legs.enumerated() {
            let fixes = leg.points
            if number > 0 {
                if let current { partial.insert(current) }
                interrupted = true
            }
            for (range, segment) in leg.sections {
                let section = fixes[range.lowerBound...range.upperBound]
                switch segment.effective {
                case .lift:
                    if Self.verifiedLift(section, detected: segment.detected == .lift) {
                        current = nil
                        interrupted = false
                    } else {
                        interrupted = true
                    }
                case .unknown:
                    if section.dropFirst().contains(where: { $0.distanceDeltaM > 0 }) {
                        interrupted = true
                        if let current { partial.insert(current) }
                    }
                case .pause: break
                case .descent:
                    // An edit can label even a stationary section as downhill.
                    guard section.indices.dropFirst().contains(where: {
                        MovingTime.hasMotion(fixes[$0 - 1], fixes[$0])
                    }) else { continue }
                    let run = current ?? Run(session: session.id, start: fixes[range.lowerBound].timestamp)
                    runs[segment.id] = run
                    current = run
                    if interrupted || range.contains(where: { !MovingTime.reliable(fixes[$0], fixes[$0 + 1]) }) {
                        partial.insert(run)
                    }
                    interrupted = false
                }
            }
        }
        // Also cover an open gap or a single isolated fix at either end.
        if let first = legs.first?.points.first, let last = legs.last?.points.last {
            if session.points.first?.id != first.id || session.gaps.contains(where: { $0.from < first.timestamp }) {
                if let run = runs.values.min(by: { $0.start < $1.start }) { partial.insert(run) }
            }
            if let current, session.points.last?.id != last.id || session.gaps.contains(where: { $0.from >= last.timestamp }) {
                partial.insert(current)
            }
        }
    }

    static func verifiedLift(_ points: ArraySlice<TrackPoint>, detected: Bool) -> Bool {
        var gain = 0.0, loss = 0.0, meters = 0.0
        for p in points.dropFirst() {
            let change = p.measuredChange ?? 0
            gain += max(0, change)
            loss += max(0, -change)
            meters += p.distanceDeltaM
        }
        // Automatic lifts already passed the two-window test. For a manual
        // edit require independent ascent evidence as in the piste profile.
        return loss <= 3 && (detected ? gain >= 6 && meters >= 24 : gain >= 10 && meters >= 40)
    }
}
