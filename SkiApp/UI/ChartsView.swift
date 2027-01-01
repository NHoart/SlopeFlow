import Charts
import SwiftUI

struct SeriesPoint: Identifiable {
    let id: UUID
    let seconds: Double
    let value: Double
    let series: Int
    let isolated: Bool

    static func plot(_ legs: [[TrackPoint]], from start: Date, value: (TrackPoint) -> Double?) -> [Self] {
        var result: [Self] = []
        var series = 0
        for leg in legs {
            var connected = false
            for (index, point) in leg.enumerated() {
                guard let y = value(point), y.isFinite else {
                    connected = false
                    continue
                }
                if !connected { series += 1 }
                let last = index + 1 == leg.count || value(leg[index + 1])?.isFinite != true
                result.append(
                    Self(
                        id: point.id, seconds: point.timestamp.timeIntervalSince(start),
                        value: y, series: series, isolated: !connected && last))
                connected = true
            }
        }
        return result
    }
}

struct ChartsView: View {
    let legs: [[TrackPoint]]
    let start: Date
    let end: Date

    var body: some View {
        plot("Höhe · m", color: SkiTheme.altitude, value: { $0.altitudeM })
        plot("Geschwindigkeit · km/h", color: SkiTheme.accent, value: { $0.speedMps.map { $0 * 3.6 } })
    }

    private func plot(_ title: String, color: Color, value: (TrackPoint) -> Double?) -> some View {
        let data = SeriesPoint.plot(legs, from: start, value: value)
        let span = max(1, end.timeIntervalSince(start))
        let divisor = span >= 3600 ? 3600.0 : span >= 180 ? 60.0 : 1.0
        let axis = span >= 3600 ? "Stunden" : span >= 180 ? "Minuten" : "Sekunden"
        return VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            if data.isEmpty {
                Text("Keine Messwerte").foregroundStyle(.secondary)
            } else {
                Chart(data) { point in
                    if point.isolated {
                        PointMark(x: .value(axis, point.seconds / divisor), y: .value(title, point.value))
                            .foregroundStyle(color)
                    } else {
                        LineMark(
                            x: .value(axis, point.seconds / divisor), y: .value(title, point.value),
                            series: .value("Abschnitt", point.series))
                            .foregroundStyle(color)
                    }
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .chartXScale(domain: 0...(span / divisor))
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
                .chartYAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
                .chartXAxisLabel(axis + " seit Beginn")
                .frame(height: 180)
                .accessibilityLabel(title)
            }
        }.padding(.vertical, 8)
    }
}
