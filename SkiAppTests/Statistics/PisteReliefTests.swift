import XCTest
import simd

@testable import SkiApp

final class PisteReliefTests: XCTestCase {
    private func trace(
        step: Int = 1, east: Double = 0, heading: Double = 0, broken: Int? = nil, delay: Int? = nil,
        accuracy: (Int) -> Double? = { _ in 2 }, height: (Int) -> Double? = { 1800 - Double($0) }
    ) -> PisteProfile.Trace {
        var points: [TrackPoint] = []
        for i in stride(from: 0, through: 60, by: step) {
            let time = Double(i + (i >= (delay ?? 100) ? 5 : 0))
            let distance = 8 * Double(i)
            points.append(TrackPoint(
                id: UUID(), timestamp: SkiFixtures.t0.addingTimeInterval(time),
                latitude: 47 + distance * cos(heading) / 111_195,
                longitude: 11 + (east + distance * sin(heading)) / (111_195 * cos(47 * .pi / 180)),
                horizontalAccuracyM: 2, altitudeM: height(i), verticalAccuracyM: accuracy(i),
                speedMps: 8, speedAccuracyMps: 1, distanceDeltaM: i == 0 ? 0 : Double(step * 8),
                altitudeDeltaM: nil, startsLeg: i == 0 || i == broken))
        }
        let id = PisteProfile.Trace.ID(sessionID: UUID(), startPointID: points[0].id, endPointID: points.last!.id)
        return .init(id: id, segmentIDs: [], points: points, seconds: 60, distanceM: 480, descentM: nil, turns: nil)
    }

    private func relief(_ traces: [PisteProfile.Trace], uncertain: Bool = false) -> PisteRelief {
        PisteRelief(.init(pisteID: UUID(), traces: traces, excluded: [:], uncertainBounds: uncertain))
    }

    func testOneVotePerRunMetricProjectionAndRealWidth() throws {
        let a = trace()
        let b = trace(step: 3, east: 12, height: { 1804 - Double($0) })
        let model = relief([a, b])
        XCTAssertTrue(model.available)
        XCTAssertEqual(model.coverage, 1)
        XCTAssertEqual(model.runCount, 2)
        XCTAssertEqual(try XCTUnwrap(model.start).x, 6, accuracy: 1e-5)
        XCTAssertEqual(try XCTUnwrap(model.start).z, 1802)
        XCTAssertEqual(try XCTUnwrap(model.finish).y, 480, accuracy: 1e-5)
        XCTAssertEqual(try XCTUnwrap(model.finish).z, 1742)
        XCTAssertTrue(model.edges.allSatisfy { $0.strip.count == 4 })
        for edge in model.edges {
            XCTAssertEqual(edge.triangles.count, 2)
            XCTAssertEqual(simd_distance(edge.strip[0], edge.strip[1]), 24, accuracy: 1e-5)
            XCTAssertEqual(edge.strip[0].z, edge.from.z)
            XCTAssertEqual(edge.strip[2].z, edge.to.z)
            XCTAssertGreaterThan(edge.from.z, edge.to.z)
        }
        for (left, right) in zip(model.edges, model.edges.dropFirst()) {
            XCTAssertEqual(left.strip[3], right.strip[0])
            XCTAssertEqual(left.strip[2], right.strip[1])
        }
        XCTAssertEqual(relief([a, b], uncertain: true), model)
        XCTAssertTrue(relief([a]).edges.allSatisfy { $0.triangles.count == 2 })
    }

    func testInvalidHeightsSparseCoverageReversedAndBrokenLegs() {
        let invalid = [
            trace(height: { _ in nil }), trace(accuracy: { _ in nil }), trace(accuracy: { _ in -1 }),
            trace(accuracy: { _ in 10.1 }), trace(accuracy: { _ in .nan }), trace(height: { _ in .infinity }),
            trace(height: { _ in 10000 }), trace(height: { i in i < 10 ? 1800 - Double(i) : nil }),
            trace(height: { i in i.isMultiple(of: 4) ? nil : 1800 - Double(i) }),
            trace(height: { _ in 1200 }), trace(height: { 1800 + Double($0) })
        ]
        for (run, gap) in [(trace(broken: 20), 156.0), (trace(delay: 35), 276.0)] {
            let split = relief([run])
            XCTAssertTrue(split.available)
            XCTAssertTrue(split.edges.allSatisfy { $0.to.y < gap || $0.from.y > gap })
        }
        XCTAssertFalse(relief([]).available)
        for t in invalid { XCTAssertFalse(relief([t]).available) }
    }

    func testMissingEndpointsCannotMoveStartOrFinish() {
        let partial = relief([trace(height: { (5...54).contains($0) ? 1800 - Double($0) : nil })])
        XCTAssertTrue(partial.available)
        XCTAssertNil(partial.start)
        XCTAssertNil(partial.finish)
    }

    func testSingleMissingAltitudeOnlyAffectsDisplayWhenAnchorsAgree() {
        let single = relief([trace(height: { $0 == 30 ? nil : 1800 - Double($0) })])
        XCTAssertTrue(single.hasEstimates)
        XCTAssertLessThan(single.coverage, 1)
        XCTAssertEqual(single.edges.count, single.displayEdges.filter { !$0.estimated }.count)
        XCTAssertEqual(single.displayEdges.count, single.steps)
        XCTAssertTrue(single.displayEdges.filter(\.estimated).allSatisfy {
            abs($0.from.z - (1800 - $0.from.y / 8)) < 1e-5 && abs($0.to.z - (1800 - $0.to.y / 8)) < 1e-5
        })
        let unsafe = [
            trace(height: { (29...30).contains($0) ? nil : 1800 - Double($0) }),
            trace(height: { $0 == 30 ? 2600 : 1800 - Double($0) }),
            trace(height: { $0 == 30 ? nil : ($0 > 30 ? 1792 : 1800) - Double($0) }),
            trace(broken: 30, height: { $0 == 30 ? nil : 1800 - Double($0) }),
            trace(accuracy: { $0 == 30 ? 15 : 2 }),
            trace(step: 2, height: { $0 == 30 ? nil : 1800 - Double($0) })
        ]
        for run in unsafe {
            let model = relief([run])
            XCTAssertFalse(model.hasEstimates)
            XCTAssertTrue(model.displayEdges.allSatisfy { $0.to.y < 240 || $0.from.y > 240 })
        }
    }

    func testGapsRemainOpenUnlessAnotherContinuousRunSupportsThem() {
        let missing = trace(accuracy: { (22...37).contains($0) ? 13 : 1 })
        let gap = relief([missing, trace(height: { (25...35).contains($0) ? nil : 1800 - Double($0) })])
        XCTAssertTrue(gap.available)
        XCTAssertLessThan(gap.coverage, 0.85)
        XCTAssertTrue(gap.edges.allSatisfy { $0.to.y < 200 || $0.from.y > 280 })
        let filled = relief([missing, trace(east: 10)])
        XCTAssertEqual(filled.coverage, 1)
        XCTAssertTrue(filled.edges.filter { (200...280).contains($0.from.y) }.allSatisfy {
            abs($0.from.z - (1800 - $0.from.y / 8)) < 1e-5
        })
    }

    func testRejectSpikeAndBiasedRunWithoutCreatingFalseAgreement() {
        let spike = trace(height: { $0 == 30 ? 2600 : 1800 - Double($0) })
        let model = relief([spike])
        XCTAssertTrue(model.available)
        XCTAssertTrue(model.edges.allSatisfy { $0.to.y < 240 || $0.from.y > 240 })
        let bad = trace(height: { 2200 - Double($0) })
        XCTAssertFalse(relief([trace(), bad]).available)
        let good = relief([trace(), trace(step: 2), bad])
        XCTAssertEqual(good.runCount, 2)
        XCTAssertEqual(good.start?.z, 1800)
        XCTAssertEqual(good.finish?.z, 1740)
    }

    func testPersistentAltitudeResetAndIndependentNonoverlappingRuns() {
        let shifted = trace(height: { ($0 < 30 ? 1800 : 1300) - Double($0) })
        XCTAssertFalse(relief([shifted]).available)
        XCTAssertEqual(relief([shifted, trace()]).runCount, 1)
        let first = trace(height: { $0 < 30 ? 1800 - Double($0) : nil })
        let last = trace(height: { $0 >= 30 ? 1800 - Double($0) : nil })
        let split = relief([first, last])
        XCTAssertTrue(split.available)
        XCTAssertLessThan(split.coverage, 1)
        XCTAssertTrue(split.edges.allSatisfy { $0.to.y < 236 || $0.from.y > 236 })
    }

    func testSnowDisplayKeepsKnotsAndNeverOvershootsAtSlopeChanges() throws {
        let model = relief([trace(height: { i in
            if i < 20 { return 1800 - Double(i) * 0.25 }
            if i < 40 { return 1795 - Double(i - 20) * 2.5 }
            return 1745 - Double(i - 40) * 0.5
        })])
        let view = ReliefProjection(model, size: CGSize(width: 350, height: 330), camera: ReliefCamera())
        var eased = false
        for row in view.surfaces {
            let edge = row.edge
            XCTAssertEqual(row.left.first?.z, edge.from.z)
            XCTAssertEqual(row.right.last?.z, edge.to.z)
            XCTAssertTrue(zip(row.left, row.left.dropFirst()).allSatisfy { $0.z >= $1.z })
            for (i, section) in edge.rim.enumerated() {
                let p = row.left[i]
                XCTAssertEqual(p.xy, section.left)
                XCTAssertEqual(row.right[i].xy, section.right)
                XCTAssertEqual(row.right[i].z, p.z)
                let delta = abs(p.z - edge.at(section, \.left).z)
                XCTAssertLessThanOrEqual(delta, 0.250001)
                if delta > 0.001 { eased = true }
            }
            if edge.from.z != edge.to.z {
                let middle = (edge.from.z + edge.to.z) / 2
                let line = try XCTUnwrap(row.contour(at: middle))
                XCTAssertEqual(line.0.z, middle, accuracy: 1e-8)
                XCTAssertEqual(line.1.z, middle, accuracy: 1e-8)
            }
        }
        XCTAssertTrue(eased)
        for angle in stride(from: -180.0, through: 180.0, by: 30) {
            let rotated = ReliefProjection(model, size: CGSize(width: 350, height: 330),
                                           camera: ReliefCamera(rotation: angle, zoom: 2, verticalScale: 4))
            XCTAssertEqual(rotated.surfaces.map(\.left), view.surfaces.map(\.left))
            XCTAssertTrue(rotated.surfaces.flatMap(\.right).map(rotated.project).allSatisfy { $0.x.isFinite && $0.y.isFinite })
        }
    }

    func testSnowDisplayLeavesGapsAndEstimatesUntouched() {
        let model = relief([trace(height: { i in
            i == 15 || (29...35).contains(i) ? nil : 1800 - Double(i)
        })])
        let view = ReliefProjection(model, size: CGSize(width: 350, height: 330), camera: ReliefCamera())
        XCTAssertTrue(model.hasEstimates)
        XCTAssertLessThan(view.surfaces.count, model.steps)
        XCTAssertEqual(view.surfaces.map(\.edge), model.displayEdges)
        for row in view.surfaces where row.edge.estimated {
            let edge = row.edge
            XCTAssertEqual(row.left, edge.rim.map { edge.at($0, \.left) })
            XCTAssertNil(row.contour(at: (edge.from.z + edge.to.z) / 2))
        }
    }

    func testCameraFitsAllHeadingsAndPreservesMeasurements() throws {
        let frame = CGRect(x: 0, y: 0, width: 360, height: 320)
        for heading in [0, Double.pi / 2, .pi, -.pi / 2] {
            let model = relief([trace(heading: heading)])
            let start = try XCTUnwrap(model.start)
            let end = try XCTUnwrap(model.finish)
            let camera = ReliefCamera()
            let home = ReliefProjection(model, size: frame.size, camera: camera)
            XCTAssertLessThan(home.project(start).y, home.project(end).y)
            XCTAssertLessThan(home.project(start).x, home.project(end).x)
            let high = ReliefProjection(model, size: frame.size, camera: ReliefCamera(verticalScale: 4))
            XCTAssertGreaterThan(high.base(start).y - high.project(start).y,
                                 home.base(start).y - home.project(start).y)
            for view in [home, high] {
                XCTAssertTrue(frame.contains(view.project(start)))
                XCTAssertTrue(frame.contains(view.project(end)))
            }
            XCTAssertEqual(start.z - end.z, 60)
        }
    }
}
