import XCTest

@testable import SkiApp

final class PresentationTests: XCTestCase {
    let day = SkiFixtures.day
    let size = CGSize(width: 300, height: 200)

    func testOfflineEmptySingleAndRepeated() {
        XCTAssertTrue(RouteProjection.fit([], in: size).isEmpty)
        let point = day.points[0]
        let center = CGPoint(x: 150, y: 100)
        XCTAssertEqual(RouteProjection.fit([[point]], in: size), [[center]])
        XCTAssertEqual(RouteProjection.fit([[point, point]], in: size), [[center, center]])
    }

    func testNorthUpAndProportional() {
        let a = day.points[0]
        let b = TrackPoint(
            id: day.points[1].id, timestamp: day.points[1].timestamp,
            latitude: a.latitude + 0.001, longitude: a.longitude + 0.001,
            horizontalAccuracyM: 2, altitudeM: nil, verticalAccuracyM: nil,
            speedMps: nil, speedAccuracyMps: nil, distanceDeltaM: 0,
            altitudeDeltaM: nil, startsLeg: false)
        let points = RouteProjection.fit([[a, b]], in: size)[0]
        XCTAssertEqual(points[0].y, 200, accuracy: 0.01)
        XCTAssertEqual(points[1].y, 0, accuracy: 0.01)
        XCTAssertEqual(points[1].x - points[0].x, 200 * cos(47 * .pi / 180), accuracy: 0.01)
    }

    func testGapsInRouteAndCharts() {
        let points = day.points.filter {
            $0.timestamp <= day.points[20].timestamp || $0.timestamp >= day.points[41].timestamp
        }
        let legs = day.replacing(points: points).legs
        XCTAssertEqual(RouteProjection.fit(legs, in: size).map(\.count), [21, 80])
        let gap = Gap(from: day.points[3].timestamp, to: day.points[4].timestamp, reason: .interrupted)
        XCTAssertEqual(day.replacing(gaps: [gap]).legs.map(\.count), [4, 117])
        let values = SeriesPoint.plot(legs, from: day.startedAt) {
            $0.id == self.day.points[1].id ? nil : $0.speedMps
        }
        XCTAssertEqual(Set(values.map(\.series)).count, 3)
        XCTAssertTrue(values[0].isolated)
        XCTAssertEqual(values.count, 100)
        XCTAssertTrue(SeriesPoint.plot(legs, from: day.startedAt) { _ in nil }.isEmpty)
    }

    func testLiveSignalAndUnits() {
        func sample(_ signal: Signal) -> RecordingSnapshot {
            RecordingSnapshot(
                state: .recording, access: .reduced, signal: signal, sessionID: day.id,
                elapsedSeconds: 30, lastPoint: day.points[0], issue: nil)
        }
        XCTAssertNil(sample(.lost).livePoint)
        XCTAssertTrue(sample(.lost).signalText.contains("verloren"))
        XCTAssertNil(sample(.waiting).livePoint)
        XCTAssertEqual(measurement(sample(.valid).livePoint?.speedMps, factor: 3.6, digits: 1), "28,8")
        XCTAssertEqual(measurement(SkiFixtures.dayAnalysis.metrics.distanceM, factor: 0.001, digits: 2), "0,48")
        XCTAssertEqual(measurement(nil), "–")
        XCTAssertEqual(duration(3601), "01:00:01")
    }

    @MainActor func testCorrectionAndResetWithStableBoundaries() async {
        // Phase B's fixture analyzer only matches the unedited session.
        struct FixedBoundaries: SessionAnalyzer {
            func analyze(_ session: SkiSession) -> Analysis { SkiFixtures.dayAnalysis }
            func days(_ sessions: [SkiSession]) -> [DaySummary] { [] }
        }
        let repository = InMemoryRepository([day])
        let service = RecordingController(repository: repository, source: TimerSource(), filter: GPSFilter())
        let model = AppModel(service: service, repository: repository, analyzer: FixedBoundaries())
        await model.restore()
        let segment = SkiFixtures.dayAnalysis.segments[0]
        await model.correct(sessionID: day.id, segmentID: segment.id, kind: .pause)
        XCTAssertEqual(model.sessions.first?.overrides.first?.kind, .pause)
        await model.correct(sessionID: day.id, segmentID: segment.id, kind: nil)
        XCTAssertNil(model.issue)
        XCTAssertEqual(model.sessions, [day])
    }
}
