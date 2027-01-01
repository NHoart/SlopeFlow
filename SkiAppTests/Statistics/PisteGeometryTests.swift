import XCTest
import simd

@testable import SkiApp

final class PisteGeometryTests: XCTestCase {
    typealias Point = PisteGeometry.Point
    private let id = UUID()

    private func trace(
        _ points: [Point], accuracy: Double = 2, breakAt: Int? = nil, delayAt: Int? = nil
    ) -> PisteProfile.Trace {
        var length = 0.0
        let fixes = points.enumerated().map { i, point in
            let step = i > 0 ? simd_distance(point, points[i - 1]) : 0
            length += step
            let t = Double(i + (i >= (delayAt ?? Int.max) ? 5 : 0))
            return TrackPoint(
                id: UUID(), timestamp: SkiFixtures.t0.addingTimeInterval(t),
                latitude: 47 + point.y / 111_195, longitude: 11 + point.x / (111_195 * cos(47 * .pi / 180)),
                horizontalAccuracyM: accuracy, altitudeM: nil, verticalAccuracyM: nil, speedMps: nil,
                speedAccuracyMps: nil, distanceDeltaM: step, altitudeDeltaM: nil, startsLeg: i == 0 || i == breakAt)
        }
        return .init(id: .init(sessionID: UUID(), startPointID: fixes.first!.id, endPointID: fixes.last!.id),
                     segmentIDs: [], points: fixes, seconds: Double(points.count - 1), distanceM: length,
                     descentM: nil, turns: nil)
    }

    private func draw(_ traces: [PisteProfile.Trace], uncertain: Bool = false) -> PisteGeometry {
        PisteGeometry(.init(pisteID: id, traces: traces, excluded: [:], uncertainBounds: uncertain))
    }

    private func straight(_ x: Double, step: Int = 8) -> [Point] {
        stride(from: 0, through: 480, by: step).map { Point(x, Double($0)) }
    }

    private func contains(_ point: Point, in geometry: PisteGeometry) -> Bool {
        geometry.bands.contains { band in
            zip(band.sections, band.sections.dropFirst()).contains { a, b in
                let cell = [a.left, a.right, b.right, b.left]
                return zip(cell, cell.dropFirst() + [cell[0]]).allSatisfy { a, b in
                    let edge = b - a, to = point - a
                    return edge.x * to.y - edge.y * to.x >= -0.0001
                }
            }
        }
    }

    func testProvisionalSurfaceHasBoundedPaddingAndNoDuplicateVotes() throws {
        let run = trace(straight(0))
        XCTAssertTrue(draw([]).tracks.isEmpty)
        let single = draw([run])
        XCTAssertEqual(single.tracks.map(\.id), [run.id])
        XCTAssertEqual(single, draw([run, run]))
        let sections = try XCTUnwrap(single.bands.first?.sections)
        XCTAssertEqual(single.bands.count, 1)
        XCTAssertTrue(sections.allSatisfy { abs(simd_distance($0.left, $0.right) - 12) < 1e-5 })
        for other in [straight(0, step: 12), Array(straight(12).reversed()), straight(55)] {
            let result = draw([run, trace(other)])
            XCTAssertTrue(contains(Point(5, 200), in: result))
            XCTAssertFalse(contains(Point(7, 200), in: result))
        }
        let uncertain = draw([run, trace(straight(10))], uncertain: true)
        XCTAssertTrue(contains(Point(15, 200), in: uncertain))
        XCTAssertFalse(contains(Point(17, 200), in: uncertain))
    }

    func testResamplingStationaryPointsOffsetsAndObservedExtremes() throws {
        var right = straight(14, step: 16)
        right.insert(contentsOf: [right[4], right[4]], at: 4)
        let tracks = [trace(straight(0)), trace(right), trace(straight(-4, step: 4))]
        let result = draw(tracks)
        XCTAssertEqual(result.tracks.map(\.id), tracks.map(\.id))
        XCTAssertEqual(result.bands.count, 1)
        let center = try XCTUnwrap(result.bands.first?.sections.map(\.center))
        XCTAssertEqual(try XCTUnwrap(center.first?.y), 0, accuracy: 1e-5)
        XCTAssertEqual(try XCTUnwrap(center.last?.y), 480, accuracy: 1e-5)
        XCTAssertTrue(center.allSatisfy { abs($0.x - 5) < 1e-5 })
        for line in result.tracks {
            for p in line.points { XCTAssertTrue(contains(p, in: result), "\(p)") }
        }
        XCTAssertFalse(contains(Point(20.1, 200), in: result))
        let shifted = draw([tracks[0], trace(right.map { $0 + Point(0, 18) })])
        XCTAssertFalse(contains(Point(10, 10), in: shifted))
        XCTAssertTrue(contains(Point(5, 25), in: shifted))
        XCTAssertFalse(contains(Point(5, 490), in: shifted))
    }

    func testSShapeKeepsBendsAndOriginalVerticesAtVariableWidth() {
        func curve(_ side: Double, step: Int) -> [Point] {
            straight(0, step: step).map { p in
                let t = p.y * .pi / 240
                return Point(55 * sin(t) + side * (1 + 0.25 * sin(t)), p.y)
            }
        }
        let result = draw([trace(curve(0, step: 8)), trace(curve(12, step: 12)), trace(curve(-6, step: 4))])
        XCTAssertEqual(result.bands.count, 1)
        XCTAssertTrue(contains(Point(72, 120), in: result))
        XCTAssertFalse(contains(Point(-38, 360), in: result))
        XCTAssertTrue(contains(Point(66, 120), in: result))
        XCTAssertTrue(contains(Point(-55, 360), in: result))
        XCTAssertFalse(contains(Point(0, 120), in: result))
        XCTAssertFalse(contains(Point(0, 360), in: result))
        for line in result.tracks {
            for p in line.points where (30...450).contains(p.y) {
                XCTAssertTrue(contains(p, in: result), "\(p)")
            }
        }
    }

    func testSharedEndpointsAndCrossingRunsStayConnectedWithNarrowWaist() {
        let middle = straight(0)
        let slalom = middle.map { Point(16 * sin($0.y * .pi / 240), $0.y) }
        let result = draw([trace(middle), trace(slalom)])
        XCTAssertEqual(result.bands.count, 1)
        XCTAssertTrue(contains(Point(8, 120), in: result))
        XCTAssertTrue(contains(Point(-8, 360), in: result))
        for y in [0.0, 240, 480] {
            XCTAssertTrue(contains(Point(0, y), in: result))
            XCTAssertFalse(contains(Point(8, y), in: result))
        }
    }

    func testHairpinDoesNotBridgeReturnAndCrossingStaysOpen() {
        let up = straight(0)
        let back = straight(24).dropFirst(10).reversed()
        let hairpin = up + back
        let turn = draw([trace(hairpin), trace(hairpin.map { $0 + Point(8, 0) })])
        XCTAssertTrue(contains(Point(4, 36), in: turn))
        XCTAssertFalse(contains(Point(16, 300), in: turn))
        XCTAssertTrue(contains(Point(4, 300), in: turn))
        XCTAssertTrue(contains(Point(28, 300), in: turn))

        let diagonal = (0...60).map { Point(Double($0 - 30) * 5, Double($0 - 30) * 5) }
        let top = (1..<30).map { Point(150 - Double($0) * 10, 150) }
        let crossing = diagonal + top + diagonal.map { Point($0.x, -$0.y) }
        let result = draw([trace(crossing), trace(crossing.map { $0 + Point(10, 0) })])
        XCTAssertTrue(contains(Point(55, 50), in: result))
        XCTAssertFalse(contains(Point(155, 150), in: result))
        XCTAssertFalse(contains(Point(150, 150), in: result))
    }

    func testBreaksAndLocalSpikesCannotCreateBridges() {
        let a = trace(straight(0))
        for b in [trace(straight(12), breakAt: 30), trace(straight(12), delayAt: 30)] {
            let result = draw([a, b])
            XCTAssertEqual(result.tracks.map(\.points.count), [61, 30, 31])
            XCTAssertTrue(contains(Point(12, 180), in: result))
            XCTAssertTrue(contains(Point(12, 260), in: result))
            let alone = draw([b])
            XCTAssertEqual(alone.bands.count, 2)
            XCTAssertFalse(contains(Point(0, 236), in: alone))
        }
        var bent = straight(12)
        bent[30].x = 40
        let result = draw([a, trace(bent)])
        XCTAssertTrue(contains(Point(6, 90), in: result))
        XCTAssertFalse(contains(Point(25, 240), in: result))
        XCTAssertTrue(contains(Point(0, 240), in: result))
        XCTAssertFalse(contains(Point(10, 240), in: result))
        XCTAssertTrue(contains(Point(6, 380), in: result))
    }
}
