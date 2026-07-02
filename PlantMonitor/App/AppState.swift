import SwiftUI
import Observation

/// App-wide state: the HA client, the latest sensor snapshot, polling, and the dry threshold.
@Observable
final class AppState {
    let client = HomeAssistantClient()

    var sensors: [MoistureSensor] = []
    var lastError: String?
    var isLoading = false

    /// Below this percent a plant is considered "dry" for alerts.
    var dryThreshold: Double {
        didSet { UserDefaults.standard.set(dryThreshold, forKey: "ha.dryThreshold") }
    }

    private var pollTask: Task<Void, Never>?

    init() {
        let stored = UserDefaults.standard.double(forKey: "ha.dryThreshold")
        dryThreshold = stored == 0 ? 25 : stored
    }

    var isConfigured: Bool { client.isConfigured }

    @MainActor
    func refresh() async {
        guard isConfigured else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            sensors = try await client.fetchMoistureSensors()
            lastError = nil
            await NotificationManager.notifyDryPlants(sensors, threshold: dryThreshold)
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Polls every 60s while the dashboard is on screen (sensors update every 60s).
    @MainActor
    func startPolling(interval: TimeInterval = 60) {
        stopPolling()
        pollTask = Task {
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    func sensor(for entityId: String) -> MoistureSensor? {
        sensors.first { $0.id == entityId }
    }
}
