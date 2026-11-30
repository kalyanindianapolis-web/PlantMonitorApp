import SwiftUI

/// A live moisture reading for one plant, from the `latest_readings` view.
struct MoistureSensor: Identifiable, Hashable {
    let id: String          // entity_id, e.g. "sensor.snake_plant_moisture"
    let name: String        // display name as stored in the `plants` table
    let value: Double?      // percent, nil if the plant has no readings yet
    let unit: String
    let lastUpdated: Date?

    static let staleAfter = PlantSnapshot.staleAfter

    /// True when the newest reading is too old to trust as "current".
    var isStale: Bool {
        guard let lastUpdated else { return false }
        return Date().timeIntervalSince(lastUpdated) > Self.staleAfter
    }

    /// The band for this reading against a plant's ideal range. A stale reading is
    /// reported as `.unknown` so a dead sensor can't keep showing a healthy colour.
    func band(idealMin: Double = MoistureBand.defaultMin, idealMax: Double = MoistureBand.defaultMax) -> MoistureBand {
        isStale ? .unknown : MoistureBand(value: value, idealMin: idealMin, idealMax: idealMax)
    }

    func band(for profile: PlantProfile?) -> MoistureBand {
        band(idealMin: profile?.idealMin ?? MoistureBand.defaultMin,
             idealMax: profile?.idealMax ?? MoistureBand.defaultMax)
    }

    var displayValue: String {
        guard let value else { return "—" }
        return "\(Int(value.rounded()))\(unit)"
    }

    init(row: LatestReading) {
        self.id = row.entityId
        self.name = row.name.isEmpty ? Self.nameFromEntityId(row.entityId) : row.name
        self.value = row.value
        self.unit = "%"
        self.lastUpdated = row.recordedAt
    }

    /// Fallback name derived from the entity_id, e.g. "sensor.snake_plant_moisture" -> "Snake Plant".
    static func nameFromEntityId(_ id: String) -> String {
        id.replacingOccurrences(of: "sensor.", with: "")
            .replacingOccurrences(of: "_moisture", with: "")
            .split(separator: "_")
            .map { $0.capitalized }
            .joined(separator: " ")
    }
}

/// One point on a history chart.
struct MoistureReading: Identifiable, Hashable {
    var id: Date { date }
    let date: Date
    let value: Double
}
