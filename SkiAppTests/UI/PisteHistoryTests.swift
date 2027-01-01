import XCTest

@testable import SkiApp

@MainActor final class PisteHistoryTests: XCTestCase {
    private let day = SkiFixtures.day

    func testValuesAndMissingMeasurements() {
        let values = RideValues(SkiFixtures.dayAnalysis.metrics)
        XCTAssertEqual(values.time, "00:01:00")
        XCTAssertEqual(values.distance, "0,48")
        XCTAssertEqual(values.descent, "60")
        XCTAssertEqual(values.average, "28,8")
        XCTAssertEqual(values.maximum, "28,8")

        for points in [[], Array(day.points.prefix(3))] {
            let ride = day.replacing(points: points)
            let analysis = SkiAnalyzer().analyze(ride)
            let empty = RideValues(analysis.metrics)
            XCTAssertEqual([empty.time, empty.distance, empty.descent, empty.average, empty.maximum],
                           ["–", "–", "–", "–", "–"])
            XCTAssertEqual(PisteHistoryComparison.notes(ride, analysis: analysis),
                           [points.isEmpty ? "Keine GPS-Punkte." : "Keine Abschnitte als Abfahrt zugeordnet."])
        }
    }

    func testGapAndUnconfirmedMaximum() {
        let gap = Gap(from: day.points[1].timestamp, to: day.points[3].timestamp, reason: .signalLost)
        let ride = day.replacing(
            points: [day.points[0], day.points[1], day.points[3], day.points[4]], gaps: [gap],
            overrides: [SegmentOverride(startPointID: day.points[0].id, endPointID: day.points[1].id, kind: .descent)])
        let analysis = SkiAnalyzer().analyze(ride)
        let values = RideValues(analysis.metrics)
        XCTAssertEqual(values.maximum, "–")
        XCTAssertEqual(values.time, "00:00:01")
        XCTAssertEqual(ride.legs.map(\.count), [2, 2])
        XCTAssertEqual(PisteHistoryComparison.notes(ride, analysis: analysis),
                       ["GPS-Lücken sind ausgespart.", "Einzelne Abschnitte sind nicht zugeordnet."])
    }

    func testSelectionFollowsPisteAndSessionChanges() async throws {
        func copy(_ offset: Double) -> SkiSession {
            let date = day.startedAt.addingTimeInterval(offset)
            return SkiSession(id: UUID(), startedAt: date, endedAt: date, timeZoneID: day.timeZoneID,
                              points: [], gaps: [], overrides: [])
        }
        let second = copy(300)
        let third = copy(600)
        let store = InMemoryRepository([day, second, third])
        let service = RecordingController(repository: store, source: TimerSource(), filter: GPSFilter())
        let model = AppModel(service: service, repository: store)
        await model.restore()
        func check(_ names: [String], _ ids: [[UUID]], line: UInt = #line) {
            let groups = HistoryGroup.grouped(model.sessions, pistes: model.pistes)
            XCTAssertEqual(groups.map(\.title), names, line: line)
            XCTAssertEqual(groups.map { $0.sessions.map(\.id) }, ids, line: line)
        }
        check(["Ohne Piste"], [[third.id, second.id, day.id]])
        await model.editPiste(.create(name: "West", sessionID: day.id))
        let west = try XCTUnwrap(model.pistes.first?.id)
        await model.editPiste(.create(name: "Nord", sessionID: day.id))
        let north = try XCTUnwrap(model.pistes.first?.id)
        check(["Nord", "Ohne Piste"], [[day.id], [third.id, second.id]])
        XCTAssertNotEqual(west, north)
        XCTAssertNil(RideSelection(rides: model.sessions(for: west), focus: nil))
        XCTAssertNil(RideSelection(rides: model.sessions(for: north), focus: nil))
        for ride in [second, third] {
            await model.editPiste(.assign(sessionID: ride.id, pisteID: north))
        }
        let rides = model.sessions(for: north)
        XCTAssertEqual(rides.map(\.id), [third.id, second.id, day.id])
        let pair = try XCTUnwrap(RideSelection(rides: rides, focus: day.id))
        XCTAssertEqual(pair.a, day.id)
        XCTAssertEqual(pair.b, third.id)
        await model.editPiste(.rename(id: north, name: "Ost"))
        check(["Ost"], [[third.id, second.id, day.id]])
        XCTAssertEqual(model.piste(id: north)?.name, "Ost")
        await model.editPiste(.assign(sessionID: third.id, pisteID: west))
        XCTAssertEqual(RideSelection(rides: model.sessions(for: north), focus: pair.a, other: pair.b)?.b, second.id)
        check(["Ost", "West"], [[second.id, day.id], [third.id]])
        await model.editPiste(.delete(id: north))
        check(["West", "Ohne Piste"], [[third.id], [second.id, day.id]])
        XCTAssertNil(RideSelection(rides: model.sessions(for: north), focus: pair.a, other: pair.b))
        XCTAssertEqual(model.sessions(for: west).map(\.id), [third.id])
    }
}
