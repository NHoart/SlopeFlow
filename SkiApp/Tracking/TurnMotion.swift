import Foundation
import simd

@MainActor protocol TurnMotionSource: AnyObject {
    func start()
    func stop()
    func yaw(from previous: TrackPoint, to point: TrackPoint) -> Int?
}

/// Short-lived Core Motion values. Never encode the vectors or retain a day of samples.
struct MotionReading: Sendable {
    let time: Date
    let gravity: SIMD3<Double>
    let rotation: SIMD3<Double>      // radians/s
    let acceleration: SIMD3<Double>  // user acceleration, in g

    // Both projections are invariant under a fixed rotation of the phone in a pocket.
    var projected: (yaw: Double, horizontal: Double)? {
        let norm = length(gravity)
        guard (0.9...1.1).contains(norm), length(rotation) <= 3, length(acceleration) <= 1.5
        else { return nil }
        let up = -gravity / norm
        return (dot(rotation, up), length(cross(acceleration, up)) * 9.81)
    }
}

struct MotionWindow {
    private var samples: [MotionReading] = []

    mutating func append(_ sample: MotionReading) {
        guard sample.time.timeIntervalSinceReferenceDate.isFinite,
            samples.last.map({ sample.time > $0.time }) ?? true
        else {
            samples.removeAll()
            return
        }
        // GPS can arrive up to five seconds late. Bound memory even without fixes.
        samples.append(sample)
        if samples.count > 90 { samples.removeFirst() }
    }

    func yaw(from previous: TrackPoint, to point: TrackPoint) -> Int? {
        let start = previous.timestamp, end = point.timestamp
        let seconds = end.timeIntervalSince(start)
        guard !point.startsLeg, (0.3...2.1).contains(seconds),
            max(previous.horizontalAccuracyM, point.horizontalAccuracyM) <= 8,
            let speed = point.speedMps, (2...55).contains(speed),
            let accuracy = point.speedAccuracyMps, (0...3).contains(accuracy),
            previous.speedMps.map({ $0 >= 2 }) == true
        else { return nil }

        let span = samples.filter { $0.time > start && $0.time <= end }
        guard let first = span.first, let last = span.last,
            first.time.timeIntervalSince(start) <= 0.16, end.timeIntervalSince(last.time) <= 0.16,
            Double(span.count) >= 7 * seconds
        else { return nil }

        var angle = 0.0, travel = 0.0, supported = 0.0, peak = 0.0
        var left = start
        for (i, sample) in span.enumerated() {
            guard let projection = sample.projected else { return nil }
            var right = end
            if i + 1 < span.count {
                let step = span[i + 1].time.timeIntervalSince(sample.time)
                guard (0.04...0.2).contains(step) else { return nil }
                right = sample.time.addingTimeInterval(step / 2)
            }
            let dt = right.timeIntervalSince(left)
            left = right
            let change = projection.yaw * dt
            peak = max(peak, abs(projection.yaw))
            angle += change
            travel += abs(change)
            // A broad plausibility band around v * angular rate. Horizontal
            // acceleration also contains braking, slope effects and vibration.
            let expected = speed * abs(projection.yaw)
            if projection.horizontal >= max(0.18, expected * 0.25),
                projection.horizontal <= expected * 3 + 0.6 {
                supported += abs(change)
            }
        }
        // A quiet interval is measured coverage, never evidence of a turn.
        if travel < 0.035 * seconds { return 0 }
        guard peak * seconds <= 4 * travel, abs(angle) >= 0.75 * travel, supported >= 0.6 * travel,
            abs(angle) <= 1.5 * seconds else { return nil }
        return Int((angle * 180 / .pi).rounded())
    }
}
