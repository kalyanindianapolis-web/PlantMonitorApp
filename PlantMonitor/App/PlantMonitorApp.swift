import SwiftUI
import SwiftData

@main
struct PlantMonitorApp: App {
    @State private var appState = AppState()
    @Environment(\.scenePhase) private var scenePhase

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
            TabView {
                DashboardView()
                    .tabItem { Label("Plants", systemImage: "leaf.fill") }
                ClimateView()
                    .tabItem { Label("Climate", systemImage: "thermometer.medium") }
            }
            .environment(appState)
            // Polling is owned here, at the root, not by either tab. When each tab
            // started and stopped it in its own .task/.onDisappear, switching tabs
            // raced: SwiftUI doesn't guarantee the incoming view's .task runs after
            // the outgoing view's .onDisappear, so the tab being left would tear
            // down the poll the tab being entered had just started, and refreshes
            // silently stopped until the next tab switch.
            .task { appState.startPolling() }
            .onChange(of: scenePhase) { _, phase in
                // Don't keep polling a backgrounded app — BackgroundRefresh covers
                // that case, and this is the behaviour the per-tab .onDisappear
                // used to give us for free.
                if phase == .active {
                    appState.startPolling()
                } else {
                    appState.stopPolling()
                }
            }
        }
        .modelContainer(modelContainer)
    }
}
