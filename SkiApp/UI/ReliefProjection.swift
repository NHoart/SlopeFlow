import SwiftUI
import simd

struct ReliefCamera: Equatable {
    var rotation = 0.0
    var elevation = 32.0
    var zoom = 1.0
    var pan = CGSize.zero
    var verticalScale = 1

    mutating func magnify(_ factor: Double) {
        zoom = min(10, max(0.5, zoom * factor))
    }

    mutating func drag(_ delta: CGSize, panning: Bool) {
        if panning {
            pan.width += delta.width
            pan.height += delta.height
        } else {
            rotation = (rotation + delta.width * 0.6).remainder(dividingBy: 360)
            elevation = min(85, max(5, elevation - delta.height * 0.4))
        }
    }
}

/// Display-only interpolation between measured sections. The two sides
/// share Z. A break or a hatched estimate terminates the tangent stencil.
struct ReliefSurface {
    typealias Point = PisteRelief.Point
    let edge: PisteRelief.Edge
    let left, right: [Point]
    let grade: Double

    init(_ edges: [PisteRelief.Edge], at i: Int) {
        let current = edges[i]
        edge = current
        let dz = current.to.z - current.from.z
        let length = simd_distance(current.from.xy, current.to.xy)
        let slope = dz / length
        grade = abs(dz) / hypot(length, dz)

        // Harmonic mean slopes keep a monotone span monotone. Flatten at
        // a real extremum instead of adding a bump on either side of it.
        func tangent(_ j: Int) -> Double {
            guard !current.estimated, edges.indices.contains(j), !edges[j].estimated,
                  edges[j].index - current.index == j - i else { return dz }
            let other = edges[j]
            let neighbor = (other.to.z - other.from.z) / simd_distance(other.from.xy, other.to.xy)
            guard slope * neighbor > 0 else { return 0 }
            return length * 2 * slope * neighbor / (slope + neighbor)
        }
        let a = tangent(i - 1) - dz, b = tangent(i + 1) - dz
        var lhs = [Point](), rhs = [Point]()
        for row in current.rim {
            let t = row.t
            let bend = t * (1 - t) * (a * (1 - t) - b * t)
            // Bound departure from the measured chord to 25 cm. This
            // smooth limiter retains the shared derivative at each knot.
            let z = current.from.z + dz * t + 0.25 * tanh(bend / 0.25)
            lhs.append(Point(row.left, z))
            rhs.append(Point(row.right, z))
        }
        left = lhs
        right = rhs
    }

    /// Intersect the actual display mesh, keeping estimates free of contours.
    func contour(at z: Double) -> (Point, Point)? {
        guard !edge.estimated else { return nil }
        for i in 1..<left.count {
            let a = left[i - 1].z, b = left[i].z
            guard z >= min(a, b), z < max(a, b) else { continue }
            let t = (z - a) / (b - a)
            func point(_ side: [Point]) -> Point { side[i - 1] + t * (side[i] - side[i - 1]) }
            return (point(left), point(right))
        }
        return nil
    }
}

/// Orthographic camera. In the home view the downhill vector points
/// right and towards the viewer, independent of the compass heading.
struct ReliefProjection {
    typealias Point = PisteRelief.Point
    let surfaces: [ReliefSurface]
    var lightRadius: CGFloat { min(18, max(2, scale * 5)) }
    let floorZ: Double
    let gridStep: Double
    let bounds: CGRect
    private let right: Point
    private let down: Point
    private let towardViewer: Point
    private let scale: Double
    private let offset: CGPoint

    init(_ relief: PisteRelief, size: CGSize, camera: ReliefCamera) {
        let edges = relief.displayEdges
        let delta = (edges.last?.to ?? .zero) - (edges.first?.from ?? .zero)
        let yaw = atan2(delta.y, delta.x) + (52 + camera.rotation) * .pi / 180
        let pitch = camera.elevation * .pi / 180
        let x = Point(cos(yaw), sin(yaw), 0)
        let y = Point(sin(yaw) * sin(pitch), -cos(yaw) * sin(pitch), -cos(pitch) * Double(camera.verticalScale))
        towardViewer = Point(sin(yaw) * cos(pitch), -cos(yaw) * cos(pitch), sin(pitch) * Double(camera.verticalScale))
        right = x
        down = y
        surfaces = edges.indices.map { ReliefSurface(edges, at: $0) }
        let points = surfaces.flatMap { [$0.edge.from, $0.edge.to] + $0.left + $0.right }
        let base = points.map(\.z).min() ?? 0
        floorZ = base
        var world = CGRect.null
        var screen = CGRect.null
        for p in points {
            world = world.union(CGRect(x: p.x, y: p.y, width: 0, height: 0))
            for z in [base, p.z] {
                let v = Point(p.x, p.y, z - base)
                screen = screen.union(CGRect(x: simd_dot(x, v), y: simd_dot(y, v), width: 0, height: 0))
            }
        }
        let span = max(1, world.width, world.height)
        let step = pow(10, floor(log10(span / 5)))
        gridStep = span >= 25 * step ? step * 5 : span >= 10 * step ? step * 2 : step
        bounds = world.insetBy(dx: -gridStep, dy: -gridStep)
        let fit = min(max(1, size.width - 92) / max(1, screen.width),
                      max(1, size.height - 96) / max(1, screen.height))
        scale = fit * camera.zoom
        offset = CGPoint(x: size.width / 2 + camera.pan.width - screen.midX * scale,
                         y: size.height / 2 + camera.pan.height - screen.midY * scale)
    }

    func project(_ point: Point) -> CGPoint {
        let v = point - Point(0, 0, floorZ)
        return CGPoint(x: offset.x + simd_dot(v, right) * scale, y: offset.y + simd_dot(v, down) * scale)
    }

    func depth(_ point: Point) -> Double { simd_dot(towardViewer, point) }

    func base(_ point: Point) -> CGPoint { project(Point(point.xy, floorZ)) }
}

struct ReliefDrawing: View {
    let relief: PisteRelief
    let projection: ReliefProjection

    var body: some View {
        Canvas { context, size in
            let map = projection.project
            let base = projection.base
            let bounds = projection.bounds
            let step = projection.gridStep
            var grid = Path()
            for x in stride(from: ceil(bounds.minX / step) * step, through: bounds.maxX, by: step) {
                grid.move(to: base(.init(x, bounds.minY, 0)))
                grid.addLine(to: base(.init(x, bounds.maxY, 0)))
            }
            for y in stride(from: ceil(bounds.minY / step) * step, through: bounds.maxY, by: step) {
                grid.move(to: base(.init(bounds.minX, y, 0)))
                grid.addLine(to: base(.init(bounds.maxX, y, 0)))
            }
            context.stroke(grid, with: .color(SkiTheme.accent.opacity(0.16)), lineWidth: 0.8)

            var footprint = Path(), ribs = Path()
            let indices = Set(relief.displayEdges.map(\.index))
            for edge in relief.displayEdges {
                let shadow = edge.rim.map { base(edge.at($0, \.left)) }
                    + edge.rim.reversed().map { base(edge.at($0, \.right)) }
                footprint.move(to: shadow[0])
                footprint.addLines(shadow)
                footprint.closeSubpath()
                if edge.index.isMultiple(of: max(1, relief.steps / 12)) {
                    ribs.move(to: map(edge.from))
                    ribs.addLine(to: base(edge.from))
                }
            }
            context.fill(footprint, with: .color(PisteSnow.rim.opacity(0.22)))
            context.stroke(ribs, with: .color(SkiTheme.accent.opacity(0.32)),
                           style: StrokeStyle(lineWidth: 0.9, dash: [3, 3]))

            // Make the entire snow bed one opaque layer. A shared path
            // under the depth pass keeps even subpixel joins opaque. The
            // only strokes are on the outside and at genuine open ends.
            let rows = projection.surfaces.sorted {
                projection.depth($0.edge.from + $0.edge.to) < projection.depth($1.edge.from + $1.edge.to)
            }
            let snow = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [.white, Color(red: 0.94, green: 0.95, blue: 0.96), .white]),
                startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height))
            var bed = Path()
            let faces = rows.map { row in
                let left = row.left.map(map), right = row.right.map(map)
                var path = Path()
                path.addLines(left + right.reversed())
                path.closeSubpath()
                bed.addPath(path)
                return (path: path, left: left, right: right)
            }
            context.drawLayer { surface in
                surface.fill(bed, with: snow)
                for (row, projected) in zip(rows, faces) {
                    let edge = row.edge
                    let (face, left, right) = projected
                    surface.fill(face, with: snow, style: FillStyle(antialiased: false))
                    if edge.estimated {
                        var hatch = surface
                        hatch.clip(to: face)
                        let rect = face.boundingRect
                        var stripes = Path()
                        for x in stride(from: rect.minX - rect.height, through: rect.maxX, by: 4) {
                            stripes.move(to: CGPoint(x: x, y: rect.maxY))
                            stripes.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
                        }
                        hatch.stroke(stripes, with: .color(PisteSnow.rim), lineWidth: 1.4)
                    }
                    // Subtle measured contours. No dark transverse bars.
                    let interval = max(10, step / 5)
                    let low = min(edge.from.z, edge.to.z), high = max(edge.from.z, edge.to.z)
                    for z in stride(from: ceil(low / interval) * interval, to: high, by: interval) {
                        guard let (l, r) = row.contour(at: z) else { continue }
                        var contour = Path()
                        contour.move(to: map(l))
                        contour.addLine(to: map(r))
                        surface.stroke(contour, with: .color(PisteSnow.rim.opacity(0.26)), lineWidth: 0.65)
                    }
                    var rim = Path()
                    rim.addLines(left)
                    rim.move(to: right[0])
                    rim.addLines(right)
                    if !indices.contains(edge.index - 1) {
                        rim.move(to: left[0])
                        rim.addLine(to: right[0])
                    }
                    if !indices.contains(edge.index + 1) {
                        rim.move(to: left.last!)
                        rim.addLine(to: right.last!)
                    }
                    surface.stroke(rim, with: .color(PisteSnow.rim),
                                   style: StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round))
                }

                // Diffuse just the lighting, never the outline, elevations,
                // hatching or holes. Source-atop preserves the snow mask.
                surface.blendMode = .sourceAtop
                surface.addFilter(.blur(radius: projection.lightRadius))
                surface.drawLayer { light in
                    light.blendMode = .copy
                    for (row, face) in zip(rows, faces) {
                        light.fill(face.path, with: .color(PisteSnow.rim.opacity(0.48 * row.grade)),
                                   style: FillStyle(antialiased: false))
                    }
                }
            }

            for (point, title, direction) in [(relief.start, "Start", -1.0), (relief.finish, "Ziel", 1.0)] {
                guard let point else { continue }
                let p = map(point)
                let color = direction < 0 ? SkiTheme.accent : SkiTheme.altitude
                let dot = Path(ellipseIn: CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12))
                context.fill(dot, with: .color(color))
                context.stroke(dot, with: .color(SkiTheme.surface), lineWidth: 2)
                let center = CGPoint(x: p.x, y: p.y + direction * 23)
                let rect = CGRect(x: center.x - 26, y: center.y - 12, width: 52, height: 24)
                context.fill(Path(roundedRect: rect, cornerRadius: 8), with: .color(SkiTheme.surface))
                context.draw(Text(title).font(.system(size: 15, weight: .bold)).foregroundStyle(color), at: center)
            }
        }
    }
}
