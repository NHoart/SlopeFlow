import Foundation

/// Local metres in a common frame. Sampling by arc length makes the comparison
/// independent of timestamps. Interpolation is used only for matching.
struct PisteProfilePath {
    typealias Position = SIMD2<Double>
    private let positions: [Position]
    private let breaks: IndexSet
    private let distances: [Double]
    var length: Double { distances.last ?? 0 }

    private static let metersPerDegree = 111_195.0

    /// Inverse of the profile projection, including the same reference latitude.
    static func coordinate(_ position: Position, from origin: Piste.Coordinate) -> Piste.Coordinate {
        let east = position.x / (metersPerDegree * cos(origin.latitude * .pi / 180))
        return .init(latitude: origin.latitude + position.y / metersPerDegree,
                     longitude: (origin.longitude + east).remainder(dividingBy: 360))
    }

    static func position(_ coordinate: Piste.Coordinate, from origin: Piste.Coordinate) -> Position {
        let east = (coordinate.longitude - origin.longitude).remainder(dividingBy: 360)
        return Position(east * cos(origin.latitude * .pi / 180), coordinate.latitude - origin.latitude) * metersPerDegree
    }

    private static func distance(_ a: Position, _ b: Position) -> Double {
        hypot(a.x - b.x, a.y - b.y)
    }

    init(_ positions: [Position], breaks: IndexSet = []) {
        self.breaks = breaks
        self.positions = positions
        var distances = [0.0]
        for (a, b) in zip(positions, positions.dropFirst()) {
            distances.append(distances.last! + Self.distance(a, b))
        }
        self.distances = distances
    }

    // A discarded fix must not force a detour in the comparison or
    // manufacture stations on the chord between its neighbours.
    init(trace: PisteProfile.Trace, from origin: Piste.Coordinate) {
        var line: [Position] = []
        var breaks = IndexSet()
        for (i, fix) in trace.points.enumerated() {
            if trace.evidence?.breaks.contains(i) == true { breaks.insert(line.count) }
            guard fix.horizontalAccuracyM <= 20 else { continue }
            line.append(Self.position(.init(latitude: fix.latitude, longitude: fix.longitude), from: origin))
        }
        self.init(line, breaks: breaks)
    }

    var hasEnoughMovement: Bool { hasEnoughMovement(maxStep: 50) }

    func hasEnoughMovement(maxStep: Double) -> Bool {
        guard let start = positions.first, let end = positions.last else { return false }
        return Self.distance(start, end) >= 60
            && zip(positions, positions.dropFirst()).allSatisfy { Self.distance($0, $1) <= maxStep }
    }

    private func sample(at fraction: Double, cursor: inout Int) -> Position {
        let target = fraction * length
        while cursor + 1 < distances.count && distances[cursor + 1] <= target { cursor += 1 }
        guard cursor + 1 < distances.count else { return positions[cursor] }
        let weight = (target - distances[cursor]) / (distances[cursor + 1] - distances[cursor])
        return positions[cursor] + (positions[cursor + 1] - positions[cursor]) * weight
    }

    func samples(steps: Int) -> [Position] {
        guard steps > 0, length > 0 else { return [] }
        var cursor = 0
        return (0...steps).map { sample(at: Double($0) / Double(steps), cursor: &cursor) }
    }

    // Profile-only corridor. Densify measured edges, never an interruption.
    // The automatic recognizer continues to use its own strict comparison.
    private var stations: [Position] {
        var result = [positions[0]]
        for i in positions.indices.dropFirst() {
            let a = positions[i - 1], b = positions[i]
            let step = Self.distance(a, b)
            if !breaks.contains(i), step > 5 {
                let count = Int(ceil(step / 5))
                for j in 1..<count { result.append(a + (b - a) * (Double(j) / Double(count))) }
            }
            if Self.distance(result.last!, b) >= 1 || i == positions.count - 1 { result.append(b) }
        }
        return result
    }

    func matches(_ other: Self, closeToSource: Bool = false) -> Bool {
        let shorter = min(length, other.length)
        guard shorter > 0, max(length, other.length) <= 1.65 * shorter else { return false }
        let tolerance = closeToSource ? 15 : min(30, max(20, 0.08 * shorter))
        guard Self.distance(positions[0], other.positions[0]) <= tolerance,
              Self.distance(positions.last!, other.positions.last!) <= tolerance
        else { return false }
        let left = stations, right = other.stations
        let meanLimit = closeToSource ? 14.0 : 20.0
        return Self.follows(left, along: right, meanLimit: meanLimit)
            && Self.follows(right, along: left, meanLimit: meanLimit)
    }

    // A fragment has no known start or finish on the full piste. Require
    // each observed part to follow the same reference in forward order.
    func followsPart(of reference: Self, cursor: inout Int) -> Bool {
        guard let start = positions.first, let end = positions.last else { return false }
        let guide = reference.positions
        func nearest(_ point: Position) -> Int? {
            guide.indices.dropFirst(cursor).min {
                Self.distance(guide[$0], point) < Self.distance(guide[$1], point)
            }
        }
        guard let a = nearest(start), let b = nearest(end), a < b,
              matches(Self(Array(guide[a...b])), closeToSource: true) else { return false }
        cursor = b
        return true
    }

    // An ordered match in both directions prevents skipping an entire
    // branch or walking backwards along the same corridor. Allow sideways
    // turns to revisit nearby stations, but never rewind the cursor.
    private static func follows(_ line: [Position], along guide: [Position], meanLimit: Double) -> Bool {
        func tile(_ p: Position) -> SIMD2<Int> {
            .init(Int(floor(p.x / 35)), Int(floor(p.y / 35)))
        }
        let tiles = Dictionary(grouping: guide.indices) { tile(guide[$0]) }
        var cursor = 0
        var total = 0.0
        for point in line {
            let key = tile(point)
            var nearest = Double.infinity
            var forward: [(index: Int, offset: Double)] = []
            for x in -1...1 {
                for y in -1...1 {
                    guard let indices = tiles[key &+ SIMD2(x, y)] else { continue }
                    for i in indices {
                        let offset = distance(point, guide[i])
                        nearest = min(nearest, offset)
                        if i >= cursor && offset <= 35 { forward.append((i, offset)) }
                    }
                }
            }
            guard let next = forward.lazy.filter({ $0.offset <= nearest + 12 }).map(\.index).min()
            else { return false }
            cursor = next
            total += nearest
        }
        return total <= meanLimit * Double(line.count)
    }

    /// The catalog has no source ID, directions of travel by altitude or
    /// timestamps. Without the original analysis only accept a dominant span
    /// touching an outer boundary, and keep uncertain boundaries provisional.
    func matchingSpan(in reference: Self) -> Self? {
        guard let start = positions.first, let end = positions.last else { return nil }
        func nearest(_ point: Position) -> Int? {
            reference.positions.indices.min {
                Self.distance(reference.positions[$0], point) < Self.distance(reference.positions[$1], point)
            }
        }
        guard let first = nearest(start), let last = nearest(end), first < last,
            reference.distances[first] <= 20 || reference.length - reference.distances[last] <= 20,
            reference.distances[last] - reference.distances[first] >= 0.7 * reference.length
        else { return nil }
        let span = Self(Array(reference.positions[first...last]))
        return matches(span) ? span : nil
    }
}
