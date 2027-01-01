import XCTest

@testable import SkiApp

@MainActor final class PisteGeometryIntegrationTests: XCTestCase {
    func testCorridorTracksRealAssignmentsCorrectionsAndRemovalAcrossRestarts() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        func open() async -> AppModel {
            let store = FileSessionRepository(directory: directory)
            let service = RecordingController(repository: store, source: TimerSource(), filter: GPSFilter())
            let model = AppModel(service: service, repository: store)
            await model.restore()
            return model
        }
        let day = SkiFixtures.day
        let points = day.points.prefix(61).map {
            TrackPoint(id: UUID(), timestamp: $0.timestamp, latitude: $0.latitude, longitude: $0.longitude + 0.00015,
                       horizontalAccuracyM: 2, altitudeM: $0.altitudeM, verticalAccuracyM: 1,
                       speedMps: 8, speedAccuracyMps: 0.5, distanceDeltaM: $0.distanceDeltaM,
                       altitudeDeltaM: $0.altitudeDeltaM, startsLeg: $0.startsLeg)
        }
        let second = SkiSession(id: UUID(), startedAt: day.startedAt, endedAt: points.last!.timestamp,
                                timeZoneID: day.timeZoneID, points: points, gaps: [], overrides: [])
        let store = FileSessionRepository(directory: directory)
        try await store.save(day)
        try await store.save(second)
        let model = await open()
        await model.editPiste(.create(name: "West", sessionID: day.id))
        let id = try XCTUnwrap(model.pistes.first?.id)
        func geometry(_ model: AppModel) throws -> PisteGeometry {
            PisteGeometry(try XCTUnwrap(model.pisteProfile(for: id)))
        }
        XCTAssertEqual(try geometry(model).tracks.count, 1)
        let single = try geometry(model)
        XCTAssertEqual(single.bands.count, 1)
        await model.editPiste(.assign(sessionID: second.id, pisteID: id))
        let both = try geometry(model)
        XCTAssertEqual(both.tracks.count, 2)
        XCTAssertEqual(both.bands.count, 1)
        let first = try XCTUnwrap(single.bands.first?.sections.first)
        let wider = try XCTUnwrap(both.bands.first?.sections.first)
        XCTAssertGreaterThan(wider.right.x - wider.left.x, first.right.x - first.left.x + 10)
        await model.correct(sessionID: second.id, segmentID: points[0].id, kind: .pause)
        XCTAssertEqual(try geometry(model), single)
        await model.correct(sessionID: second.id, segmentID: points[0].id, kind: nil)
        let restored = await open()
        XCTAssertEqual(try geometry(restored), both)
        await restored.editPiste(.assign(sessionID: second.id, pisteID: nil))
        XCTAssertEqual(try geometry(restored), single)
        await restored.editPiste(.assign(sessionID: second.id, pisteID: id))
        XCTAssertEqual(try geometry(restored), both)
        await restored.delete(id: second.id)
        XCTAssertEqual(try geometry(restored), single)
        await restored.delete(id: day.id)
        let empty = await open()
        XCTAssertTrue(try geometry(empty).tracks.isEmpty)
    }
}
