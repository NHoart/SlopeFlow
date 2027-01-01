import CoreMotion
import Foundation

@MainActor final class CoreMotionSource: TurnMotionSource {
    private let manager = CMMotionManager()
    private var window = MotionWindow()
    private var run: UUID?

    private var permitted: Bool {
        if #available(iOS 27.2, *) {
            switch CMMotionManager.authorizationStatus {
            case .authorized, .notDetermined: return true
            default: return false
            }
        }
        // Earlier systems report unavailability through the stream.
        return true
    }

    func start() {
        guard run == nil, manager.isDeviceMotionAvailable, permitted,
            let usage = Bundle.main.object(forInfoDictionaryKey: "NSMotionUsageDescription") as? String,
            !usage.isEmpty else { return }
        let id = UUID()
        run = id
        manager.deviceMotionUpdateInterval = 0.1
        manager.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: .main) { [weak self] motion, error in
            guard let motion, error == nil else {
                Task { @MainActor in
                    if self?.run == id { self?.stop() }
                }
                return
            }
            // Convert the age of this measurement, not delivery time, into the
            // GPS clock. Drop stale callbacks after suspension or clock changes.
            let age = ProcessInfo.processInfo.systemUptime - motion.timestamp
            guard (0...1).contains(age) else { return }
            let g = motion.gravity, r = motion.rotationRate, a = motion.userAcceleration
            let sample = MotionReading(
                time: Date().addingTimeInterval(-age), gravity: .init(g.x, g.y, g.z),
                rotation: .init(r.x, r.y, r.z), acceleration: .init(a.x, a.y, a.z))
            MainActor.assumeIsolated {
                guard let self, self.run == id else { return }
                self.window.append(sample)
            }
        }
    }

    func yaw(from previous: TrackPoint, to point: TrackPoint) -> Int? {
        guard run != nil else { return nil }
        guard permitted else {
            stop()
            return nil
        }
        return window.yaw(from: previous, to: point)
    }

    func stop() {
        run = nil
        manager.stopDeviceMotionUpdates()
        window = MotionWindow()
    }

    isolated deinit { stop() }
}
