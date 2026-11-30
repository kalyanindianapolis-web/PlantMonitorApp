import SwiftUI
import SwiftData

/// Detail screen: the reading against the plant's range, a history chart with
/// waterings and a forecast, the drying figures, the watering log, and care notes.
struct PlantDetailView: View {
    let entityId: String

    @Environment(AppState.self) private var app
    @Environment(\.modelContext) private var context
    @Query private var profiles: [PlantProfile]

    /// A week by default: most plants dry over days, so 24 hours is a near-flat line.
    @State private var range: HistoryRange = .week
    /// Thinned for drawing. The full-resolution samples are only needed for
    /// watering detection and the forecast, which run before they are thinned.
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
    private var idealMin: Double { profile?.idealMin ?? MoistureBand.defaultMin }
    private var idealMax: Double { profile?.idealMax ?? MoistureBand.defaultMax }
    private var rangeText: String { "\(Int(idealMin))–\(Int(idealMax))%" }

    /// Days of water left, when there's a live reading and a measured drying rate.
    private var daysLeft: Double? {
        guard let sensor, let value = sensor.value, !sensor.isStale,
              let forecast = app.forecasts[entityId] else { return nil }
        return forecast.daysLeft(current: value, minimum: idealMin)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                header
                historySection
                statsSection
                wateringSection
                if let profile { careSection(profile) }
            }
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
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
        TimelineView(.everyMinute) { _ in
            let band = sensor?.band(for: profile) ?? .unknown
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    PlantPhoto(profile: profile, height: 72, cornerRadius: 16)
                        .frame(width: 72)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(profile?.displayName ?? sensor?.name ?? "Plant")
                            .font(.title2.weight(.bold))
                            .lineLimit(2)
                        if let species = profile?.species, !species.isEmpty {
                            Text(species).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 8)
                    Text(sensor?.displayValue ?? "—")
                        .font(.system(size: 44, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(band == .unknown ? .secondary : .primary)
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                }
                Text(verdict(for: band))
                    .font(.headline)
                    .foregroundStyle(band.color)
                RangeBar(value: sensor?.value, idealMin: idealMin, idealMax: idealMax,
                         band: band, height: 10)
                if let sensor { ReadingAgeLabel(sensor: sensor) }
            }
        }
    }

    private func verdict(for band: MoistureBand) -> String {
        switch band {
        case .dry: return "Needs water: below its \(rangeText) range"
        case .drying: return "Water soon: close to its \(Int(idealMin))% minimum"
        case .moist: return "Inside its \(rangeText) range"
        case .wet: return "Above its \(rangeText) range"
        case .unknown: return sensor?.value == nil ? "No readings yet" : "Sensor isn't reporting"
        }
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Range", selection: $range) {
                ForEach(HistoryRange.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)

            if isLoadingHistory && readings.isEmpty {
                ProgressView().frame(maxWidth: .infinity).frame(height: 220)
            } else if let historyError {
                Label(historyError, systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(.orange).frame(height: 220)
            } else if readings.isEmpty {
                Text("No history yet.").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity).frame(height: 220)
            } else {
                MoistureChart(readings: readings,
                              idealMin: profile?.idealMin,
                              idealMax: profile?.idealMax,
                              waterings: profile?.wateringEvents.map(\.date) ?? [],
                              forecastEnd: forecastEnd)
                    .opacity(isLoadingHistory ? 0.5 : 1)
            }
        }
    }

    /// End of the dashed forecast line: where the level reaches the plant's minimum,
    /// or a point part-way there if that is further out than the chart has room for.
    private var forecastEnd: MoistureReading? {
        guard let last = readings.last, let first = readings.first,
              let forecast = app.forecasts[entityId], let daysLeft, daysLeft > 0 else { return nil }
        let windowDays = last.date.timeIntervalSince(first.date) / 86_400
        let drawnDays = min(daysLeft, max(windowDays * 0.3, 0.25))
        return MoistureReading(date: last.date.addingTimeInterval(drawnDays * 86_400),
                               value: last.value - forecast.lossPerDay * drawnDays)
    }

    private var statsSection: some View {
        HStack(alignment: .top, spacing: 10) {
            StatTile(value: app.forecasts[entityId].map { String(format: "%.1f%%", $0.lossPerDay) } ?? "—",
                     caption: "lost per day")
            if daysLeft == 0 {
                StatTile(value: "below", caption: "its minimum")
            } else {
                StatTile(value: daysLeftValue, caption: "until its minimum")
            }
            StatTile(value: sinceWateredValue, caption: "since watering")
        }
    }

    private var daysLeftValue: String {
        guard let daysLeft else { return "—" }
        switch daysLeft {
        case ..<1: return "<1 day"
        case 60...: return "60+ days"
        default:
            let days = Int(daysLeft.rounded())
            return days == 1 ? "1 day" : "\(days) days"
        }
    }

    private var sinceWateredValue: String {
        guard let days = profile?.daysSinceWatered else { return "—" }
        switch days {
        case 0: return "today"
        case 1: return "1 day"
        default: return "\(days) days"
        }
    }

    private var wateringSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Last watered").font(.caption).foregroundStyle(.secondary)
                    Text(wateredSummary).font(.headline)
                }
                Spacer()
                Button {
                    logWatering()
                } label: {
                    Label("Log watering", systemImage: "drop.fill")
                }
                .buttonStyle(.borderedProminent)
            }
            if let profile, profile.isWateringOverdue {
                Label("Overdue by your \(profile.wateringIntervalDays)-day schedule",
                      systemImage: "clock.badge.exclamationmark")
                    .font(.footnote).foregroundStyle(.orange)
            }
            let recent = (profile?.wateringEvents.map(\.date) ?? []).sorted(by: >).prefix(4)
            if recent.count > 1 {
                Divider()
                ForEach(Array(recent), id: \.self) { date in
                    Label {
                        Text(date, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
                    } icon: {
                        Image(systemName: "drop").foregroundStyle(.blue)
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
            }
            Text("Logged automatically when moisture jumps more than 40 points.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private func careSection(_ profile: PlantProfile) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Care").font(.headline)
            LabeledContent("Ideal moisture", value: "\(Int(profile.idealMin))–\(Int(profile.idealMax))%")
            if profile.wateringIntervalDays > 0 {
                LabeledContent("Reminder", value: "Every \(profile.wateringIntervalDays) days")
            }
            if !profile.lightNotes.isEmpty { LabeledContent("Light", value: profile.lightNotes) }
            if !profile.wateringNotes.isEmpty { LabeledContent("Watering", value: profile.wateringNotes) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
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
        let target = ensuredProfile()
        context.insert(WateringEvent(date: .now, plant: target))
        try? context.save()
        target.refreshWateringReminder()
    }

    private func loadHistory() async {
        guard app.isConfigured else { return }
        isLoadingHistory = true
        historyError = nil
        defer { isLoadingHistory = false }
        do {
            let all = try await app.client.fetchHistory(entityId: entityId, since: range.since)
            // Auto-detect waterings (>40 point jumps) from the full-resolution history.
            WateringDetector.apply(readings: all, to: ensuredProfile(), in: context)
            // A day is too short to measure a drying rate; keep the Today screen's
            // 7-day figure rather than replacing it with nothing.
            if range != .day { app.forecasts[entityId] = DryingForecast(readings: all) }
            readings = Downsample.moisture(all)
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

/// One figure with its caption, used in a row of three.
private struct StatTile: View {
    let value: String
    let caption: String

    var body: some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(.title3, design: .rounded, weight: .bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(caption)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .padding(.horizontal, 6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }
}
