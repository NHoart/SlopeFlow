import SwiftUI

func skiDate(_ date: Date, zone: String, time: Bool = true, seconds: Bool = false) -> String {
    var format = Date.FormatStyle(date: .abbreviated, time: time ? (seconds ? .standard : .shortened) : .omitted)
    format.locale = Locale(identifier: "de_CH")
    format.timeZone = TimeZone(identifier: zone) ?? .gmt
    return date.formatted(format)
}

func measurement(_ value: Double?, factor: Double = 1, digits: Int = 0) -> String {
    guard let value, (value * factor).isFinite else { return "–" }
    return (value * factor).formatted(
        .number.precision(.fractionLength(digits)).locale(Locale(identifier: "de_DE")))
}

struct MetricsView: View {
    let metrics: Metrics

    var body: some View {
        let values = RideValues(metrics)
        Section("Abfahrten") {
            LabeledContent("Anzahl", value: metrics.runCount > 0 ? String(metrics.runCount) : "–")
            LabeledContent("Fahrzeit", value: values.time)
            LabeledContent("Strecke · km", value: values.distance)
            LabeledContent("Abstieg · m", value: values.descent)
            LabeledContent("Schnitt · km/h", value: values.average)
            LabeledContent(
                "Höchstgeschwindigkeit (bestätigt) · km/h", value: values.maximum)
        }.skiRowBackground()
        Section("Lift") {
            LabeledContent("Aufstieg · m", value: measurement(metrics.ascentM))
        }.skiRowBackground()
    }
}

private extension DaySummary {
    struct Key: Hashable {
        let start: Date
        let zone: String
    }

    var key: Key { Key(start: dayStart, zone: timeZoneID) }
}

struct RideTimeLabel: View {
    @Environment(AppModel.self) private var model
    let sessionID: UUID

    var body: some View {
        Label("Fahrzeit \(rideTime(model.analysis(for: sessionID)?.metrics))", systemImage: "timer")
            .monospacedDigit().foregroundStyle(.secondary)
    }
}

struct HistoryGroup: Identifiable {
    let id: UUID?
    let title: String
    let sessions: [SkiSession]

    // AppModel supplies alphabetical pistes and newest-first sessions.
    static func grouped(_ sessions: [SkiSession], pistes: [Piste]) -> [Self] {
        let known = Set(pistes.map(\.id))
        let buckets = Dictionary(grouping: sessions) { ride in
            ride.pisteID.flatMap { known.contains($0) ? $0 : nil }
        }
        var groups = pistes.compactMap { piste in
            buckets[piste.id].map { Self(id: piste.id, title: piste.name, sessions: $0) }
        }
        if let unassigned = buckets[nil] {
            groups.append(Self(id: nil, title: "Ohne Piste", sessions: unassigned))
        }
        return groups
    }
}

struct HistoryView: View {
    private struct Destination: Hashable { let sessionID: UUID }
    @State private var byPiste = true
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            IssueView()
            Section {
                NavigationLink {
                    PisteHistoryIndex()
                } label: {
                    Label("Meine Pisten", systemImage: "mountain.2")
                        .font(.headline)
                }.accessibilityIdentifier("pisteHistory")
            }.skiRowBackground()
            if model.sessions.isEmpty && model.issue == nil {
                ContentUnavailableView(
                    "Noch keine Sitzungen", systemImage: "mountain.2",
                    description: Text("Beendete Aufnahmen erscheinen hier."))
                    .skiRowBackground()
            }
            if !model.days.isEmpty {
                Section("Tage") {
                    ForEach(model.days, id: \.key) { day in
                        NavigationLink {
                            StatisticsView(day: .init(start: day.dayStart, zone: day.timeZoneID))
                        } label: {
                            Label(
                                skiDate(day.dayStart, zone: day.timeZoneID, time: false),
                                systemImage: "calendar"
                            )
                            .font(.headline)
                        }.accessibilityIdentifier("day")
                    }
                }.skiRowBackground()
            }
            if byPiste {
                ForEach(HistoryGroup.grouped(model.sessions, pistes: model.pistes)) { group in
                    Section {
                        rows(group.sessions)
                    } header: {
                        Text(group.title).textCase(nil).accessibilityAddTraits(.isHeader)
                    }.skiRowBackground()
                }
            } else if !model.sessions.isEmpty {
                Section("Sitzungen") { rows(model.sessions) }.skiRowBackground()
            }
        }
        .skiListBackground()
        .navigationTitle("Meine Fahrten")
        .navigationDestination(for: Destination.self) { target in
            DetailView(id: target.sessionID)
        }
        .toolbar {
            if !model.sessions.isEmpty {
                Menu {
                    Picker("Sortierung", selection: $byPiste) {
                        Text("Nach Piste").tag(true)
                        Text("Chronologisch").tag(false)
                    }
                } label: {
                    Label("Fahrten sortieren", systemImage: "arrow.up.arrow.down")
                }.accessibilityIdentifier("historyOrder")
            }
        }
    }

    private func rows(_ sessions: [SkiSession]) -> some View {
        ForEach(sessions) { session in
            NavigationLink(value: Destination(sessionID: session.id)) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(session.historyTitle).font(.headline)
                    RideTimeLabel(sessionID: session.id)
                }.padding(.vertical, 6)
            }.accessibilityIdentifier("session")
        }
    }
}
