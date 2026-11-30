import Foundation
import SwiftData

/// User-authored care profile for a plant, keyed to its HA sensor entity.
/// Stored locally with SwiftData; independent of HA so it survives renames.
@Model
final class PlantProfile {
    /// HA entity_id this profile is mapped to, e.g. "sensor.snake_plant_moisture".
    @Attribute(.unique) var entityId: String
    var displayName: String
    var species: String
    var idealMin: Double
    var idealMax: Double
    var lightNotes: String
    var wateringNotes: String
    /// Reminder cadence; 0 disables the reminder.
    var wateringIntervalDays: Int
    /// User-added photo for this plant.
    @Attribute(.externalStorage) var photoData: Data?
    /// True once the user edits the name, so we stop auto-syncing it from the sensor.
    var nameIsCustom: Bool = false

    @Relationship(deleteRule: .cascade, inverse: \WateringEvent.plant)
    var wateringEvents: [WateringEvent] = []

    init(
        entityId: String,
        displayName: String,
        species: String = "",
        idealMin: Double = 30,
        idealMax: Double = 60,
        lightNotes: String = "",
        wateringNotes: String = "",
        wateringIntervalDays: Int = 7,
        photoData: Data? = nil,
        nameIsCustom: Bool = false
    ) {
        self.entityId = entityId
        self.displayName = displayName
        self.species = species
        self.idealMin = idealMin
        self.idealMax = idealMax
        self.lightNotes = lightNotes
        self.wateringNotes = wateringNotes
        self.wateringIntervalDays = wateringIntervalDays
        self.photoData = photoData
        self.nameIsCustom = nameIsCustom
    }

    var lastWatered: Date? {
        wateringEvents.map(\.date).max()
    }

    var daysSinceWatered: Int? {
        guard let last = lastWatered else { return nil }
        return Calendar.current.dateComponents([.day], from: last, to: .now).day
    }

    /// Re-schedules (or cancels) this plant's watering reminder from its newest
    /// logged watering and its interval. Call after a watering is logged or the
    /// profile is edited.
    func refreshWateringReminder() {
        NotificationManager.updateWateringReminder(
            plantName: displayName, entityId: entityId,
            lastWatered: lastWatered, intervalDays: wateringIntervalDays)
    }

    /// True when the watering interval has elapsed since the last logged watering.
    var isWateringOverdue: Bool {
        guard wateringIntervalDays > 0, let days = daysSinceWatered else { return false }
        return days >= wateringIntervalDays
    }
}
