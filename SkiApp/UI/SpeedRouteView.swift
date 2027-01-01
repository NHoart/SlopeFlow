import SwiftUI

struct SpeedRouteView: View {
    private let legs: [[TrackPoint]]
    private let speeds: [[Double?]]
    private let indices: [(leg: Int, point: Int)]
    private let stops: [DescentStop]
    private let offsets: [Int]
    @State private var position = 0.0

    init(legs: [[TrackPoint]], segments: [Segment], overrides: [SegmentOverride]) {
        stops = DescentStop.detect(in: legs, segments: segments, overrides: overrides)
        offsets = legs.reduce(into: [0]) { $0.append(($0.last ?? 0) + $1.count) }
        self.legs = legs
        speeds = legs.map { $0.map(SpeedScale.kmh) }
        indices = legs.indices.flatMap { leg in legs[leg].indices.map { (leg, $0) } }
    }

    var body: some View {
        if indices.isEmpty {
            Label("Keine GPS-Punkte", systemImage: "location.slash")
        } else {
            let index = min(Int(position.rounded()), indices.count - 1)
            let selected = indices[index]
            let speed = speeds[selected.leg][selected.point]
            let reading = speed.map { "\(measurement($0, digits: 1)) km/h" } ?? "Kein Messwert"
            let title = "Punkt \(index + 1) von \(indices.count)"
            VStack(alignment: .leading, spacing: 10) {
                RouteDisplay {
                    GeometryReader { proxy in
                        trace(RouteProjection.fit(legs, in: proxy.size, inset: 8),
                              width: proxy.size.width, selected: selected, speed: speed)
                    }
                    .routeFrame(legs: legs)
                } satellite: {
                    SatelliteMap(legs: legs.map { $0.map(Piste.Coordinate.init) },
                                 summary: "GPS-Route, \(legs.count) Teilstücke, \(indices.count) Punkte") { _, points, size in
                        trace(points, width: size.width, selected: selected, speed: speed)
                    }
                }
                // Also expose each duration when GPS locations coincide or text is enlarged.
                ForEach(stops.indices, id: \.self) { i in
                    let stop = stops[i]
                    let fix = offsets[stop.leg] + stop.point
                    Button {
                        position = Double(fix)
                    } label: {
                        Label("Stopp \(i + 1) · \(stop.timeText) · Punkt \(fix + 1)", systemImage: "pause.circle.fill")
                            .font(.subheadline.weight(.medium)).monospacedDigit()
                            .multilineTextAlignment(.leading).frame(minHeight: 44)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Stopp \(i + 1), \(Int(stop.seconds)) Sekunden, Messpunkt \(fix + 1)")
                    .accessibilityHint("Wählt den Messpunkt auf der GPS-Spur aus")
                    .accessibilityIdentifier("descentStop\(i + 1)")
                }
                SpeedLegend()
                ViewThatFits(in: .horizontal) {
                    Text("\(title) · \(reading)").fixedSize()
                    VStack(alignment: .leading) {
                        Text(title)
                        Text(reading)
                    }
                }
                .font(.subheadline.weight(.medium)).monospacedDigit()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(title) · \(reading)")
                .accessibilityIdentifier("speedReading")
                if indices.count > 1 {
                    Slider(value: $position, in: 0...Double(indices.count - 1), step: 1)
                        .accessibilityLabel("Messpunkt der GPS-Spur")
                        .accessibilityValue("\(title), \(reading)")
                        .accessibilityIdentifier("speedPoint")
                }
            }
        }
    }

    private func trace(_ points: [[CGPoint]], width: CGFloat,
                       selected: (leg: Int, point: Int), speed: Double?) -> some View {
        ZStack {
            // Scrubbing only moves the marker. Keep the underlying gradients intact.
            SpeedTrace(points: points, speeds: speeds).equatable()
            if !points.isEmpty {
                StopBadges(stops: stops, points: points, width: width)
            }
            if points.indices.contains(selected.leg) {
                Circle()
                    .fill(SpeedScale.rgb(speed).color)
                    .strokeBorder(.white, lineWidth: 2)
                    .frame(width: 14, height: 14)
                    .overlay(Circle().stroke(SpeedScale.outline, lineWidth: 2))
                    .position(points[selected.leg][selected.point])
            }
        }
    }
}

private extension DescentStop {
    var timeText: String {
        let whole = Int(seconds)
        return whole < 60 ? "\(whole) s" : "\(whole / 60) min \(whole % 60) s"
    }
}

private struct StopBadges: View {
    let stops: [DescentStop]
    let points: [[CGPoint]]
    let width: CGFloat

    var body: some View {
        let anchors = stops.map { points[$0.leg][$0.point] }
        ForEach(anchors.indices, id: \.self) { i in
            let anchor = anchors[i]
            let right = anchor.x <= width / 2
            let crowded = anchors.indices.contains { j in
                i != j && abs(anchors[j].y - anchor.y) < 26 && abs(anchors[j].x - anchor.x) < 180
            }
            Image(systemName: "pause.fill")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(SkiTheme.action, in: Circle())
                .overlay(Circle().strokeBorder(.white, lineWidth: 1.5))
                .overlay(alignment: right ? .leading : .trailing) {
                    if !crowded {
                        Text(stops[i].timeText)
                            .font(.system(size: 12, weight: .bold)).monospacedDigit().fixedSize()
                            .padding(.horizontal, 5).padding(.vertical, 3)
                            .background(SkiTheme.surface, in: Capsule())
                            .offset(x: right ? 23 : -23)
                    }
                }
                .position(x: anchor.x + (right ? 15 : -15), y: anchor.y)
        }
    }
}

struct SpeedTrace: View, Equatable {
    let points: [[CGPoint]]
    let speeds: [[Double?]]

    var body: some View {
        Canvas { context, _ in
            for (leg, values) in zip(points, speeds) {
                guard !leg.isEmpty, leg.count == values.count else { continue }
                var path = Path()
                path.addLines(leg)
                context.stroke(path, with: .color(SpeedScale.outline),
                    style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round))
                for i in leg.indices.dropFirst() {
                    let a = leg[i - 1], b = leg[i]
                    guard a != b else { continue }
                    let shading: GraphicsContext.Shading
                    if let start = values[i - 1], let end = values[i] {
                        shading = start == end
                            ? .color(SpeedScale.rgb(start).color)
                            : .linearGradient(SpeedScale.gradient(from: start, to: end), startPoint: a, endPoint: b)
                    } else {
                        shading = .color(SpeedScale.unknown.color)
                    }
                    var line = Path()
                    line.move(to: a)
                    line.addLine(to: b)
                    context.stroke(line, with: shading, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                }
                // Keep isolated and stationary fixes visible even without a drawable line.
                for i in leg.indices where i == 0 || i == leg.count - 1
                    || (values[i] != nil && values[i - 1] == nil && values[i + 1] == nil)
                {
                    let dot = CGRect(x: leg[i].x - 4, y: leg[i].y - 4, width: 8, height: 8)
                    context.fill(Path(ellipseIn: dot.insetBy(dx: -1.5, dy: -1.5)), with: .color(SpeedScale.outline))
                    context.fill(Path(ellipseIn: dot), with: .color(SpeedScale.rgb(values[i]).color))
                }
            }
        }
    }
}

private struct SpeedLegend: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text("Tempo · km/h").bold().fixedSize()
                    Spacer()
                    unknown.fixedSize()
                }
                VStack(alignment: .leading) {
                    Text("Tempo · km/h").bold()
                    unknown
                }
            }
            Capsule()
                .fill(LinearGradient(gradient: SpeedScale.gradient(from: 0, to: 60),
                    startPoint: .leading, endPoint: .trailing))
                .stroke(SpeedScale.outline)
                .frame(height: 12)
            HStack {
                Text("0")
                Spacer()
                Text("60+")
            }
            .overlay {
                GeometryReader { proxy in
                    Text("20").position(x: proxy.size.width / 3, y: proxy.size.height / 2)
                    Text("40").position(x: proxy.size.width * 2 / 3, y: proxy.size.height / 2)
                }
            }.monospacedDigit()
        }
        .font(.footnote)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tempo in Kilometern pro Stunde")
        .accessibilityValue("Rot 0, Orange 20, Gelb 40, Grün ab 60, Grau ohne Messwert")
        .accessibilityIdentifier("speedLegend")
    }

    private var unknown: some View {
        HStack {
            Circle().fill(SpeedScale.unknown.color).stroke(SpeedScale.outline)
                .frame(width: 12, height: 12)
            Text("Unbekannt")
        }
    }
}
