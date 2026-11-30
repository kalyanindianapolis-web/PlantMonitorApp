import Foundation

/// One plant reduced to what a verdict needs: its newest reading, its ideal range
/// and how fast it is drying. Shared by the app's Today screen and the widgets so
/// both always say the same thing about the same plant.
struct PlantSnapshot: Codable, Identifiable, Hashable {
    let id: String              // entity_id
    var name: String
    var value: Double?          // percent; nil if the plant has never reported
    var recordedAt: Date?
    var idealMin: Double
    var idealMax: Double
    /// Percentage points lost per day, when there is a measurable dry-down.
    var lossPerDay: Double?

    /// Home Assistant pushes every 5 minutes, so half an hour of silence means
    /// several missed pushes in a row: the ESP32, the Pi or the push automation is down.
    static let staleAfter: TimeInterval = 30 * 60
    /// Widgets refresh on iOS's schedule, often half an hour or more apart, so they
    /// allow an older reading before calling a sensor silent.
    static let widgetStaleAfter: TimeInterval = 2 * 3600

    func isStale(at now: Date = .now, after limit: TimeInterval = staleAfter) -> Bool {
        guard let recordedAt else { return false }
        return now.timeIntervalSince(recordedAt) > limit
    }

    /// A stale reading is reported as `.unknown` so a dead sensor can't keep showing
    /// a healthy colour.
    func band(at now: Date = .now, staleAfter limit: TimeInterval = staleAfter) -> MoistureBand {
        isStale(at: now, after: limit) ? .unknown : MoistureBand(value: value, idealMin: idealMin, idealMax: idealMax)
    }

    /// Days until the reading reaches the plant's minimum. Nil without a live
    /// reading or a measured drying rate.
    func daysLeft(at now: Date = .now, staleAfter limit: TimeInterval = staleAfter) -> Double? {
        guard let value, let lossPerDay, lossPerDay > 0,
              band(at: now, staleAfter: limit) != .unknown else { return nil }
        return max(0, (value - idealMin) / lossPerDay)
    }

    var displayValue: String {
        guard let value else { return "—" }
        return "\(Int(value.rounded()))%"
    }

    var rangeText: String { "\(Int(idealMin))–\(Int(idealMax))%" }

    /// Most urgent first: plants below their minimum (furthest below first), then
    /// sensors that aren't reporting, then everything else by water left.
    static func byUrgency(at now: Date = .now,
                          staleAfter limit: TimeInterval = staleAfter) -> (PlantSnapshot, PlantSnapshot) -> Bool {
        { a, b in
            let aBand = a.band(at: now, staleAfter: limit), bBand = b.band(at: now, staleAfter: limit)
            func rank(_ band: MoistureBand) -> Int {
                switch band {
                case .dry: return 0
                case .unknown: return 1
                default: return 2
                }
            }
            if rank(aBand) != rank(bBand) { return rank(aBand) < rank(bBand) }
            if aBand == .dry {
                let aGap = (a.value ?? 0) - a.idealMin, bGap = (b.value ?? 0) - b.idealMin
                if aGap != bGap { return aGap < bGap }
            } else {
                let aDays = a.daysLeft(at: now, staleAfter: limit), bDays = b.daysLeft(at: now, staleAfter: limit)
                if aDays != bDays { return (aDays ?? .infinity) < (bDays ?? .infinity) }
            }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }
}

/// Wording for a days-of-water-left figure.
enum WaterLeft {
    /// "about 9 days of water left"
    static func text(days: Double) -> String {
        switch days {
        case ..<1: return "less than a day of water left"
        case ..<1.5: return "about 1 day of water left"
        case 60...: return "more than 60 days of water left"
        default: return "about \(Int(days.rounded())) days of water left"
        }
    }

    /// "9 days", for tight spaces.
    static func short(days: Double) -> String {
        switch days {
        case ..<1: return "under a day"
        case ..<1.5: return "1 day"
        case 60...: return "60+ days"
        default: return "\(Int(days.rounded())) days"
        }
    }
}

/// The headline for a set of plants: the one thing to do today, or reassurance
/// that there is nothing. The app banner and every widget are drawn from this.
struct PlantSummary {
    enum Kind { case needsWater, noReadings, allGood, noPlants }

    let kind: Kind
    let title: String
    let detail: String
    /// The plant the headline is about: the driest one, or the next one due.
    let focus: PlantSnapshot?
    /// All plants, most urgent first.
    let ordered: [PlantSnapshot]

    init(plants: [PlantSnapshot], at now: Date = .now,
         staleAfter limit: TimeInterval = PlantSnapshot.staleAfter) {
        ordered = plants.sorted(by: PlantSnapshot.byUrgency(at: now, staleAfter: limit))
        let dry = ordered.filter { $0.band(at: now, staleAfter: limit) == .dry }
        let live = ordered.filter { $0.band(at: now, staleAfter: limit) != .unknown }

        if ordered.isEmpty {
            kind = .noPlants
            title = "No plants yet"
            detail = "Open Plant Monitor to load your plants."
            focus = nil
        } else if let first = dry.first {
            kind = .needsWater
            focus = first
            if dry.count == 1 {
                title = "\(first.name) needs water"
                detail = "\(first.displayValue), below its \(first.rangeText) range"
            } else {
                title = "\(dry.count) plants need water"
                detail = dry.map(\.name).joined(separator: ", ")
            }
        } else if live.isEmpty {
            kind = .noReadings
            title = "No recent readings"
            detail = "None of the sensors has reported lately. Check the ESP32 and Home Assistant."
            focus = nil
        } else if let next = live.first(where: { $0.daysLeft(at: now, staleAfter: limit) != nil }),
                  let days = next.daysLeft(at: now, staleAfter: limit) {
            kind = .allGood
            title = "Nothing to water today"
            detail = "Next up: \(next.name), \(WaterLeft.text(days: days))."
            focus = next
        } else {
            kind = .allGood
            title = "Nothing to water today"
            detail = "Every reporting plant is at or above its minimum."
            focus = live.first
        }
    }
}
