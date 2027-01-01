import MapKit
import XCTest

@testable import SkiApp

@MainActor final class SatelliteTests: XCTestCase {
    typealias Fix = Piste.Coordinate

    func testFrameHandlesEmptyInvalidAndStationary() throws {
        XCTAssertNil(SatelliteProjection.frame(for: [[], []]))
        let fix = Fix(latitude: 47, longitude: 11)
        XCTAssertNil(SatelliteProjection.frame(for: [[fix, .init(latitude: 89, longitude: 11)]]))
        let frame = try XCTUnwrap(SatelliteProjection.frame(for: [[fix]]))
        XCTAssertEqual(frame.midX, fix.mapPoint.x, accuracy: 1e-6)
        XCTAssertEqual(frame.midY, fix.mapPoint.y, accuracy: 1e-6)
        XCTAssertEqual(frame.height * MKMetersPerMapPointAtLatitude(47), 100, accuracy: 1e-5)
        let repeated = try XCTUnwrap(SatelliteProjection.frame(for: [[], [fix, fix]]))
        XCTAssertEqual(frame.midX, repeated.midX)
        XCTAssertEqual(frame.midY, repeated.midY)
        XCTAssertEqual(frame.height, repeated.height)
    }

    func testAntimeridianFitAndProfileInverse() throws {
        let start = Fix(latitude: -45, longitude: 179.999)
        let end = Fix(latitude: -45.001, longitude: -179.999)
        let frame = try XCTUnwrap(SatelliteProjection.frame(for: [[start], [end]]))
        XCTAssertLessThan(frame.width * MKMetersPerMapPointAtLatitude(-45), 250)
        XCTAssertEqual(frame.midX, MKMapSize.world.width, accuracy: 1e-6)
        let position = PisteProfilePath.position(end, from: start)
        let actual = PisteProfilePath.coordinate(position, from: start)
        XCTAssertEqual(actual.latitude, end.latitude, accuracy: 1e-10)
        XCTAssertEqual(actual.longitude, end.longitude, accuracy: 1e-10)
    }

    func testRotationAndZoomUseTheActualCamera() throws {
        let center = Fix(latitude: 47, longitude: 11).mapPoint
        let east = MKMapPoint(x: center.x + 120, y: center.y)
        let south = MKMapPoint(x: center.x, y: center.y + 120)
        let fix = Fix(latitude: east.coordinate.latitude, longitude: east.coordinate.longitude)
        let size = CGSize(width: 320, height: 310)
        XCTAssertNil(SatelliteProjection(center: center, right: center, size: size))
        let northUp = try XCTUnwrap(SatelliteProjection(center: center, right: east, size: size))
        XCTAssertEqual(northUp.project(fix).x, 240, accuracy: 0.001)
        XCTAssertEqual(northUp.project(fix).y, 155, accuracy: 0.001)
        let eastUp = try XCTUnwrap(SatelliteProjection(center: center, right: south, size: size))
        XCTAssertEqual(eastUp.project(fix).x, 160, accuracy: 0.001)
        XCTAssertEqual(eastUp.project(fix).y, 75, accuracy: 0.001)
        let zoom = try XCTUnwrap(SatelliteProjection(center: center, right: .init(x: center.x + 30, y: center.y), size: size))
        XCTAssertEqual(zoom.project(fix).x, 480, accuracy: 0.001)
    }

    func testSessionFixesStopsAndGap() async throws {
        let repository = SkiFixtures.satelliteRepository()
        let sessions = await repository.list()
        let session = try XCTUnwrap(sessions.first)
        let legs = session.legs
        let segments = SkiAnalyzer().analyze(session).segments
        let stops = DescentStop.detect(in: legs, segments: segments, overrides: session.overrides)
        XCTAssertEqual(stops, [.init(leg: 0, point: 20, seconds: 3)])
        let coords = legs.map { $0.map(Fix.init) }
        let frame = try XCTUnwrap(SatelliteProjection.frame(for: coords))
        let view = try XCTUnwrap(SatelliteProjection(
            center: MKMapPoint(x: frame.midX, y: frame.midY),
            right: MKMapPoint(x: frame.midX + frame.height / 4, y: frame.midY),
            size: CGSize(width: 320, height: 320)))
        let points = coords.map { $0.map(view.project) }
        XCTAssertEqual(points.map(\.count), [42, 24])
        XCTAssertGreaterThan(points[0][41].y - points[1][0].y, 35)
        XCTAssertEqual(points[0][20], points[0][23])
        XCTAssertEqual(SpeedScale.kmh(legs[0][20]), 0)
        XCTAssertEqual(SpeedScale.rgb(SpeedScale.kmh(legs[0][15])), SpeedScale.rgb(60))
        XCTAssertNil(SpeedScale.kmh(legs[1][4]))
    }

    func testPisteReprojectionPreservesTracksCellsAndSavedFix() async throws {
        let repository = SkiFixtures.satelliteRepository()
        let pistes = await repository.pistes()
        let piste = try XCTUnwrap(pistes.first)
        let profile = PisteProfile.calculate(for: piste, sessions: await repository.list(), analyzer: SkiAnalyzer())
        let geometry = PisteGeometry(profile)
        let start = Fix(try XCTUnwrap(profile.traces.first?.points.first))
        let center = try XCTUnwrap(geometry.bands.first?.sections.first?.center)
        XCTAssertEqual(center.x, 5, accuracy: 0.001)
        XCTAssertEqual(geometry.tracks.count, 2)
        for (track, trace) in zip(geometry.tracks, profile.traces) {
            for (p, fix) in zip(track.points, trace.points) {
                let gps = PisteProfilePath.coordinate(p, from: start)
                XCTAssertEqual(gps.latitude, fix.latitude, accuracy: 1e-10)
                XCTAssertEqual(gps.longitude, fix.longitude, accuracy: 1e-10)
            }
        }
        let marker = try XCTUnwrap(piste.markers.first)
        let route = try XCTUnwrap(MarkerRoute(piste.referenceRoute))
        let camera = try XCTUnwrap(SatelliteProjection(center: marker.coordinate.mapPoint,
            right: MKMapPoint(x: marker.coordinate.mapPoint.x + 50, y: marker.coordinate.mapPoint.y),
            size: CGSize(width: 300, height: 310)))
        XCTAssertEqual(MarkerRoute.nearest(to: .init(x: 150, y: 155), points: route.fixes.map(camera.project)), 30)
    }
}
