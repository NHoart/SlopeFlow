import SwiftUI

/// The store owns the queue. Only the active scene may present a question,
/// and an external start always takes priority over an unanswered sheet.
struct PisteChoicePresentation: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @State private var showing = false

    func body(content: Content) -> some View {
        let available = model.loaded && model.recording.state == .idle && model.pendingPisteSession != nil
        let ready = available && phase == .active && !model.busy
        return content
            .onChange(of: ready, initial: true) { _, ready in
                if ready { showing = true }
            }
            .onChange(of: available) { _, available in
                if !available { showing = false }
            }
            .sheet(isPresented: $showing) {
                if let session = model.pendingPisteSession {
                    PisteChoice(session: session)
                        .id(session.id)
                        .interactiveDismissDisabled()
                }
            }
    }
}

private struct PisteChoice: View {
    @Environment(AppModel.self) private var model
    @State private var creating = false
    @State private var failed = false
    let session: SkiSession

    var body: some View {
        choices
            .onChange(of: model.issue) { _, issue in
                if issue == .storage { failed = true }
            }
            .alert("Auswahl konnte nicht gespeichert werden", isPresented: $failed) {
                Button("OK") {}
            } message: {
                Text("Die Abfahrt ist gespeichert. Prüfe den freien Speicher und versuche die Zuordnung erneut.")
            }
    }

    @ViewBuilder private var choices: some View {
        if creating {
            PisteEditor(target: .create(session.id)) { creating = false }
        } else {
            NavigationStack {
                List {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Abfahrt gespeichert", systemImage: "checkmark.circle.fill")
                                .font(.headline).foregroundStyle(SkiTheme.accent)
                            Text(skiDate(session.startedAt, zone: session.timeZoneID, seconds: true))
                            Text(model.pistes.isEmpty
                                 ? "Du hast noch keine Piste gespeichert."
                                 : "Die Piste wurde nicht eindeutig erkannt.")
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("pisteQuestion")
                    }.skiRowBackground()

                    IssueView()
                    Section {
                        Button { creating = true } label: {
                            Label("Neue Piste", systemImage: "plus.circle").frame(minHeight: 44)
                        }
                        .accessibilityIdentifier("newPisteChoice")
                        Button { choose(nil) } label: {
                            Label("Ohne Piste", systemImage: "minus.circle").frame(minHeight: 44)
                        }
                        .accessibilityHint("Die Fahrt bleibt ohne Zuordnung. Du kannst sie später ändern.")
                        .accessibilityIdentifier("noPisteChoice")
                    }.skiRowBackground()

                    if !model.pistes.isEmpty {
                        Section("Gespeicherte Pisten") {
                            ForEach(model.pistes) { piste in
                                Button { choose(piste.id) } label: {
                                    Label(piste.name, systemImage: "mountain.2").frame(minHeight: 44)
                                }
                                .accessibilityHint("Dieser Abfahrt zuordnen")
                            }
                        }.skiRowBackground()
                    }
                    Section {
                        Button { Task { await model.start() } } label: {
                            Label("Nächste Aufnahme starten", systemImage: "play.fill").frame(minHeight: 44)
                        }
                        .accessibilityIdentifier("recordBeforeChoice")
                    } footer: {
                        Text("Die Auswahl für diese Abfahrt bleibt dann offen.")
                    }.skiRowBackground()
                }
                .disabled(!model.canEditPistes)
                .skiListBackground()
                .navigationTitle("Welche Piste war das?")
                .navigationBarTitleDisplayMode(.inline)
            }
        }
    }

    private func choose(_ id: UUID?) {
        Task { await model.editPiste(.assign(sessionID: session.id, pisteID: id, onlyIfPending: true)) }
    }
}
