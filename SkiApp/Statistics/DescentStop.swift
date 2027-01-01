import Foundation

/// A display annotation on a measured fix, independent of the ride metrics.
struct DescentStop: Equatable {
    let leg: Int
    let point: Int
    let seconds: TimeInterval

    static func detect(in legs: [[TrackPoint]], segments: [Segment], overrides: [SegmentOverride]) -> [Self] {
        let sections = Dictionary(segments.map { ($0.startPointID, $0) }, uniquingKeysWith: { first, _ in first })
        let excluded = Set(overrides.filter { $0.kind == .unknown }.map(\.startPointID))
        var stops: [Self] = []
        for (leg, points) in legs.enumerated() where points.count >= 6 {
            // Index each interval by its ending fix. Never carry context across session.legs.
            var kinds = [SegmentKind?](repeating: nil, count: points.count)
            var section: Segment?
            for i in points.indices.dropFirst() {
                let previous = points[i - 1].id
                if section?.endPointID == previous { section = nil }
                if let next = sections[previous] { section = excluded.contains(previous) ? nil : next }
                kinds[i] = section?.effective
            }

            for span in stationarySpans(in: points[...]) {
                let first = span.lowerBound
                let last = span.upperBound
                guard span.allSatisfy({ kinds[$0] != nil && kinds[$0] != .lift }),
                    hasDescent(from: first, step: -1, points: points, kinds: kinds),
                    hasDescent(from: last, step: 1, points: points, kinds: kinds)
                else { continue }
                let seconds = points[last].timestamp.timeIntervalSince(points[first].timestamp)
                stops.append(Self(leg: leg, point: first, seconds: seconds))
            }
        }
        return stops
    }

    // Shared evidence for timing and map annotations. Only the time *between*
    // stationary fixes is confirmed. The first delta belongs to the approach.
    static func stationarySpans(in points: ArraySlice<TrackPoint>) -> [ClosedRange<Int>] {
        var spans: [ClosedRange<Int>] = []
        var i = points.startIndex + 1
        while i < points.endIndex {
            guard isStill(points[i]) else {
                i += 1
                continue
            }
            let first = i
            while i < points.endIndex && isStill(points[i]) { i += 1 }
            let last = i - 1
            guard i - first >= 4, points[last].timestamp.timeIntervalSince(points[first].timestamp) >= 3,
                stationary(points[first...last])
            else { continue }
            spans.append(first...last)
        }
        return spans
    }

    private static func isStill(_ point: TrackPoint) -> Bool {
        guard let speed = point.speedMps, let accuracy = point.speedAccuracyMps else { return false }
        return (0...0.15).contains(speed) && (0...0.5).contains(accuracy)
            && (0...5).contains(point.horizontalAccuracyM) && point.distanceDeltaM == 0
    }

    // The analyzer can label a short stop unknown and a longer one pause.
    // Require downhill motion on both sides, allowing brief braking and acceleration.
    private static func hasDescent(
        from edge: Int, step: Int, points: [TrackPoint], kinds: [SegmentKind?]
    ) -> Bool {
        var i = edge + step
        while points.indices.contains(i) {
            let point = points[i]
            guard let kind = kinds[i], kind != .lift,
                abs(point.timestamp.timeIntervalSince(points[i - step].timestamp)) <= 1.5,
                abs(point.timestamp.timeIntervalSince(points[edge].timestamp)) <= 3,
                let speed = point.speedMps, speed > 0.15, speed <= 55,
                let accuracy = point.speedAccuracyMps, (0...1).contains(accuracy),
                (0...8).contains(point.horizontalAccuracyM)
            else { return false }
            if speed >= 0.8 { return kind == .descent }
            i += step
        }
        return false
    }

    // GPSFilter also suppresses distance when gliding slowly. Check the original
    // coordinates against one fixed anchor so a drifting track cannot follow it.
    private static func stationary(_ points: ArraySlice<TrackPoint>) -> Bool {
        guard let first = points.first else { return false }
        let origin = Piste.Coordinate(latitude: first.latitude, longitude: first.longitude)
        var previous = first
        var distance = 0.0
        var speedSum = 0.0
        for point in points {
            guard let speed = point.speedMps,
                point.timestamp.timeIntervalSince(previous.timestamp) <= 1.5
            else { return false }
            let coordinate = Piste.Coordinate(latitude: point.latitude, longitude: point.longitude)
            let offset = PisteProfilePath.position(coordinate, from: origin)
            distance = hypot(offset.x, offset.y)
            guard distance <= 1.25 else { return false }
            speedSum += speed
            previous = point
        }
        return distance <= 0.6 && speedSum / Double(points.count) <= 0.08
    }
}
