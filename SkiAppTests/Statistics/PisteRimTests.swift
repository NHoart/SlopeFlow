import XCTest
import simd

@testable import SkiApp

final class PisteRimTests: XCTestCase {
    typealias Point = PisteGeometry.Point

    private func profile(_ piste: Piste, _ sessions: [SkiSession]) -> PisteProfile {
        PisteProfile.calculate(for: piste, sessions: sessions, analyzer: SkiAnalyzer())
    }

    private func contains(_ p: Point, polygon: [Point]) -> Bool {
        var inside = false
        var a = polygon.last!
        for b in polygon {
            let line = b - a
            let t = min(1, max(0, simd_dot(p - a, line) / max(1e-10, simd_length_squared(line))))
            if simd_distance(a + line * t, p) < 1e-5 { return true }
            if (a.y > p.y) != (b.y > p.y), p.x < a.x + line.x * (p.y - a.y) / line.y {
                inside.toggle()
            }
            a = b
        }
        return inside
    }

    func testJaggedProfileHasRoundedSharedFootprintAndKeepsMeasuredTurns() throws {
        let (piste, rides) = SkiFixtures.shortProfile()
        let p = profile(piste, rides)
        let plan = PisteGeometry(p)
        let model = PisteRelief(p)
        let band = try XCTUnwrap(plan.bands.first)
        let outline = band.outline
        XCTAssertEqual(model.coverage, 1)
        XCTAssertEqual(band.spans.count, model.edges.count)
        let rows = model.edges.enumerated().flatMap { i, edge in edge.rim.dropFirst(i == 0 ? 0 : 1) }
        XCTAssertEqual(outline, rows.map(\.left) + rows.reversed().map(\.right))
        for edge in model.edges {
            for row in edge.rim {
                let z = edge.from.z + row.t * (edge.to.z - edge.from.z)
                XCTAssertEqual(edge.at(row, \.left).z, z)
                XCTAssertEqual(edge.at(row, \.right).z, z)
            }
        }
        for track in plan.tracks {
            for point in track.points {
                XCTAssertTrue(contains(point, polygon: outline), "Synthetic fix \(point)")
            }
        }
        func roughness(_ points: [Point]) -> Double {
            (1..<(points.count - 1)).reduce(0.0) { total, i in
                let d = points[i - 1] + points[i + 1] - points[i] * 2
                return total + simd_length_squared(d)
            }
        }
        let base = band.sections.map(\.left)
        let rim = band.spans.map { $0.rows[0].left } + [band.spans.last!.rows.last!.left]
        XCTAssertLessThan(roughness(rim), 0.4 * roughness(base))
        let first = try XCTUnwrap(rows.first)
        let last = try XCTUnwrap(rows.last)
        XCTAssertLessThan(simd_distance(first.left, first.right), simd_distance(rows[10].left, rows[10].right))
        XCTAssertLessThan(simd_distance(last.left, last.right),
                          simd_distance(rows[rows.count - 11].left, rows[rows.count - 11].right))
    }

    func testShortAssignedDescentCoversOnlyTheLocalHole() throws {
        let (piste, rides) = SkiFixtures.localCoverageProfile()
        let original = profile(piste, [rides[0]])
        let p = profile(piste, rides)
        XCTAssertEqual(p.traces, original.traces)
        XCTAssertEqual(p.medianSeconds, original.medianSeconds)
        XCTAssertEqual(p.excluded[rides[1].id], .route)
        XCTAssertEqual(PisteGeometry(original).bands.count, 2)
        XCTAssertLessThan(PisteRelief(original).coverage, 0.95)
        let plan = PisteGeometry(p)
        XCTAssertTrue(plan.supplemented)
        XCTAssertEqual(plan.bands.count, 1)
        let local = try XCTUnwrap(plan.tracks.first { $0.id.sessionID == rides[1].id })
        XCTAssertTrue(local.points.allSatisfy { (211...269).contains($0.y) })
        let model = PisteRelief(p)
        XCTAssertTrue(model.supplemented)
        XCTAssertEqual(model.coverage, 1)
        XCTAssertEqual(model.runCount, 1)
        XCTAssertTrue(model.edges.allSatisfy { abs($0.from.z - (1800 - $0.from.y / 8)) < 1e-5 })
    }

    func testNoSupplementFromOtherPisteReverseLiftSeparateBranchOrBrokenLeg() {
        let (piste, rides) = SkiFixtures.localCoverageProfile()
        let source = rides[0], short = rides[1]
        let gap = Gap(from: short.points[16].timestamp, to: short.points[20].timestamp, reason: .signalLost)
        let lift = SegmentOverride(startPointID: short.points[0].id, endPointID: short.points.last!.id, kind: .lift)
        func altered(dx: Double = 0, dz: Double = 0, reverse: Bool = false) -> SkiSession {
            let points = short.points.enumerated().map { i, fix in
                TrackPoint(id: fix.id, timestamp: fix.timestamp,
                    latitude: reverse ? short.points[short.points.count - i - 1].latitude : fix.latitude,
                    longitude: fix.longitude + dx / (111_195 * cos(47 * .pi / 180)),
                    horizontalAccuracyM: 3, altitudeM: fix.altitudeM! + dz, verticalAccuracyM: 2,
                    speedMps: 8, speedAccuracyMps: 1, distanceDeltaM: 8, altitudeDeltaM: -1, startsLeg: i == 0)
            }
            return short.replacing(points: points)
        }
        for other in [short.assigned(to: UUID()), short.replacing(gaps: [gap]), short.replacing(overrides: [lift]),
                      altered(dx: 30), altered(dz: 50), altered(reverse: true)] {
            let p = profile(piste, [source, other])
            let plan = PisteGeometry(p)
            XCTAssertFalse(plan.supplemented)
            XCTAssertEqual(plan.bands.count, 2)
            XCTAssertTrue(plan.bands.allSatisfy { $0.outline.allSatisfy { $0.y <= 216.01 } ||
                $0.outline.allSatisfy { $0.y >= 263.99 } })
            let relief = PisteRelief(p)
            XCTAssertTrue(relief.edges.allSatisfy { $0.to.y <= 216.01 || $0.from.y >= 263.99 })
        }
    }
}
