import XCTest

@testable import SkiApp

// Make a repository actor explicitly reentrant during a write.
private actor SuspendedStore: SessionRepository {
    private var gate: CheckedContinuation<Void, Never>?
    private(set) var commits: [SkiSession] = []
    private(set) var overlapping = false
    var blocked: Bool { gate != nil }

    func save(_ session: SkiSession) async throws {
        if blocked { overlapping = true }
        if commits.count == 1 && !blocked {
            await withCheckedContinuation { gate = $0 }
        }
        commits.append(session)
    }

    func unblock() {
        gate?.resume()
        gate = nil
    }

    func list() -> [SkiSession] { Array(commits.suffix(1)) }
    func load(id: UUID) -> SkiSession? { list().first { $0.id == id } }
    func unfinished() -> SkiSession? { list().first { $0.endedAt == nil } }
    func delete(id: UUID) { commits.removeAll { $0.id == id } }
    func deleteAll() { commits.removeAll() }
}

private final class BlockNetwork: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool {
        ["http", "https"].contains(request.url?.scheme)
    }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        XCTFail("Unexpected network request")
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }
    override func stopLoading() {}
}

@MainActor final class IntegrationTests: XCTestCase {
    private let clock = TestClock()
    private let source = ReplaySource(events: [])
    private lazy var repository = InMemoryRepository(now: clock.now)
    private lazy var model = makeModel(repository, source)

    private func makeModel(_ store: any SessionRepository, _ input: any LocationSource) -> AppModel {
        let controller = RecordingController(
            repository: store, source: input, filter: GPSFilter(), now: clock.now, ticks: clock.ticks)
        return AppModel(service: controller, repository: store)
    }

    private func waitUntil(_ condition: () async -> Bool) async throws {
        for _ in 0..<5000 {
            if await condition() { return }
            await Task.yield()
        }
        throw RecordingIssue.invalidState
    }

    private func time(_ seconds: Double) -> Date { SkiFixtures.t0.addingTimeInterval(seconds) }

    func testMovingEstimateAndSavedTimeAcrossCorrectionsAndRelaunch() async throws {
        await model.restore()
        await model.start()
        for event in SkiFixtures.movingReplay { source.send(event) }
        try await waitUntil { self.model.recording.lastPoint?.timestamp == self.time(55) }
        let estimate = await model.estimatedRideSeconds()
        XCTAssertEqual(estimate, 40)
        clock.advance(to: 57)
        await model.stop()
        let saved = try XCTUnwrap(model.lastRunSummary)
        XCTAssertEqual(saved.session.elapsed(until: time(57)), 57)
        XCTAssertEqual(saved.metrics.rideSeconds, 40)
        XCTAssertEqual(saved.metrics, model.days.first?.metrics)
        XCTAssertEqual(try XCTUnwrap(saved.metrics.averageMps), 8, accuracy: 0.02)
        let id = saved.session.id
        let first = try XCTUnwrap(model.analysis(for: id)?.segments.first { $0.effective == .descent })
        await model.correct(sessionID: id, segmentID: first.id, kind: .lift)
        XCTAssertEqual(model.lastRunSummary?.metrics.rideSeconds, 20)
        let reopened = makeModel(repository, ReplaySource(events: []))
        await reopened.restore()
        XCTAssertEqual(reopened.days.first?.metrics.rideSeconds, 20)
        await reopened.correct(sessionID: id, segmentID: first.id, kind: nil)
        XCTAssertEqual(reopened.lastRunSummary?.metrics, saved.metrics)
        XCTAssertEqual(reopened.sessions.first, saved.session)
    }

    func testOfflineReliefFromFileAfterReloadAndCorrections() async throws {
        XCTAssertTrue(URLProtocol.registerClass(BlockNetwork.self))
        defer { URLProtocol.unregisterClass(BlockNetwork.self) }
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = FileSessionRepository(directory: directory)
        let day = SkiFixtures.day
        try await file.save(day)
        let app = makeModel(file, source)
        await app.restore()
        await app.editPiste(.create(name: "West", sessionID: day.id))
        let id = try XCTUnwrap(app.pistes.first?.id)
        func relief(_ model: AppModel) throws -> PisteRelief {
            PisteRelief(try XCTUnwrap(model.pisteProfile(for: id)))
        }
        let original = try relief(app)
        XCTAssertTrue(original.available)
        XCTAssertEqual(original.runCount, 1)
        XCTAssertEqual(original.start?.z, 1800)
        XCTAssertEqual(original.finish?.z, 1740)
        let restored = makeModel(FileSessionRepository(directory: directory), source)
        await restored.restore()
        XCTAssertEqual(try relief(restored), original)
        await restored.correct(sessionID: day.id, segmentID: day.points[0].id, kind: .pause)
        XCTAssertFalse(try relief(restored).available)
        await restored.correct(sessionID: day.id, segmentID: day.points[0].id, kind: nil)
        XCTAssertEqual(try relief(restored), original)
        await restored.delete(id: day.id)
        XCTAssertFalse(try relief(restored).available)
        XCTAssertEqual(source.starts, 0)
    }

    func testActivityDoubleStopOfflinePersistsOneReopenableRide() async throws {
        XCTAssertTrue(URLProtocol.registerClass(BlockNetwork.self))
        defer { URLProtocol.unregisterClass(BlockNetwork.self) }
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = FileSessionRepository(directory: directory, now: clock.now)
        let app = makeModel(file, source)
        await app.restore()
        await app.start()
        let id = try XCTUnwrap(app.recording.sessionID)
        for event in SkiFixtures.movingReplay { source.send(event) }
        try await waitUntil { app.recording.lastPoint?.timestamp == self.time(55) }
        clock.advance(to: 55)
        let first = Task { await app.handleActivity(.stop, sessionID: id) }
        await app.handleActivity(.stop, sessionID: id)
        await first.value
        let reopened = makeModel(FileSessionRepository(directory: directory), ReplaySource(events: []))
        await reopened.restore()
        XCTAssertEqual(reopened.sessions.map(\.id), [id])
        XCTAssertEqual(reopened.analysis(for: id)?.metrics.rideSeconds, 40)
        XCTAssertEqual(reopened.sessions.first?.endedAt, time(55))
        XCTAssertEqual(reopened.recording.state, .idle)
    }

    func testEventReplayOfflineFileRoundTripAndDeletion() async throws {
        XCTAssertTrue(URLProtocol.registerClass(BlockNetwork.self))
        defer { URLProtocol.unregisterClass(BlockNetwork.self) }
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = FileSessionRepository(directory: directory, now: clock.now)
        let app = makeModel(file, source)
        await app.restore()
        XCTAssertEqual(source.starts, 0)
        await app.start()
        for event in SkiFixtures.dropout { source.send(event) }
        try await waitUntil { app.recording.lastPoint?.timestamp == self.time(120) }
        XCTAssertEqual(app.liveLegs.map(\.count), [21, 80])
        clock.advance(to: 121)
        await app.background()
        let saved = try await file.unfinished()
        XCTAssertEqual(saved?.points.count, 101)
        await app.stop()
        XCTAssertTrue(app.liveLegs.isEmpty)
        let next = ReplaySource(events: [])
        let reopened = makeModel(FileSessionRepository(directory: directory), next)
        await reopened.restore()
        XCTAssertEqual(next.starts, 0)
        let session = try XCTUnwrap(reopened.sessions.first)
        XCTAssertEqual(session.legs.map(\.count), [21, 80])
        XCTAssertEqual(session.points, saved?.points)
        XCTAssertEqual(session.endedAt, time(121))
        await reopened.delete(id: session.id)
        let after = try await file.list()
        XCTAssertEqual(after, [])
        XCTAssertTrue(reopened.sessions.isEmpty)
    }

    func testRevokePersistsUntilNewFixAfterRelaunch() async throws {
        await model.restore()
        await model.start()
        source.send(SkiFixtures.replay[0])
        try await waitUntil { self.model.recording.signal == .valid }
        clock.advance(to: 3)
        source.send(.access(.denied))
        source.send(SkiFixtures.replay[4])
        try await waitUntil { self.model.recording.state == .interrupted }
        let open = await repository.unfinished()
        XCTAssertEqual(open?.gaps, [Gap(from: time(3), to: nil, reason: .permissionLost)])
        XCTAssertEqual(open?.points.count, 1)
        XCTAssertNil(model.recording.lastPoint)
        XCTAssertEqual(model.issue, .permission)
        let next = ReplaySource(events: [])
        let reopened = makeModel(repository, next)
        clock.advance(to: 20)
        await reopened.restore()
        XCTAssertEqual(reopened.recording.state, .interrupted)
        XCTAssertEqual(next.starts, 0)
        await reopened.resume()
        next.send(SkiFixtures.replay[19])
        next.send(SkiFixtures.replay[21])
        try await waitUntil { reopened.recording.signal == .valid }
        clock.advance(to: 23)
        await reopened.stop()
        let session = try XCTUnwrap(reopened.sessions.first)
        XCTAssertEqual(session.gaps, [Gap(from: time(3), to: time(21), reason: .permissionLost)])
        XCTAssertEqual(session.points.map(\.timestamp), [time(0), time(21)])
        XCTAssertEqual(session.points.map(\.startsLeg), [true, true])
        XCTAssertEqual(session.points.last?.distanceDeltaM, 0)
        XCTAssertEqual(session.elapsed(until: time(23)), 5)
    }
}

extension IntegrationTests {
    private func sample(_ second: Double, received: Double, accuracy: Double = 2) -> SourceEvent {
        .sample(
            LocationSample(
                timestamp: time(second), latitude: 47, longitude: 11,
                horizontalAccuracyM: accuracy, altitudeM: 1234, verticalAccuracyM: 2,
                speedMps: 0, speedAccuracyMps: 0.5),
            receivedAt: time(received))
    }

    func testInvalidAndStaleCallbacksCannotMoveOrCloseTimeout() async throws {
        await model.restore()
        await model.start()
        source.send(sample(1, received: 1))
        source.send(sample(8, received: 8, accuracy: 80))
        source.send(sample(150, received: 11))
        source.send(.access(.reduced))
        try await waitUntil { self.model.recording.access == .reduced }
        XCTAssertEqual(model.recording.lastPoint?.timestamp, time(1))
        source.send(sample(5, received: 11.1))
        try await waitUntil { self.model.recording.signal == .lost }
        XCTAssertNil(model.recording.lastPoint)
        source.send(sample(1, received: 1))
        source.send(sample(3, received: 3))
        source.send(sample(12, received: 12, accuracy: .nan))
        source.send(sample(13, received: 19))
        source.send(.access(.precise))
        try await waitUntil { self.model.recording.access == .precise }
        XCTAssertEqual(model.recording.signal, .lost)
        source.send(sample(20, received: 20))
        try await waitUntil { self.model.recording.signal == .valid }
        await model.stop()
        let session = try XCTUnwrap(model.sessions.first)
        XCTAssertEqual(session.gaps, [Gap(from: time(1), to: time(20), reason: .signalLost)])
        XCTAssertEqual(session.points.map(\.timestamp), [time(1), time(20)])
        XCTAssertEqual(session.points.map(\.startsLeg), [true, true])
    }

    func testResumeFromCheckpointIgnoresCachedAndInaccurateFixes() async throws {
        clock.advance(to: 50)
        let store = InMemoryRepository([SkiFixtures.interrupted], now: clock.now)
        let app = makeModel(store, source)
        await app.restore()
        XCTAssertEqual(source.starts, 0)
        await app.resume()
        source.send(sample(49, received: 50))
        source.send(sample(51, received: 51, accuracy: 100))
        source.send(sample(54, received: 54))
        try await waitUntil { app.recording.signal == .valid }
        clock.advance(to: 55)
        await app.stop()
        let session = try XCTUnwrap(app.sessions.first)
        XCTAssertEqual(session.gaps, [Gap(from: time(30), to: time(54), reason: .interrupted)])
        XCTAssertEqual(session.legs.map(\.count), [31, 1])
        XCTAssertEqual(session.points.last?.distanceDeltaM, 0)
        XCTAssertNil(session.points.last?.altitudeDeltaM)
    }

    func testIntentStopRejectsCommandsDuringFinalWrite() async throws {
        let store = SuspendedStore()
        let app = makeModel(store, source)
        await app.restore()
        await app.start()
        let id = try XCTUnwrap(app.recording.sessionID)
        let stop = Task { await app.recordingCommand(.stop) { true } }
        try await waitUntil { await store.blocked }
        for command in [RecordingCommand.start, .stop, .toggle] {
            let reply = await app.recordingCommand(command) { true }
            XCTAssertEqual(reply, .busy)
        }
        let repeatStop = await app.stopRecording(sessionID: id)
        XCTAssertEqual(repeatStop, .busy)
        await store.unblock()
        let reply = await stop.value
        XCTAssertEqual(reply, .saved)
        XCTAssertEqual(app.sessions.map(\.id), [id])
        XCTAssertEqual(source.starts, 1)
    }

    func testStopQueuesBehindSuspendedCheckpointAndRejectsLateEvents() async throws {
        let store = SuspendedStore()
        let app = makeModel(store, source)
        await app.restore()
        await app.start()
        source.send(SkiFixtures.replay[0])
        try await waitUntil { app.recording.signal == .valid }
        let checkpoint = Task { await app.background() }
        try await waitUntil { await store.blocked }
        source.send(SkiFixtures.replay[1])
        try await waitUntil { app.recording.lastPoint?.timestamp == self.time(1) }
        let stop = Task { await app.stop() }
        try await waitUntil { app.recording.state == .stopping }
        XCTAssertNil(app.lastRunSummary)
        source.send(SkiFixtures.replay[2])
        clock.advance(to: 60)
        await store.unblock()
        await checkpoint.value
        await stop.value
        let overlapping = await store.overlapping
        XCTAssertFalse(overlapping)
        let commits = await store.commits
        XCTAssertEqual(commits.map { $0.points.count }, [0, 1, 2])
        XCTAssertEqual(commits.last?.endedAt, time(1))
        XCTAssertEqual(app.recording.state, .idle)
        XCTAssertEqual(app.sessions, Array(commits.suffix(1)))
    }

    func testLatestResultNeverUsesPreviousRideDuringRecordingOrFailedStop() async throws {
        clock.advance(to: 150)
        let store = InMemoryRepository([SkiFixtures.day], now: clock.now)
        let app = makeModel(store, source)
        await app.restore()
        XCTAssertEqual(app.lastRunSummary?.metrics, SkiFixtures.dayAnalysis.metrics)
        await app.start()
        let id = try XCTUnwrap(app.recording.sessionID)
        XCTAssertNil(app.lastRunSummary)
        await store.simulateWriteFailure(true)
        await app.stop()
        XCTAssertEqual(app.issue, .storage)
        XCTAssertNil(app.lastRunSummary)
        await store.simulateWriteFailure(false)
        await app.stop()
        let saved = try XCTUnwrap(app.lastRunSummary)
        XCTAssertEqual(saved.session.id, id)
        XCTAssertNil(saved.metrics.confirmedMaxMps)
        XCTAssertNil(saved.metrics.averageMps)
        await app.delete(id: id)
        XCTAssertEqual(app.lastRunSummary?.session.id, SkiFixtures.day.id)
        await app.deleteAll()
        XCTAssertNil(app.lastRunSummary)
    }

    func testTimerSaveFailureThenStopRetryPreservesAllPointsAndEnd() async throws {
        await model.restore()
        await model.start()
        source.send(SkiFixtures.replay[0])
        try await waitUntil { self.model.recording.signal == .valid }
        await repository.simulateWriteFailure(true)
        clock.advance(to: 5)
        try await waitUntil { self.model.issue == .storage }
        XCTAssertEqual(model.recording.state, .recording)
        source.send(SkiFixtures.replay[5])
        try await waitUntil { self.model.recording.lastPoint?.timestamp == self.time(5) }
        await model.stop()
        XCTAssertEqual(model.recording.state, .failed)
        XCTAssertNil(model.lastRunSummary)
        XCTAssertTrue(model.sessions.isEmpty)
        clock.advance(to: 22)
        source.send(SkiFixtures.replay[22])
        await repository.simulateWriteFailure(false)
        await model.stop()
        XCTAssertNil(model.issue)
        XCTAssertEqual(try XCTUnwrap(model.lastRunSummary).session.points.count, 2)
        XCTAssertEqual(model.sessions.first?.points.count, 2)
        XCTAssertEqual(model.sessions.first?.endedAt, time(5))
    }
}

extension IntegrationTests {
    func testSignalLossThenRevocationDuringPendingWrite() async throws {
        let store = SuspendedStore()
        let app = makeModel(store, source)
        await app.restore()
        await app.start()
        source.send(SkiFixtures.replay[0])
        try await waitUntil { app.recording.signal == .valid }
        clock.advance(to: 11)
        try await waitUntil { await store.blocked }
        XCTAssertEqual(app.recording.signal, .lost)
        source.send(.access(.restricted))
        try await waitUntil { app.recording.state == .stopping }
        await store.unblock()
        try await waitUntil { app.recording.state == .interrupted }
        let stored = await store.unfinished()
        XCTAssertEqual(
            stored?.gaps,
            [
                Gap(from: time(0), to: time(11), reason: .signalLost),
                Gap(from: time(11), to: nil, reason: .permissionLost),
            ])
        XCTAssertEqual(app.recording.access, .restricted)
        XCTAssertEqual(app.issue, .permission)
        clock.advance(to: 42)
        await app.stop()
        XCTAssertEqual(app.sessions.first?.endedAt, time(11))
        XCTAssertEqual(app.sessions.first?.gaps.last?.to, time(11))
    }

    func testStorageRecoveryWhileRecordingClearsErrorAndRetainsFixes() async throws {
        await model.restore()
        await model.start()
        await repository.simulateWriteFailure(true)
        await model.background()
        try await waitUntil { self.model.issue == .storage }
        source.send(SkiFixtures.replay[0])
        try await waitUntil { self.model.recording.signal == .valid }
        await repository.simulateWriteFailure(false)
        await model.background()
        try await waitUntil { self.model.issue == nil }
        let saved = await repository.unfinished()
        XCTAssertEqual(saved?.points.count, 1)
        XCTAssertEqual(model.recording.state, .recording)
        await model.stop()
        XCTAssertEqual(model.sessions.first?.points, saved?.points)
    }
}
