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
            if app.climateNeedsSetup {
                Label("Climate isn't set up yet", systemImage: "thermometer.medium.slash")
            } else {
                Label(app.climateError == nil ? "No thermostats yet" : "Couldn't reach Supabase",
                      systemImage: app.climateError == nil ? "thermometer" : "wifi.exclamationmark")
            }
        } description: {
            if app.climateNeedsSetup {
                Text("Your Supabase project has no climate tables. Run schema_climate.sql, climate_modes.sql and commands.sql from the supabase folder in the SQL Editor, in that order.")
            } else if let error = app.climateError {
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

/// Temperature history for one thermostat, plus the thermostat controls. Lightweight
/// by design — a range picker, a chart, and the control row, nothing more.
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
                ThermostatControls(thermostat: thermostat)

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
            points = Downsample.climate(try await app.client.fetchClimateHistory(
                entityId: thermostat.entityId, metric: .temperature, since: range.since))
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Setpoint stepper, HVAC mode picker, and eco toggle for one thermostat. Readings
/// (handled above, in the detail view) stay visible to everyone; these controls are
/// disabled until sign-in, per the anon-reads/authenticated-writes split in the
/// controls contract.
private struct ThermostatControls: View {
    @Environment(AppState.self) private var app
    let thermostat: ThermostatSnapshot

    /// Local, optimistic setpoint shown on the stepper. Seeded from the pending/server
    /// value and kept in sync with it except while a tap's debounce is in flight, so a
    /// confirming or timed-out reading from `AppState` can still correct it.
    @State private var setpointC: Double
    @State private var debounceTask: Task<Void, Never>?

    /// Seeded directly from the snapshot's reported mode/preset. `HvacMode` is
    /// `Hashable` now, so the picker binds to it (and to its `nil` "not reported
    /// yet" state) directly, without a String-rawValue workaround.
    @State private var hvacMode: HvacMode?
    @State private var ecoOn: Bool
    @State private var isSendingMode = false
    @State private var isSendingEco = false
    /// Set just before a resync programmatically assigns `hvacMode`/`ecoOn`, so the
    /// `onChange` handlers below — which exist to fire a command on a user tap — can
    /// tell a resync apart from a tap and skip sending one.
    @State private var isSyncingMode = false
    @State private var isSyncingEco = false

    @State private var showSignIn = false

    init(thermostat: ThermostatSnapshot) {
        self.thermostat = thermostat
        _setpointC = State(initialValue: thermostat.setpointC ?? 21)
        _hvacMode = State(initialValue: thermostat.hvacMode)
        _ecoOn = State(initialValue: thermostat.presetEco ?? false)
    }

    /// The live snapshot for this entity, refreshed by polling — not the possibly-stale
    /// value captured when the user navigated in.
    private var current: ThermostatSnapshot {
        app.thermostats.first { $0.entityId == thermostat.entityId } ?? thermostat
    }

    private var isSignedIn: Bool { app.auth.isSignedIn }

    private var isPending: Bool {
        debounceTask != nil || app.pendingSetpointC[thermostat.entityId] != nil
            || isSendingMode || isSendingEco
    }

    private func displayTemperature(_ celsius: Double) -> String {
        let value = app.useFahrenheit ? celsius.asFahrenheit : celsius
        let unit = app.useFahrenheit ? "°F" : "°C"
        return "\(value.rounded(toPlaces: 1))\(unit)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Controls")
                    .font(.headline)
                if isPending {
                    ProgressView()
                        .controlSize(.small)
                }
                Spacer()
            }

            if !isSignedIn {
                Button {
                    showSignIn = true
                } label: {
                    Label("Sign in to control", systemImage: "lock")
                }
                .buttonStyle(.bordered)
            }

            Stepper {
                Text("Setpoint: \(displayTemperature(setpointC))")
            } onIncrement: {
                bumpSetpoint(by: 0.5)
            } onDecrement: {
                bumpSetpoint(by: -0.5)
            }
            .disabled(!isSignedIn)

            Picker("Mode", selection: $hvacMode) {
                ForEach(HvacMode.allCases, id: \.self) { mode in
                    Text(mode.label).tag(mode as HvacMode?)
                }
            }
            .pickerStyle(.segmented)
            .disabled(!isSignedIn)
            .onChange(of: hvacMode) { _, newValue in
                if isSyncingMode { isSyncingMode = false; return }
                guard let mode = newValue else { return }
                isSendingMode = true
                Task {
                    await app.send(.setHvacMode(mode), to: thermostat.entityId)
                    isSendingMode = false
                }
            }

            Toggle("Eco mode", isOn: $ecoOn)
                .disabled(!isSignedIn)
                .onChange(of: ecoOn) { _, newValue in
                    if isSyncingEco { isSyncingEco = false; return }
                    isSendingEco = true
                    Task {
                        await app.send(.setPreset(eco: newValue), to: thermostat.entityId)
                        isSendingEco = false
                    }
                }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .onChange(of: current.setpointC) { _, _ in syncSetpointIfIdle() }
        .onChange(of: app.pendingSetpointC[thermostat.entityId]) { _, _ in syncSetpointIfIdle() }
        .onChange(of: current.hvacMode) { _, newValue in syncHvacModeIfIdle(newValue) }
        .onChange(of: current.presetEco) { _, newValue in syncEcoIfIdle(newValue) }
        .onDisappear { debounceTask?.cancel() }
        .sheet(isPresented: $showSignIn) {
            SignInSheet()
        }
    }

    /// Re-seeds the displayed setpoint from the pending/server value, but only when no
    /// tap's debounce is currently in flight — otherwise a reading arriving mid-edit
    /// would yank the number out from under the user.
    private func syncSetpointIfIdle() {
        guard debounceTask == nil else { return }
        if let value = app.pendingSetpointC[thermostat.entityId] ?? current.setpointC {
            setpointC = value
        }
    }

    /// Re-seeds the mode picker from a refreshed snapshot, but only when no
    /// set_hvac_mode command for this thermostat is in flight — otherwise a poll
    /// landing mid-tap would yank the picker back under the user's finger. Marks the
    /// assignment as a sync first so the `onChange` above doesn't mistake it for a
    /// tap and fire a redundant command.
    private func syncHvacModeIfIdle(_ newValue: HvacMode?) {
        guard !isSendingMode, newValue != hvacMode else { return }
        isSyncingMode = true
        hvacMode = newValue
    }

    /// Same guard, for the eco toggle.
    private func syncEcoIfIdle(_ newValue: Bool?) {
        let resolved = newValue ?? false
        guard !isSendingEco, resolved != ecoOn else { return }
        isSyncingEco = true
        ecoOn = resolved
    }

    /// Updates the displayed setpoint immediately, then debounces the actual command:
    /// only one `send` goes out, 1.5s after the last tap. Google's SDM API caps
    /// thermostat commands at ~5/min and 100/hour per device, so sending on every tap
    /// would exhaust the hourly quota in under a minute.
    private func bumpSetpoint(by delta: Double) {
        setpointC = min(30, max(10, setpointC + delta))
        debounceTask?.cancel()
        let target = setpointC
        debounceTask = Task {
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            await app.send(.setTemperature(celsius: target), to: thermostat.entityId)
            debounceTask = nil
        }
    }
}

private extension Double {
    func rounded(toPlaces places: Int) -> String {
        String(format: "%.\(places)f", self)
    }
}

/// Email + password sign-in, presented as a sheet from the disabled controls.
private struct SignInSheet: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var email = ""
    @State private var password = ""
    @State private var isSigningIn = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Email", text: $email)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.emailAddress)
                    SecureField("Password", text: $password)
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }
            .navigationTitle("Sign In")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSigningIn ? "Signing in…" : "Sign In") {
                        Task { await signIn() }
                    }
                    .disabled(isSigningIn || email.isEmpty || password.isEmpty)
                }
            }
        }
    }

    private func signIn() async {
        isSigningIn = true
        defer { isSigningIn = false }
        do {
            try await app.auth.signIn(email: email, password: password)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
