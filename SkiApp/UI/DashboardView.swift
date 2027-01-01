import SwiftUI

struct DashboardView: View {
    @Environment(AppModel.self) private var model
    @State private var discard = false
    private var running: Bool { model.recording.state == .recording }

    @ScaledMetric(relativeTo: .largeTitle) private var timerSize = 56.0

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                let summary = model.lastRunSummary
                if model.issue == .startInterrupted { IssueView().font(.headline) }
                VStack(spacing: 12) {
                    if let summary {
                        runSummary(session: summary.session, metrics: summary.metrics)
                            .multilineTextAlignment(.center)
                        TurnTotal(report: summary.turns)
                        if summary.session.automaticPiste == true {
                            RidePisteMenu(session: summary.session)
                                .buttonStyle(.bordered).tint(.white)
                        }
                    } else {
                        Image(systemName: "mountain.2.fill").font(.system(size: 48))
                            .foregroundStyle(.white, .cyan).accessibilityHidden(true)
                        Text(status).font(.headline).multilineTextAlignment(.center)
                            .accessibilityIdentifier("status")
                        let live = model.estimate?.seconds.map(Double.init)
                        Text(duration(live ?? model.recording.elapsedSeconds))
                            .font(.system(size: timerSize, weight: .semibold, design: .rounded))
                            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.2)
                            .accessibilityIdentifier(live == nil ? "elapsed" : "liveRideTime")
                        if live != nil {
                            Text("Fahrzeit · GPS-Schätzung").font(.headline)
                            Text("Aufnahmedauer \(duration(model.recording.elapsedSeconds))")
                                .font(.subheadline).monospacedDigit()
                        } else {
                            Text("Aufnahmedauer").font(.subheadline)
                        }
                    }
                }
                .foregroundStyle(.white).padding(24).frame(maxWidth: .infinity)
                .background(
                    LinearGradient(
                        colors: [
                            SkiTheme.heroTop,
                            SkiTheme.heroBottom,
                        ], startPoint: .topTrailing, endPoint: .bottomLeading),
                    in: RoundedRectangle(cornerRadius: 28))
                if let piste = model.activePiste {
                    Label(piste.name, systemImage: "mountain.2").accessibilityIdentifier("activePiste")
                }
                controls.disabled(model.busy)
                if running && model.activityUnavailable {
                    Text("Live-Aktivität nicht verfügbar. Stoppe die Aufnahme hier in SlopeFlow.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let session = model.sessions.first {
                    PisteHistoryLink(session: session).buttonStyle(.bordered)
                }
                if let summary, summary.turns.descents.count > 1 || summary.turns.hasBreaks {
                    TurnBreakdown(report: summary.turns, start: summary.session.startedAt)
                        .padding(20).background(SkiTheme.surface, in: RoundedRectangle(cornerRadius: 22))
                }
                if model.issue != .startInterrupted { IssueView() }
                VStack(alignment: .leading, spacing: 16) {
                    let snapshot = model.recording
                    Label(
                        snapshot.signalText,
                        systemImage: snapshot.livePoint == nil ? "location.slash" : "location.fill"
                    )
                    .font(.headline).accessibilityIdentifier("signal")
                    if let summary, summary.turns.descents.count <= 1, !summary.turns.hasBreaks {
                        TurnExplanation(report: summary.turns)
                    }
                    if snapshot.access == .reduced {
                        Text("Reduzierte Genauigkeit · GPS-Punkte können fehlen.")
                            .foregroundStyle(.secondary)
                    }
                    if running || model.sessions.isEmpty {
                        Divider()
                        LabeledContent("Höhe · m", value: measurement(snapshot.livePoint?.altitudeM))
                        Divider()
                        LabeledContent(
                            "Geschwindigkeit · km/h",
                            value: measurement(snapshot.livePoint?.speedMps, factor: 3.6, digits: 1))
                    }
                    Text("Starte vor der Fahrt und stoppe im Stand. Unterwegs ist keine Bedienung nötig. Die Fahrzeit zählt nur Bewegung auf Abfahrten. Wartezeiten, bestätigte Stopps und GPS-Lücken bleiben außen vor.")
                        .font(.footnote).foregroundStyle(.secondary)
                }.padding(20)
                    .background(SkiTheme.surface, in: RoundedRectangle(cornerRadius: 22))
                    .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(SkiTheme.accent.opacity(0.13), lineWidth: 1) }
            }.padding()
        }
        .background(SkiTheme.canvas.ignoresSafeArea())
        .navigationTitle("Skitag")
        .alert("Sitzung verwerfen?", isPresented: $discard) {
            Button("Verwerfen", role: .destructive) {
                if let id = model.recording.sessionID { Task { await model.delete(id: id) } }
            }
            Button("Abbrechen", role: .cancel) {}
        }
    }

    private func speedText(_ speed: Double?) -> String {
        let value = measurement(speed, factor: 3.6, digits: 1)
        return value == "–" ? value : "\(value) km/h"
    }

    @ViewBuilder private func runSummary(session: SkiSession, metrics: Metrics) -> some View {
        VStack(spacing: 4) {
            Label("Letzte Fahrt", systemImage: "checkmark.circle").font(.headline)
            if metrics.runCount > 0 && (!session.gaps.isEmpty || session.legs.count > 1) {
                Text("Teilwerte · GPS-Lücken").font(.subheadline)
            }
            Text(skiDate(session.startedAt, zone: session.timeZoneID)).font(.subheadline)
        }
        VStack(spacing: 4) {
            Text("Fahrzeit · GPS-Schätzung").font(.headline)
            Text(rideTime(metrics))
                .font(.system(.largeTitle, design: .rounded, weight: .bold)).monospacedDigit()
                .accessibilityIdentifier("summaryRideTime")
            if let end = session.endedAt {
                Text("Aufnahmedauer \(duration(session.elapsed(until: end)))")
                    .font(.subheadline).monospacedDigit().accessibilityIdentifier("summaryRecordingTime")
            }
        }
        VStack(spacing: 4) {
            Text("Höchstgeschwindigkeit (bestätigt)").font(.headline)
            Text(speedText(metrics.confirmedMaxMps))
                .font(.headline).monospacedDigit()
                .accessibilityIdentifier("summaryMaximum")
        }
        VStack(spacing: 4) {
            Text("Durchschnitt")
            Text(speedText(metrics.averageMps))
                .monospacedDigit().accessibilityIdentifier("summaryAverage")
        }
        .font(.headline)
        if metrics.confirmedMaxMps == nil {
            Text("Für eine bestätigte Höchstgeschwindigkeit fehlen drei zuverlässige GPS-Werte in Folge auf einer Abfahrt.")
                .font(.footnote).accessibilityIdentifier("summaryExplanation")
        }
    }

    private var status: String {
        switch model.recording.state {
        case .idle: "Bereit zum Start"
        case .recording: "Aufnahme läuft"
        case .interrupted: "Aufnahme unterbrochen"
        case .failed: "Fehler beim Speichern oder Laden"
        case .requesting: "Wird vorbereitet …"
        case .stopping: "Wird gespeichert …"
        }
    }

    @ViewBuilder private var controls: some View {
        if !model.loaded {
            if model.issue != nil {
                Button("Erneut laden") { Task { await model.restore() } }
            } else {
                ProgressView()
            }
        } else if model.recording.state == .interrupted {
            mainButton("Fortsetzen", "resume", "play.fill") { await model.resume() }
            Button("Am letzten Speicherpunkt beenden") { Task { await model.stop() } }
                .buttonStyle(.bordered).controlSize(.large).accessibilityIdentifier("finish")
            Button("Sitzung verwerfen", role: .destructive) { discard = true }
        } else if model.recording.state == .failed {
            mainButton("Speichern wiederholen", "retry", "arrow.clockwise") { await model.stop() }
        } else if model.recording.state == .requesting || model.recording.state == .stopping {
            ProgressView()
        } else if running {
            mainButton("Stopp", "stop", "stop.fill") { await model.stop() }
        } else {
            if !model.pistes.isEmpty {
                PisteMenu(selectedID: model.nextPisteID, select: model.selectNextPiste, forNextRide: true)
                    .buttonStyle(.bordered)
            }
            mainButton("Start", "start", "play.fill") { await model.start() }
        }
    }

    private func mainButton(
        _ title: String, _ id: String, _ symbol: String,
        action: @escaping @MainActor () async -> Void
    ) -> some View {
        Button {
            Task { await action() }
        } label: {
            Label(title, systemImage: symbol).font(.title2.bold())
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 54)
        }
        .buttonStyle(.borderedProminent).controlSize(.large)
        .tint(running ? SkiTheme.danger : SkiTheme.action)
        .accessibilityIdentifier(id)
    }
}

func rideTime(_ metrics: Metrics?) -> String {
    guard let seconds = metrics?.rideSeconds, seconds > 0 else { return "–" }
    return duration(seconds.rounded())
}

func duration(_ interval: TimeInterval) -> String {
    let seconds = Int(max(0, interval))
    return String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
}

struct IssueView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if let issue = model.issue {
            Label(message(issue), systemImage: "exclamationmark.triangle").foregroundStyle(.red)
        }
    }
    private func message(_ issue: RecordingIssue) -> String {
        switch issue {
        case .storage: "Speicherfehler. Bitte freien Speicher prüfen und erneut versuchen."
        case .corruptData: "Eine Datei ist beschädigt oder hat ein unbekanntes Format. Sie bleibt erhalten."
        case .permission: "Standortzugriff fehlt. Prüfe die Ortungsdienste in den iPhone-Einstellungen."
        case .unavailable: "Die Aufnahmequelle ist nicht verfügbar."
        case .invalidState: "Diese Aktion ist derzeit nicht möglich."
        case .startInterrupted: "Start abgebrochen. Lass SlopeFlow bis zum Aufnahmestart geöffnet und starte erneut."
        }
    }
}

extension RecordingSnapshot {
    var livePoint: TrackPoint? {
        guard state == .recording, signal == .valid, access == .precise || access == .reduced else {
            return nil
        }
        return lastPoint
    }

    var signalText: String {
        switch access {
        case .denied: return "Standortzugriff abgelehnt"
        case .restricted: return "Standortzugriff eingeschränkt"
        case .unavailable: return "Standort nicht verfügbar"
        default: break
        }
        guard state == .recording else { return "GPS inaktiv" }
        if access == .undetermined { return "Nur Zeitaufnahme · GPS inaktiv" }
        if signal == .lost { return "GPS-Signal verloren · Suche läuft" }
        return livePoint == nil ? "Suche GPS-Signal …" : "GPS-Signal vorhanden"
    }
}
