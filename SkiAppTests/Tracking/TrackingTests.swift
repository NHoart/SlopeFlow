import CoreLocation
import XCTest

@testable import SkiApp

final class TrackingTests: XCTestCase {
    private let t0 = SkiFixtures.t0

    private func sample(
        _ second: Double, north: Double = 0, lat: Double? = nil, lon: Double = 11,
        horizontal: Double = 2, height: Double = 1800, vertical: Double = 1,
        speed: Double = 8, accuracy: Double = 0.5
    ) -> LocationSample {
        LocationSample(
            timestamp: t0.addingTimeInterval(second), latitude: lat ?? (47 + north / 111195),
            longitude: lon, horizontalAccuracyM: horizontal, altitudeM: height,
            verticalAccuracyM: vertical, speedMps: speed, speedAccuracyMps: accuracy)
    }

    private func points(_ samples: [LocationSample]) -> [TrackPoint] {
        var filter = GPSFilter()
        return samples.compactMap { filter.accept($0, receivedAt: $0.timestamp) }
    }

    func testPositionAndReceiptBounds() {
        for value in [Double.nan, .infinity, -.infinity, -181, 181] {
            XCTAssertTrue(points([sample(0, lat: value), sample(0, lon: value)]).isEmpty)
        }
        for value in [-90.01, 90.01] { XCTAssertTrue(points([sample(0, lat: value)]).isEmpty) }
        for value in [Double.nan, .infinity, -0.01, 25.01] {
            XCTAssertTrue(points([sample(0, horizontal: value)]).isEmpty)
        }
        XCTAssertEqual(points([sample(0, lat: -90, lon: -180, horizontal: 0)]).count, 1)
        XCTAssertEqual(points([sample(0, lat: 90, lon: 180, horizontal: 25)]).count, 1)

        var filter = GPSFilter()
        XCTAssertNil(filter.accept(sample(.nan), receivedAt: t0))
        XCTAssertNil(filter.accept(sample(0), receivedAt: Date(timeIntervalSince1970: .infinity)))
        XCTAssertNil(filter.accept(sample(-5.01), receivedAt: t0))
        XCTAssertNil(filter.accept(sample(0.01), receivedAt: t0))
        XCTAssertNotNil(filter.accept(sample(-5), receivedAt: t0))
        XCTAssertNotNil(filter.accept(sample(0), receivedAt: t0))
        XCTAssertNil(filter.accept(sample(0), receivedAt: t0))
        XCTAssertNil(filter.accept(sample(-1), receivedAt: t0))
    }

    func testInvalidFieldPairsRemainIndependent() throws {
        for invalid in [Double.nan, .infinity, -.infinity, -1, 55.01] {
            for fix in [
                sample(0, speed: invalid), sample(0, accuracy: invalid), sample(0, accuracy: 3.01),
            ] {
                let point = try XCTUnwrap(points([fix]).first)
                XCTAssertNil(point.speedMps)
                XCTAssertNil(point.speedAccuracyMps)
                XCTAssertEqual(point.altitudeM, 1800)
                XCTAssertEqual(point.verticalAccuracyM, 1)
            }
        }
        for fix in [
            sample(0, height: .nan), sample(0, height: .infinity), sample(0, vertical: .nan),
            sample(0, vertical: .infinity), sample(0, vertical: -1), sample(0, vertical: 10.01),
        ] {
            let point = try XCTUnwrap(points([fix]).first)
            XCTAssertNil(point.altitudeM)
            XCTAssertNil(point.verticalAccuracyM)
            XCTAssertNil(point.altitudeDeltaM)
            XCTAssertEqual(point.speedMps, 8)
            XCTAssertEqual(point.speedAccuracyMps, 0.5)
        }
        for fix in [
            sample(0, height: -30, vertical: 0, speed: 0, accuracy: 0),
            sample(0, vertical: 10, speed: 55, accuracy: 3),
        ] {
            let point = try XCTUnwrap(points([fix]).first)
            XCTAssertEqual(point.speedMps, fix.speedMps)
            XCTAssertEqual(point.speedAccuracyMps, fix.speedAccuracyMps)
            XCTAssertEqual(point.altitudeM, fix.altitudeM)
            XCTAssertEqual(point.verticalAccuracyM, fix.verticalAccuracyM)
        }
    }

    func testJumpLeavesPreviousFixAndMovementAnchorUntouched() throws {
        let path = points([sample(0), sample(1, north: 1000), sample(2, north: 16)])
        XCTAssertEqual(path.count, 2)
        let next = try XCTUnwrap(path.last)
        XCTAssertEqual(next.timestamp, t0.addingTimeInterval(2))
        XCTAssertEqual(next.distanceDeltaM, 16, accuracy: 0.1)
        XCTAssertEqual(next.speedMps, 8)
        XCTAssertFalse(next.startsLeg)
        XCTAssertEqual(points([sample(0), sample(1, north: 58.9, speed: 55)]).count, 2)
        XCTAssertEqual(points([sample(0), sample(1, north: 59.1, speed: 55)]).count, 1)
    }

    func testExactDistanceAndJumpThresholds() throws {
        func separation(_ meters: Double) -> Double {
            CLLocation(latitude: 47 + meters / 111195, longitude: 11)
                .distance(from: CLLocation(latitude: 47, longitude: 11))
        }
        let noise = separation(6)
        let stationary = points([sample(0, horizontal: noise), sample(1, north: 6)])
        XCTAssertEqual(stationary.last?.distanceDeltaM, 0)
        let uncertainty = separation(60) - 55
        let allowed = points([
            sample(0, horizontal: uncertainty), sample(1, north: 60, horizontal: 0, speed: 55),
        ])
        XCTAssertEqual(allowed.count, 2)
        XCTAssertEqual(try XCTUnwrap(allowed.last).speedMps, 55)
    }

    func testSpeedCheckUsesRawDistanceAndBothUncertainties() {
        XCTAssertEqual(points([sample(0), sample(1, speed: 12)]).last?.speedMps, 12)
        let outlier = points([sample(0), sample(1, speed: 12.01)]).last
        XCTAssertNotNil(outlier)
        XCTAssertNil(outlier?.speedMps)
        XCTAssertNil(outlier?.speedAccuracyMps)
        let fast = points([sample(0), sample(1, north: 40, speed: 0)]).last
        XCTAssertNil(fast?.speedMps)
        XCTAssertGreaterThan(fast?.distanceDeltaM ?? 0, 39)
        let small = points([sample(0), sample(1, north: 2, speed: 13)]).last
        XCTAssertEqual(small?.distanceDeltaM, 0)
        XCTAssertEqual(small?.speedMps, 13)
    }

    func testMovementAccumulatesAndStationaryAnchorFollowsNoise() throws {
        let slow = points([
            sample(0, horizontal: 5), sample(1, north: 2), sample(2, north: 4),
            sample(3, north: 6, speed: 0.8),
        ])
        XCTAssertEqual(slow.map(\.distanceDeltaM).prefix(3), [0, 0, 0])
        XCTAssertEqual(try XCTUnwrap(slow.last).distanceDeltaM, 6, accuracy: 0.1)
        let rest = points([
            sample(0), sample(1, north: -4, speed: 0), sample(2, north: 4, speed: 0.79),
            sample(3, north: 6), sample(4, north: 8),
        ])
        XCTAssertEqual(rest.map(\.distanceDeltaM).prefix(4), [0, 0, 0, 0])
        XCTAssertEqual(try XCTUnwrap(rest.last).distanceDeltaM, 4, accuracy: 0.1)
    }

    func testHeightMedianNoiseThresholdAndInvalidation() {
        let heights: [Double] = [100, 999, 100, 101, 100, 103, 103, .nan, 50, 50, 50, 47, 47]
        let path = points(heights.enumerated().map { sample(Double($0.offset), height: $0.element) })
        XCTAssertEqual(
            path.map(\.altitudeDeltaM), [nil, nil, nil, 0, 0, 0, 3, nil, nil, nil, nil, 0, -3])
        let uncertain = points(
            [100, 100, 100, 104, 104, 105, 105].enumerated().map {
                sample(Double($0.offset), height: Double($0.element), vertical: 5)
            })
        XCTAssertEqual(uncertain.map(\.altitudeDeltaM), [nil, nil, nil, 0, 0, 0, 5])
    }

    func testGapAndExplicitReset() throws {
        let path = points([sample(0), sample(10, north: 80), sample(20.01, north: 1000)])
        XCTAssertEqual(path.map(\.startsLeg), [true, false, true])
        XCTAssertEqual(path.last?.distanceDeltaM, 0)
        XCTAssertNil(path.last?.altitudeDeltaM)
        var filter = GPSFilter()
        for index in 0...2 {
            let fix = sample(Double(index))
            _ = filter.accept(fix, receivedAt: fix.timestamp)
        }
        filter.reset()
        let next = sample(3, north: 1000, height: 900)
        let first = try XCTUnwrap(filter.accept(next, receivedAt: next.timestamp))
        XCTAssertTrue(first.startsLeg)
        XCTAssertEqual(first.distanceDeltaM, 0)
        XCTAssertNil(first.altitudeDeltaM)
    }

    func testThreeSpeedWindowForDescentAnalysis() throws {
        func median(_ fixes: [LocationSample]) throws -> Double? {
            let path = points(fixes)
            guard path.count == 3 else {
                XCTFail("Expected three positions")
                return nil
            }
            return GPSFilter.speedWindowMedian(path[0], path[1], path[2])
        }
        let first = sample(0, speed: 9)
        let second = sample(2, north: 20, speed: 11)
        let third = sample(5, north: 44, speed: 8)
        XCTAssertEqual(try median([first, second, third]), 9)
        XCTAssertNil(try median([first, sample(2, north: 20, speed: 11.01), third]))
        XCTAssertNil(try median([first, sample(2, north: 20, speed: 50), third]))
        XCTAssertNil(try median([first, sample(2, north: 20, accuracy: -1), third]))
        XCTAssertNil(try median([first, second, sample(5.01, north: 44)]))
        let a = try XCTUnwrap(points([first]).first)
        let b = try XCTUnwrap(points([second]).first)
        let c = try XCTUnwrap(points([second, third]).last)
        XCTAssertNil(GPSFilter.speedWindowMedian(a, b, c))
    }
}
