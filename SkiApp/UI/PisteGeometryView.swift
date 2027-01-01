import SwiftUI

struct PisteGeometryView: View {
    @Environment(AppModel.self) private var model
    let pisteID: UUID

    var body: some View {
        ScrollView {
            if model.recording.state != .idle {
                Text("Erst nach der Aufnahme im sicheren Stand ansehen.").padding()
            } else if let piste = model.piste(id: pisteID), let profile = model.pisteProfile(for: pisteID) {
                PisteGeometryChart(piste: piste, profile: profile, geometry: PisteGeometry(profile))
                    .padding()
            } else {
                Text("Diese Piste wurde entfernt.").padding()
            }
        }
        .background(SkiTheme.canvas.ignoresSafeArea())
        .navigationTitle("Draufsicht")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct PisteGeometryChart: View {
    let piste: Piste
    let profile: PisteProfile
    let geometry: PisteGeometry
    @State private var showTracks = false

    private var count: String {
        let n = profile.traces.count
        return n == 1 ? "1 Abfahrt" : "\(n) Abfahrten"
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(piste.name).font(.title2.bold())
            Text(count).font(.headline).foregroundStyle(SkiTheme.accent)
                .accessibilityIdentifier("geometryCount")
        }
    }

    private var explanation: String {
        if profile.traces.isEmpty {
            return "Vorläufig · Für die Draufsicht fehlt noch eine geeignete Abfahrt. Die gespeicherte Referenz zählt nicht zusätzlich."
        }
        if geometry.bands.isEmpty {
            return "Für eine Fläche fehlen zusammenhängende GPS-Abschnitte. Du kannst die Einzelspuren einblenden."
        }
        if profile.traces.count == 1 {
            return "Vorläufig · Bei einer Abfahrt zeigt der schmale Rand nur den ungefähren Verlauf. Die Pistenbreite ist unbekannt."
        }
        if profile.uncertainBounds {
            return "Vorläufig · Start und Ziel sind unsicher. Lücken ohne passende Messungen bleiben offen."
        }
        if !profile.partial.isEmpty {
            return "Auch Teilspuren zählen dort, wo GPS-Punkte vorliegen. Lücken ohne passende Messungen bleiben offen."
        }
        return "Der geschwungene Rand folgt den äußeren Fahrten mit etwa 6 m Zugabe je Seite, an Übergängen bis zu 15 m."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    title
                    Spacer()
                    PisteMarkersLink(piste: piste).buttonStyle(.bordered)
                }.fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading) {
                    title
                    PisteMarkersLink(piste: piste).buttonStyle(.bordered)
                }
            }
            if !piste.markers.isEmpty && !geometry.tracks.isEmpty {
                Text("Eigene Markierungen im Bildausschnitt. Alle Stellen findest du auf der gespeicherten GPS-Spur unter „Markierungen“. Keine geprüften Gefahrenhinweise.")
                    .font(.footnote)
            }
            if !geometry.tracks.isEmpty, let start = profile.traces.first?.points.first {
                VStack(alignment: .leading, spacing: 10) {
                    PisteGeometryDrawing(
                        geometry: geometry, showTracks: showTracks,
                        origin: .init(latitude: start.latitude, longitude: start.longitude), markers: piste.markers)
                    Divider()
                    Toggle("Einzelspuren anzeigen", isOn: $showTracks)
                        .tint(SkiTheme.action).accessibilityIdentifier("geometryTracks")
                }
                .padding(14).background(SkiTheme.surface, in: RoundedRectangle(cornerRadius: 20))
            }
            if !geometry.bands.isEmpty {
                Text("Geschätzte Pistenfläche · keine offizielle Grenze")
                    .font(.subheadline.bold()).accessibilityIdentifier("geometryWarning")
            }
            Text(explanation).accessibilityIdentifier("geometryStatus")
            if geometry.supplemented {
                Text("Eine weitere zugeordnete Teilspur belegt die Passage. Sie zählt nicht zum Fahrtenvergleich.")
                    .accessibilityIdentifier("geometrySupplement")
            }
            if !profile.excluded.isEmpty {
                Text("Vom Vergleich ausgeschlossene Aufnahmen · \(profile.excluded.count)")
            }
            Text("Nur im sicheren Stand ansehen. Nicht zur Navigation oder zur Beurteilung der Sicherheit geeignet.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct PisteGeometryDrawing: View {
    let geometry: PisteGeometry
    let showTracks: Bool
    let origin: Piste.Coordinate
    let markers: [PisteMarker]

    var body: some View {
        let outlines = geometry.bands.map(\.outline)
        let bounds = (outlines + geometry.tracks.map(\.points)).reduce(into: CGRect.null) { box, line in
            for point in line {
                box = box.union(CGRect(x: point.x, y: point.y, width: 0, height: 0))
            }
        }
        let extent = "\(Int(bounds.width.rounded())) Meter Ost-West, \(Int(bounds.height.rounded())) Meter Nord-Süd"
        let content = (geometry.bands.isEmpty ? "Keine zusammenhängende Fläche" : "Geschätzte Pistenfläche")
            + (showTracks ? ", Einzelspuren eingeblendet" : ", Einzelspuren ausgeblendet")
        RouteDisplay {
            offline(bounds: bounds, content: content, extent: extent)
        } satellite: {
            let legs = (geometry.tracks.map(\.points) + outlines).map { $0.map(coordinate) }
            SatelliteMap(legs: legs, summary: "Draufsicht. \(content). \(extent)") { projection, points, _ in
                drawing(legs: Array(points.prefix(geometry.tracks.count)), imagery: true) { projection.project(coordinate($0)) }
            }
        }
    }

    private func coordinate(_ point: PisteGeometry.Point) -> Piste.Coordinate {
        PisteProfilePath.coordinate(point, from: origin)
    }

    private func offline(bounds: CGRect, content: String, extent: String) -> some View {
        GeometryReader { proxy in
            let size = proxy.size
            let padding: CGFloat = markers.isEmpty ? 24 : 44
            let scale = min(max(1, size.width - padding) / max(bounds.width, 1),
                            (size.height - padding) / max(bounds.height, 1))
            let meters = scaleLength(maximum: size.width * 0.25 / scale)
            VStack(spacing: 0) {
                let map: (PisteGeometry.Point) -> CGPoint = { point in
                    CGPoint(x: size.width / 2 + (point.x - bounds.midX) * scale,
                            y: size.height / 2 - (point.y - bounds.midY) * scale)
                }
                drawing(legs: showTracks ? geometry.tracks.map { $0.points.map(map) } : [], imagery: false, map: map)
                    .frame(height: size.height)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Draufsicht, Norden oben. \(content). \(extent)")
                    .accessibilityIdentifier("geometryMap")
                HStack {
                    Label("N", systemImage: "location.north.fill")
                        .accessibilityLabel("Norden oben")
                    Spacer()
                    Rectangle().frame(width: meters * scale, height: 2)
                    Text("\(Int(meters)) m").monospacedDigit()
                        .accessibilityLabel("Maßstab \(Int(meters)) Meter")
                }
                .font(.caption.bold()).foregroundStyle(SkiTheme.accent)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(height: 310)
        .padding(.bottom, legendHeight)
    }

    private func drawing(legs: [[CGPoint]], imagery: Bool,
                         map: @escaping (PisteGeometry.Point) -> CGPoint) -> some View {
        Canvas { context, canvas in
            var area = Path()
            for band in geometry.bands {
                let points = band.outline.map(map)
                area.move(to: points[0])
                area.addLines(points)
                area.closeSubpath()
            }
            var snow = context
            snow.clip(to: area)
            snow.opacity = imagery ? 0.78 : 1
            snow.fill(area, with: .linearGradient(PisteSnow.gradient, startPoint: .zero,
                                                  endPoint: CGPoint(x: canvas.width * 0.25, y: canvas.height)))
            snow.stroke(area, with: .color(PisteSnow.shadow.opacity(0.45)),
                        style: StrokeStyle(lineWidth: 5, lineJoin: .round))
            context.stroke(area, with: .color(PisteSnow.rim), style: StrokeStyle(lineWidth: 1.4, lineJoin: .round))
            if showTracks {
                var tracks = Path()
                for leg in legs {
                    tracks.move(to: leg[0])
                    tracks.addLines(leg)
                }
                context.stroke(tracks, with: .color(.white),
                               style: StrokeStyle(lineWidth: 2.8, lineCap: .round, lineJoin: .round))
                context.stroke(tracks, with: .color(SpeedScale.outline),
                               style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round))
            }
            for marker in markers {
                let point = map(PisteProfilePath.position(marker.coordinate, from: origin))
                if CGRect(origin: .zero, size: canvas).contains(point),
                    let badge = context.resolveSymbol(id: marker.id) {
                    context.draw(badge, at: point)
                }
            }
        } symbols: {
            ForEach(markers) { marker in
                MarkerBadge(category: marker.category).tag(marker.id)
            }
        }
    }

    @ScaledMetric(relativeTo: .caption) private var legendHeight = 24

    private func scaleLength(maximum: Double) -> Double {
        let unit = pow(10.0, floor(log10(max(1, maximum))))
        return maximum >= 5 * unit ? 5 * unit : maximum >= 2 * unit ? 2 * unit : unit
    }
}
