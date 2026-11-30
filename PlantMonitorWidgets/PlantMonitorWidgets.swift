import WidgetKit
import SwiftUI

@main
struct PlantMonitorWidgets: WidgetBundle {
    var body: some Widget {
        PlantsWidget()
    }
}

/// "What needs water today", on the Home Screen and the Lock Screen.
struct PlantsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PlantsWidget", provider: PlantsProvider()) { entry in
            PlantsWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Plants Today")
        .description("See which plant needs water, or that none does.")
        .supportedFamilies([.systemSmall, .systemMedium,
                            .accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}

struct PlantsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: PlantsEntry

    var body: some View {
        if !entry.isConfigured {
            SetupView(family: family)
        } else {
            switch family {
            case .systemMedium: MediumView(entry: entry)
            case .accessoryRectangular: RectangularView(entry: entry)
            case .accessoryCircular: CircularView(entry: entry)
            case .accessoryInline: InlineView(entry: entry)
            default: SmallView(entry: entry)
            }
        }
    }
}

// MARK: - Shared pieces

private let staleAfter = PlantSnapshot.widgetStaleAfter

private extension PlantSummary.Kind {
    var icon: String {
        switch self {
        case .needsWater: return "drop.fill"
        case .noReadings, .noPlants: return "exclamationmark.triangle.fill"
        case .allGood: return "checkmark.circle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .needsWater: return .red
        case .noReadings, .noPlants: return .orange
        case .allGood: return .green
        }
    }
}

/// The plant's ideal range on a 0-100% track with a marker at the reading.
private struct MiniRangeBar: View {
    let plant: PlantSnapshot
    let band: MoistureBand

    private func fraction(_ percent: Double) -> CGFloat { CGFloat(min(max(percent / 100, 0), 1)) }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.22))
                Capsule()
                    .fill(Color.green.opacity(0.4))
                    .frame(width: max(width * (fraction(plant.idealMax) - fraction(plant.idealMin)), 0))
                    .offset(x: width * fraction(plant.idealMin))
                if let value = plant.value {
                    Capsule()
                        .fill(band == .unknown ? Color.secondary : band.color)
                        .frame(width: 4, height: 11)
                        .offset(x: min(max(width * fraction(value) - 2, 0), width - 4))
                }
            }
            .frame(height: 11)
        }
        .frame(height: 11)
        .accessibilityHidden(true)
    }
}

// MARK: - Home Screen

private struct SmallView: View {
    let entry: PlantsEntry

    var body: some View {
        let summary = entry.summary
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: summary.kind.icon)
                .font(.title3)
                .foregroundStyle(summary.kind.tint)
            Text(summary.title)
                .font(.headline)
                .lineLimit(3)
                .minimumScaleFactor(0.75)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let focus = summary.focus {
                let band = focus.band(at: entry.date, staleAfter: staleAfter)
                HStack(alignment: .firstTextBaseline) {
                    Text(summary.kind == .needsWater ? focus.rangeText : focus.name)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(focus.displayValue)
                        .font(.system(.title3, design: .rounded, weight: .bold))
                        .monospacedDigit()
                }
                MiniRangeBar(plant: focus, band: band)
            } else {
                Text(summary.detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct MediumView: View {
    let entry: PlantsEntry

    var body: some View {
        let summary = entry.summary
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: summary.kind.icon)
                    .foregroundStyle(summary.kind.tint)
                Text(summary.title)
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            if summary.ordered.isEmpty {
                Text(summary.detail).font(.caption).foregroundStyle(.secondary)
            } else {
                VStack(spacing: 6) {
                    ForEach(summary.ordered.prefix(4)) { plant in
                        let band = plant.band(at: entry.date, staleAfter: staleAfter)
                        HStack(spacing: 8) {
                            Text(plant.name)
                                .font(.caption)
                                .lineLimit(1)
                                .frame(width: 96, alignment: .leading)
                            MiniRangeBar(plant: plant, band: band)
                            Text(plant.displayValue)
                                .font(.system(.caption, design: .rounded, weight: .bold))
                                .monospacedDigit()
                                .foregroundStyle(band == .dry ? Color.red
                                                 : band == .unknown ? Color.secondary : Color.primary)
                                .frame(width: 38, alignment: .trailing)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(plant.name), \(plant.displayValue), \(band.label)")
                    }
                }
                if summary.ordered.count <= 4 {
                    Text(summary.detail)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - Lock Screen

private struct RectangularView: View {
    let entry: PlantsEntry

    var body: some View {
        let summary = entry.summary
        VStack(alignment: .leading, spacing: 1) {
            Label(summary.kind == .allGood ? "Plants are fine" : summary.title,
                  systemImage: summary.kind.icon)
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(line(for: summary))
                .font(.caption)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func line(for summary: PlantSummary) -> String {
        switch summary.kind {
        case .needsWater:
            return summary.detail
        case .allGood:
            if let focus = summary.focus,
               let days = focus.daysLeft(at: entry.date, staleAfter: staleAfter) {
                return "Next: \(focus.name), \(WaterLeft.short(days: days))"
            }
            return "Nothing to water today"
        case .noReadings:
            return "Sensors haven't reported lately"
        case .noPlants:
            return summary.detail
        }
    }
}

private struct CircularView: View {
    let entry: PlantsEntry

    var body: some View {
        let summary = entry.summary
        if let focus = summary.focus, let value = focus.value {
            Gauge(value: min(max(value, 0), 100), in: 0...100) {
                Image(systemName: summary.kind == .needsWater ? "drop.fill" : "leaf.fill")
            } currentValueLabel: {
                Text("\(Int(value.rounded()))")
            }
            .gaugeStyle(.accessoryCircular)
            .accessibilityLabel(summary.title)
            .accessibilityValue("\(focus.name), \(focus.displayValue)")
        } else {
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: summary.kind.icon)
            }
            .accessibilityLabel(summary.title)
        }
    }
}

private struct InlineView: View {
    let entry: PlantsEntry

    var body: some View {
        let summary = entry.summary
        Label(summary.kind == .allGood ? "Plants are fine" : summary.title,
              systemImage: summary.kind == .needsWater ? "drop.fill" : "leaf.fill")
    }
}

private struct SetupView: View {
    let family: WidgetFamily

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "leaf")
            }
        case .accessoryInline:
            Label("Open Plant Monitor", systemImage: "leaf")
        default:
            VStack(alignment: .leading, spacing: 4) {
                Image(systemName: "leaf")
                    .font(.title3)
                    .foregroundStyle(.green)
                Text("Open Plant Monitor once to load your plants.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}
