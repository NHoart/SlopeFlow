import XCTest

@testable import SkiApp

@MainActor final class PisteProfileIntegrationTests: XCTestCase {
    func testExistingAssignedFilesBenefitAfterReloadWithoutRewriting() async throws {
        let (_, rides) = SkiFixtures.partialProfile()
        let profile = try await restoredProfile(rides)
        XCTAssertEqual(profile.partial.count, 6)
        XCTAssertEqual(profile.medianSeconds, 58)
        XCTAssertEqual(profile.medianDistanceM, 464)
        XCTAssertTrue(PisteRelief(profile).available)
        XCTAssertGreaterThan(PisteGeometry(profile).tracks.count, 6)
    }

    func testShortProfileAndBothRunIDsSurviveFileReload() async throws {
        let (piste, rides) = SkiFixtures.shortProfile()
        let expected = PisteProfile.calculate(for: piste, sessions: rides, analyzer: SkiAnalyzer())
        let restored = try await restoredProfile(rides)
        XCTAssertEqual(restored.sessionCount, 9)
        XCTAssertEqual(restored.traces.count, 10)
        XCTAssertEqual(restored.traces.map(\.id), expected.traces.map(\.id))
        XCTAssertEqual(restored.traces.map(\.segmentIDs), expected.traces.map(\.segmentIDs))
        XCTAssertEqual(restored.medianSeconds, expected.medianSeconds)
    }

    private func restoredProfile(_ rides: [SkiSession]) async throws -> PisteProfile {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FileSessionRepository(directory: directory)
        for ride in rides { try await store.save(ride.assigned(to: nil)) }
        try await store.apply(.create(name: "West", sessionID: rides[0].id))
        let pistes = try await store.pistes()
        let id = try XCTUnwrap(pistes.first?.id)
        for ride in rides.dropFirst() { try await store.apply(.assign(sessionID: ride.id, pisteID: id)) }
        func files() throws -> [String: Data] {
            let paths = rides.map { $0.id.uuidString + ".json" } + ["Pistes/catalog.json"]
            return try Dictionary(uniqueKeysWithValues: paths.map {
                ($0, try Data(contentsOf: directory.appending(path: $0)))
            })
        }
        let before = try files()
        let reopened = FileSessionRepository(directory: directory)
        let service = RecordingController(repository: reopened, source: TimerSource(), filter: GPSFilter())
        let model = AppModel(service: service, repository: reopened)
        await model.restore()
        let profile = try XCTUnwrap(model.pisteProfile(for: id))
        XCTAssertEqual(try files(), before)
        return profile
    }

    func testRebuildOnAssignmentCorrectionDeletionAndFileReload() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        func open() async -> AppModel {
            let store = FileSessionRepository(directory: directory)
            let service = RecordingController(repository: store, source: TimerSource(), filter: GPSFilter())
            let model = AppModel(service: service, repository: store)
            await model.restore()
            return model
        }
        let store = FileSessionRepository(directory: directory)
        let day = SkiFixtures.day
        let other = SkiSession(
            id: UUID(), startedAt: day.startedAt, endedAt: day.points[60].timestamp, timeZoneID: day.timeZoneID,
            points: Array(day.points.prefix(61)), gaps: [], overrides: [])
        try await store.save(day)
        try await store.save(other)
        let model = await open()
        await model.editPiste(.create(name: "West", sessionID: day.id))
        await model.editPiste(.create(name: "Ost", sessionID: other.id))
        let west = try XCTUnwrap(model.pistes.first { $0.name == "West" }?.id)
        let east = try XCTUnwrap(model.pistes.first { $0.name == "Ost" }?.id)
        XCTAssertEqual(model.pisteProfile(for: west)?.traces.count, 1)
        XCTAssertEqual(model.pisteProfile(for: east)?.traces.count, 1)
        await model.editPiste(.assign(sessionID: other.id, pisteID: west))
        XCTAssertEqual(model.pisteProfile(for: east)?.sessionCount, 0)
        let both = try XCTUnwrap(model.pisteProfile(for: west))
        XCTAssertEqual(both.traces.count, 2)
        XCTAssertEqual(Set(both.traces.map(\.id)).count, 2)
        await model.correct(sessionID: other.id, segmentID: other.points[0].id, kind: .pause)
        let single = try XCTUnwrap(model.pisteProfile(for: west))
        XCTAssertEqual(single.excluded, [other.id: .noDescent])
        XCTAssertTrue(single.isProvisional)

        let restored = await open()
        XCTAssertEqual(restored.pisteProfile(for: west), single)
        await restored.correct(sessionID: other.id, segmentID: other.points[0].id, kind: nil)
        XCTAssertEqual(restored.pisteProfile(for: west), both)
        await restored.delete(id: day.id)
        XCTAssertEqual(restored.pisteProfile(for: west)?.traces.map(\.id.sessionID), [other.id])
        let afterDeletion = await open()
        XCTAssertEqual(afterDeletion.pisteProfile(for: west), restored.pisteProfile(for: west))
        await afterDeletion.deleteAll()
        XCTAssertEqual(afterDeletion.pisteProfile(for: west)?.sessionCount, 0)
        await afterDeletion.editPiste(.delete(id: west))
        XCTAssertNil(afterDeletion.pisteProfile(for: west))
    }
}
