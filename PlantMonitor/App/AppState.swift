import SwiftUI
import Observation

/// Small persisted settings that outlive a single `AppState`, so the background
/// refresh task can read them without building one.
enum AppSettings {
    private static let dryThresholdKey = "supabase.dryThreshold"
    /// The key used by the Home Assistant build, read once so an upgrading user
    /// keeps the threshold they chose.
    private static let legacyDryThresholdKey = "ha.dryThreshold"
    private static let useFahrenheitKey = "supabase.useFahrenheit"

    static let defaultDryThreshold: Double = 25

    static var dryThreshold: Double {
        get {
            let defaults = UserDefaults.standard
            if defaults.double(forKey: dryThresholdKey) > 0 {
                return defaults.double(forKey: dryThresholdKey)
            }
            let legacy = defaults.double(forKey: legacyDryThresholdKey)
            return legacy > 0 ? legacy : defaultDryThreshold
        }
        set { UserDefaults.standard.set(newValue, forKey: dryThresholdKey) }
    }

    /// Defaults to true. `UserDefaults.bool(forKey:)` returns false for a key that was
    /// never set, so an unset key has to be detected explicitly or every fresh install
    /// would silently start in Celsius.
    static var useFahrenheit: Bool {
        get {
            let defaults = UserDefaults.standard
            guard defaults.object(forKey: useFahrenheitKey) != nil else { return true }
            return defaults.bool(forKey: useFahrenheitKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: useFahrenheitKey) }
    }
}

/// App-wide state: the Supabase client, the latest sensor snapshot, polling, and the dry threshold.
@Observable
final class AppState {
    let client = SupabaseClient()

    var sensors: [MoistureSensor] = []
    var thermostats: [ThermostatSnapshot] = []
    /// Plant-fetch error. Kept separate from `climateError` so a failure in one
    /// tab never surfaces on the other — they refresh independently, and whichever
    /// finished last would otherwise win.
    var lastError: String?
    var climateError: String?
    var isLoading = false

    /// Below this percent a plant is considered "dry" for alerts.
    var dryThreshold: Double {
        didSet { AppSettings.dryThreshold = dryThreshold }
    }

    /// Display unit for the Climate tab. Storage is always Celsius; this only affects
    /// rendering.
    var useFahrenheit: Bool {
        didSet { AppSettings.useFahrenheit = useFahrenheit }
    }

    private var pollTask: Task<Void, Never>?

    init() {
        dryThreshold = AppSettings.dryThreshold
        useFahrenheit = AppSettings.useFahrenheit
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

    /// Mirrors `refresh()` for the Climate tab's thermostats.
    @MainActor
    func refreshClimate() async {
        guard isConfigured else { return }
        do {
            thermostats = try await client.fetchThermostats()
            climateError = nil
        } catch {
            climateError = error.localizedDescription
        }
    }

    /// Polls every 60s while the dashboard is on screen (Home Assistant pushes every 5 min).
    @MainActor
    func startPolling(interval: TimeInterval = 60) {
        stopPolling()
        pollTask = Task {
            while !Task.isCancelled {
                await refresh()
                await refreshClimate()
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
