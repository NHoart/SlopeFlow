import CoreLocation
import XCTest

@testable import SkiApp

// Use real CLLocation instances and the production delegate without prompting or activating GPS.
private final class TestManager: CLLocationManager {
    var status = CLAuthorizationStatus.authorizedWhenInUse
    var precision = CLAccuracyAuthorization.fullAccuracy
    var starts = 0
    var stops = 0
    var prompts = 0
    private var background = false
    private var indicator = false
    private weak var receiver: (any CLLocationManagerDelegate)?

    override var delegate: (any CLLocationManagerDelegate)? {
        get { receiver }
        set { receiver = newValue }
    }
    override var authorizationStatus: CLAuthorizationStatus { status }
    override var accuracyAuthorization: CLAccuracyAuthorization { precision }
    override var allowsBackgroundLocationUpdates: Bool {
        get { background }
        set { background = newValue }
    }
    override var showsBackgroundLocationIndicator: Bool {
        get { indicator }
        set { indicator = newValue }
    }
    override func requestWhenInUseAuthorization() { prompts += 1 }
    override func startUpdatingLocation() { starts += 1 }
    override func stopUpdatingLocation() { stops += 1 }
}

@MainActor extension TrackingTests {
    private func live(
        _ manager: TestManager, next: TestManager = TestManager(), foreground: Bool = true,
        info: [String: Any] = [
            "NSLocationWhenInUseUsageDescription": "Route", "UIBackgroundModes": ["location"],
        ]
    ) -> CoreLocationSource {
        var initial = true
        return CoreLocationSource(
            makeManager: {
                defer { initial = false }
                return initial ? manager : next
            }, isForeground: { foreground }, now: { SkiFixtures.t0 }, info: info)
    }

    func testPromptOnlyOnRequestAndNoSensorUntilStart() async throws {
        let manager = TestManager()
        manager.status = .notDetermined
        let source = live(manager)
        XCTAssertEqual(source.access, .undetermined)
        XCTAssertEqual(manager.prompts, 0)
        XCTAssertThrowsError(try source.start())
        let pending = Task { await source.requestAccess() }
        for _ in 0..<100 where manager.prompts == 0 { await Task.yield() }
        XCTAssertEqual(manager.prompts, 1)
        manager.status = .authorizedWhenInUse
        manager.precision = .reducedAccuracy
        source.locationManagerDidChangeAuthorization(manager)
        let result = await pending.value
        XCTAssertEqual(result, .reduced)
        XCTAssertEqual(manager.starts, 0)
        let stream = try source.start()
        XCTAssertThrowsError(try source.start()) {
            XCTAssertEqual($0 as? RecordingIssue, .invalidState)
        }
        XCTAssertEqual(manager.starts, 1)
        XCTAssertEqual(manager.activityType, .fitness)
        XCTAssertTrue(manager.allowsBackgroundLocationUpdates)
        XCTAssertTrue(manager.showsBackgroundLocationIndicator)
        manager.precision = .fullAccuracy
        source.locationManagerDidChangeAuthorization(manager)
        manager.status = .denied
        source.locationManagerDidChangeAuthorization(manager)
        XCTAssertEqual(manager.stops, 1)
        XCTAssertFalse(manager.allowsBackgroundLocationUpdates)
        XCTAssertFalse(manager.showsBackgroundLocationIndicator)
        source.stop()
        var events: [SourceEvent] = []
        for await event in stream { events.append(event) }
        XCTAssertEqual(events, [.access(.reduced), .access(.precise), .access(.denied)])
    }

    func testMissingConfigurationAndBackgroundStartAreSafe() async throws {
        let manager = TestManager()
        for source in [live(manager, info: [:]), live(manager, foreground: false)] {
            manager.status = .notDetermined
            let status = await source.requestAccess()
            XCTAssertEqual(status, .unavailable)
            manager.status = .authorizedWhenInUse
            XCTAssertThrowsError(try source.start())
        }
        XCTAssertEqual(manager.prompts, 0)
        XCTAssertEqual(manager.starts, 0)
        let source = live(manager, info: ["NSLocationWhenInUseUsageDescription": "Route"])
        manager.status = .restricted
        XCTAssertEqual(source.access, .restricted)
        XCTAssertThrowsError(try source.start())
        manager.status = .authorizedAlways
        let stream = try source.start()
        XCTAssertFalse(manager.allowsBackgroundLocationUpdates)
        source.stop()
        XCTAssertEqual(manager.stops, 1)
        withExtendedLifetime(stream) {}
    }

    func testCountdownContinuesForegroundUpdatesWithoutKeepingEarlyLocations() async throws {
        let manager = TestManager()
        let clock = TestClock()
        let source = CoreLocationSource(
            makeManager: { manager }, isForeground: { clock.now() == SkiFixtures.t0 }, now: clock.now,
            info: ["NSLocationWhenInUseUsageDescription": "Route", "UIBackgroundModes": ["location"]])
        try source.prepareForCountdown()
        XCTAssertTrue(source.canContinueCountdownInBackground)
        XCTAssertEqual(manager.starts, 1)
        XCTAssertTrue(manager.showsBackgroundLocationIndicator)
        func fix() -> CLLocation {
            CLLocation(coordinate: .init(latitude: 47, longitude: 11), altitude: 1800,
                       horizontalAccuracy: 2, verticalAccuracy: 2, timestamp: clock.now())
        }
        let early = fix()
        source.locationManager(manager, didUpdateLocations: [early])
        clock.advance(to: 5)
        let stream = try source.start()
        XCTAssertEqual(manager.starts, 1)
        source.locationManager(manager, didUpdateLocations: [early, fix()])
        source.stop()
        XCTAssertEqual(manager.stops, 1)
        XCTAssertFalse(manager.allowsBackgroundLocationUpdates)
        var times: [Date] = []
        for await event in stream {
            if case .sample(let sample, _) = event { times.append(sample.timestamp) }
        }
        XCTAssertEqual(times, [clock.now()])
    }

    func testCountdownCancellationAndDeniedCallbackReleaseGPS() throws {
        for denied in [false, true] {
            let manager = TestManager()
            let source = live(manager)
            try source.prepareForCountdown()
            if denied {
                source.locationManager(manager, didFailWithError: CLError(.denied))
                XCTAssertEqual(source.access, .denied)
                XCTAssertThrowsError(try source.start())
            }
            source.stop()
            XCTAssertFalse(source.canContinueCountdownInBackground)
            XCTAssertFalse(manager.showsBackgroundLocationIndicator)
            XCTAssertFalse(manager.allowsBackgroundLocationUpdates)
            XCTAssertEqual(manager.stops, 1)
        }
    }

    func testCancellationAndStopResolvePendingRequests() async {
        let manager = TestManager()
        manager.status = .notDetermined
        let source = live(manager)
        let pending = Task { await source.requestAccess() }
        for _ in 0..<100 where manager.prompts == 0 { await Task.yield() }
        pending.cancel()
        let cancelled = await pending.value
        XCTAssertEqual(cancelled, .unavailable)
        let another = Task { await source.requestAccess() }
        for _ in 0..<100 where manager.prompts < 2 { await Task.yield() }
        guard manager.prompts == 2 else {
            another.cancel()
            XCTFail("Second request did not start")
            return
        }
        source.stop()
        let stopped = await another.value
        XCTAssertEqual(stopped, .unavailable)
        XCTAssertEqual(manager.starts, 0)
    }

    func testDelegateMappingTransientErrorAndLateCallbacksAfterRestart() async throws {
        let old = TestManager()
        let current = TestManager()
        let source = live(old, next: current)
        let first = try source.start()
        source.stop()
        let second = try source.start()
        let fix = CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: 47, longitude: 11), altitude: 1830,
            horizontalAccuracy: 2, verticalAccuracy: 1, course: 0, courseAccuracy: 2, speed: 9,
            speedAccuracy: 0.75, timestamp: SkiFixtures.t0)
        source.locationManager(old, didUpdateLocations: [fix])
        source.locationManager(old, didFailWithError: CLError(.denied))
        source.locationManager(current, didFailWithError: CLError(.locationUnknown))
        let cached = CLLocation(
            coordinate: fix.coordinate, altitude: 1830, horizontalAccuracy: 2, verticalAccuracy: 1,
            timestamp: SkiFixtures.t0.addingTimeInterval(-1))
        source.locationManager(current, didUpdateLocations: [cached, fix])
        await Task.yield()
        XCTAssertEqual(current.stops, 0)
        source.stop()
        source.locationManager(current, didUpdateLocations: [fix])
        var events: [SourceEvent] = []
        for await event in first { events.append(event) }
        XCTAssertEqual(events, [.access(.precise)])
        events.removeAll()
        for await event in second { events.append(event) }
        let expected = LocationSample(
            timestamp: SkiFixtures.t0, latitude: 47, longitude: 11, horizontalAccuracyM: 2,
            altitudeM: 1830, verticalAccuracyM: 1, speedMps: 9, speedAccuracyMps: 0.75)
        XCTAssertEqual(
            events,
            [
                .access(.precise), .unavailable(SkiFixtures.t0),
                .sample(expected, receivedAt: SkiFixtures.t0),
            ])
        XCTAssertEqual(old.stops, 1)
        XCTAssertEqual(current.stops, 1)
    }

    func testConsumerCancellationStopsSensor() async throws {
        let manager = TestManager()
        let source = live(manager)
        let stream = try source.start()
        let consumer = Task { for await _ in stream {} }
        consumer.cancel()
        await consumer.value
        for _ in 0..<100 where manager.stops == 0 { await Task.yield() }
        XCTAssertEqual(manager.stops, 1)
        XCTAssertFalse(manager.allowsBackgroundLocationUpdates)
        source.stop()
    }
}

@MainActor extension TrackingTests {
    func testBackgroundCardRequiresPermissionAndFreshDeliveryDuringWarmup() async throws {
        for fresh in [false, true] {
            let manager = TestManager()
            let source = live(manager, foreground: false)
            manager.status = .notDetermined
            XCTAssertThrowsError(try source.prepareForCountdown(fromActivity: true))
            XCTAssertEqual(manager.starts, 0)
            XCTAssertEqual(manager.prompts, 0)
            manager.status = .authorizedWhenInUse
            try source.prepareForCountdown(fromActivity: true)
            XCTAssertEqual(manager.starts, 1)
            let fix = CLLocation(coordinate: .init(latitude: 47, longitude: 11), altitude: 1800,
                                 horizontalAccuracy: 2, verticalAccuracy: 2,
                                 timestamp: SkiFixtures.t0.addingTimeInterval(fresh ? 1 : -1))
            source.locationManager(manager, didUpdateLocations: [fix])
            if fresh {
                let stream = try source.start()
                source.stop()
                var events: [SourceEvent] = []
                for await event in stream { events.append(event) }
                XCTAssertEqual(events, [.access(.precise)])
            } else {
                XCTAssertThrowsError(try source.start()) {
                    XCTAssertEqual($0 as? RecordingIssue, .startInterrupted)
                }
                source.stop()
            }
            XCTAssertEqual(manager.stops, 1)
            XCTAssertFalse(manager.allowsBackgroundLocationUpdates)
        }
    }
}
