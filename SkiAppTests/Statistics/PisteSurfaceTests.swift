import XCTest
import simd

@testable import SkiApp

final class PisteSurfaceTests: XCTestCase {
    typealias Point = PisteGeometry.Point

    private func run(_ points: [Point], split: Int? = nil, heights: Range<Int> = 0..<Int.max) -> PisteProfile.Trace {
        let fixes = points.enumerated().map { i, p in
            TrackPoint(id: UUID(), timestamp: SkiFixtures.t0.addingTimeInterval(Double(i)),
                       latitude: p.y / 111_195, longitude: p.x / 111_195,
                       horizontalAccuracyM: 3, altitudeM: heights.contains(i) ? 1200 - p.y / 5 : nil,
                       verticalAccuracyM: 2, speedMps: 8, speedAccuracyMps: 1,
                       distanceDeltaM: i == 0 ? 0 : simd_distance(p, points[i - 1]),
                       altitudeDeltaM: nil, startsLeg: i == 0)
        }
        let id = PisteProfile.Trace.ID(sessionID: UUID(), startPointID: fixes[0].id, endPointID: fixes.last!.id)
        return .init(id: id, segmentIDs: [], points: fixes, seconds: 60, distanceM: 480,
                     descentM: nil, turns: nil, evidence: .init(breaks: IndexSet(split.map { [$0] } ?? []),
                        timeCoverage: 0.9, weight: 0.8, hasMetrics: true, complete: false))
    }

    private func profile(_ runs: [PisteProfile.Trace]) -> PisteProfile {
        .init(pisteID: UUID(), traces: runs, excluded: [:], uncertainBounds: false)
    }

    private var line: [Point] { (0...60).map { Point(0, Double($0 * 8)) } }

    private func checkContinuous(_ profile: PisteProfile, file: StaticString = #filePath, line: UInt = #line) {
        let plan = PisteGeometry(profile)
        let relief = PisteRelief(profile)
        XCTAssertEqual(plan.bands.count, 1, file: file, line: line)
        XCTAssertEqual(relief.coverage, 1, file: file, line: line)
        XCTAssertEqual(relief.edges.count, plan.steps, file: file, line: line)
        guard relief.edges.count == plan.steps else { return }
        for (edge, cut) in zip(relief.edges, plan.bands.flatMap(\.sections)) {
            XCTAssertEqual(edge.strip[0].xy, cut.left, file: file, line: line)
            XCTAssertEqual(edge.strip[1].xy, cut.right, file: file, line: line)
            XCTAssertEqual(edge.from.z, 1200 - edge.from.y / 5, accuracy: 1e-6, file: file, line: line)
        }
    }

    func testWideOuterTurnsDoNotEraseContinuousMiddleRun() {
        let left = line.map { Point((25...35).contains(Int($0.y / 8)) ? -19 : -12, $0.y) }
        let right = left.map { Point(-$0.x, $0.y) }
        let p = profile([run(line), run(left), run(right)])
        checkContinuous(p)
        let cuts = PisteGeometry(p).bands.flatMap(\.sections).filter { (210...270).contains($0.center.y) }
        XCTAssertFalse(cuts.isEmpty)
        XCTAssertTrue(cuts.allSatisfy { $0.hits[0] != nil && $0.left.x >= -6.001 && $0.right.x <= 6.001 })
        let flat = profile([run(line, heights: 0..<0), run(left), run(right)])
        XCTAssertTrue(PisteRelief(flat).edges.allSatisfy { $0.to.y < 210 || $0.from.y > 270 })
    }

    func testDifferentProgressOnOneForwardRunDoesNotEraseThreeThroughRuns() {
        // A winding first half puts a straight, forward-moving segment far
        // ahead of its expected fraction of the total distance.
        let winding = line.enumerated().map { i, point in
            Point((1...20).contains(i) ? (i.isMultiple(of: 2) ? 8 : -8) : 0, point.y)
        }
        let through = [run(line), run(line.map { $0 + Point(4, 0) }), run(line.map { $0 - Point(4, 0) })]
        let p = profile(through + [run(winding)])
        checkContinuous(p)
        let middle = PisteGeometry(p).bands.flatMap(\.sections).filter { (190...230).contains($0.center.y) }
        XCTAssertFalse(middle.isEmpty)
        XCTAssertTrue(middle.allSatisfy { $0.hits.count == 3 && $0.hits[3] == nil })

        // A real reversal through that same corridor remains ambiguous.
        let reverse = Array(line.prefix(38)) + line[24...36].reversed() + Array(line.dropFirst(25))
        let conflict = profile(through + [run(reverse)])
        XCTAssertGreaterThan(PisteGeometry(conflict).bands.count, 1)
        XCTAssertLessThan(PisteRelief(conflict).coverage, 1)
    }

    func testDenseWidthTransitionKeepsObservedEdgesButSeparateArmsStayOut() {
        func surface(_ offsets: [Double]) -> PisteProfile {
            profile(offsets.map { offset in
                run(line.map { point in
                    let scale = (28...32).contains(Int(point.y / 8)) ? 1.0 : 0.85
                    return Point(offset * scale, point.y)
                })
            })
        }
        let dense = surface([0, -20, -12, -6, 6, 12, 20])
        checkContinuous(dense)
        let middle = PisteGeometry(dense).bands.flatMap(\.sections).filter { (230...250).contains($0.center.y) }
        XCTAssertFalse(middle.isEmpty)
        XCTAssertTrue(middle.allSatisfy { $0.hits.count == 7 && $0.left.x <= -20 && $0.right.x >= 20 })
        let split = surface([0, -20, -19, -4, 4, 19, 20])
        let core = PisteGeometry(split).bands.flatMap(\.sections).filter { (230...250).contains($0.center.y) }
        XCTAssertFalse(core.isEmpty)
        XCTAssertTrue(core.allSatisfy { $0.left.x >= -10.001 && $0.right.x <= 10.001 })
    }

    // One trace stops at 234 m and resumes at 256 m. The second resumes
    // between regular cuts, with a lateral offset.
    private func staggered(resume: Double, east: Double = 8, noHeights: Bool = false) -> PisteProfile {
        var a = Array(line.prefix(30)) + Array(line.dropFirst(32))
        a[a.count - 1].y = 478
        a[29].y = 234
        var b = Array(line.prefix(27)) + Array(line.dropFirst(29))
        b[27].y = resume
        b[b.count - 1].y = 478
        return profile([run(a, split: 30),
                        run(b.map { $0 + Point(east, 0) }, split: 27, heights: 0..<(noHeights ? 0 : b.count))])
    }

    func testContinuousGPSWithShortHeightOverlapOrMissingAltitude() {
        var a = line
        a[29].y = 234
        a[60].y = 478
        for start in [233.0, 235.0] {
            var b = line.map { $0 + Point(8, 0) }
            b[29].y = start
            b[60].y = 478
            let p = profile([run(a, heights: 0..<30), run(b, heights: 29..<b.count)])
            XCTAssertEqual(PisteGeometry(p).bands.count, 1)
            if start == 233 {
                checkContinuous(p)
            } else {
                let relief = PisteRelief(p)
                XCTAssertLessThan(relief.coverage, 1)
                XCTAssertTrue(relief.edges.allSatisfy { $0.to.y <= 234.001 || $0.from.y >= 234.999 })
            }
        }
    }

    func testSubStepOverlapUsesMeasuredHandoverInBothViews() {
        checkContinuous(staggered(resume: 233))
        checkContinuous(staggered(resume: 233.8))
        let (piste, sessions) = SkiFixtures.staggeredProfile()
        let saved = PisteProfile.calculate(for: piste, sessions: sessions, analyzer: SkiAnalyzer())
        XCTAssertEqual(saved.partial.count, 2)
        XCTAssertEqual(PisteGeometry(saved).tracks.count, 4)
        checkContinuous(saved)
        let flat = staggered(resume: 233, noHeights: true)
        XCTAssertEqual(PisteGeometry(flat).bands.count, 1)
        XCTAssertTrue(PisteRelief(flat).edges.allSatisfy { $0.to.y <= 234.001 || $0.from.y >= 255.999 })
    }

    func testRoundingStaysInsidePaddingAndPreservesTurnBetweenCuts() throws {
        var turns = line.map { Point(9, $0.y) }
        turns[15].x = 13
        turns[30] = Point(18, 238)
        let p = profile([run(line), run(turns)])
        checkContinuous(p)
        let cuts = try XCTUnwrap(PisteGeometry(p).bands.first?.sections)
        XCTAssertTrue(cuts.allSatisfy { (0.999...6.001).contains($0.padding.y) })
        let peak = try XCTUnwrap(cuts.filter { (110...130).contains($0.center.y) }.map(\.right.x).max())
        XCTAssertLessThan(peak, 18)
        for point in turns {
            let i = try XCTUnwrap(cuts.indices.dropFirst().first { cuts[$0].right.y >= point.y - 1e-6 })
            let a = cuts[i - 1].right, b = cuts[i].right
            let t = (point.y - a.y) / (b.y - a.y)
            XCTAssertGreaterThanOrEqual(a.x + t * (b.x - a.x) + 1e-6, point.x)
        }
    }

    func testNoHandoverAcrossRealGapOrDistantBranch() {
        for (p, gap) in [(staggered(resume: 235), 234.5), (staggered(resume: 233, east: 28), 232.5)] {
            let plan = PisteGeometry(p)
            XCTAssertEqual(plan.bands.count, 2)
            XCTAssertTrue(plan.bands.allSatisfy { $0.outline.allSatisfy { $0.y < gap } ||
                $0.outline.allSatisfy { $0.y > gap } })
            XCTAssertTrue(PisteRelief(p).edges.allSatisfy { $0.to.y < gap || $0.from.y > gap })
        }
    }
}
