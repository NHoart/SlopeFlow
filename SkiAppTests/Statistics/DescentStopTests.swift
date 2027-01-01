import XCTest

@testable import SkiApp

final class DescentStopTests: XCTestCase {
    private func ride(
        times: [Double] = [0, 1, 2, 3], speed: Double = 0, drift: Double = 0,
        accuracy: Double = 0.5, horizontal: Double = 2,
        missingSpeed: Int? = nil, missingAccuracy: Int? = nil, split: Int? = nil,
        kind: SegmentKind = .descent
    ) -> SkiSession {
        let day = SkiFixtures.day
        let end = times.last! + 3
        let stamps = [0, 1, 2] + times.map { $0 + 3 } + [end + 1, end + 2]
        let points = stamps.enumerated().map { index, time in
            let stopped = (3..<(times.count + 3)).contains(index)
            let metres = stopped ? 16 + (time - 3) * drift : 8 * Double(index > 2 ? index - times.count : index)
            return TrackPoint(
                id: day.points[index].id, timestamp: day.startedAt.addingTimeInterval(time),
                latitude: 47 + metres / 111_195, longitude: 11,
                horizontalAccuracyM: stopped ? horizontal : 2, altitudeM: nil, verticalAccuracyM: nil,
                speedMps: index == missingSpeed ? nil : (stopped ? speed : 8),
                speedAccuracyMps: index == missingAccuracy ? nil : (stopped ? accuracy : 0.5),
                distanceDeltaM: stopped || index == 0 ? 0 : 8, altitudeDeltaM: nil,
                startsLeg: index == 0 || index == split)
        }
        let edit = SegmentOverride(startPointID: points[0].id, endPointID: points.last!.id, kind: kind)
        return day.replacing(points: points, overrides: [edit])
    }

    private func stops(_ ride: SkiSession) -> [DescentStop] {
        DescentStop.detect(in: ride.legs, segments: SkiAnalyzer().analyze(ride).segments, overrides: ride.overrides)
    }

    func testOnlyTimeBetweenReliableStationaryFixesCounts() {
        XCTAssertEqual(stops(ride()), [DescentStop(leg: 0, point: 3, seconds: 3)])
        XCTAssertEqual(stops(ride(times: [0, 0.9, 2.1, 3.25], speed: 0.04, drift: 0.05)).first?.seconds, 3.25)
        XCTAssertTrue(stops(ride(times: [0, 1, 2, 2.999])).isEmpty)
        XCTAssertTrue(stops(ride(times: [0])).isEmpty)
        XCTAssertTrue(stops(ride(times: [0, 1.5, 3])).isEmpty)
    }

    func testNoGlidingOrDriftingWithZeroDistanceContribution() {
        XCTAssertTrue(stops(ride(speed: 0.4)).isEmpty)
        XCTAssertTrue(stops(ride(speed: 0.1)).isEmpty)
        XCTAssertTrue(stops(ride(drift: 0.3)).isEmpty)
        XCTAssertTrue(stops(ride(drift: 2)).isEmpty)
    }

    func testMissingInaccurateAndInvalidReadings() {
        for value in [-1, 0.51, Double.nan, .infinity] {
            XCTAssertTrue(stops(ride(accuracy: value)).isEmpty)
        }
        for value in [-1, 5.1, Double.nan, .infinity] {
            XCTAssertTrue(stops(ride(horizontal: value)).isEmpty)
        }
        for value in [-1, Double.nan, .infinity] {
            XCTAssertTrue(stops(ride(speed: value)).isEmpty)
        }
        XCTAssertTrue(stops(ride(missingSpeed: 4)).isEmpty)
        XCTAssertTrue(stops(ride(missingAccuracy: 5)).isEmpty)
        XCTAssertTrue(stops(ride(missingSpeed: 7)).isEmpty)
    }

    func testGapsAndTimeDiscontinuities() {
        let session = ride()
        for reason in [GapReason.interrupted, .signalLost, .permissionLost] {
            let gap = Gap(from: session.points[4].timestamp, to: session.points[5].timestamp, reason: reason)
            XCTAssertTrue(stops(session.replacing(gaps: [gap])).isEmpty)
        }
        XCTAssertTrue(stops(ride(split: 5)).isEmpty)
        XCTAssertTrue(stops(ride(times: [0, 1, 3, 4])).isEmpty)
        XCTAssertTrue(stops(ride(times: [0, 1, 1, 3])).isEmpty)
        XCTAssertTrue(stops(ride(times: [0, 2, 1, 3])).isEmpty)
    }

    func testOnlyDuringDescent() {
        for kind in [SegmentKind.unknown, .lift, .pause] {
            XCTAssertTrue(stops(ride(kind: kind)).isEmpty)
        }
        XCTAssertTrue(stops(SkiFixtures.day).isEmpty)
        XCTAssertTrue(stops(ride().replacing(overrides: [])).isEmpty)
    }
}
