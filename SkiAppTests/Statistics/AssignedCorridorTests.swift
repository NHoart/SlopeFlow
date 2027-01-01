import XCTest

@testable import SkiApp

final class AssignedCorridorTests: XCTestCase {
    private let id = UUID()

    // Two different lines at the same hill. One loses seven seconds
    // mid-turn, the other near the bottom. No generated fixes in the holes.
    private func ride(side: Double, missing: Range<Int>? = nil, weak: Set<Int> = [],
                      shift: Double = 0, reversed: Bool = false, finish: Double = 240) -> SkiSession {
        var points: [TrackPoint] = []
        var previous = SIMD2<Double>.zero
        for t in 0...30 where missing?.contains(t) != true {
            let f = Double(t) / 30
            let x = shift + side * min(1, 4 * f, 4 * (1 - f))
            let y = reversed ? finish * (1 - f) : finish * f
            let distance = t == 0 ? 0 : hypot(x - previous.x, y - previous.y)
            previous = SIMD2(x, y)
            points.append(TrackPoint(
                id: UUID(), timestamp: SkiFixtures.t0.addingTimeInterval(Double(t)),
                latitude: y / 111_195, longitude: x / 111_195,
                horizontalAccuracyM: weak.contains(t) ? 22 : 4.7,
                altitudeM: 1000 - Double(t), verticalAccuracyM: 2, speedMps: 8, speedAccuracyMps: 0.3,
                distanceDeltaM: distance, altitudeDeltaM: t == 0 ? nil : -1, startsLeg: t == 0))
        }
        let edit = SegmentOverride(startPointID: points[0].id, endPointID: points.last!.id, kind: .descent)
        return SkiSession(id: UUID(), startedAt: SkiFixtures.t0, endedAt: points.last!.timestamp,
                          timeZoneID: "UTC", points: points, gaps: [], overrides: [edit], pisteID: id)
    }

    private func profile(_ rides: [SkiSession], source: SkiSession) -> PisteProfile {
        let line = source.points.map { Piste.Coordinate(latitude: $0.latitude, longitude: $0.longitude) }
        let piste = Piste(id: id, name: "Test", referenceRoute: [line])
        return PisteProfile.calculate(for: piste, sessions: rides, analyzer: SkiAnalyzer())
    }

    func testComplementaryHolesDoNotVetoIndependentSourceMatches() throws {
        let source = ride(side: 0, weak: [4])
        let a = ride(side: 13, missing: 12..<18)
        let b = ride(side: -13, missing: 22..<28)
        let result = profile([source, a, b], source: source)
        XCTAssertEqual(result, profile([b, a, source], source: source))
        XCTAssertEqual(result.partial.count, 3)
        let paths = try [source, a, b].map { ride in
            let trace = try XCTUnwrap(result.traces.first { $0.id.sessionID == ride.id })
            return PisteProfilePath(trace: trace, from: .init(latitude: 0, longitude: 0))
        }
        XCTAssertFalse(paths[1].matches(paths[2]))
        for i in [1, 2] { XCTAssertTrue(paths[i].matches(paths[0], closeToSource: true)) }
        for ride in [a, b] {
            let trace = try XCTUnwrap(result.traces.first { $0.id.sessionID == ride.id })
            XCTAssertEqual(trace.seconds, 23)
            XCTAssertEqual(trace.evidence?.breaks.count, 1)
            XCTAssertEqual(trace, profile([source, ride], source: source).traces.first { $0.id.sessionID == ride.id })
            XCTAssertEqual(PisteGeometry(result).tracks.filter { $0.id == trace.id }.count, 2)
        }
        // A catalog span without the original ride cannot resolve the conflict.
        XCTAssertEqual(profile([a, b], source: source).traces.count, 1)
        let weak = ride(side: 0, missing: 2..<8, weak: [28])
        XCTAssertEqual(profile([weak, a, b], source: weak).traces.count, 2)
    }

    func testPartialRunsWidenOnlyMeasuredSectionsAndRejectedBranchDoesNotContribute() throws {
        let source = ride(side: 0)
        let partial = ride(side: 13, missing: 12..<18)
        let other = ride(side: -55)
        let result = profile([source, partial, other], source: source)
        XCTAssertEqual(result.complete.count, 1)
        XCTAssertEqual(result.partial.count, 1)
        XCTAssertEqual(result.excluded[other.id], .route)
        let plan = PisteGeometry(result)
        XCTAssertEqual(plan.bands.count, 1)
        let cuts = try XCTUnwrap(plan.bands.first?.sections)
        let wide = try XCTUnwrap(cuts.first { $0.center.y >= 72 })
        let narrow = try XCTUnwrap(cuts.first { $0.center.y >= 112 })
        XCTAssertTrue((15...19.01).contains(wide.right.x))
        XCTAssertEqual(narrow.right.x, 6, accuracy: 0.01)
        XCTAssertTrue(cuts.allSatisfy { $0.left.x >= -6.01 })
        let model = PisteRelief(result)
        XCTAssertEqual(model.runCount, 2)
        XCTAssertEqual(model.coverage, 1)
        let onlyAccepted = profile([source, partial], source: source)
        XCTAssertEqual(plan, PisteGeometry(onlyAccepted))
        XCTAssertEqual(model, PisteRelief(onlyAccepted))
    }

    func testAlternativeCannotExtendTheSourceCorridor() throws {
        let source = ride(side: 0, weak: [4])
        let near = ride(side: 13, missing: 12..<18)
        let beyond = ride(side: 13, missing: 12..<18, shift: 12)
        let paths = try [source, near, beyond].map { ride in
            let trace = try XCTUnwrap(profile([ride], source: ride).traces.first)
            return PisteProfilePath(trace: trace, from: .init(latitude: 0, longitude: 0))
        }
        XCTAssertTrue(paths[0].matches(paths[1]))
        XCTAssertTrue(paths[1].matches(paths[2]))
        XCTAssertFalse(paths[0].matches(paths[2]))
        let result = profile([near, beyond, source], source: source)
        XCTAssertEqual(result.excluded, [beyond.id: .route])

        // Even if both match the broad corridor, opposite offsets
        // outside the tight endpoint tolerance still require consensus.
        let left = ride(side: 0, missing: 12..<18, shift: -16)
        let right = ride(side: 0, missing: 22..<28, shift: 16)
        XCTAssertEqual(profile([source, left, right], source: source).traces.count, 2)
    }

    func testDirectMatchRequiredDespiteNearbyAdmittedLine() {
        let source = ride(side: 0, weak: [4])
        let a = ride(side: 13, missing: 12..<18)
        let b = ride(side: -13, weak: [25])
        let branch = ride(side: 38, weak: [4])
        let reverse = ride(side: 0, reversed: true)
        let shifted = ride(side: 0, shift: 24)
        let shortened = ride(side: 0, weak: [4, 17], finish: 214)
        let result = profile([source, a, b, branch, reverse, shifted, shortened], source: source)
        XCTAssertEqual(Set(result.traces.map(\.id.sessionID)), [source.id, a.id, b.id])
        for bad in [branch, reverse, shifted, shortened] {
            XCTAssertEqual(result.excluded[bad.id], .route)
        }
    }
}
