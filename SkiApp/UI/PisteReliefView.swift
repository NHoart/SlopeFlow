import SwiftUI

struct PisteReliefView: View {
    @Environment(AppModel.self) private var model
    let pisteID: UUID

    var body: some View {
        Group {
            if model.recording.state != .idle {
                Text("Erst nach der Aufnahme im sicheren Stand ansehen.")
            } else if let piste = model.piste(id: pisteID), let profile = model.pisteProfile(for: pisteID) {
                ReliefPanel(name: piste.name, profile: profile, relief: PisteRelief(profile))
            } else {
                Text("Diese Piste wurde entfernt.")
            }
        }
        .background(SkiTheme.canvas.ignoresSafeArea())
        .navigationTitle("3D-Pistenrelief")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ReliefPanel: View {
    let name: String
    let profile: PisteProfile
    let relief: PisteRelief
    @State private var camera = ReliefCamera()
    @State private var panning = false
    @GestureState private var translation = CGSize.zero
    @GestureState private var magnification = 1.0

    private var current: ReliefCamera {
        var result = camera
        result.drag(translation, panning: panning)
        result.magnify(magnification)
        return result
    }

    private func height(_ point: PisteRelief.Point?) -> String {
        point.map { "\(Int($0.z.rounded())) m" } ?? "–"
    }

    private var endpoints: String {
        "Start \(height(relief.start))   →   Ziel \(height(relief.finish))"
    }

    private var coverage: String {
        let percent = Int((relief.coverage * 100).rounded(.down))
        if relief.hasEstimates { return "\(percent) % der Strecke mit gemessenen Höhen" }
        if profile.traces.isEmpty { return "Keine Messabdeckung" }
        if profile.complete.isEmpty {
            return "Vorläufig · \(percent) % des geschätzten Verlaufs mit Höhenmessungen"
        }
        if profile.traces.count == 1 { return "\(percent) % der Strecke · Eine vergleichbare Abfahrt" }
        return "\(percent) % der Strecke · Nutzbare Höhen bei \(relief.runCount) von \(profile.traces.count) Abfahrten im Profil"
    }

    private var status: String {
        if profile.traces.isEmpty { return "Noch keine vergleichbare GPS-Abfahrt." }
        if relief.coverage < 0.3 { return "Zu wenige zusammenhängende, ausreichend genaue Höhenmessungen." }
        return "Kein eindeutiges Gefälle zwischen den gemessenen Abschnitten."
    }

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                if relief.available {
                    viewport(size: CGSize(width: proxy.size.width, height: proxy.size.height * 0.45))
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if relief.available {
                            controls
                            Text(endpoints).font(.headline).monospacedDigit()
                                .accessibilityIdentifier("reliefEndpoints")
                            if relief.start == nil || relief.finish == nil,
                               let first = relief.edges.first, let last = relief.edges.last {
                                Text("Erste Höhe \(height(first.from)) · letzte Höhe \(height(last.to)). „–“ markiert fehlende Endhöhen.")
                            }
                        } else {
                            Label("3D noch nicht verfügbar", systemImage: "mountain.2").font(.title3.bold())
                            Text(status).accessibilityIdentifier("reliefUnavailable")
                            flatLink
                        }
                        Text(name).font(.title2.bold())
                        Text("Geschätzte Pistenfläche · offline").font(.headline)
                        Text(coverage).accessibilityIdentifier("reliefCoverage")
                        if relief.hasEstimates {
                            Text("Schraffiert · Höhe zwischen zwei Messungen geschätzt. Diese Abschnitte zählen nicht zur Messabdeckung.")
                                .font(.subheadline.bold()).accessibilityIdentifier("reliefEstimates")
                        }
                        if relief.supplemented {
                            Text("Zusätzliche Höhen stammen aus passenden Abschnitten weiterer zugeordneter Fahrten.")
                                .accessibilityIdentifier("reliefSupplement")
                        }
                        if relief.runCount == 1 || profile.uncertainBounds {
                            Text(profile.uncertainBounds ? "Vorläufig · Start und Ziel sind unsicher." :
                                "Vorläufig · Erst eine Abfahrt mit nutzbaren Höhen.")
                        }
                        if relief.available {
                            Text("Ziehen zum Drehen und Neigen oder Verschieben. Mit zwei Fingern zoomen.")
                            Text("Die Fläche folgt den gemessenen Höhen. Die Breite ist geschätzt, die Querneigung unbekannt. Der Schatten zeigt die Lage auf dem Raster.")
                            flatLink
                        }
                        Text("Nur Abschnitte mit durchgehenden GPS-Höhen bis 10 m vertikaler Ungenauigkeit zählen. GPS-Unterbrechungen bleiben offen. Keine offizielle Geländedarstellung oder Pistenbegrenzung. Nur im Stand ansehen, nicht zur Navigation.")
                            .font(.footnote)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                }
            }
        }
    }

    private var flatLink: some View {
        NavigationLink {
            PisteGeometryView(pisteID: profile.pisteID)
        } label: {
            Label("2D-Draufsicht öffnen", systemImage: "map")
        }.buttonStyle(.bordered).accessibilityIdentifier("reliefFlat")
    }

    private func viewport(size: CGSize) -> some View {
        let projection = ReliefProjection(relief, size: size, camera: current)
        let value = "\(Int(current.rotation))° gedreht, \(Int(current.elevation))° geneigt, Zoom \(Int(current.zoom * 100)) %, Verschiebung \(Int(current.pan.width)), \(Int(current.pan.height)), Höhe ×\(current.verticalScale)"
        return VStack(spacing: 0) {
            ReliefDrawing(relief: relief, projection: projection)
                .frame(width: size.width, height: size.height)
                .clipped()
            Text("Raster \(Int(projection.gridStep)) m · Höhe ×\(current.verticalScale)" +
                 (relief.hasEstimates ? " · Schraffiert = geschätzt" : ""))
                .font(.caption.bold()).padding(.bottom, 6)
        }
            .background(SkiTheme.surface)
            .contentShape(Rectangle())
            .gesture(DragGesture().updating($translation) { drag, state, _ in state = drag.translation }
                .onEnded { camera.drag($0.translation, panning: panning) })
            .simultaneousGesture(MagnifyGesture().updating($magnification) { pinch, state, _ in
                state = pinch.magnification
            }.onEnded { camera.magnify($0.magnification) })
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier("reliefModel")
            .accessibilityLabel("Geschätzte Pistenfläche in 3D, \(name). \(endpoints). Raster \(Int(projection.gridStep)) Meter." +
                                (relief.hasEstimates ? " Schraffierte Höhen sind geschätzt." : ""))
            .accessibilityValue(value)
            .accessibilityAction(named: "Links drehen") { camera.rotation -= 30 }
            .accessibilityAction(named: "Rechts drehen") { camera.rotation += 30 }
            .accessibilityAction(named: "Flacher betrachten") { camera.drag(CGSize(width: 0, height: 30), panning: false) }
            .accessibilityAction(named: "Steiler betrachten") { camera.drag(CGSize(width: 0, height: -30), panning: false) }
            .accessibilityAction(named: "Links schwenken") { camera.pan.width -= 45 }
            .accessibilityAction(named: "Rechts schwenken") { camera.pan.width += 45 }
            .accessibilityAction(named: "Nach oben schwenken") { camera.pan.height -= 45 }
            .accessibilityAction(named: "Nach unten schwenken") { camera.pan.height += 45 }
    }

    private var controls: some View {
        VStack(spacing: 10) {
            HStack {
                Picker("Ziehen", selection: $panning) {
                    Text("Drehen").tag(false)
                    Text("Schieben").tag(true)
                }.pickerStyle(.segmented).accessibilityIdentifier("reliefDrag")
                Button {
                    camera = ReliefCamera()
                    panning = false
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right").frame(width: 44, height: 44)
                }.accessibilityLabel("Gesamte Piste zentrieren und Ansicht zurücksetzen")
                    .accessibilityIdentifier("reliefReset")
            }
            HStack {
                Text("Höhe").font(.subheadline).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                Picker("Höhenskalierung", selection: $camera.verticalScale) {
                    ForEach([1, 2, 4], id: \.self) { Text("×\($0)").tag($0) }
                }.pickerStyle(.segmented).accessibilityIdentifier("reliefScale")
                Button { camera.magnify(0.7) } label: {
                    Image(systemName: "minus.magnifyingglass").frame(width: 44, height: 44)
                }.accessibilityLabel("Verkleinern")
                Button { camera.magnify(1 / 0.7) } label: {
                    Image(systemName: "plus.magnifyingglass").frame(width: 44, height: 44)
                }.accessibilityLabel("Vergrößern")
            }
        }
    }
}
