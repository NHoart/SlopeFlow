import XCTest

@testable import SkiApp

@MainActor final class PisteRecognitionIntegrationTests: XCTestCase {
    private func app(_ repository: any SessionRepository, access: Access = .precise) async -> AppModel {
        let source = ReplaySource(events: Array(SkiFixtures.replay.prefix(61)), access: access)
        let service = RecordingController(
            repository: repository, source: source, filter: GPSFilter(), now: { SkiFixtures.t0 },
            ticks: { AsyncStream { $0.finish() } })
        let model = AppModel(service: service, repository: repository)
        await model.restore()
        return model
    }

    private func start(_ model: AppModel) async throws -> UUID {
        await model.start()
        for _ in 0..<5000 {
            if model.recording.lastPoint?.timestamp == SkiFixtures.t0.addingTimeInterval(60) { break }
            await Task.yield()
        }
        XCTAssertEqual(model.recording.lastPoint?.timestamp, SkiFixtures.t0.addingTimeInterval(60))
        XCTAssertNil(model.issue)
        return try XCTUnwrap(model.recording.sessionID)
    }

    private func prepare(_ model: AppModel) async throws -> Piste {
        let first = try await start(model)
        await model.stop()
        await model.editPiste(.create(name: "West", sessionID: first))
        return try XCTUnwrap(model.pistes.first)
    }

    func testStopReopenCorrectAndRemoveWithoutReclassifyingHistory() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FileSessionRepository(directory: directory)
        let model = await app(store)
        let piste = try await prepare(model)
        let marker = PisteMarker(coordinate: piste.referenceRoute[0][20], category: .rest, name: "Bank")
        await model.editPiste(.marker(pisteID: piste.id, change: .add(marker)))
        let id = try await start(model)
        XCTAssertNil(model.activePiste)
        await model.background()
        let open = try await store.unfinished()
        XCTAssertNil(open?.pisteID)
        await model.stop()
        let next = await app(FileSessionRepository(directory: directory))
        let ride = try XCTUnwrap(next.sessions.first { $0.id == id })
        XCTAssertEqual(ride.automaticPiste, true)
        XCTAssertEqual(ride.pisteID, piste.id)
        XCTAssertEqual(next.pisteProfile(for: piste.id)?.traces.count, 2)
        XCTAssertEqual(next.sessions.filter { $0.automaticPiste == true }.count, 1)
        let segment = try XCTUnwrap(next.analysis(for: id)?.segments.first)
        await next.correct(sessionID: id, segmentID: segment.id, kind: .pause)
        XCTAssertEqual(next.sessions.first { $0.id == id }?.automaticPiste, true)
        XCTAssertEqual(next.pisteProfile(for: piste.id)?.traces.count, 1)
        await next.correct(sessionID: id, segmentID: segment.id, kind: nil)

        // Fail the catalog commit after detachment. Recovery must also restore origin.
        let failing = FileSessionRepository(directory: directory, beforeWrite: { url in
            if url.lastPathComponent == "catalog.json", FileManager.default.fileExists(atPath: url.path),
                let catalog = try? JSONDecoder().decode(PisteCatalog.self, from: Data(contentsOf: url)),
                !catalog.undo.isEmpty { throw RecordingIssue.storage }
        })
        do {
            try await failing.apply(.delete(id: piste.id))
            XCTFail("Unexpected catalog commit")
        } catch { XCTAssertEqual(error as? RecordingIssue, .storage) }
        let recovered = await app(FileSessionRepository(directory: directory))
        XCTAssertEqual(recovered.sessions.first { $0.id == id }, ride)
        XCTAssertEqual(recovered.pistes.first?.markers, [marker])
        await recovered.editPiste(.assign(sessionID: id, pisteID: piste.id))
        XCTAssertNil(recovered.sessions.first { $0.id == id }?.automaticPiste)
        await recovered.editPiste(.assign(sessionID: id, pisteID: nil))
        let reopened = await app(FileSessionRepository(directory: directory))
        XCTAssertEqual(reopened.sessions.first { $0.id == id }, ride.assigned(to: nil))
        XCTAssertEqual(reopened.pisteProfile(for: piste.id)?.traces.count, 1)
        XCTAssertEqual(reopened.pistes.first?.markers, [marker])
    }

    func testExplicitChoiceOptOutReducedAccessAndStopRetry() async throws {
        let store = InMemoryRepository()
        let model = await app(store)
        let piste = try await prepare(model)
        model.selectNextPiste(piste.id)
        let manual = try await start(model)
        await model.stop()
        let chosen = try XCTUnwrap(model.sessions.first { $0.id == manual })
        XCTAssertEqual(chosen.pisteID, piste.id)
        XCTAssertNil(chosen.automaticPiste)
        XCTAssertNil(model.pendingPisteSession)
        model.selectNextPiste(nil)
        let excluded = try await start(model)
        await model.stop()
        XCTAssertNil(model.sessions.first { $0.id == excluded }?.pisteID)
        XCTAssertTrue(model.automaticNextPiste)
        XCTAssertNil(model.pendingPisteSession)
        let retry = try await start(model)
        await store.simulateWriteFailure(true)
        await model.stop()
        XCTAssertEqual(model.recording.state, .failed)
        XCTAssertNil(model.activePiste)
        let unfinished = await store.unfinished()
        XCTAssertNil(unfinished?.pisteID)
        await store.simulateWriteFailure(false)
        await model.stop()
        XCTAssertEqual(model.sessions.first { $0.id == retry }?.automaticPiste, true)
        let reduced = await app(store, access: .reduced)
        let id = try await start(reduced)
        await reduced.stop()
        XCTAssertNil(reduced.sessions.first { $0.id == id }?.pisteID)
    }

    func testDifferentManualPisteWinsAndAutomaticCanBeReenabled() async throws {
        let store = InMemoryRepository()
        let model = await app(store)
        let matching = try await prepare(model)
        let otherRide = SkiFixtures.day.replacing(points: Array(SkiFixtures.day.points.dropFirst(61)))
        try await store.save(otherRide)
        await model.editPiste(.create(name: "Ost", sessionID: otherRide.id))
        let other = try XCTUnwrap(model.pistes.first { $0.id != matching.id })
        model.selectNextPiste(other.id)
        let manual = try await start(model)
        await model.stop()
        XCTAssertEqual(model.sessions.first { $0.id == manual }?.pisteID, other.id)
        model.selectNextPiste(nil)
        model.recognizeNextPiste()
        let automatic = try await start(model)
        await model.stop()
        XCTAssertEqual(model.sessions.first { $0.id == automatic }?.pisteID, matching.id)
        await model.editPiste(.assign(sessionID: automatic, pisteID: other.id))
        let corrected = try XCTUnwrap(model.sessions.first { $0.id == automatic })
        XCTAssertEqual(corrected.pisteID, other.id)
        XCTAssertNil(corrected.automaticPiste)
    }

    func testFinishingRestoredCheckpointNeverGuesses() async throws {
        let store = InMemoryRepository()
        let model = await app(store)
        _ = try await prepare(model)
        let id = try await start(model)
        await model.background()
        let recovered = await app(store)
        XCTAssertEqual(recovered.recording.state, .interrupted)
        await recovered.stop()
        XCTAssertNil(recovered.issue)
        let ride = try XCTUnwrap(recovered.sessions.first { $0.id == id })
        XCTAssertEqual(ride.points.count, 61)
        XCTAssertNil(ride.pisteID)
        XCTAssertEqual(recovered.pendingPisteSession?.id, id)
    }
}

extension PisteRecognitionIntegrationTests {
    func testFailedStopAndFailedChoiceRemainRetryable() async throws {
        let store = InMemoryRepository([SkiFixtures.day])
        let model = await app(store)
        XCTAssertNil(model.pendingPisteSession) // Existing usable, unassigned ride.
        let id = try await start(model)
        await store.simulateWriteFailure(true)
        await model.stop()
        XCTAssertEqual(model.recording.state, .failed)
        XCTAssertEqual(model.issue, .storage)
        XCTAssertNil(model.pendingPisteSession)
        await store.simulateWriteFailure(false)
        await model.handleActivity(.retry, sessionID: id)
        XCTAssertEqual(model.pendingPisteSession?.id, id)
        let edit = PisteEdit.assign(sessionID: id, pisteID: nil, onlyIfPending: true)
        await store.simulateWriteFailure(true)
        await model.editPiste(edit)
        XCTAssertEqual(model.issue, .storage)
        XCTAssertEqual(model.pendingPisteSession?.id, id)
        await store.simulateWriteFailure(false)
        await model.editPiste(edit)
        XCTAssertNil(model.issue)
        let reopened = await app(store)
        XCTAssertNil(reopened.pendingPisteSession)
        XCTAssertEqual(reopened.sessions.count, 2)
        XCTAssertEqual(reopened.sessions.first { $0.id == id }?.points.count, 61)
    }

    func testShortcutAndBackgroundActivityStopQueueBySessionAcrossLaunches() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = await app(FileSessionRepository(directory: directory))
        let first = try await start(model)
        let reply = await model.recordingCommand(.stop) { true }
        XCTAssertEqual(reply, .saved)
        XCTAssertEqual(model.pendingPisteSession?.id, first)
        let second = try await start(model)
        await model.editPiste(.assign(sessionID: first, pisteID: nil, onlyIfPending: true))
        XCTAssertEqual(model.pendingPisteSession?.id, first)
        model.enteredBackground()
        await model.background()
        await model.handleActivity(.stop, sessionID: first)
        XCTAssertEqual(model.recording.sessionID, second)
        await model.handleActivity(.stop, sessionID: second)
        await model.handleActivity(.stop, sessionID: second)
        let reopened = await app(FileSessionRepository(directory: directory))
        XCTAssertEqual(Set(reopened.sessions.filter(\.needsPisteChoice).map(\.id)), [first, second])
        await reopened.editPiste(.create(name: "West", sessionID: first, onlyIfPending: true))
        let piste = try XCTUnwrap(reopened.pistes.first)
        XCTAssertEqual(reopened.pendingPisteSession?.id, second)
        await reopened.editPiste(.assign(sessionID: second, pisteID: piste.id, onlyIfPending: true))
        let next = await app(FileSessionRepository(directory: directory))
        XCTAssertNil(next.pendingPisteSession)
        XCTAssertEqual(next.sessions(for: piste.id).count, 2)
        XCTAssertTrue(next.sessions.allSatisfy { $0.automaticPiste == nil })
        // A delayed question cannot detach a manual assignment or replace an automatic one.
        await next.editPiste(.assign(sessionID: first, pisteID: nil, onlyIfPending: true))
        XCTAssertEqual(next.issue, .invalidState)
        let third = try await start(next)
        await next.stop()
        XCTAssertNil(next.pendingPisteSession)
        await next.editPiste(.create(name: "Ost", sessionID: third, onlyIfPending: true))
        XCTAssertEqual(next.issue, .invalidState)
        XCTAssertEqual(next.sessions.first { $0.id == third }?.automaticPiste, true)
        XCTAssertEqual(next.sessions(for: piste.id).count, 3)
        XCTAssertEqual(next.pistes, [piste])
    }

    func testCatalogCommitFailureRestoresQuestionAndOptOutSurvivesInterrupt() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let failing = FileSessionRepository(directory: directory, beforeWrite: { url in
            if url.lastPathComponent == "catalog.json", FileManager.default.fileExists(atPath: url.path),
                let catalog = try? JSONDecoder().decode(PisteCatalog.self, from: Data(contentsOf: url)),
                !catalog.undo.isEmpty { throw RecordingIssue.storage }
        })
        let model = await app(failing)
        let id = try await start(model)
        await model.stop()
        let edit = PisteEdit.create(name: "West", sessionID: id, onlyIfPending: true)
        await model.editPiste(edit)
        XCTAssertEqual(model.issue, .storage)
        let reopened = await app(FileSessionRepository(directory: directory))
        XCTAssertTrue(reopened.pistes.isEmpty)
        XCTAssertEqual(reopened.pendingPisteSession?.id, id)
        await reopened.editPiste(edit)
        XCTAssertNil(reopened.pendingPisteSession)
        reopened.selectNextPiste(nil)
        let excluded = try await start(reopened)
        await reopened.background()
        let restored = await app(FileSessionRepository(directory: directory))
        await restored.stop()
        XCTAssertNil(restored.pendingPisteSession)
        XCTAssertNil(restored.sessions.first { $0.id == excluded }?.pisteID)
        XCTAssertEqual(restored.sessions.count, 2)
    }

    func testDeferredChoiceCannotReappearAfterSkipOrOverwriteAnotherRide() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = FileSessionRepository(directory: directory)
        let model = await app(repository)
        let id = try await start(model)
        await model.stop()
        let pending = try XCTUnwrap(model.pendingPisteSession)
        let segment = try XCTUnwrap(model.analysis(for: id)?.segments.first)
        await model.correct(sessionID: id, segmentID: segment.id, kind: .descent)
        XCTAssertEqual(model.pendingPisteSession?.id, id)
        await model.editPiste(.assign(sessionID: id, pisteID: nil, onlyIfPending: true))
        do {
            try await repository.save(pending)
            XCTFail("Stale save restored the question")
        } catch { XCTAssertEqual(error as? RecordingIssue, .invalidState) }
        let second = try await start(model)
        await model.stop()
        await model.editPiste(.create(name: "West", sessionID: id, onlyIfPending: true))
        XCTAssertEqual(model.issue, .invalidState)
        XCTAssertEqual(model.pendingPisteSession?.id, second)
        await model.delete(id: second)
        let reopened = await app(FileSessionRepository(directory: directory))
        XCTAssertTrue(reopened.pistes.isEmpty)
        XCTAssertNil(reopened.pendingPisteSession)
        XCTAssertEqual(reopened.sessions.map(\.id), [id])
        XCTAssertEqual(reopened.sessions.first?.overrides.count, 1)
    }

    func testLiftAloneDoesNotAskDespiteUsableRoute() async throws {
        let store = InMemoryRepository()
        let source = ReplaySource(events: Array(SkiFixtures.replay[60...100]))
        let service = RecordingController(
            repository: store, source: source, filter: GPSFilter(),
            now: { SkiFixtures.t0.addingTimeInterval(60) }, ticks: { AsyncStream { $0.finish() } })
        let model = AppModel(service: service, repository: store)
        await model.restore()
        await model.start()
        for _ in 0..<5000 {
            if model.recording.lastPoint?.timestamp == SkiFixtures.t0.addingTimeInterval(100) { break }
            await Task.yield()
        }
        await model.stop()
        let ride = try XCTUnwrap(model.sessions.first)
        XCTAssertTrue(ride.hasReferenceRoute)
        XCTAssertTrue(SkiAnalyzer().analyze(ride).segments.contains { $0.effective == .lift })
        XCTAssertNil(model.pendingPisteSession)
    }
}
