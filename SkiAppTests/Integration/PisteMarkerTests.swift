import XCTest

@testable import SkiApp

@MainActor final class PisteMarkerTests: XCTestCase {
    private let day = SkiFixtures.day

    private func folder() -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func create(in directory: URL) async throws -> Piste {
        let store = FileSessionRepository(directory: directory)
        try await store.save(day)
        try await store.apply(.create(name: "Nord", sessionID: day.id))
        let pistes = try await store.pistes()
        return try XCTUnwrap(pistes.first)
    }

    func testLegacyCatalogReadAndFirstWriteLeaveSessionUntouched() async throws {
        let directory = folder()
        let piste = try await create(in: directory)
        let file = directory.appending(path: "Pistes/catalog.json")
        let sessionFile = directory.appending(path: day.id.uuidString + ".json")
        let original = try Data(contentsOf: sessionFile)
        let route = try JSONSerialization.jsonObject(with: JSONEncoder().encode(piste.referenceRoute))
        let legacy = try JSONSerialization.data(withJSONObject: [
            "schemaVersion": 1, "undo": [],
            "pistes": [["id": piste.id.uuidString, "name": piste.name, "referenceRoute": route]],
        ])
        try legacy.write(to: file)
        let store = FileSessionRepository(directory: directory)
        let read = try await store.pistes()
        XCTAssertEqual(read, [piste])
        XCTAssertEqual(try Data(contentsOf: file), legacy)
        let marker = PisteMarker(coordinate: piste.referenceRoute[0][27], category: .viewpoint,
                                 name: " Fels ", note: "  Blick\nins Tal ")
        try await store.apply(.marker(pisteID: piste.id, change: .add(marker)))
        let migrated = try JSONDecoder().decode(PisteCatalog.self, from: Data(contentsOf: file))
        XCTAssertEqual(migrated.schemaVersion, 2)
        XCTAssertEqual(migrated.pistes.first?.markers, [marker])
        XCTAssertEqual(marker.name, "Fels")
        XCTAssertEqual(marker.note, "Blick\nins Tal")
        XCTAssertEqual(migrated.pistes.first?.referenceRoute, piste.referenceRoute)
        XCTAssertEqual(try Data(contentsOf: sessionFile), original)
    }

    func testReopenMoveRenameDeleteRideAndDeleteMarker() async throws {
        let directory = folder()
        let piste = try await create(in: directory)
        let store = FileSessionRepository(directory: directory)
        let first = PisteMarker(coordinate: piste.referenceRoute[0][2], category: .spot, name: "Kurve")
        let second = PisteMarker(coordinate: piste.referenceRoute[0][7], category: .rest, name: "Bank")
        for marker in [first, second] {
            try await store.apply(.marker(pisteID: piste.id, change: .add(marker)))
        }
        try await store.apply(.rename(id: piste.id, name: "West"))
        try await store.delete(id: day.id)
        let next = FileSessionRepository(directory: directory)
        let loaded = try await next.pistes()
        XCTAssertEqual(loaded.first?.name, "West")
        XCTAssertEqual(loaded.first?.markers, [first, second])
        let moved = PisteMarker(id: first.id, coordinate: piste.referenceRoute[0][5],
                                category: .caution, name: "Engstelle", note: "Meine Erinnerung")
        try await next.apply(.marker(pisteID: piste.id, change: .update(moved)))
        try await next.apply(.marker(pisteID: piste.id, change: .delete(second.id)))
        try await next.deleteAll()
        let reopened = try await FileSessionRepository(directory: directory).pistes()
        XCTAssertEqual(reopened.first?.markers, [moved])
    }

    func testPisteDeletionRemovesOnlyItsMarkersAndKeepsRides() async throws {
        let directory = folder()
        let north = try await create(in: directory)
        let store = FileSessionRepository(directory: directory)
        let south = SkiFixtures.interrupted.replacing(end: day.endedAt)
        try await store.save(south)
        try await store.apply(.create(name: "Süd", sessionID: south.id))
        let pistes = try await store.pistes()
        let other = try XCTUnwrap(pistes.first { $0.id != north.id })
        let marker = PisteMarker(coordinate: north.referenceRoute[0][0], category: .spot, name: "Start")
        let rest = PisteMarker(coordinate: other.referenceRoute[0][1], category: .rest, name: "Hütte")
        try await store.apply(.marker(pisteID: north.id, change: .add(marker)))
        try await store.apply(.marker(pisteID: other.id, change: .add(rest)))
        try await store.apply(.delete(id: north.id))
        let reopened = FileSessionRepository(directory: directory)
        let remaining = try await reopened.pistes()
        let ride = try await reopened.load(id: day.id)
        XCTAssertEqual(ride, day)
        XCTAssertEqual(remaining.map(\.id), [other.id])
        XCTAssertEqual(remaining.first?.markers, [rest])
    }

    func testFailedChangesKeepCatalogAndVisibleDataIntact() async throws {
        let directory = folder()
        let piste = try await create(in: directory)
        let store = FileSessionRepository(directory: directory)
        let first = PisteMarker(coordinate: piste.referenceRoute[0][2], category: .spot, name: "Kurve")
        try await store.apply(.marker(pisteID: piste.id, change: .add(first)))
        let file = directory.appending(path: "Pistes/catalog.json")
        let bytes = try Data(contentsOf: file)
        let fault = FileSessionRepository(directory: directory, beforeWrite: { _ in throw RecordingIssue.storage })
        let service = RecordingController(repository: fault, source: TimerSource(), filter: GPSFilter())
        let model = AppModel(service: service, repository: fault)
        await model.restore()
        let new = PisteMarker(coordinate: piste.referenceRoute[0][9], category: .spot, name: "Baum")
        let edited = PisteMarker(id: first.id, coordinate: new.coordinate, category: .rest, name: "Bank")
        for change in [PisteMarker.Change.add(new), .update(edited), .delete(first.id)] {
            let success = await model.editPiste(.marker(pisteID: piste.id, change: change))
            XCTAssertFalse(success)
            XCTAssertEqual(model.issue, .storage)
            XCTAssertEqual(model.pistes.first?.markers, [first])
            XCTAssertEqual(try Data(contentsOf: file), bytes)
        }
        // Piste deletion writes the undo log before detaching a ride. Fail that detach.
        let rollback = FileSessionRepository(directory: directory, beforeWrite: { url in
            if url.lastPathComponent != "catalog.json" { throw RecordingIssue.storage }
        })
        do {
            try await rollback.apply(.delete(id: piste.id))
            XCTFail("Löschen trotz Schreibfehler")
        } catch { XCTAssertEqual(error as? RecordingIssue, .storage) }
        let restored = FileSessionRepository(directory: directory)
        let reopened = try await restored.pistes()
        let ride = try await restored.load(id: day.id)
        XCTAssertEqual(ride?.pisteID, piste.id)
        XCTAssertEqual(reopened.first?.markers, [first])
    }

    func testRejectInvalidChangesUnknownIDsAndOpenRecording() async throws {
        let directory = folder()
        let piste = try await create(in: directory)
        let fix = piste.referenceRoute[0][0]
        let first = PisteMarker(coordinate: fix, category: .spot, name: "Start", note: " \n ")
        XCTAssertNil(first.note)
        let stored = try piste.changingMarkers(.add(first))
        let foreign = PisteMarker(coordinate: .init(latitude: 48, longitude: 12), category: .spot, name: "Fremd")
        let unknown = PisteMarker(coordinate: fix, category: .rest, name: "Unbekannt")
        for change in [PisteMarker.Change.add(first), .update(unknown), .delete(UUID()), .add(foreign)] {
            XCTAssertThrowsError(try stored.changingMarkers(change))
        }
        for name in [" \n", "A\nB", String(repeating: "a", count: 61)] {
            XCTAssertThrowsError(try piste.changingMarkers(.add(.init(coordinate: fix, category: .spot, name: name))))
        }
        let long = PisteMarker(coordinate: fix, category: .spot, name: "Baum", note: String(repeating: "a", count: 1001))
        XCTAssertThrowsError(try piste.changingMarkers(.add(long)))
        XCTAssertThrowsError(try PisteUpdate(.marker(pisteID: UUID(), change: .add(first)), pistes: [piste], sessions: []))
        XCTAssertThrowsError(try PisteUpdate(.marker(pisteID: piste.id, change: .add(first)),
                                             pistes: [piste], sessions: [SkiFixtures.interrupted]))
    }

    func testCorruptCatalogRemainsUntouched() async throws {
        let directory = folder()
        let piste = try await create(in: directory)
        let file = directory.appending(path: "Pistes/catalog.json")
        let invalid = PisteMarker(coordinate: .init(latitude: 48, longitude: 12), category: .spot, name: "Fremd")
        let damaged = Piste(id: piste.id, name: piste.name, referenceRoute: piste.referenceRoute, markers: [invalid])
        let bytes = try JSONEncoder().encode(PisteCatalog(pistes: [damaged]))
        let missing = Data("""
            {"schemaVersion":2,"undo":[],"pistes":[{"id":"\(piste.id)","name":"Nord","referenceRoute":[]}]}
            """.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(PisteCatalog.self, from: missing))
        for data in [bytes, missing, Data(#"{"schemaVersion":99,"undo":[],"pistes":[]}"#.utf8)] {
            try data.write(to: file)
            let store = FileSessionRepository(directory: directory)
            do {
                try await store.apply(.delete(id: piste.id))
                XCTFail("Beschädigter Katalog wurde überschrieben")
            } catch { XCTAssertEqual(error as? RecordingIssue, .corruptData) }
            XCTAssertEqual(try Data(contentsOf: file), data)
        }
    }

    func testRouteUsesMeasuredFixesAndKeepsGapsOpen() throws {
        let a = Piste.Coordinate(latitude: 47, longitude: 11)
        let b = Piste.Coordinate(latitude: 47.001, longitude: 11)
        let c = Piste.Coordinate(latitude: 47.01, longitude: 11)
        XCTAssertNil(MarkerRoute([]))
        XCTAssertNil(MarkerRoute([[a, a]]))
        XCTAssertNil(MarkerRoute([[a], [b]]))
        XCTAssertNil(MarkerRoute([[a, b, .init(latitude: .nan, longitude: 11)]]))
        let route = try XCTUnwrap(MarkerRoute([[a, b], [c]]))
        XCTAssertEqual(route.fixes, [a, b, c])
        let legs = route.project(in: CGSize(width: 300, height: 300))
        XCTAssertEqual(legs.map(\.count), [2, 1])
        let points = Array(legs.joined())
        XCTAssertLessThan(points[2].y, points[0].y)
        XCTAssertEqual(MarkerRoute.nearest(to: points[1], points: points), 1)
        XCTAssertNil(MarkerRoute.nearest(to: CGPoint(x: 150, y: 150), points: points))
    }
}
