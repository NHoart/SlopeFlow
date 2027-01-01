import Foundation

/// Interval i runs from fix i to i+1. Evaluate one continuous, effective
/// descent at a time, before splitting intervals at local midnight.
enum MovingTime {
    static func reliable(_ a: TrackPoint, _ b: TrackPoint) -> Bool {
        // Same coverage required for a complete piste sample.
        let seconds = b.timestamp.timeIntervalSince(a.timestamp)
        return !b.startsLeg && seconds > 0 && seconds <= 4
            && a.horizontalAccuracyM <= 12 && b.horizontalAccuracyM <= 12
    }

    static func intervals(in points: ArraySlice<TrackPoint>) -> IndexSet {
        var result = IndexSet()
        var start = points.startIndex
        for i in points.indices.dropFirst() where !reliable(points[i - 1], points[i]) {
            includeMotion(in: points[start..<i], into: &result)
            start = i
        }
        includeMotion(in: points[start...], into: &result)
        return result
    }

    // GPSFilter batches short steps and suppresses deltas below 0.8 m/s.
    // Accept a measured glide above its uncertainty with a position change,
    // or a clear displacement even if a single speed reading says zero.
    static func hasMotion(_ a: TrackPoint, _ b: TrackPoint) -> Bool {
        if b.distanceDeltaM > 0 { return true }
        guard a.latitude != b.latitude || a.longitude != b.longitude else { return false }
        if let speed = b.speedMps, let accuracy = b.speedAccuracyMps,
            (0...1).contains(accuracy), speed > max(0.15, accuracy), speed <= 55 { return true }
        let offset = PisteProfilePath.position(.init(latitude: b.latitude, longitude: b.longitude),
                                               from: .init(latitude: a.latitude, longitude: a.longitude))
        return hypot(offset.x, offset.y) > max(3, a.horizontalAccuracyM + b.horizontalAccuracyM)
    }

    private static func includeMotion(in points: ArraySlice<TrackPoint>, into result: inout IndexSet) {
        let ends = points.indices.dropFirst()
        func moving(_ i: Int) -> Bool {
            hasMotion(points[i - 1], points[i])
        }
        guard let first = ends.first(where: moving), let last = ends.last(where: moving) else { return }
        // Keep ambiguous individual zeros inside a moving stretch. Do not
        // subtract a pause twice if classification already split the run.
        result.insert(integersIn: (first - 1)..<last)
        for span in DescentStop.stationarySpans(in: points) {
            result.remove(integersIn: span.lowerBound..<span.upperBound)
        }
    }
}
