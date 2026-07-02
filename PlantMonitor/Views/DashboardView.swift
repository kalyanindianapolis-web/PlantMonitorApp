import SwiftUI
import SwiftData

/// Grid of all plants with live gauges + photos. The home screen of the app.
struct DashboardView: View {
    @Environment(AppState.self) private var app
    @Environment(\.modelContext) private var context
    @Query private var profiles: [PlantProfile]

    private let columns = [GridItem(.adaptive(minimum: 160), spacing: 16)]

    var body: some View {
        NavigationStack {
            Group {
                if !app.isConfigured {
                    notConfigured
                } else if app.sensors.isEmpty && app.isLoading {
                    ProgressView("Loading plants…")
                } else if app.sensors.isEmpty {
                    empty
                } else {
                    grid
                }
            }
            .navigationTitle("Plants")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        SettingsView()
                    } label: {
                        Image(systemName: "gearshape")
                    }
                }
            }
            .refreshable { await app.refresh() }
        }
        .task {
            await NotificationManager.requestAuthorization()
            BackgroundRefresh.schedule()
            app.startPolling()
        }
        // Runs once when the sensor list first loads (and again only if it changes).
        .task(id: app.sensors.map(\.id)) { await bootstrap() }
        .onDisappear { app.stopPolling() }
    }

    private func profile(for entityId: String) -> PlantProfile? {
        profiles.first { $0.entityId == entityId }
    }

    private var grid: some View {
        ScrollView {
            if let error = app.lastError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
            }
            LazyVGrid(columns: columns, spacing: 16) {
                ForEach(app.sensors) { sensor in
                    NavigationLink(value: sensor) {
                        PlantCard(sensor: sensor, profile: profile(for: sensor.id))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding()
        }
        .navigationDestination(for: MoistureSensor.self) { sensor in
            PlantDetailView(entityId: sensor.id)
        }
    }

    private var notConfigured: some View {
        ContentUnavailableView {
            Label("Connect to Home Assistant", systemImage: "house")
        } description: {
            Text("Add your Home Assistant URL and access token to see your plants.")
        } actions: {
            NavigationLink("Open Settings") { SettingsView() }
                .buttonStyle(.borderedProminent)
        }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label(app.lastError == nil ? "No moisture sensors" : "Couldn't reach Home Assistant",
                  systemImage: app.lastError == nil ? "drop" : "wifi.exclamationmark")
        } description: {
            if let error = app.lastError {
                Text(error)
            } else {
                Text("Connected, but no entities ending in “_moisture” were found in Home Assistant.")
            }
        } actions: {
            Button("Retry") { Task { await app.refresh() } }
                .buttonStyle(.borderedProminent)
            NavigationLink("Open Settings") { SettingsView() }
        }
    }

    // MARK: - Bootstrap: profiles, photos, watering auto-detection

    @MainActor
    private func bootstrap() async {
        guard !app.sensors.isEmpty else { return }

        // 1. Make sure every sensor has a profile, and keep auto names in sync with
        //    the (now prefix-stripped) sensor name unless the user renamed it.
        let current = (try? context.fetch(FetchDescriptor<PlantProfile>())) ?? []
        var byEntity = Dictionary(uniqueKeysWithValues: current.map { ($0.entityId, $0) })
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

        // 2. Auto-detect waterings from the last 7 days of history.
        for sensor in app.sensors {
            guard let profile = byEntity[sensor.id] else { continue }
            if let readings = try? await app.client.fetchHistory(
                entityId: sensor.id, since: .now.addingTimeInterval(-7 * 86_400)) {
                WateringDetector.apply(readings: readings, to: profile, in: context)
            }
        }
    }
}

/// One plant tile: photo, name, gauge, status.
struct PlantCard: View {
    let sensor: MoistureSensor
    let profile: PlantProfile?

    var body: some View {
        VStack(spacing: 8) {
            PlantPhoto(profile: profile, height: 96)
            Text(profile?.displayName ?? sensor.name)
                .font(.headline)
                .lineLimit(1)
            MoistureGauge(value: sensor.value, size: 60)
            Text(sensor.band.label)
                .font(.caption)
                .foregroundStyle(sensor.band.color)
        }
        .frame(maxWidth: .infinity)
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
    }
}
