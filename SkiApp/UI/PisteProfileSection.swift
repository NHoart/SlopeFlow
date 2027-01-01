import SwiftUI

struct PisteProfileSection: View {
    let profile: PisteProfile
    @State private var expanded = false

    private var status: String {
        if profile.traces.isEmpty { return "Nicht verfügbar" }
        if profile.complete.isEmpty { return "Vorläufig · Teilweise gemessen" }
        return profile.isProvisional ? "Vorläufig" : "Typische Abfahrt"
    }

    var body: some View {
        let count = profile.samples.count
        Section {
            DisclosureGroup(isExpanded: $expanded) {
                NavigationLink {
                    PisteGeometryView(pisteID: profile.pisteID)
                } label: {
                    Label("Draufsicht", systemImage: "map")
                }.accessibilityIdentifier("openPisteGeometry")
                if !profile.partial.isEmpty {
                    Text(partialCoverage)
                        .font(.subheadline)
                        .accessibilityIdentifier("profileCoverage")
                    if profile.complete.isEmpty {
                        Text(count == 0
                             ? "Nur GPS-Verlauf. Für Fahrzeit und Strecke fehlen genügend sichere Bewegungsmessungen."
                             : "Nur Teilwerte für gemessene Bewegung. Lücken und Pausen zählen nicht mit. Die Gewichtung berücksichtigt GPS-Genauigkeit und Zeitabdeckung.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else {
                        Text("Die Kennzahlen beruhen nur auf vollständigen Abfahrten. Teilspuren siehst du in der Draufsicht.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if count > 0 {
                    metric("Fahrzeit", time, "min:s", count, "profileTime")
                    metric("Strecke", measurement(profile.medianDistanceM), "m", count, "profileDistance")
                    metric("Höhenverlust", measurement(profile.medianDescentM), "Hm",
                           profile.traces.compactMap(\.descentM).count, "profileDescent")
                    metric("Durchschnitt", measurement(profile.averageMps, factor: 3.6, digits: 1),
                           "km/h", count, "profileSpeed")
                    let turns = profile.medianTurns?.rounded()
                    metric("Kurven (Median, geschätzt)", measurement(turns), turns == 1 ? "Kurve" : "Kurven",
                           profile.complete.compactMap(\.turns).count, "profileTurns")
                }
                let partialTurns = profile.traces.compactMap(\.partialTurns)
                if !partialTurns.isEmpty {
                    let runs = partialTurns.count == 1 ? "1 Abfahrt" : "\(partialTurns.count) Abfahrten"
                    let sum = partialTurns.reduce(0, +)
                    let bends = sum == 1 ? "1 Kurve" : "\(sum) Kurven"
                    Text("Teilwerte aus \(runs) · insgesamt \(bends) erkannt. Diese Schätzungen zählen nicht zum Median.")
                        .font(.subheadline)
                        .accessibilityIdentifier("profilePartialTurns")
                }
                if count > 0 {
                    Text(profile.complete.isEmpty
                         ? "Fahrzeit und Strecke sind gewichtete Mediane. Der Schnitt teilt die gewichtete Strecke durch die gewichtete Fahrzeit. „–“ bedeutet, dass ein Wert fehlt."
                         : "Fahrzeit, Strecke, Höhenmeter und Kurven sind Medianwerte. Die Fahrzeit zählt nur Bewegung auf Abfahrten. Der Schnitt ist die Gesamtstrecke aller vollständigen Abfahrten geteilt durch ihre gesamte Fahrzeit. „–“ bedeutet, dass ein Wert fehlt.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if profile.uncertainBounds {
                    Text("Start und Ziel sind nur aus einem Teil der gespeicherten GPS-Spur abgeleitet.")
                        .font(.footnote)
                }
                if !profile.excluded.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Ausgeschlossene Aufnahmen").font(.headline)
                        ForEach(PisteProfile.Exclusion.allCases, id: \.self) { reason in
                            let number = profile.excluded.values.filter { $0 == reason }.count
                            if number > 0 {
                                Text("\(number) × \(reason.description)")
                            }
                        }
                    }.font(.subheadline)
                }
                Text("Im Stand ansehen. Vergleichbare Abfahrten mit einem Liftaufstieg dazwischen zählen einzeln. Start, Ziel und Verlauf müssen in Fahrtrichtung zusammenpassen. Ohne vermessene Pistenränder bleibt die Vollständigkeit eine Schätzung.")
                    .font(.footnote).foregroundStyle(.secondary)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Pistenprofil", systemImage: "mountain.2").font(.headline)
                    Text(status).font(.subheadline)
                    Text(coverage)
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }
        }.skiRowBackground()
    }

    private var partialCoverage: String {
        let values = profile.partial.compactMap { $0.evidence?.timeCoverage }
        let low = Int(((values.min() ?? 0) * 100).rounded(.down))
        let high = Int(((values.max() ?? 0) * 100).rounded(.down))
        let range = low == high ? "\(low)" : "\(low)–\(high)"
        return "\(values.count) teilweise gemessen · \(range) % Zeitabdeckung je Teilspur (ohne erkannte Pausen)"
    }

    private var coverage: String {
        let included = profile.includedSessionCount
        if profile.traces.count > included {
            let recordings = profile.sessionCount == 1
                ? "1 Aufnahme" : "\(included) von \(profile.sessionCount) Aufnahmen"
            return "\(profile.traces.count) Abfahrten · \(recordings) berücksichtigt"
        }
        return switch profile.sessionCount {
        case 0: "Noch keine Aufnahmen"
        case 1: profile.traces.isEmpty ? "1 Aufnahme ausgeschlossen" : "1 Aufnahme berücksichtigt"
        default: "\(included) von \(profile.sessionCount) Aufnahmen berücksichtigt"
        }
    }

    private var time: String {
        guard let seconds = profile.medianSeconds else { return "–" }
        let rounded = Int(seconds.rounded())
        return String(format: "%d:%02d", rounded / 60, rounded % 60)
    }

    private func metric(
        _ title: String, _ value: String, _ unit: String, _ count: Int, _ identifier: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(profile.complete.isEmpty && count > 0 ? "\(title) · Teilwert" : title).font(.subheadline)
            Text("\(value) \(unit)").font(.title3.bold()).monospacedDigit()
            Text(count == 1 ? "1 Abfahrt" : "\(count) Abfahrten").font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }
}

private extension PisteProfile.Exclusion {
    var description: String {
        switch self {
        case .noGPS: "Keine GPS-Punkte"
        case .gaps: "GPS-Lücke oder Unterbrechung"
        case .noDescent: "Keine Abfahrt zugeordnet"
        case .multiple: "Mehrere oder getrennte Abfahrten"
        case .incomplete: "Zu kurz oder keine eindeutige Abfahrt"
        case .quality: "GPS zu ungenau oder zu wenige Messungen"
        case .route: "Start, Ziel oder Verlauf nicht vergleichbar"
        case .duration: "Stark abweichende Fahrzeit"
        }
    }
}
