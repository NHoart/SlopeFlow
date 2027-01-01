import CoreLocation
import UIKit

@MainActor final class CoreLocationSource: NSObject, LocationSource {
    private let makeManager: @MainActor () -> CLLocationManager
    private let isForeground: @MainActor () -> Bool
    private let now: @Sendable () -> Date
    private let hasUsageDescription: Bool
    private let supportsBackground: Bool
    private var manager: CLLocationManager
    private var requests: [UUID: CheckedContinuation<Access, Never>] = [:]

    private struct Run {
        let id: UUID
        let startedAt: Date
        let output: AsyncStream<SourceEvent>.Continuation
        var lastAccess: Access
    }
    private var run: Run?
    private var warmingUp = false
    private var warmupFailure: Access?
    private var awaitingBackgroundFixSince: Date?

    init(
        makeManager: @escaping @MainActor () -> CLLocationManager = { CLLocationManager() },
        isForeground: @escaping @MainActor () -> Bool = {
            UIApplication.shared.applicationState != .background
        },
        now: @escaping @Sendable () -> Date = Date.init,
        info: [String: Any] = Bundle.main.infoDictionary ?? [:]
    ) {
        self.makeManager = makeManager
        self.manager = makeManager()
        self.isForeground = isForeground
        self.now = now
        let usage = info["NSLocationWhenInUseUsageDescription"] as? String
        hasUsageDescription = usage?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        supportsBackground = (info["UIBackgroundModes"] as? [String])?.contains("location") == true
        super.init()
        manager.delegate = self
    }

    var access: Access {
        if let warmupFailure { return warmupFailure }
        return switch manager.authorizationStatus {
        case .notDetermined: .undetermined
        case .restricted: .restricted
        // Core Location also reports globally disabled services as denied.
        case .denied: .denied
        case .authorizedWhenInUse, .authorizedAlways:
            manager.accuracyAuthorization == .fullAccuracy ? .precise : .reduced
        @unknown default: .unavailable
        }
    }

    func requestAccess() async -> Access {
        guard access == .undetermined else { return access }
        guard hasUsageDescription, isForeground(), !Task.isCancelled else { return .unavailable }

        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                requests[id] = continuation
                if requests.count == 1 { manager.requestWhenInUseAuthorization() }
            }
        } onCancel: { [weak self] in
            Task { @MainActor in
                self?.requests.removeValue(forKey: id)?.resume(returning: .unavailable)
            }
        }
    }

    private func resolveRequests(_ value: Access) {
        let pending = requests.values
        requests.removeAll()
        for request in pending { request.resume(returning: value) }
    }

    private func checkStart(fromActivity: Bool = false) throws {
        guard run == nil else { throw RecordingIssue.invalidState }
        guard hasUsageDescription else { throw RecordingIssue.unavailable }
        guard isForeground() || canContinueCountdownInBackground || (fromActivity && supportsBackground)
        else { throw RecordingIssue.startInterrupted }
        let status = access
        guard status == .precise || status == .reduced else {
            throw status == .unavailable ? RecordingIssue.unavailable : RecordingIssue.permission
        }
    }

    var canContinueCountdownInBackground: Bool {
        warmingUp && supportsBackground && manager.allowsBackgroundLocationUpdates && warmupFailure == nil
    }

    // A validated, authenticated Live Activity can keep the app in use.
    // Require evidence of fresh delivery for a background-only start before
    // confirming it. Never retain or forward locations from the countdown.
    func prepareForCountdown(fromActivity: Bool = false) throws {
        guard !warmingUp else { throw RecordingIssue.invalidState }
        try checkStart(fromActivity: fromActivity)
        if fromActivity && !isForeground() { awaitingBackgroundFixSince = now() }
        warmingUp = true
        startUpdates()
    }

    func validateCountdown() throws {
        guard awaitingBackgroundFixSince == nil else { throw RecordingIssue.startInterrupted }
    }

    func start() throws -> AsyncStream<SourceEvent> {
        try checkStart()
        try validateCountdown()
        let status = access

        let id = UUID()
        let pair = AsyncStream<SourceEvent>.makeStream()
        pair.continuation.onTermination = { [weak self] _ in
            Task { @MainActor in
                guard let self, self.run?.id == id else { return }
                self.stop()
            }
        }
        run = Run(id: id, startedAt: now(), output: pair.continuation, lastAccess: status)
        pair.continuation.yield(.access(status))
        if !warmingUp { startUpdates() }
        warmingUp = false
        return pair.stream
    }

    private func startUpdates() {
        manager.activityType = .fitness
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = kCLDistanceFilterNone
        manager.pausesLocationUpdatesAutomatically = false
        // Setting allowsBackgroundLocationUpdates without the plist mode is fatal.
        if supportsBackground {
            manager.showsBackgroundLocationIndicator = true
            manager.allowsBackgroundLocationUpdates = true
        }
        manager.startUpdatingLocation()
    }

    func stop() {
        resolveRequests(.unavailable)
        guard run != nil || warmingUp else { return }
        endRun()
        // A queued callback from this manager can never belong to the next run.
        manager = makeManager()
        manager.delegate = self
    }

    private func endRun() {
        guard run != nil || warmingUp else { return }
        let active = run
        run = nil
        warmingUp = false
        warmupFailure = nil
        awaitingBackgroundFixSince = nil
        manager.delegate = nil
        manager.stopUpdatingLocation()
        if supportsBackground {
            manager.allowsBackgroundLocationUpdates = false
            manager.showsBackgroundLocationIndicator = false
        }
        active?.output.finish()
    }

    private func updateAccess(_ value: Access) {
        if value != .undetermined { resolveRequests(value) }
        if warmingUp, value != .precise, value != .reduced { warmupFailure = value }
        guard let active = run, value != active.lastAccess else { return }
        run?.lastAccess = value
        active.output.yield(.access(value))
        if value != .precise && value != .reduced { stop() }
    }

    isolated deinit {
        endRun()
    }
}

// CLLocationManager delivers delegate calls on the run loop where it was created (main).
extension CoreLocationSource: @preconcurrency CLLocationManagerDelegate {
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard manager === self.manager else { return }
        updateAccess(access)
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard manager === self.manager else { return }
        if let since = awaitingBackgroundFixSince, locations.contains(where: {
            $0.timestamp >= since && $0.horizontalAccuracy >= 0 && CLLocationCoordinate2DIsValid($0.coordinate)
        }) { awaitingBackgroundFixSince = nil }
        guard run != nil else { return }
        updateAccess(access)
        guard let run else { return }
        let receivedAt = now()
        // Core Location can deliver cached fixes even on a newly created manager.
        for fix in locations where fix.timestamp >= run.startedAt {
            let sample = LocationSample(
                timestamp: fix.timestamp, latitude: fix.coordinate.latitude,
                longitude: fix.coordinate.longitude,
                horizontalAccuracyM: fix.horizontalAccuracy, altitudeM: fix.altitude,
                verticalAccuracyM: fix.verticalAccuracy, speedMps: fix.speed,
                speedAccuracyMps: fix.speedAccuracy)
            run.output.yield(.sample(sample, receivedAt: receivedAt))
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard manager === self.manager else { return }
        if (error as? CLError)?.code == .denied {
            updateAccess(access == .restricted ? .restricted : .denied)
        } else {
            // A transient failure is not a permission revocation. Keep waiting for a fix.
            run?.output.yield(.unavailable(now()))
        }
    }
}
