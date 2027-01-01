import ActivityKit
import SwiftUI
import WidgetKit

private typealias Context = ActivityViewContext<RecordingAttributes>

@main struct RecordingWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RecordingAttributes.self) { context in
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Label("SlopeFlow", systemImage: "mountain.2.fill")
                        .font(.subheadline.bold()).foregroundStyle(.cyan)
                    Status(context: context)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                ActionButton(context: context)
            }
            .padding(16)
            .foregroundStyle(.white)
            .activityBackgroundTint(Color(red: 0.035, green: 0.115, blue: 0.21))
            .activitySystemActionForegroundColor(.white)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("SlopeFlow", systemImage: "mountain.2.fill").foregroundStyle(.cyan)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        Status(context: context)
                        Spacer()
                        ActionButton(context: context)
                    }
                }
            } compactLeading: {
                Image(systemName: "mountain.2.fill").foregroundStyle(.cyan)
            } compactTrailing: {
                Indicator(context: context)
            } minimal: {
                Indicator(context: context)
            }
        }
    }
}

private struct Indicator: View {
    let context: Context

    var body: some View {
        if context.isStale {
            Image(systemName: "questionmark.circle")
        } else {
            switch context.state.phase {
            case .ready: Image(systemName: "play.fill").foregroundStyle(.mint)
            case .openApp: Image(systemName: "arrow.up.forward.app")
            case .countdown, .saving: Image(systemName: "hourglass")
            case .interrupted, .saveFailed, .checkpointFailed, .unavailable, .signalLost:
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
            case .pause, .lift: Image(systemName: "pause.fill")
            default: Image(systemName: "record.circle").foregroundStyle(.red)
            }
        }
    }
}

private struct Status: View {
    let context: Context

    private var status: String {
        if let window = context.state.window {
            if context.isStale || !window.contains(.now) { return "Skitag inaktiv" }
            if window != SkiDayWindow(day: .now) { return "Ortszeit prüfen" }
        }
        if context.isStale { return "Status prüfen" }
        switch context.state.phase {
        case .ready: return "Abfahrt bereit"
        case .openApp: return "In der App starten"
        case .countdown: return "Start in"
        case .searching: return "Aufnahme · GPS-Suche"
        case .recording: return "Aufnahme läuft"
        case .pause: return "Aufnahme · Pause"
        case .lift: return "Aufnahme · Lift"
        case .signalLost: return "GPS-Signal fehlt"
        case .reduced: return "GPS ungenau"
        case .checkpointFailed: return "Speicher prüfen"
        case .saving: return "Speichern …"
        case .interrupted: return "Unterbrochen"
        case .saveFailed: return "Nicht gespeichert"
        case .unavailable: return "Status unbekannt"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(status).font(.headline)
            if context.state.canShowStart(at: .now, stale: context.isStale) {
                Text("Bis 16:00 · 5 s Vorlauf").font(.subheadline)
            } else if context.isStale || [.ready, .openApp, .interrupted, .unavailable].contains(context.state.phase) {
                Text("SlopeFlow öffnen")
            } else if let end = context.state.countdownEnd {
                Text(timerInterval: end.addingTimeInterval(-5)...end, countsDown: true)
                    .monospacedDigit().font(.title2.bold())
            } else if let seconds = context.state.rideSeconds {
                Text("Fahrzeit " + String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60))
                    .monospacedDigit().font(.subheadline.weight(.medium))
            }
        }
        .minimumScaleFactor(0.75)
        .accessibilityElement(children: .combine)
    }
}

private struct ActionButton: View {
    let context: Context

    var body: some View {
        if let action = context.state.action, !(context.isStale && action == .cancel),
            action != .start || context.state.canShowStart(at: .now, stale: context.isStale)
        {
            Button(intent: RecordingActivityIntent(sessionID: context.state.actionID ?? context.attributes.sessionID, action: action)) {
                HStack(spacing: 7) {
                    if action == .stop { Image(systemName: "stop.fill") }
                    if action == .start { Image(systemName: "play.fill") }
                    Text(action == .start ? "START" : action == .stop ? "STOPP" : action == .retry ? "Erneut sichern" : "Abbrechen")
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                .font(.headline.bold())
                .foregroundStyle(.white)
                .frame(width: 124, height: 60)
                .background(action == .start ? Color(red: 0, green: 0.42, blue: 0.33) : Color(red: 0.78, green: 0.075, blue: 0.15), in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(action == .start ? "Abfahrt starten" : action == .stop ? "Aufnahme stoppen" : action == .retry ? "Speichern wiederholen" : "Start abbrechen")
            .accessibilityIdentifier("recordingActivityButton")
        }
    }
}
