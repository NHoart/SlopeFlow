import Foundation

struct SessionFile: Codable, Sendable, Equatable {
    let schemaVersion: Int
    let checkpointAt: Date
    let session: SkiSession
}

// Additional metadata for recovery without changing SessionRepository.
protocol CheckpointReading: SessionRepository {
    func checkpoint(id: UUID) async throws -> Date?
}

actor FileSessionRepository: CheckpointReading, PisteRepository {
    private let directory: URL
    private let now: @Sendable () -> Date
    private let manager = FileManager.default
    private var openID: UUID?
    private var indexedPistes: [Piste]?
    private let beforeWrite: @Sendable (URL) throws -> Void

    init(
        directory: URL = URL.applicationSupportDirectory.appending(path: "SkiApp/v1"),
        now: @escaping @Sendable () -> Date = Date.init,
        beforeWrite: @escaping @Sendable (URL) throws -> Void = { _ in }
    ) {
        self.directory = directory
        self.now = now
        self.beforeWrite = beforeWrite
    }

    private func prepare() throws {
        var url = directory
        try manager.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }

    private func url(_ id: UUID) -> URL {
        directory.appending(path: id.uuidString + ".json")
    }

    private func read(_ url: URL) throws -> SessionFile {
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        guard let file = try? decoder.decode(SessionFile.self, from: data),
            file.schemaVersion == 1,
            file.session.id.uuidString == url.deletingPathExtension().lastPathComponent,
            file.checkpointAt >= file.session.startedAt,
            file.session.endedAt.map({ $0 >= file.session.startedAt }) ?? true
        else { throw RecordingIssue.corruptData }
        return file
    }

    private var catalogURL: URL { directory.appending(path: "Pistes/catalog.json") }

    private func write(_ value: some Encodable, to target: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        let data = try encoder.encode(value)
        try beforeWrite(target)
        try data.write(to: target, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private func change(_ assignment: PisteAssignment, rollback: Bool) throws {
        let target = url(assignment.sessionID)
        let file = try read(target)
        let session = file.session
        let expected = rollback ? assignment.after : assignment.before
        let replacement = rollback ? assignment.before : assignment.after
        guard session.endedAt != nil else { throw RecordingIssue.corruptData }
        let automatic = rollback && assignment.wasAutomatic == true
        let decision = rollback ? assignment.previousDecision : nil
        // “Ohne Piste” changes only the decision. Include it in both the
        // idempotency check and the original-state check for catalog recovery.
        if session.pisteID == replacement, (session.automaticPiste == true) == automatic,
            session.pisteDecision == decision { return }
        guard session.pisteID == expected,
            (session.automaticPiste == true) == (!rollback && assignment.wasAutomatic == true),
            session.pisteDecision == (rollback ? nil : assignment.previousDecision)
        else { throw RecordingIssue.corruptData }
        try write(
            SessionFile(
                schemaVersion: file.schemaVersion, checkpointAt: file.checkpointAt,
                session: session.assigned(to: replacement, automatically: automatic, decision: decision)),
            to: target)
    }

    private func readCatalog() throws -> [Piste] {
        let data: Data
        do {
            data = try Data(contentsOf: catalogURL)
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
        guard let catalog = try? JSONDecoder().decode(PisteCatalog.self, from: data), catalog.isValid
        else { throw RecordingIssue.corruptData }
        if !catalog.undo.isEmpty {
            for entry in catalog.undo { try change(entry, rollback: true) }
            try write(PisteCatalog(pistes: catalog.pistes), to: catalogURL)
        }
        return catalog.pistes
    }

    func pistes() throws -> [Piste] {
        if let indexedPistes { return indexedPistes }
        _ = try list()
        return indexedPistes ?? []
    }

    func apply(_ edit: PisteEdit) throws {
        let sessions = try list()
        let current = try pistes()
        let update = try PisteUpdate(edit, pistes: current, sessions: sessions)
        if case .assign = edit {
            for entry in update.assignments { try change(entry, rollback: false) }
            return
        }

        // The last atomic catalog replacement commits all related session writes.
        // Leave the undo log intact if even rollback fails (e.g. disk full).
        try manager.createDirectory(at: catalogURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        indexedPistes = nil
        if !update.assignments.isEmpty {
            try write(PisteCatalog(pistes: current, undo: update.assignments), to: catalogURL)
        }
        do {
            for entry in update.assignments { try change(entry, rollback: false) }
            try write(PisteCatalog(pistes: update.pistes), to: catalogURL)
            indexedPistes = update.pistes
        } catch {
            _ = try readCatalog()
            throw error
        }
    }

    func list() throws -> [SkiSession] {
        indexedPistes = nil
        try prepare()
        let pistes = try readCatalog()
        let files = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        let sessions = try files.filter { $0.pathExtension == "json" }.map { try read($0).session }
        let open = sessions.filter { $0.endedAt == nil }
        let ids = Set(pistes.map(\.id))
        guard open.count <= 1, sessions.allSatisfy({ $0.pisteID.map(ids.contains) ?? true })
        else { throw RecordingIssue.corruptData }
        openID = open.first?.id
        indexedPistes = pistes
        return sessions.sorted { $0.startedAt > $1.startedAt }
    }

    func load(id: UUID) throws -> SkiSession? {
        _ = try pistes()
        guard manager.fileExists(atPath: url(id).path) else { return nil }
        return try read(url(id)).session
    }

    func checkpoint(id: UUID) throws -> Date? { try read(url(id)).checkpointAt }
    func unfinished() throws -> SkiSession? { try list().first { $0.endedAt == nil } }

    func save(_ session: SkiSession) throws {
        guard session.endedAt.map({ $0 >= session.startedAt }) ?? true else {
            throw RecordingIssue.invalidState
        }
        let pistes = try pistes()
        if let id = session.pisteID, !pistes.contains(where: { $0.id == id }) {
            throw RecordingIssue.invalidState
        }
        if session.endedAt == nil, let openID, openID != session.id { throw RecordingIssue.invalidState }
        let target = url(session.id)
        if let previous = try load(id: session.id), !session.canReplaceAssignment(of: previous) {
            throw RecordingIssue.invalidState
        }
        let file = SessionFile(
            schemaVersion: 1, checkpointAt: session.endedAt ?? max(now(), session.startedAt),
            session: session)
        try write(file, to: target)
        if session.endedAt == nil { openID = session.id } else if openID == session.id { openID = nil }
    }

    func delete(id: UUID) throws {
        guard try load(id: id) != nil else { return }
        try manager.removeItem(at: url(id))
        if openID == id { openID = nil }
    }

    func deleteAll() throws {
        for session in try list() { try delete(id: session.id) }
    }
}
