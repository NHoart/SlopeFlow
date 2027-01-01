import XCTest

@testable import SkiApp

@MainActor final class StatisticsTests: XCTestCase {
    private let analyzer = SkiAnalyzer()
    private let day = SkiFixtures.day

    private func replay(_ events: [SourceEvent]) -> SkiSession {
        var filter = GPSFilter()
        return day.replacing(
            points: events.compactMap { event in
                guard case .sample(let sample, let received) = event else { return nil }
                return filter.accept(sample, receivedAt: received)
            })
    }

    private func run(
        _ speeds: [Double?], start: Date = SkiFixtures.t0, step: Double = 1,
        distance: Double = 8, change: Double? = -1
    ) -> SkiSession {
        let points = speeds.enumerated().map { index, speed in
            TrackPoint(
                id: day.points[index].id, timestamp: start.addingTimeInterval(Double(index) * step),
                latitude: day.points[index].latitude, longitude: 11, horizontalAccuracyM: 2,
                altitudeM: change.map { 1800 + Double(index) * $0 },
                verticalAccuracyM: change == nil ? nil : 1,
                speedMps: speed, speedAccuracyMps: speed == nil ? nil : 1,
                distanceDeltaM: index == 0 ? 0 : distance, altitudeDeltaM: index == 0 ? nil : change,
                startsLeg: index == 0)
        }
        let edit = SegmentOverride(startPointID: points[0].id, endPointID: points.last!.id, kind: .descent)
        return SkiSession(
            id: day.id, startedAt: start, endedAt: points.last!.timestamp, timeZoneID: day.timeZoneID,
            points: points, gaps: [], overrides: [edit])
    }

    func testIdealDay() {
        XCTAssertEqual(analyzer.analyze(day), SkiFixtures.dayAnalysis)
        XCTAssertEqual(analyzer.days([day]).map(\.metrics), [SkiFixtures.dayAnalysis.metrics])
    }

    func testFilteredReplay() throws {
        let session = replay(SkiFixtures.replay)
        let result = analyzer.analyze(session)
        XCTAssertEqual(result.segments.map(\.effective), [.descent, .lift, .pause])
        XCTAssertEqual(result.metrics.distanceM, 480, accuracy: 25)
        XCTAssertEqual(try XCTUnwrap(result.metrics.descentM), 60, accuracy: 6)
        XCTAssertEqual(try XCTUnwrap(result.metrics.ascentM), 40, accuracy: 6)
        XCTAssertEqual(result.metrics.confirmedMaxMps, 8)
        XCTAssertEqual(analyzer.days([session]).first?.metrics, result.metrics)
    }

    func testHistoryKeepsLegacyFragmentedSessionWithMissingPiste() throws {
        let session = replay(SkiFixtures.dropout).assigned(to: UUID())
        let groups = HistoryGroup.grouped([session], pistes: [])
        XCTAssertEqual(groups.map(\.title), ["Ohne Piste"])
        XCTAssertEqual(groups.flatMap(\.sessions), [session])
        let saved = try XCTUnwrap(groups.first?.sessions.first)
        XCTAssertEqual(analyzer.analyze(saved).metrics.runCount, 1)
    }

    func testFilteredDropout() {
        let result = analyzer.analyze(replay(SkiFixtures.dropout))
        XCTAssertEqual(result.segments.map(\.effective), [.descent, .descent, .lift, .pause])
        XCTAssertEqual(result.metrics.rideSeconds, 39, accuracy: 3)
        XCTAssertEqual(result.metrics.distanceM, 312, accuracy: 25)
        XCTAssertEqual(result.metrics.runCount, 1)
    }

    func testGapBreaksOverrideAndMedian() {
        let session = run([8, 8, 8, 8])
        let gap = Gap(from: session.points[1].timestamp, to: session.points[2].timestamp, reason: .signalLost)
        let split = session.replacing(gaps: [gap])
        let sections = analyzer.analyze(split).segments
        XCTAssertEqual(sections.map(\.effective), [.unknown, .unknown])
        let edits = sections.map {
            SegmentOverride(startPointID: $0.startPointID, endPointID: $0.endPointID, kind: .descent)
        }
        let metrics = analyzer.analyze(split.replacing(overrides: edits)).metrics
        XCTAssertEqual(metrics.rideSeconds, 2)
        XCTAssertEqual(metrics.distanceM, 16)
        XCTAssertEqual(metrics.descentM, 2)
        XCTAssertNil(metrics.confirmedMaxMps)
    }

    func testOnlyConsecutivePlausibleSpeeds() {
        for speeds: [Double?] in [[8, nil, 8, 8], [8, 28, 8], [8, .nan, 8], [56, 56, 56]] {
            XCTAssertNil(analyzer.analyze(run(speeds)).metrics.confirmedMaxMps)
        }
        XCTAssertEqual(analyzer.analyze(run([8, 9, 11], step: 2.5)).metrics.confirmedMaxMps, 9)
        XCTAssertNil(analyzer.analyze(run([8, 9, 11], step: 2.6)).metrics.confirmedMaxMps)
        XCTAssertEqual(analyzer.analyze(run([8, 9, 8, 31, 8])).metrics.confirmedMaxMps, 8)
    }

    func testConfirmationAndMotionThresholds() {
        func kind(_ count: Int, speed: Double, slope: Double) -> SegmentKind? {
            let session = run(Array(repeating: speed, count: count), distance: speed, change: slope)
            return analyzer.analyze(session.replacing(overrides: [])).segments.first?.effective
        }
        XCTAssertEqual(kind(16, speed: 2, slope: -1), .unknown)
        XCTAssertEqual(kind(17, speed: 2, slope: -1), .descent)
        XCTAssertEqual(kind(17, speed: 1.99, slope: 1), .unknown)
        XCTAssertEqual(kind(17, speed: 2, slope: 0.39), .unknown)
        XCTAssertEqual(kind(17, speed: 2, slope: 0.4), .lift)
        XCTAssertEqual(kind(13, speed: 0, slope: 0), .unknown)
        XCTAssertEqual(kind(14, speed: 0, slope: 0), .pause)
    }

    func testMidnightSharesAndMiddleFix() throws {
        let midnight = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-01-15T23:00:00Z"))
        for offset in [-1.5, -0.5] {
            let session = run([8, 9, 8], start: midnight.addingTimeInterval(offset))
            let days = analyzer.days([session])
            XCTAssertEqual(days.count, 2)
            let after = try XCTUnwrap(days.first)
            let before = try XCTUnwrap(days.last)
            XCTAssertEqual(after.dayStart, midnight)
            XCTAssertEqual(before.metrics.rideSeconds, -offset)
            XCTAssertEqual(before.metrics.distanceM, -8 * offset)
            XCTAssertEqual(after.metrics.descentM, 2 + offset)
            XCTAssertEqual(before.metrics.runCount, 1)
            XCTAssertEqual(after.metrics.runCount, 0)
            XCTAssertEqual(before.metrics.confirmedMaxMps, offset < -1 ? 8 : nil)
            XCTAssertEqual(after.metrics.confirmedMaxMps, offset < -1 ? nil : 8)
        }
    }

    func testWeightedTotals() throws {
        let other = run([4, 4, 4, 4], start: day.endedAt!, distance: 4)
        let total = try XCTUnwrap(analyzer.days([day, other]).first?.metrics)
        XCTAssertEqual(total.averageMps, 492.0 / 63)
        XCTAssertEqual(total.descentM, 63)
        XCTAssertEqual(total.ascentM, 40)
        XCTAssertEqual(total.runCount, 2)
        XCTAssertEqual(total.confirmedMaxMps, 8)
    }

    func testNoMeasurement() {
        for session in [
            day.replacing(points: []), run([8]), run([8, 8], step: 0),
            run([8, 8], distance: .infinity), run([8, 8], step: 11),
        ] {
            let analysis = analyzer.analyze(session)
            XCTAssertTrue(analysis.segments.isEmpty)
            XCTAssertNil(analysis.metrics.averageMps)
            XCTAssertNil(analysis.metrics.descentM)
            XCTAssertTrue(analyzer.days([session]).isEmpty)
        }
        let metrics = analyzer.analyze(run([nil, nil, nil], change: nil)).metrics
        XCTAssertNil(metrics.descentM)
        XCTAssertNil(metrics.confirmedMaxMps)
        XCTAssertNil(metrics.ascentM)
    }

    func testManualBoundariesSplitAnAutomaticRun() {
        let edit = SegmentOverride(
            startPointID: day.points[10].id, endPointID: day.points[50].id, kind: .pause)
        let result = analyzer.analyze(day.replacing(overrides: [edit]))
        XCTAssertEqual(result.segments.map(\.effective), [.descent, .pause, .descent, .lift, .pause])
        XCTAssertEqual(result.segments[1].detected, .descent)
        XCTAssertEqual(result.segments[1].id, edit.startPointID)
        XCTAssertEqual(result.segments[1].endPointID, edit.endPointID)
        XCTAssertEqual(result.metrics.rideSeconds, 20)
        XCTAssertEqual(result.metrics.distanceM, 160)
    }

    func testStoredCorrectionAndUndo() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await FileSessionRepository(directory: folder).save(day)
        func reopen() async -> AppModel {
            let repo = FileSessionRepository(directory: folder)
            let controller = RecordingController(repository: repo, source: TimerSource(), filter: GPSFilter())
            let model = AppModel(service: controller, repository: repo)
            await model.restore()
            return model
        }
        let first = await reopen()
        let id = day.points[0].id
        await first.correct(sessionID: day.id, segmentID: id, kind: .lift)
        let next = await reopen()
        let edited = try XCTUnwrap(next.analysis(for: day.id))
        XCTAssertEqual(edited.segments.map(\.id), SkiFixtures.dayAnalysis.segments.map(\.id))
        XCTAssertEqual(edited.segments.map(\.effective), [.lift, .lift, .pause])
        XCTAssertEqual(edited.segments.first?.detected, .descent)
        XCTAssertNil(edited.metrics.averageMps)
        XCTAssertEqual(next.days.first?.metrics, edited.metrics)
        XCTAssertEqual(next.sessions.first?.overrides.count, 1)
        await next.correct(sessionID: day.id, segmentID: id, kind: nil)
        let last = await reopen()
        XCTAssertEqual(last.sessions, [day])
        XCTAssertEqual(last.analysis(for: day.id), SkiFixtures.dayAnalysis)
        XCTAssertEqual(last.days.first?.metrics, SkiFixtures.dayAnalysis.metrics)
    }
}
