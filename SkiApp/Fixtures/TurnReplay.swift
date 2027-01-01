#if DEBUG
    import Foundation

    /// A shallow sinusoidal descent. Derive GPS and independent 10 Hz sensor
    /// timestamps from the same path, then run them through the production filters.
    @MainActor final class TurnReplay: TurnMotionSource {
        private let frequency = Double.pi / 10
        private let amplitude: Double
        private let poorFix: Int?
        private var window = MotionWindow()
        private(set) var starts = 0
        private(set) var stops = 0

        init(amplitude: Double = 9, poorFix: Int? = nil) {
            self.amplitude = amplitude
            self.poorFix = poorFix
        }

        var events: [SourceEvent] {
            (0...60).map { second in
                let t = Double(second)
                let date = SkiFixtures.t0.addingTimeInterval(t)
                let east = amplitude * sin(frequency * t)
                let sample = LocationSample(
                    timestamp: date, latitude: 47 + 8 * t / 111_195,
                    longitude: 11 + east / (111_195 * cos(47 * .pi / 180)),
                    horizontalAccuracyM: second == poorFix ? 12 : 2, altitudeM: 1800 - t, verticalAccuracyM: 1,
                    speedMps: hypot(8, amplitude * frequency * cos(frequency * t)), speedAccuracyMps: 0.5)
                return .sample(sample, receivedAt: date.addingTimeInterval(0.2))
            }
        }

        func start() { starts += 1 }

        func stop() {
            stops += 1
            window = MotionWindow()
        }

        func yaw(from previous: TrackPoint, to point: TrackPoint) -> Int? {
            guard starts > stops else { return nil }
            let t0 = previous.timestamp.timeIntervalSince(SkiFixtures.t0)
            for i in 0..<10 {
                let t = t0 + (Double(i) + 0.5) / 10
                let eastSpeed = amplitude * frequency * cos(frequency * t)
                let eastAcceleration = -amplitude * frequency * frequency * sin(frequency * t)
                let yaw = -8 * eastAcceleration / (64 + eastSpeed * eastSpeed)
                window.append(MotionReading(
                    time: SkiFixtures.t0.addingTimeInterval(t), gravity: [0, 0, -1],
                    rotation: [0, 0, yaw], acceleration: [eastAcceleration / 9.81, 0, 0]))
            }
            return window.yaw(from: previous, to: point)
        }
    }
#endif
