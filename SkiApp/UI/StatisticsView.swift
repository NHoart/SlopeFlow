import SwiftUI

struct StatisticsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var statistics: SkiStatistics?
    @State private var selected: SkiStatistics.Day.ID?
    @State private var allRides = false
    @State private var chart = ChartMetric.distance
    private let fromHistory: Bool

    init(day: SkiStatistics.Day.ID? = nil) {
        fromHistory = day != nil
        _selected = State(initialValue: day)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                IssueView()
                if let statistics {
                    if model.sessions.isEmpty {
                        ContentUnavailableView("Noch keine Fahrten", systemImage: "chart.bar",
                            description: Text("Hier erscheinen deine gespeicherten Abfahrten."))
                    } else {
                        dashboard(statistics)
                    }
                } else {
                    ProgressView("Fahrten auswerten …")
                }
            }.padding()
        }
        .background(SkiTheme.canvas.ignoresSafeArea())
        .navigationTitle(fromHistory ? "Tagesübersicht" : "Statistik")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: model.sessions) {
            let sessions = model.sessions
            let snapshot = await Task.detached(priority: .userInitiated) {
                SkiAnalyzer().statistics(sessions)
            }.value
            guard !Task.isCancelled else { return }
            statistics = snapshot
            if !snapshot.days.contains(where: { $0.id == selected }) { selected = snapshot.days.first?.id }
            if snapshot.days.isEmpty { allRides = true }
        }
    }

    @ViewBuilder private func dashboard(_ stats: SkiStatistics) -> some View {
        let day = allRides ? nil : stats.days.first { $0.id == selected }
        let values = day?.values ?? stats.all
        if !stats.days.isEmpty {
            Picker("Zeitraum", selection: $allRides) {
                Text("Tag").tag(false)
                Text("Alle Fahrten").tag(true)
            }.pickerStyle(.segmented)
        }
        if let day, let index = stats.days.firstIndex(where: { $0.id == day.id }) {
            HStack {
                Button { if index + 1 < stats.days.count { selected = stats.days[index + 1].id } } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44)
                }.disabled(index + 1 >= stats.days.count).accessibilityLabel("Älterer Tag")
                Spacer()
                Menu {
                    ForEach(stats.days) { option in
                        Button { selected = option.id } label: {
                            Text(option.date)
                            Text(option.id.zone)
                        }
                    }
                } label: {
                    Label(day.date, systemImage: "calendar").font(.headline)
                }.accessibilityIdentifier("statsDate")
                Spacer()
                Button { if index > 0 { selected = stats.days[index - 1].id } } label: {
                    Image(systemName: "chevron.right").frame(width: 44, height: 44)
                }.disabled(index == 0).accessibilityLabel("Neuerer Tag")
            }
        }
        if values.metrics.runCount > 0 || day?.runs.isEmpty == false {
            summary(values)
            chartSection(stats, day: day)
        } else {
            ContentUnavailableView("Keine Abfahrt erkannt", systemImage: "mountain.2",
                                   description: Text("Für diesen Zeitraum fehlen eindeutige Abfahrtsabschnitte."))
        }
        VStack(alignment: .leading, spacing: 8) {
            if let day {
                LabeledContent("Aufstieg im Lift · m", value: measurement(day.values.metrics.ascentM))
                Text("Ortszeit · \(day.id.zone)")
            }
            Text("Abfahrten zählen am Starttag. Strecke und Fahrzeit werden um Mitternacht aufgeteilt.")
            Text("Der Schnitt berücksichtigt nur Meter und Sekunden aus derselben gemessenen Bewegung. Die Spitze braucht drei bestätigende GPS-Werte. Kurven sind Schätzungen.")
            Text("„–“ bedeutet unbekannt. Teilwerte beziehen sich nur auf gemessene Abschnitte. Lücken, Pausen und Lifte werden nicht zur Fahrzeit addiert.")
        }.font(.footnote).foregroundStyle(.primary.opacity(0.8)).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func summary(_ stats: SkiStatistics.Values) -> some View {
        let m = stats.metrics
        let formatted = RideValues(m)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: typeSize.isAccessibilitySize ? 1 : 2)
        return VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 12) {
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
                layout {
                    heroValue(m.runCount == 1 ? "Abfahrt" : "Abfahrten", String(m.runCount), "statsCount")
                    heroValue("Strecke", formatted.distance == "–" ? "–" : formatted.distance + " km", "statsDistance")
                }
                if stats.incomplete {
                    Divider().overlay(.white.opacity(0.5))
                    let text = stats.partialCount > 0 ? "\(stats.partialCount) teilweise gemessen" : "Teilweise gemessen"
                    Label(text, systemImage: "location.slash").font(.subheadline)
                        .accessibilityIdentifier("statsPartial")
                }
            }
            .foregroundStyle(.white).padding(18)
            .background(LinearGradient(colors: [SkiTheme.heroTop, SkiTheme.heroBottom],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 22))
            LazyVGrid(columns: columns, spacing: 12) {
                metric("Höhenverlust", "arrow.down.right", formatted.descent, "m", stats.incompleteHeight, "statsHeight")
                metric("Fahrzeit", "timer", formatted.time, "", stats.incomplete, "statsTime")
                metric("Durchschnitt", "speedometer", formatted.average, "km/h", stats.incomplete, "statsAverage")
                metric("Bestätigte Spitze", "checkmark.circle", formatted.maximum, "km/h", stats.incompletePeak, "statsPeak")
            }
            HStack {
                Label("Kurven · geschätzt", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                Spacer()
                if stats.turns != nil && stats.incompleteTurns { Text("Teilwert").font(.caption) }
                Text(stats.turns.map(String.init) ?? "–").font(.title3.bold())
            }
            .padding().background(SkiTheme.surface, in: RoundedRectangle(cornerRadius: 16))
            .accessibilityElement(children: .combine).accessibilityIdentifier("statsTurns")
        }.monospacedDigit()
    }

    private func heroValue(_ title: String, _ value: String, _ id: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.subheadline)
            Text(value).font(.system(.title, design: .rounded, weight: .bold)).minimumScaleFactor(0.65)
        }.frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine).accessibilityIdentifier(id)
    }

    private func metric(_ title: String, _ icon: String, _ value: String, _ unit: String,
                        _ partial: Bool, _ id: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(title, systemImage: icon).font(.subheadline).foregroundStyle(SkiTheme.accent)
            Text(value == "–" || unit.isEmpty ? value : value + " " + unit)
                .font(.system(.title3, design: .rounded, weight: .semibold)).minimumScaleFactor(0.75)
            if value != "–" && partial { Text("Teilwert").font(.caption).foregroundStyle(SkiTheme.accent) }
        }.frame(maxWidth: .infinity, minHeight: 65, alignment: .leading)
            .padding(12).background(SkiTheme.surface, in: RoundedRectangle(cornerRadius: 16))
            .accessibilityElement(children: .combine).accessibilityIdentifier(id)
    }

    private enum ChartMetric: String, CaseIterable {
        case distance = "Strecke", height = "Höhe", time = "Fahrzeit"

        func value(_ metrics: Metrics) -> Double? {
            switch self {
            case .distance: metrics.distanceM > 0 ? metrics.distanceM : nil
            case .height: metrics.descentM
            case .time: metrics.rideSeconds > 0 ? metrics.rideSeconds : nil
            }
        }

        func label(_ value: Double?) -> String {
            guard let value else { return "–" }
            return self == .time ? duration(value.rounded()) : measurement(value) + " m"
        }
    }

    private func chartSection(_ stats: SkiStatistics, day: SkiStatistics.Day?) -> some View {
        let series = day?.runs ?? stats.days.map(\.values)
        let maximum = series.compactMap { chart.value($0.metrics) }.max() ?? 0
        return VStack(alignment: .leading, spacing: 14) {
            Text(day == nil ? "Nach Skitag" : "Nach Abfahrt").font(.headline)
            Picker("Diagramm", selection: $chart) {
                ForEach(ChartMetric.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            ForEach(series.indices, id: \.self) { i in
                let item = series[i]
                let value = chart.value(item.metrics)
                let partial = chart == .height ? item.incompleteHeight : item.incomplete
                let title = day == nil ? stats.days[i].date :
                    (item.metrics.runCount == 0 ? "Vom Vortag" : "Abfahrt \(i + 1)")
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(title)
                        Spacer()
                        Text((partial && value != nil ? "Teilwert · " : "") + chart.label(value)).monospacedDigit()
                    }.font(.subheadline)
                    if let value, maximum > 0 {
                        GeometryReader { area in
                            Capsule().fill(SkiTheme.accent.opacity(0.1))
                            Capsule().fill(SkiTheme.accent)
                                .frame(width: area.size.width * value / maximum)
                        }.frame(height: 9)
                    }
                }.accessibilityElement(children: .combine).accessibilityIdentifier("statsBar")
            }
        }
        .padding().background(SkiTheme.surface, in: RoundedRectangle(cornerRadius: 18))
    }
}

private extension SkiStatistics.Day {
    var date: String { skiDate(id.start, zone: id.zone, time: false) }
}
