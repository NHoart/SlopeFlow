import Foundation
import Observation

@MainActor @Observable final class AppModel {
    private let service: any RecordingService
    private let repository: any SessionRepository
    private let analyzer: any SessionAnalyzer
    private(set) var recording: RecordingSnapshot {
        didSet { if loaded { refreshRecording() } }
    }
    private let activity: RecordingLiveActivity?
    private(set) var skiDayEnabled: Bool
    private(set) var skiDayStatus = ""
    private(set) var activityUnavailable = false
    private(set) var estimate: RideEstimate?
    @ObservationIgnored private var estimateWindow: Double?
    @ObservationIgnored private var estimateTask: Task<Void, Never>?
    private(set) var sessions: [SkiSession] = []
    private(set) var pistes: [Piste] = []
    private(set) var nextPisteID: UUID?
    private(set) var automaticNextPiste = true
    private(set) var days: [DaySummary] = []
    private(set) var issue: RecordingIssue?
    var shortcutNotice: RecordingReply?
    private(set) var busy = false
    private(set) var loaded = false
    @ObservationIgnored private var restoration: Task<Void, Never>?
    @ObservationIgnored private var waitingForLaunch = false
    @ObservationIgnored private var lastFinish: ContinuousClock.Instant?
    @ObservationIgnored private var observer: Task<Void, Never>?

    init(
        service: any RecordingService, repository: any SessionRepository,
        analyzer: any SessionAnalyzer = SkiAnalyzer(), activity: RecordingLiveActivity? = nil
    ) {
        self.service = service
        self.repository = repository
        self.analyzer = analyzer
        self.activity = activity
        skiDayEnabled = activity?.skiDay == true
        recording = service.snapshot
        activity?.onBoundary = { [weak self] in self?.becameActive() }
        let stream = service.updates()
        observer = Task { [weak self] in
            for await value in stream {
                guard let self, value == self.service.snapshot else { continue }
                if value.issue != nil || self.issue == self.recording.issue { self.issue = value.issue }
                self.recording = value
            }
        }
    }

    deinit { observer?.cancel() }

    var liveLegs: [[TrackPoint]] {
        guard recording.state == .recording else { return [] }
        return (service as? RecordingController)?.liveLegs ?? []
    }

    // One GPS calculation feeds both the dashboard and the Lock Screen, even
    // when the dashboard isn't visible. Never advance Fahrzeit from a timer.
    private func refreshRecording(becameActive: Bool = false) {
        let fix = recording.access == .precise ? recording.livePoint : nil
        let window = fix.map { floor($0.timestamp.timeIntervalSinceReferenceDate / 5) }
        if window != estimateWindow {
            estimateWindow = window
            estimateTask?.cancel()
            if window == nil { estimate = nil }
            else {
                estimateTask = Task { [weak self] in
                    guard let self, let result = await self.rideEstimate(), !Task.isCancelled else { return }
                    self.estimate = result
                    self.activity?.sync(self.recording, estimate: result)
                }
            }
        }
        if skiDayEnabled, recording.state == .idle {
            activity?.locationAllowed = [.precise, .reduced].contains(service.locationAccess)
        }
        activity?.sync(recording, estimate: estimate, becameActive: becameActive)
        activityUnavailable = activity?.unavailable == true
        skiDayStatus = activity?.status ?? ""
    }

    private func rideEstimate() async -> RideEstimate? {
        guard recording.access == .precise, recording.signal == .valid,
            let session = (service as? RecordingController)?.liveSession,
            let first = session.points.first, let last = session.points.last,
            last.timestamp.timeIntervalSince(first.timestamp) >= 16
        else { return nil }
        let result = await Task.detached(priority: .utility) { [analyzer] in
            RideEstimate(session: session, analyzer: analyzer)
        }.value
        guard recording.sessionID == session.id, recording.state == .recording,
            recording.signal == .valid else { return nil }
        return result
    }

    func estimatedRideSeconds() async -> TimeInterval? {
        await rideEstimate()?.seconds.map(Double.init)
    }

    func setSkiDay(_ value: Bool) {
        guard let activity else { return }
        skiDayEnabled = value
        activity.setSkiDay(value)
        becameActive()
        if value, service.locationAccess == .undetermined {
            Task {
                _ = await service.requestSkiDayAccess()
                becameActive()
            }
        }
    }

    func becameActive() {
        if loaded { refreshRecording(becameActive: true) }
    }

    func analysis(for id: UUID) -> Analysis? {
        sessions.first { $0.id == id }.map(analyzer.analyze)
    }

    func turnReport(for id: UUID) -> TurnReport? {
        guard let session = sessions.first(where: { $0.id == id }) else { return nil }
        return TurnEstimator.report(for: session, analysis: analyzer.analyze(session))
    }

    var lastRunSummary: (session: SkiSession, metrics: Metrics, turns: TurnReport)? {
        guard loaded, !busy, issue == nil, recording.state == .idle,
            let session = sessions.first
        else { return nil }
        let analysis = analyzer.analyze(session)
        guard let turns = TurnEstimator.report(for: session, analysis: analysis) else { return nil }
        return (session, analysis.metrics, turns)
    }

    func piste(id: UUID?) -> Piste? {
        pistes.first { $0.id == id }
    }

    func pistes(matching search: String) -> [Piste] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty ? pistes : pistes.filter { $0.name.localizedStandardContains(query) }
    }

    func sessions(for pisteID: UUID) -> [SkiSession] {
        sessions.filter { $0.pisteID == pisteID }
    }

    func pisteProfile(for id: UUID) -> PisteProfile? {
        guard let piste = piste(id: id) else { return nil }
        return PisteProfile.calculate(for: piste, sessions: sessions(for: id), analyzer: analyzer)
    }

    var activePiste: Piste? {
        guard recording.sessionID != nil else { return nil }
        return piste(id: service.activePisteID)
    }

    var canEditPistes: Bool { loaded && !busy && recording.state == .idle }

    // Sessions are newest first. Show one question at a time, oldest first.
    var pendingPisteSession: SkiSession? {
        sessions.lazy.filter(\.needsPisteChoice).min {
            if $0.startedAt == $1.startedAt { return $0.id.uuidString < $1.id.uuidString }
            return $0.startedAt < $1.startedAt
        }
    }

    func selectNextPiste(_ id: UUID?) {
        guard canEditPistes, id == nil || piste(id: id) != nil else { return }
        nextPisteID = id
        automaticNextPiste = false
    }

    func recognizeNextPiste() {
        guard canEditPistes else { return }
        nextPisteID = nil
        automaticNextPiste = true
    }

    @discardableResult
    func editPiste(_ edit: PisteEdit) async -> Bool {
        guard canEditPistes, let store = repository as? any PisteRepository else { return false }
        return await perform { try await store.apply(edit) }
    }

    private func reload() async throws {
        let all = try await repository.list()
        let routes = try await (repository as? any PisteRepository)?.pistes() ?? []
        pistes = routes.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if nextPisteID != nil && piste(id: nextPisteID) == nil {
            nextPisteID = nil
            automaticNextPiste = true
        }
        sessions = all.filter { $0.endedAt != nil }.sorted {
            $0.startedAt > $1.startedAt
        }
        days = analyzer.days(sessions)
    }

    @discardableResult
    private func perform(_ action: () async throws -> Void) async -> Bool {
        guard !busy else { return false }
        shortcutNotice = nil
        busy = true
        defer {
            busy = false
            recording = service.snapshot
        }
        issue = nil
        do {
            try await action()
            try await reload()
            return true
        } catch is CancellationError {
            return false
        } catch {
            issue = error as? RecordingIssue ?? .storage
            try? await reload()
            return false
        }
    }

    func restore() async {
        if let restoration { return await restoration.value }
        guard !loaded else { return }
        let task = Task {
            loaded = await perform {
                // A failed history reload may already have restored the open ride.
                if service.snapshot.state != .interrupted { try await service.restore() }
            }
            refreshRecording()
            restoration = nil
        }
        restoration = task
        await task.value
    }
    func start(activityPermit: (@MainActor () -> Bool)? = nil) async {
        guard loaded, service.snapshot.state == .idle else { return }
        let selection = nextPisteID
        await perform {
            activity?.invalidateReadiness()
            defer {
                if service.snapshot.sessionID != nil {
                    nextPisteID = nil
                    automaticNextPiste = true
                }
            }
            try await service.start(pisteID: selection, automaticPistes: automaticNextPiste ? pistes : nil,
                                    activityPermit: activityPermit)
        }
    }
    func resume() async { await perform { try await service.resume() } }
    func cancelStart() {
        if service.snapshot.countdownSeconds != nil { lastFinish = .now }
        service.cancelStart()
    }
    func stop() async {
        if service.snapshot.state == .requesting {
            cancelStart()
            return
        }
        await finish()
    }

    private func finish() async {
        await perform {
            _ = try await service.stop()
            lastFinish = .now
        }
    }
    func enteredBackground() { service.enteredBackground() }
    func background() async { await (service as? RecordingController)?.checkpoint() }

    func delete(id: UUID) async {
        await perform {
            if service.snapshot.sessionID != nil { _ = try await service.stop() }
            try await repository.delete(id: id)
        }
    }

    func deleteAll() async {
        await perform {
            if service.snapshot.sessionID != nil { _ = try await service.stop() }
            try await repository.deleteAll()
        }
    }

    func correct(sessionID: UUID, segmentID: UUID, kind: SegmentKind?) async {
        await perform {
            guard let session = sessions.first(where: { $0.id == sessionID }),
                let segment = analysis(for: sessionID)?.segments.first(where: { $0.id == segmentID })
            else { throw RecordingIssue.invalidState }
            var entries = session.overrides.filter { $0.startPointID != segment.startPointID }
            if let kind {
                entries.append(
                    SegmentOverride(
                        startPointID: segment.startPointID,
                        endPointID: segment.endPointID, kind: kind))
            }
            try await repository.save(session.replacing(overrides: entries))
        }
    }
}

extension AppModel {
    // Never queue a toggle behind another command or infer state from the
    // asynchronously delivered UI snapshot. Only initial loading can be joined.
    func recordingCommand(
        _ command: RecordingCommand, inForeground: @MainActor () -> Bool
    ) async -> RecordingReply {
        guard !waitingForLaunch else { return .busy }
        if !loaded {
            waitingForLaunch = true
            await restore()
            waitingForLaunch = false
            guard loaded else { return .loadFailed }
            guard service.snapshot.state == .idle else { return .recovery }
        }
        guard !Task.isCancelled, inForeground() else { return .openApp }
        let current = service.snapshot
        if current.countdownSeconds != nil {
            if command == .start { return .countingDown }
            cancelStart()
            return .cancelled
        }
        guard !busy else { return .busy }
        switch current.state {
        case .idle:
            if command == .stop { return .inactive }
            // A repeated gesture immediately after finishing must not restart GPS.
            if command == .toggle, let lastFinish, lastFinish.duration(to: .now) < .seconds(2) {
                return .justFinished
            }
            await start()
            let result = service.snapshot
            if result.state == .recording {
                return result.access == .reduced ? .reduced : .started
            }
            switch result.issue ?? issue {
            case .permission: return .permission
            case .unavailable: return .unavailable
            case .startInterrupted: return .openApp
            case .storage, .corruptData: return .loadFailed
            case .invalidState: return .busy
            case nil: return result.state == .idle ? .cancelled : .recovery
            }
        case .recording:
            guard command != .start else { return .alreadyRunning }
            guard let id = current.sessionID else { return .inactive }
            return await stopRecording(sessionID: id)
        case .interrupted: return .recovery
        case .failed: return .saveFailed
        case .requesting, .stopping: return .busy
        }
    }

    // External stop only. Completing an interrupted ride or retrying a failed
    // write requires the explicit UI action. Never fall back to another ID.
    func stopRecording(sessionID: UUID) async -> RecordingReply {
        guard loaded, !busy, !Task.isCancelled else { return .busy }
        let current = service.snapshot
        guard current.state == .recording, current.sessionID == sessionID else { return .stale }
        await finish()
        // The final write can succeed even if refreshing history then fails.
        guard service.snapshot.state == .idle else { return .saveFailed }
        return issue == nil ? .saved : .savedWithoutRefresh
    }
}

extension AppModel {
    // Each button is bound to both the ride and the operation shown when it
    // was rendered. A late cancellation must never turn into a stop or retry.
    func handleActivity(_ command: RecordingActivityAction, sessionID: UUID,
                        unlocked: @escaping @MainActor () -> Bool = { true }) async {
        if !loaded { await restore() }
        let current = service.snapshot
        switch command {
        case .start:
            // A scheduled card may have become active while we were suspended.
            guard loaded, !busy, current.state == .idle, !Task.isCancelled, let activity else { break }
            activity.sync(current, estimate: nil)
            guard let window = activity.startWindow(ticket: sessionID) else { break }
            let access = service.locationAccess
            guard unlocked(), access == .precise || access == .reduced else {
                activity.requireApp()
                break
            }
            await start { unlocked() && activity.permitsStart(in: window) }
            if service.snapshot.state == .idle && issue != nil { activity.requireApp() }
        case .cancel:
            if current.countdownID == sessionID, current.countdownSeconds != nil {
                cancelStart()
                for await value in service.updates() where value.countdownID != sessionID { break }
            }
        case .stop:
            _ = await stopRecording(sessionID: sessionID)
        case .retry:
            if loaded, !busy, !Task.isCancelled, current.state == .failed, current.sessionID == sessionID {
                await finish()
            }
        }
        recording = service.snapshot
        await activity?.flush()
    }
}
