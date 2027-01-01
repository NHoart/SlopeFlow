import Foundation

@MainActor final class RecordingController: RecordingService {
    private let repository: any SessionRepository
    private let source: any LocationSource
    private let motion: (any TurnMotionSource)?
    private var automaticPistes: [Piste] = []
    private var motionActive = false
    private var stationarySince: Date?
    private var filter: any SampleFilter
    private let now: @Sendable () -> Date
    private let ticks: @Sendable () -> AsyncStream<Void>
    private let countdown: RecordingCountdown?
    private var preparation: Task<ContinuousClock.Instant, Error>?
    private var startInterrupted = false
    // Append in place between snapshots instead of rebuilding the whole track per fix.
    private var metadata: SkiSession?
    private var points: [TrackPoint] = []
    private var active: SkiSession? {
        get { metadata?.replacing(points: points) }
        set {
            metadata = newValue?.replacing(points: [])
            points = newValue?.points ?? []
        }
    }
    private var pendingWrite: Task<Void, Error>?
    private var writeNumber = 0

    // Read-only, copy-on-write snapshot for occasional background analysis.
    var liveSession: SkiSession? {
        snapshot.state == .recording ? active : nil
    }

    var liveLegs: [[TrackPoint]] {
        snapshot.state == .recording ? active?.legs ?? [] : []
    }

    private var usesGPS: Bool {
        #if DEBUG
            if source is TimerSource { return false }
        #endif
        return true
    }

    private var checkpointAt = Date.distantPast
    private var generation = 0
    private var eventsTask: Task<Void, Never>?
    private var timerTask: Task<Void, Never>?
    private var observers: [UUID: AsyncStream<RecordingSnapshot>.Continuation] = [:]
    private var access: Access
    private var signal = Signal.waiting
    private var lastPoint: TrackPoint?
    private var lastTick = Date.distantPast
    private var began = Date.distantPast
    private var acceptReceiptsFrom = Date.distantPast
    private(set) var snapshot: RecordingSnapshot

    init(
        repository: any SessionRepository, source: any LocationSource, filter: any SampleFilter,
        motion: (any TurnMotionSource)? = nil,
        countdown: RecordingCountdown? = nil,
        now: @escaping @Sendable () -> Date = Date.init,
        ticks: @escaping @Sendable () -> AsyncStream<Void> = RecordingClock.ticks
    ) {
        self.repository = repository
        self.source = source
        self.filter = filter
        self.motion = motion
        self.countdown = countdown
        self.now = now
        self.ticks = ticks
        access = source.access
        snapshot = RecordingSnapshot(
            state: .idle, access: source.access, signal: .waiting,
            sessionID: nil, elapsedSeconds: 0, lastPoint: nil, issue: nil)
    }

    func updates() -> AsyncStream<RecordingSnapshot> {
        let id = UUID()
        let pair = AsyncStream<RecordingSnapshot>.makeStream()
        observers[id] = pair.continuation
        pair.continuation.yield(snapshot)
        pair.continuation.onTermination = { [weak self] _ in
            Task { @MainActor in self?.observers[id] = nil }
        }
        return pair.stream
    }

    private func publish(_ state: RecordingState, _ issue: RecordingIssue? = nil, seconds: Int? = nil, countdownID: UUID? = nil) {
        let end = metadata?.endedAt ?? (state == .recording ? now() : checkpointAt)
        snapshot = RecordingSnapshot(
            state: state, access: access, signal: signal, sessionID: metadata?.id,
            elapsedSeconds: metadata?.elapsed(until: end) ?? 0, lastPoint: lastPoint, issue: issue,
            countdownSeconds: seconds, countdownID: countdownID)
        for observer in observers.values { observer.yield(snapshot) }
    }

    func restore() async throws {
        guard [.idle, .failed].contains(snapshot.state), active == nil else {
            throw RecordingIssue.invalidState
        }
        publish(.requesting)
        do {
            if let session = try await repository.unfinished() {
                let reader = repository as? any CheckpointReading
                checkpointAt =
                    try await reader?.checkpoint(id: session.id) ?? session.points.last?.timestamp
                    ?? session.startedAt
                active = session
            }
            publish(active == nil ? .idle : .interrupted)
        } catch {
            publish(.failed, error as? RecordingIssue ?? .storage)
            throw error
        }
    }

    // Only the explicit choice is visible until the final write succeeds.
    var activePisteID: UUID? { metadata?.automaticPiste == true ? nil : metadata?.pisteID }

    var locationAccess: Access { source.access }

    func requestSkiDayAccess() async -> Access {
        if source.access == .undetermined && snapshot.state == .idle { return await source.requestAccess() }
        return source.access
    }

    func start(pisteID: UUID? = nil, automaticPistes: [Piste]? = [],
               activityPermit: (@MainActor () -> Bool)? = nil) async throws {
        guard snapshot.state == .idle else { throw RecordingIssue.invalidState }
        try await begin(pisteID: pisteID, automaticPistes: automaticPistes, activityPermit: activityPermit)
    }

    func resume() async throws {
        guard snapshot.state == .interrupted, active?.endedAt == nil else {
            throw RecordingIssue.invalidState
        }
        try await begin(pisteID: activePisteID)
    }

    func cancelStart() {
        preparation?.cancel()
    }

    func enteredBackground() {
        if let preparation, !preparation.isCancelled, !source.canContinueCountdownInBackground {
            startInterrupted = true
            preparation.cancel()
        }
    }

    private func checkAccess(_ value: Access) throws {
        access = value
        guard value == .precise || value == .reduced else {
            throw value == .unavailable ? RecordingIssue.unavailable : RecordingIssue.permission
        }
    }

    private func prepare(_ countdown: RecordingCountdown, id: UUID, activityPermit: (@MainActor () -> Bool)?) async throws {
        startInterrupted = false
        let task = Task {
            try Task.checkCancellation()
            try checkAccess(source.access == .undetermined ? await source.requestAccess() : source.access)
            try Task.checkCancellation()
            guard activityPermit?() != false else { throw RecordingIssue.startInterrupted }
            try source.prepareForCountdown(fromActivity: activityPermit != nil)
            return try await countdown.wait { seconds in
                try checkAccess(source.access)
                publish(.requesting, seconds: seconds, countdownID: id)
            }
        }
        preparation = task
        defer { preparation = nil }
        let result = await withTaskCancellationHandler {
            await task.result
        } onCancel: { task.cancel() }
        if startInterrupted { throw RecordingIssue.startInterrupted }
        guard !task.isCancelled, !Task.isCancelled else { throw CancellationError() }
        // Recheck on the main actor after the last suspension. Never catch up
        // a missed start on the next unlock or foreground transition.
        let deadline = try result.get()
        guard countdown.now() < deadline + .seconds(1) else { throw RecordingIssue.startInterrupted }
        try checkAccess(source.access)
        try source.validateCountdown()
        publish(.requesting)
    }

    private func begin(pisteID: UUID?, automaticPistes: [Piste]? = nil,
                       activityPermit: (@MainActor () -> Bool)? = nil) async throws {
        let original = active
        let id = original?.id ?? UUID()
        let newStart = original == nil && usesGPS ? countdown : nil
        publish(.requesting)
        do {
            access = source.access
            if let newStart {
                try await prepare(newStart, id: id, activityPermit: activityPermit)
            } else if usesGPS {
                if access == .undetermined { access = await source.requestAccess() }
                try checkAccess(access)
            }
            guard activityPermit?() != false else { throw RecordingIssue.startInterrupted }
            began = now()
            if let session = active {
                began = max(began, checkpointAt)
                var gaps = session.gaps
                // Keep the original reason across failed attempts and process restarts.
                if gaps.last?.reason == .signalLost {
                    gaps.closeGap(at: checkpointAt)
                }
                if gaps.isEmpty || gaps.last?.to != nil {
                    gaps.append(Gap(from: checkpointAt, to: nil, reason: .interrupted))
                }
                if !usesGPS { gaps.closeGap(at: began) }
                active = session.replacing(gaps: gaps)
            } else {
                let session = SkiSession(
                    id: id, startedAt: began, endedAt: nil,
                    timeZoneID: TimeZone.current.identifier, points: [], gaps: [], overrides: [],
                    pisteID: pisteID,
                    pisteDecision: usesGPS && pisteID == nil && automaticPistes != nil ? .automatic : nil)
                try await save(session)
                active = session
                checkpointAt = began
            }
            filter.reset()
            if usesGPS { try checkAccess(source.access) }
            guard activityPermit?() != false else { throw RecordingIssue.startInterrupted }
            let events = try source.start()
            if let active, !active.gaps.isEmpty { try await save(active) }
            checkpointAt = began
            lastTick = began
            acceptReceiptsFrom = began
            self.automaticPistes = pisteID == nil && access == .precise ? automaticPistes ?? [] : []
            publish(.recording)
            newStart?.confirm()
            if usesGPS { startMotion() }
            let token = generation
            eventsTask = Task { [weak self] in
                for await event in events {
                    guard let self, self.generation == token else { return }
                    await self.receive(event)
                }
                if let self, self.generation == token { await self.interrupt(.unavailable) }
            }
            let stream = ticks()
            timerTask = Task { [weak self] in
                for await _ in stream {
                    guard let self, self.generation == token else { return }
                    await self.tick()
                }
            }
        } catch {
            source.stop()
            if let original {
                active = original
            } else if let id = active?.id {
                // Permission or source availability changed during the initial write.
                do {
                    try await repository.delete(id: id)
                    active = nil
                } catch {
                    publish(.interrupted, .storage)
                    throw RecordingIssue.storage
                }
            }
            if error is CancellationError {
                access = source.access
                publish(active == nil ? .idle : .interrupted)
                newStart?.confirmCancel()
                throw error
            }
            publish(active == nil ? .idle : .interrupted, error as? RecordingIssue ?? .storage)
            throw error
        }
    }

    private func halt() {
        automaticPistes = []
        generation += 1
        eventsTask?.cancel()
        timerTask?.cancel()
        stopMotion()
        source.stop()
        lastPoint = nil
        signal = .waiting
    }

    // A repository actor can suspend mid-write. Chain submissions before the first
    // suspension so a slow checkpoint cannot overwrite an interruption or final stop.
    private func save(_ session: SkiSession) async throws {
        let previous = pendingWrite
        writeNumber += 1
        let number = writeNumber
        let task = Task { [repository] in
            _ = await previous?.result
            try await repository.save(session)
        }
        pendingWrite = task
        defer { if number == writeNumber { pendingWrite = nil } }
        try await task.value
    }

    private func interrupt(_ issue: RecordingIssue) async {
        guard snapshot.state == .recording, let session = active else { return }
        halt()
        checkpointAt = max(now(), checkpointAt, points.last?.timestamp ?? began)
        var gaps = session.gaps
        gaps.closeGap(at: checkpointAt)
        gaps.append(
            Gap(
                from: checkpointAt, to: nil,
                reason: issue == .permission ? .permissionLost : .interrupted))
        let interrupted = session.replacing(gaps: gaps)
        active = interrupted
        publish(.stopping)
        do {
            try await save(interrupted)
            publish(.interrupted, issue)
        } catch { publish(.interrupted, .storage) }
    }

    private func checkTimeout(_ date: Date) {
        guard usesGPS, signal != .lost, date.timeIntervalSince1970.isFinite, let session = active,
            date.timeIntervalSince(lastPoint?.timestamp ?? began) > 10
        else { return }
        if session.gaps.isEmpty || session.gaps.last?.to != nil {
            active = session.replacing(
                gaps: session.gaps + [
                    Gap(from: lastPoint?.timestamp ?? began, to: nil, reason: .signalLost)
                ])
        }
        // A callback queued before a timer timeout cannot restore the live signal.
        acceptReceiptsFrom = date
        stopMotion()
        signal = .lost
        lastPoint = nil
        filter.reset()
    }

    private func startMotion() {
        guard let motion, !motionActive else { return }
        motionActive = true
        motion.start()
    }

    private func stopMotion() {
        if motionActive { motion?.stop() }
        motionActive = false
        stationarySince = nil
    }

    private func attachMotion(to point: inout TrackPoint) {
        guard let motion, usesGPS else { return }
        // Automatic pauses keep GPS alive. Suspend the optional stream after
        // sustained rest and require a fresh interval after movement resumes.
        guard let speed = point.speedMps, speed >= 2 else {
            if let stationarySince {
                if point.timestamp.timeIntervalSince(stationarySince) >= 12 { stopMotion() }
            } else {
                stationarySince = point.timestamp
            }
            return
        }
        stationarySince = nil
        guard motionActive else {
            startMotion()
            return
        }
        guard !point.startsLeg, let lastPoint else { return }
        point.motionYawDegrees = motion.yaw(from: lastPoint, to: point)
    }

    private func receive(_ event: SourceEvent) async {
        guard snapshot.state == .recording else { return }
        switch event {
        case .access(let value):
            access = value
            if value != .precise { automaticPistes = [] }
            guard [.precise, .reduced].contains(value) else {
                await interrupt(value == .unavailable ? .unavailable : .permission)
                return
            }
        case .unavailable(let date):
            checkTimeout(date)
        case .sample(let sample, let received):
            // Only a valid fix moves the anchor. Even a rejected callback can
            // reveal a timeout when iOS has suspended the periodic timer.
            let timestamp = sample.timestamp
            let age = received.timeIntervalSince(timestamp)
            if (0...5).contains(age), timestamp >= began, received >= acceptReceiptsFrom,
                points.last.map({ timestamp > $0.timestamp }) ?? true
            {
                checkTimeout(timestamp)
                if var point = filter.accept(sample, receivedAt: received) {
                    if var gaps = metadata?.gaps, let gap = gaps.last, gap.to == nil {
                        gaps.closeGap(at: point.timestamp)
                        metadata = metadata?.replacing(gaps: gaps)
                    }
                    attachMotion(to: &point)
                    points.append(point)
                    lastPoint = point
                    signal = .valid
                }
            }
            checkTimeout(received)
        }
        publish(.recording, snapshot.issue)
    }

    private func tick() async {
        guard snapshot.state == .recording else { return }
        let date = now()
        let previous = signal
        checkTimeout(date)
        if date.timeIntervalSince(lastTick) >= 1 || previous != signal {
            lastTick = date
            publish(.recording, snapshot.issue)
        }
        if date.timeIntervalSince(checkpointAt) >= 5 { await checkpoint() }
    }

    func checkpoint() async {
        guard snapshot.state == .recording, let active else { return }
        let token = generation
        let date = now()
        do {
            try await save(active)
            guard token == generation else { return }
            checkpointAt = max(checkpointAt, date)
            if snapshot.issue == .storage { publish(.recording) }
        } catch {
            if token == generation { publish(.recording, .storage) }
        }
    }

    func stop() async throws -> SkiSession {
        guard [.recording, .interrupted, .failed].contains(snapshot.state), let session = active
        else { throw RecordingIssue.invalidState }
        let end =
            session.endedAt
            ?? max(
                snapshot.state == .recording ? now() : checkpointAt,
                checkpointAt, session.points.last?.timestamp ?? session.startedAt)
        if snapshot.state == .recording { checkTimeout(end) }
        // Interrupted/restored rides have no candidates. A failed write keeps
        // the finished session for retry without repeating recognition.
        let candidates = automaticPistes
        halt()
        var gaps = metadata?.gaps ?? session.gaps
        gaps.closeGap(at: end)
        let stopped = session.replacing(gaps: gaps, end: end)
        active = stopped
        publish(.stopping)
        let finished: SkiSession
        if stopped.pisteDecision == .automatic, stopped.pisteID == nil, stopped.automaticPiste != true {
            finished = await Task.detached(priority: .userInitiated) {
                if let id = PisteRecognition.match(stopped, among: candidates) {
                    return stopped.assigned(to: id, automatically: true)
                }
                // The analyzer only reports an average for measured movement
                // on a classified descent. A route alone could just be a lift.
                let usable = stopped.hasReferenceRoute && SkiAnalyzer().analyze(stopped).metrics.averageMps != nil
                return stopped.assigned(to: nil, decision: usable ? .pending : nil)
            }.value
            active = finished
        } else {
            finished = stopped
        }
        do {
            try await save(finished)
            active = nil
            publish(.idle)
            countdown?.confirmStop()
            return finished
        } catch {
            publish(.failed, .storage)
            throw error
        }
    }
}

extension Array where Element == Gap {
    fileprivate mutating func closeGap(at end: Date) {
        guard let gap = last, gap.to == nil else { return }
        self[count - 1] = Gap(from: gap.from, to: Swift.max(gap.from, end), reason: gap.reason)
    }
}

extension SkiSession {
    func replacing(
        points: [TrackPoint]? = nil, gaps: [Gap]? = nil, end: Date? = nil,
        overrides: [SegmentOverride]? = nil
    ) -> SkiSession {
        SkiSession(
            id: id, startedAt: startedAt, endedAt: end ?? endedAt, timeZoneID: timeZoneID,
            points: points ?? self.points, gaps: gaps ?? self.gaps, overrides: overrides ?? self.overrides,
            pisteID: pisteID, automaticPiste: automaticPiste, pisteDecision: pisteDecision
        )
    }

    func elapsed(until end: Date) -> TimeInterval {
        let interruptions = gaps.filter { $0.reason != .signalLost }.reduce(0.0) {
            $0 + max(0, ($1.to ?? end).timeIntervalSince($1.from))
        }
        return max(0, end.timeIntervalSince(startedAt) - interruptions)
    }
}
