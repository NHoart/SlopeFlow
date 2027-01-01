import XCTest

@testable import SkiApp

@MainActor final class RepositoryTests: XCTestCase {
    private func folder() -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testRoundTripAndDeletion() async throws {
        let url = folder()
        let repo = FileSessionRepository(directory: url)
        try await repo.save(SkiFixtures.day)
        try await repo.save(SkiFixtures.interrupted)
        let reopened = FileSessionRepository(directory: url)
        let loaded = try await reopened.load(id: SkiFixtures.day.id)
        XCTAssertEqual(loaded, SkiFixtures.day)
        let open = try await reopened.unfinished()
        XCTAssertEqual(open, SkiFixtures.interrupted)
        try await reopened.delete(id: SkiFixtures.day.id)
        let rest = try await reopened.list()
        XCTAssertEqual(rest, [SkiFixtures.interrupted])
        try await reopened.deleteAll()
        let empty = try await reopened.list()
        XCTAssertTrue(empty.isEmpty)
    }

    func testPreservesBadVersionAndInvalidJSON() async throws {
        let url = folder()
        let repo = FileSessionRepository(directory: url)
        let session = SkiFixtures.day
        try await repo.save(session)
        let path = url.appending(path: session.id.uuidString + ".json")
        let bytes = try Data(contentsOf: path)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        XCTAssertEqual(object["checkpointAt"] as? Double, 1_768_467_720_000)
        object["schemaVersion"] = 2
        for data in [try JSONSerialization.data(withJSONObject: object), Data("invalid".utf8)] {
            try data.write(to: path)
            do {
                _ = try await repo.list()
                XCTFail()
            } catch { XCTAssertEqual(error as? RecordingIssue, .corruptData) }
            do {
                try await repo.save(session)
                XCTFail()
            } catch { XCTAssertEqual(error as? RecordingIssue, .corruptData) }
            XCTAssertEqual(try Data(contentsOf: path), data)
        }
    }

    func testRestartEndsAtCheckpoint() async throws {
        let url = folder()
        let clock = TestClock()
        clock.advance(to: 38)
        let repo = FileSessionRepository(directory: url, now: clock.now)
        try await repo.save(SkiFixtures.interrupted)
        clock.advance(to: 100)
        let reopened = FileSessionRepository(directory: url, now: clock.now)
        let source = ReplaySource(events: [])
        let service = RecordingController(
            repository: reopened, source: source, filter: GPSFilter(), now: clock.now)
        try await service.restore()
        XCTAssertEqual(source.starts, 0)
        XCTAssertEqual(service.snapshot.elapsedSeconds, 38)
        let result = try await service.stop()
        XCTAssertEqual(result.endedAt, SkiFixtures.t0.addingTimeInterval(38))
        XCTAssertEqual(source.starts, 0)
    }

    func testSecondOpenRejected() async throws {
        let repo = FileSessionRepository(directory: folder())
        try await repo.save(SkiFixtures.interrupted)
        let service = RecordingController(repository: repo, source: TimerSource(), filter: GPSFilter())
        do {
            try await service.start()
            XCTFail()
        } catch { XCTAssertEqual(error as? RecordingIssue, .invalidState) }
        let open = try await repo.unfinished()
        XCTAssertEqual(open, SkiFixtures.interrupted)
    }
}
