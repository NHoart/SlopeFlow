import Foundation
import simd

/// Rendering only. Keep the station indices, GPS intersections and measured
/// heights separate from the rounded boundary shared by both canvases.
enum PisteRim {
    typealias Point = PisteGeometry.Point
    typealias Section = PisteGeometry.Section

    struct Row: Equatable, Sendable {
        let t: Double
        let left, right: Point
    }

    struct Span: Equatable, Sendable {
        let rows: [Row]
        let startMargin, endMargin: Point

        // Trim quarter ellipses inside two measured strips at each end.
        // A short island uses half its length per tip, never the gap.
        func capped(fromStart: Int, toEnd: Int) -> [Row] {
            guard fromStart < 2 || toEnd < 2 else { return rows }
            let depth = min(2, Double(fromStart + toEnd + 1) / 2)
            return rows.map { row in
                let t = row.t
                let distance = min(Double(fromStart) + t, Double(toEnd) + 1 - t)
                let x = max(0, 1 - distance / depth)
                let room = startMargin * (1 - t) + endMargin * t
                let inset = room * (1 - sqrt(max(0, 1 - x * x)))
                let normal = simd_normalize(row.left - row.right)
                return Row(t: t, left: row.left - normal * inset.x, right: row.right + normal * inset.y)
            }
        }
    }

    static func spans(_ cuts: [Section]) -> [Span] {
        let normals = cuts.map { simd_normalize($0.left - $0.right) }
        // Diffuse abrupt changes along each side independently. Relax out
        // towards nearby observations only. On broad, well-sampled turns
        // give a disappearing outer line a little more room to taper.
        // Leave the clearance to returns and rejected branches untouched.
        func margin(_ i: Int, _ sign: Double) -> Double {
            let pad = sign > 0 ? cuts[i].padding.x : cuts[i].padding.y
            return max(0, pad - 0.35)
        }
        func side(_ key: KeyPath<Section, Point>, sign: Double) -> [Point] {
            let base = cuts.map { $0[keyPath: key] }
            var points = base
            for pass in 0..<20 {
                let prior = points
                for i in cuts.indices where cuts[i].allowsTaper {
                    let outward = normals[i] * sign
                    let average = (prior[max(0, i - 1)] + prior[min(i + 1, cuts.count - 1)]) / 2
                    let shift = simd_dot((average + prior[i]) / 2 - base[i], outward)
                    let extra = cuts[i].hits.count >= 3 ? 9.0 : 6.0
                    // Soften isolated peaks within the spare margin.
                    let inset = pass < 18 ? 0 : min(0.65, max(0, margin(i, sign) - 0.65))
                    points[i] = base[i] + outward * min(extra, max(-inset, shift))
                }
            }
            return points
        }
        var left = side(\.left, sign: 1), right = side(\.right, sign: -1)
        // Do not let a wider rim fold back onto a neighbouring cut.
        for i in 1..<cuts.count {
            for n in [normals[i - 1], normals[i]] {
                let forward = Point(n.y, -n.x)
                if simd_dot(left[i] - left[i - 1], forward) <= 0 ||
                    simd_dot(right[i] - right[i - 1], forward) <= 0 {
                    for j in (i - 1)...i {
                        left[j] = cuts[j].left
                        right[j] = cuts[j].right
                    }
                }
            }
        }
        func padding(_ i: Int) -> Point {
            Point(margin(i, 1) + simd_dot(left[i] - cuts[i].left, normals[i]),
                  margin(i, -1) + simd_dot(cuts[i].right - right[i], normals[i]))
        }
        return (0..<(cuts.count - 1)).map { i in
            let j = i + 1
            let a = padding(i), b = padding(j)
            // Use shared cubic Hermite tangents at each join. Project only the
            // lateral component onto the interpolated cross-section, so Z
            // still uses exactly the original linear station parameter.
            func curve(_ side: [Point], _ sign: Double, _ t: Double, _ n: Point, _ room: Double) -> Point {
                let delta = side[j] - side[i]
                let first = (side[j] - side[max(i - 1, 0)]) / 2 - delta
                let last = (side[min(j + 1, side.count - 1)] - side[i]) / 2 - delta
                let bend = (first * (1 - t) - last * t) * (t * (1 - t))
                let value = simd_dot(bend, n) * sign
                let allowed = cuts[i].allowsTaper && cuts[j].allowsTaper ? max(0, min(1.5, 14.65 - room)) : 0
                return side[i] + delta * t + n * (sign * max(-room, min(allowed, value)))
            }
            let rows = (0...10).map { k -> Row in
                // Cosine spacing gives extra resolution at the rounded tips.
                let t = (1 - cos(Double(k) * .pi / 10)) / 2
                let n = simd_normalize(normals[i] * (1 - t) + normals[j] * t)
                let room = a * (1 - t) + b * t
                return Row(t: t, left: curve(left, 1, t, n, room.x), right: curve(right, -1, t, n, room.y))
            }
            return Span(rows: rows, startMargin: a, endMargin: b)
        }
    }
}
