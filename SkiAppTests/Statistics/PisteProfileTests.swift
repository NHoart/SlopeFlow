import XCTest

@testable import SkiApp

final class PisteProfileTests: XCTestCase {
    private let id = UUID()
    private var day: SkiSession { SkiFixtures.day.assigned(to: id) }

    private func profile(_ rides: [SkiSession], source: SkiSession? = nil) -> PisteProfile {
        let reference = (source ?? day).legs.map { leg in
            leg.map { Piste.Coordinate(latitude: $0.latitude, longitude: $0.longitude) }
        }
        let piste = Piste(id: id, name: "Nord", referenceRoute: reference)
        return PisteProfile.calculate(for: piste, sessions: rides, analyzer: SkiAnalyzer())
    }

    // Same downhill line at independent speeds and cadences. A manual
    // classification also lets us exercise missing and level height data.
    private func descent(
        seconds: Int = 60, step: Int = 1, start: Double = 0, end: Double = 480,
        east: Double = 0, bend: Double = 0, accuracy: Double = 2,
        loss: Double? = 60, missingAt: Int? = nil, distanceScale: Double = 1
    ) -> SkiSession {
        var points: [TrackPoint] = []
        var previousEast = east
        for t in stride(from: 0, through: seconds, by: step) {
            let fraction = Double(t) / Double(seconds)
            let north = start + (end - start) * fraction
            let side = east + bend * sin(fraction * .pi)
            let distance = hypot((end - start) * Double(step) / Double(seconds), side - previousEast)
            previousEast = side
            let altitude = t == missingAt ? nil : loss.map { 1800 - $0 * fraction }
            points.append(TrackPoint(
                id: UUID(), timestamp: SkiFixtures.t0.addingTimeInterval(Double(t)),
                latitude: 47 + north / 111_195, longitude: 11 + side / (111_195 * cos(47 * .pi / 180)),
                horizontalAccuracyM: accuracy, altitudeM: altitude, verticalAccuracyM: altitude == nil ? nil : 1,
                speedMps: nil, speedAccuracyMps: nil, distanceDeltaM: t == 0 ? 0 : distance * distanceScale,
                altitudeDeltaM: t == 0 || altitude == nil ? nil : loss.map { -$0 * Double(step) / Double(seconds) },
                startsLeg: t == 0))
        }
        let edit = SegmentOverride(startPointID: points.first!.id, endPointID: points.last!.id, kind: .descent)
        return SkiSession(
            id: UUID(), startedAt: SkiFixtures.t0, endedAt: points.last!.timestamp, timeZoneID: day.timeZoneID,
            points: points, gaps: [], overrides: [edit], pisteID: id)
    }

    func testOnlyCompletedAssignedSessionsAndDescentPoints() throws {
        let empty = profile([day.assigned(to: nil), day.assigned(to: UUID()), SkiFixtures.interrupted.assigned(to: id)])
        XCTAssertEqual(empty.sessionCount, 0)
        XCTAssertNil(empty.medianDistanceM)
        XCTAssertNil(empty.medianSeconds)
        XCTAssertNil(empty.averageMps)
        XCTAssertNil(empty.medianDescentM)
        XCTAssertNil(empty.medianTurns)

        let one = profile([day])
        XCTAssertTrue(one.isProvisional)
        XCTAssertEqual(one.medianSeconds, 60)
        XCTAssertEqual(one.medianDistanceM, 480)
        XCTAssertEqual(one.medianDescentM, 60)
        XCTAssertEqual(one.averageMps, 8)
        XCTAssertEqual(one.medianTurns, 0)
        let trace = try XCTUnwrap(one.traces.first)
        XCTAssertEqual(trace.points, Array(day.points[0...60]))
        XCTAssertEqual(trace.id.sessionID, day.id)
        XCTAssertEqual(trace.id.startPointID, day.points[0].id)
        XCTAssertEqual(trace.id.endPointID, day.points[60].id)
        XCTAssertEqual(trace.segmentIDs, [day.points[0].id])
    }

    func testRepeatedMedianAndTimeWeightedSpeedIgnoreExtremeDuration() throws {
        let slow = descent(seconds: 180)
        let rides = [descent(seconds: 40, end: 470, loss: 58), day,
                     descent(seconds: 50, step: 2, end: 490, east: 8, loss: 500), slow]
        let result = profile(rides)
        XCTAssertEqual(result, profile(rides.reversed()))
        XCTAssertEqual(result.excluded, [slow.id: .duration])
        XCTAssertFalse(result.isProvisional)
        XCTAssertEqual(result.medianSeconds, 50)
        XCTAssertEqual(result.medianDistanceM, 480)
        XCTAssertEqual(result.medianDescentM, 60)
        XCTAssertEqual(try XCTUnwrap(result.averageMps), 1440 / 150.0, accuracy: 1e-8)
        let pair = profile([day, rides[0]])
        XCTAssertEqual(pair.medianSeconds, 50)
        XCTAssertEqual(pair.medianDistanceM, 475)
        XCTAssertEqual(try XCTUnwrap(pair.medianDescentM), 59, accuracy: 1e-8)
    }

    func testMissingAndPartialHeightAndUnresolvedTurnsDifferFromZero() {
        let missing = descent(accuracy: 10, loss: nil)
        let incomplete = descent(step: 3, missingAt: 30)
        let unavailable = profile([missing, incomplete], source: missing)
        XCTAssertEqual(unavailable.traces.count, 2)
        XCTAssertNil(unavailable.medianTurns)
        XCTAssertNil(unavailable.medianDescentM)
        let flat = descent(loss: 0)
        let result = profile([flat, missing, incomplete], source: flat)
        XCTAssertEqual(result.traces.compactMap(\.descentM), [0])
        XCTAssertEqual(result.traces.compactMap(\.turns), [0])
        XCTAssertEqual(result.medianDescentM, 0)
        XCTAssertEqual(result.medianTurns, 0)
        let curved = descent(bend: 90)
        XCTAssertEqual(profile([curved], source: curved).medianTurns, 1)
    }

    func testWrongRoutePartialReversedAndDifferentLength() {
        let others = [
            descent(start: 80), descent(end: 350), descent(start: 480, end: 0), descent(east: 65),
            descent(bend: 65), descent(end: 640), descent(distanceScale: 1.22),
        ]
        let result = profile(others + [day])
        XCTAssertEqual(result.traces.map(\.id.sessionID), [day.id])
        for ride in others { XCTAssertEqual(result.excluded[ride.id], .route) }
        XCTAssertEqual(profile([descent(east: 1000)]).traces, [])
        XCTAssertTrue(profile([descent()]).uncertainBounds)
        XCTAssertTrue(profile([descent(end: 200)]).traces.isEmpty)
    }

    func testBreaksMultipleRunsAndInsufficientQuality() {
        let gap = Gap(from: day.points[23].timestamp, to: day.points[35].timestamp, reason: .signalLost)
        XCTAssertEqual(profile([day.replacing(gaps: [gap])]).excluded[day.id], .gaps)
        XCTAssertEqual(profile([day.replacing(points: [])]).excluded[day.id], .noGPS)
        let missing = day.replacing(points: Array(day.points.prefix(10)) + Array(day.points.suffix(80)))
        XCTAssertEqual(profile([missing]).excluded[day.id], .gaps)
        for kind in [SegmentKind.pause, .lift, .unknown] {
            let edit = SegmentOverride(startPointID: day.points[20].id, endPointID: day.points[40].id, kind: kind)
            let split = day.replacing(overrides: [edit])
            XCTAssertEqual(profile([split]).excluded[day.id], .multiple)
        }
        for bad in [descent(accuracy: 13), descent(step: 5)] {
            XCTAssertEqual(profile([bad], source: bad).excluded[bad.id], .quality)
        }
        for short in [descent(seconds: 15), descent(end: 90), descent(loss: -60)] {
            XCTAssertEqual(profile([short], source: short).excluded[short.id], .incomplete)
        }
    }

    func testLiftBeforeDescentAndUnclassifiedPart() {
        let start = day.points[0].id
        let boundary = day.points[20].id
        let trimmed = day.replacing(overrides: [
            SegmentOverride(startPointID: start, endPointID: boundary, kind: .lift)
        ])
        let result = profile([trimmed, descent(start: 160), descent()])
        XCTAssertEqual(result.traces.count, 2)
        XCTAssertEqual(result.traces.first?.points, Array(day.points[20...60]))
        XCTAssertEqual(result.traces.first?.distanceM, 320)
        XCTAssertEqual(result.traces.first?.seconds, 40)
        let partial = day.replacing(overrides: [
            SegmentOverride(startPointID: start, endPointID: boundary, kind: .unknown)
        ])
        XCTAssertEqual(profile([partial]).excluded[day.id], .incomplete)
    }

    func testFallbackCannotJoinSeparateReferenceLegsOrDriftAcrossRoutes() {
        let gap = Gap(from: day.points[23].timestamp, to: day.points[35].timestamp, reason: .signalLost)
        let source = day.replacing(gaps: [gap])
        let repeated = descent()
        XCTAssertEqual(profile([repeated], source: source).excluded[repeated.id], .route)
        let a = descent(east: 18)
        let b = descent(east: -18)
        let result = profile([a, b, day])
        XCTAssertEqual(result.traces.count, 2)
        XCTAssertEqual(result.excluded.values.first, .route)
        XCTAssertEqual(profile([b, day, a]), result)
    }

    func testAdjacentDescentCorrectionsCountSharedBoundaryOnce() {
        let edit = SegmentOverride(startPointID: day.points[20].id, endPointID: day.points[40].id, kind: .descent)
        let result = profile([day.replacing(overrides: [edit])])
        XCTAssertEqual(result.traces.first?.segmentIDs.count, 3)
        XCTAssertEqual(result.traces.first?.points.count, 61)
        XCTAssertEqual(result.medianDistanceM, 480)
        XCTAssertEqual(result.medianTurns, 0)
    }
}
