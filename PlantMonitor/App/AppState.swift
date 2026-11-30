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

    private static let plantMinimumsKey = "plants.idealMinimums"
    private static let dryAlertedKey = "alerts.dryAlerted"
    private static let climateAvailableKey = "climate.available"

    /// Whether the last climate fetch found at least one thermostat. Remembered so
    /// the Climate tab is there (or not) from the first frame of the next launch.
    static var climateAvailable: Bool {
        get { UserDefaults.standard.bool(forKey: climateAvailableKey) }
        set { UserDefaults.standard.set(newValue, forKey: climateAvailableKey) }
    }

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

    /// entity_id -> that plant's ideal minimum, mirrored out of SwiftData so the
    /// background refresh task can decide "dry" without opening the model store.
    static var plantMinimums: [String: Double] {
        get { UserDefaults.standard.dictionary(forKey: plantMinimumsKey) as? [String: Double] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: plantMinimumsKey) }
    }

    /// The level below which a plant alerts: its own ideal minimum, or the old global
    /// threshold for a plant whose profile hasn't been mirrored yet.
    static func dryMinimum(for entityId: String) -> Double {
        plantMinimums[entityId] ?? dryThreshold
    }

    /// Plants that have already alerted for their current dry spell. Persisted so the
    /// background task and the foreground poll share one answer.
    static var dryAlerted: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: dryAlertedKey) ?? []) }
        set { UserDefaults.standard.set(Array(newValue).sorted(), forKey: dryAlertedKey) }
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

/// The app's top-level tabs. Held in `AppState` so one screen can send the user to another.
enum AppTab: Hashable {
    case today, climate
}

/// App-wide state: the Supabase client, the latest sensor snapshot, and polling.
@Observable
final class AppState {
    let client = SupabaseClient()
    let auth = SupabaseAuth()

    var sensors: [MoistureSensor] = []
    var thermostats: [ThermostatSnapshot] = []
    var selectedTab: AppTab = .today
    /// entity_id -> how fast that plant is drying, worked out from its recent history.
    /// Absent when there isn't enough of a dry-down to measure (e.g. just watered).
    var forecasts: [String: DryingForecast] = [:]
    /// Plant-fetch error. Kept separate from `climateError` so a failure in one
    /// tab never surfaces on the other — they refresh independently, and whichever
    /// finished last would otherwise win.
    var lastError: String?
    var climateError: String?
    /// True when the Supabase project has no climate tables yet. Shown as a setup
    /// step on the Climate tab rather than as a connection failure.
    var climateNeedsSetup = false
    /// The Climate tab is shown only once there is a thermostat to show. Until the
    /// Nest is connected it would be a permanent "not set up" screen.
    var showsClimate: Bool {
        didSet {
            AppSettings.climateAvailable = showsClimate
            if !showsClimate { selectedTab = .today }
        }
    }
    var isLoading = false
    /// False until the first plant fetch has finished, so launch shows a spinner
    /// rather than a flash of the "No plants yet" screen.
    var hasLoadedPlants = false

    /// entityId -> the setpoint the user just asked for, shown until a reading confirms
    /// it (within 0.3°C) or 120s pass. HA pushes readings only every 5 minutes, so
    /// without this the UI would snap back to the stale server value right after a tap
    /// and look broken.
    var pendingSetpointC: [String: Double] = [:]
    /// When each pending entry was set, so `refreshClimate` can expire stale ones.
    private var pendingSetpointSetAt: [String: Date] = [:]

    /// Display unit for the Climate tab. Storage is always Celsius; this only affects
    /// rendering.
    var useFahrenheit: Bool {
        didSet { AppSettings.useFahrenheit = useFahrenheit }
    }

    private var pollTask: Task<Void, Never>?

    init() {
        useFahrenheit = AppSettings.useFahrenheit
        showsClimate = AppSettings.climateAvailable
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
            hasLoadedPlants = true
            await NotificationManager.notifyDryPlants(sensors)
        } catch {
            // A request cut short because polling stopped isn't a failure worth showing.
            guard !Self.isCancellation(error) else { return }
            lastError = error.localizedDescription
            hasLoadedPlants = true
        }
    }

    private static func isCancellation(_ error: Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    /// Mirrors `refresh()` for the Climate tab's thermostats.
    @MainActor
    func refreshClimate() async {
        guard isConfigured else { return }
        do {
            thermostats = try await client.fetchThermostats()
            climateError = nil
            climateNeedsSetup = false
            if showsClimate != !thermostats.isEmpty { showsClimate = !thermostats.isEmpty }
            reconcilePendingSetpoints()
        } catch {
            guard !Self.isCancellation(error) else { return }
            if case SupabaseError.missingSchema = error {
                // The plants tables exist but the climate ones were never created.
                climateNeedsSetup = true
                climateError = nil
                if showsClimate { showsClimate = false }
            } else {
                climateError = error.localizedDescription
            }
        }
    }

    /// Clears a pending setpoint once a freshly-fetched reading confirms it (within
    /// 0.3°C) or 120s have passed, whichever comes first. Called from `refreshClimate`
    /// — the actual arrival point for readings — rather than a detached timer, so there
    /// is nothing separate to cancel or leak.
    @MainActor
    private func reconcilePendingSetpoints() {
        guard !pendingSetpointC.isEmpty else { return }
        let now = Date()
        for (entityId, pending) in pendingSetpointC {
            let timedOut = now.timeIntervalSince(pendingSetpointSetAt[entityId] ?? now) > 120
            let confirmed = thermostats
                .first { $0.entityId == entityId }?
                .setpointC
                .map { abs($0 - pending) <= 0.3 } ?? false
            if confirmed || timedOut {
                pendingSetpointC.removeValue(forKey: entityId)
                pendingSetpointSetAt.removeValue(forKey: entityId)
            }
        }
    }

    /// Sends a thermostat command. Requires sign-in; on failure sets `climateError`
    /// (never `lastError` — a climate failure must never surface on the Plants tab).
    @MainActor
    func send(_ command: ThermostatCommand, to entityId: String) async {
        if case .setTemperature(let celsius) = command {
            // Written first so the UI updates instantly, before the network call.
            pendingSetpointC[entityId] = celsius
            pendingSetpointSetAt[entityId] = Date()
        }
        do {
            let token = try await auth.validAccessToken()
            try await client.sendCommand(command, to: entityId, accessToken: token)
        } catch {
            climateError = error.localizedDescription
        }
    }

    /// Polls every 60s while the dashboard is on screen (Home Assistant pushes every 5 min).
    @MainActor
    func startPolling(interval: TimeInterval = 60) {
        // Already polling: leave the in-flight request alone rather than cancel and
        // restart it every time the app becomes active again.
        guard pollTask == nil else { return }
        pollTask = Task {
            var tick = 0
            while !Task.isCancelled {
                await refresh()
                // While climate isn't set up there's nothing to poll; look again
                // every 15 minutes in case the tables have appeared.
                if !climateNeedsSetup || tick % 15 == 0 { await refreshClimate() }
                tick += 1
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
