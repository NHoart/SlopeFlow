import SwiftUI
import XCTest

@testable import SkiApp

final class SpeedScaleTests: XCTestCase {
    private func point(_ speed: Double?, accuracy: Double? = 0.5) -> TrackPoint {
        TrackPoint(id: SkiFixtures.day.points[0].id, timestamp: SkiFixtures.t0,
                   latitude: 47, longitude: 11, horizontalAccuracyM: 2,
                   altitudeM: nil, verticalAccuracyM: nil, speedMps: speed,
                   speedAccuracyMps: accuracy, distanceDeltaM: 0, altitudeDeltaM: nil, startsLeg: true)
    }

    func testStoredSpeedAndInvalidPairs() {
        XCTAssertEqual(SpeedScale.kmh(point(8)), 28.8)
        XCTAssertEqual(SpeedScale.kmh(point(55, accuracy: 3)), 198)
        XCTAssertEqual(SpeedScale.kmh(point(0, accuracy: 0)), 0)
        XCTAssertNotEqual(SpeedScale.rgb(0), SpeedScale.unknown)
        for value: Double? in [nil, -1, 55.01, .nan, .infinity, -.infinity, .greatestFiniteMagnitude] {
            XCTAssertNil(SpeedScale.kmh(point(value)))
            XCTAssertNil(SpeedScale.kmh(point(10, accuracy: value)))
            XCTAssertEqual(SpeedScale.rgb(SpeedScale.kmh(point(value))), SpeedScale.unknown)
        }
        XCTAssertNil(SpeedScale.kmh(point(10, accuracy: 3.01)))
    }

    func testFixedScaleAndContinuousInterpolation() {
        XCTAssertEqual(SpeedScale.stops.map(\.kmh), [0, 20, 40, 60])
        XCTAssertEqual(SpeedScale.rgb(0), .init(0.94, 0.16, 0.21))
        XCTAssertEqual(SpeedScale.rgb(20), .init(1, 0.49, 0.04))
        XCTAssertEqual(SpeedScale.rgb(40), .init(1, 0.86, 0.05))
        XCTAssertEqual(SpeedScale.rgb(60), .init(0.02, 0.77, 0.38))
        XCTAssertEqual(SpeedScale.rgb(198), SpeedScale.rgb(60))
        XCTAssertEqual(SpeedScale.rgb(10).red, 0.97, accuracy: 1e-10)
        XCTAssertEqual(SpeedScale.rgb(30).green, 0.675, accuracy: 1e-10)
        XCTAssertEqual(SpeedScale.rgb(50).red, 0.51, accuracy: 1e-10)
        for edge in [20.0, 40, 60] {
            let a = SpeedScale.rgb(edge - 0.001), b = SpeedScale.rgb(edge + 0.001)
            XCTAssertEqual(a.red, b.red, accuracy: 0.0001)
            XCTAssertEqual(a.green, b.green, accuracy: 0.0001)
            XCTAssertEqual(a.blue, b.blue, accuracy: 0.0001)
        }
    }

    func testMarkerClearanceWithGapsAndRepeatedCoordinates() {
        let day = SkiFixtures.day
        let points = day.points.filter { $0.timestamp <= day.points[20].timestamp || $0.timestamp >= day.points[41].timestamp }
        let legs = day.replacing(points: points).legs
        let projected = RouteProjection.fit(legs, in: CGSize(width: 300, height: 180), inset: 8)
        XCTAssertEqual(projected.map(\.count), [21, 80])
        XCTAssertEqual(projected[0][0].y, 172, accuracy: 0.001)
        XCTAssertEqual(projected[1][79].y, 8, accuracy: 0.001)
        XCTAssertEqual(projected[1][79], projected[1][78])
    }

    func testCrossingStopsInBothDirections() {
        let forward = SpeedScale.gradient(from: 0, to: 80).stops
        XCTAssertEqual(forward.map(\.location), [0, 0.25, 0.5, 0.75, 1])
        let reverse = SpeedScale.gradient(from: 80, to: 0).stops
        XCTAssertEqual(reverse.map(\.color), Array(forward.map(\.color).reversed()))
        XCTAssertEqual(reverse.map(\.location), [0, 0.25, 0.5, 0.75, 1])
        XCTAssertEqual(SpeedScale.gradient(from: 40, to: 40).stops.map(\.location), [0, 1])
    }
}

extension SpeedScaleTests {
    @MainActor func testOfflineTracePixelsInLightAndDark() throws {
        // North-up projection is tested separately. Here the exact canvas positions
        // let us sample the gradient, a gap, a singleton and a missing reading.
        let points = [[10.0, 100], [125], [150, 180, 180.001, 180.001]]
            .map { $0.map { CGPoint(x: $0, y: 15) } }
        let trace = SpeedTrace(points: points, speeds: [[0, 60], [60], [20, nil, nil, nil]])
        for scheme in [ColorScheme.light, .dark] {
            let view = trace.frame(width: 200, height: 30)
                .background(SkiTheme.surface)
                .environment(\.colorScheme, scheme)
            let renderer = ImageRenderer(content: view)
            let image = try XCTUnwrap(renderer.cgImage)
            let shot = XCTAttachment(image: UIImage(cgImage: image))
            shot.name = "GPS \(scheme)"
            shot.lifetime = .keepAlways
            add(shot)

            func pixel(_ x: Int) throws -> [Int] {
                var rgba = [UInt8](repeating: 0, count: 4)
                let sample = try XCTUnwrap(image.cropping(to: CGRect(x: x, y: 15, width: 1, height: 1)))
                try rgba.withUnsafeMutableBytes { bytes in
                    let context = try XCTUnwrap(CGContext(
                        data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                    context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                }
                return rgba.prefix(3).map(Int.init)
            }

            let background = try pixel(0)
            XCTAssertEqual(try pixel(113), background)
            XCTAssertEqual(try pixel(138), background)
            let probes: [(Int, Double?)] = [(10, 0), (40, 20), (70, 40), (99, 60), (125, 60), (165, nil)]
            for (x, expected) in probes {
                let rgb = SpeedScale.rgb(expected)
                let actual = try pixel(x)
                for (value, fraction) in zip(actual, [rgb.red, rgb.green, rgb.blue]) {
                    XCTAssertEqual(Double(value), 255 * fraction, accuracy: 10, "x = \(x), \(scheme)")
                }
            }
        }
    }
}
