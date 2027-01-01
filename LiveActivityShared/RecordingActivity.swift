import ActivityKit
import AppIntents
import Foundation
#if !RECORDING_WIDGET
    import UIKit
#endif

/// Half-open local wall-clock interval. Recompute both endpoints after travel
/// or a DST change. A scheduled ActivityKit date is an absolute instant.
struct SkiDayWindow: Codable, Hashable {
    let start: Date
    let end: Date

    init(day: Date, calendar: Calendar = .current) {
        start = calendar.date(bySettingHour: 10, minute: 0, second: 0, of: day)!
        end = calendar.date(bySettingHour: 16, minute: 0, second: 0, of: day)!
    }

    func contains(_ date: Date) -> Bool { start <= date && date < end }

    func next(after date: Date, calendar: Calendar) -> Self {
        if date < start { return self }
        return Self(day: calendar.date(byAdding: .day, value: 1, to: start)!, calendar: calendar)
    }
}

struct RecordingAttributes: ActivityAttributes {
    // Immutable original identifier. Older single-ride cards have no actionID.
    let sessionID: UUID

    struct ContentState: Codable, Hashable {
        enum Phase: String, Codable {
            case ready, openApp, countdown, searching, recording, pause, lift, signalLost, reduced, checkpointFailed
            case saving, interrupted, saveFailed, unavailable
        }

        let phase: Phase
        var rideSeconds: Int?
        var countdownEnd: Date?

        // A fresh start ticket per idle interval, then the real recorder UUID.
        var actionID: UUID?
        var window: SkiDayWindow?

        func canShowStart(at date: Date, stale: Bool, calendar: Calendar = .current) -> Bool {
            !stale && phase == .ready && actionID != nil && window?.contains(date) == true
                && window == SkiDayWindow(day: date, calendar: calendar)
        }

        var action: RecordingActivityAction? {
            switch phase {
            case .ready: .start
            case .openApp: nil
            case .countdown: .cancel
            case .saveFailed: .retry
            case .saving, .interrupted, .unavailable: nil
            default: .stop
            }
        }
    }
}

enum RecordingActivityAction: String {
    case start, stop, cancel, retry
}

struct RecordingActivityIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "SlopeFlow-Aufnahme steuern"
    static let isDiscoverable = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @Parameter(title: "Aufnahme") var sessionID: String
    @Parameter(title: "Aktion") var action: String

    init() {}

    init(sessionID: UUID, action: RecordingActivityAction) {
        self.sessionID = sessionID.uuidString
        self.action = action.rawValue
    }

    @MainActor func perform() async throws -> some IntentResult {
        #if !RECORDING_WIDGET
            if let id = UUID(uuidString: sessionID), let command = RecordingActivityAction(rawValue: action) {
                await SkiApp.sharedModel.handleActivity(command, sessionID: id) {
                    UIApplication.shared.isProtectedDataAvailable
                }
            }
        #endif
        return .result()
    }
}
