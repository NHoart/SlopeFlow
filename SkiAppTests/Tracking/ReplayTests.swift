import XCTest

@testable import SkiApp

@MainActor final class ReplayTests: XCTestCase {
    private let clock = TestClock()
    private let source = ReplaySource(events: [], access: .reduced)
    private lazy var repository = InMemoryRepository(now: clock.now)
    private lazy var controller = RecordingController(
        repository: repository, source: source, filter: GPSFilter(), now: clock.now, ticks: clock.ticks)
    private lazy var app = AppModel(service: controller, repository: repository)

    // Bound every wait even if a regression prevents the expected state change.
    private func waitFor(_ predicate: () -> Bool) async throws {
        for _ in 0..<2000 {
            if predicate() { return }
            await Task.yield()
        }
        throw RecordingIssue.invalidState
    }

    private func begin() async {
        await app.restore()
        await app.start()
        XCTAssertEqual(app.recording.state, .recording)
        XCTAssertEqual(app.recording.access, .reduced)
        XCTAssertEqual(source.starts, 1)
    }

    private func send(_ events: ArraySlice<SourceEvent>, through second: Double) async throws {
        for event in events { source.send(event) }
        let expected = SkiFixtures.t0.addingTimeInterval(second)
        try await waitFor { self.app.recording.lastPoint?.timestamp == expected }
        XCTAssertEqual(app.recording.signal, .valid)
    }

    private func finish() async throws -> SkiSession {
        clock.advance(to: 120.2)
        await app.stop()
        XCTAssertEqual(app.recording.state, .idle)
        let session = try XCTUnwrap(app.sessions.first)
        let saved = await repository.load(id: session.id)
        XCTAssertEqual(saved, session)
        return session
    }

    func testDescentLiftAndRestThroughAppActions() async throws {
        await begin()
        try await send(SkiFixtures.replay[...], through: 120)
        let session = try await finish()
        XCTAssertTrue(session.gaps.isEmpty)
        let path = session.points
        XCTAssertEqual(path.map(\.timestamp), SkiFixtures.day.points.map(\.timestamp))
        XCTAssertEqual(path.filter(\.startsLeg).count, 1)
        let down = path.prefix(61)
        let lift = path.dropFirst(61).prefix(40)
        let rest = path.suffix(20)
        XCTAssertTrue(down.allSatisfy { $0.speedMps == 8 })
        XCTAssertTrue(lift.allSatisfy { $0.speedMps == 4 })
        XCTAssertTrue(rest.allSatisfy { $0.speedMps == 0 && $0.distanceDeltaM == 0 })
        XCTAssertEqual(down.reduce(0) { $0 + $1.distanceDeltaM }, 480, accuracy: 1)
        XCTAssertEqual(lift.reduce(0) { $0 + $1.distanceDeltaM }, 160, accuracy: 1)
        XCTAssertEqual(down.compactMap(\.altitudeDeltaM).reduce(0, +), -60, accuracy: 4)
        XCTAssertEqual(lift.compactMap(\.altitudeDeltaM).reduce(0, +), 40, accuracy: 4)
        XCTAssertEqual(rest.compactMap(\.altitudeDeltaM).reduce(0, +), 0)
    }

    func testDropoutFromClockWithoutCallbacks() async throws {
        await begin()
        try await send(SkiFixtures.dropout.prefix(21), through: 20)
        clock.advance(to: 30)
        try await waitFor { self.app.recording.elapsedSeconds == 30 }
        XCTAssertEqual(app.recording.signal, .valid)
        clock.advance(to: 31)
        try await waitFor { self.app.recording.signal == .lost }
        XCTAssertNil(app.recording.lastPoint)
        try await send(SkiFixtures.dropout.dropFirst(21), through: 120)
        let session = try await finish()
        XCTAssertEqual(
            session.gaps,
            [
                Gap(
                    from: SkiFixtures.t0.addingTimeInterval(20), to: SkiFixtures.t0.addingTimeInterval(41),
                    reason: .signalLost)
            ])
        XCTAssertEqual(session.points.count, 101)
        let legs = session.points.filter(\.startsLeg)
        XCTAssertEqual(legs.map(\.timestamp), [SkiFixtures.t0, SkiFixtures.t0.addingTimeInterval(41)])
        XCTAssertTrue(legs.allSatisfy { $0.distanceDeltaM == 0 && $0.altitudeDeltaM == nil })
        XCTAssertEqual(session.points.reduce(0) { $0 + $1.distanceDeltaM }, 640 - 21 * 8, accuracy: 1)
        let window = session.points.dropFirst(19).prefix(3)
        if window.count == 3 {
            XCTAssertNil(GPSFilter.speedWindowMedian(window[19], window[20], window[21]))
        }
    }

    func testUnavailableThenStopClosesOpenGap() async throws {
        await begin()
        try await send(SkiFixtures.replay.prefix(2), through: 1)
        source.send(.unavailable(SkiFixtures.t0.addingTimeInterval(12)))
        try await waitFor { self.app.recording.signal == .lost }
        XCTAssertNil(app.recording.lastPoint)
        clock.advance(to: 13)
        await app.stop()
        let session = try XCTUnwrap(app.sessions.first)
        XCTAssertEqual(session.points.count, 2)
        XCTAssertEqual(
            session.gaps,
            [
                Gap(from: SkiFixtures.t0.addingTimeInterval(1), to: clock.now(), reason: .signalLost)
            ])
    }

    func testRevocationStopsIntakeAndResumeStartsLeg() async throws {
        await begin()
        try await send(SkiFixtures.replay.prefix(1), through: 0)
        source.send(.access(.denied))
        source.send(SkiFixtures.replay[1])
        try await waitFor { self.app.recording.state == .interrupted }
        XCTAssertNil(app.recording.lastPoint)
        XCTAssertEqual(app.recording.issue, .permission)
        let saved = await repository.unfinished()
        XCTAssertEqual(saved?.points.count, 1)
        clock.advance(to: 10)
        await app.resume()
        XCTAssertEqual(source.starts, 2)
        try await send(SkiFixtures.replay[10...10], through: 10)
        await app.stop()
        let session = try XCTUnwrap(app.sessions.first)
        XCTAssertEqual(session.points.map(\.startsLeg), [true, true])
        XCTAssertEqual(session.points.map(\.distanceDeltaM), [0, 0])
        XCTAssertEqual(session.gaps.count, 1)
    }
}
