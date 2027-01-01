import Foundation

struct PisteAssignment: Codable, Equatable, Sendable {
    let sessionID: UUID
    let before: UUID?
    let after: UUID?
    let wasAutomatic: Bool?
    let previousDecision: SkiSession.PisteDecision?
}

struct PisteUpdate {
    let pistes: [Piste]
    let assignments: [PisteAssignment]

    init(_ edit: PisteEdit, pistes: [Piste], sessions: [SkiSession]) throws {
        guard sessions.allSatisfy({ $0.endedAt != nil }) else { throw RecordingIssue.invalidState }

        func assignment(_ session: SkiSession, to id: UUID?) -> PisteAssignment {
            PisteAssignment(sessionID: session.id, before: session.pisteID, after: id,
                            wasAutomatic: session.automaticPiste, previousDecision: session.pisteDecision)
        }

        switch edit {
        case .create(let name, let sessionID, let onlyIfPending):
            guard let session = sessions.first(where: { $0.id == sessionID }),
                !onlyIfPending || session.needsPisteChoice, session.hasReferenceRoute
            else { throw RecordingIssue.invalidState }
            let piste = Piste(
                id: UUID(), name: try Piste.validatedName(name, among: pistes),
                referenceRoute: session.legs.map { leg in
                    leg.map { Piste.Coordinate(latitude: $0.latitude, longitude: $0.longitude) }
                })
            self.pistes = pistes + [piste]
            assignments = [assignment(session, to: piste.id)]
        case .rename(let id, let name):
            guard let index = pistes.firstIndex(where: { $0.id == id }) else {
                throw RecordingIssue.invalidState
            }
            var updated = pistes
            updated[index] = Piste(
                id: id, name: try Piste.validatedName(name, among: pistes, except: id),
                referenceRoute: pistes[index].referenceRoute, markers: pistes[index].markers)
            self.pistes = updated
            assignments = []
        case .marker(let id, let change):
            guard let index = pistes.firstIndex(where: { $0.id == id }) else {
                throw RecordingIssue.invalidState
            }
            var updated = pistes
            updated[index] = try pistes[index].changingMarkers(change)
            self.pistes = updated
            assignments = []
        case .assign(let sessionID, let pisteID, let onlyIfPending):
            guard let session = sessions.first(where: { $0.id == sessionID }),
                !onlyIfPending || session.needsPisteChoice,
                pisteID == nil || pistes.contains(where: { $0.id == pisteID })
            else { throw RecordingIssue.invalidState }
            self.pistes = pistes
            assignments = [assignment(session, to: pisteID)]
        case .delete(let id):
            guard pistes.contains(where: { $0.id == id }) else { throw RecordingIssue.invalidState }
            self.pistes = pistes.filter { $0.id != id }
            assignments = sessions.filter { $0.pisteID == id }.map { assignment($0, to: nil) }
        }
    }
}

struct PisteCatalog: Codable, Sendable {
    let schemaVersion: Int
    let pistes: [Piste]
    // A nonempty log means the session changes have not been committed.
    let undo: [PisteAssignment]

    init(pistes: [Piste], undo: [PisteAssignment] = []) {
        schemaVersion = 2
        self.pistes = pistes
        self.undo = undo
    }

    // Migrate on the next catalog write. A missing marker list in v2 is corruption.
    init(from decoder: Decoder) throws {
        struct LegacyPiste: Decodable {
            let id: UUID
            let name: String
            let referenceRoute: [[Piste.Coordinate]]
        }
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try values.decode(Int.self, forKey: .schemaVersion)
        undo = try values.decode([PisteAssignment].self, forKey: .undo)
        switch schemaVersion {
        case 1:
            pistes = try values.decode([LegacyPiste].self, forKey: .pistes).map {
                Piste(id: $0.id, name: $0.name, referenceRoute: $0.referenceRoute)
            }
        case 2:
            pistes = try values.decode([Piste].self, forKey: .pistes)
        default:
            throw RecordingIssue.corruptData
        }
    }

    var isValid: Bool {
        let ids = Set(pistes.map(\.id))
        guard ids.count == pistes.count,
            Set(pistes.map { Piste.nameKey($0.name) }).count == pistes.count,
            Set(undo.map(\.sessionID)).count == undo.count,
            undo.allSatisfy({ $0.before.map(ids.contains) ?? true })
        else { return false }
        return pistes.allSatisfy { piste in
            Piste.isUsableRoute(piste.referenceRoute) && piste.hasValidMarkers
                && (try? Piste.validatedName(piste.name, among: [])) == piste.name
        }
    }
}
