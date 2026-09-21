import SwiftUI

/// Color band for a moisture reading — mirrors the ESP32's LED scheme.
enum MoistureBand {
    case dry        // < 30%   (red)
    case drying     // 30–60%  (yellow)
    case moist      // > 60%   (green)
    case unknown    // sensor offline / non-numeric

    init(value: Double?) {
        guard let value else { self = .unknown; return }
        switch value {
        case ..<30: self = .dry
        case 30..<60: self = .drying
        default: self = .moist
        }
    }

    var color: Color {
        switch self {
        case .dry: return .red
        case .drying: return .yellow
        case .moist: return .green
        case .unknown: return .gray
        }
    }

    var label: String {
        switch self {
        case .dry: return "Needs water"
        case .drying: return "Drying out"
        case .moist: return "Moist"
        case .unknown: return "Offline"
        }
    }
}

/// A live moisture reading for one plant, from the `latest_readings` view.
struct MoistureSensor: Identifiable, Hashable {
    let id: String          // entity_id, e.g. "sensor.snake_plant_moisture"
    let name: String        // display name as stored in the `plants` table
    let value: Double?      // percent, nil if the plant has no readings yet
    let unit: String
    let lastUpdated: Date?

    var band: MoistureBand { MoistureBand(value: value) }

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
