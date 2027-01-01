import Foundation

struct SkiSession: Codable, Sendable, Equatable, Identifiable {
    let id: UUID
    let startedAt: Date
    let endedAt: Date?
    let timeZoneID: String
    let points: [TrackPoint]
    let gaps: [Gap]
    let overrides: [SegmentOverride]
    let pisteID: UUID?
    // Absent for older files and manual choices, including explicit opt-out.
    let automaticPiste: Bool?
    // The checkpoint must distinguish automatic mode (even with no catalog)
    // from an explicit opt-out. Legacy sessions have neither state.
    enum PisteDecision: String, Codable, Sendable { case automatic, pending }
    let pisteDecision: PisteDecision?

    var needsPisteChoice: Bool {
        endedAt != nil && pisteDecision == .pending && pisteID == nil && automaticPiste != true
    }

    init(
        id: UUID, startedAt: Date, endedAt: Date?, timeZoneID: String, points: [TrackPoint],
        gaps: [Gap], overrides: [SegmentOverride], pisteID: UUID? = nil, automaticPiste: Bool? = nil,
        pisteDecision: PisteDecision? = nil
    ) {
        self.id = id
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.timeZoneID = timeZoneID
        self.points = points
        self.gaps = gaps
        self.overrides = overrides
        self.pisteID = pisteID
        self.automaticPiste = automaticPiste
        self.pisteDecision = pisteDecision
    }

    func assigned(to pisteID: UUID?, automatically: Bool = false, decision: PisteDecision? = nil) -> SkiSession {
        SkiSession(
            id: id, startedAt: startedAt, endedAt: endedAt, timeZoneID: timeZoneID,
            points: points, gaps: gaps, overrides: overrides, pisteID: pisteID,
            automaticPiste: automatically && pisteID != nil ? true : nil,
            pisteDecision: decision)
    }

    // A regular save must preserve the assignment except for one atomic
    // transition from an unassigned checkpoint to a recognized, finished ride.
    func canReplaceAssignment(of previous: SkiSession) -> Bool {
        if pisteDecision != previous.pisteDecision {
            guard previous.endedAt == nil, endedAt != nil, previous.pisteDecision == .automatic,
                pisteDecision == nil || (pisteDecision == .pending && pisteID == nil)
            else { return false }
        }
        if previous.pisteID == pisteID { return previous.automaticPiste == automaticPiste }
        return previous.endedAt == nil && previous.pisteID == nil && endedAt != nil
            && pisteID != nil && automaticPiste == true
    }

    var hasReferenceRoute: Bool {
        endedAt != nil && legs.contains { leg in
            guard let first = leg.first else { return false }
            return leg.dropFirst().contains {
                $0.distanceDeltaM > 0 && ($0.latitude != first.latitude || $0.longitude != first.longitude)
            }
        }
    }
}

struct Piste: Codable, Sendable, Equatable, Identifiable {
    struct Coordinate: Codable, Sendable, Hashable {
        let latitude: Double
        let longitude: Double
    }

    let id: UUID
    let name: String
    let referenceRoute: [[Coordinate]]
    let markers: [PisteMarker]

    init(id: UUID, name: String, referenceRoute: [[Coordinate]], markers: [PisteMarker] = []) {
        self.id = id
        self.name = name
        self.referenceRoute = referenceRoute
        self.markers = markers
    }

    static func isUsableRoute(_ legs: [[Coordinate]]) -> Bool {
        legs.allSatisfy { leg in
            !leg.isEmpty && leg.allSatisfy {
                (-90...90).contains($0.latitude) && (-180...180).contains($0.longitude)
            }
        } && legs.contains { leg in leg.dropFirst().contains { $0 != leg.first } }
    }

    static func nameKey(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "de_DE"))
    }

    static func validatedName(_ input: String, among pistes: [Piste], except id: UUID? = nil) throws -> String {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = nameKey(name)
        guard (1...60).contains(name.count),
            name.rangeOfCharacter(from: CharacterSet.controlCharacters.union(.newlines)) == nil,
            key != nameKey("Ohne Piste"),
            !pistes.contains(where: { $0.id != id && nameKey($0.name) == key })
        else { throw RecordingIssue.invalidState }
        return name
    }
}

struct LocationSample: Codable, Sendable, Equatable {
    let timestamp: Date
    let latitude: Double
    let longitude: Double
    let horizontalAccuracyM: Double
    let altitudeM: Double
    let verticalAccuracyM: Double
    let speedMps: Double
    let speedAccuracyMps: Double
}

struct TrackPoint: Codable, Sendable, Equatable, Identifiable {
    let id: UUID
    let timestamp: Date
    let latitude: Double
    let longitude: Double
    let horizontalAccuracyM: Double
    let altitudeM: Double?
    let verticalAccuracyM: Double?
    let speedMps: Double?
    let speedAccuracyMps: Double?
    let distanceDeltaM: Double
    let altitudeDeltaM: Double?
    let startsLeg: Bool
    // Signed rotation about local up over the preceding GPS interval.
    // Absent on legacy points and when the two sensors cannot corroborate it.
    var motionYawDegrees: Int? = nil
}

struct Gap: Codable, Sendable, Equatable {
    let from: Date
    let to: Date?
    let reason: GapReason
}

enum SegmentKind: String, Codable, Sendable { case descent, lift, pause, unknown }

struct Segment: Codable, Sendable, Equatable, Identifiable {
    let id: UUID
    let startPointID: UUID
    let endPointID: UUID
    let detected: SegmentKind
    let effective: SegmentKind
}

struct SegmentOverride: Codable, Sendable, Equatable {
    let startPointID: UUID
    let endPointID: UUID
    let kind: SegmentKind
}

struct Metrics: Codable, Sendable, Equatable {
    let rideSeconds: TimeInterval
    let distanceM: Double
    let descentM: Double?
    let ascentM: Double?
    let averageMps: Double?
    let confirmedMaxMps: Double?
    let runCount: Int
}

struct Analysis: Codable, Sendable, Equatable {
    let segments: [Segment]
    let metrics: Metrics
}

struct DaySummary: Codable, Sendable, Equatable {
    let dayStart: Date
    let timeZoneID: String
    let metrics: Metrics
}

enum GapReason: String, Codable, Sendable { case signalLost, interrupted, permissionLost }
