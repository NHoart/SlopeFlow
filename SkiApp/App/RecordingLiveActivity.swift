import ActivityKit
import UIKit

typealias RecordingContent = RecordingAttributes.ContentState

@MainActor protocol RecordingActivityHandle {
    var sessionID: UUID { get }
    var isActive: Bool { get }
    var isPending: Bool { get }
    var current: RecordingContent { get }
    func update(_ state: RecordingContent) async
    func end() async
}

private struct SystemActivity: RecordingActivityHandle {
    let activity: Activity<RecordingAttributes>
    var current: RecordingContent { activity.content.state }
    var sessionID: UUID { current.actionID ?? activity.attributes.sessionID }
    var isPending: Bool {
        if #available(iOS 26, *) { return activity.activityState == .pending }
        return false
    }
    var isActive: Bool { activity.activityState == .active || activity.activityState == .stale }

    static func content(_ state: RecordingContent) -> ActivityContent<RecordingContent> {
        let stale: Date? = switch state.phase {
        case .ready, .openApp: state.window?.end
        case .saveFailed, .interrupted, .unavailable: nil
        case .countdown: state.countdownEnd?.addingTimeInterval(2)
        default: Date.now.addingTimeInterval(90)
        }
        return ActivityContent(state: state, staleDate: stale)
    }

    func update(_ state: RecordingContent) async { await Self.write(activity.id, content: Self.content(state)) }
    func end() async { await Self.write(activity.id, content: nil) }

    // Activity isn't Sendable. Resolve the specific instance on the executor
    // performing the write, never by whichever ride happens to be current.
    @concurrent private static func write(_ id: String, content: ActivityContent<RecordingContent>?) async {
        guard let item = Activity<RecordingAttributes>.activities.first(where: { $0.id == id }) else { return }
        if let content { await item.update(content) }
        else { await item.end(nil, dismissalPolicy: .immediate) }
    }
}

/// Owns presentation only. A dismissal, timeout or denied request never changes GPS.
@MainActor final class RecordingLiveActivity {
    typealias Schedule = (UUID, RecordingContent, Date) throws -> any RecordingActivityHandle
    private let preferences: UserDefaults?
    private let schedule: Schedule?
    private let clock: () -> Date
    private let calendar: () -> Calendar
    private var scheduled: (any RecordingActivityHandle)?
    private var attemptedSchedule: Date?
    private var boundary: Date?
    private var wake: Task<Void, Never>?
    private var needsApp = false
    var locationAllowed = true
    var onBoundary: (() -> Void)?
    private(set) var skiDay: Bool
    private(set) var status = ""
    private let enabled: () -> Bool
    private let foreground: () -> Bool
    private let request: (UUID, RecordingContent) throws -> any RecordingActivityHandle
    private var existing: [any RecordingActivityHandle]
    private var handle: (any RecordingActivityHandle)?
    private var attempted: UUID?
    private var last: RecordingContent?
    private var sent = ContinuousClock.now
    private var deferred: Task<Void, Never>?
    private var pending: Task<Void, Never>?
    private(set) var unavailable = false

    convenience init(preferences: UserDefaults = .standard, calendar: @escaping () -> Calendar = { .current }) {
        let schedule: Schedule?
        if #available(iOS 26, *) {
            schedule = { id, state, start in
                SystemActivity(activity: try Activity.request(
                    attributes: RecordingAttributes(sessionID: id),
                    content: SystemActivity.content(state), pushType: nil, style: .standard,
                    alertConfiguration: AlertConfiguration(
                        title: "Skitag", body: "Starte deine Abfahrt mit SlopeFlow.", sound: .default),
                    start: start))
            }
        } else { schedule = nil }
        self.init(
            existing: Activity<RecordingAttributes>.activities.map(SystemActivity.init),
            enabled: { ActivityAuthorizationInfo().areActivitiesEnabled },
            foreground: { UIApplication.shared.applicationState == .active },
            preferences: preferences, schedule: schedule, calendar: calendar,
            request: { id, state in
                SystemActivity(activity: try Activity.request(
                    attributes: RecordingAttributes(sessionID: id),
                    content: SystemActivity.content(state), pushType: nil))
            })
    }

    init(
        existing: [any RecordingActivityHandle] = [], enabled: @escaping () -> Bool,
        foreground: @escaping () -> Bool,
        preferences: UserDefaults? = nil, schedule: Schedule? = nil,
        clock: @escaping () -> Date = Date.init, calendar: @escaping () -> Calendar = { .current },
        request: @escaping (UUID, RecordingContent) throws -> any RecordingActivityHandle
    ) {
        self.preferences = preferences
        self.skiDay = preferences?.bool(forKey: "skiDay") == true
        self.schedule = schedule
        self.clock = clock
        self.calendar = calendar
        self.existing = existing
        self.enabled = enabled
        self.foreground = foreground
        self.request = request
    }

    // Keep ActivityKit writes ordered even if the user stops during a refresh.
    private func enqueue(_ operation: @escaping @MainActor () async -> Void) {
        let previous = pending
        pending = Task {
            await previous?.value
            await operation()
        }
    }

    func flush() async { await pending?.value }

    func setSkiDay(_ value: Bool) {
        preferences?.set(value, forKey: "skiDay")
        skiDay = value
        needsApp = false
        attemptedSchedule = nil
    }

    private var today: SkiDayWindow? {
        guard skiDay else { return nil }
        let date = clock()
        let window = SkiDayWindow(day: date, calendar: calendar())
        return window.contains(date) ? window : nil
    }

    func startWindow(ticket: UUID) -> SkiDayWindow? {
        guard let today, last?.window == today, last?.actionID == ticket,
            last?.phase == .ready, handle?.isActive == true, enabled() else { return nil }
        return today
    }

    // Consume synchronously. A very early cancellation can finish before
    // the observer ever receives a visible countdown.
    func invalidateReadiness() {
        if last?.window != nil { last?.actionID = nil }
    }

    func permitsStart(in window: SkiDayWindow) -> Bool {
        today == window && handle?.isActive == true && enabled()
    }

    func requireApp() { needsApp = true }

    // One wake-up while the process runs. iOS may suspend it, so neither the
    // intent nor the widget relies on this for enforcing the end of the day.
    private func arm(_ target: Date?) {
        guard boundary != target else { return }
        wake?.cancel()
        boundary = target
        guard let target else { return }
        let delay = max(0, target.timeIntervalSince(clock()))
        wake = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.boundary = nil
            self?.onBoundary?()
        }
    }

    private func retire(_ item: any RecordingActivityHandle) {
        enqueue { await item.end() }
    }

    private func clearCurrent() {
        if let handle, handle.isActive || handle.isPending { retire(handle) }
        handle = nil
        deferred?.cancel()
        last = nil
        attempted = nil
        unavailable = false
    }

    // The pending slot and the visible slot can coexist. Promote an activated
    // scheduled card on the first callback, including a cold button invocation.
    private func reconcile(id: UUID?, unknown: Bool, window: SkiDayWindow?, retry: Bool) {
        let date = clock()
        let local = calendar()
        let next = skiDay ? SkiDayWindow(day: date, calendar: local).next(after: date, calendar: local) : nil
        if let scheduled, !scheduled.isPending || scheduled.current.window != next {
            existing.append(scheduled)
            self.scheduled = nil
        }
        if let handle, !handle.isActive {
            if (skiDay && retry) || (!skiDay && id == nil) { clearCurrent() }
            else if id != nil { unavailable = true }
        }
        // If a real run was restored it takes priority over an idle card.
        existing.sort { $0.sessionID == id && $1.sessionID != id }
        var activating: (any RecordingActivityHandle)?
        for item in existing {
            // At 10:00 the process timer may beat ActivityKit's transition.
            // Keep the accepted request briefly instead of cancelling it.
            if item.isPending, let window, item.current.window == window,
                id == nil, !unknown, activating == nil, date < window.start.addingTimeInterval(15) {
                activating = item
            } else if item.isPending, let next, item.current.window == next, scheduled == nil {
                scheduled = item
            } else if item.isActive, handle == nil,
                item.sessionID == id || unknown || (window != nil && item.current.window == window)
            {
                handle = item
                last = item.current
                attempted = item.sessionID
            } else if item.isPending || item.isActive {
                retire(item)
            }
        }
        existing.removeAll()
        if let activating, let window, handle == nil {
            existing.append(activating)
            arm(window.start.addingTimeInterval(15))
        } else {
            if let activating { retire(activating) }
            arm(window?.end ?? next?.start)
        }
        if let next, let schedule, scheduled == nil, enabled(),
            attemptedSchedule != next.start || retry {
            attemptedSchedule = next.start
            let ticket = UUID()
            let state = RecordingContent(phase: .ready, actionID: ticket, window: next)
            scheduled = try? schedule(ticket, state, next.start)
        }
        if !skiDay { attemptedSchedule = nil }
        if !unknown, window == nil,
            id == nil || (handle != nil && last?.actionID != id && handle?.sessionID != id) {
            clearCurrent()
        }
    }

    private func updateStatus(_ window: SkiDayWindow?, snapshot: RecordingSnapshot) {
        guard skiDay else { status = ""; return }
        guard enabled() else { status = "Live-Aktivitäten in iOS erlauben."; return }
        var lines: [String] = []
        if window != nil {
            if !existing.isEmpty { lines.append("Karte startet …") }
            else if handle?.isActive != true { lines.append("Karte fehlt. SlopeFlow erneut öffnen.") }
            else if snapshot.state != .idle { lines.append("Karte für die aktuelle Aufnahme.") }
            else if !locationAllowed { lines.append("Zum Start Standort beim Verwenden erlauben.") }
            else if needsApp { lines.append("Bitte in SlopeFlow starten.") }
            else { lines.append("Bereit bis 16:00 Uhr.") }
        }
        if window == nil && !locationAllowed { lines.append("Standort beim Verwenden erlauben.") }
        if let start = scheduled?.current.window?.start {
            lines.append("Geplant am " + start.formatted(.dateTime.day().month()) + " um 10:00 Uhr.")
        } else {
            lines.append(schedule == nil ? "Ab 10:00 Uhr SlopeFlow öffnen. Vorausplanung ab iOS 26."
                         : "Keine Vorausplanung. Ab 10:00 Uhr SlopeFlow öffnen.")
        }
        status = lines.joined(separator: " ")
    }

    func sync(_ snapshot: RecordingSnapshot, estimate: RideEstimate?, becameActive: Bool = false) {
        if snapshot.state == .requesting && snapshot.countdownSeconds == nil { return }
        let unknown = snapshot.state == .failed && snapshot.sessionID == nil
        let id = snapshot.sessionID ?? snapshot.countdownID
        let window = today
        if becameActive {
            needsApp = false
            arm(nil) // A wall-clock adjustment can leave the same target but a different delay.
        }
        let returning = snapshot.state == .idle && last?.window == nil && last != nil
        reconcile(id: id, unknown: unknown, window: window, retry: becameActive || returning)
        defer { updateStatus(window, snapshot: snapshot) }
        if snapshot.state == .idle, let window {
            guard existing.isEmpty else { return }
            let phase: RecordingContent.Phase = needsApp || !locationAllowed ? .openApp : .ready
            if last?.window == window, last?.phase == phase, last?.actionID != nil { return }
            let ticket = UUID()
            let state = RecordingContent(phase: phase, actionID: ticket, window: window)
            if let handle, handle.isActive {
                enqueue { await handle.update(state) }
            } else {
                guard foreground(), enabled(), let card = try? request(ticket, state) else { return }
                handle = card
            }
            deferred?.cancel()
            last = state
            attempted = ticket
            unavailable = false
            return
        }
        guard let id = id ?? (unknown ? handle?.sessionID : nil) else { return }
        needsApp = false
        var state = RecordingContent(snapshot, estimate: estimate, deadline: last?.countdownEnd)
        state.actionID = id
        let now = ContinuousClock.now
        if let handle {
            guard handle.isActive else { return }
            if let last, last.actionID == id, last.phase == state.phase, (last.rideSeconds == nil) == (state.rideSeconds == nil) {
                // No per-fix or per-second writes. Refresh liveness even at rest.
                guard last.action == .stop else { return }
                if last == state {
                    deferred?.cancel()
                    guard sent.duration(to: now) >= .seconds(45) else { return }
                } else if now < sent + .seconds(5) {
                    // A final fix may be followed by silence. Deliver the latest
                    // measurement even if no subsequent tick triggers sync.
                    deferred?.cancel()
                    let deadline = sent + .seconds(5)
                    deferred = Task { [weak self] in
                        try? await Task.sleep(until: deadline, clock: .continuous)
                        if !Task.isCancelled { self?.sync(snapshot, estimate: estimate) }
                    }
                    return
                }
            }
            enqueue { await handle.update(state) }
        } else {
            guard snapshot.state == .recording || snapshot.countdownSeconds != nil,
                attempted != id || (becameActive && unavailable), foreground()
            else { return }
            attempted = id
            unavailable = true
            guard enabled() else { return }
            do { handle = try request(id, state) } catch { return }
            unavailable = false
        }
        deferred?.cancel()
        last = state
        sent = now
    }
}

struct RideEstimate: Equatable {
    let seconds: Int?
    let kind: SegmentKind?

    init(session: SkiSession, analyzer: any SessionAnalyzer) {
        let analysis = analyzer.analyze(session)
        let time = analysis.metrics.rideSeconds
        seconds = time > 0 ? Int(time.rounded()) : nil
        let last = analysis.segments.last
        kind = last?.endPointID == session.points.last?.id ? last?.effective : nil
    }
}

extension RecordingContent {
    init(_ snapshot: RecordingSnapshot, estimate: RideEstimate?, deadline: Date? = nil) {
        switch snapshot.state {
        case .requesting:
            self.init(phase: .countdown, countdownEnd: deadline ?? Date.now.addingTimeInterval(Double(snapshot.countdownSeconds ?? 0)))
        case .stopping: self.init(phase: .saving)
        case .interrupted: self.init(phase: .interrupted)
        case .failed: self.init(phase: snapshot.sessionID == nil ? .unavailable : .saveFailed)
        case .idle: self.init(phase: .unavailable)
        case .recording:
            if snapshot.issue == .storage { self.init(phase: .checkpointFailed) }
            else if snapshot.signal == .lost { self.init(phase: .signalLost) }
            else if snapshot.access == .reduced { self.init(phase: .reduced) }
            else if snapshot.signal == .waiting { self.init(phase: .searching) }
            else {
                let phase: Phase = switch estimate?.kind {
                case .pause: .pause
                case .lift: .lift
                default: .recording
                }
                self.init(phase: phase, rideSeconds: estimate?.seconds)
            }
        }
    }
}
