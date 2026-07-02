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

/// A live moisture reading derived from one HA sensor entity.
struct MoistureSensor: Identifiable, Hashable {
    let id: String          // entity_id, e.g. "sensor.snake_plant_moisture"
    let name: String        // friendly name without a trailing "Moisture"
    let value: Double?      // percent, nil if unavailable
    let unit: String
    let lastUpdated: Date?

    var band: MoistureBand { MoistureBand(value: value) }

    var displayValue: String {
        guard let value else { return "—" }
        return "\(Int(value.rounded()))\(unit)"
    }

    init(entity: HAEntity, strippingPrefix prefix: String = "") {
        self.id = entity.entityId
        var friendly = entity.attributes.friendlyName ?? Self.nameFromEntityId(entity.entityId)
        // Drop the shared ESPHome device prefix (e.g. "Plant-Monitor-Living-Room ").
        if !prefix.isEmpty, friendly.hasPrefix(prefix) {
            friendly = String(friendly.dropFirst(prefix.count))
        }
        // Drop a trailing "Moisture" so the UI reads "Snake Plant" not "Snake Plant Moisture".
        friendly = friendly
            .replacingOccurrences(of: " Moisture", with: "")
            .trimmingCharacters(in: .whitespaces)
        self.name = friendly.isEmpty ? Self.nameFromEntityId(entity.entityId) : friendly
        self.value = Double(entity.state)   // "unavailable"/"unknown" -> nil
        self.unit = entity.attributes.unitOfMeasurement ?? "%"
        self.lastUpdated = entity.lastUpdated
    }

    /// Longest shared device-name prefix across the moisture entities' friendly names,
    /// trimmed to a word boundary. Empty when there's nothing meaningful to strip.
    static func commonDevicePrefix(of entities: [HAEntity]) -> String {
        let names = entities.compactMap { $0.attributes.friendlyName }
        guard names.count > 1 else { return "" }
        var prefix = names[0]
        for name in names.dropFirst() {
            prefix = String(prefix.commonPrefix(with: name))
        }
        // Keep up to and including the last space so we never cut a word in half.
        guard let lastSpace = prefix.lastIndex(of: " ") else { return "" }
        return String(prefix[...lastSpace])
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
