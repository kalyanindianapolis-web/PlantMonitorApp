import SwiftUI
import SwiftData

/// Detail screen: big gauge, history chart, watering log, care profile, LED control.
struct PlantDetailView: View {
    let entityId: String

    @Environment(AppState.self) private var app
    @Environment(\.modelContext) private var context
    @Query private var profiles: [PlantProfile]

    @State private var range: HistoryRange = .day
    @State private var readings: [MoistureReading] = []
    @State private var isLoadingHistory = false
    @State private var historyError: String?
    @State private var showingEditor = false

    init(entityId: String) {
        self.entityId = entityId
        _profiles = Query(filter: #Predicate<PlantProfile> { $0.entityId == entityId })
    }

    private var sensor: MoistureSensor? { app.sensor(for: entityId) }
    private var profile: PlantProfile? { profiles.first }

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                header
                historySection
                wateringSection
                if let profile { careSection(profile) }
                ledSection
            }
            .padding()
        }
        .navigationTitle(profile?.displayName ?? sensor?.name ?? "Plant")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(profile == nil ? "Add Profile" : "Edit") { showingEditor = true }
            }
        }
        .sheet(isPresented: $showingEditor) {
            PlantEditView(entityId: entityId, existing: profile, fallbackName: sensor?.name ?? "Plant")
        }
        .task(id: range) { await loadHistory() }
    }

    // MARK: Sections

    private var header: some View {
        VStack(spacing: 12) {
            PlantPhoto(profile: profile, height: 200, cornerRadius: 18)
            Text(profile?.displayName ?? sensor?.name ?? "Plant")
                .font(.title2.weight(.semibold))
            if let species = profile?.species, !species.isEmpty {
                Text(species).font(.subheadline).foregroundStyle(.secondary)
            }
            MoistureGauge(value: sensor?.value, size: 140)
            Text(sensor?.band.label ?? "Offline")
                .font(.headline)
                .foregroundStyle((sensor?.band ?? .unknown).color)
        }
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Range", selection: $range) {
                ForEach(HistoryRange.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)

            if isLoadingHistory {
                ProgressView().frame(height: 220)
            } else if let historyError {
                Label(historyError, systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(.orange).frame(height: 220)
            } else if readings.isEmpty {
                Text("No history yet.").foregroundStyle(.secondary).frame(height: 220)
            } else {
                MoistureChart(readings: readings,
                              idealMin: profile?.idealMin,
                              idealMax: profile?.idealMax)
            }
        }
    }

    private var wateringSection: some View {
        VStack(spacing: 12) {
            HStack {
                VStack(alignment: .leading) {
                    Text("Last watered").font(.caption).foregroundStyle(.secondary)
                    Text(wateredSummary).font(.headline)
                }
                Spacer()
                Button {
                    logWatering()
                } label: {
                    Label("Watered", systemImage: "drop.fill")
                }
                .buttonStyle(.borderedProminent)
            }
            Text("Auto-logged when moisture rises more than 40% (e.g. after watering). Tap Watered to log manually.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let profile, profile.isWateringOverdue {
                Label("Overdue by your \(profile.wateringIntervalDays)-day schedule",
                      systemImage: "clock.badge.exclamationmark")
                    .font(.footnote).foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private func careSection(_ profile: PlantProfile) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Care").font(.headline)
            LabeledContent("Ideal moisture", value: "\(Int(profile.idealMin))–\(Int(profile.idealMax))%")
            if !profile.lightNotes.isEmpty { LabeledContent("Light", value: profile.lightNotes) }
            if !profile.wateringNotes.isEmpty { LabeledContent("Watering", value: profile.wateringNotes) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private var ledSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Locate / LED").font(.headline)
            Text("Flash the LED strip to find this plant.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                ledButton("Green", rgb: [0, 255, 0], color: .green)
                ledButton("Yellow", rgb: [255, 180, 0], color: .yellow)
                ledButton("Red", rgb: [255, 0, 0], color: .red)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private func ledButton(_ title: String, rgb: [Int], color: Color) -> some View {
        Button {
            Task { try? await app.client.setLEDColor(rgb: rgb) }
        } label: {
            Text(title).frame(maxWidth: .infinity)
        }
        .tint(color)
        .buttonStyle(.bordered)
    }

    // MARK: Helpers

    private var wateredSummary: String {
        guard let days = profile?.daysSinceWatered else { return "Not logged" }
        switch days {
        case 0: return "Today"
        case 1: return "Yesterday"
        default: return "\(days) days ago"
        }
    }

    private func logWatering() {
        let target: PlantProfile
        if let profile {
            target = profile
        } else {
            // Auto-create a minimal profile so watering can be logged immediately.
            target = PlantProfile(entityId: entityId, displayName: sensor?.name ?? "Plant")
            context.insert(target)
        }
        let event = WateringEvent(date: .now, plant: target)
        context.insert(event)
        try? context.save()
    }

    private func loadHistory() async {
        guard app.isConfigured else { return }
        isLoadingHistory = true
        historyError = nil
        defer { isLoadingHistory = false }
        do {
            readings = try await app.client.fetchHistory(entityId: entityId, since: range.since)
            // Auto-detect waterings (>40% jumps) from the freshly loaded history.
            WateringDetector.apply(readings: readings, to: ensuredProfile(), in: context)
        } catch {
            historyError = error.localizedDescription
        }
    }

    /// Returns the existing profile, creating a minimal one if none exists yet.
    private func ensuredProfile() -> PlantProfile {
        if let profile { return profile }
        let created = PlantProfile(entityId: entityId, displayName: sensor?.name ?? "Plant")
        context.insert(created)
        try? context.save()
        return created
    }
}
