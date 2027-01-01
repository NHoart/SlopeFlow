import Foundation
import simd

/// Same cross-sections as the plan view. A transverse row shares the robust
/// measured height at that station. There is no estimate of cross-slope.
struct PisteRelief: Equatable, Sendable {
    typealias Point = SIMD3<Double>

    struct Edge: Equatable, Sendable {
        let index: Int
        let from: Point
        let to: Point
        let strip: [Point]
        let span: PisteRim.Span
        var estimated = false
        var rim: [PisteRim.Row] = []
        func at(_ row: PisteRim.Row, _ side: KeyPath<PisteRim.Row, PisteGeometry.Point>) -> Point {
            Point(row[keyPath: side], from.z + (to.z - from.z) * row.t)
        }

        func contour(at t: Double) -> (Point, Point) {
            let i = rim.firstIndex { $0.t >= t } ?? rim.count - 1
            let a = rim[max(0, i - 1)], b = rim[i]
            let u = a.t == b.t ? 0 : (t - a.t) / (b.t - a.t)
            let z = from.z + (to.z - from.z) * t
            return (Point(a.left + (b.left - a.left) * u, z), Point(a.right + (b.right - a.right) * u, z))
        }
        var triangles: [[Point]] {
            [[strip[0], strip[1], strip[2]], [strip[0], strip[2], strip[3]]]
        }
    }

    let steps: Int
    let edges: [Edge]
    let displayEdges: [Edge]
    var hasEstimates: Bool { displayEdges.count > edges.count }
    let runCount: Int
    let supplemented: Bool
    var coverage: Double { Double(edges.count) / Double(max(1, steps)) }
    var start: Point? { edges.first?.index == 0 ? edges.first?.from : nil }
    var finish: Point? { edges.last?.index == steps - 1 ? edges.last?.to : nil }
    var available: Bool {
        guard let a = edges.first?.from, let b = edges.last?.to else { return false }
        return coverage >= 0.3 && a.z - b.z >= 5
    }

    init(_ profile: PisteProfile) {
        let geometry = PisteGeometry(profile)
        steps = geometry.steps
        var result: [Edge] = []
        var used = Set<Int>()
        for band in geometry.bands {
            var previous: Station?
            for (i, section) in band.sections.enumerated() {
                let current = Station(section)
                defer { previous = current }
                guard let a = previous, let b = current else { continue }
                let shared = b.samples.filter { run, hit in
                    guard let prior = a.samples[run] else { return false }
                    return hit.followsHeight(prior)
                }
                let distance = simd_distance(a.center.xy, b.center.xy)
                guard !shared.isEmpty, distance > 0, distance <= 50,
                      abs(a.center.z - b.center.z) <= 3 + distance else { continue }
                let edge = Edge(index: section.index - 1, from: a.center, to: b.center,
                                strip: [a.left, a.right, b.right, b.left], span: band.spans[i - 1])
                if let before = result.last, before.index + 1 < edge.index {
                    result += Self.interpolation(in: band, between: before, and: edge, end: i - 1)
                }
                result.append(edge)
                used.formUnion(shared.keys)
            }
        }
        runCount = used.filter { $0 < geometry.profilePathCount }.count
        supplemented = used.count > runCount
        var first = 0
        while first < result.count {
            var last = first
            while last + 1 < result.count && result[last + 1].index == result[last].index + 1 { last += 1 }
            for i in first...last {
                result[i].rim = result[i].span.capped(fromStart: i - first, toEnd: last - i)
            }
            first = last + 1
        }
        displayEdges = result
        edges = result.filter { !$0.estimated }
    }

    // Display only. Require measured edges on both sides, an unbroken GPS
    // leg through one absent altitude and compatible slopes at both anchors.
    private static func interpolation(in band: PisteGeometry.Band, between before: Edge,
                                      and after: Edge, end: Int) -> [Edge] {
        let start = end - (after.index - before.index - 1)
        let cuts = band.sections
        guard start > 0, end - start >= 2, end - start <= 6,
              cuts[(start + 1)..<end].allSatisfy({ $0.hits.values.allSatisfy { $0.height == nil } }) else { return [] }
        let drop = before.to.z - after.from.z
        guard (0...6).contains(drop) else { return [] }
        for run in cuts[start].hits.keys.sorted() {
            let hits = cuts[(start - 1)...(end + 1)].compactMap { $0.hits[run] }
            guard hits.count == end - start + 3, zip(hits, hits.dropFirst()).allSatisfy({ $1.follows($0) }),
                  hits[1].followsHeight(hits[0]), hits[hits.count - 1].followsHeight(hits[hits.count - 2]),
                  let missing = hits[2].isolatedMissingHeight,
                  hits.dropFirst(2).dropLast(2).allSatisfy({ $0.isolatedMissingHeight == missing }),
                  abs(hits[1].height! - before.to.z) <= 1, abs(hits[hits.count - 2].height! - after.from.z) <= 1
            else { continue }
            let distance = hits[hits.count - 2].distance - hits[1].distance
            guard distance <= 24.001, drop / distance <= 0.5 else { continue }
            let slope = drop / distance
            let prior = (hits[0].height! - hits[1].height!) / (hits[1].distance - hits[0].distance)
            let next = (hits[hits.count - 2].height! - hits.last!.height!) /
                (hits.last!.distance - hits[hits.count - 2].distance)
            guard abs(prior - slope) <= 0.2, abs(next - slope) <= 0.2 else { continue }
            func height(_ i: Int) -> Double {
                before.to.z - slope * (hits[i - start + 1].distance - hits[1].distance)
            }
            return (start..<end).map { i in
                let a = cuts[i], b = cuts[i + 1], z = height(i), w = height(i + 1)
                return Edge(index: a.index, from: Point(a.center, z), to: Point(b.center, w),
                            strip: [Point(a.left, z), Point(a.right, z), Point(b.right, w), Point(b.left, w)],
                            span: band.spans[i], estimated: true)
            }
        }
        return []
    }

    private struct Station {
        let left, right: Point
        var center: Point { (left + right) / 2 }
        let samples: [Int: PisteGeometry.Hit]

        init?(_ section: PisteGeometry.Section) {
            func median(_ values: [Double]) -> Double {
                let sorted = values.sorted()
                return (sorted[(values.count - 1) / 2] + sorted[values.count / 2]) / 2
            }
            let heights = section.hits.values.compactMap(\.height)
            guard !heights.isEmpty else { return nil }
            let anchor = median(heights)
            let accepted = section.hits.filter { $0.value.height.map { abs($0 - anchor) <= 10 } == true }
            guard accepted.count > heights.count / 2 else { return nil }
            samples = accepted
            let height = median(accepted.values.compactMap(\.height))
            left = Point(section.left, height)
            right = Point(section.right, height)
        }
    }
}

extension SIMD3 where Scalar == Double {
    var xy: SIMD2<Double> { SIMD2(x, y) }
}
