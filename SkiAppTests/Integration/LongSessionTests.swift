import XCTest

@testable import SkiApp

@MainActor final class LongSessionTests: XCTestCase {
    // Synthetic one-second intervals. Exercise the real on-disk checkpoint path
    // without waiting hours or treating simulator timings as device limits.
    func testFourHourCheckpointAndRestart() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let start = SkiFixtures.t0
        let end = start.addingTimeInterval(14_400)
        let store = FileSessionRepository(directory: directory, now: { end })
        let id = UUID()
        let url = directory.appending(path: id.uuidString + ".json")
        var points: [TrackPoint] = []
        for second in 0...14_400 {
            let time = start.addingTimeInterval(Double(second))
            points.append(
                TrackPoint(
                    id: UUID(), timestamp: time, latitude: 47, longitude: 11,
                    horizontalAccuracyM: 2, altitudeM: 1800, verticalAccuracyM: 1,
                    speedMps: 0, speedAccuracyMps: 0.5, distanceDeltaM: 0,
                    altitudeDeltaM: second < 3 ? nil : 0, startsLeg: second == 0))
            guard second == 3600 || second == 14_400 else { continue }
            let session = SkiSession(
                id: id, startedAt: start, endedAt: nil, timeZoneID: "Europe/Zurich",
                points: points, gaps: [], overrides: [])
            try await store.save(session)
            let rewrite = try await ContinuousClock().measure { try await store.save(session) }
            let bytes = try XCTUnwrap(url.resourceValues(forKeys: [.fileSizeKey]).fileSize)
            let reopened = FileSessionRepository(directory: directory)
            let read = try await ContinuousClock().measure {
                let restored = try await reopened.unfinished()
                XCTAssertEqual(restored, session)
            }
            print("Checkpoint points=\(points.count) bytes=\(bytes) rewrite=\(rewrite) restoreAndCompare=\(read)")
        }
        try await store.delete(id: id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }
}
