import Foundation

extension SkiSession {
    // Route, charts and metrics must agree on which fixes can be connected.
    var legs: [[TrackPoint]] {
        var result: [[TrackPoint]] = []
        var gaps = gaps.sorted { $0.from < $1.from }[...]
        var split = true
        for point in points {
            guard point.timestamp.timeIntervalSinceReferenceDate.isFinite,
                (-90...90).contains(point.latitude), (-180...180).contains(point.longitude),
                (0...25).contains(point.horizontalAccuracyM),
                point.distanceDeltaM.isFinite, point.distanceDeltaM >= 0
            else {
                split = true
                continue
            }
            if let previous = result.last?.last {
                let seconds = point.timestamp.timeIntervalSince(previous.timestamp)
                guard seconds > 0 else {
                    split = true
                    continue
                }
                split = split || seconds > 10
            }
            while let gap = gaps.first, gap.from < point.timestamp {
                split = true
                guard let end = gap.to, end <= point.timestamp else { break }
                gaps.removeFirst()
            }
            if let gap = gaps.first, gap.from < point.timestamp { continue }
            if split || point.startsLeg { result.append([]) }
            result[result.count - 1].append(point)
            split = false
        }
        return result
    }
}

extension TrackPoint {
    var measuredChange: Double? {
        guard let altitudeDeltaM, altitudeDeltaM.isFinite, altitudeM?.isFinite == true,
            let verticalAccuracyM, (0...10).contains(verticalAccuracyM)
        else { return nil }
        return altitudeDeltaM
    }
}

struct ClassifiedLeg {
    let points: [TrackPoint]
    let sections: [(range: Range<Int>, segment: Segment)]

    init(_ points: [TrackPoint], overrides: [SegmentOverride]) {
        self.points = points
        let kinds = Self.classify(points)
        // Keep boundaries even when adjacent sections have the same effective kind.
        var edits: [Int: (end: Int, kind: SegmentKind)] = [:]
        if !overrides.isEmpty {
            let indices = Dictionary(points.enumerated().map { ($1.id, $0) }, uniquingKeysWith: min)
            for edit in overrides {
                guard let start = indices[edit.startPointID], let end = indices[edit.endPointID],
                    start < end
                else { continue }
                edits[start] = (end, edit.kind)
            }
        }
        var result: [(Range<Int>, Segment)] = []
        var start = 0
        while start < kinds.count {
            let detected = kinds[start]
            var end = start + 1
            while end < kinds.count && kinds[end] == detected && edits[end] == nil { end += 1 }
            let edit = edits[start]
            end = edit?.end ?? end
            let id = points[start].id
            result.append(
                (
                    start..<end,
                    Segment(
                        id: id, startPointID: id, endPointID: points[end].id,
                        detected: detected, effective: edit?.kind ?? detected)
                ))
            start = end
        }
        sections = result
    }

    // Labels index intervals i -> i+1. Backfill only after two matching windows.
    private static func classify(_ points: [TrackPoint]) -> [SegmentKind] {
        var labels = Array(repeating: SegmentKind.unknown, count: points.count - 1)
        var previous: (start: Int, kind: SegmentKind)?
        var left = 0
        var filled = 0
        for end in 1..<points.count {
            let now = points[end].timestamp
            while now.timeIntervalSince(points[left].timestamp) > 15 { left += 1 }
            let window = points[left...end]
            let candidate = pattern(window, fullWindow: now.timeIntervalSince(points[0].timestamp) >= 15)
            if let candidate, let previous, candidate.kind == previous.kind {
                let start = previous.start
                // Overlapping confirmations of the same pattern need only extend the tail.
                let first = filled > start && labels[filled - 1] == candidate.kind ? filled : start
                for index in first..<end { labels[index] = candidate.kind }
                filled = end
            }
            previous = candidate
        }
        var i = 0
        while i < labels.count {
            guard labels[i] == .descent else { i += 1; continue }
            let start = i
            while i < labels.count && labels[i] == .descent { i += 1 }
            if !sustainedMotion(points[start...i]) {
                for j in start..<i { labels[j] = .unknown }
            }
        }
        return labels
    }

    // Two overlapping descent windows can both contain the same isolated
    // jump. Require progress on several fixes, not just its distance delta.
    private static func sustainedMotion(_ points: ArraySlice<TrackPoint>) -> Bool {
        let start = points.first!
        let origin = Piste.Coordinate(latitude: start.latitude, longitude: start.longitude)
        var support = 0, steps = 0, accurate = 0
        var previous = SIMD2<Double>.zero
        for i in points.indices.dropFirst() {
            let a = points[i - 1], b = points[i]
            let position = PisteProfilePath.position(.init(latitude: b.latitude, longitude: b.longitude), from: origin)
            let step = position - previous
            let dt = b.timestamp.timeIntervalSince(a.timestamp)
            guard hypot(step.x, step.y) <= 55 * dt + a.horizontalAccuracyM + b.horizontalAccuracyM else {
                return false
            }
            if hypot(position.x, position.y) >= max(12, b.horizontalAccuracyM + start.horizontalAccuracyM) {
                support += 1
            }
            if b.distanceDeltaM > 0 { steps += 1 }
            if b.horizontalAccuracyM <= 12 { accurate += 1 }
            previous = position
        }
        return support >= 3 && steps >= 3 && accurate >= 2
    }

    private static func pattern(_ window: ArraySlice<TrackPoint>, fullWindow: Bool) -> (
        start: Int, kind: SegmentKind
    )? {
        let start = window.startIndex
        let end = window.endIndex - 1
        let seconds = window[end].timestamp.timeIntervalSince(window[start].timestamp)
        guard seconds >= 12 else { return nil }

        var stationary = end
        var distance = 0.0
        var up = 0.0
        var down = 0.0
        var moving = true
        var hasLowSpeed = false
        for i in window.indices.dropFirst().reversed() {
            let p = window[i]
            let valid = p.speedAccuracyMps.map { (0...3).contains($0) } == true
            if valid, let speed = p.speedMps, (0..<0.8).contains(speed) {
                // A suppressed delta or contradictory zero need not veto
                // an otherwise confirmed descent. Keep lift and pause rules.
                hasLowSpeed = true
                let a = window[i - 1]
                if !MovingTime.reliable(a, p) || !MovingTime.hasMotion(a, p) { moving = false }
                if stationary == i && p.distanceDeltaM == 0 { stationary -= 1 }
            }
            distance += p.distanceDeltaM
            if let change = p.measuredChange {
                up += max(0, change)
                down += max(0, -change)
            }
        }
        if window[end].timestamp.timeIntervalSince(window[stationary].timestamp) >= 12 {
            return (stationary, .pause)
        }
        // Use only complete measured intervals. Irregular fixes can leave up to 3 s uncovered.
        guard fullWindow, moving, distance >= seconds * 2 else { return nil }
        if down >= 6 && up == 0 { return (start, .descent) }
        if !hasLowSpeed && up >= 6 && down == 0 { return (start, .lift) }
        return nil
    }
}
