import SwiftUI

struct PisteMenu: View {
    @Environment(AppModel.self) private var model
    let selectedID: UUID?
    let select: (UUID?) -> Void
    var forNextRide = false
    var recognized = false

    private var automatic: Bool { forNextRide && model.automaticNextPiste }

    var body: some View {
        let name = automatic ? "Automatisch erkennen" : model.piste(id: selectedID)?.name ?? "Ohne Piste"
        let title = recognized ? "Automatisch geschätzt" : forNextRide ? "Nächste Fahrt" : "Piste"
        Menu {
            if forNextRide {
                Button {
                    model.recognizeNextPiste()
                } label: {
                    if automatic { Label("Automatisch erkennen", systemImage: "checkmark") }
                    else { Text("Automatisch erkennen") }
                }
                Divider()
            }
            option(nil, "Ohne Piste")
            ForEach(model.pistes) { piste in
                option(piste.id, piste.name)
            }
        } label: {
            Label("\(title) · \(name)", systemImage: "chevron.up.chevron.down")
                .frame(minHeight: 44)
        }
        .accessibilityLabel(title)
        .accessibilityValue(name)
        .accessibilityIdentifier(recognized ? "recognizedPiste" : "pisteMenu")
        .disabled(!model.canEditPistes)
    }

    private func option(_ id: UUID?, _ name: String) -> some View {
        Button {
            select(id)
        } label: {
            if !automatic && selectedID == id { Label(name, systemImage: "checkmark") }
            else { Text(name) }
        }
    }
}

struct RidePisteMenu: View {
    @Environment(AppModel.self) private var model
    let session: SkiSession

    var body: some View {
        PisteMenu(selectedID: session.pisteID, select: { selection in
            Task { await model.editPiste(.assign(sessionID: session.id, pisteID: selection)) }
        }, recognized: session.automaticPiste == true)
        .accessibilityHint("Piste ändern oder „Ohne Piste“ wählen")
    }
}

struct PisteSection: View {
    @Environment(AppModel.self) private var model
    @Binding var creating: Bool
    let session: SkiSession

    var body: some View {
        Section("Piste") {
            if !model.pistes.isEmpty {
                RidePisteMenu(session: session)
            }
            if session.hasReferenceRoute {
                Button("Als neue Piste speichern") { creating = true }
                    .accessibilityIdentifier("createPiste")
                    .disabled(!model.canEditPistes)
            } else {
                Text("Für eine neue Piste fehlt eine zusammenhängende GPS-Strecke mit Bewegung.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .skiRowBackground()
    }
}

struct PisteManagementView: View {
    @Environment(AppModel.self) private var model
    @State private var editing: Piste?
    @State private var search = ""

    var body: some View {
        List {
            Section {
                if model.pistes.isEmpty {
                    Text("Speichere eine Fahrt unter „Meine Fahrten“ in den Details als neue Piste.")
                }
                ForEach(model.pistes(matching: search)) { piste in
                    Button {
                        editing = piste
                    } label: {
                        Label(piste.name, systemImage: "pencil")
                    }
                    .disabled(!model.canEditPistes)
                }
            } footer: {
                Text("GPS-Spur und Markierungen der Piste bleiben auch nach dem Löschen aller Sitzungen erhalten. Tippe auf eine Piste, um sie umzubenennen oder zu löschen.")
            }.skiRowBackground()
            if model.recording.sessionID != nil { Text("Bitte zuerst die Aufnahme beenden.") }
            IssueView()
        }
        .skiListBackground()
        .navigationTitle("Meine Pisten")
        .searchable(text: $search, prompt: "Piste suchen")
        .sheet(item: $editing) { piste in PisteEditor(target: .edit(piste)) }
    }
}

struct PisteEditor: View {
    enum Target {
        case create(UUID)
        case edit(Piste)

        var piste: Piste? {
            if case .edit(let piste) = self { return piste }
            return nil
        }
    }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var confirm = false
    let target: Target

    // When embedded in the post-stop question, the parent advances to
    // the next session after a successful write. Cancel returns to the list.
    let backToChoice: (() -> Void)?

    init(target: Target, backToChoice: (() -> Void)? = nil) {
        self.backToChoice = backToChoice
        self.target = target
        _name = State(initialValue: target.piste?.name ?? "")
    }

    private var validName: String? {
        try? Piste.validatedName(name, among: model.pistes, except: target.piste?.id)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("Pistenname", text: $name)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("pisteName")
                    if validName == nil && !name.isEmpty {
                        Text("Wähle einen eindeutigen Namen mit 1–60 Zeichen. „Ohne Piste“ ist reserviert.")
                            .foregroundStyle(.secondary).font(.footnote)
                    }
                }.skiRowBackground()
                if let piste = target.piste {
                    Button("Piste löschen", role: .destructive) { confirm = true }
                        .disabled(!model.canEditPistes)
                        .accessibilityIdentifier("deletePiste")
                        .skiRowBackground()
                        .alert("Piste löschen?", isPresented: $confirm) {
                            Button("Löschen", role: .destructive) { apply(.delete(id: piste.id)) }
                            Button("Abbrechen", role: .cancel) {}
                        } message: {
                            Text("„\(piste.name)“ samt GPS-Spur, Markierungen und Notizen wird dauerhaft gelöscht. Alle Fahrten bleiben ohne diese Zuordnung erhalten.")
                        }
                } else {
                    Text("Die gesamte GPS-Spur wird separat gespeichert und diese Fahrt der neuen Piste zugeordnet. Auch wenn du die Sitzung löschst, bleibt die Spur bis zum Löschen der Piste erhalten.")
                        .skiRowBackground()
                }
                IssueView()
            }
            .skiListBackground()
            .navigationTitle(target.piste == nil ? "Neue Piste" : "Piste bearbeiten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") {
                        if let backToChoice { backToChoice() } else { dismiss() }
                    }.disabled(model.busy)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Speichern") {
                        guard let validName else { return }
                        switch target {
                        case .create(let id):
                            apply(.create(name: validName, sessionID: id, onlyIfPending: backToChoice != nil))
                        case .edit(let piste): apply(.rename(id: piste.id, name: validName))
                        }
                    }
                    .disabled(validName == nil || !model.canEditPistes)
                    .accessibilityIdentifier("savePiste")
                }
            }
        }
        .interactiveDismissDisabled(model.busy || backToChoice != nil)
    }

    private func apply(_ edit: PisteEdit) {
        Task { if await model.editPiste(edit), backToChoice == nil { dismiss() } }
    }
}
