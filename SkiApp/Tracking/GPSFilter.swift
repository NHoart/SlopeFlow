import CoreLocation
import Foundation

struct GPSFilter: SampleFilter {
    // The last fix constrains jumps and speed, even when the movement anchor stays put.
    private var previous: LocationSample?
    private var movementAnchor: LocationSample?
    private var heights: [Double] = []
    private var heightAnchor: Double?

    mutating func reset() { self = GPSFilter() }

    mutating func accept(_ sample: LocationSample, receivedAt: Date) -> TrackPoint? {
        guard sample.latitude.isFinite, sample.longitude.isFinite,
            CLLocationCoordinate2DIsValid(sample.coordinate),
            (0...25).contains(sample.horizontalAccuracyM),
            (0...5).contains(receivedAt.timeIntervalSince(sample.timestamp))
        else { return nil }

        var speed = Self.validSpeed(sample.speedMps, accuracy: sample.speedAccuracyMps)
        if let previous {
            let seconds = sample.timestamp.timeIntervalSince(previous.timestamp)
            guard seconds > 0 else { return nil }
            if seconds > 10 {
                // Also protect callers without a RecordingController timeout.
                reset()
            } else {
                let distance = sample.distance(from: previous)
                let uncertainty = sample.horizontalAccuracyM + previous.horizontalAccuracyM
                guard distance <= 55 * seconds + uncertainty else { return nil }
                if let measured = speed, abs(measured * seconds - distance) > 8 * seconds + uncertainty {
                    speed = nil
                }
            }
        }

        let distance = distanceDelta(for: sample, speed: speed)
        let hasHeight = sample.altitudeM.isFinite && (0...10).contains(sample.verticalAccuracyM)
        let altitude = hasHeight ? sample.altitudeM : nil
        let delta = heightDelta(altitude, accuracy: sample.verticalAccuracyM)
        let startsLeg = previous == nil
        previous = sample
        return TrackPoint(
            id: UUID(), timestamp: sample.timestamp, latitude: sample.latitude,
            longitude: sample.longitude,
            horizontalAccuracyM: sample.horizontalAccuracyM, altitudeM: altitude,
            verticalAccuracyM: hasHeight ? sample.verticalAccuracyM : nil,
            speedMps: speed, speedAccuracyMps: speed == nil ? nil : sample.speedAccuracyMps,
            distanceDeltaM: distance, altitudeDeltaM: delta, startsLeg: startsLeg)
    }

    private mutating func distanceDelta(for sample: LocationSample, speed: Double?) -> Double {
        guard let anchor = movementAnchor, !(speed.map { $0 < 0.8 } ?? false) else {
            movementAnchor = sample
            return 0
        }
        let distance = sample.distance(from: anchor)
        guard distance > max(3, sample.horizontalAccuracyM, anchor.horizontalAccuracyM) else {
            return 0
        }
        movementAnchor = sample
        return distance
    }

    private mutating func heightDelta(_ altitude: Double?, accuracy: Double) -> Double? {
        guard let altitude else {
            heights.removeAll(keepingCapacity: true)
            heightAnchor = nil
            return nil
        }
        heights.append(altitude)
        guard heights.count == 3 else { return nil }
        let median = heights.sorted()[1]
        heights.removeFirst()
        guard let anchor = heightAnchor else {
            heightAnchor = median
            return nil
        }
        let delta = median - anchor
        guard delta.isFinite else {
            heightAnchor = median
            return nil
        }
        guard abs(delta) >= max(3, accuracy) else { return 0 }
        heightAnchor = median
        return delta
    }

    private static func validSpeed(_ speed: Double?, accuracy: Double?) -> Double? {
        guard let speed, let accuracy, (0...55).contains(speed), (0...3).contains(accuracy) else {
            return nil
        }
        return speed
    }

    // F supplies consecutive points in one effective descent, including missing speeds.
    // Never compact the point list before forming windows. Attribute to b.timestamp.
    static func speedWindowMedian(_ a: TrackPoint, _ b: TrackPoint, _ c: TrackPoint) -> Double? {
        guard !b.startsLeg, !c.startsLeg, a.timestamp < b.timestamp, b.timestamp < c.timestamp,
            c.timestamp.timeIntervalSince(a.timestamp) <= 5,
            let first = validSpeed(a.speedMps, accuracy: a.speedAccuracyMps),
            let middle = validSpeed(b.speedMps, accuracy: b.speedAccuracyMps),
            let last = validSpeed(c.speedMps, accuracy: c.speedAccuracyMps)
        else { return nil }
        let speeds = [first, middle, last].sorted()
        return speeds[2] - speeds[0] <= 3 ? speeds[1] : nil
    }
}

extension LocationSample {
    fileprivate var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    fileprivate func distance(from other: LocationSample) -> Double {
        CLLocation(latitude: latitude, longitude: longitude)
            .distance(from: CLLocation(latitude: other.latitude, longitude: other.longitude))
    }
}
