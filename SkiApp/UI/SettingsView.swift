import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("appearance") private var appearance = "system"
    @State private var confirm = false
    var body: some View {
        Form {
            Section("Anzeige") {
                Picker("Darstellung", selection: $appearance) {
                    Text("System").tag("system")
                    Text("Hell").tag("light")
                    Text("Dunkel").tag("dark")
                }
                .accessibilityIdentifier("appearance")
                LabeledContent("Metrisch", value: "km · km/h · m")
            }.skiRowBackground()
            Section {
                NavigationLink {
                    RecordingShortcutGuide()
                } label: {
                    Label("Siri und Rückseite tippen", systemImage: "hand.tap")
                }
                .accessibilityIdentifier("recordingShortcuts")
            }.skiRowBackground()
            Section {
                Toggle(isOn: Binding(get: { model.skiDayEnabled }, set: model.setSkiDay)) {
                    Label("Skitagmodus", systemImage: "figure.skiing.downhill")
                    Text("10:00–16:00 Uhr · täglich")
                }
                .accessibilityIdentifier("skiDay")
                if model.skiDayEnabled {
                    Text(model.skiDayStatus)
                        .accessibilityIdentifier("skiDayStatus")
                }
            } footer: {
                if model.skiDayEnabled {
                    Text("Die Karte folgt der Ortszeit. GPS startet erst mit dem Countdown. Eine laufende Fahrt endet nur per Stopp. iOS kann Entsperren verlangen oder die Karte später ausblenden. Fehlt sie, öffne SlopeFlow und tippe auf „Start“. Öffne die App regelmäßig zur Planung.")
                        .foregroundStyle(.primary)
                }
            }.skiRowBackground()
            Section("Lokaler Speicher") {
                Text(
                    "Alle Sitzungen bleiben auf diesem iPhone. Die optionale Satellitenansicht lädt den Kartenausschnitt über Apple Karten."
                )
                NavigationLink("Meine Pisten") { PisteManagementView() }
                    .accessibilityIdentifier("managePistes")
                LabeledContent("Sitzungen", value: String(model.sessions.count))
                Button("Alle Sitzungen löschen", role: .destructive) { confirm = true }
                    .accessibilityIdentifier("deleteAll")
                    .disabled(model.sessions.isEmpty || model.busy || model.recording.sessionID != nil)
                if model.recording.sessionID != nil { Text("Bitte zuerst die Aufnahme beenden.") }
            }.skiRowBackground()
            IssueView()
        }.skiListBackground().navigationTitle("Einstellungen")
            .alert("Alle Sitzungen löschen?", isPresented: $confirm) {
                Button("Alle löschen", role: .destructive) { Task { await model.deleteAll() } }
                Button("Abbrechen", role: .cancel) {}
            } message: {
                Text("Alle Sitzungen werden dauerhaft gelöscht. Pisten mit GPS-Spuren, Markierungen und Notizen bleiben unter „Meine Pisten“ erhalten.")
            }
    }
}

private struct RecordingShortcutGuide: View {
    var body: some View {
        List {
            Section("Sag Siri") {
                Text("„Aufnahme mit SlopeFlow starten“")
                Text("„Aufnahme mit SlopeFlow stoppen“")
            }.skiRowBackground()
            Section("Dreimal tippen einrichten") {
                Text("1. Öffne „Kurzbefehle“ und tippe auf +. Wähle bei Bedarf „Bearbeiten“. Füge die Aktion „SlopeFlow Aufnahme umschalten“ hinzu. Speichere den Kurzbefehl als „Skitag“.")
                Text("2. Öffne die iPhone-Einstellungen → Bedienungshilfen → Tippen → Auf Rückseite tippen → Dreimal tippen. Wähle „Skitag“.")
            }.skiRowBackground()
            Section("Nur im Stand bedienen") {
                Text("Dreimal tippen startet den 5-Sekunden-Countdown. Währenddessen bricht es den Start ab. Bei laufender Aufnahme stoppt und speichert es die Fahrt, auch in einer Pause.")
                Text("Erlaube den Standort beim Verwenden. iOS öffnet SlopeFlow und kann Entsperren verlangen. Der Kurzbefehl läuft lokal. Siri kann Internet benötigen.")
            }.skiRowBackground()
        }.skiListBackground()
        .navigationTitle("Siri und Rückseite tippen")
        .navigationBarTitleDisplayMode(.inline)
    }
}
