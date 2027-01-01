import Foundation
import simd

/// A read-only surface in local east/north metres. Only profile traces choose
/// the guide. The catalog reference is never another observation.
struct PisteGeometry: Equatable, Sendable {
    typealias Point = SIMD2<Double>

    struct Track: Equatable, Sendable {
        let id: PisteProfile.Trace.ID
        let points: [Point]
    }

    struct Hit: Equatable, Sendable {
        let distance: Double
        let edge: Int
        let leg: Int
        let offset: Double
        let height: Double?
        let heightLeg: Int
        let isolatedMissingHeight: Int?

        func follows(_ previous: Hit) -> Bool {
            leg == previous.leg && distance > previous.distance && distance - previous.distance <= 18
        }

        func followsHeight(_ previous: Hit) -> Bool {
            height != nil && previous.height != nil && heightLeg == previous.heightLeg && follows(previous)
        }
    }

    struct Section: Equatable, Sendable {
        let index: Int
        let left, right: Point
        let hits: [Int: Hit]
        let padding: Point
        let allowsTaper: Bool
        var center: Point { (left + right) / 2 }

        func continuesHeight(from previous: Section) -> Bool {
            hits.contains { run, hit in previous.hits[run].map(hit.followsHeight) == true }
        }
    }

    struct Band: Equatable, Sendable {
        let sections: [Section]
        let spans: [PisteRim.Span]

        init(sections: [Section]) {
            self.sections = sections
            spans = PisteRim.spans(sections)
        }

        var outline: [Point] {
            let rows = spans.indices.flatMap { i in
                spans[i].capped(fromStart: i, toEnd: spans.count - i - 1).dropFirst(i == 0 ? 0 : 1)
            }
            return rows.map(\.left) + rows.reversed().map(\.right)
        }
    }

    let tracks: [Track]
    let bands: [Band]
    let steps: Int
    private(set) var profilePathCount = 0
    private(set) var supplemented = false

    init(_ profile: PisteProfile) {
        guard let start = profile.traces.first?.points.first else {
            tracks = []
            bands = []
            steps = 0
            return
        }
        let origin = Piste.Coordinate(latitude: start.latitude, longitude: start.longitude)
        var seen = Set<PisteProfile.Trace.ID>()
        let paths = profile.traces.compactMap { trace -> Path? in
            guard seen.insert(trace.id).inserted else { return nil }
            return Path(trace, origin: origin)
        }
        // The profile already compares ordered paths. Also guard against a
        // reversed or remote trace in a directly constructed snapshot.
        let aligned = paths.filter { path in
            guard let first = paths.first else { return false }
            return simd_distance(first.points[0], path.points[0]) <= 35
                && simd_distance(first.points.last!, path.points.last!) <= 35
        }
        var lines = aligned.flatMap(\.tracks)
        profilePathCount = aligned.count
        // Prefer a continuous, less winding guide. Its arc length only places
        // the cuts. Widths and elevations come from local intersections.
        guard let guide = aligned.min(by: { $0.cost < $1.cost }) else {
            tracks = lines
            steps = 0
            bands = []
            return
        }
        let count = Int(ceil(guide.length / 4))
        steps = count
        let extras = profile.surfaceCandidates.compactMap { Path($0, origin: origin) }
        let originalCount = lines.count
        bands = Self.sweep(aligned, guide: guide, count: count, extras: extras, tracks: &lines)
        tracks = lines
        supplemented = lines.count > originalCount
    }
}

private extension PisteGeometry {
    struct Path {
        let points: [Point]
        let distances: [Double]
        let legs: [Int]
        let heights: [Double?]
        let heightLegs: [Int]
        let isolatedMissingHeights: IndexSet
        let tracks: [Track]
        let cost: Double
        var length: Double { distances.last! }
        // A 35 m half-section and half of a 50 m edge fit one tile.
        var tiles: [SIMD2<Int>: [Int]] = [:]

        static func tile(_ p: Point) -> SIMD2<Int> {
            .init(Int(floor(p.x / 61)), Int(floor(p.y / 61)))
        }

        init?(_ trace: PisteProfile.Trace, origin: Piste.Coordinate) {
            let fixes = trace.points
            guard fixes.count > 1 else { return nil }
            var xy: [Point] = []
            var d = [0.0], leg: [Int] = [], z: [Double?] = []
            var breaks = trace.evidence?.breaks ?? []
            var rejected = IndexSet()
            for (i, fix) in fixes.enumerated() {
                guard (-90...90).contains(fix.latitude), (-180...180).contains(fix.longitude) else { return nil }
                let p = PisteProfilePath.position(.init(latitude: fix.latitude, longitude: fix.longitude), from: origin)
                if !(0...(trace.isPartial ? 20.0 : 12.0)).contains(fix.horizontalAccuracyM) {
                    rejected.insert(i)
                }
                if let last = xy.last {
                    let dt = fix.timestamp.timeIntervalSince(fixes[i - 1].timestamp)
                    let step = simd_distance(last, p)
                    if fix.startsLeg || !(dt > 0 && dt <= 4) || step > 50.001 {
                        breaks.insert(i)
                    }
                    if step > 1, fix.distanceDeltaM == 0, (fix.speedMps ?? 1) < 0.8 { rejected.insert(i) }
                }
                xy.append(p)
                if fix.horizontalAccuracyM <= 12, let height = fix.altitudeM, (-500...9000).contains(height),
                   let accuracy = fix.verticalAccuracyM, (0...10).contains(accuracy) {
                    z.append(height)
                } else {
                    z.append(nil)
                }
            }
            // Discard isolated detours that immediately reverse. Split both
            // incident edges, even if the GPS reported good accuracy.
            for i in 1..<(xy.count - 1) where !breaks.contains(i) && !breaks.contains(i + 1) {
                let a = xy[i] - xy[i - 1], b = xy[i + 1] - xy[i]
                if min(simd_length(a), simd_length(b)) > 12,
                   simd_dot(a, b) < -0.65 * simd_length(a) * simd_length(b) {
                    rejected.insert(i)
                }
            }

            // Removed points have no vote, even in the guide's distance
            // budget. Reserve only the displacement between retained fixes.
            guard let first = xy.indices.first(where: { !rejected.contains($0) }) else { return nil }
            for i in rejected {
                xy[i] = i < first ? xy[first] : xy[i - 1]
            }
            var lines: [Track] = []
            var start = 0, missing = 0.0
            for i in xy.indices {
                if i > 0 {
                    let split = breaks.contains(i) || rejected.contains(i) || rejected.contains(i - 1)
                    if split {
                        if i - start > 1 { lines.append(Track(id: trace.id, points: Array(xy[start..<i]))) }
                        start = i
                    }
                    // Reserve progress for holes, never index a chord as a
                    // measured edge. A rejected spike must not distort progress.
                    let step = rejected.contains(i) ? 0 : simd_distance(xy[i - 1], xy[i])
                    let advance = split ? min(120, step) : step
                    d.append(d.last! + advance)
                    if split {
                        missing += advance + 4
                    } else if step > 1e-6 {
                        tiles[Self.tile((xy[i - 1] + xy[i]) / 2), default: []].append(i - 1)
                    }
                }
                leg.append(start)
            }
            if xy.count - start > 1 { lines.append(Track(id: trace.id, points: Array(xy[start...]))) }
            guard d.last! >= 15, !tiles.isEmpty else { return nil }
            tracks = lines
            cost = missing * 4 + d.last!
            points = xy
            distances = d
            legs = leg
            (heights, heightLegs) = Self.filteredHeights(z, distances: d, legs: leg)
            // Only a genuinely absent altitude may be estimated. A rejected
            // measurement, spike, weak horizontal fix or GPS break stays open.
            var eligible = IndexSet()
            for i in 1..<(fixes.count - 1) where fixes[i].altitudeM == nil {
                if fixes[i].horizontalAccuracyM <= 12, leg[i - 1] == leg[i + 1],
                   heightLegs[i - 1] >= 0, heightLegs[i + 1] >= 0,
                   d[i + 1] - d[i - 1] <= 16.001,
                   fixes[i + 1].timestamp.timeIntervalSince(fixes[i - 1].timestamp) <= 4 {
                    eligible.insert(i)
                }
            }
            isolatedMissingHeights = eligible
        }

        // Split before smoothing. Never let a median fill a missing fix or an
        // isolated spike. A sustained altitude reset invalidates that run's Z.
        static func filteredHeights(_ raw: [Double?], distances d: [Double], legs: [Int]) -> ([Double?], [Int]) {
            var z = raw
            var groups = Array(repeating: -1, count: raw.count)
            var start = 0
            var previousEnd: Int?
            while start < raw.count {
                guard raw[start] != nil else {
                    start += 1
                    continue
                }
                var end = start
                while end + 1 < raw.count, legs[end] == legs[end + 1], let a = raw[end], let b = raw[end + 1],
                      abs(a - b) <= 6 + (d[end + 1] - d[end]) {
                    end += 1
                }
                defer { start = end + 1 }
                guard end - start >= 3, d[end] - d[start] >= 15 else { continue }
                if let previousEnd, let a = raw[previousEnd], let b = raw[start],
                   abs(a - b) > 20 + d[start] - d[previousEnd] {
                    return (raw, Array(repeating: -1, count: raw.count))
                }
                previousEnd = end
                for j in start...end {
                    groups[j] = start
                    if j > start, j < end {
                        z[j] = [raw[j - 1]!, raw[j]!, raw[j + 1]!].sorted()[1]
                    }
                }
            }
            return (z, groups)
        }

        func sample(_ distance: Double) -> Point {
            if distance <= 0 { return points[0] }
            if distance >= length { return points.last! }
            var i = 0, j = points.count - 1
            while j > i + 1 {
                let mid = (i + j) / 2
                if distances[mid] < distance { i = mid } else { j = mid }
            }
            let t = (distance - distances[i]) / (distances[j] - distances[i])
            return points[i] + (points[j] - points[i]) * t
        }

        func hit(origin: Point, forward: Point, fraction: Double, returns: inout [Double], local: Bool = false) -> Hit? {
            let tile = Self.tile(origin)
            let normal = Point(-forward.y, forward.x)
            var found: Hit?
            for dx in -1...1 {
                for dy in -1...1 {
                    guard let indices = tiles[tile &+ SIMD2(dx, dy)] else { continue }
                    for i in indices {
                        let j = i + 1
                        let a = points[i] - origin, b = points[j] - origin
                        let u = simd_dot(a, forward), v = simd_dot(b, forward)
                        // A remote perpendicular crossing may lie entirely
                        // between cuts. Leave the intersection unmeshed.
                        let expected = fraction * length
                        if (distances[i] > expected + 38 || distances[j] < expected - 38),
                           min(u, v) < 6, max(u, v) > -6, abs(v - u) < 0.4 * (distances[j] - distances[i]) {
                            let lo = simd_dot(a, normal), hi = simd_dot(b, normal)
                            if min(lo, hi) <= 12, max(lo, hi) >= -12 { return nil }
                        }
                        guard min(u, v) <= 1e-6, max(u, v) >= -1e-6, abs(v - u) > 1e-6 else { continue }
                        let t = min(1, max(0, -u / (v - u)))
                        let offset = simd_dot(a + (b - a) * t, normal)
                        guard abs(offset) <= 35 else { continue }
                        let step = distances[j] - distances[i]
                        let distance = distances[i] + step * t
                        if v < u || (!local && abs(distance - fraction * length) > max(38, length * 0.12)) {
                            returns.append(offset)
                            continue
                        }
                        guard v - u > (local ? 0.5 : 0.25) * step else { continue }
                        if let found, abs(found.distance - distance) > 1e-5 { return nil }
                        var height: Double?
                        let k = t < 1e-6 ? i : j
                        if heightLegs[k] >= 0 {
                            if t < 1e-6 || t > 1 - 1e-6 {
                                height = heights[k]
                            } else if heightLegs[i] == heightLegs[j], let a = heights[i], let b = heights[j] {
                                height = a + (b - a) * t
                            }
                        }
                        let absent = isolatedMissingHeights.contains(i) ? i : isolatedMissingHeights.contains(j) ? j : nil
                        found = Hit(distance: distance, edge: i, leg: legs[i], offset: offset,
                                    height: height, heightLeg: heightLegs[k],
                                    isolatedMissingHeight: height == nil ? absent : nil)
                    }
                }
            }
            return found
        }
    }
}

private extension PisteGeometry {
    static func sweep(_ paths: [Path], guide: Path, count: Int, extras: [Path], tracks: inout [Track]) -> [Band] {
        let samples = (0...count).map { guide.sample(guide.length * Double($0) / Double(count)) }
        // Average over up to 48 m to keep individual ski turns from steering
        // the normals. These positions are only search origins, never vertices.
        let axis = samples.indices.map { i in
            let radius = min(6, i, count - i)
            return samples[(i - radius)...(i + radius)].reduce(Point.zero, +) / Double(2 * radius + 1)
        }
        var cuts = [Section?](repeating: nil, count: axis.count)
        var directions = [Point?](repeating: nil, count: axis.count)
        for i in axis.indices {
            let before = axis[i] - axis[max(0, i - 6)]
            let after = axis[min(count, i + 6)] - axis[i]
            let direction = before + after
            guard simd_length(direction) >= 5, simd_dot(before, after) >= 0 else { continue }
            var forward = simd_normalize(direction)
            if i == 0 || i == count {
                // A slightly oblique terminal cut can miss half of a row of
                // aligned starts/finishes. Use their actual common baseline
                // only when the endpoints agree transversely.
                let points = paths.map { i == 0 ? $0.points[0] : $0.points.last! }
                let n = Point(-forward.y, forward.x)
                let ordered = points.sorted { simd_dot($0, n) < simd_dot($1, n) }
                let side = ordered.last! - ordered[0]
                if simd_length(side) >= 3 {
                    let aligned = simd_normalize(Point(side.y, -side.x))
                    if simd_dot(forward, aligned) >= 0.98,
                       points.allSatisfy({ abs(simd_dot($0 - axis[i], aligned)) < 1e-5 }) {
                        forward = aligned
                    }
                }
            }
            directions[i] = forward
            guard let cut = section(paths, index: i, fraction: Double(i) / Double(count),
                                    origin: axis[i], forward: forward) else { continue }
            cuts[i] = cut
            guard i >= 2, let a = cuts[i - 1], let previous = cuts[i - 2], connected(previous, a) else { continue }
            let joined = connected(a, cut)
            let heightSwitch = joined && !cut.continuesHeight(from: a)
                && a.hits.values.contains { $0.height != nil } && cut.hits.values.contains { $0.height != nil }
            if (!joined || heightSwitch),
               let overlap = handover(paths, previous: previous, a: a, b: cut,
                                      start: axis[i - 1], end: axis[i], count: count, heights: heightSwitch) {
                cuts[i - 1] = overlap
                directions[i - 1] = nil // moved off the original grid
            }
        }
        let all = paths + extras
        for heights in [false, true] {
            repair(&cuts, paths: all, mainCount: paths.count, axis: axis, forward: directions,
                   heights: heights, tracks: &tracks)
        }
        var bands: [Band] = []
        var sections: [Section] = []
        func flush() {
            if sections.count >= 4 { bands.append(Band(sections: rounded(sections, paths: all))) }
            sections = []
        }
        for entry in cuts {
            guard let cut = entry else { flush(); continue }
            if let a = sections.last, !connected(a, cut) { flush() }
            sections.append(cut)
        }
        flush()
        return bands
    }

    // Only a continuous, locally parallel descent observed on both sides
    // can repair a hole. Neither the catalogue nor the chord of a GPS break
    // is an observation. A candidate cannot qualify a second candidate.
    static func repair(_ cuts: inout [Section?], paths: [Path], mainCount: Int,
                       axis: [Point], forward: [Point?], heights: Bool, tracks: inout [Track]) {
        let original = cuts
        func supported(_ i: Int) -> Bool {
            guard let a = original[i], let b = original[i + 1], connected(a, b) else { return false }
            return !heights || b.continuesHeight(from: a)
        }
        var index = 0
        while index < cuts.count - 1 {
            if supported(index) { index += 1; continue }
            let start = index
            while index < cuts.count - 1 && !supported(index) { index += 1 }
            let end = index
            // Require three neighbouring cuts on each side, never extend
            // the piste or link two separate branches across a long void.
            guard start >= 3, end + 3 < cuts.count, end - start <= 20,
                  original[start] != nil, original[end] != nil else { continue }
            for run in paths.indices {
                let path = paths[run]
                var previous: Hit?
                var patch: [Section] = []
                var line: [Point] = []
                var valid = true
                for i in (start - 3)...(end + 3) {
                    var returns: [Double] = []
                    guard let f = forward[i],
                          let hit = path.hit(origin: axis[i], forward: f, fraction: Double(i) / Double(axis.count - 1),
                                             returns: &returns, local: true),
                          returns.isEmpty, abs(hit.offset) <= 12, !heights || hit.height != nil,
                          previous.map({ heights ? hit.followsHeight($0) : hit.follows($0) }) ?? true
                    else { valid = false; break }
                    let n = Point(-f.y, f.x)
                    let p = axis[i] + n * hit.offset
                    if let cut = original[i] {
                        let nearby = cut.hits.filter { $0.key < mainCount && abs($0.value.offset - hit.offset) <= 10 }
                        guard !nearby.isEmpty else { valid = false; break }
                        if let z = hit.height {
                            let measured = nearby.values.compactMap(\.height)
                            if heights && (i == start || i == end) && measured.isEmpty ||
                                measured.contains(where: { abs($0 - z) > 8 }) { valid = false; break }
                        }
                    } else if heights || i < start || i > end {
                        valid = false; break
                    }
                    if (start...end).contains(i) {
                        if i > start, let previous, previous.edge < hit.edge {
                            line.append(contentsOf: path.points[(previous.edge + 1)...hit.edge])
                        }
                        line.append(p)
                        if let cut = original[i] {
                            var hits = cut.hits
                            hits[run] = hit
                            let l = min(cut.padding.x, simd_dot(cut.left - p, n))
                            let r = min(cut.padding.y, simd_dot(p - cut.right, n))
                            guard l >= 0, r >= 0 else { valid = false; break }
                            patch.append(Section(index: i, left: cut.left, right: cut.right, hits: hits,
                                                 padding: Point(l, r), allowsTaper: cut.allowsTaper))
                        } else {
                            patch.append(Section(index: i, left: p + n * 6, right: p - n * 6, hits: [run: hit],
                                                 padding: Point(repeating: 6), allowsTaper: false))
                        }
                    }
                    previous = hit
                }
                guard valid, zip(patch, patch.dropFirst()).allSatisfy(connected) else { continue }
                for cut in patch { cuts[cut.index] = cut }
                if run >= mainCount { tracks.append(Track(id: path.tracks[0].id, points: line)) }
                break
            }
        }
    }

    static func section(_ paths: [Path], index: Int, fraction: Double, origin: Point, forward: Point) -> Section? {
        var hits: [Int: Hit] = [:]
        var returns: [Double] = []
        var offProgress: [Double] = []
        for i in paths.indices {
            let path = paths[i]
            var rejected: [Double] = []
            hits[i] = path.hit(origin: origin, forward: forward, fraction: fraction, returns: &rejected)
            guard !rejected.isEmpty else { continue }
            // A winding descent can reach this cut at a different fraction
            // of its length. Recheck direction and uniqueness locally, without
            // admitting the rejected fix as a width, height or continuity vote.
            var reverse: [Double] = []
            if hits[i] == nil, rejected.count == 1,
               let local = path.hit(origin: origin, forward: forward, fraction: fraction,
                                    returns: &reverse, local: true), reverse.isEmpty {
                offProgress.append(local.offset)
            } else {
                returns += rejected
            }
        }
        let offsets = hits.values.map(\.offset).sorted()
        guard !offsets.isEmpty else { return nil }
        // Resist a single distant fix among otherwise consistent runs.
        if offsets.count >= 3 {
            let median = offsets[offsets.count / 2]
            let low = offsets[1] - offsets[0] > 14 ? median - 24 : offsets[0]
            let high = offsets.last! - offsets[offsets.count - 2] > 14 ? median + 24 : offsets.last!
            hits = hits.filter { (low...high).contains($0.value.offset) }
        }
        // Avoid collapsing a densely sampled slope at the 35 m threshold.
        // Allow up to 20% more width only across the guide with six or more
        // observations and touching 6 m margins all the way across.
        let retained = hits.values.map(\.offset).sorted()
        guard let first = retained.first, let last = retained.last else { return nil }
        let dense = retained.count >= 6 && first <= 0 && last >= 0 && last - first <= 42 &&
            zip(retained, retained.dropFirst()).allSatisfy { $1 - $0 <= 12 }
        if last - first > 35 && !dense {
            hits = hits.filter { abs($0.value.offset) <= 12 }
            let core = hits.values.map(\.offset).sorted()
            guard zip(core, core.dropFirst()).allSatisfy({ $1 - $0 <= 12 }) else { return nil }
        }
        guard let low = hits.values.map(\.offset).min(), let high = hits.values.map(\.offset).max() else { return nil }
        // Ignore a progress mismatch only inside an independently observed
        // corridor. Actual returns always retain their original veto.
        for offset in offProgress {
            let neighbors = hits.values.filter { abs($0.offset - offset) <= 12 }
            if offset < low || offset > high || neighbors.count < 3 { returns.append(offset) }
        }
        // Six metres of visual margin on each side, reduced before another
        // branch. An interleaved return is ambiguous and gets no polygon.
        var left = high + 6, right = low - 6
        for offset in returns {
            if offset > high { left = min(left, high + 0.4 * (offset - high)) }
            else if offset < low { right = max(right, low - 0.4 * (low - offset)) }
            else { return nil }
        }
        let normal = Point(-forward.y, forward.x)
        return Section(index: index, left: origin + normal * left, right: origin + normal * right,
                       hits: hits, padding: Point(left - high, low - right),
                       allowsTaper: returns.isEmpty && offsets.count == hits.count)
    }

    // Two legs can overlap entirely between regular cuts. Move one interior
    // cut into the overlap only if both new cells have continuous witnesses.
    // Re-intersect measured edges (including Z), never blend section values.
    static func handover(_ paths: [Path], previous: Section, a: Section, b: Section,
                         start: Point, end: Point, count: Int, heights: Bool) -> Section? {
        func follows(_ hit: Hit?, _ prior: Hit?) -> Bool {
            guard let hit, let prior else { return false }
            return heights ? hit.followsHeight(prior) : hit.follows(prior)
        }
        guard !b.hits.contains(where: { run, hit in follows(hit, a.hits[run]) }) else { return nil }
        let normal = simd_normalize(a.left - a.right) + simd_normalize(b.left - b.right)
        guard simd_length(normal) > 1.8 else { return nil }
        let forward = simd_normalize(Point(normal.y, -normal.x))
        let advance = simd_dot(end - start, forward)
        guard advance > 1e-6 else { return nil }
        // Even a sub-metre overlap can fall between any fixed probe grid.
        // Project the first fix of each arriving leg onto this local axis.
        var candidates: Set<Double> = [0.5]
        for (run, hit) in b.hits {
            let index = heights ? hit.heightLeg : hit.leg
            guard index >= 0 else { continue }
            let t = simd_dot(paths[run].points[index] - start, forward) / advance
            if t > 0 && t < 1 { candidates.insert(t) }
        }
        for t in candidates.sorted() {
            guard let mid = section(paths, index: a.index, fraction: (Double(a.index) + t) / Double(count),
                                    origin: start + (end - start) * t, forward: forward),
                  connected(previous, mid), connected(mid, b) else { continue }
            // Only transfer between observations whose 6 m margins touch.
            let incoming = mid.hits.filter { run, hit in
                follows(hit, a.hits[run]) && follows(hit, previous.hits[run])
            }
            for (run, hit) in mid.hits where follows(b.hits[run], hit) {
                if incoming.values.contains(where: { abs($0.offset - hit.offset) <= 12 }) { return mid }
            }
        }
        return nil
    }

    static func connected(_ a: Section, _ b: Section) -> Bool {
        guard b.hits.contains(where: { run, hit in a.hits[run].map(hit.follows) == true }) else { return false }
        // Both margins must advance through both normals. This makes the
        // quadrilateral convex and prevents folded triangles on tight bends.
        for side in [a.left - a.right, b.left - b.right] {
            let forward = Point(side.y, -side.x)
            if simd_dot(b.left - a.left, forward) <= 0 || simd_dot(b.right - a.right, forward) <= 0 {
                return false
            }
        }
        return true
    }

    // Relax each rim towards its immediate neighbours. Project every pass
    // back onto the original padding, keeping at least 1 m where available.
    // End cuts are fixed, and each band is processed independently.
    static func rounded(_ raw: [Section], paths: [Path]) -> [Section] {
        var result = raw
        for _ in 0..<10 {
            let last = result
            for i in 1..<(raw.count - 1) {
                let cut = raw[i]
                let normal = simd_normalize(cut.left - cut.right)
                func inset(_ key: KeyPath<Section, Point>, inward: Point, margin: Double) -> Double {
                    let target = (last[i - 1][keyPath: key] + last[i][keyPath: key] * 2 + last[i + 1][keyPath: key]) / 4
                    return max(0, min(simd_dot(target - cut[keyPath: key], inward), margin - 1))
                }
                let l = inset(\.left, inward: -normal, margin: cut.padding.x)
                let r = inset(\.right, inward: normal, margin: cut.padding.y)
                result[i] = Section(index: cut.index, left: cut.left - normal * l, right: cut.right + normal * r,
                                    hits: cut.hits, padding: cut.padding - Point(l, r), allowsTaper: cut.allowsTaper)
            }
        }
        // A tight turn can peak between two cuts. Preserve the original
        // cell if rounding would clip an intervening measured vertex.
        for i in 1..<raw.count {
            let a = result[i - 1], b = result[i]
            var left = 0.0, right = 0.0
            for run in Set(a.hits.keys).union(b.hits.keys) {
                // Include a first/last GPS vertex inside this cell even
                // when that outer trace no longer reaches the other cut.
                let first = a.hits[run].map { $0.edge + 1 } ?? b.hits[run]!.edge
                let last = b.hits[run]?.edge ?? first
                guard first <= last else { continue }
                if let prior = a.hits[run], let hit = b.hits[run], !hit.follows(prior) { continue }
                for p in paths[run].points[first...last] {
                    guard simd_cross(a.right - a.left, p - a.left).z >= 0,
                          simd_cross(b.left - b.right, p - b.right).z >= 0 else { continue }
                    left = max(left, simd_cross(simd_normalize(b.left - a.left), p - a.left).z)
                    right = max(right, simd_cross(simd_normalize(a.right - b.right), p - a.right).z)
                }
            }
            if left > 0 || right > 0 {
                for j in (i - 1)...i {
                    let cut = result[j], n = simd_normalize(cut.left - cut.right)
                    let remaining = raw[j].padding - cut.padding
                    let l = left > 0 ? min(remaining.x, left * 2 + 1) : 0
                    let r = right > 0 ? min(remaining.y, right * 2 + 1) : 0
                    result[j] = Section(index: cut.index, left: cut.left + n * l, right: cut.right - n * r,
                                        hits: cut.hits, padding: cut.padding + Point(l, r), allowsTaper: cut.allowsTaper)
                }
            }
        }
        return result
    }
}
