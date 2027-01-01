import XCTest

@testable import SkiApp

final class ContractTests: XCTestCase {
    func testFixtureIntervals() {
        let points = SkiFixtures.day.points
        XCTAssertEqual(points.count, 121)
        XCTAssertEqual(points[60].speedMps, 8)
        XCTAssertEqual(points[61].speedMps, 4)
        XCTAssertEqual(points[101].speedMps, 0)
        XCTAssertEqual(points.prefix(61).reduce(0) { $0 + $1.distanceDeltaM }, 480)
        XCTAssertEqual(SkiFixtures.dayAnalysis.segments.map(\.effective), [.descent, .lift, .pause])
        XCTAssertEqual(SkiFixtures.replay.count, 121)
        XCTAssertEqual(SkiFixtures.dropout.count, 101)
        XCTAssertEqual(SkiFixtures.interrupted.points.count, 31)
    }

    @MainActor func testReplayInOrder() async throws {
        let source = ReplaySource(events: SkiFixtures.dropout)
        let stream = try source.start()
        source.stop()
        var values: [SourceEvent] = []
        for await event in stream { values.append(event) }
        XCTAssertEqual(values, SkiFixtures.dropout)
    }

    @MainActor func testDeniedBeforeStart() async {
        let source = ReplaySource(events: SkiFixtures.denied)
        let service = RecordingController(repository: InMemoryRepository(), source: source, filter: GPSFilter())
        do {
            try await service.start()
            XCTFail()
        } catch { XCTAssertEqual(error as? RecordingIssue, .permission) }
        XCTAssertEqual(source.starts, 0)
        XCTAssertNil(service.snapshot.sessionID)
    }
}
