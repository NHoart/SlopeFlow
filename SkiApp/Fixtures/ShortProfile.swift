#if DEBUG
import Foundation

extension SkiFixtures {
    // Synthetic local metre grid. Durations, length ranges and isolated
    // weak fixes mimic the field summary, not any recorded coordinates.
    static func shortProfile() -> (Piste, [SkiSession]) {
        let pisteID = UUID()

        func ride(_ index: Int, _ seconds: Int, _ amplitude: Double, _ drop: Double,
                  weak: Set<Int>, poor: Set<Int> = [], skip: Set<Int> = [], east: Double = 0) -> SkiSession {
            let start = t0.addingTimeInterval(Double(index * 600))
            var points: [TrackPoint] = []
            var gaps: [Gap] = []
            var edits: [SegmentOverride] = []
            var previous = SIMD2<Double>.zero
            var height = 1000.0
            func fix(_ t: Int, _ x: Double, _ y: Double, _ z: Double, accuracy: Double = 4.7, split: Bool = false) {
                let time = start.addingTimeInterval(Double(t))
                let reset = points.isEmpty || split
                let meters = reset ? 0 : hypot(x - previous.x, y - previous.y)
                let dt = points.last.map { time.timeIntervalSince($0.timestamp) } ?? 1
                points.append(TrackPoint(
                    id: UUID(), timestamp: time, latitude: y / 111_195, longitude: (east + x) / 111_195,
                    horizontalAccuracyM: accuracy, altitudeM: z, verticalAccuracyM: 2,
                    speedMps: meters / dt, speedAccuracyMps: 0.4, distanceDeltaM: meters,
                    altitudeDeltaM: reset ? nil : z - height, startsLeg: reset))
                previous = SIMD2(x, y)
                height = z
            }
            func section(from i: Int, _ kind: SegmentKind) {
                edits.append(.init(startPointID: points[i].id, endPointID: points.last!.id, kind: kind))
            }
            func descent(_ from: Int, _ duration: Int, _ width: Double, _ loss: Double) {
                let top = height
                let first = max(0, points.count - 1)
                for t in (from == 0 ? 0 : 1)...duration where !skip.contains(t) {
                    let f = Double(t) / Double(duration)
                    let x = t == duration ? 0 : width * sin((index == 0 ? 10 : 8) * .pi * f)
                    let accuracy = poor.contains(t) ? 23.0 : weak.contains(t) ? 15.0 : 4.7
                    fix(from + t, x, 180 * f, top - loss * f, accuracy: accuracy)
                }
                // Pin effective boundaries for the cases with an exit or
                // a lift. The other six use automatic classification.
                if [4, 5, 8].contains(index) { section(from: first, .descent) }
            }
            descent(0, seconds, amplitude, drop)
            let bottom = points.count - 1
            if index == 4 {
                for t in 1...95 { fix(seconds + t, 0, 180, height) }
                let boundary = points.last!.timestamp
                gaps.append(Gap(from: boundary, to: boundary.addingTimeInterval(21), reason: .signalLost))
                for t in 116...162 { fix(seconds + t, 0, 180, height, split: t == 116) }
                let later = points.last!.timestamp
                gaps.append(Gap(from: later, to: later.addingTimeInterval(12), reason: .signalLost))
                for t in 174...280 { fix(seconds + t, 0, 180, height, split: t == 174) }
            } else if index == 5 || index == 8 {
                if index == 8 {
                    for t in 1...166 {
                        let f = Double(t) / 166
                        fix(seconds + t, 0, 180 * (1 - f), 1000 - drop + 32 * f)
                    }
                    section(from: bottom, .lift)
                    descent(seconds + 166, 25, 8.6, 27.4)
                } else {
                    for t in 1...155 {
                        let f = Double(t) / 155
                        fix(seconds + t, 0, 180 - 105 * f, 1000 - drop + 17 * f)
                    }
                    section(from: bottom, .unknown)
                    let pause = points.count - 1
                    for t in 156...174 { fix(seconds + t, 0, 75, height) }
                    section(from: pause, .pause)
                    let resume = points.count - 1
                    for t in 1...51 {
                        let f = Double(t) / 51
                        fix(seconds + 174 + t, 0, 75 * (1 - f), 1000 - drop + 17 + 20 * f)
                    }
                    section(from: resume, .unknown)
                }
            }
            return SkiSession(id: UUID(), startedAt: start, endedAt: points.last!.timestamp,
                              timeZoneID: "UTC", points: points, gaps: gaps, overrides: edits, pisteID: pisteID)
        }

        let rides = [
            ride(0, 29, 12.2, 32.1, weak: [9, 10], poor: [11]),
            ride(1, 27, 10.3, 27.9, weak: [6, 10, 11], poor: [5, 12], skip: [17, 18, 19, 20, 21, 22, 24]),
            ride(2, 27, 7.4, 31.1, weak: [5, 11], poor: [12], skip: [17, 18, 19, 20, 21, 22]),
            ride(3, 32, 11.5, 26.5, weak: [2, 6, 8, 10, 12, 21, 30], poor: [4, 14],
                 skip: [17, 18, 19, 25, 26, 27]),
            ride(4, 28, 10.1, 24.7, weak: [2, 4, 6, 8, 10, 12, 23], poor: [14], skip: [17, 18, 19], east: 13),
            ride(5, 25, 11, 35.2, weak: [2, 3, 6, 7, 9, 11, 12], poor: [14], skip: [17, 18, 19, 22, 23]),
            ride(6, 28, 11.4, 31, weak: [2, 3, 16], east: 7),
            ride(7, 26, 10.2, 26.8, weak: [8, 9, 10], east: 3),
            ride(8, 33, 11, 26.5, weak: [7, 8], east: 6),
        ]
        let reference = rides[0].points.map { Piste.Coordinate(latitude: $0.latitude, longitude: $0.longitude) }
        return (Piste(id: pisteID, name: "Kurz", referenceRoute: [reference]), rides)
    }
}
#endif
