import XCTest

@testable import SkiApp

@MainActor final class DescentStopIntegrationTests: XCTestCase {
    func testFilteredLegacyTripWithUnknownPauseAndCorrections() async throws {
        var filter = GPSFilter()
        let points = SkiFixtures.stopReplay.compactMap { event -> TrackPoint? in
            guard case .sample(let sample, let receivedAt) = event else { return nil }
            return filter.accept(sample, receivedAt: receivedAt)
        }
        let session = SkiFixtures.day.replacing(points: points)
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await FileSessionRepository(directory: folder).save(session)
        let saved = try await FileSessionRepository(directory: folder).load(id: session.id)
        let ride = try XCTUnwrap(saved)
        XCTAssertEqual(ride, session)
        XCTAssertTrue(ride.points.allSatisfy { $0.motionYawDegrees == nil })
        let analysis = SkiAnalyzer().analyze(ride)
        XCTAssertEqual(analysis.segments.map(\.effective),
                       [.descent, .unknown, .descent, .pause, .descent, .unknown, .descent])

        func stops(_ trip: SkiSession) -> [DescentStop] {
            DescentStop.detect(in: trip.legs, segments: SkiAnalyzer().analyze(trip).segments,
                               overrides: trip.overrides)
        }

        let short = DescentStop(leg: 0, point: 21, seconds: 3)
        let long = DescentStop(leg: 0, point: 49, seconds: 15)
        XCTAssertEqual(stops(ride), [short, long])
        XCTAssertEqual(analysis.metrics.rideSeconds, 85)
        XCTAssertEqual(analysis.metrics.confirmedMaxMps, 8)
        XCTAssertEqual(SkiAnalyzer().analyze(ride), analysis)

        for kind in [SegmentKind.lift, .unknown] {
            let edit = SegmentOverride(startPointID: points[20].id, endPointID: points[24].id, kind: kind)
            XCTAssertEqual(stops(ride.replacing(overrides: [edit])), [long])
        }
        let lift = SegmentOverride(startPointID: points[24].id, endPointID: points[48].id, kind: .lift)
        XCTAssertTrue(stops(ride.replacing(overrides: [lift])).isEmpty)
        let gap = Gap(from: points[22].timestamp, to: points[23].timestamp, reason: .signalLost)
        XCTAssertEqual(stops(ride.replacing(gaps: [gap])), [DescentStop(leg: 1, point: 26, seconds: 15)])
    }
}
