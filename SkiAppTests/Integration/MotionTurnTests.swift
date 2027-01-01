import XCTest

@testable import SkiApp

@MainActor final class MotionTurnTests: XCTestCase {
    private let clock = TestClock()

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<5000 {
            if condition() { return }
            await Task.yield()
        }
        throw RecordingIssue.invalidState
    }

    private func controller(
        _ source: ReplaySource, _ motion: TurnReplay?, _ store: any SessionRepository
    ) -> RecordingController {
        RecordingController(
            repository: store, source: source, filter: GPSFilter(), motion: motion,
            now: clock.now, ticks: clock.ticks)
    }

    private func record(_ replay: TurnReplay, gpsOnly: Bool = false) async throws -> SkiSession {
        let input = ReplaySource(events: replay.events)
        let service = controller(input, gpsOnly ? nil : replay, InMemoryRepository())
        try await service.start()
        try await waitUntil { service.snapshot.lastPoint?.timestamp == SkiFixtures.t0.addingTimeInterval(60) }
        return try await service.stop()
    }

    private func report(_ session: SkiSession) -> TurnReport {
        TurnEstimator.report(for: session, analysis: SkiAnalyzer().analyze(session))!
    }

    func testSameTraceWithAndWithoutMotionAndNoDoubleCounting() async throws {
        let replay = TurnReplay()
        let gps = try await record(replay, gpsOnly: true)
        let assisted = try await record(replay)
        XCTAssertEqual(report(gps).total, 0)
        XCTAssertEqual(report(assisted).total, 6)
        XCTAssertEqual(report(assisted).descents.first?.motionAssisted, true)
        XCTAssertEqual(SkiAnalyzer().analyze(gps).metrics, SkiAnalyzer().analyze(assisted).metrics)
        XCTAssertEqual(replay.starts, 1)
        XCTAssertEqual(replay.stops, 1)
        let large = try await record(TurnReplay(amplitude: 20))
        XCTAssertEqual(report(large).total, 6)
        XCTAssertEqual(report(large).descents.first?.motionAssisted, false)

        var straight = SkiFixtures.day.points
        for i in assisted.points.indices { straight[i].motionYawDegrees = assisted.points[i].motionYawDegrees }
        XCTAssertEqual(report(SkiFixtures.day.replacing(points: straight)).total, 0)
    }

    func testLocalFallbackForMissingReversedOrImplausibleMotionAndGPSBreaks() async throws {
        let ride = try await record(TurnReplay())
        var points = ride.points
        points[5].motionYawDegrees = nil
        XCTAssertEqual(report(ride.replacing(points: points)).total, 5)
        points[15].motionYawDegrees = Int.min
        XCTAssertEqual(report(ride.replacing(points: points)).total, 4)
        points = ride.points.map { p in
            var reversed = p
            reversed.motionYawDegrees = p.motionYawDegrees.map { -$0 }
            return reversed
        }
        XCTAssertEqual(report(ride.replacing(points: points)).total, 0)
        let gap = Gap(from: points[20].timestamp, to: points[40].timestamp, reason: .signalLost)
        let partial = report(ride.replacing(gaps: [gap]))
        XCTAssertNil(partial.total)
        XCTAssertEqual(partial.descents.map(\.count), [2, 2])
        for kind in [SegmentKind.lift, .pause, .unknown] {
            let edit = SegmentOverride(startPointID: points[20].id, endPointID: points[40].id, kind: kind)
            XCTAssertEqual(report(ride.replacing(overrides: [edit])).total, 4)
        }
    }

    func testOnlySynchronizedYawCanConfirmSubtleArcs() async throws {
        let replay = TurnReplay(amplitude: 7.5)
        let ride = try await record(replay)
        XCTAssertEqual(report(ride).total, 6)
        XCTAssertEqual(report(ride).descents.first?.motionAssisted, true)
        let gps = try await record(replay, gpsOnly: true)
        XCTAssertEqual(report(gps).total, 0)
        var points = ride.points
        for i in 1..<points.count {
            // Same net angle and direction, concentrated before the actual turn.
            let sign = ((i - 1) / 10).isMultiple(of: 2) ? 1 : -1
            points[i].motionYawDegrees = (i - 1) % 10 < 2 ? sign * 16 : 0
        }
        XCTAssertEqual(report(ride.replacing(points: points)).total, 0)
        let unrelated = [9, -5, 0, 14, -4, 3, 5, -12, 9, -7, 0, 6, 2]
        for i in 1..<points.count { points[i].motionYawDegrees = unrelated[i % unrelated.count] }
        XCTAssertEqual(report(ride.replacing(points: points)).total, 0)
    }

    func testLegacyGPSOnlyPartialTurnsAfterFileReloadNeverEnterMedian() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = FileSessionRepository(directory: directory)
        let ride = try await record(TurnReplay(amplitude: 20, poorFix: 25), gpsOnly: true)
        try await file.save(ride)
        try await file.apply(.create(name: "West", sessionID: ride.id))
        let reopened = FileSessionRepository(directory: directory)
        let stored = try await reopened.list()
        let old = try XCTUnwrap(stored.first)
        XCTAssertEqual(old.points, ride.points)
        XCTAssertTrue(old.points.allSatisfy { $0.motionYawDegrees == nil })
        XCTAssertNil(report(old).total)
        XCTAssertEqual(report(old).partialCount, 5)
        let pistes = try await reopened.pistes()
        let profile = PisteProfile.calculate(for: try XCTUnwrap(pistes.first), sessions: stored, analyzer: SkiAnalyzer())
        XCTAssertEqual(profile.complete.count, 1)
        XCTAssertEqual(profile.medianSeconds, 60)
        XCTAssertNil(profile.medianTurns)
    }

    func testFileRoundTripLegacyAndPisteProfile() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = FileSessionRepository(directory: directory)
        let ride = try await record(TurnReplay())
        let legacy = try await record(TurnReplay(), gpsOnly: true)
        try await file.save(legacy)
        try await file.save(ride)
        for session in [legacy, ride] {
            let data = try Data(contentsOf: directory.appending(path: session.id.uuidString + ".json"))
            let json = String(decoding: data, as: UTF8.self)
            XCTAssertEqual(json.contains("motionYawDegrees"), session.id == ride.id)
            for key in ["rotation", "acceleration", "gravity"] { XCTAssertFalse(json.contains(key)) }
        }
        try await file.apply(.create(name: "Hang", sessionID: ride.id))
        let pistes = try await file.pistes()
        let piste = try XCTUnwrap(pistes.first)
        try await file.apply(.assign(sessionID: legacy.id, pisteID: piste.id))
        let reopened = FileSessionRepository(directory: directory)
        let stored = try await reopened.list()
        XCTAssertEqual(stored.first(where: { $0.id == ride.id })?.points, ride.points)
        XCTAssertEqual(stored.first(where: { $0.id == legacy.id })?.points, legacy.points)
        let profile = PisteProfile.calculate(for: piste, sessions: stored, analyzer: SkiAnalyzer())
        XCTAssertEqual(profile.traces.compactMap(\.turns).sorted(), [0, 6])
        XCTAssertEqual(profile.medianTurns, 3)
    }

    func testNoMotionOnDeniedStartOrAfterFailedStop() async throws {
        let motion = TurnReplay()
        let store = InMemoryRepository(now: clock.now)
        let denied = controller(ReplaySource(events: SkiFixtures.denied), motion, store)
        do {
            try await denied.start()
            XCTFail("Expected location access to be denied")
        } catch {
            XCTAssertEqual(error as? RecordingIssue, .permission)
        }
        XCTAssertEqual(motion.starts, 0)

        let service = controller(ReplaySource(events: motion.events), motion, store)
        try await service.start()
        try await waitUntil { service.snapshot.lastPoint?.timestamp == SkiFixtures.t0.addingTimeInterval(60) }
        await store.simulateWriteFailure(true)
        do {
            _ = try await service.stop()
            XCTFail("Expected simulated write failure")
        } catch {
            XCTAssertEqual(error as? RecordingIssue, .storage)
        }
        XCTAssertEqual(motion.stops, 1)
        await store.simulateWriteFailure(false)
        let saved = try await service.stop()
        XCTAssertEqual(motion.starts, 1)
        XCTAssertEqual(motion.stops, 1)
        XCTAssertEqual(report(saved).total, 6)
    }

    func testPauseSignalLossRevokeRestoreResumeAndStop() async throws {
        let store = InMemoryRepository(now: clock.now)
        let input = ReplaySource(events: [])
        let motion = TurnReplay()
        let service = controller(input, motion, store)
        try await service.restore()
        XCTAssertEqual(motion.starts, 0)
        try await service.start()
        input.send(SkiFixtures.replay[0])
        input.send(SkiFixtures.replay[1])
        try await waitUntil { service.snapshot.lastPoint?.motionYawDegrees != nil }
        for i in 2...14 {
            let date = SkiFixtures.t0.addingTimeInterval(Double(i))
            input.send(.sample(LocationSample(
                timestamp: date, latitude: SkiFixtures.day.points[1].latitude, longitude: 11,
                horizontalAccuracyM: 2, altitudeM: 1799, verticalAccuracyM: 1,
                speedMps: 0, speedAccuracyMps: 0.5), receivedAt: date))
        }
        try await waitUntil { motion.stops == 1 }
        XCTAssertNil(service.snapshot.lastPoint?.motionYawDegrees)
        let restart = SkiFixtures.t0.addingTimeInterval(15)
        input.send(.sample(LocationSample(
            timestamp: restart, latitude: SkiFixtures.day.points[2].latitude, longitude: 11,
            horizontalAccuracyM: 2, altitudeM: 1798, verticalAccuracyM: 1,
            speedMps: 8, speedAccuracyMps: 0.5), receivedAt: restart))
        try await waitUntil { motion.starts == 2 }
        XCTAssertNil(service.snapshot.lastPoint?.motionYawDegrees)
        clock.advance(to: 27)
        try await waitUntil { service.snapshot.signal == .lost }
        XCTAssertEqual(motion.stops, 2)
        input.send(SkiFixtures.replay[28])
        try await waitUntil { motion.starts == 3 }
        XCTAssertNil(service.snapshot.lastPoint?.motionYawDegrees)
        input.send(.access(.denied))
        try await waitUntil { service.snapshot.state == .interrupted }
        XCTAssertEqual(motion.stops, 3)
        let next = ReplaySource(events: [])
        let recovery = controller(next, motion, store)
        clock.advance(to: 40)
        try await recovery.restore()
        XCTAssertEqual(motion.starts, 3)
        try await recovery.resume()
        XCTAssertEqual(motion.starts, 4)
        next.send(SkiFixtures.replay[41])
        try await waitUntil { recovery.snapshot.signal == .valid }
        XCTAssertNil(recovery.snapshot.lastPoint?.motionYawDegrees)
        next.send(SkiFixtures.replay[42])
        try await waitUntil { recovery.snapshot.lastPoint?.motionYawDegrees != nil }
        let ended = try await recovery.stop()
        XCTAssertEqual(motion.stops, 4)
        XCTAssertNotNil(ended.points[1].motionYawDegrees)
        XCTAssertEqual(ended.legs.count, 3)
        XCTAssertTrue(ended.legs.allSatisfy { $0.first?.motionYawDegrees == nil })
        XCTAssertNil(report(ended).total)
    }
}
