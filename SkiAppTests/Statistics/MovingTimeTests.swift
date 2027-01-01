import XCTest

@testable import SkiApp

final class MovingTimeTests: XCTestCase {
    private let analyzer = SkiAnalyzer()

    private func ride(
        _ speeds: [Double?], start: Date = SkiFixtures.t0, delayedAt: Int? = nil,
        poorAt: Int? = nil, zeroAt: Int? = nil, override: Bool = true
    ) -> SkiSession {
        var north = 0.0
        let points = ([speeds.first ?? nil] + speeds).enumerated().map { i, speed in
            let step = i == 0 ? 0 : (speed ?? 0)
            north += step
            let time = Double(i) + (i >= (delayedAt ?? .max) ? 4 : 0)
            return TrackPoint(
                id: UUID(), timestamp: start.addingTimeInterval(time),
                latitude: 47 + north / 111_195, longitude: 11,
                horizontalAccuracyM: i == poorAt ? 13 : 2,
                altitudeM: 1800 - north / 8, verticalAccuracyM: 1,
                speedMps: i == zeroAt ? 0 : speed, speedAccuracyMps: speed == nil ? nil : 0.2,
                distanceDeltaM: step < 0.8 || i == zeroAt ? 0 : step,
                altitudeDeltaM: i == 0 ? nil : -step / 8, startsLeg: i == 0)
        }
        let edit = SegmentOverride(startPointID: points[0].id, endPointID: points.last!.id, kind: .descent)
        return SkiSession(
            id: UUID(), startedAt: start, endedAt: points.last!.timestamp, timeZoneID: "Europe/Zurich",
            points: points, gaps: [], overrides: override ? [edit] : [])
    }

    func testWaitingAtBothEndsAndNoMotion() {
        let session = ride([nil, 0, 0, 8, 8, 8, 0, 0, nil])
        let result = analyzer.analyze(session).metrics
        XCTAssertEqual(session.elapsed(until: session.endedAt!), 9)
        XCTAssertEqual(result.rideSeconds, 3)
        XCTAssertEqual(result.distanceM, 24)
        XCTAssertEqual(result.averageMps, 8)
        XCTAssertEqual(analyzer.days([session]).first?.metrics, result)
        let still = analyzer.analyze(ride([0, 0, nil, 0])).metrics
        XCTAssertEqual(still.rideSeconds, 0)
        XCTAssertNil(still.averageMps)
    }

    func testOnlyConfirmedTimeBetweenStillFixesRemovedOnceAcrossCorrections() {
        let session = ride([8, 8, 0, 0, 0, 0, 8, 8])
        let split = [0..<4, 4..<8].map {
            SegmentOverride(startPointID: session.points[$0.lowerBound].id,
                            endPointID: session.points[$0.upperBound].id, kind: .descent)
        }
        for trip in [session, session.replacing(overrides: split)] {
            let result = analyzer.analyze(trip)
            XCTAssertEqual(result.metrics.rideSeconds, 8 - 3)
            XCTAssertEqual(result.metrics.averageMps, 32.0 / 5)
            XCTAssertEqual(result.metrics.confirmedMaxMps, 8)
            XCTAssertEqual(analyzer.days([trip]).first?.metrics, result.metrics)
            XCTAssertEqual(DescentStop.detect(in: trip.legs, segments: result.segments,
                                              overrides: trip.overrides).map(\.seconds), [3])
        }
        XCTAssertEqual(analyzer.analyze(ride([8, 0, 0, 0, 8])).metrics.rideSeconds, 5)
    }

    func testSlowGlideAndSingleZeroDoNotMakeAStop() {
        let gliding = ride([0, 0.4, 0.4, 8, 0.4, 0.4, 0.4, 0.4, 8, 0.4, 0], zeroAt: 6)
        let result = analyzer.analyze(gliding).metrics
        XCTAssertEqual(result.rideSeconds, 9)
        XCTAssertEqual(result.averageMps, 16.0 / 9)
        let slow = analyzer.analyze(ride([0.4, 0.4, 0.4])).metrics
        XCTAssertEqual(slow.rideSeconds, 3)
        XCTAssertNil(slow.averageMps)
    }

    func testAutomaticDescentSurvivesMeasuredGlideAndContradictoryZero() {
        let trip = ride(Array(repeating: 8, count: 10) + [0.4, 0.4, 0.4, 0.4]
                        + Array(repeating: 8, count: 10), zeroAt: 17, override: false)
        let result = analyzer.analyze(trip)
        XCTAssertEqual(result.segments.map(\.effective), [.descent])
        XCTAssertEqual(result.metrics.rideSeconds, 24)
        XCTAssertEqual(result.metrics.distanceM, 152)
    }

    func testPoorFixAndSparseIntervalDoNotInflateAverage() {
        for (session, expected) in [(ride([8, 8, 8, 8], poorAt: 2), 2.0),
                                    (ride([8, 8, 8, 8], delayedAt: 2), 3.0)] {
            let result = analyzer.analyze(session).metrics
            XCTAssertEqual(result.rideSeconds, expected)
            XCTAssertEqual(result.averageMps, 8)
            XCTAssertEqual(result.distanceM, 32)
            XCTAssertEqual(analyzer.days([session]).first?.metrics, result)
        }
    }

    func testGapResetsEvidenceAndCannotConfirmAStop() {
        let trip = ride([8, 8, 0, 0, 0, 0, 8, 8])
        let gap = Gap(from: trip.points[4].timestamp, to: trip.points[5].timestamp, reason: .signalLost)
        let edits = [0..<4, 5..<8].map {
            SegmentOverride(startPointID: trip.points[$0.lowerBound].id,
                            endPointID: trip.points[$0.upperBound].id, kind: .descent)
        }
        let split = trip.replacing(gaps: [gap], overrides: edits)
        let result = analyzer.analyze(split)
        XCTAssertEqual(result.metrics.rideSeconds, 4)
        XCTAssertEqual(result.metrics.averageMps, 8)
        XCTAssertTrue(DescentStop.detect(in: split.legs, segments: result.segments, overrides: edits).isEmpty)
    }

    func testMidnightInsideStopIsSplitAfterTiming() {
        let midnight = ISO8601DateFormatter().date(from: "2026-01-15T23:00:00Z")!
        let trip = ride([0, 8, 8, 0, 0, 0, 0, 8, 8, 0], start: midnight.addingTimeInterval(-5.5))
        let days = analyzer.days([trip])
        XCTAssertEqual(days.map { $0.metrics.rideSeconds }, [2, 3])
        XCTAssertEqual(days.map { $0.metrics.averageMps }, [8, 16.0 / 3])
        XCTAssertEqual(days.map { $0.metrics.runCount }, [0, 1])
        XCTAssertEqual(analyzer.analyze(trip).metrics.rideSeconds, 5)
    }

    func testProfileUsesMovingSampleAndRejectsElapsedOrIncompleteAnalysis() throws {
        let trip = ride([0, 0] + Array(repeating: 8, count: 10) + [0, 0, 0, 0]
                        + Array(repeating: 8, count: 10) + [0, 0])
        let analysis = analyzer.analyze(trip)
        let trace = try PisteProfile.extract(trip, analysis: analysis)
        XCTAssertEqual(trace.seconds, 21)
        XCTAssertEqual(trace.distanceM, 160)
        XCTAssertEqual(trace.points, trip.points)
        let piste = Piste(id: UUID(), name: "Nord", referenceRoute: [trip.points.map {
            .init(latitude: $0.latitude, longitude: $0.longitude)
        }])
        let profile = PisteProfile.calculate(for: piste, sessions: [trip.assigned(to: piste.id)], analyzer: analyzer)
        XCTAssertEqual(profile.medianSeconds, 21)
        XCTAssertEqual(profile.averageMps, 160.0 / 21)
        for seconds in [28.0, 20.0] {
            let wrong = Metrics(rideSeconds: seconds, distanceM: 160, descentM: 20,
                                ascentM: nil, averageMps: 160 / seconds, confirmedMaxMps: 8, runCount: 1)
            XCTAssertThrowsError(try PisteProfile.extract(
                trip, analysis: Analysis(segments: analysis.segments, metrics: wrong)))
        }
        let short = ride([0, 0] + Array(repeating: 8, count: 15) + [0, 0])
        XCTAssertThrowsError(try PisteProfile.extract(short, analysis: analyzer.analyze(short)))
    }
}
