import AppIntents
import XCTest

@testable import SkiApp

@MainActor final class RecordingCommandTests: XCTestCase {
    private let store = InMemoryRepository()
    private var source = ReplaySource(events: [])
    private var instant = ContinuousClock.now
    private var signals: [String] = []
    private var onTick: (@MainActor () async -> Void)?
    private lazy var countdown = RecordingCountdown(
        now: { [unowned self] in instant },
        sleep: { [unowned self] next in
            instant = next
            await onTick?()
        },
        confirm: { [unowned self] in signals.append("start") },
        confirmStop: { [unowned self] in signals.append("stop") },
        confirmCancel: { [unowned self] in signals.append("cancel") })
    private lazy var controller = RecordingController(
        repository: store, source: source, filter: GPSFilter(), countdown: countdown,
        now: { SkiFixtures.t0 })
    private lazy var model = AppModel(service: controller, repository: store)

    private func check(_ command: RecordingCommand, _ expected: RecordingReply,
                       file: StaticString = #filePath, line: UInt = #line) async {
        let reply = await model.recordingCommand(command) { true }
        XCTAssertEqual(reply, expected, file: file, line: line)
    }

    func testColdStartSharesRestoreAndRejectsDuplicateAndStaleStop() async throws {
        let ui = Task { await model.restore() }
        onTick = { [unowned self] in await check(.start, .countingDown) }
        await check(.start, .started)
        await ui.value
        let first = try XCTUnwrap(model.recording.sessionID)
        await check(.start, .alreadyRunning)
        XCTAssertEqual(source.starts, 1)
        await check(.stop, .saved)
        await check(.stop, .inactive)
        await check(.toggle, .justFinished)
        await check(.start, .started)
        let second = try XCTUnwrap(model.recording.sessionID)
        XCTAssertNotEqual(first, second)
        let stale = await model.stopRecording(sessionID: first)
        XCTAssertEqual(stale, .stale)
        XCTAssertEqual(controller.snapshot.sessionID, second)
        let saved = await model.stopRecording(sessionID: second)
        XCTAssertEqual(saved, .saved)
        XCTAssertEqual(Set(model.sessions.map(\.id)), [first, second])
        XCTAssertEqual(signals, ["start", "stop", "start", "stop"])
    }

    func testToggleCancelsCountdownFromUIAndStopCancelsIntent() async {
        await model.restore()
        model.selectNextPiste(nil)
        onTick = { [unowned self] in await check(.toggle, .cancelled) }
        await model.start()
        XCTAssertFalse(model.automaticNextPiste)
        await check(.toggle, .justFinished)
        onTick = { [unowned self] in await check(.stop, .cancelled) }
        await check(.start, .cancelled)
        XCTAssertEqual(signals, ["cancel", "cancel"])
        XCTAssertEqual(source.starts, 0)
        let all = await store.list()
        XCTAssertTrue(all.isEmpty)
    }

    func testColdRecoveryRequiresExplicitChoiceEvenWithCorrectID() async throws {
        let ride = SkiFixtures.interrupted
        try await store.save(ride)
        await check(.toggle, .recovery)
        await check(.stop, .recovery)
        await check(.start, .recovery)
        let rejected = await model.stopRecording(sessionID: ride.id)
        XCTAssertEqual(rejected, .stale)
        let stored = await store.unfinished()
        XCTAssertEqual(stored, ride)
        XCTAssertEqual(source.starts, 0)
        XCTAssertTrue(signals.isEmpty)
        await model.resume()
        await check(.stop, .saved)
        XCTAssertEqual(model.sessions.first?.id, ride.id)
    }

    func testPermissionAndForegroundErrorsNeverConfirm() async {
        source = ReplaySource(events: SkiFixtures.denied)
        let blocked = await model.recordingCommand(.toggle) { false }
        XCTAssertEqual(blocked, .openApp)
        await check(.start, .permission)
        XCTAssertTrue(signals.isEmpty)
        XCTAssertEqual(source.starts, 0)
        XCTAssertEqual(model.issue, .permission)
    }

    func testFailedFinalWriteRequiresManualRetry() async {
        await store.simulateWriteFailure(true)
        await check(.start, .loadFailed)
        XCTAssertTrue(signals.isEmpty)
        await store.simulateWriteFailure(false)
        await check(.toggle, .started)
        await store.simulateWriteFailure(true)
        await check(.toggle, .saveFailed)
        await check(.stop, .saveFailed)
        XCTAssertEqual(signals, ["start"])
        XCTAssertEqual(model.recording.state, .failed)
        await store.simulateWriteFailure(false)
        await model.stop()
        XCTAssertEqual(signals, ["start", "stop"])
        XCTAssertEqual(model.sessions.count, 1)
    }

    func testStopInAutomaticPauseAndMovingTime() async throws {
        source = ReplaySource(events: SkiFixtures.replay)
        await check(.toggle, .started)
        let last = try XCTUnwrap(SkiFixtures.day.points.last?.timestamp)
        for _ in 0..<5000 {
            if controller.snapshot.lastPoint?.timestamp == last { break }
            await Task.yield()
        }
        XCTAssertEqual(controller.snapshot.lastPoint?.timestamp, last)
        await check(.toggle, .saved)
        let ride = try XCTUnwrap(model.sessions.first)
        let result = try XCTUnwrap(model.analysis(for: ride.id))
        XCTAssertEqual(model.pendingPisteSession?.id, ride.id)
        XCTAssertEqual(result.segments.last?.effective, .pause)
        // The real filter smooths altitude at the descent/lift boundary.
        // Compare with the filtered replay, not the preclassified day fixture.
        var filter = GPSFilter()
        let filtered = SkiFixtures.day.replacing(points: SkiFixtures.replay.compactMap { event in
            guard case .sample(let sample, let received) = event else { return nil }
            return filter.accept(sample, receivedAt: received)
        })
        let reference = SkiAnalyzer().analyze(filtered).metrics
        XCTAssertEqual(result.metrics.rideSeconds, reference.rideSeconds)
        XCTAssertEqual(result.metrics.distanceM, reference.distanceM, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(result.metrics.averageMps), try XCTUnwrap(reference.averageMps), accuracy: 0.001)
        XCTAssertEqual(result.metrics.confirmedMaxMps, reference.confirmedMaxMps)
        XCTAssertEqual(result.metrics.rideSeconds, 59)
        XCTAssertEqual(ride.elapsed(until: try XCTUnwrap(ride.endedAt)), 120)
    }

    func testShortcutDefinitions() {
        XCTAssertEqual(RecordingShortcuts.appShortcuts.count, 2)
        XCTAssertEqual(String(localized: ToggleRecordingIntent.title), "SlopeFlow Aufnahme umschalten")
        XCTAssertEqual(StopRecordingIntent.authenticationPolicy, .requiresLocalDeviceAuthentication)
    }
}
