import XCTest

@testable import SkiApp

final class AssignedDescentTests: XCTestCase {
    private let (piste, runs) = SkiFixtures.partialProfile()

    private func profile(_ rides: [SkiSession], reference: Piste? = nil) -> PisteProfile {
        PisteProfile.calculate(for: reference ?? piste, sessions: rides, analyzer: SkiAnalyzer())
    }

    private func reference(_ ride: SkiSession) -> Piste {
        Piste(id: piste.id, name: "West", referenceRoute: ride.legs.map { leg in
            leg.map { .init(latitude: $0.latitude, longitude: $0.longitude) }
        })
    }

    // Exercise the real filter, including batched deltas after weak fixes.
    private func filtered(
        stop: ClosedRange<Int>? = nil, through: Int = 90, east: Double = 0, heights: Bool = true,
        accuracy: (Int) -> Double = { _ in 4 }
    ) -> SkiSession {
        var filter = GPSFilter()
        var moving = 0.0
        var points: [TrackPoint] = []
        for i in 0...through {
            let still = stop?.contains(i) == true
            if !still && i > 0 { moving += 1 }
            let time = SkiFixtures.t0.addingTimeInterval(Double(i))
            let sample = LocationSample(
                timestamp: time, latitude: 47 + moving * 8 / 111_195,
                longitude: 11 + east / (111_195 * cos(47 * .pi / 180)),
                horizontalAccuracyM: accuracy(i), altitudeM: 1800 - moving,
                verticalAccuracyM: heights ? 2 : -1, speedMps: still ? 0 : 8, speedAccuracyMps: 0.3)
            points.append(filter.accept(sample, receivedAt: time)!)
        }
        let edit = SegmentOverride(startPointID: points[0].id, endPointID: points.last!.id, kind: .descent)
        return SkiSession(id: UUID(), startedAt: SkiFixtures.t0, endedAt: points.last!.timestamp,
                          timeZoneID: SkiFixtures.day.timeZoneID, points: points, gaps: [],
                          overrides: heights ? [] : [edit], pisteID: piste.id)
    }

    func testSixPartialRidesAreWeightedAndNeverRecognizedAutomatically() throws {
        for ride in runs {
            XCTAssertThrowsError(try PisteProfile.extract(ride, analysis: SkiAnalyzer().analyze(ride)))
            XCTAssertNil(PisteRecognition.match(ride.assigned(to: nil), among: [piste]))
        }
        let result = profile(runs)
        XCTAssertEqual(result, profile(runs.reversed()))
        XCTAssertTrue(result.isProvisional)
        XCTAssertEqual(result.partial.count, 6)
        XCTAssertEqual(result.medianSeconds, 58)
        XCTAssertEqual(result.medianDistanceM, 464)
        XCTAssertEqual(result.averageMps, 8)
        XCTAssertNil(result.medianTurns)
        XCTAssertNil(result.medianDescentM)
        let pair = profile([runs[0], runs[5]])
        XCTAssertEqual(pair.medianSeconds, 58)
        XCTAssertEqual(pair.medianDistanceM, 464)
        let complete = SkiFixtures.day.assigned(to: piste.id)
        let both = profile(runs + [complete])
        XCTAssertEqual(both.traces.count, 7)
        XCTAssertEqual(both.samples.map(\.id.sessionID), [complete.id])
        XCTAssertEqual(both.medianSeconds, 60)
        XCTAssertEqual(both.medianDistanceM, 480)
        XCTAssertEqual(both.medianTurns, 0)
    }

    func testShortGapHasNoConnectingLineOrUnmeasuredDistanceEvenAsCatalogSource() throws {
        let broken = runs[5]
        for catalog in [piste, reference(broken)] {
            let result = profile([broken], reference: catalog)
            let trace = try XCTUnwrap(result.traces.first)
            XCTAssertEqual(trace.seconds, 54)
            XCTAssertEqual(trace.distanceM, 432)
            XCTAssertEqual(trace.evidence?.timeCoverage, 0.9)
            XCTAssertNil(trace.descentM)
            XCTAssertNil(trace.turns)
            let geometry = PisteGeometry(result)
            XCTAssertEqual(geometry.tracks.map(\.points.count), [28, 28])
            XCTAssertEqual(geometry.bands.count, 2)
            XCTAssertTrue(geometry.bands.allSatisfy { band in
                band.outline.allSatisfy { $0.y <= 216.01 } || band.outline.allSatisfy { $0.y >= 263.99 }
            })
            let relief = PisteRelief(result)
            XCTAssertTrue(relief.available)
            XCTAssertLessThan(relief.coverage, 0.91)
            XCTAssertTrue(relief.edges.allSatisfy { $0.to.y <= 216.01 || $0.from.y >= 263.99 })
        }
    }

    func testMixedFixesWithRealFilterAndMissingHeight() throws {
        for heights in [true, false] {
            let run = filtered(heights: heights) { i in i % 12 == 5 ? 20 : (i % 3 == 0 ? 10 : 8) }
            let result = profile([run], reference: reference(run))
            let sample = try XCTUnwrap(result.samples.first)
            XCTAssertTrue(sample.isPartial)
            XCTAssertLessThan(sample.seconds, 90)
            XCTAssertGreaterThan(sample.seconds, 50)
            XCTAssertLessThan(sample.distanceM, 720)
            XCTAssertEqual(try XCTUnwrap(result.averageMps), 8, accuracy: 0.5)
            XCTAssertNil(result.medianDescentM)
            XCTAssertNil(result.medianTurns)
            XCTAssertFalse(PisteGeometry(result).tracks.isEmpty)
            if !heights { XCTAssertFalse(PisteRelief(result).available) }
        }
    }

    func testAlternatingEightAndTwentyMetersSupportOnlyTheMap() throws {
        let run = filtered { $0.isMultiple(of: 2) ? 8 : 20 }
        let result = profile([run], reference: reference(run))
        XCTAssertEqual(result.partial.count, 1)
        XCTAssertEqual(result.partial.first?.evidence?.timeCoverage, 0)
        XCTAssertFalse(PisteGeometry(result).tracks.isEmpty)
        XCTAssertNil(result.medianSeconds)
        XCTAssertNil(result.medianDistanceM)
        XCTAssertNil(result.averageMps)
        XCTAssertFalse(PisteRelief(result).available)
    }

    func testGapBetweenCloseFixesWithoutLegFlagAlsoSplitsSatelliteAndRelief() throws {
        let intact = runs[0]
        let gap = Gap(from: intact.points[20].timestamp, to: intact.points[21].timestamp, reason: .interrupted)
        let run = intact.replacing(gaps: [gap])
        let result = profile([run], reference: reference(run))
        XCTAssertEqual(result.medianSeconds, 57)
        XCTAssertEqual(result.medianDistanceM, 456)
        XCTAssertEqual(PisteGeometry(result).tracks.map(\.points.count), [21, 40])
        let relief = PisteRelief(result)
        XCTAssertTrue(relief.available)
        XCTAssertTrue(relief.edges.allSatisfy { $0.to.y <= 160.01 || $0.from.y >= 167.99 })
    }

    func testLongConfirmedRestInsideCorrectionCannotDiluteTheSpeed() throws {
        let run = filtered(stop: 31...320, through: 350)
        let corrected = run.replacing(overrides: [
            .init(startPointID: run.points[0].id, endPointID: run.points.last!.id, kind: .descent)
        ])
        let result = profile([corrected], reference: reference(corrected))
        let seconds = SkiAnalyzer().analyze(corrected).metrics.rideSeconds
        XCTAssertEqual(seconds, 61)
        XCTAssertEqual(result.medianSeconds, seconds)
        XCTAssertEqual(try XCTUnwrap(result.averageMps), 8, accuracy: 0.2)
    }

    func testRealStationaryPauseDoesNotBecomeRideTimeOrAnotherRun() throws {
        let stopped = filtered(stop: 32...52)
        let result = profile([stopped], reference: reference(stopped))
        XCTAssertEqual(result.medianSeconds, 69)
        XCTAssertEqual(result.medianSeconds, SkiAnalyzer().analyze(stopped).metrics.rideSeconds)
        XCTAssertEqual(try XCTUnwrap(result.averageMps), 8, accuracy: 0.1)
        XCTAssertNil(PisteRecognition.match(stopped.assigned(to: nil), among: [reference(stopped)]))
    }

    func testBadDataWrongRouteAndMovingInterruptionStillExcluded() {
        let source = filtered()
        let catalog = reference(source)
        let shifted = filtered(east: 65) { $0 == 33 ? 18 : 6 }
        let poor = filtered { _ in 19 }
        let sparse = filtered { $0.isMultiple(of: 5) ? 6 : 22 }
        let mixed = runs[0].replacing(overrides: [
            .init(startPointID: runs[0].points[22].id, endPointID: runs[0].points[36].id, kind: .lift)
        ])
        XCTAssertEqual(profile([shifted], reference: catalog).excluded[shifted.id], .route)
        for bad in [poor, sparse, mixed] {
            XCTAssertTrue(profile([bad], reference: reference(bad)).traces.isEmpty)
        }
    }
}
