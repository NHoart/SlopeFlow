import Foundation

/// A one-shot, local comparison after stopping. Only the independent catalog
/// references participate, so prior guesses cannot gradually move a piste.
enum PisteRecognition {
    private typealias Point = PisteProfilePath.Position

    static func match(_ ride: SkiSession, among pistes: [Piste]) -> UUID? {
        guard ride.pisteID == nil, !pistes.isEmpty, let end = ride.endedAt,
            let first = ride.points.first, let last = ride.points.last,
            (0...5).contains(first.timestamp.timeIntervalSince(ride.startedAt)),
            (0...5).contains(end.timeIntervalSince(last.timestamp)),
            ride.gaps.isEmpty, ride.points.allSatisfy({ (0...8).contains($0.horizontalAccuracyM) }),
            zip(ride.points, ride.points.dropFirst()).allSatisfy({ $1.timestamp.timeIntervalSince($0.timestamp) <= 3 })
        else { return nil }

        let analysis = SkiAnalyzer().analyze(ride)
        let totalDistance = ride.points.reduce(0) { $0 + $1.distanceDeltaM }
        guard !analysis.segments.contains(where: { $0.effective == .lift }),
            let trace = try? PisteProfile.extract(ride, analysis: analysis),
            trace.points.count >= 16, trace.distanceM >= 150,
            totalDistance - trace.distanceM <= min(20, trace.distanceM * 0.06)
        else { return nil }

        let origin = Piste.Coordinate(latitude: first.latitude, longitude: first.longitude)
        func project(_ coordinate: Piste.Coordinate) -> Point {
            PisteProfilePath.position(coordinate, from: origin)
        }
        // The classifier's 15 s windows can leave the first interval
        // unlabelled at a 2 s cadence. Check both ends of the full GPS line
        // against the reference instead of silently trimming that interval.
        let path = PisteProfilePath(ride.points.map { project(.init(latitude: $0.latitude, longitude: $0.longitude)) })
        guard path.hasEnoughMovement, (0.9...1.15).contains(path.length / totalDistance) else { return nil }
        let steps = Int(ceil(path.length / 5))
        let samples = path.samples(steps: steps)
        let corridor = Corridor(samples)

        var match: UUID?
        for piste in pistes {
            guard Piste.isUsableRoute(piste.referenceRoute) else { return nil }
            for leg in piste.referenceRoute {
                let points = leg.map(project)
                let reference = PisteProfilePath(points)
                if piste.referenceRoute.count == 1, points.count >= 16, reference.hasEnoughMovement,
                    (0.92...1.08).contains(reference.length / path.length),
                    agrees(samples, reference.samples(steps: steps)) {
                    guard match == nil else { return nil }
                    match = piste.id
                } else if corridor.overlaps(points, length: min(path.length, reference.length)) {
                    // Even a *non-winning* branch or shorter shared descent can
                    // make the result ambiguous. Never connect reference legs.
                    return nil
                }
            }
        }
        return match
    }

    /// Compare equal fractions of both complete paths in recorded order. Use
    /// ~20 m chords for direction and systematic cross-track displacement.
    private static func agrees(_ ride: [Point], _ reference: [Point]) -> Bool {
        var total = 0.0, lateral = 0.0
        for i in ride.indices {
            let offset = ride[i] - reference[i]
            let distance = hypot(offset.x, offset.y)
            guard distance <= 14 else { return false }
            total += distance

            let a = max(0, i - 2), b = min(ride.count - 1, i + 2)
            let u = ride[b] - ride[a], v = reference[b] - reference[a]
            let x = hypot(u.x, u.y), y = hypot(v.x, v.y)
            guard x >= 5, y >= 5, u.x * v.x + u.y * v.y >= 0.7 * x * y else { return false }
            lateral += (v.x * offset.y - v.y * offset.x) / y
        }
        return total <= 6 * Double(ride.count) && abs(lateral) <= 4 * Double(ride.count)
    }

    /// Index the ride once. Count nearby reference metres, independent of
    /// direction or recording frequency. A single crossing is not a shared run.
    private struct Corridor {
        private let tiles: [SIMD2<Int>: [Point]]

        private static func tile(_ point: Point) -> SIMD2<Int> {
            SIMD2(Int(floor(point.x / 16)), Int(floor(point.y / 16)))
        }

        init(_ samples: [Point]) {
            tiles = Dictionary(grouping: samples, by: Self.tile)
        }

        private func contains(_ point: Point) -> Bool {
            let tile = Self.tile(point)
            for x in -1...1 {
                for y in -1...1 {
                    if let nearby = tiles[tile &+ SIMD2(x, y)],
                        nearby.contains(where: { hypot($0.x - point.x, $0.y - point.y) <= 16 }) {
                        return true
                    }
                }
            }
            return false
        }

        func overlaps(_ points: [Point], length: Double) -> Bool {
            let limit = min(120, max(60, length * 0.35))
            var shared = 0.0
            for (a, b) in zip(points, points.dropFirst()) {
                let distance = hypot(b.x - a.x, b.y - a.y)
                guard distance > 0, distance <= 50 else { continue }
                let steps = Int(ceil(distance / 5))
                for i in 0..<steps {
                    let midpoint = a + (b - a) * ((Double(i) + 0.5) / Double(steps))
                    if contains(midpoint) { shared += distance / Double(steps) }
                    if shared >= limit { return true }
                }
            }
            return false
        }
    }
}
