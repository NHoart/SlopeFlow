import XCTest

@testable import SkiApp

final class TurnEstimatorTests: XCTestCase {
    // Each half sine goes from one heading extreme to the opposite one.
    // 10 s per turn, 80 m down the slope. Feed raw positions to the real filter.
    private func events(
        seconds: Int = 60, step: Double = 1, accuracy: Double = 2,
        amplitude: Double = 20, forward: Double = 8, west: Bool = false,
        irregular: Bool = false, speed: Double = -1,
        along: [Double] = [],
        noise: (Double) -> Double = { _ in 0 }
    ) -> [SourceEvent] {
        stride(from: 0.0, through: Double(seconds), by: step).map { sampleTime in
            let t = irregular ? sampleTime + 0.18 * sin(.pi * sampleTime / 2) : sampleTime
            let side = amplitude * sin(t * .pi / 10) + noise(t)
            let north = west ? side : forward * t + (along.isEmpty ? 0 : along[Int(sampleTime)])
            let east = west ? -forward * t : side
            let date = SkiFixtures.t0.addingTimeInterval(t)
            let sample = LocationSample(
                timestamp: date, latitude: 47 + north / 111_195,
                longitude: 11 + east / (111_195 * cos(47 * .pi / 180)),
                horizontalAccuracyM: accuracy, altitudeM: 1800 - t, verticalAccuracyM: 1,
                speedMps: speed, speedAccuracyMps: 0.5)
            return .sample(sample, receivedAt: date.addingTimeInterval(0.1))
        }
    }

    private func session(_ events: [SourceEvent]) -> SkiSession {
        var filter = GPSFilter()
        let points = events.compactMap { event -> TrackPoint? in
            guard case .sample(let sample, let received) = event else { return nil }
            return filter.accept(sample, receivedAt: received)
        }
        return SkiFixtures.day.replacing(points: points)
    }

    private func report(_ session: SkiSession) -> TurnReport {
        TurnEstimator.report(for: session, analysis: SkiAnalyzer().analyze(session))!
    }

    private func override(_ session: SkiSession, _ start: Int, _ end: Int, _ kind: SegmentKind) -> SegmentOverride {
        SegmentOverride(startPointID: session.points[start].id, endPointID: session.points[end].id, kind: kind)
    }

    func testCompactTurnsInsideShortIslandsAndNoBridging() {
        // A 4 s half-wave has one apex. Keep the two intact bows on
        // either side of an unusable section, even with no motion sensor.
        let raw = events(seconds: 12, accuracy: 5, amplitude: 0, speed: 10) { 10 * sin($0 * .pi / 4) }
        let ride = session(raw)
        let full = override(ride, 0, 12, .descent)
        let continuous = report(ride.replacing(overrides: [full]))
        XCTAssertEqual(continuous.total ?? continuous.partialCount, 3)
        for kind in [SegmentKind.pause, .lift, .unknown] {
            let cuts = [override(ride, 0, 4, .descent), override(ride, 4, 8, kind),
                        override(ride, 8, 12, .descent)]
            let split = report(ride.replacing(overrides: cuts))
            XCTAssertEqual(split.descents.map(\.count), [1, 1])
            XCTAssertEqual(split.partialCount, 2)
            XCTAssertNil(split.total)
        }
        let sparse = session(Array(raw[...4]) + Array(raw[8...]))
        let interrupted = report(sparse.replacing(overrides: [override(sparse, 0, 9, .descent)]))
        XCTAssertEqual(interrupted.partialCount, 2)
        XCTAssertNil(interrupted.total)
        let straight = session(events(seconds: 4, amplitude: 0, speed: 8))
        let tooShort = report(straight.replacing(overrides: [override(straight, 0, 4, .descent)]))
        XCTAssertNil(tooShort.descents.first?.count)
        XCTAssertNil(tooShort.partialCount)
    }

    func testFlanksRecoverTightBowDespiteSpeedLagButNeverBridgeBadFix() {
        // The measured distance over four seconds supports this arc, even
        // though individual speeds lead or lag the GPS displacement.
        func trace(_ speed: Double, accuracy: Double = 4.9) -> [SourceEvent] {
            events(seconds: 4, accuracy: accuracy, amplitude: 0, speed: speed) { 10 * sin(.pi * $0 / 4) }
        }
        func estimate(_ samples: [SourceEvent]) -> TurnReport {
            let ride = session(samples)
            return report(ride.replacing(overrides: [override(ride, 0, 4, .descent)]))
        }
        var samples = trace(10)
        samples[1] = trace(6)[1]
        samples[2] = trace(14)[2]
        let lagged = estimate(samples)
        XCTAssertEqual(lagged.partialCount, 1)
        XCTAssertNil(lagged.total)
        XCTAssertEqual(lagged.descents.first?.motionAssisted, false)
        XCTAssertNil(estimate(trace(8)).partialCount)
        let spike = events(seconds: 4, accuracy: 0, amplitude: 0, speed: 10) { $0 == 2 ? 8 : 0 }
        XCTAssertNil(estimate(spike).partialCount)
        for rejected in [trace(10, accuracy: 14), trace(0)] {
            samples[2] = rejected[2]
            XCTAssertNil(estimate(samples).partialCount)
        }
    }

    func testApexMotionNeedsBothIntervalsAndConsistentDirection() {
        let raw = events(seconds: 4, accuracy: 5, amplitude: 0, speed: 8) { 10 * sin(.pi * $0 / 4) }
        let ride = session(raw)
        func result(_ first: Int?, _ second: Int?) -> TurnReport {
            var points = ride.points
            points[2].motionYawDegrees = first
            points[3].motionYawDegrees = second
            return report(ride.replacing(points: points, overrides: [override(ride, 0, 4, .descent)]))
        }
        let confirmed = result(32, 32)
        XCTAssertEqual(confirmed.partialCount, 1)
        XCTAssertEqual(confirmed.descents.first?.motionAssisted, true)
        XCTAssertNil(confirmed.total)
        for mismatch in [result(nil, 32), result(-32, -32), result(60, 4), result(32, 0)] {
            XCTAssertNil(mismatch.partialCount)
        }
    }

    func testTwoDimensionalScatterOnStraightRun() {
        for accuracy in [3.0, 5, 7] {
            var state: UInt64 = 123
            func random() -> Double {
                state = state &* 6_364_136_223_846_793_005 &+ 1
                return Double(state >> 32) / 4_294_967_296
            }
            let offsets = (0...1800).map { _ -> SIMD2<Double> in
                let phase = random() * 2 * .pi
                return SIMD2(cos(phase), sin(phase)) * (accuracy * sqrt(random()))
            }
            let raw = events(seconds: 1800, accuracy: accuracy, amplitude: 0, speed: 8,
                             along: offsets.map(\.y)) { offsets[Int($0)].x }
            let result = report(session(raw))
            XCTAssertEqual(result.descents.count, 1)
            XCTAssertEqual(result.descents.first?.count ?? 0, 0)
        }
    }

    func testSpeedAloneCannotConfirmGPSJitter() {
        for accuracy in [3.0, 5, 7] {
            var state: UInt64 = 123
            let raw = events(seconds: 1800, accuracy: accuracy, amplitude: 0, speed: 8) { _ in
                state = state &* 6_364_136_223_846_793_005 &+ 1
                return 1.5 * accuracy * (Double(state >> 32) / 2_147_483_648 - 1)
            }
            let result = report(session(raw))
            XCTAssertEqual(result.descents.count, 1)
            XCTAssertEqual(result.descents.first?.count ?? 0, 0)
        }
    }

    func testCompactBowNeedsSynchronizedRotationWhenInsideGPSUncertainty() {
        let raw = events(seconds: 4, accuracy: 5, amplitude: 0, speed: 9) { 6.5 * sin($0 * .pi / 4) }
        let ride = session(raw)
        let edit = override(ride, 0, 4, .descent)
        func withYaw(_ yaw: [Int?]) -> TurnReport {
            var points = ride.points
            for i in 1...4 { points[i].motionYawDegrees = yaw[i - 1] }
            return report(ride.replacing(points: points, overrides: [edit]))
        }
        let assisted = withYaw([8, 24, 24, 8])
        XCTAssertEqual(assisted.partialCount, 1)
        XCTAssertEqual(assisted.descents.first?.motionAssisted, true)
        XCTAssertNil(assisted.total)
        for yaw: [Int?] in [[nil, nil, nil, nil], [8, nil, 24, 8], [-8, -24, -24, -8], [0, 64, 0, 0]] {
            XCTAssertNil(withYaw(yaw).partialCount)
        }
    }

    func testSmoothArcsAcrossCadencesAndHeadingWrap() {
        for step in [0.25, 0.5, 1, 2] {
            for turns in [2, 3, 6] {
                let ride = session(events(seconds: turns * 10, step: step))
                XCTAssertEqual(report(ride).total, turns, "\(step)s, \(turns) turns")
            }
        }
        XCTAssertEqual(report(session(events(west: true))).total, 6)
        XCTAssertEqual(report(session(events(accuracy: 5) { sin($0 * 2.8) * 1.5 })).total, 6)
        let long = events(amplitude: 0) { 90 * sin($0 * .pi / 60) }
        XCTAssertEqual(report(session(long)).total, 1)
    }

    func testShortAndVariableArcsAtDifferentSpeeds() {
        for duration in [3, 4, 6] {
            let period = Double(duration)
            let raw = events(seconds: duration * 8, accuracy: 3, amplitude: 0) {
                2.6 * period * sin($0 * .pi / period)
            }
            XCTAssertEqual(report(session(raw)).total, 8, "\(duration)s")
        }
        let lengths = [4, 6, 9, 5, 12, 4, 8, 12]
        let mixed = events(accuracy: 4, amplitude: 0, forward: 10) { time in
            var t = time
            for (i, duration) in lengths.enumerated() {
                let d = Double(duration)
                if t <= d {
                    let bow = 2.6 * d * sin(t * .pi / d)
                    return (i.isMultiple(of: 2) ? bow : -bow) + 0.7 * sin(1.7 * time)
                }
                t -= d
            }
            return 0
        }
        XCTAssertEqual(report(session(mixed)).total, lengths.count)
        // The analyzer's first 15 s window starts at t=2 for this cadence.
        // Test the clipped entry, then the very same samples with full bounds.
        let shallow = session(events(step: 2, forward: 18))
        let clipped = report(shallow)
        XCTAssertEqual(clipped.descents.first?.interval?.start, shallow.points[1].timestamp)
        XCTAssertNil(clipped.total)
        XCTAssertEqual(clipped.partialCount, 5)
        let full = override(shallow, 0, shallow.points.count - 1, .descent)
        XCTAssertEqual(report(shallow.replacing(overrides: [full])).total, 6)
        XCTAssertEqual(report(session(events(step: 2, amplitude: 40, forward: 18))).total, 6)
        let fast = events(accuracy: 6, amplitude: 0, forward: 18) { 24 * sin($0 * .pi / 6) }
        XCTAssertEqual(report(session(fast)).total, 10)
    }

    func testShortEditedDescentAndLocalAccuracy() throws {
        let short = session(events(seconds: 12, amplitude: 0) { 10 * sin($0 * .pi / 4) })
        let edit = override(short, 0, 12, .descent)
        XCTAssertEqual(report(short.replacing(overrides: [edit])).total, 3)
        var raw = events()
        raw[25] = events(accuracy: 9)[25]
        XCTAssertEqual(report(session(raw)).total, 6)
        raw[25] = events(accuracy: 12)[25]
        let ride = session(raw)
        let result = report(ride)
        XCTAssertNil(result.total)
        XCTAssertEqual(result.partialCount, 5)
        XCTAssertEqual(result.descents.first?.isPartial, true)
        XCTAssertEqual(result.descents.first?.motionAssisted, false)
        XCTAssertNil(try PisteProfile.extract(ride, analysis: SkiAnalyzer().analyze(ride)).turns)
        let uncertain = report(session(events(accuracy: 9)))
        XCTAssertNil(uncertain.total)
        XCTAssertEqual(uncertain.partialCount, 6)
    }

    func testOutlierDoesNotCreateAnArcOrEraseTheRest() {
        var raw = events()
        raw[25] = events { _ in 28 }[25]
        let result = report(session(raw))
        XCTAssertNil(result.total)
        XCTAssertEqual(result.partialCount, 5)
        let straight = events(amplitude: 0) { $0 == 25 ? 28 : 0 }
        XCTAssertNil(report(session(straight)).descents.first?.count)
    }

    func testVariableCadenceWithNoiseAndLocalUnresolvedArc() {
        let jittered = events(accuracy: 5, amplitude: 0, forward: 11,
                              irregular: true) {
            15 * sin(.pi * $0 / 6) + sin(1.7 * $0)
        }
        let ride = session(jittered)
        let clipped = report(ride)
        XCTAssertEqual(clipped.descents.first?.interval?.start, ride.points[1].timestamp)
        XCTAssertNil(clipped.total)
        XCTAssertEqual(clipped.partialCount, 9)
        let full = override(ride, 0, 60, .descent)
        XCTAssertEqual(report(ride.replacing(overrides: [full])).total, 10)
        let raw = events(accuracy: 6, amplitude: 0) { t in
            let scale = (20...30).contains(t) ? 8.5 : 20.0
            return scale * sin(t * .pi / ((20...30).contains(t) ? 2 : 10))
        }
        let mixed = report(session(raw))
        XCTAssertNil(mixed.total)
        XCTAssertEqual(mixed.partialCount, 5)
    }

    func testNoTurnsFromStationaryYawOrLiftOrBoundedJitter() {
        let stationary = session(events(amplitude: 0, forward: 0, speed: 0) { 3 * sin($0) })
        var points = stationary.points
        for i in 1..<points.count { points[i].motionYawDegrees = 15 }
        let stopped = stationary.replacing(points: points, overrides: [override(stationary, 0, 60, .descent)])
        XCTAssertNil(report(stopped).descents.first?.count)
        let curved = session(events())
        XCTAssertTrue(report(curved.replacing(overrides: [override(curved, 0, 60, .lift)])).descents.isEmpty)
        for accuracy in [3.0, 5, 7] {
            for forward in [5.0, 8, 12] {
                let noisy = events(seconds: 180, accuracy: accuracy, amplitude: 0, forward: forward) {
                    accuracy * (0.55 * sin(1.7 * $0) + 0.45 * cos(0.79 * $0))
                }
                let result = report(session(noisy))
                XCTAssertEqual(result.descents.count, 1)
                XCTAssertEqual(result.descents.first?.count ?? 0, 0, "±\(accuracy) m at \(forward) m/s")
            }
        }
    }

    func testErraticPositionsOutsideReportedAccuracyCannotManufactureArcs() {
        for accuracy in [4.0, 6, 8] {
            for forward in [5.0, 8, 12] {
                // A fixed sequence keeps occasional misleading clusters reproducible.
                var state: UInt64 = 123
                let samples = events(seconds: 1800, accuracy: accuracy, amplitude: 0, forward: forward) { _ in
                    state = state &* 6_364_136_223_846_793_005 &+ 1
                    return 1.5 * accuracy * (Double(state >> 32) / 2_147_483_648 - 1)
                }
                let result = report(session(samples))
                XCTAssertEqual(result.descents.count, 1)
                XCTAssertNil(result.partialCount)
                XCTAssertEqual(result.total ?? 0, 0)
            }
        }
    }

    func testStraightSmallWeavesAndPositionNoise() {
        XCTAssertEqual(report(SkiFixtures.day).total, 0)
        XCTAssertEqual(report(session(events(amplitude: 3))).total, 0)
        let jitter = events(accuracy: 4, amplitude: 0) { 3 * sin(1.7 * $0) + cos($0 * 2) }
        XCTAssertEqual(report(session(jitter)).total, 0)
        let spikes = events(amplitude: 0) { Int($0) % 8 == 0 ? 6 : 0 }
        XCTAssertEqual(report(session(spikes)).total, 0)
    }

    func testNoFabricatedZeroWithoutMovementOrAdequateCoverage() {
        for samples in [
            events(amplitude: 0, forward: 0),
            events(amplitude: 0, forward: 0) { Int($0).isMultiple(of: 2) ? 4 : -4 },
            events(step: 3), events(accuracy: 14), events(seconds: 6),
            events(forward: 0.5),
        ] {
            let ride = session(samples)
            let edited = ride.replacing(overrides: [override(ride, 0, ride.points.count - 1, .descent)])
            XCTAssertEqual(report(edited).descents.count, 1)
            XCTAssertNil(report(edited).descents.first?.count)
            XCTAssertNil(report(edited).total)
        }
        XCTAssertNil(report(SkiFixtures.day.replacing(points: [])).total)
        XCTAssertNil(TurnEstimator.report(for: SkiFixtures.interrupted, analysis: SkiFixtures.dayAnalysis))
    }

    func testUnresolvedZigzagAndSinglePoorFixKeepOnlySupportedArcs() {
        let zigzag = events(amplitude: 0) { Int($0).isMultiple(of: 2) ? 7 : -7 }
        XCTAssertEqual(report(session(zigzag)).descents.count, 1)
        XCTAssertNil(report(session(zigzag)).total)

        var raw = events()
        raw[15] = events(accuracy: 12)[15]
        let ride = session(raw)
        XCTAssertEqual(ride.points.count, 61)
        let edited = ride.replacing(overrides: [override(ride, 20, 40, .lift)])
        XCTAssertEqual(report(edited).descents.map(\.count), [1, 2])
        XCTAssertNil(report(edited).total)
    }

    func testIrregularSamplingAndIsolatedMissingFixes() {
        let raw = events()
        let irregular = raw.enumerated().filter { $0.offset % 5 != 3 }.map(\.element)
        XCTAssertEqual(report(session(irregular)).total, 6)
        var sparse = raw
        sparse.removeSubrange(25...26)
        let ride = session(sparse)
        XCTAssertEqual(ride.legs.count, 1)
        XCTAssertEqual(report(ride).descents.count, 1)
        XCTAssertNil(report(ride).total)
        XCTAssertEqual(report(ride).partialCount, 5)
    }

    func testExplicitGapWithoutLegFlagAndMissingBoundsCannotBridge() {
        let ride = session(events())
        let gap = Gap(from: ride.points[20].timestamp, to: ride.points[40].timestamp, reason: .signalLost)
        let split = ride.replacing(gaps: [gap])
        let result = report(split)
        XCTAssertEqual(result.descents.map(\.count), [2, 2])
        XCTAssertEqual(result.continuousDescents.count, 2)
        XCTAssertNil(result.total)
        let analysis = SkiAnalyzer().analyze(ride)
        for incomplete in [split, ride.replacing(points: Array(ride.points.dropLast()))] {
            let invalid = TurnEstimator.report(for: incomplete, analysis: analysis)
            XCTAssertNil(invalid?.descents.first?.count)
            XCTAssertNil(invalid?.total)
        }
        let missing = session(Array(events().prefix(21)) + Array(events().suffix(21)))
        XCTAssertEqual(report(missing).descents.map(\.count), [2, 2])
        XCTAssertNil(report(missing).total)
    }

    func testEffectiveBoundariesAndPartialCoverage() {
        let ride = session(events())
        for kind in [SegmentKind.pause, .lift, .unknown, .descent] {
            let edited = ride.replacing(overrides: [override(ride, 20, 40, kind)])
            let result = report(edited)
            XCTAssertEqual(result.descents.map(\.count), kind == .descent ? [2, 2, 2] : [2, 2])
            XCTAssertEqual(result.continuousDescents.count, kind == .descent ? 1 : 2)
            XCTAssertEqual(result.total, kind == .descent ? 6 : 4)
            XCTAssertEqual(result.descents.first?.interval?.duration, 20)
            XCTAssertEqual(result.descents.last?.id, ride.points[40].id)
        }
        let partial = report(ride.replacing(overrides: [override(ride, 5, 40, .pause)]))
        XCTAssertEqual(partial.descents.map(\.count), [nil, 2])
        XCTAssertNil(partial.total)
    }

    @MainActor func testCurvedReplayStopCorrectionAndFileRelaunch() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let clock = TestClock()
        func model(_ events: [SourceEvent] = []) -> AppModel {
            let file = FileSessionRepository(directory: folder, now: clock.now)
            let controller = RecordingController(
                repository: file, source: ReplaySource(events: events), filter: GPSFilter(),
                now: clock.now, ticks: clock.ticks)
            return AppModel(service: controller, repository: file)
        }
        let app = model(events())
        await app.restore()
        await app.start()
        for _ in 0..<5000 {
            if app.recording.lastPoint?.timestamp == SkiFixtures.t0.addingTimeInterval(60) { break }
            await Task.yield()
        }
        XCTAssertNil(app.lastRunSummary)
        clock.advance(to: 61)
        await app.stop()
        let summary = try XCTUnwrap(app.lastRunSummary)
        let id = summary.session.id
        XCTAssertEqual(summary.session.points.count, 61)
        XCTAssertEqual(summary.turns.total, 6)
        let segment = try XCTUnwrap(summary.turns.descents.first)
        let restored = model()
        await restored.restore()
        XCTAssertEqual(restored.turnReport(for: id), summary.turns)
        await restored.correct(sessionID: id, segmentID: segment.id, kind: .lift)
        XCTAssertEqual(restored.turnReport(for: id)?.descents, [])
        XCTAssertNil(restored.lastRunSummary?.turns.total)
        let corrected = model()
        await corrected.restore()
        XCTAssertEqual(corrected.turnReport(for: id)?.descents, [])
        await corrected.correct(sessionID: id, segmentID: segment.id, kind: nil)
        XCTAssertEqual(corrected.turnReport(for: id), summary.turns)
        await corrected.delete(id: id)
        XCTAssertNil(corrected.turnReport(for: id))
    }
}
