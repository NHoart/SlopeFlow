import XCTest

@testable import SkiApp

@MainActor private final class CountdownSource: LocationSource {
    var access = Access.precise
    var fail = false
    var starts = 0
    var stops = 0
    var prepared = false
    func requestAccess() async -> Access { access }
    func prepareForCountdown(fromActivity: Bool) { prepared = true }
    func start() throws -> AsyncStream<SourceEvent> {
        if fail { throw RecordingIssue.unavailable }
        starts += 1
        return AsyncStream { _ in }
    }
    func stop() {
        prepared = false
        stops += 1
    }
}

@MainActor final class CountdownTests: XCTestCase {
    private let clock = TestClock()
    private let source = CountdownSource()
    private let motion = TurnReplay()
    private lazy var store = InMemoryRepository(now: clock.now)
    private var instant = ContinuousClock.now
    private var digits: [Int] = []
    private var confirmed: [RecordingSnapshot] = []
    private var onTick: (@MainActor (Int) async -> Void)?
    private lazy var controller = makeController()

    private func makeController() -> RecordingController {
        let countdown = RecordingCountdown(
            now: { [unowned self] in instant },
            sleep: { [unowned self] next in
                let seconds = try XCTUnwrap(controller.snapshot.countdownSeconds)
                digits.append(seconds)
                XCTAssertNil(controller.snapshot.sessionID)
                XCTAssertEqual(controller.snapshot.elapsedSeconds, 0)
                XCTAssertTrue(source.prepared)
                XCTAssertEqual(source.starts, 0)
                XCTAssertEqual(motion.starts, 0)
                XCTAssertTrue(confirmed.isEmpty)
                let open = await store.unfinished()
                XCTAssertNil(open)
                instant = next
                clock.advance(to: Double(6 - seconds))
                await onTick?(seconds)
            },
            confirm: { [unowned self] in confirmed.append(controller.snapshot) })
        return RecordingController(repository: store, source: source, filter: GPSFilter(), motion: motion,
                                   countdown: countdown, now: clock.now, ticks: clock.ticks)
    }
    private lazy var model = AppModel(service: controller, repository: store)

    func testCountdownStartsOnceAtActualTimeAndDoesNotDelayRecovery() async throws {
        await model.restore()
        onTick = { [unowned self] seconds in
            await model.start()
            await model.background()
            if seconds == 1 { clock.advance(to: 5.2) }
        }
        await model.start()
        XCTAssertEqual(digits, [5, 4, 3, 2, 1])
        let open = await store.unfinished()
        XCTAssertEqual(open?.startedAt, SkiFixtures.t0.addingTimeInterval(5.2))
        XCTAssertEqual(confirmed.map(\.state), [.recording])
        XCTAssertEqual(confirmed.first?.sessionID, open?.id)
        XCTAssertEqual(model.recording.elapsedSeconds, 0)
        XCTAssertEqual(source.starts, 1)
        XCTAssertEqual(motion.starts, 1)
        await model.start()
        XCTAssertEqual(confirmed.count, 1)
        XCTAssertNil(model.issue)
        let recovered = RecordingController(repository: store, source: ReplaySource(events: []), filter: GPSFilter(),
            countdown: RecordingCountdown(sleep: { _ in XCTFail("Resume waited") }, confirm: { XCTFail("Extra tone") }),
            now: clock.now)
        try await recovered.restore()
        XCTAssertEqual(recovered.snapshot.state, .interrupted)
        try await recovered.resume()
        XCTAssertEqual(recovered.snapshot.state, .recording)
        _ = try await recovered.stop()
    }

    private func assertNoStart(_ issue: RecordingIssue?) async {
        XCTAssertEqual(model.recording.state, .idle)
        XCTAssertNil(model.recording.sessionID)
        XCTAssertNil(model.recording.countdownSeconds)
        XCTAssertEqual(model.issue, issue)
        XCTAssertFalse(source.prepared)
        XCTAssertTrue(confirmed.isEmpty)
        XCTAssertEqual(motion.starts, 0)
        let all = await store.list()
        XCTAssertTrue(all.isEmpty)
    }

    func testCancelAndStopPreserveSelectionAndRetry() async {
        await model.restore()
        model.selectNextPiste(nil)
        onTick = { [unowned self] _ in model.cancelStart() }
        await model.start()
        await assertNoStart(nil)
        XCTAssertFalse(model.automaticNextPiste)
        onTick = { [unowned self] seconds in if seconds == 1 { await model.stop() } }
        await model.start()
        await assertNoStart(nil)
        XCTAssertFalse(model.automaticNextPiste)
        onTick = nil
        await model.start()
        XCTAssertEqual(confirmed.count, 1)
        await model.stop()
        XCTAssertEqual(model.sessions.count, 1)
    }

    func testDeniedBeforeAndDuringCountdown() async {
        await model.restore()
        source.access = .denied
        await model.start()
        await assertNoStart(.permission)
        XCTAssertTrue(digits.isEmpty)
        source.access = .precise
        onTick = { [unowned self] _ in source.access = .restricted }
        await model.start()
        await assertNoStart(.permission)
        XCTAssertEqual(digits, [5])
    }

    func testSourceAndWriteFailuresStaySilent() async {
        await model.restore()
        source.fail = true
        await model.start()
        await assertNoStart(.unavailable)
        source.fail = false
        await store.simulateWriteFailure(true)
        await model.start()
        await assertNoStart(.storage)
        XCTAssertEqual(source.starts, 0)
    }

    func testSuspensionAndUnsupportedBackgroundCancelWithoutCatchUp() async {
        await model.restore()
        onTick = { [unowned self] _ in instant += .seconds(15) }
        await model.start()
        await assertNoStart(.startInterrupted)
        onTick = { [unowned self] _ in model.enteredBackground() }
        await model.start()
        await assertNoStart(.startInterrupted)
    }

    func testSystemSoundLoadsFromAppBundle() {
        XCTAssertNotNil(RecordingStartSignal.sound)
    }
}
