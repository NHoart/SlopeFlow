import XCTest

@testable import SkiApp

final class PisteRecognitionTests: XCTestCase {
    private func ride(
        step: Int = 1, seconds: Int = 60, accuracy: Double = 2,
        east: (Double) -> Double = { _ in 0 }, north: (Double) -> Double = { 8 * $0 }
    ) -> SkiSession {
        var points: [TrackPoint] = []
        for i in stride(from: 0, through: seconds, by: step) {
            let t = Double(i)
            let previous = Double(max(0, i - step))
            let distance = hypot(east(t) - east(previous), north(t) - north(previous))
            points.append(TrackPoint(
                id: UUID(), timestamp: SkiFixtures.t0.addingTimeInterval(t),
                latitude: 47 + north(t) / 111_195, longitude: 11 + east(t) / (111_195 * cos(47 * .pi / 180)),
                horizontalAccuracyM: accuracy, altitudeM: 1800 - t, verticalAccuracyM: 1,
                speedMps: nil, speedAccuracyMps: nil, distanceDeltaM: distance,
                altitudeDeltaM: i == 0 ? nil : -Double(step), startsLeg: i == 0))
        }
        return SkiSession(
            id: UUID(), startedAt: SkiFixtures.t0, endedAt: points.last?.timestamp,
            timeZoneID: "Europe/Zurich", points: points, gaps: [], overrides: [])
    }

    private func piste(_ ride: SkiSession) -> Piste {
        Piste(id: UUID(), name: "Test", referenceRoute: ride.legs.map { leg in
            leg.map { .init(latitude: $0.latitude, longitude: $0.longitude) }
        })
    }

    func testCurvedDifferentCadenceAndSpeedWithSmallOffset() {
        let reference = piste(ride(east: { 25 * sin($0 * .pi / 30) }))
        let repeated = ride(step: 2, seconds: 80, east: { 3 + 25 * sin($0 * .pi / 40) }, north: { 6 * $0 })
        let far = piste(ride(east: { _ in 60 }))
        XCTAssertEqual(PisteRecognition.match(repeated, among: [far, reference]), reference.id)
        XCTAssertEqual(PisteRecognition.match(repeated, among: [reference, far]), reference.id)
        XCTAssertNil(PisteRecognition.match(repeated, among: []))
        XCTAssertNil(PisteRecognition.match(repeated.assigned(to: far.id), among: [reference]))
    }

    func testParallelCrossingReversePartialAndDetourWithSameEnds() {
        let reference = piste(ride())
        let crossing = ride(east: { $0 * 8 - 240 }, north: { _ in 240 })
        for wrong in [
            ride(east: { _ in 5 }), ride(east: { _ in 20 }), crossing,
            ride(north: { 480 - $0 * 8 }), ride(seconds: 45), ride(north: { 80 + $0 * 8 }),
            ride(east: { max(0, 20 - abs($0 - 30) * 3) }),
        ] {
            XCTAssertNil(PisteRecognition.match(wrong, among: [reference]))
        }
        XCTAssertEqual(PisteRecognition.match(ride(), among: [piste(crossing), reference]), reference.id)
    }

    func testOverlappingBranchesDuplicatesAndNearbyRunnerUpVetoRegardlessOfOrder() {
        let reference = piste(ride())
        for ambiguous in [
            piste(ride()), piste(ride(east: { _ in 3 })), piste(ride(east: { _ in 12 })),
            piste(ride(east: { max(0, $0 - 30) * 4 })), piste(ride(seconds: 35)),
            piste(ride(east: { max(0, $0 - 16) * 4 })),
        ] {
            XCTAssertNil(PisteRecognition.match(ride(), among: [ambiguous, reference]))
            XCTAssertNil(PisteRecognition.match(ride(), among: [reference, ambiguous]))
        }
        let mixed = ride(east: { max(0, $0 - 30) * 4 })
        XCTAssertNil(PisteRecognition.match(mixed, among: [reference, piste(ride(east: { ($0 - 30) * 4 }))]))
    }

    func testGapsLowQualityShortAndMixedRecordings() {
        let good = ride()
        let reference = piste(good)
        let gap = Gap(from: good.points[23].timestamp, to: good.points[26].timestamp, reason: .signalLost)
        let broken = good.replacing(gaps: [gap])
        let missing = good.replacing(points: Array(good.points.prefix(24)) + good.points.suffix(from: 27))
        let multiple = good.replacing(overrides: [
            .init(startPointID: good.points[24].id, endPointID: good.points[30].id, kind: .pause)
        ])
        for invalid in [broken, missing, multiple, ride(accuracy: 9), ride(step: 4), SkiFixtures.interrupted,
                        SkiFixtures.day, good.replacing(end: good.endedAt!.addingTimeInterval(6))] {
            XCTAssertNil(PisteRecognition.match(invalid, among: [reference]))
        }
        let short = ride(seconds: 17)
        XCTAssertNil(PisteRecognition.match(short, among: [piste(short)]))
        XCTAssertNil(PisteRecognition.match(good, among: [piste(broken)]))
        XCTAssertEqual(PisteRecognition.match(ride(accuracy: 8), among: [reference]), reference.id)
    }
}
