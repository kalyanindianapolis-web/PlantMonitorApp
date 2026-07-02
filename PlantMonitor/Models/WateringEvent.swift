import Foundation
import SwiftData

/// A single logged watering, tapped from the plant detail screen.
@Model
final class WateringEvent {
    var date: Date
    var plant: PlantProfile?

    init(date: Date = .now, plant: PlantProfile? = nil) {
        self.date = date
        self.plant = plant
    }
}
