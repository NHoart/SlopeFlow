import SwiftUI

struct PisteHistoryIndex: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            if model.pistes.isEmpty {
                ContentUnavailableView(
                    "Noch keine Pisten", systemImage: "mountain.2",
                    description: Text("Öffne eine Sitzung mit GPS-Strecke und wähle „Als neue Piste speichern“."))
                    .skiRowBackground()
            }
            ForEach(model.pistes) { piste in
                NavigationLink {
                    PisteHistoryView(pisteID: piste.id)
                } label: {
                    Label(piste.name, systemImage: "mountain.2")
                }.skiRowBackground()
            }
        }
        .skiListBackground()
        .navigationTitle("Meine Pisten")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct PisteHistoryLink: View {
    @Environment(AppModel.self) private var model
    let session: SkiSession

    var body: some View {
        if model.recording.state == .idle, let piste = model.piste(id: session.pisteID) {
            NavigationLink {
                PisteHistoryView(pisteID: piste.id, focus: session.id)
            } label: {
                Label("Pistenverlauf · \(piste.name)", systemImage: "mountain.2")
            }.accessibilityIdentifier("openPisteHistory")
        }
    }
}

extension SkiSession {
    var historyTitle: String {
        skiDate(startedAt, zone: timeZoneID, seconds: true)
    }
}

private struct PisteHistoryView: View {
    @Environment(AppModel.self) private var model
    let pisteID: UUID
    var focus: UUID?

    var body: some View {
        let piste = model.piste(id: pisteID)
        List {
            if let piste {
                let rides = model.sessions(for: pisteID)
                Section {
                    Label(piste.name, systemImage: "mountain.2").font(.headline)
                    if rides.isEmpty {
                        Text("Noch keine Fahrten. Wähle diese Piste vor dem Start oder in den Details einer Sitzung.")
                            .accessibilityIdentifier("noPisteRides")
                    } else if rides.count == 1 {
                        Text("Ab zwei abgeschlossenen Fahrten kannst du vergleichen.")
                            .accessibilityIdentifier("singlePisteRide")
                    } else if model.recording.state == .idle {
                        NavigationLink {
                            PisteHistoryComparison(pisteID: pisteID, focus: focus)
                        } label: {
                            Label("Fahrten vergleichen", systemImage: "rectangle.split.2x1")
                        }.accessibilityIdentifier("compareRides")
                    } else {
                        Text("Vergleiche sind nach Ende der Aufnahme im Stand verfügbar.")
                    }
                    if model.recording.state == .idle {
                        PisteMarkersLink(piste: piste)
                        NavigationLink {
                            PisteReliefView(pisteID: pisteID)
                        } label: {
                            Label("3D-Pistenrelief", systemImage: "view.3d")
                        }.accessibilityIdentifier("openPisteRelief")
                    }
                }.skiRowBackground()
                if model.recording.state == .idle, let profile = model.pisteProfile(for: pisteID) {
                    PisteProfileSection(profile: profile)
                }
                if !rides.isEmpty {
                    Section("Fahrten · neueste zuerst") {
                        ForEach(rides) { ride in
                            NavigationLink {
                                DetailView(id: ride.id, fromPisteHistory: true)
                            } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(ride.historyTitle).font(.headline)
                                    RideTimeLabel(sessionID: ride.id)
                                    if ride.automaticPiste == true {
                                        Text("Piste automatisch geschätzt").font(.subheadline)
                                    }
                                    if ride.points.isEmpty {
                                        Label("Keine GPS-Punkte", systemImage: "location.slash")
                                    } else if !ride.gaps.isEmpty {
                                        Label("GPS-Lücken", systemImage: "location.slash")
                                    }
                                }.padding(.vertical, 4)
                            }.accessibilityIdentifier("pisteRide")
                        }
                    }.skiRowBackground()
                }
            } else {
                Text("Diese Piste wurde entfernt.")
            }
        }
        .skiListBackground()
        .navigationTitle("Pistenverlauf")
        .navigationBarTitleDisplayMode(.inline)
    }
}
