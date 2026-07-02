import SwiftUI
import SwiftData

@main
struct PlantMonitorApp: App {
    @State private var appState = AppState()

    /// SwiftData container for care profiles + watering history.
    let modelContainer: ModelContainer = {
        do {
            return try ModelContainer(for: PlantProfile.self, WateringEvent.self)
        } catch {
            fatalError("Failed to create ModelContainer: \(error)")
        }
    }()

    init() {
        BackgroundRefresh.register()
    }

    var body: some Scene {
        WindowGroup {
            DashboardView()
                .environment(appState)
        }
        .modelContainer(modelContainer)
    }
}
