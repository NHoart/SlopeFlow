import XCTest

@testable import SkiApp

final class SkiStatisticsTests: XCTestCase {
    let analyzer = SkiAnalyzer()
    let rides = SkiFixtures.statistics()

    func testOneFragmentedRunAndOneCompleteRun() throws {
        let snapshot = analyzer.statistics(rides)
        let day = try XCTUnwrap(snapshot.days.first)
        XCTAssertEqual(day.values, snapshot.all)
        XCTAssertEqual(day.summary, analyzer.days(rides).first)
        XCTAssertEqual(day.runs.map(\.metrics.distanceM), [400, 900])
        XCTAssertEqual(day.runs.map(\.metrics.rideSeconds), [50, 60])
        XCTAssertEqual(day.runs.map(\.partialCount), [1, 0])
        XCTAssertNil(day.runs.first?.turns)
        XCTAssertEqual(day.runs.last?.turns, 0)
        XCTAssertNil(snapshot.all.turns)
        XCTAssertTrue(snapshot.all.incompleteTurns)
        XCTAssertTrue(snapshot.all.incompleteHeight)
        XCTAssertEqual(snapshot.all.partialCount, 1)
        let m = snapshot.all.metrics
        XCTAssertEqual(m.runCount, 2)
        XCTAssertEqual(m.distanceM, 1300)
        XCTAssertEqual(m.rideSeconds, 110)
        XCTAssertEqual(m.descentM, 110)
        XCTAssertEqual(m.confirmedMaxMps, 15)
        XCTAssertEqual(try XCTUnwrap(m.averageMps), 1300.0 / 110, accuracy: 1e-10)
        XCTAssertEqual(measurement(m.averageMps, factor: 3.6, digits: 1), "42,5")
        XCTAssertEqual(analyzer.analyze(rides[0]).metrics, day.runs[0].metrics)
        XCTAssertEqual(snapshot, analyzer.statistics(rides.reversed() + [SkiFixtures.interrupted]))
    }

    func testManualProfileKeepsBothPiecesWithoutFillingTheHole() throws {
        let ride = rides[0]
        let pisteID = UUID()
        let assigned = ride.assigned(to: pisteID)
        XCTAssertEqual(RouteProjection.fit(ride.legs, in: CGSize(width: 100, height: 100)).map(\.count), [31, 21])
        for reference in rides {
            let piste = Piste(id: pisteID, name: "Blau", referenceRoute: reference.legs.map {
                $0.map { .init(latitude: $0.latitude, longitude: $0.longitude) }
            })
            XCTAssertNil(PisteRecognition.match(ride, among: [piste]))
            let profile = PisteProfile.calculate(for: piste, sessions: [assigned], analyzer: analyzer)
            XCTAssertTrue(profile.excluded.isEmpty)
            let trace = try XCTUnwrap(profile.partial.first)
            XCTAssertEqual(trace.points, ride.points)
            XCTAssertEqual(trace.evidence?.breaks, IndexSet(integer: 31))
            XCTAssertEqual(trace.seconds, 50)
            XCTAssertEqual(trace.distanceM, 400)
            XCTAssertNil(trace.descentM)
            XCTAssertNil(trace.turns)
            XCTAssertEqual(PisteGeometry(profile).tracks.map(\.points.count), [31, 21])
            XCTAssertTrue(PisteRelief(profile).edges.allSatisfy { $0.to.y < 301 || $0.from.y > 799 })
            let automatic = ride.assigned(to: pisteID, automatically: true)
            XCTAssertTrue(PisteProfile.calculate(for: piste, sessions: [automatic], analyzer: analyzer).traces.isEmpty)
        }
    }

    func testWeakTimingCanSupportAManualTraceButNoTypicalSpeed() throws {
        let id = UUID()
        let input = rides[0]
        let points = input.points.enumerated().map { i, p in
            TrackPoint(id: p.id, timestamp: p.timestamp, latitude: p.latitude, longitude: p.longitude,
                       horizontalAccuracyM: (10...13).contains(i) || (40...42).contains(i) ? 8 : 18,
                       altitudeM: p.altitudeM, verticalAccuracyM: p.verticalAccuracyM,
                       speedMps: p.speedMps, speedAccuracyMps: p.speedAccuracyMps,
                       distanceDeltaM: p.distanceDeltaM, altitudeDeltaM: p.altitudeDeltaM, startsLeg: p.startsLeg)
        }
        let ride = input.replacing(points: points).assigned(to: id)
        let piste = Piste(id: id, name: "Blau", referenceRoute: ride.legs.map {
            $0.map { .init(latitude: $0.latitude, longitude: $0.longitude) }
        })
        let profile = PisteProfile.calculate(for: piste, sessions: [ride], analyzer: analyzer)
        XCTAssertEqual(profile.partial.count, 1)
        XCTAssertTrue(profile.samples.isEmpty)
        let values = analyzer.statistics([ride]).all
        XCTAssertEqual(values.metrics.runCount, 1)
        XCTAssertEqual(values.metrics.rideSeconds, 5)
        XCTAssertEqual(values.metrics.distanceM, 400)
        XCTAssertEqual(values.metrics.averageMps, 8)
        XCTAssertEqual(values.partialCount, 1)
        XCTAssertNil(values.turns)
    }

    func testTurnsUseLocalArcTimesAndNeverConvertMissingDataToZero() throws {
        let midnight = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-01-15T23:00:00Z"))
        let input = SkiFixtures.statistics(start: midnight.addingTimeInterval(-330))[1]
        let points = input.points.enumerated().map { i, p in
            TrackPoint(id: p.id, timestamp: p.timestamp, latitude: p.latitude,
                       longitude: 30 * sin(Double(i) * .pi / 10) / 111_195, horizontalAccuracyM: 2,
                       altitudeM: nil, verticalAccuracyM: nil, speedMps: nil, speedAccuracyMps: nil,
                       distanceDeltaM: p.distanceDeltaM, altitudeDeltaM: nil, startsLeg: p.startsLeg)
        }
        let edit = SegmentOverride(startPointID: points[0].id, endPointID: points[60].id, kind: .descent)
        let ride = input.replacing(points: points, overrides: [edit])
        let stats = analyzer.statistics([ride])
        XCTAssertEqual(stats.days.map(\.values.turns), [3, 3])
        XCTAssertEqual(stats.all.turns, 6)
        XCTAssertNil(stats.all.metrics.confirmedMaxMps)
        XCTAssertNil(stats.all.metrics.descentM)
        let mixed = analyzer.statistics([ride, rides[0]]).all
        XCTAssertEqual(mixed.turns, 6)
        XCTAssertTrue(mixed.incompleteTurns)
        XCTAssertTrue(mixed.incompleteHeight)
        XCTAssertTrue(mixed.incompletePeak)
    }

    func testLiftPauseAndNoiseCannotCreateRuns() {
        let day = SkiFixtures.day
        let lift = day.replacing(points: Array(day.points[60...100]))
        let rest = day.replacing(points: Array(day.points[100...]))
        let spike = day.replacing(points: (0...30).map { i in
            let p = day.points[i]
            return TrackPoint(id: p.id, timestamp: p.timestamp, latitude: i == 11 ? 0.0004 : 0,
                              longitude: 0, horizontalAccuracyM: 2, altitudeM: p.altitudeM, verticalAccuracyM: 1,
                              speedMps: nil, speedAccuracyMps: nil, distanceDeltaM: (11...12).contains(i) ? 44 : 0,
                              altitudeDeltaM: p.altitudeDeltaM, startsLeg: i == 0)
        })
        for session in [lift, rest, spike] {
            let values = analyzer.statistics([session]).all
            XCTAssertEqual(values.metrics.runCount, 0)
            XCTAssertEqual(values.metrics.distanceM, 0)
            XCTAssertNil(values.metrics.averageMps)
            XCTAssertNil(values.metrics.confirmedMaxMps)
            XCTAssertNil(values.turns)
        }
        let double = SkiFixtures.shortProfile().1[8]
        XCTAssertEqual(analyzer.analyze(double).metrics.runCount, 2)
        XCTAssertEqual(analyzer.statistics([double]).days.first?.runs.map(\.metrics.rideSeconds), [30, 22])
        let fake = rides[1].replacing(overrides: [.init(startPointID: rides[1].points[20].id,
                                                      endPointID: rides[1].points[40].id, kind: .lift)])
        XCTAssertEqual(analyzer.analyze(fake).metrics.runCount, 1)
    }

    func testLocalMidnightInsideHoleAndInsideMeasurement() throws {
        let midnight = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-03-28T23:00:00Z"))
        for offset in [45.0, 15.5] {
            let rides = SkiFixtures.statistics(start: midnight.addingTimeInterval(-offset))
            let stats = analyzer.statistics(rides)
            XCTAssertEqual(stats.days.first?.id.start, midnight)
            XCTAssertEqual(stats.days.map(\.values.metrics.runCount), [1, 1])
            XCTAssertEqual(stats.days.map(\.values.partialCount), [0, 1])
            XCTAssertEqual(stats.days.map(\.values.metrics.distanceM), offset == 45 ? [1000, 300] : [1145, 155])
            XCTAssertEqual(stats.days.map(\.values.metrics.rideSeconds), offset == 45 ? [80, 30] : [94.5, 15.5])
            XCTAssertEqual(stats.all.metrics.rideSeconds, 110)
            XCTAssertEqual(stats.all.metrics.runCount, 2)
        }
    }

    func testSavedStatisticsAfterColdReadWithoutRewrite() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = FileSessionRepository(directory: folder)
        for ride in rides { try await store.save(ride) }
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        let before = try files.map { try Data(contentsOf: $0) }
        let restored = try await FileSessionRepository(directory: folder).list()
        XCTAssertEqual(analyzer.statistics(restored), analyzer.statistics(rides))
        XCTAssertEqual(try files.map { try Data(contentsOf: $0) }, before)
    }
}
