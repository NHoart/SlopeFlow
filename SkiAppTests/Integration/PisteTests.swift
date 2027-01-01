import XCTest

@testable import SkiApp

@MainActor final class PisteTests: XCTestCase {
    private let day = SkiFixtures.day
    private let clock = TestClock()

    private func folder() -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func model(_ repository: any SessionRepository) -> AppModel {
        let service = RecordingController(
            repository: repository, source: TimerSource(), filter: GPSFilter(),
            now: clock.now, ticks: { AsyncStream { $0.finish() } })
        return AppModel(service: service, repository: repository)
    }

    func testLegacyJSONAndIndependentReferenceWithGaps() async throws {
        let directory = folder()
        let store = FileSessionRepository(directory: directory)
        let session = day.replacing(
            gaps: [Gap(from: day.points[20].timestamp, to: day.points[41].timestamp, reason: .signalLost)])
        try await store.save(session)
        let file = directory.appending(path: session.id.uuidString + ".json")
        let bytes = try Data(contentsOf: file)
        let envelope = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        let old = try XCTUnwrap(envelope["session"] as? [String: Any])
        XCTAssertNil(old["pisteID"])
        let app = model(FileSessionRepository(directory: directory))
        await app.restore()
        XCTAssertEqual(app.sessions, [session])
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        await app.editPiste(.create(name: "  Südhang \n", sessionID: session.id))
        let piste = try XCTUnwrap(app.pistes.first)
        XCTAssertEqual(piste.name, "Südhang")
        XCTAssertEqual(piste.referenceRoute.map(\.count), [21, 80])
        XCTAssertEqual(piste.referenceRoute.last?.first?.latitude, day.points[41].latitude)
        XCTAssertEqual(app.sessions, [session.assigned(to: piste.id)])
        await app.deleteAll()
        let next = model(FileSessionRepository(directory: directory))
        await next.restore()
        XCTAssertEqual(next.sessions, [])
        XCTAssertEqual(next.pistes, [piste])
        await next.editPiste(.delete(id: piste.id))
        XCTAssertEqual(next.pistes, [])
    }

    func testRejectsInvalidNamesMissingIDsAndUnusableRoutes() async throws {
        let store = InMemoryRepository([day])
        try await store.apply(.create(name: "Berg", sessionID: day.id))
        let original = await store.pistes()
        let assigned = await store.list()
        for name in ["", " \n ", "Nord\nHang", "Ohne Piste", " bERG ", String(repeating: "a", count: 61)] {
            do {
                try await store.apply(.create(name: name, sessionID: day.id))
                XCTFail(name)
            } catch { XCTAssertEqual(error as? RecordingIssue, .invalidState) }
        }
        let after = await store.pistes()
        let sessions = await store.list()
        XCTAssertEqual(after, original)
        XCTAssertEqual(sessions, assigned)
        do {
            try await store.apply(.assign(sessionID: day.id, pisteID: UUID()))
            XCTFail()
        } catch { XCTAssertEqual(error as? RecordingIssue, .invalidState) }
        for session in [
            SkiFixtures.interrupted, day.replacing(points: []), day.replacing(points: [day.points[0]]),
            day.replacing(points: [day.points[0], day.points[60]]),
            day.replacing(points: Array(day.points.suffix(10))),
        ] {
            XCTAssertFalse(session.hasReferenceRoute)
            do {
                try await InMemoryRepository([session]).apply(.create(name: "Berg", sessionID: session.id))
                XCTFail()
            } catch { XCTAssertEqual(error as? RecordingIssue, .invalidState) }
        }
    }

    func testSelectionCheckpointRelaunchResumeStopAndNextRuns() async throws {
        let directory = folder()
        let repository = FileSessionRepository(directory: directory, now: clock.now)
        try await repository.save(day)
        let app = model(repository)
        await app.restore()
        await app.editPiste(.create(name: "Ost", sessionID: day.id))
        let east = try XCTUnwrap(app.pistes.first)
        await app.editPiste(.create(name: "West", sessionID: day.id))
        let west = try XCTUnwrap(app.pistes.first { $0.name == "West" })
        app.selectNextPiste(east.id)
        clock.advance(to: 150)
        await app.start()
        let id = try XCTUnwrap(app.recording.sessionID)
        let first = try await repository.load(id: id)
        XCTAssertEqual(first?.pisteID, east.id)
        XCTAssertNil(app.nextPisteID)
        XCTAssertEqual(app.sessions(for: east.id), [])
        app.selectNextPiste(west.id)
        let deleted = await app.editPiste(.delete(id: east.id))
        XCTAssertFalse(deleted)
        clock.advance(to: 157)
        await app.background()
        let saved = try await repository.unfinished()
        XCTAssertEqual(saved?.pisteID, east.id)
        let next = model(FileSessionRepository(directory: directory, now: clock.now))
        clock.advance(to: 200)
        await next.restore()
        XCTAssertEqual(next.recording.state, .interrupted)
        XCTAssertEqual(next.activePiste, east)
        XCTAssertEqual(next.recording.elapsedSeconds, 7)
        await next.resume()
        XCTAssertEqual(next.recording.sessionID, id)
        XCTAssertEqual(next.activePiste, east)
        clock.advance(to: 210)
        await next.stop()
        XCTAssertEqual(next.sessions(for: east.id).map(\.id), [id])
        XCTAssertEqual(next.sessions.first?.gaps.count, 1)
        next.selectNextPiste(west.id)
        clock.advance(to: 220)
        await next.start()
        await next.stop()
        XCTAssertEqual(next.sessions.first?.pisteID, west.id)
        clock.advance(to: 230)
        await next.start()
        await next.stop()
        XCTAssertNil(next.sessions.first?.pisteID)
        XCTAssertEqual(next.sessions(for: west.id).count, 2)
        XCTAssertEqual(next.sessions(for: east.id).count, 1)
        let reopened = model(FileSessionRepository(directory: directory))
        await reopened.restore()
        XCTAssertEqual(reopened.sessions, next.sessions)
        XCTAssertEqual(reopened.pistes, next.pistes)
    }

    func testRenameCorrectionReassignmentAndDeletePreserveRides() async throws {
        let directory = folder()
        let store = FileSessionRepository(directory: directory)
        try await store.save(day)
        let other = SkiFixtures.interrupted.replacing(end: day.endedAt)
        try await store.save(other)
        let app = model(store)
        await app.restore()
        await app.editPiste(.create(name: "Rot", sessionID: day.id))
        let route = try XCTUnwrap(app.pistes.first)
        await app.editPiste(.rename(id: route.id, name: " Blau "))
        XCTAssertEqual(app.pistes.first?.name, "Blau")
        XCTAssertEqual(app.pistes.first?.id, route.id)
        XCTAssertEqual(app.pistes.first?.referenceRoute, route.referenceRoute)
        let segment = try XCTUnwrap(app.analysis(for: day.id)?.segments.first)
        await app.correct(sessionID: day.id, segmentID: segment.id, kind: .pause)
        let edited = try XCTUnwrap(app.sessions(for: route.id).first)
        XCTAssertEqual(edited.overrides.first?.kind, .pause)
        await app.editPiste(.assign(sessionID: day.id, pisteID: nil))
        XCTAssertTrue(app.sessions(for: route.id).isEmpty)
        await app.editPiste(.assign(sessionID: day.id, pisteID: route.id))
        await app.editPiste(.assign(sessionID: other.id, pisteID: route.id))
        XCTAssertEqual(app.sessions(for: route.id).count, 2)
        app.selectNextPiste(route.id)
        await app.editPiste(.delete(id: route.id))
        XCTAssertNil(app.nextPisteID)
        let next = model(FileSessionRepository(directory: directory))
        await next.restore()
        XCTAssertTrue(next.pistes.isEmpty)
        XCTAssertEqual(next.sessions.count, 2)
        XCTAssertTrue(next.sessions.contains(edited.assigned(to: nil)))
        XCTAssertTrue(next.sessions.contains(other))
    }

    func testSearchDuplicateRenameAndUnknownStartID() async throws {
        let store = FileSessionRepository(directory: folder())
        try await store.save(day)
        let app = model(store)
        await app.restore()
        await app.editPiste(.create(name: "Westhang", sessionID: day.id))
        await app.editPiste(.create(name: "Osthang", sessionID: day.id))
        let all = app.pistes(matching: " ")
        XCTAssertEqual(all.map(\.name), ["Osthang", "Westhang"])
        let west = try XCTUnwrap(all.last)
        XCTAssertEqual(app.pistes(matching: "  WES "), [west])
        XCTAssertTrue(app.pistes(matching: "Nord").isEmpty)
        await app.editPiste(.rename(id: west.id, name: " oSThang "))
        XCTAssertEqual(app.issue, .invalidState)
        XCTAssertEqual(app.pistes, all)
        let source = ReplaySource(events: [])
        let controller = RecordingController(repository: store, source: source, filter: GPSFilter())
        do {
            try await controller.start(pisteID: UUID())
            XCTFail()
        } catch { XCTAssertEqual(error as? RecordingIssue, .invalidState) }
        XCTAssertEqual(source.starts, 0)
        let unfinished = try await store.unfinished()
        XCTAssertNil(unfinished)
    }

    func testFailedStartAndStopRetry() async throws {
        let store = InMemoryRepository([day])
        let app = model(store)
        await app.restore()
        await app.editPiste(.create(name: "Wald", sessionID: day.id))
        let piste = try XCTUnwrap(app.pistes.first)
        app.selectNextPiste(piste.id)
        await store.simulateWriteFailure(true)
        await app.start()
        XCTAssertEqual(app.issue, .storage)
        XCTAssertNil(app.recording.sessionID)
        XCTAssertEqual(app.nextPisteID, piste.id)
        await store.simulateWriteFailure(false)
        await app.start()
        let id = try XCTUnwrap(app.recording.sessionID)
        await store.simulateWriteFailure(true)
        await app.stop()
        XCTAssertEqual(app.recording.state, .failed)
        XCTAssertEqual(app.activePiste, piste)
        await store.simulateWriteFailure(false)
        await app.stop()
        XCTAssertEqual(app.sessions.first { $0.id == id }?.pisteID, piste.id)
        XCTAssertNil(app.nextPisteID)
    }
}

// Fail a particular write, optionally including every subsequent rollback attempt.
private final class WriteFault: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private let failure: Int
    private let persistent: Bool

    init(at failure: Int, persistent: Bool = false) {
        self.failure = failure
        self.persistent = persistent
    }

    func check(_ url: URL) throws {
        try lock.withLock {
            count += 1
            if count == failure || (persistent && count > failure) { throw RecordingIssue.storage }
        }
    }
}

extension PisteTests {
    func testFailedCreationRollsBackToPreviousAssignment() async throws {
        let directory = folder()
        let store = FileSessionRepository(directory: directory)
        try await store.save(day)
        try await store.apply(.create(name: "West", sessionID: day.id))
        let original = try await store.pistes()
        let previous = try await store.list()
        // Fail undo log, session replacement, then catalog commit.
        for write in 1...3 {
            let fault = WriteFault(at: write)
            let app = model(FileSessionRepository(directory: directory, beforeWrite: fault.check))
            await app.restore()
            let success = await app.editPiste(.create(name: "Ost", sessionID: day.id))
            XCTAssertFalse(success)
            XCTAssertEqual(app.issue, .storage)
            XCTAssertEqual(app.sessions, previous)
            XCTAssertEqual(app.pistes, original)
            let reopened = model(FileSessionRepository(directory: directory))
            await reopened.restore()
            XCTAssertNil(reopened.issue)
            XCTAssertEqual(reopened.sessions, previous)
            XCTAssertEqual(reopened.pistes, original)
        }
    }

    func testRelaunchRecoversInterruptedRollbackDuringDeletion() async throws {
        let directory = folder()
        let store = FileSessionRepository(directory: directory)
        try await store.save(day)
        let other = SkiFixtures.interrupted.replacing(end: day.endedAt)
        try await store.save(other)
        try await store.apply(.create(name: "West", sessionID: day.id))
        let original = try await store.pistes()
        let piste = try XCTUnwrap(original.first)
        try await store.apply(.assign(sessionID: other.id, pisteID: piste.id))
        let previous = try await store.list()
        let fault = WriteFault(at: 3, persistent: true)
        let app = model(FileSessionRepository(directory: directory, beforeWrite: fault.check))
        await app.restore()
        await app.editPiste(.delete(id: piste.id))
        XCTAssertEqual(app.issue, .storage)
        let file = directory.appending(path: "Pistes/catalog.json")
        let log = try JSONDecoder().decode(PisteCatalog.self, from: Data(contentsOf: file))
        XCTAssertEqual(log.undo.count, 2)
        let reopened = model(FileSessionRepository(directory: directory))
        await reopened.restore()
        XCTAssertNil(reopened.issue)
        XCTAssertEqual(reopened.pistes, original)
        XCTAssertEqual(reopened.sessions.count, 2)
        for session in previous { XCTAssertTrue(reopened.sessions.contains(session)) }
        let restored = try JSONDecoder().decode(PisteCatalog.self, from: Data(contentsOf: file))
        XCTAssertTrue(restored.undo.isEmpty)
    }

    func testDamagedOrMissingCatalogPreservesFilesAndBlocksDanglingReferences() async throws {
        let directory = folder()
        let store = FileSessionRepository(directory: directory)
        try await store.save(day)
        try await store.apply(.create(name: "West", sessionID: day.id))
        let file = directory.appending(path: "Pistes/catalog.json")
        let session = directory.appending(path: day.id.uuidString + ".json")
        let original = try Data(contentsOf: session)
        let bad = Data("invalid".utf8)
        try bad.write(to: file)
        let app = model(FileSessionRepository(directory: directory))
        await app.restore()
        XCTAssertEqual(app.issue, .corruptData)
        XCTAssertFalse(app.loaded)
        XCTAssertEqual(try Data(contentsOf: file), bad)
        try FileManager.default.removeItem(at: file)
        await app.restore()
        XCTAssertEqual(app.issue, .corruptData)
        XCTAssertFalse(app.loaded)
        XCTAssertEqual(try Data(contentsOf: session), original)
    }
}
