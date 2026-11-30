import Foundation

/// What the app hands to the widgets: where to fetch readings from, and every
/// plant with its range and drying rate as the app last knew them.
struct WidgetData: Codable, Equatable {
    var baseURL: String
    /// The anon (public) key. It already ships inside the app; it is never the
    /// service_role key.
    var apiKey: String
    var plants: [PlantSnapshot]
    var savedAt: Date
}

/// App Group storage shared between the app and its widget extension.
enum SharedStore {
    static let appGroup = "group.com.kalyanhari.plantmonitor"
    private static let key = "widget.data"

    private static var defaults: UserDefaults? { UserDefaults(suiteName: appGroup) }

    static func load() -> WidgetData? {
        guard let data = defaults?.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(WidgetData.self, from: data)
    }

    static func save(_ value: WidgetData) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults?.set(data, forKey: key)
    }
}
