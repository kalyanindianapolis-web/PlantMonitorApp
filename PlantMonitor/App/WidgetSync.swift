import Foundation
import WidgetKit

/// Hands the widgets what they need: where to fetch readings, and every plant
/// with its range and drying rate. Called whenever any of that changes.
enum WidgetSync {
    static func publish(plants: [PlantSnapshot], client: SupabaseClient) {
        guard let key = client.resolvedKey, !plants.isEmpty else { return }
        let previous = SharedStore.load()
        let data = WidgetData(baseURL: client.baseURLString, apiKey: key,
                              plants: plants, savedAt: .now)
        // Skip the write and the reload when nothing a widget shows has changed.
        if let previous, previous.plants == plants,
           previous.baseURL == data.baseURL, previous.apiKey == data.apiKey { return }
        SharedStore.save(data)
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Background refresh has fresh readings but no access to care profiles, so it
    /// updates the values in place and keeps the ranges the app last shared.
    static func updateReadings(from sensors: [MoistureSensor]) {
        guard var data = SharedStore.load() else { return }
        let byId = Dictionary(sensors.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var changed = false
        for index in data.plants.indices {
            guard let sensor = byId[data.plants[index].id] else { continue }
            if data.plants[index].value != sensor.value || data.plants[index].recordedAt != sensor.lastUpdated {
                data.plants[index].value = sensor.value
                data.plants[index].recordedAt = sensor.lastUpdated
                changed = true
            }
        }
        guard changed else { return }
        data.savedAt = .now
        SharedStore.save(data)
        WidgetCenter.shared.reloadAllTimelines()
    }
}
