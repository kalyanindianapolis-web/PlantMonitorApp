import Foundation
import SwiftData

/// Infers waterings from moisture history: a rise of more than `threshold`
/// percentage points above the recent low is treated as a watering event.
enum WateringDetector {
    /// A jump larger than this (in percentage points) counts as a watering.
    static let threshold: Double = 40
    /// Two detected waterings closer than this are treated as the same event
    /// (also used to de-dupe against already-logged events).
    static let cooldown: TimeInterval = 2 * 3600  // 2 hours

    /// Pure detection: returns the dates of waterings found in `readings`
    /// that aren't already represented in `existing`.
    static func newWaterings(in readings: [MoistureReading], existing: [Date]) -> [Date] {
        let sorted = readings.sorted { $0.date < $1.date }
        guard var baseline = sorted.first?.value else { return [] }

        var marked = existing
        var found: [Date] = []

        for reading in sorted.dropFirst() {
            if reading.value - baseline > threshold {
                let isDuplicate = marked.contains {
                    abs($0.timeIntervalSince(reading.date)) < cooldown
                }
                if !isDuplicate {
                    found.append(reading.date)
                    marked.append(reading.date)
                }
                baseline = reading.value          // reset so one watering counts once
            } else {
                baseline = min(baseline, reading.value)  // track the drying low point
            }
        }
        return found
    }

    /// Detects new waterings for a profile and persists them as `WateringEvent`s.
    @MainActor
    static func apply(readings: [MoistureReading], to profile: PlantProfile, in context: ModelContext) {
        let existing = profile.wateringEvents.map(\.date)
        let dates = newWaterings(in: readings, existing: existing)
        guard !dates.isEmpty else { return }
        for date in dates {
            context.insert(WateringEvent(date: date, plant: profile))
        }
        try? context.save()
        profile.refreshWateringReminder()
    }
}
