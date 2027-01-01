import Foundation

struct PisteMarker: Codable, Equatable, Sendable, Identifiable {
    enum Category: String, Codable, CaseIterable, Sendable {
        case spot, viewpoint, caution, rest
    }

    enum Change: Sendable {
        case add(PisteMarker)
        case update(PisteMarker)
        case delete(UUID)
    }

    let id: UUID
    let coordinate: Piste.Coordinate
    let category: Category
    let name: String
    let note: String?

    init(id: UUID = UUID(), coordinate: Piste.Coordinate, category: Category, name: String, note: String? = nil) {
        self.id = id
        self.coordinate = coordinate
        self.category = category
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.note = text.isEmpty ? nil : text
    }

    // Also check decoded data, which bypasses the initializer.
    var hasValidText: Bool {
        (1...60).contains(name.count) && name == name.trimmingCharacters(in: .whitespacesAndNewlines)
            && name.rangeOfCharacter(from: CharacterSet.controlCharacters.union(.newlines)) == nil
            && (note.map { (1...1000).contains($0.count) && $0 == $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? true)
    }
}

extension Piste {
    // Only the independent reference survives deleting all associated rides.
    // Accept exact fixes, never a point interpolated on the drawing or across a gap.
    var hasValidMarkers: Bool {
        guard !markers.isEmpty else { return true }
        let fixes = Set(referenceRoute.joined())
        return Set(markers.map(\.id)).count == markers.count
            && markers.allSatisfy { $0.hasValidText && fixes.contains($0.coordinate) }
    }

    func changingMarkers(_ change: PisteMarker.Change) throws -> Piste {
        var updated = markers
        switch change {
        case .add(let marker):
            updated.append(marker)
        case .update(let marker):
            guard let index = markers.firstIndex(where: { $0.id == marker.id }) else {
                throw RecordingIssue.invalidState
            }
            updated[index] = marker
        case .delete(let id):
            guard let index = markers.firstIndex(where: { $0.id == id }) else {
                throw RecordingIssue.invalidState
            }
            updated.remove(at: index)
        }
        let result = Piste(id: id, name: name, referenceRoute: referenceRoute, markers: updated)
        guard result.hasValidMarkers else { throw RecordingIssue.invalidState }
        return result
    }
}
