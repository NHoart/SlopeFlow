import XCTest

@testable import SkiApp

final class ShortProfileTests: XCTestCase {
    private let (piste, rides) = SkiFixtures.shortProfile()
    private let analyzer = SkiAnalyzer()

    private func profile(_ sessions: [SkiSession]) -> PisteProfile {
        PisteProfile.calculate(for: piste, sessions: sessions, analyzer: analyzer)
    }

    func testNineAssignedRecordingsGiveTenDistinctRunsAndNoAutoMatches() throws {
        let result = profile(rides)
        XCTAssertEqual(result, profile(Array(rides.reversed()) + rides))
        XCTAssertEqual(result.sessionCount, 9)
        XCTAssertEqual(result.includedSessionCount, 9)
        XCTAssertEqual(result.traces.count, 10)
        XCTAssertEqual(Set(result.traces.map(\.id)).count, 10)
        XCTAssertTrue(result.excluded.isEmpty)
        for (i, ride) in rides.enumerated() {
            let analysis = analyzer.analyze(ride)
            let runs = result.traces.filter { $0.id.sessionID == ride.id }
            let expected: [Double] = [25, 13, 15, 14, 12, 12, 23, 22, 52]
            XCTAssertEqual(analysis.metrics.rideSeconds, expected[i], "ride \(i)")
            XCTAssertEqual(runs.count, i == 8 ? 2 : 1, "ride \(i): \(String(describing: result.excluded[ride.id]))")
            XCTAssertEqual(runs.reduce(0) { $0 + $1.seconds }, expected[i], "ride \(i)")
            XCTAssertNil(PisteRecognition.match(ride.assigned(to: nil), among: [piste]))
            XCTAssertTrue(runs.allSatisfy(\.hasMetrics))
            for trace in runs {
                let fixes = trace.points[...]
                let moving = MovingTime.intervals(in: fixes)
                let meters = moving.reduce(0.0) { $0 + fixes[$1 + 1].distanceDeltaM }
                XCTAssertEqual(trace.distanceM, meters, accuracy: 1e-6)
                XCTAssertEqual(trace.evidence?.timeCoverage, trace.seconds / fixes.last!.timestamp.timeIntervalSince(fixes.first!.timestamp))
                XCTAssertNil(trace.descentM)
                XCTAssertNil(trace.turns)
            }
        }
        XCTAssertEqual(result.partial.count, 10)
        XCTAssertNil(result.medianTurns)
        XCTAssertNil(result.medianDescentM)
        XCTAssertTrue(PisteRelief(result).available)
        XCTAssertEqual(Set(PisteGeometry(result).tracks.map(\.id)).count, 10)
    }

    func testObservedShortBowsStaySeparateFromTypicalTurnCount() throws {
        let result = profile(rides)
        let counts = result.traces.compactMap(\.partialTurns)
        XCTAssertNil(result.medianTurns)
        XCTAssertTrue(result.traces.allSatisfy { $0.turns == nil })
        XCTAssertGreaterThanOrEqual(counts.count, 6)
        XCTAssertGreaterThanOrEqual(counts.reduce(0, +), 20)
        for trace in result.traces {
            let session = try XCTUnwrap(rides.first { $0.id == trace.id.sessionID })
            let report = try XCTUnwrap(TurnEstimator.report(for: session, analysis: analyzer.analyze(session)))
            let run = try XCTUnwrap(report.descents.first { trace.segmentIDs.contains($0.id) })
            XCTAssertEqual(trace.partialTurns, run.count)
            // Independent upper bound for these synthetic sine waves.
            // One turn per lateral extremum, never one per GPS sample.
            let xs = trace.points.map(\.longitude)
            let steps = zip(xs, xs.dropFirst()).map { $1 - $0 }.filter { abs($0) > 1e-10 }
            let extrema = zip(steps, steps.dropFirst()).filter { $0 * $1 < 0 }
            XCTAssertLessThanOrEqual(trace.partialTurns ?? 0, extrema.count)
        }
    }

    func testTenPartialRunsFormOneSurfaceAndShareRowsWithRelief() throws {
        let result = profile(rides)
        let plan = PisteGeometry(result)
        let relief = PisteRelief(result)
        XCTAssertEqual(plan.bands.count, 1)
        let sections = try XCTUnwrap(plan.bands.first?.sections)
        XCTAssertEqual(Set(sections.flatMap { $0.hits.keys }).count, 10)
        XCTAssertEqual(relief.runCount, 10)
        XCTAssertEqual(relief.coverage, 1)
        for (edge, section) in zip(relief.edges, sections) {
            XCTAssertEqual(edge.strip[0].xy, section.left)
            XCTAssertEqual(edge.strip[1].xy, section.right)
            XCTAssertEqual(edge.index, section.index)
        }
    }

    func testReturnAndOuterGapDoNotEnterTheDescent() throws {
        for (i, seconds) in [(4, 28.0), (5, 25.0)] {
            let ride = rides[i]
            let result = profile([rides[0], ride])
            let trace = try XCTUnwrap(result.traces.first { $0.id.sessionID == ride.id })
            XCTAssertEqual(trace.points, ride.points.filter { $0.timestamp.timeIntervalSince(ride.startedAt) <= seconds })
            XCTAssertEqual(trace.segmentIDs, [ride.points[0].id])
            XCTAssertEqual(trace.evidence?.timeCoverage, trace.seconds / seconds)
            XCTAssertLessThan(trace.distanceM, 200)
        }
    }

    func testDoubleRunKeepsSeparateBoundariesAndNeverUsesLift() throws {
        let ride = rides[8]
        let result = profile([ride])
        XCTAssertEqual(result.sessionCount, 1)
        let runs = result.traces.sorted { $0.points[0].timestamp < $1.points[0].timestamp }
        XCTAssertEqual(runs.map(\.seconds), [30, 22])
        XCTAssertEqual(runs.map(\.points), [Array(ride.points[...33]), Array(ride.points[199...])])
        XCTAssertEqual(runs.flatMap(\.segmentIDs), [ride.points[0].id, ride.points[199].id])
        XCTAssertEqual(Set(PisteGeometry(result).tracks.map(\.id)).count, 2)
        XCTAssertNil(PisteRecognition.match(ride.assigned(to: nil), among: [piste]))
    }

    func testCleanDoubleRunUsesOnlyItsOwnHeightsTurnsAndMeters() throws {
        let ride = modified(rides[8], accuracy: 4)
        let result = profile([rides[0], ride])
        let runs = result.complete.sorted { $0.points[0].timestamp < $1.points[0].timestamp }
        XCTAssertEqual(runs.map(\.seconds), [33, 25])
        XCTAssertEqual(result.samples, result.complete)
        XCTAssertEqual(result.medianSeconds, 29)
        XCTAssertEqual(try XCTUnwrap(result.medianDescentM), 26.95, accuracy: 0.001)
        XCTAssertEqual(runs.map { $0.distanceM.rounded() }, [257, 230])
        let report = try XCTUnwrap(TurnEstimator.report(for: ride, analysis: analyzer.analyze(ride)))
        // Complete timing does not imply complete turn evidence.
        XCTAssertNotNil(report.partialCount)
        XCTAssertTrue(report.descents.allSatisfy(\.isPartial))
        XCTAssertTrue(runs.allSatisfy { $0.turns == nil })
        XCTAssertNil(result.medianTurns)
        XCTAssertEqual(Set(PisteGeometry(result).tracks.map(\.id)).count, 3)
        XCTAssertEqual(PisteRelief(result).runCount, 3)
    }

    func testCompleteTurnCountsBelongToTheirOwnRun() {
        let ride = modified(rides[8], accuracy: 2, initialSpeed: 6) { i, _, y in
            (i < 33 ? 22 * sin(.pi * y / 180) : 0, y)
        }
        let reference = ride.points.map { Piste.Coordinate(latitude: $0.latitude, longitude: $0.longitude) }
        let catalog = Piste(id: piste.id, name: "Bogen", referenceRoute: [reference])
        let result = PisteProfile.calculate(for: catalog, sessions: [ride], analyzer: analyzer)
        let runs = result.complete.sorted { $0.points[0].timestamp < $1.points[0].timestamp }
        XCTAssertEqual(runs.map(\.turns), [1, 0])
        XCTAssertEqual(result.medianTurns, 0.5)
    }

    func testDifferentReversedAndMixedRunsAreRejectedEvenWithMatchingEndpoints() {
        let reversed = modified(rides[7]) { _, x, y in (x, 180 - y) }
        let branch = modified(rides[6]) { _, x, y in (x + 55 * sin(.pi * y / 180), y) }
        let mixed = modified(rides[8]) { i, x, y in (i > 199 ? x + 55 * sin(.pi * y / 180) : x, y) }
        let result = profile([rides[0], reversed, branch, mixed])
        XCTAssertEqual(result.traces.map(\.id.sessionID), [rides[0].id])
        XCTAssertEqual(result.excluded[reversed.id], .route)
        XCTAssertEqual(result.excluded[branch.id], .route)
        XCTAssertEqual(result.excluded[mixed.id], .multiple)
        XCTAssertEqual(result.sessionCount, 4)
        let straight = PisteProfilePath([.init(0, 0), .init(0, 200)])
        let backtracking = PisteProfilePath([0, 120, 70, 200].map { .init(0, Double($0)) })
        XCTAssertFalse(straight.matches(backtracking))
        XCTAssertFalse(backtracking.matches(straight))
    }

    func testIsolatedInaccurateSpikeCannotBendTheCorridorOrAddMeters() throws {
        let original = rides[2]
        let spike = modified(original) { i, x, y in (i == 12 ? x + 48 : x, y) }
        let result = profile([rides[0], spike])
        let trace = try XCTUnwrap(result.traces.first { $0.id.sessionID == spike.id })
        let before = try XCTUnwrap(profile([original]).traces.first)
        XCTAssertEqual(before.distanceM, trace.distanceM, accuracy: 1e-6)
        XCTAssertEqual(before.seconds, trace.seconds)
        XCTAssertTrue(trace.evidence?.breaks.contains(12) == true)
        XCTAssertTrue(trace.evidence?.breaks.contains(13) == true)
        XCTAssertFalse(PisteGeometry(result).tracks.flatMap(\.points).contains { $0.x > 30 })
    }

    func testSparseMovementWeakGPSAndAnInternalOutageAreNotShortRunEvidence() {
        let stationary = modified(rides[1]) { _, _, _ in (0, 0) }
        let noisy = modified(rides[2], accuracy: 18)
        let ride = rides[3]
        let gap = Gap(from: ride.points[7].timestamp, to: ride.points[16].timestamp, reason: .signalLost)
        let broken = ride.replacing(gaps: [gap])
        let result = profile([rides[0], stationary, noisy, broken])
        XCTAssertEqual(result.traces.map(\.id.sessionID), [rides[0].id])
        XCTAssertEqual(result.excluded.count, 3)
        XCTAssertEqual(analyzer.analyze(stationary).metrics.rideSeconds, 0)
    }

    func testFilteredShortRunDoesNotBorrowDeferredMetersFromWeakFixes() throws {
        var filter = GPSFilter()
        let input = rides[2]
        let points = try input.points.map { p in
            let sample = LocationSample(
                timestamp: p.timestamp, latitude: p.latitude, longitude: p.longitude,
                horizontalAccuracyM: p.horizontalAccuracyM, altitudeM: try XCTUnwrap(p.altitudeM),
                verticalAccuracyM: 2, speedMps: try XCTUnwrap(p.speedMps), speedAccuracyMps: 0.4)
            return try XCTUnwrap(filter.accept(sample, receivedAt: p.timestamp))
        }
        let ride = input.replacing(points: points)
        let result = profile([rides[0], ride])
        let run = try XCTUnwrap(result.traces.first { $0.id.sessionID == ride.id })
        XCTAssertTrue(run.isPartial)
        XCTAssertTrue(run.hasMetrics)
        XCTAssertLessThanOrEqual(run.seconds, analyzer.analyze(ride).metrics.rideSeconds)
        XCTAssertLessThan(run.distanceM, analyzer.analyze(ride).metrics.distanceM)
        let hole = try XCTUnwrap(points.firstIndex { $0.timestamp.timeIntervalSince(input.startedAt) == 23 })
        XCTAssertTrue(run.evidence?.breaks.contains(hole) == true)
        XCTAssertTrue(PisteGeometry(result).tracks.filter { $0.id == run.id }.allSatisfy {
            !$0.points.contains { $0.y > 107 && $0.y < 153 }
        })
    }

    private func modified(_ ride: SkiSession, accuracy: Double? = nil, initialSpeed: Double = 0,
                          position: (Int, Double, Double) -> (Double, Double) = { _, x, y in (x, y) }) -> SkiSession {
        var previous = SIMD2<Double>.zero
        let points = ride.points.enumerated().map { i, fix in
            let (x, y) = position(i, fix.longitude * 111_195, fix.latitude * 111_195)
            let step = i == 0 ? 0 : hypot(x - previous.x, y - previous.y)
            previous = SIMD2(x, y)
            return TrackPoint(id: fix.id, timestamp: fix.timestamp, latitude: y / 111_195, longitude: x / 111_195,
                              horizontalAccuracyM: accuracy ?? fix.horizontalAccuracyM, altitudeM: fix.altitudeM,
                              verticalAccuracyM: fix.verticalAccuracyM, speedMps: i == 0 ? initialSpeed : fix.speedMps,
                              speedAccuracyMps: fix.speedAccuracyMps, distanceDeltaM: step,
                              altitudeDeltaM: fix.altitudeDeltaM, startsLeg: fix.startsLeg)
        }
        return ride.replacing(points: points)
    }
}
