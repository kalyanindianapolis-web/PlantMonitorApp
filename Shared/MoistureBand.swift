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
