import AppIntents
import UIKit

enum RecordingCommand { case start, stop, toggle }

enum RecordingReply: String {
    case started = "Aufnahme gestartet. Prüfe das GPS-Signal vor der Fahrt."
    case reduced = "Aufnahme gestartet. Die Standortgenauigkeit ist reduziert."
    case saved = "Aufnahme gestoppt und gespeichert."
    case savedWithoutRefresh = "Aufnahme gespeichert. Der Verlauf konnte nicht aktualisiert werden."
    case cancelled = "Start abgebrochen. Keine neue Aufnahme."
    case justFinished = "Keine Aufnahme aktiv. Warte kurz vor dem nächsten Start."
    case inactive = "Keine Aufnahme aktiv."
    case alreadyRunning = "Die Aufnahme läuft bereits."
    case countingDown = "Der Countdown läuft bereits."
    case busy = "SlopeFlow ist beschäftigt. Prüfe den Aufnahmestatus in der App."
    case stale = "Diese Aufnahme ist nicht mehr aktiv."
    case recovery = "Die Aufnahme ist unterbrochen. Wähle in SlopeFlow, wie es weitergeht."
    case permission = "Standortzugriff fehlt. Erlaube SlopeFlow in den Ortungsdiensten den Zugriff beim Verwenden."
    case unavailable = "Start nicht möglich. Der Standort ist nicht verfügbar."
    case loadFailed = "Fehler beim Laden oder Speichern. Prüfe die Aufnahme in SlopeFlow."
    case saveFailed = "Aufnahme beendet, aber nicht gespeichert. Wähle in SlopeFlow „Speichern wiederholen“."
    case openApp = "Entsperre dein iPhone und lass SlopeFlow geöffnet. Versuche es erneut."
}

@MainActor private func runRecordingCommand(_ command: RecordingCommand) async -> RecordingReply {
    await SkiApp.sharedModel.recordingCommand(command) {
        UIApplication.shared.applicationState != .background && UIApplication.shared.isProtectedDataAvailable
    }
}

struct StartRecordingIntent: AppIntent {
    static let title: LocalizedStringResource = "Aufnahme starten"
    static let openAppWhenRun = true
    @available(iOS 26.0, *) static var supportedModes: IntentModes { .foreground }
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let reply = await runRecordingCommand(.start)
        return .result(dialog: "\(reply.rawValue)")
    }
}

struct StopRecordingIntent: AppIntent {
    static let title: LocalizedStringResource = "Aufnahme stoppen"
    static let openAppWhenRun = true
    @available(iOS 26.0, *) static var supportedModes: IntentModes { .foreground }
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let reply = await runRecordingCommand(.stop)
        return .result(dialog: "\(reply.rawValue)")
    }
}

struct ToggleRecordingIntent: AppIntent {
    static let title: LocalizedStringResource = "SlopeFlow Aufnahme umschalten"
    static let description = IntentDescription("Startet den Countdown, bricht ihn ab oder speichert die laufende Aufnahme.")
    static let openAppWhenRun = true
    @available(iOS 26.0, *) static var supportedModes: IntentModes { .foreground }
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @MainActor func perform() async throws -> some IntentResult {
        // A Shortcuts dialog may wait for a tap on Done, blocking the next gesture.
        let reply = await runRecordingCommand(.toggle)
        SkiApp.sharedModel.shortcutNotice = reply
        return .result()
    }
}

struct RecordingShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartRecordingIntent(),
            phrases: ["Aufnahme mit \(.applicationName) starten"],
            shortTitle: "Aufnahme starten", systemImageName: "record.circle")
        AppShortcut(
            intent: StopRecordingIntent(),
            phrases: ["Aufnahme mit \(.applicationName) stoppen"],
            shortTitle: "Aufnahme stoppen", systemImageName: "stop.circle")
    }
}
