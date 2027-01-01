import SwiftUI

struct TurnTotal: View {
    let report: TurnReport

    var body: some View {
        let value = report.partialCount.map { "Teilwert \($0)" } ?? report.total.map(String.init) ?? "–"
        Text("Kurven (geschätzt) · \(value)")
            .font(.headline).monospacedDigit()
            .accessibilityIdentifier("turnTotal")
    }
}

struct TurnBreakdown: View {
    let report: TurnReport
    let start: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !report.descents.isEmpty {
                Text(report.descents.count > 1 ? "Geschätzte Kurven je Abschnitt" : "Geschätzte Kurven je Abfahrt").font(.headline)
                ForEach(Array(report.descents.enumerated()), id: \.element.id) { index, descent in
                    VStack(alignment: .leading, spacing: 2) {
                        let number = descent.count.map(String.init) ?? "–"
                        let value = descent.isPartial ? "Teilwert \(number)" : number
                        let label = report.descents.count > 1 ? "Abschnitt" : "Abfahrt"
                        Text("\(label) \(index + 1) · \(value)")
                            .monospacedDigit().accessibilityIdentifier("turnRun\(index + 1)")
                        if let interval = descent.interval {
                            let from = duration(interval.start.timeIntervalSince(start))
                            let to = duration(interval.end.timeIntervalSince(start))
                            Text("\(from) – \(to) seit Beginn")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            TurnExplanation(report: report)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct TurnExplanation: View {
    let report: TurnReport

    var body: some View {
        Text(explanation + motionNote)
            .font(.footnote).foregroundStyle(.secondary)
            .accessibilityIdentifier("turnExplanation")
    }

    private var motionNote: String {
        report.descents.contains(where: \.motionAssisted)
            ? " Bewegungssensoren haben zusätzliche GPS-Bögen bestätigt." : ""
    }

    private var explanation: String {
        if report.descents.isEmpty {
            return "Keine Abfahrt erkannt. Prüfe bei kurzen Fahrten in den Details die Zuordnung der Abschnitte."
        }
        if report.partialCount != nil {
            let reason = report.hasBreaks ? "GPS-Lücke" : "Nur einzelne GPS-Bögen ausreichend belegt"
            return "\(reason) · Der Teilwert zählt nur erkennbare Kurven. Die Gesamtsumme bleibt offen."
        }
        if report.hasBreaks {
            return "GPS-Lücke · Nur Teilabschnitte, keine Gesamtsumme. Bei – reicht die GPS-Spur für eine Schätzung nicht aus."
        }
        if report.total == nil {
            return "„–“ bedeutet zu wenige verlässliche GPS-Punkte für eine Schätzung. Die Gesamtsumme bleibt offen."
        }
        if report.total == 0 {
            return "Keine deutliche Kurve in der GPS-Spur erkannt. Enge Schwünge können fehlen."
        }
        return "Geschätzt aus deutlichen Richtungswechseln der GPS-Spur. Enge Schwünge können fehlen."
    }
}
