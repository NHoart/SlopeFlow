import Foundation

enum Access: String, Sendable, Equatable {
    case undetermined, denied, restricted, reduced, precise, unavailable
}
enum RecordingState: String, Sendable, Equatable {
    case idle, requesting, recording, interrupted, stopping, failed
}
enum Signal: String, Sendable, Equatable { case waiting, valid, lost }
enum RecordingIssue: String, Error, Sendable, Equatable {
    case permission, storage, corruptData, invalidState, unavailable, startInterrupted
}
enum SourceEvent: Sendable, Equatable {
    case access(Access)
    case sample(LocationSample, receivedAt: Date)
    case unavailable(Date)
}

struct RecordingSnapshot: Sendable, Equatable {
    let state: RecordingState
    let access: Access
    let signal: Signal
    let sessionID: UUID?
    let elapsedSeconds: TimeInterval
    let lastPoint: TrackPoint?
    let issue: RecordingIssue?
    var countdownSeconds: Int? = nil
    var countdownID: UUID? = nil
}

@MainActor protocol LocationSource: AnyObject {
    var access: Access { get }
    func requestAccess() async -> Access
    func prepareForCountdown(fromActivity: Bool) throws
    func validateCountdown() throws
    var canContinueCountdownInBackground: Bool { get }
    func start() throws -> AsyncStream<SourceEvent>
    func stop()
}

extension LocationSource {
    func prepareForCountdown(fromActivity: Bool) throws {}
    func validateCountdown() throws {}
    var canContinueCountdownInBackground: Bool { false }
}

protocol SampleFilter: Sendable {
    mutating func reset()
    mutating func accept(_ sample: LocationSample, receivedAt: Date) -> TrackPoint?
}

@MainActor protocol RecordingService: AnyObject {
    var snapshot: RecordingSnapshot { get }
    func updates() -> AsyncStream<RecordingSnapshot>
    func restore() async throws
    var activePisteID: UUID? { get }
    var locationAccess: Access { get }
    func requestSkiDayAccess() async -> Access
    func start(pisteID: UUID?, automaticPistes: [Piste]?, activityPermit: (@MainActor () -> Bool)?) async throws
    func cancelStart()
    func enteredBackground()
    func resume() async throws
    func stop() async throws -> SkiSession
}

protocol SessionRepository: Sendable {
    func list() async throws -> [SkiSession]
    func load(id: UUID) async throws -> SkiSession?
    func unfinished() async throws -> SkiSession?
    func save(_ session: SkiSession) async throws
    func delete(id: UUID) async throws
    func deleteAll() async throws
}

enum PisteEdit: Sendable {
    case create(name: String, sessionID: UUID, onlyIfPending: Bool = false)
    case rename(id: UUID, name: String)
    case marker(pisteID: UUID, change: PisteMarker.Change)
    case assign(sessionID: UUID, pisteID: UUID?, onlyIfPending: Bool = false)
    case delete(id: UUID)
}

protocol PisteRepository: SessionRepository {
    func pistes() async throws -> [Piste]
    func apply(_ edit: PisteEdit) async throws
}

protocol SessionAnalyzer: Sendable {
    func analyze(_ session: SkiSession) -> Analysis
    func days(_ sessions: [SkiSession]) -> [DaySummary]
}
