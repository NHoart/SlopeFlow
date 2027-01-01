import SwiftUI

extension SegmentKind {
    var title: String {
        switch self {
        case .descent: "Abfahrt"
        case .lift: "Lift"
        case .pause: "Pause"
        case .unknown: "Unbekannt"
        }
    }
}

struct CorrectionView: View {
    @Environment(AppModel.self) private var model
    let session: SkiSession
    let segments: [Segment]

    var body: some View {
        let times = Dictionary(
            session.points.map { ($0.id, duration($0.timestamp.timeIntervalSince(session.startedAt))) },
            uniquingKeysWith: { first, _ in first })
        Section {
            ForEach(segments) { segment in
                let interval = "\(times[segment.startPointID] ?? "–") – \(times[segment.endPointID] ?? "–")"
                let manual = session.overrides.contains { $0.startPointID == segment.startPointID }
                Menu {
                    ForEach([SegmentKind.descent, .lift, .pause, .unknown], id: \.rawValue) { kind in
                        Button(kind.title) { change(segment, to: kind) }
                    }
                    if manual {
                        Button("Zurücksetzen") { change(segment, to: nil) }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Label(segment.effective.title, systemImage: "pencil.circle").font(.headline)
                        Text(interval).monospacedDigit()
                        if manual { Text("Manuell · erkannt als \(segment.detected.title)").font(.footnote) }
                    }.frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                }
                .accessibilityLabel(
                    "\(segment.effective.title), \(interval), \(manual ? "manuell" : "automatisch")"
                )
                .accessibilityHint("Abschnitt ändern")
                .accessibilityIdentifier(manual ? "manualOverride" : "segment")
                .disabled(model.busy || model.recording.sessionID != nil)
                .skiRowBackground()
            }
        } header: {
            Text("Abschnitte seit Beginn")
        } footer: {
            Text("Tippe auf einen Abschnitt, um die Zuordnung nach der Fahrt zu ändern.")
        }
    }

    private func change(_ segment: Segment, to kind: SegmentKind?) {
        Task { await model.correct(sessionID: session.id, segmentID: segment.id, kind: kind) }
    }
}
