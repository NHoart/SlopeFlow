import SwiftUI

struct PisteMarkersLink: View {
    let piste: Piste

    var body: some View {
        NavigationLink {
            PisteMarkersView(pisteID: piste.id)
        } label: {
            Label("Markierungen", systemImage: "mappin.and.ellipse")
        }
        .badge(piste.markers.count)
        .accessibilityIdentifier("openPisteMarkers")
    }
}

private struct PisteMarkersView: View {
    @Environment(AppModel.self) private var model
    let pisteID: UUID
    @State private var selection: MarkerSections.Selection?

    var body: some View {
        List {
            if model.recording.state != .idle {
                Text("Erst nach der Aufnahme im sicheren Stand ansehen.")
            } else if let piste = model.piste(id: pisteID) {
                if let route = MarkerRoute(piste.referenceRoute) {
                    MarkerSections(selection: $selection, piste: piste, route: route)
                } else {
                    ContentUnavailableView("Keine gespeicherte GPS-Spur", systemImage: "location.slash",
                        description: Text("Ohne Messpunkte lässt sich keine Stelle markieren."))
                }
            } else {
                Text("Diese Piste wurde entfernt.")
            }
        }
        .skiListBackground()
        .sheet(item: $selection) { item in
            MarkerEditor(pisteID: pisteID, selection: item)
        }
        .navigationTitle("Markierungen")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct MarkerSections: View {
    struct Selection: Identifiable {
        let id = UUID()
        let route: MarkerRoute
        let index: Int
        var existing: PisteMarker?
    }

    @Environment(AppModel.self) private var model
    @Binding var selection: Selection?
    let piste: Piste
    let route: MarkerRoute

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Text(piste.name).font(.title2.bold())
                Text("Gespeicherte GPS-Spur").font(.subheadline)
                PisteMarkerMap(route: route, markers: piste.markers) { index in
                    selection = Selection(route: route, index: index)
                }
                Text("Tippe im sicheren Stand auf die Spur. Beim Hinzufügen kannst du den Messpunkt auch per Regler wählen.")
                    .font(.footnote).foregroundStyle(.primary.opacity(0.8))
            }
            .padding(.vertical, 4)
            Button {
                selection = Selection(route: route, index: 0)
            } label: {
                Label("Markierung hinzufügen", systemImage: "plus.circle.fill")
                    .font(.headline).frame(minHeight: 44)
            }
            .accessibilityIdentifier("addMarker")
            .disabled(!model.canEditPistes)
        } footer: {
            Text("Persönliche Notizen auf diesem iPhone. GPS kann abweichen. Keine Navigation oder geprüften Gefahrenhinweise.")
                .foregroundStyle(Color.primary.opacity(0.8))
        }
        .skiRowBackground()

        Section("Meine Stellen") {
            if piste.markers.isEmpty {
                Text("Noch keine Markierungen").foregroundStyle(.secondary)
                    .accessibilityIdentifier("noMarkers")
            }
            ForEach(piste.markers) { marker in
                Button {
                    if let index = route.fixes.firstIndex(of: marker.coordinate) {
                        selection = Selection(route: route, index: index, existing: marker)
                    }
                } label: {
                    HStack(alignment: .top, spacing: 12) {
                        MarkerBadge(category: marker.category)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(marker.name).font(.headline)
                            Text(marker.category.title).font(.subheadline).foregroundStyle(SkiTheme.accent)
                            if let note = marker.note {
                                Text(note).font(.body).lineLimit(3)
                            }
                        }
                        Spacer()
                        Image(systemName: "pencil").foregroundStyle(SkiTheme.accent).accessibilityHidden(true)
                    }
                    .padding(.vertical, 5).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel([marker.name, marker.category.title, marker.note].compactMap { $0 }.joined(separator: ", "))
                .accessibilityHint("Stelle anzeigen und bearbeiten")
                .accessibilityIdentifier("editMarker")
                .disabled(!model.canEditPistes)
            }
        }.skiRowBackground()
    }
}

private struct MarkerEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let pisteID: UUID
    let route: MarkerRoute
    let selection: MarkerSections.Selection
    @State private var position: Double
    @State private var name: String
    @State private var note: String
    @State private var category: PisteMarker.Category
    @State private var confirmDelete = false
    @State private var failed = false

    init(pisteID: UUID, selection: MarkerSections.Selection) {
        self.pisteID = pisteID
        self.route = selection.route
        self.selection = selection
        _position = State(initialValue: Double(selection.index))
        _name = State(initialValue: selection.existing?.name ?? "")
        _note = State(initialValue: selection.existing?.note ?? "")
        _category = State(initialValue: selection.existing?.category ?? .spot)
    }

    private var marker: PisteMarker {
        PisteMarker(id: selection.existing?.id ?? selection.id,
                    coordinate: route.fixes[Int(position.rounded())], category: category, name: name, note: note)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    PisteMarkerMap(route: route, markers: [marker]) { position = Double($0) }
                    let point = "Messpunkt \(Int(position.rounded()) + 1) von \(route.fixes.count)"
                    VStack(alignment: .leading, spacing: 4) {
                        Text(point).font(.subheadline.bold()).monospacedDigit()
                            .accessibilityIdentifier("markerPointReading")
                        Slider(value: $position, in: 0...Double(route.fixes.count - 1), step: 1)
                            .accessibilityLabel("Stelle auf der GPS-Spur")
                            .accessibilityValue(point)
                            .accessibilityIdentifier("markerPoint")
                    }
                } footer: {
                    Text("Tippe auf die Spur oder verschiebe den Regler. Nur aufgezeichnete GPS-Punkte sind wählbar.")
                        .foregroundStyle(Color.primary.opacity(0.8))
                }.skiRowBackground()
                Section {
                    TextField("Name der Stelle", text: $name)
                        .autocorrectionDisabled().accessibilityIdentifier("markerName")
                    Picker("Kategorie", selection: $category) {
                        ForEach(PisteMarker.Category.allCases, id: \.self) { item in
                            Label(item.title, systemImage: item.symbol).tag(item)
                        }
                    }.accessibilityIdentifier("markerCategory")
                    TextField("Notiz (optional)", text: $note, axis: .vertical)
                        .lineLimit(2...8).accessibilityIdentifier("markerNote")
                    if !marker.hasValidText && (!name.isEmpty || note.count > 1000) {
                        Text("Name mit 1–60 Zeichen in einer Zeile und Notiz mit höchstens 1.000 Zeichen eingeben.")
                            .font(.footnote)
                    }
                }.skiRowBackground()
                if let existing = selection.existing {
                    Button("Markierung löschen", role: .destructive) { confirmDelete = true }
                        .accessibilityIdentifier("deleteMarker")
                        .alert("Markierung löschen?", isPresented: $confirmDelete) {
                            Button("Löschen", role: .destructive) { apply(.delete(existing.id)) }
                            Button("Abbrechen", role: .cancel) {}
                        } message: {
                            Text("„\(existing.name)“ und die zugehörige Notiz werden dauerhaft gelöscht.")
                        }
                        .skiRowBackground()
                }
            }
            .disabled(!model.canEditPistes)
            .scrollDismissesKeyboard(.interactively)
            .skiListBackground()
            .navigationTitle(selection.existing == nil ? "Neue Markierung" : "Markierung bearbeiten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen", systemImage: "xmark") { dismiss() }
                        .labelStyle(.iconOnly).disabled(model.busy)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Speichern", systemImage: "checkmark") {
                        apply(selection.existing == nil ? .add(marker) : .update(marker))
                    }
                    .labelStyle(.iconOnly)
                    .disabled(!model.canEditPistes || !marker.hasValidText)
                    .accessibilityIdentifier("saveMarker")
                }
            }
            .alert("Änderung fehlgeschlagen", isPresented: $failed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Bitte prüfe den freien Speicher und versuche es erneut. Dein Entwurf bleibt geöffnet.")
            }
        }
        .interactiveDismissDisabled(model.busy)
    }

    private func apply(_ change: PisteMarker.Change) {
        Task {
            if await model.editPiste(.marker(pisteID: pisteID, change: change)) {
                dismiss()
            } else {
                failed = true
            }
        }
    }
}
