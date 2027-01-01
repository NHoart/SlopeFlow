import SwiftUI

struct DetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var confirm = false
    @State private var creatingPiste = false
    let id: UUID
    var fromPisteHistory = false

    var body: some View {
        List {
            if let session = model.sessions.first(where: { $0.id == id }), let end = session.endedAt {
                let legs = session.legs
                let analysis = model.analysis(for: id)
                Section("Sitzung") {
                    LabeledContent("Fahrzeit · GPS-Schätzung", value: rideTime(analysis?.metrics))
                        .font(.headline).accessibilityIdentifier("detailRideTime")
                    LabeledContent("Beginn", value: skiDate(session.startedAt, zone: session.timeZoneID))
                    LabeledContent("Ende", value: skiDate(end, zone: session.timeZoneID))
                    LabeledContent("Aufnahmedauer", value: duration(session.elapsed(until: end)))
                    LabeledContent("Unterbrechungen", value: String(session.gaps.count))
                }.skiRowBackground()
                PisteSection(creating: $creatingPiste, session: session)
                if !fromPisteHistory {
                    PisteHistoryLink(session: session).skiRowBackground()
                }
                IssueView()
                if legs.isEmpty {
                    Label("Keine GPS-Auswertung verfügbar.", systemImage: "location.slash")
                        .foregroundStyle(.secondary)
                } else {
                    Section("GPS-Route") {
                        SpeedRouteView(legs: legs, segments: analysis?.segments ?? [], overrides: session.overrides)
                        if legs.count > 1 { Text("Lücken sind ausgespart.").font(.footnote) }
                    }.skiRowBackground()
                    Section("Messverlauf") {
                        ChartsView(legs: legs, start: session.startedAt, end: end)
                    }.skiRowBackground()
                }
                if let analysis {
                    if !analysis.segments.isEmpty {
                        if analysis.metrics.runCount > 0 && (!session.gaps.isEmpty || legs.count > 1) {
                            Text("Teilwerte · GPS-Lücken bleiben bei der Auswertung offen.")
                                .font(.footnote).skiRowBackground()
                        }
                        MetricsView(metrics: analysis.metrics)
                    }
                    if model.recording.state == .idle,
                        let report = TurnEstimator.report(for: session, analysis: analysis) {
                        Section {
                            TurnTotal(report: report)
                            TurnBreakdown(report: report, start: session.startedAt)
                        }.skiRowBackground()
                    }
                    if !analysis.segments.isEmpty {
                        CorrectionView(session: session, segments: analysis.segments)
                    } else if !legs.isEmpty {
                        Text("Keine Abschnittsauswertung verfügbar.")
                        ForEach(session.overrides, id: \.startPointID) { entry in
                            LabeledContent("Manuelle Zuordnung", value: entry.kind.title)
                                .accessibilityIdentifier("manualOverride")
                        }
                    }
                }
                Button("Sitzung löschen", role: .destructive) { confirm = true }
                    .disabled(model.busy || model.recording.sessionID != nil)
                    .accessibilityIdentifier("delete")
                    .skiRowBackground()
                if model.recording.sessionID != nil { Text("Bitte zuerst die Aufnahme beenden.") }
            }
        }.skiListBackground().navigationTitle("Details").navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $creatingPiste) { PisteEditor(target: .create(id)) }
            .alert("Sitzung löschen?", isPresented: $confirm) {
                Button("Löschen", role: .destructive) {
                    Task {
                        await model.delete(id: id)
                        if !model.sessions.contains(where: { $0.id == id }) { dismiss() }
                    }
                }
                Button("Abbrechen", role: .cancel) {}
            } message: {
                Text("Die Sitzung und ihre GPS-Daten werden dauerhaft entfernt. Separat gespeicherte Pisten mit GPS-Spuren, Markierungen und Notizen bleiben erhalten.")
            }
    }
}
