import AudioToolbox
import UIKit

@MainActor struct RecordingCountdown {
    var now: () -> ContinuousClock.Instant = { .now }
    var sleep: @MainActor (ContinuousClock.Instant) async throws -> Void = {
        try await Task.sleep(until: $0, clock: .continuous)
    }
    var confirm: @MainActor () -> Void = { RecordingStartSignal.play() }

    var confirmStop: @MainActor () -> Void = {
        guard UIApplication.shared.applicationState == .active else { return }
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
    }
    var confirmCancel: @MainActor () -> Void = {
        guard UIApplication.shared.applicationState == .active else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
    }

    // Use absolute deadlines so delayed ticks don't stretch the countdown.
    func wait(show: (Int) throws -> Void) async throws -> ContinuousClock.Instant {
        let start = now()
        for second in 0..<5 {
            try Task.checkCancellation()
            let next = start + .seconds(second + 1)
            guard now() < next else { continue }
            try show(5 - second)
            try await sleep(next)
        }
        try Task.checkCancellation()
        return start + .seconds(5)
    }
}

@MainActor enum RecordingStartSignal {
    // One short bundled double beep. System Sound Services owns routing,
    // volume and silent-mode policy. Leave the app's audio session alone.
    static let sound: SystemSoundID? = {
        guard let url = Bundle.main.url(forResource: "RecordingStart", withExtension: "wav") else { return nil }
        var id: SystemSoundID = 0
        guard AudioServicesCreateSystemSoundID(url as CFURL, &id) == noErr else { return nil }
        return id
    }()

    static func play() {
        if let sound { AudioServicesPlaySystemSound(sound) }
        if UIApplication.shared.applicationState == .active {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
    }
}
