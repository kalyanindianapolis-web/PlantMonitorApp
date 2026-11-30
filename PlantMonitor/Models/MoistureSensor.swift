import SwiftUI

/// Where a moisture reading sits relative to the plant's own ideal range.
///
/// This is the single definition of "dry" in the app: the dashboard colours, the
/// detail screen and the dry alerts all come from the plant's ideal minimum, so a
/// plant can't be red on its card while sitting inside the range set for it.
enum MoistureBand {
    case dry        // below the ideal minimum
    case drying     // inside the range, but close to the minimum
    case moist      // comfortably inside the range
    case wet        // above the ideal maximum
    case unknown    // sensor offline, stale, or non-numeric

    /// Used when a plant has no care profile yet. Matches `PlantProfile`'s defaults.
    static let defaultMin: Double = 30
    static let defaultMax: Double = 60

    init(value: Double?, idealMin: Double = MoistureBand.defaultMin, idealMax: Double = MoistureBand.defaultMax) {
        guard let value else { self = .unknown; return }
        let width = max(idealMax - idealMin, 0)
        // "Water soon" covers the bottom fifth of the range (at least 5 points), but
        // never more than half of a narrow range.
        let warnMargin = min(max(5, width * 0.2), width / 2)
        if value < idealMin {
            self = .dry
        } else if value > idealMax {
            self = .wet
        } else if value < idealMin + warnMargin {
            self = .drying
        } else {
            self = .moist
        }
    }

    var color: Color {
        switch self {
        case .dry: return .red
        case .drying: return .orange
        case .moist: return .green
        case .wet: return .blue
        case .unknown: return .gray
        }
    }

    var label: String {
        switch self {
        case .dry: return "Needs water"
        case .drying: return "Water soon"
        case .moist: return "In range"
        case .wet: return "Above range"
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

    /// Home Assistant pushes every 5 minutes, so half an hour of silence means
    /// several missed pushes in a row: the ESP32, the Pi or the push automation is down.
    static let staleAfter: TimeInterval = 30 * 60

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
