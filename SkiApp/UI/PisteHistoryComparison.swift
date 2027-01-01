import SwiftUI

struct RideValues {
    let time: String
    let distance: String
    let descent: String
    let average: String
    let maximum: String

    init(_ metrics: Metrics) {
        time = rideTime(metrics)
        distance = measurement(metrics.distanceM > 0 ? metrics.distanceM : nil, factor: 0.001, digits: 2)
        descent = measurement(metrics.descentM)
        average = measurement(metrics.averageMps, factor: 3.6, digits: 1)
        maximum = measurement(metrics.confirmedMaxMps, factor: 3.6, digits: 1)
    }
}

struct RideSelection: Equatable {
    let a: UUID
    let b: UUID

    init?(rides: [SkiSession], focus: UUID?, other: UUID? = nil) {
        guard let first = rides.first(where: { $0.id == focus }) ?? rides.first,
            let second = rides.first(where: { $0.id == other && $0.id != first.id })
                ?? rides.first(where: { $0.id != first.id })
        else { return nil }
        a = first.id
        b = second.id
    }
}

struct PisteHistoryComparison: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selection: RideSelection?
    let pisteID: UUID
    let focus: UUID?

    var body: some View {
        let rides = model.sessions(for: pisteID)
        let pair = RideSelection(rides: rides, focus: selection?.a ?? focus, other: selection?.b)
        List {
            if model.recording.state != .idle {
                Text("Bitte erst nach Ende der Aufnahme im Stand vergleichen.")
            } else if let piste = model.piste(id: pisteID), let pair,
                let a = rides.first(where: { $0.id == pair.a }),
                let b = rides.first(where: { $0.id == pair.b }),
                let first = model.analysis(for: a.id), let second = model.analysis(for: b.id)
            {
                Section {
                    Text(piste.name).font(.headline)
                    choice("A", a, first, rides, excluding: b.id) { id in
                        selection = RideSelection(rides: rides, focus: id, other: b.id)
                    }
                    choice("B", b, second, rides, excluding: a.id) { id in
                        selection = RideSelection(rides: rides, focus: a.id, other: id)
                    }
                }.skiRowBackground()
                let left = RideValues(first.metrics)
                let right = RideValues(second.metrics)
                Section {
                    metric("Fahrzeit", left.time, right.time)
                    metric("Strecke · km", left.distance, right.distance)
                    metric("Höhenverlust · m", left.descent, right.descent)
                    metric("Durchschnitt · km/h", left.average, right.average)
                    metric("Höchstgeschwindigkeit (bestätigt) · km/h", left.maximum, right.maximum)
                } header: {
                    Text("Abfahrten")
                } footer: {
                    Text("Die Fahrzeit schätzt die Bewegung auf zugeordneten Abfahrten. Der Schnitt berücksichtigt nur die dabei gemessene Strecke. „–“ bedeutet, dass ein Wert fehlt oder unbestätigt ist.")
                }.skiRowBackground()
                Section("GPS-Spuren · jeweils eigener Maßstab") {
                    route("A", a, first)
                    route("B", b, second)
                }.skiRowBackground()
            } else {
                Text("Für den Vergleich fehlen zwei Fahrten auf derselben Piste.")
            }
        }
        .onChange(of: pair, initial: true) { _, value in selection = value }
        .skiListBackground()
        .navigationTitle("Vergleich")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func choice(
        _ slot: String, _ ride: SkiSession, _ analysis: Analysis, _ rides: [SkiSession],
        excluding other: UUID, select: @escaping (UUID) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            let title = "Fahrt \(slot) · \(ride.historyTitle)"
            if rides.count > 2 {
                Menu {
                    ForEach(rides.filter { $0.id != other }) { option in
                        Button(option.historyTitle) { select(option.id) }
                    }
                } label: {
                    Label(title, systemImage: "chevron.up.chevron.down")
                        .multilineTextAlignment(.leading).frame(minHeight: 44)
                }.accessibilityIdentifier("choose\(slot)")
            } else {
                Text(title)
            }
            let notes = Self.notes(ride, analysis: analysis)
            if !notes.isEmpty {
                Text(notes.joined(separator: " "))
                    .font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("notes\(slot)")
            }
        }
    }

    static func notes(_ ride: SkiSession, analysis: Analysis) -> [String] {
        var result: [String] = []
        if !ride.gaps.isEmpty || ride.legs.count > 1 {
            result.append("GPS-Lücken sind ausgespart.")
        }
        if ride.points.isEmpty {
            result.append("Keine GPS-Punkte.")
        } else if analysis.metrics.rideSeconds == 0 {
            result.append(analysis.segments.contains { $0.effective == .descent }
                          ? "Keine verlässliche Fahrzeit verfügbar." : "Keine Abschnitte als Abfahrt zugeordnet.")
        } else if analysis.segments.contains(where: { $0.effective == .unknown }) {
            result.append("Einzelne Abschnitte sind nicht zugeordnet.")
        }
        return result
    }

    private func metric(_ title: String, _ left: String, _ right: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
            layout {
                Text("A  \(left)").frame(maxWidth: .infinity, alignment: .leading)
                Text("B  \(right)").frame(maxWidth: .infinity, alignment: .leading)
            }.font(.headline).monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue("Fahrt A, \(left == "–" ? "nicht verfügbar" : left). Fahrt B, \(right == "–" ? "nicht verfügbar" : right)")
    }

    private func route(_ slot: String, _ ride: SkiSession, _ analysis: Analysis) -> some View {
        VStack(alignment: .leading) {
            Text("Fahrt \(slot) · \(ride.historyTitle)").font(.headline)
            SpeedRouteView(legs: ride.legs, segments: analysis.segments, overrides: ride.overrides)
                .id(ride.id)
        }
    }
}
