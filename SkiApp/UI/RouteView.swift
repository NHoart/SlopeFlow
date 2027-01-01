import SwiftUI

enum RouteProjection {
    static func fit(_ legs: [[TrackPoint]], in size: CGSize, inset: CGFloat = 0) -> [[CGPoint]] {
        fit(legs, in: size, inset: inset, latitude: \.latitude, longitude: \.longitude)
    }

    static func fit<Point>(
        _ legs: [[Point]], in size: CGSize, inset: CGFloat,
        latitude: KeyPath<Point, Double>, longitude: KeyPath<Point, Double>
    ) -> [[CGPoint]] {
        guard let origin = legs.first?.first, size.width > 0, size.height > 0 else { return [] }
        let metres = 6_371_000 * Double.pi / 180
        let east = metres * cos(origin[keyPath: latitude] * .pi / 180)
        var bounds = CGRect.zero
        let projected = legs.map { leg in
            leg.map { point in
                let delta = (point[keyPath: longitude] - origin[keyPath: longitude]).remainder(dividingBy: 360)
                let p = CGPoint(x: delta * east, y: (origin[keyPath: latitude] - point[keyPath: latitude]) * metres)
                bounds = bounds.union(CGRect(origin: p, size: .zero))
                return p
            }
        }
        let scale = min(
            max(0, size.width - 2 * inset) / max(bounds.width, 0.001),
            max(0, size.height - 2 * inset) / max(bounds.height, 0.001))
        return projected.map { leg in
            leg.map {
                CGPoint(
                    x: size.width / 2 + ($0.x - bounds.midX) * scale,
                    y: size.height / 2 + ($0.y - bounds.midY) * scale)
            }
        }
    }
}

struct RouteView: View {
    let legs: [[TrackPoint]]

    var body: some View {
        if legs.isEmpty {
            Label("Keine GPS-Punkte", systemImage: "location.slash")
        } else {
            Canvas { context, size in
                for leg in RouteProjection.fit(legs, in: size) {
                    guard let first = leg.first else { continue }
                    var line = Path()
                    line.addLines(leg)
                    context.stroke(
                        line, with: .color(SkiTheme.accent),
                        style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                    context.fill(
                        Path(ellipseIn: CGRect(x: first.x - 4, y: first.y - 4, width: 8, height: 8)),
                        with: .color(SkiTheme.accent))
                }
            }
            .routeFrame(legs: legs)
        }
    }
}

extension View {
    func routeFrame(legs: [[TrackPoint]]) -> some View {
        self
            .padding(16).frame(height: 210)
            .background(SkiTheme.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 16))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("GPS-Route, Norden oben")
            .accessibilityValue("\(legs.count) Teilstücke, \(legs.reduce(0) { $0 + $1.count }) Punkte")
            .accessibilityIdentifier("route")
    }
}
