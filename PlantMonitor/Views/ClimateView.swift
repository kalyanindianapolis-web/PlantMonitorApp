import SwiftUI

/// List of thermostats with live readings. The Climate tab.
struct ClimateView: View {
    @Environment(AppState.self) private var app

    var body: some View {
        NavigationStack {
            Group {
                if !app.isConfigured {
                    notConfigured
                } else if app.thermostats.isEmpty && app.isLoading {
                    ProgressView("Loading thermostats…")
                } else if app.thermostats.isEmpty {
                    empty
                } else {
                    list
                }
            }
            .navigationTitle("Climate")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        SettingsView()
                    } label: {
                        Image(systemName: "gearshape")
                    }
                }
            }
            .refreshable { await app.refreshClimate() }
        }
    }

    private var list: some View {
        ScrollView {
            if let error = app.climateError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
            }
            LazyVStack(spacing: 12) {
                ForEach(app.thermostats) { thermostat in
                    NavigationLink(value: thermostat) {
                        ThermostatCard(thermostat: thermostat, useFahrenheit: app.useFahrenheit)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding()
        }
        .navigationDestination(for: ThermostatSnapshot.self) { thermostat in
            ThermostatDetailView(thermostat: thermostat)
        }
    }

    private var notConfigured: some View {
        ContentUnavailableView {
            Label("Connect to Supabase", systemImage: "externaldrive.badge.icloud")
        } description: {
            Text("Add your Supabase project URL and anon key to see your thermostats.")
        } actions: {
            NavigationLink("Open Settings") { SettingsView() }
                .buttonStyle(.borderedProminent)
        }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label(app.climateError == nil ? "No thermostats yet" : "Couldn't reach Supabase",
                  systemImage: app.climateError == nil ? "thermometer" : "wifi.exclamationmark")
        } description: {
            if let error = app.climateError {
                Text(error)
            } else {
                Text("Connected, but the thermostats table is empty. Add a row to the thermostats table to see it here.")
            }
        } actions: {
            Button("Retry") { Task { await app.refreshClimate() } }
                .buttonStyle(.borderedProminent)
            NavigationLink("Open Settings") { SettingsView() }
        }
    }
}

/// One thermostat tile: name, current temperature, humidity, setpoint, and hvac state.
private struct ThermostatCard: View {
    let thermostat: ThermostatSnapshot
    let useFahrenheit: Bool

    /// Nest readings older than this are treated as stale. A dead OAuth token is the
    /// known silent failure mode for this integration — the card would otherwise look
    /// fine while quietly showing hours-old data, so staleness has to be visible.
    private static let staleAfter: TimeInterval = 60 * 60

    private var unitSuffix: String { useFahrenheit ? "°F" : "°C" }

    private func format(_ celsius: Double?) -> String {
        guard let celsius else { return "—" }
        let value = useFahrenheit ? celsius.asFahrenheit : celsius
        return "\(Int(value.rounded()))\(unitSuffix)"
    }

    private var tint: Color {
        switch thermostat.hvacAction {
        case .heating: return .orange
        case .cooling: return .blue
        case .idle, .off, .unknown: return .secondary
        }
    }

    private var isStale: Bool {
        guard let recordedAt = thermostat.recordedAt else { return true }
        return Date().timeIntervalSince(recordedAt) > Self.staleAfter
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(thermostat.name)
                    .font(.headline)
                Spacer()
                Label(thermostat.hvacAction.label, systemImage: thermostat.hvacAction.systemImage)
                    .font(.subheadline)
                    .foregroundStyle(tint)
            }

            Text(format(thermostat.temperatureC))
                .font(.system(size: 40, weight: .bold, design: .rounded))
                .monospacedDigit()

            HStack(spacing: 16) {
                if let humidity = thermostat.humidity {
                    Label("\(Int(humidity))%", systemImage: "humidity")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if thermostat.setpointC != nil {
                    Label("Set to \(format(thermostat.setpointC))", systemImage: "target")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            if let recordedAt = thermostat.recordedAt {
                Label {
                    Text("Updated ") + Text(recordedAt, style: .relative)
                } icon: {
                    Image(systemName: isStale ? "exclamationmark.triangle" : "clock")
                }
                .font(.caption2)
                .foregroundStyle(isStale ? .orange : .secondary)
            } else {
                Label("Never updated — check the Nest connection", systemImage: "exclamationmark.triangle")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
    }
}

/// Temperature history for one thermostat. Lightweight by design — a range picker and
/// a chart, nothing more.
private struct ThermostatDetailView: View {
    @Environment(AppState.self) private var app
    let thermostat: ThermostatSnapshot

    @State private var range: HistoryRange = .day
    @State private var points: [ClimatePoint] = []
    @State private var isLoading = false
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker("Range", selection: $range) {
                    ForEach(HistoryRange.allCases) { range in
                        Text(range.rawValue).tag(range)
                    }
                }
                .pickerStyle(.segmented)

                if isLoading && points.isEmpty {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                } else if let error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                } else if points.isEmpty {
                    Text("No temperature history yet for this thermostat.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ClimateChart(points: points, useFahrenheit: app.useFahrenheit)
                }
            }
            .padding()
        }
        .navigationTitle(thermostat.name)
        .task(id: range) { await loadHistory() }
    }

    private func loadHistory() async {
        isLoading = true
        defer { isLoading = false }
        do {
            points = try await app.client.fetchClimateHistory(
                entityId: thermostat.entityId, metric: .temperature, since: range.since)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
