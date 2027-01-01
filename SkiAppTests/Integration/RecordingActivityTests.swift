import AppIntents
import XCTest

@testable import SkiApp

@MainActor private final class TestActivity: RecordingActivityHandle {
    let sessionID: UUID
    var isActive = true
    var isPending = false
    var current: RecordingContent { states.last! }
    var states: [RecordingContent]
    var ends = 0

    init(_ id: UUID, _ state: RecordingContent) {
        sessionID = id
        states = [state]
    }

    func update(_ state: RecordingContent) async { states.append(state) }
    func end() async {
        isActive = false
        isPending = false
        ends += 1
    }
}

@MainActor final class RecordingActivityTests: XCTestCase {
    private var foreground = true
    private var enabled = true
    private var activities: [TestActivity] = []
    private let store = InMemoryRepository()
    private let source = ReplaySource(events: [])
    private var instant = ContinuousClock.now
    private var tick: (@MainActor () async -> Void)?
    private func advance(_ next: ContinuousClock.Instant) async {
        instant = next
        await Task.yield()
        await tick?()
    }

    private lazy var countdown = RecordingCountdown(
        now: { [unowned self] in instant },
        sleep: { [unowned self] next in
            await advance(next)
        }, confirm: {}, confirmStop: {}, confirmCancel: {})
    private lazy var controller = RecordingController(
        repository: store, source: source, filter: GPSFilter(), countdown: countdown,
        now: { SkiFixtures.t0 })
    private lazy var live = RecordingLiveActivity(
        existing: activities, enabled: { [unowned self] in enabled },
        foreground: { [unowned self] in foreground },
        request: { [unowned self] id, state in
            let item = TestActivity(id, state)
            activities.append(item)
            return item
        })
    private lazy var model = AppModel(service: controller, repository: store, activity: live)

    func testBoundStopDoubleTapAndDelayedCommands() async throws {
        await model.restore()
        await model.start()
        await live.flush()
        let id = try XCTUnwrap(model.recording.sessionID)
        let item = try XCTUnwrap(activities.first)
        XCTAssertEqual(item.sessionID, id)
        XCTAssertEqual(item.states.first?.phase, .countdown)
        XCTAssertEqual(item.states.last?.action, .stop)
        XCTAssertEqual(activities.count, 1)
        XCTAssertFalse(RecordingActivityIntent.isDiscoverable)
        XCTAssertFalse(RecordingActivityIntent.openAppWhenRun)
        XCTAssertEqual(RecordingActivityIntent.authenticationPolicy, .requiresLocalDeviceAuthentication)
        await model.handleActivity(.cancel, sessionID: id)
        XCTAssertEqual(model.recording.state, .recording)
        foreground = false
        let first = Task { await model.handleActivity(.stop, sessionID: id) }
        await model.handleActivity(.stop, sessionID: id)
        await first.value
        XCTAssertEqual(item.ends, 1)
        let saved = await store.load(id: id)
        XCTAssertNotNil(saved?.endedAt)
        XCTAssertEqual(model.sessions.map(\.id), [id])
        foreground = true
        await model.start()
        await model.handleActivity(.stop, sessionID: id)
        await model.handleActivity(.retry, sessionID: id)
        XCTAssertNotEqual(model.recording.sessionID, id)
        XCTAssertEqual(model.recording.state, .recording)
        XCTAssertEqual(activities.count, 2)
        await model.stop()
    }

    func testFailedStopKeepsRetryUntilPersisted() async throws {
        await model.restore()
        await model.start()
        let id = try XCTUnwrap(model.recording.sessionID)
        let item = try XCTUnwrap(activities.first)
        await store.simulateWriteFailure(true)
        await model.handleActivity(.stop, sessionID: id)
        XCTAssertTrue(item.isActive)
        XCTAssertEqual(item.states.last?.phase, .saveFailed)
        XCTAssertEqual(item.states.last?.action, .retry)
        await store.simulateWriteFailure(false)
        await model.handleActivity(.stop, sessionID: id)
        await model.handleActivity(.retry, sessionID: UUID())
        XCTAssertEqual(model.recording.state, .failed)
        await model.handleActivity(.retry, sessionID: id)
        await model.handleActivity(.retry, sessionID: id)
        XCTAssertEqual(item.ends, 1)
        XCTAssertEqual(model.sessions.map(\.id), [id])
    }

    func testDisabledBackgroundAndDismissalNeverControlRecorder() async throws {
        enabled = false
        await model.restore()
        await model.start()
        XCTAssertTrue(model.activityUnavailable)
        XCTAssertTrue(activities.isEmpty)
        XCTAssertEqual(model.recording.state, .recording)
        await model.stop()
        enabled = true
        foreground = false
        await model.start()
        XCTAssertTrue(activities.isEmpty)
        foreground = true
        model.becameActive()
        let item = try XCTUnwrap(activities.first)
        item.isActive = false
        model.becameActive()
        XCTAssertEqual(activities.count, 1)
        XCTAssertEqual(model.recording.state, .recording)
        await model.stop()
        XCTAssertEqual(model.sessions.count, 2)
    }

    func testCountdownCancelAndInitialWriteFailure() async throws {
        await model.restore()
        tick = {
            try? await Task.sleep(for: .seconds(1))
        }
        let starting = Task { await model.start() }
        for _ in 0..<5000 {
            if !activities.isEmpty { break }
            await Task.yield()
        }
        let id = try XCTUnwrap(activities.first?.sessionID)
        await model.handleActivity(.cancel, sessionID: UUID())
        XCTAssertEqual(controller.snapshot.countdownID, id)
        await model.handleActivity(.cancel, sessionID: id)
        await starting.value
        await live.flush()
        let item = try XCTUnwrap(activities.first)
        XCTAssertEqual(item.states.first?.action, .cancel)
        XCTAssertEqual(item.ends, 1)
        XCTAssertEqual(source.starts, 0)
        tick = nil
        await store.simulateWriteFailure(true)
        await model.start()
        await live.flush()
        XCTAssertEqual(activities.count, 2)
        XCTAssertEqual(activities.last?.ends, 1)
        XCTAssertEqual(model.recording.state, .idle)
        XCTAssertTrue(model.sessions.isEmpty)
    }

    func testRestoreMatchesOnlyOpenRideAndRequiresExplicitResume() async throws {
        let session = SkiFixtures.interrupted
        try await store.save(session)
        let stale = TestActivity(UUID(), .init(phase: .recording))
        let current = TestActivity(session.id, .init(phase: .recording))
        activities = [stale, current]
        await model.handleActivity(.stop, sessionID: session.id)
        XCTAssertEqual(stale.ends, 1)
        XCTAssertEqual(current.states.last?.phase, .interrupted)
        XCTAssertNil(current.states.last?.action)
        XCTAssertEqual(model.recording.state, .interrupted)
        await model.resume()
        await live.flush()
        XCTAssertEqual(current.states.last?.action, .stop)
        await model.handleActivity(.stop, sessionID: session.id)
        XCTAssertEqual(current.ends, 1)
        XCTAssertEqual(model.sessions.map(\.id), [session.id])
    }

    func testPauseShowsOnlyMeasuredDownhillTimeAndStillStops() async throws {
        await model.restore()
        await model.start()
        for event in SkiFixtures.replay { source.send(event) }
        for _ in 0..<5000 {
            if model.estimate?.kind == .pause { break }
            await Task.yield()
        }
        await live.flush()
        let item = try XCTUnwrap(activities.first)
        XCTAssertEqual(item.states.last?.phase, .pause)
        XCTAssertEqual(item.states.last?.rideSeconds, 59)
        let count = item.states.count
        for _ in 0..<100 { live.sync(controller.snapshot, estimate: model.estimate) }
        await live.flush()
        XCTAssertEqual(item.states.count, count)
        await model.handleActivity(.stop, sessionID: item.sessionID)
        XCTAssertEqual(model.lastRunSummary?.metrics.rideSeconds, 59)
        XCTAssertEqual(item.ends, 1)
    }
}

@MainActor final class SkiDayTests: XCTestCase {
    private var local: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }()
    private lazy var now = local.date(from: DateComponents(year: 2026, month: 3, day: 28, hour: 10))!
    private var active = true
    private var enabled = true
    private var cards: [TestActivity] = []
    private let preferences = UserDefaults(suiteName: UUID().uuidString)!
    private let store = InMemoryRepository()
    private var source = ReplaySource(events: SkiFixtures.movingReplay)
    private var instant = ContinuousClock.now
    private var confirmations = 0
    private var ticks = 0
    private var onTick: (() async -> Void)?

    private func makeLive(planning: Bool = true) -> RecordingLiveActivity {
        let schedule: RecordingLiveActivity.Schedule = { [unowned self] ticket, state, date in
            XCTAssertEqual(date, state.window?.start)
            XCTAssertGreaterThan(date, now)
            let item = TestActivity(ticket, state)
            item.isPending = true
            item.isActive = false
            cards.append(item)
            return item
        }
        return RecordingLiveActivity(
            existing: cards, enabled: { [unowned self] in enabled }, foreground: { [unowned self] in active },
            preferences: preferences, schedule: planning ? schedule : nil,
            clock: { [unowned self] in now }, calendar: { [unowned self] in local },
            request: { [unowned self] id, state in
                let item = TestActivity(id, state)
                cards.append(item)
                return item
            })
    }

    private func makeModel(_ live: RecordingLiveActivity) -> AppModel {
        let countdown = RecordingCountdown(
            now: { [unowned self] in instant },
            sleep: { [unowned self] next in
                ticks += 1
                instant = next
                await onTick?()
            }, confirm: { [unowned self] in confirmations += 1 }, confirmStop: {}, confirmCancel: {})
        let service = RecordingController(repository: store, source: source, filter: GPSFilter(),
                                          countdown: countdown, now: { SkiFixtures.t0 })
        return AppModel(service: service, repository: store, activity: live)
    }

    func testLocalBoundariesTravelAndBothClockChanges() throws {
        for (month, day, hours) in [(3, 28, 23), (10, 24, 25), (12, 31, 24)] {
            let start = try XCTUnwrap(local.date(from: DateComponents(year: 2026, month: month, day: day, hour: 10)))
            let window = SkiDayWindow(day: start, calendar: local)
            let ready = RecordingContent(phase: .ready, actionID: UUID(), window: window)
            XCTAssertEqual(window.start, start)
            XCTAssertEqual(window.next(after: start.addingTimeInterval(-1), calendar: local), window)
            XCTAssertEqual(window.next(after: start, calendar: local).start.timeIntervalSince(start), Double(hours * 3600))
            XCTAssertTrue(ready.canShowStart(at: start, stale: false, calendar: local))
            XCTAssertFalse(ready.canShowStart(at: start, stale: true, calendar: local))
            XCTAssertFalse(window.contains(start.addingTimeInterval(-1)))
            XCTAssertTrue(window.contains(start.addingTimeInterval(21599)))
            XCTAssertFalse(ready.canShowStart(at: start.addingTimeInterval(21600), stale: false, calendar: local))
            var newZone = local
            newZone.timeZone = TimeZone(identifier: "Asia/Tokyo")!
            XCTAssertFalse(ready.canShowStart(at: start, stale: false, calendar: newZone))
        }
    }

    func testPendingPromotionColdIntentReopenAndDisable() async throws {
        now.addTimeInterval(-30)
        let first = makeLive()
        let settings = makeModel(first)
        await settings.restore()
        XCTAssertFalse(settings.skiDayEnabled)
        settings.setSkiDay(true)
        settings.becameActive()
        XCTAssertEqual(cards.count, 1)
        let card = try XCTUnwrap(cards.first)
        XCTAssertTrue(card.isPending)
        XCTAssertEqual(source.starts, 0)
        let live = makeLive()
        let model = makeModel(live)
        XCTAssertTrue(model.skiDayEnabled)
        active = false
        now.addTimeInterval(30)
        card.isActive = true
        card.isPending = false
        await model.handleActivity(.start, sessionID: card.sessionID)
        XCTAssertEqual(cards.count, 2)
        XCTAssertTrue(cards[1].isPending)
        let id = try XCTUnwrap(model.recording.sessionID)
        XCTAssertEqual(card.current.actionID, id)
        active = true
        model.becameActive()
        model.setSkiDay(false)
        await live.flush()
        XCTAssertEqual(cards[1].ends, 1)
        XCTAssertEqual(card.ends, 0)
        XCTAssertEqual(model.recording.state, .recording)
        await model.handleActivity(.stop, sessionID: id)
        XCTAssertEqual(card.ends, 1)
        XCTAssertFalse(makeLive().skiDay)
    }

    func testRepeatedStartsStopsAndPendingPistesOnOneCard() async throws {
        let live = makeLive()
        let model = makeModel(live)
        await model.restore()
        model.setSkiDay(true)
        let card = try XCTUnwrap(cards.first(where: { $0.isActive }))
        let original = card.sessionID
        active = false
        var previousID: UUID?
        for run in 1...2 {
            let ticket = try XCTUnwrap(card.current.actionID)
            onTick = {
                await model.handleActivity(.start, sessionID: ticket)
            }
            await model.handleActivity(.start, sessionID: ticket)
            let id = try XCTUnwrap(model.recording.sessionID)
            XCTAssertNotEqual(id, previousID)
            XCTAssertEqual(card.current.actionID, id)
            XCTAssertEqual(ticks, run * 5)
            XCTAssertEqual(confirmations, run)
            if let previousID { await model.handleActivity(.stop, sessionID: previousID) }
            XCTAssertEqual(model.recording.state, .recording)
            for _ in 0..<5000 {
                if model.estimate?.seconds == 40 { break }
                await Task.yield()
            }
            await model.handleActivity(.stop, sessionID: id)
            previousID = id
            await model.handleActivity(.stop, sessionID: id)
            await model.handleActivity(.start, sessionID: original)
            XCTAssertEqual(source.starts, run)
            XCTAssertEqual(card.current.phase, .ready)
            XCTAssertNotEqual(card.current.actionID, ticket)
            XCTAssertEqual(card.ends, 0)
            XCTAssertEqual(model.sessions.filter(\.needsPisteChoice).count, run)
            XCTAssertEqual(model.analysis(for: id)?.metrics.rideSeconds, 40)
        }
        onTick = nil
        let restored = makeModel(makeLive())
        await restored.restore()
        XCTAssertEqual(restored.sessions.filter(\.needsPisteChoice).count, 2)
        XCTAssertEqual(cards.count, 2)
    }

    func testEndOfWindowPreservesRunAndRejectsLateStart() async throws {
        let live = makeLive(planning: false)
        let model = makeModel(live)
        await model.restore()
        model.setSkiDay(true)
        XCTAssertTrue(model.skiDayStatus.contains("iOS 26"))
        let card = try XCTUnwrap(cards.first)
        let end = try XCTUnwrap(card.current.window?.end)
        await model.handleActivity(.start, sessionID: card.sessionID)
        let id = try XCTUnwrap(model.recording.sessionID)
        now = end
        model.becameActive()
        await live.flush()
        XCTAssertEqual(card.current.action, .stop)
        XCTAssertEqual(card.ends, 0)
        await model.handleActivity(.stop, sessionID: id)
        XCTAssertEqual(model.sessions.count, 1)
        XCTAssertEqual(card.ends, 1)
        await model.handleActivity(.start, sessionID: card.sessionID)
        XCTAssertEqual(source.starts, 1)
        now = local.date(byAdding: .day, value: 1, to: end)!.addingTimeInterval(-2)
        model.becameActive()
        let next = try XCTUnwrap(cards.last?.current.actionID)
        onTick = { [unowned self] in now.addTimeInterval(1) }
        await model.handleActivity(.start, sessionID: next)
        XCTAssertEqual(source.starts, 1)
        XCTAssertEqual(confirmations, 1)
        XCTAssertEqual(cards.last?.ends, 1)
    }

    func testClockWakeBeforePromotionAndLateButtonAfterDisable() async throws {
        now.addTimeInterval(-1)
        let live = makeLive()
        let model = makeModel(live)
        await model.restore()
        model.setSkiDay(true)
        let pending = try XCTUnwrap(cards.first)
        now.addTimeInterval(1)
        model.becameActive()
        await live.flush()
        XCTAssertEqual(pending.ends, 0)
        XCTAssertEqual(cards.count, 2)
        XCTAssertFalse(cards.contains(where: { $0.isActive }))
        pending.isPending = false
        pending.isActive = true
        model.becameActive()
        await model.handleActivity(.start, sessionID: pending.sessionID) { false }
        XCTAssertEqual(pending.current.phase, .openApp)
        XCTAssertEqual(ticks, 0)
        model.becameActive()
        await live.flush()
        let ticket = try XCTUnwrap(pending.current.actionID)
        model.setSkiDay(false)
        await model.handleActivity(.start, sessionID: ticket)
        XCTAssertEqual(cards.map(\.ends), [1, 1])
        XCTAssertEqual(source.starts, 0)
    }

    func testCancelAndRetrySaveReturnToNewReadiness() async throws {
        let live = makeLive()
        let model = makeModel(live)
        await model.restore()
        model.setSkiDay(true)
        let card = try XCTUnwrap(cards.first(where: { $0.isActive }))
        onTick = { model.cancelStart() }
        await model.handleActivity(.start, sessionID: card.sessionID)
        onTick = nil
        XCTAssertEqual(card.current.phase, .ready)
        XCTAssertEqual(confirmations, 0)
        let next = try XCTUnwrap(card.current.actionID)
        XCTAssertNotEqual(next, card.sessionID)
        await model.handleActivity(.start, sessionID: next)
        let id = try XCTUnwrap(model.recording.sessionID)
        await store.simulateWriteFailure(true)
        await model.handleActivity(.stop, sessionID: id)
        XCTAssertEqual(card.current.action, .retry)
        await model.handleActivity(.start, sessionID: next)
        XCTAssertEqual(source.starts, 1)
        await store.simulateWriteFailure(false)
        await model.handleActivity(.retry, sessionID: id)
        XCTAssertEqual(card.current.phase, .ready)
        XCTAssertNotEqual(card.current.actionID, next)
        XCTAssertEqual(model.sessions.map(\.id), [id])
        XCTAssertEqual(card.ends, 0)
    }

    func testNoStartWhileLockedOrDeniedOrAfterZoneChange() async throws {
        source = ReplaySource(events: [], access: .denied)
        let live = makeLive()
        let model = makeModel(live)
        await model.restore()
        enabled = false
        model.setSkiDay(true)
        XCTAssertTrue(cards.isEmpty)
        enabled = true
        model.becameActive()
        let card = try XCTUnwrap(cards.first(where: { $0.isActive }))
        await model.handleActivity(.start, sessionID: card.sessionID) { false }
        XCTAssertEqual(card.current.phase, .openApp)
        model.becameActive()
        await live.flush()
        await model.handleActivity(.start, sessionID: try XCTUnwrap(card.current.actionID))
        XCTAssertEqual(card.current.phase, .openApp)
        model.becameActive()
        await live.flush()
        let ticket = try XCTUnwrap(card.current.actionID)
        local.timeZone = TimeZone(identifier: "America/New_York")!
        await model.handleActivity(.start, sessionID: ticket)
        XCTAssertEqual(card.ends, 1)
        XCTAssertEqual(source.starts, 0)
        XCTAssertEqual(confirmations, 0)
        XCTAssertEqual(cards.first?.ends, 1)
        XCTAssertTrue(cards.last?.isPending == true)
    }
}
