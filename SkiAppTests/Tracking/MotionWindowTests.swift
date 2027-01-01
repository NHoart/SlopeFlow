import XCTest

@testable import SkiApp

final class MotionWindowTests: XCTestCase {
    private func reading(
        _ i: Int, yaw: Double = 0.2, acceleration: Double = 0.16,
        up: SIMD3<Double> = [0, 0, 1]
    ) -> MotionReading {
        MotionReading(
            time: SkiFixtures.t0.addingTimeInterval((Double(i) + 0.5) / 10),
            gravity: -up, rotation: yaw * up, acceleration: [acceleration, 0, 0])
    }

    private func angle(_ samples: [MotionReading]) -> Int? {
        var window = MotionWindow()
        for sample in samples { window.append(sample) }
        return window.yaw(from: SkiFixtures.day.points[0], to: SkiFixtures.day.points[1])
    }

    func testOrientationAndSignedRotation() {
        for up: SIMD3<Double> in [[0, 0, 1], [0, 0, -1], [0, 1, 0], [0, -0.6, 0.8]] {
            XCTAssertEqual(angle((0..<10).map { reading($0, up: up) }), 11)
            XCTAssertEqual(angle((0..<10).map { reading($0, yaw: -0.2, up: up) }), -11)
        }
    }

    func testTimeWindowAndDropouts() {
        XCTAssertEqual(angle((-10..<25).map { reading($0, yaw: (0..<10).contains($0) ? 0.2 : -0.2) }), 11)
        for indices in [Array(2..<10), Array(0..<8), [0, 1, 2, 3, 6, 7, 8, 9], Array(10..<20),
                        [0, 1, 2, 3, 4, 4, 5, 6, 7, 8, 9], Array(0..<110)] {
            XCTAssertNil(angle(indices.map { reading($0) }))
        }
    }

    func testRejectsShakingImpactsInvalidValuesAndUnsupportedYaw() {
        XCTAssertNil(angle((0..<10).map { reading($0, yaw: $0.isMultiple(of: 2) ? 0.3 : -0.3) }))
        XCTAssertNil(angle((0..<10).map { reading($0, yaw: $0 == 3 ? 1 : 0, acceleration: 0.8) }))
        XCTAssertNil(angle((0..<10).map { reading($0, acceleration: 0) }))
        XCTAssertNil(angle((0..<10).map { reading($0, acceleration: $0 == 5 ? 3 : 0.16) }))
        XCTAssertNil(angle((0..<10).map { reading($0, up: .zero) }))
        XCTAssertNil(angle((0..<10).map { reading($0, yaw: .nan) }))
        XCTAssertNil(angle((0..<10).map { reading($0, acceleration: .infinity) }))
        XCTAssertEqual(angle((0..<10).map { reading($0, yaw: 0.01) }), 0)
    }
}
