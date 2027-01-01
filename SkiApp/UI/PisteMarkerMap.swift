import SwiftUI

extension PisteMarker.Category {
    var title: String {
        switch self {
        case .spot: "Pistenstelle"
        case .viewpoint: "Aussicht"
        case .caution: "Vorsicht"
        case .rest: "Pause"
        }
    }

    var symbol: String {
        switch self {
        case .spot: "mappin"
        case .viewpoint: "binoculars.fill"
        case .caution: "exclamationmark.triangle.fill"
        case .rest: "cup.and.saucer.fill"
        }
    }
}

struct MarkerBadge: View {
    let category: PisteMarker.Category

    var body: some View {
        Image(systemName: category.symbol)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 32, height: 32)
            .background(SkiTheme.action, in: Circle())
            .overlay(Circle().strokeBorder(.white, lineWidth: 2))
            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
            .accessibilityHidden(true)
    }
}

/// Keep each leg for drawing. The slider indexes the original fixes in sequence.
struct MarkerRoute {
    let legs: [[Piste.Coordinate]]
    let fixes: [Piste.Coordinate]

    init?(_ route: [[Piste.Coordinate]]) {
        guard Piste.isUsableRoute(route) else { return nil }
        legs = route
        fixes = Array(route.joined())
    }

    func project(in size: CGSize) -> [[CGPoint]] {
        RouteProjection.fit(legs, in: size, inset: 22, latitude: \.latitude, longitude: \.longitude)
    }

    static func nearest(to tap: CGPoint, points: [CGPoint]) -> Int? {
        var best: Int?
        var radius: CGFloat = 26
        for (index, point) in points.enumerated() {
            let distance = hypot(point.x - tap.x, point.y - tap.y)
            if distance < radius {
                best = index
                radius = distance
            }
        }
        return best
    }
}

struct PisteMarkerMap: View {
    let route: MarkerRoute
    let markers: [PisteMarker]
    let select: (Int) -> Void
    @State private var missed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            RouteDisplay {
                offline
            } satellite: {
                SatelliteMap(legs: route.legs, summary: "Gespeicherte GPS-Spur, \(summary)", select: choose) { _, legs, _ in
                    trace(legs, imagery: true)
                }
            }
            if missed {
                Text("Kein Messpunkt in der Nähe. Tippe näher an die Spur.")
                    .font(.footnote.weight(.medium))
            }
        }
    }

    private var summary: String {
        route.legs.count == 1
            ? "1 Teilstück, \(route.fixes.count) Messpunkte"
            : "\(route.legs.count) Teilstücke, \(route.fixes.count) Messpunkte"
    }

    private func choose(_ index: Int?) {
        missed = index == nil
        if let index { select(index) }
    }

    private var offline: some View {
        GeometryReader { proxy in
            let legs = route.project(in: proxy.size)
            trace(legs, imagery: false)
                .overlay(alignment: .topTrailing) {
                    Label("N", systemImage: "location.north.fill")
                        .font(.caption.bold()).foregroundStyle(SkiTheme.accent).padding(8)
                }
                .contentShape(Rectangle())
                .simultaneousGesture(SpatialTapGesture().onEnded { event in
                    choose(MarkerRoute.nearest(to: event.location, points: Array(legs.joined())))
                })
        }
        .frame(height: 230)
        .background(SkiTheme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Gespeicherte GPS-Spur, Norden oben")
        .accessibilityValue(summary)
        .accessibilityIdentifier("markerMap")
    }

    private func trace(_ legs: [[CGPoint]], imagery: Bool) -> some View {
        let points = Array(legs.joined())
        return ZStack {
            Canvas { context, _ in
                for leg in legs {
                    var path = Path()
                    path.addLines(leg)
                    if imagery {
                        context.stroke(path, with: .color(SpeedScale.outline),
                                       style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
                    }
                    context.stroke(path, with: .color(imagery ? .cyan : SkiTheme.accent),
                                   style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                    if let start = leg.first {
                        let rect = CGRect(x: start.x - 4, y: start.y - 4, width: 8, height: 8)
                        context.fill(Path(ellipseIn: rect), with: .color(imagery ? .cyan : SkiTheme.accent))
                    }
                }
            }
            ForEach(markers) { marker in
                if let index = route.fixes.firstIndex(of: marker.coordinate), points.indices.contains(index) {
                    MarkerBadge(category: marker.category).position(points[index])
                }
            }
        }
    }
}
