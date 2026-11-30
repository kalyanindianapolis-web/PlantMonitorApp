import SwiftUI
import SwiftData

/// One plant as the Today screen shows it: the live reading joined with its care
/// profile, the band that follows from the two, and how long its water will last.
struct PlantEntry: Identifiable {
    let sensor: MoistureSensor
    let profile: PlantProfile?
    let band: MoistureBand
    /// Days until the reading reaches the plant's minimum; nil when there's no
    /// measurable dry-down or no live reading.
    let daysLeft: Double?

    var id: String { sensor.id }
    var name: String { profile?.displayName ?? sensor.name }
    var idealMin: Double { profile?.idealMin ?? MoistureBand.defaultMin }
    var idealMax: Double { profile?.idealMax ?? MoistureBand.defaultMax }
    var rangeText: String { "\(Int(idealMin))–\(Int(idealMax))%" }

    init(sensor: MoistureSensor, profile: PlantProfile?, forecast: DryingForecast?) {
        self.sensor = sensor
        self.profile = profile
        let band = sensor.band(for: profile)
        self.band = band
        if let forecast, let value = sensor.value, band != .unknown {
            daysLeft = forecast.daysLeft(current: value,
                                         minimum: profile?.idealMin ?? MoistureBand.defaultMin)
        } else {
            daysLeft = nil
        }
    }

    /// Most urgent first: plants below their minimum (furthest below first), then
    /// sensors that aren't reporting, then everything else by water left.
    static func byUrgency(_ a: PlantEntry, _ b: PlantEntry) -> Bool {
        func rank(_ entry: PlantEntry) -> Int {
            switch entry.band {
            case .dry: return 0
            case .unknown: return 1
            default: return 2
            }
        }
        if rank(a) != rank(b) { return rank(a) < rank(b) }
        if a.band == .dry {
            let aGap = (a.sensor.value ?? 0) - a.idealMin
            let bGap = (b.sensor.value ?? 0) - b.idealMin
            if aGap != bGap { return aGap < bGap }
        } else if a.daysLeft != b.daysLeft {
            return (a.daysLeft ?? .infinity) < (b.daysLeft ?? .infinity)
        }
        return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
    }

    /// The one-line verdict under the plant's name.
    var statusText: String {
        switch band {
        case .unknown:
            return sensor.value == nil ? "No readings yet" : "Sensor isn't reporting"
        case .dry:
            return "Below its \(rangeText) range" + wateredSuffix
        case .wet:
            return "Above its \(rangeText) range" + wateredSuffix
        case .drying, .moist:
            let lead = band == .drying ? "Water soon" : "In range"
            if let daysLeft { return "\(lead) · \(DryingForecast.waterLeftText(days: daysLeft))" }
            return lead + wateredSuffix
        }
    }

    private var wateredSuffix: String {
        guard let days = profile?.daysSinceWatered else { return "" }
        switch days {
        case 0: return " · watered today"
        case 1: return " · watered yesterday"
        default: return " · watered \(days) days ago"
        }
    }
}

/// The home screen: what needs doing today, then every plant against its own range.
struct DashboardView: View {
    @Environment(AppState.self) private var app
    @Environment(\.modelContext) private var context
    @Query private var profiles: [PlantProfile]

    var body: some View {
        NavigationStack {
            Group {
                if !app.isConfigured {
                    notConfigured
                } else if app.sensors.isEmpty && (app.isLoading || !app.hasLoadedPlants) {
                    ProgressView("Loading plants…")
                } else if app.sensors.isEmpty {
                    empty
                } else {
                    today
                }
            }
            .navigationTitle("Today")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        SettingsView()
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Settings")
                }
            }
            .refreshable {
                await app.refresh()
                await app.refreshClimate()
                await loadInsights()
            }
        }
        .task {
            await NotificationManager.requestAuthorization()
            BackgroundRefresh.schedule()
        }
        // Runs once when the sensor list first loads (and again only if it changes).
        .task(id: app.sensors.map(\.id)) { await bootstrap() }
    }

    private var entries: [PlantEntry] {
        let byEntity = Dictionary(profiles.map { ($0.entityId, $0) }, uniquingKeysWith: { first, _ in first })
        return app.sensors
            .map { PlantEntry(sensor: $0, profile: byEntity[$0.id], forecast: app.forecasts[$0.id]) }
            .sorted(by: PlantEntry.byUrgency)
    }

    private var today: some View {
        ScrollView {
            // Re-evaluated every minute so readings go stale on screen even when no
            // new data arrives to trigger a redraw.
            TimelineView(.everyMinute) { _ in
                let entries = entries
                VStack(alignment: .leading, spacing: 16) {
                    if let error = app.lastError {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }

                    TodayBanner(entries: entries)

                    VStack(spacing: 0) {
                        ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                            NavigationLink(value: entry.sensor) {
                                PlantRow(entry: entry)
                            }
                            .buttonStyle(.plain)
                            if index < entries.count - 1 { Divider() }
                        }
                    }
                    .padding(.horizontal, 14)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))

                    ForEach(app.thermostats) { thermostat in
                        Button {
                            app.selectedTab = .climate
                        } label: {
                            ClimateStrip(thermostat: thermostat, useFahrenheit: app.useFahrenheit)
                        }
                        .buttonStyle(.plain)
                    }

                    SensorFreshness(sensors: app.sensors)
                }
                .frame(maxWidth: 700)
                .frame(maxWidth: .infinity)
                .padding()
            }
        }
        .navigationDestination(for: MoistureSensor.self) { sensor in
            PlantDetailView(entityId: sensor.id)
        }
    }

    private var notConfigured: some View {
        ContentUnavailableView {
            Label("Connect to Supabase", systemImage: "externaldrive.badge.icloud")
        } description: {
            Text("Add your Supabase project URL and anon key to see your plants.")
        } actions: {
            NavigationLink("Open Settings") { SettingsView() }
                .buttonStyle(.borderedProminent)
        }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label(app.lastError == nil ? "No plants yet" : "Couldn't reach Supabase",
                  systemImage: app.lastError == nil ? "drop" : "wifi.exclamationmark")
        } description: {
            if let error = app.lastError {
                Text(error)
            } else {
                Text("Connected, but the plants table is empty. Run supabase/schema.sql to add your plants.")
            }
        } actions: {
            Button("Retry") { Task { await app.refresh() } }
                .buttonStyle(.borderedProminent)
            NavigationLink("Open Settings") { SettingsView() }
        }
    }

    // MARK: - Bootstrap: profiles, alert thresholds, reminders, then history insights

    @MainActor
    private func bootstrap() async {
        guard !app.sensors.isEmpty else { return }

        // Make sure every sensor has a profile, and keep auto names in sync with the
        // sensor name unless the user renamed it.
        let current = (try? context.fetch(FetchDescriptor<PlantProfile>())) ?? []
        var byEntity = Dictionary(current.map { ($0.entityId, $0) }, uniquingKeysWith: { first, _ in first })
        for sensor in app.sensors {
            if let profile = byEntity[sensor.id] {
                if !profile.nameIsCustom, profile.displayName != sensor.name {
                    profile.displayName = sensor.name
                }
            } else {
                let profile = PlantProfile(entityId: sensor.id, displayName: sensor.name)
                context.insert(profile)
                byEntity[sensor.id] = profile
            }
        }
        try? context.save()

        // Mirror each plant's ideal minimum where the background task can read it,
        // and make sure a reminder is queued for every plant that has an interval.
        AppSettings.plantMinimums = Dictionary(
            uniqueKeysWithValues: byEntity.map { ($0.key, $0.value.idealMin) })
        for profile in byEntity.values { profile.refreshWateringReminder() }

        await loadInsights()
    }

    /// Pulls the last 7 days for each plant, logs any waterings it shows, and
    /// measures how fast the plant is drying. One plant failing doesn't stop the rest.
    @MainActor
    private func loadInsights() async {
        let current = (try? context.fetch(FetchDescriptor<PlantProfile>())) ?? []
        let byEntity = Dictionary(current.map { ($0.entityId, $0) }, uniquingKeysWith: { first, _ in first })
        for sensor in app.sensors {
            guard let readings = try? await app.client.fetchHistory(
                entityId: sensor.id, since: .now.addingTimeInterval(-7 * 86_400)) else { continue }
            if let profile = byEntity[sensor.id] {
                WateringDetector.apply(readings: readings, to: profile, in: context)
            }
            app.forecasts[sensor.id] = DryingForecast(readings: readings)
        }
    }
}

/// The headline: the one thing to do today, or reassurance that there's nothing.
private struct TodayBanner: View {
    let entries: [PlantEntry]

    var body: some View {
        let dry = entries.filter { $0.band == .dry }
        let live = entries.filter { $0.band != .unknown }

        if let first = dry.first {
            NavigationLink(value: first.sensor) {
                card(tint: .red, icon: "drop.fill",
                     title: dry.count == 1 ? "\(first.name) needs water" : "\(dry.count) plants need water",
                     detail: dry.count == 1
                        ? "\(first.sensor.displayValue), below its \(first.rangeText) range"
                        : dry.map(\.name).joined(separator: ", "),
                     showsChevron: true)
            }
            .buttonStyle(.plain)
        } else if live.isEmpty {
            card(tint: .orange, icon: "exclamationmark.triangle.fill",
                 title: "No recent readings",
                 detail: "None of the sensors has reported in the last 30 minutes. Check the ESP32 and Home Assistant.")
        } else if let next = live.first(where: { $0.daysLeft != nil }), let days = next.daysLeft {
            card(tint: .green, icon: "checkmark.circle.fill",
                 title: "Nothing to water today",
                 detail: "Next up: \(next.name), \(DryingForecast.waterLeftText(days: days)).")
        } else {
            card(tint: .green, icon: "checkmark.circle.fill",
                 title: "Nothing to water today",
                 detail: "Every reporting plant is at or above its minimum.")
        }
    }

    private func card(tint: Color, icon: String, title: String, detail: String,
                      showsChevron: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.title3.weight(.bold))
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 18))
        .accessibilityElement(children: .combine)
    }
}

/// One plant: photo, name, verdict, reading, and where it sits in its own range.
private struct PlantRow: View {
    let entry: PlantEntry

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                PlantPhoto(profile: entry.profile, height: 44, cornerRadius: 11)
                    .frame(width: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.name)
                        .font(.headline)
                        .lineLimit(2)
                    Text(entry.statusText)
                        .font(.caption)
                        .foregroundStyle(entry.band == .dry ? Color.red
                                         : entry.band == .unknown ? Color.orange : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Text(entry.sensor.displayValue)
                    .font(.system(.title2, design: .rounded, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(entry.band == .unknown ? .secondary : .primary)
            }
            RangeBar(value: entry.sensor.value, idealMin: entry.idealMin,
                     idealMax: entry.idealMax, band: entry.band)
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }
}

/// The room's thermostat in one line. Tapping it opens the Climate tab.
private struct ClimateStrip: View {
    let thermostat: ThermostatSnapshot
    let useFahrenheit: Bool

    private func format(_ celsius: Double?) -> String {
        guard let celsius else { return "—" }
        return "\(Int((useFahrenheit ? celsius.asFahrenheit : celsius).rounded()))°"
    }

    private var detail: String {
        var parts: [String] = []
        switch thermostat.hvacAction {
        case .heating: parts.append("Heating to \(format(thermostat.setpointC))")
        case .cooling: parts.append("Cooling to \(format(thermostat.setpointC))")
        case .idle: parts.append("Idle, set to \(format(thermostat.setpointC))")
        case .off: parts.append("Off")
        case .unknown: break
        }
        if let humidity = thermostat.humidity { parts.append("\(Int(humidity.rounded()))% humidity") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: thermostat.hvacAction.systemImage)
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(thermostat.name).font(.headline)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Text(format(thermostat.temperatureC))
                .font(.system(.title2, design: .rounded, weight: .bold))
                .monospacedDigit()
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// One line on how current the plant readings are as a whole.
private struct SensorFreshness: View {
    let sensors: [MoistureSensor]

    var body: some View {
        let silent = sensors.filter { $0.isStale || $0.lastUpdated == nil }.count
        Group {
            if silent > 0 {
                Label("\(silent) of \(sensors.count) sensors not reporting",
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            } else if let oldest = sensors.compactMap(\.lastUpdated).min() {
                Label {
                    Text("All sensors reported ") + Text(oldest, format: .relative(presentation: .named))
                } icon: {
                    Image(systemName: "clock")
                }
                .foregroundStyle(.secondary)
            }
        }
        .font(.caption)
        .padding(.horizontal, 4)
    }
}

/// "5 minutes ago", turning into an orange warning once the reading is stale.
struct ReadingAgeLabel: View {
    let sensor: MoistureSensor

    var body: some View {
        if let updated = sensor.lastUpdated {
            Label {
                Text(updated, format: .relative(presentation: .named))
            } icon: {
                Image(systemName: sensor.isStale ? "exclamationmark.triangle" : "clock")
            }
            .font(.caption2)
            .foregroundStyle(sensor.isStale ? .orange : .secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .accessibilityLabel(sensor.isStale ? "No recent reading" : "Last reading")
            .accessibilityValue(Text(updated, format: .relative(presentation: .named)))
        } else {
            Label("No readings yet", systemImage: "exclamationmark.triangle")
                .font(.caption2)
                .foregroundStyle(.orange)
        }
    }
}
