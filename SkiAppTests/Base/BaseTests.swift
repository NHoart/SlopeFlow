import XCTest

@testable import SkiApp

@MainActor final class BaseTests: XCTestCase {
    private let clock = TestClock()

    private func controller(_ repo: any SessionRepository) -> RecordingController {
        RecordingController(
            repository: repo, source: TimerSource(), filter: GPSFilter(),
            now: clock.now, ticks: clock.ticks)
    }

    func testTimerDoubleStartStop() async throws {
        let repo = InMemoryRepository(now: clock.now)
        let service = controller(repo)
        var updates = service.updates().makeAsyncIterator()
        let initial = await updates.next()
        XCTAssertEqual(initial?.state, .idle)
        try await service.start()
        do {
            try await service.start()
            XCTFail()
        } catch { XCTAssertEqual(error as? RecordingIssue, .invalidState) }
        clock.advance(to: 6)
        for _ in 0..<4 {
            if await updates.next()?.elapsedSeconds == 6 { break }
        }
        XCTAssertEqual(service.snapshot.elapsedSeconds, 6)
        XCTAssertNil(service.snapshot.lastPoint)
        let result = try await service.stop()
        XCTAssertEqual(result.endedAt, clock.now())
        XCTAssertTrue(result.points.isEmpty)
        XCTAssertEqual(service.snapshot.state, .idle)
        let saved = await repo.list()
        XCTAssertEqual(saved, [result])
    }

    func testFailedStopRetriesOriginalEnd() async throws {
        let repo = InMemoryRepository()
        let service = controller(repo)
        try await service.start()
        clock.advance(to: 3)
        await repo.simulateWriteFailure(true)
        do {
            _ = try await service.stop()
            XCTFail()
        } catch { XCTAssertEqual(service.snapshot.issue, .storage) }
        clock.advance(to: 30)
        await repo.simulateWriteFailure(false)
        let result = try await service.stop()
        XCTAssertEqual(result.endedAt, SkiFixtures.t0.addingTimeInterval(3))
    }

    func testFailedStartLeavesNoSession() async {
        let repo = InMemoryRepository()
        let model = AppModel(service: controller(repo), repository: repo)
        await model.restore()
        await repo.simulateWriteFailure(true)
        await model.start()
        XCTAssertEqual(model.issue, .storage)
        XCTAssertNil(model.recording.sessionID)
        XCTAssertEqual(model.recording.state, .idle)
    }

    func testResumeExcludesDowntime() async throws {
        let repo = InMemoryRepository([SkiFixtures.interrupted], now: clock.now)
        clock.advance(to: 90)
        let service = controller(repo)
        try await service.restore()
        XCTAssertEqual(service.snapshot.state, .interrupted)
        XCTAssertEqual(service.snapshot.elapsedSeconds, 30)
        try await service.resume()
        clock.advance(to: 95)
        let result = try await service.stop()
        XCTAssertEqual(result.gaps.first?.reason, .interrupted)
        XCTAssertEqual(result.elapsed(until: clock.now()), 35)
    }

    func testDeletionRefreshesDerivedViews() async {
        let repo = InMemoryRepository([SkiFixtures.day])
        let model = AppModel(service: controller(repo), repository: repo)
        await model.restore()
        XCTAssertEqual(model.days.count, 1)
        XCTAssertEqual(model.analysis(for: SkiFixtures.day.id), SkiFixtures.dayAnalysis)
        await model.deleteAll()
        XCTAssertTrue(model.sessions.isEmpty)
        XCTAssertTrue(model.days.isEmpty)
        XCTAssertNil(model.analysis(for: SkiFixtures.day.id))
    }
}

extension BaseTests {
    func testBackgroundCheckpointAndDiscard() async throws {
        let repo = InMemoryRepository(now: clock.now)
        let first = AppModel(service: controller(repo), repository: repo)
        await first.restore()
        await first.start()
        let id = try XCTUnwrap(first.recording.sessionID)
        clock.advance(to: 4)
        await first.background()
        let reopened = AppModel(service: controller(repo), repository: repo)
        await reopened.restore()
        XCTAssertEqual(reopened.recording.state, .interrupted)
        XCTAssertEqual(reopened.recording.elapsedSeconds, 4)
        await reopened.delete(id: id)
        XCTAssertNil(reopened.recording.sessionID)
        let stored = await repo.list()
        XCTAssertTrue(stored.isEmpty)
    }

    func testPermissionRevokedDuringRecording() async throws {
        let repo = InMemoryRepository(now: clock.now)
        let source = ReplaySource(events: SkiFixtures.denied, access: .precise)
        let service = RecordingController(
            repository: repo, source: source, filter: GPSFilter(), now: clock.now, ticks: clock.ticks)
        let states = service.updates()
        try await service.start()
        for await state in states where state.state == .interrupted {
            XCTAssertEqual(state.issue, .permission)
            break
        }
        let stored = await repo.unfinished()
        XCTAssertEqual(stored?.points, [])
        XCTAssertEqual(source.starts, 1)
    }
}
