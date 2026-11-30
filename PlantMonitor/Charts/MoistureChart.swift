import SwiftUI
import Charts

enum HistoryRange: String, CaseIterable, Identifiable {
    case day = "24h"
    case week = "7d"
    case month = "30d"
    var id: String { rawValue }

    var since: Date {
        switch self {
        case .day: return .now.addingTimeInterval(-86_400)
        case .week: return .now.addingTimeInterval(-7 * 86_400)
        case .month: return .now.addingTimeInterval(-30 * 86_400)
        }
    }
}

/// Moisture history with the plant's ideal range shaded, its minimum ruled in,
/// logged waterings marked, and a dashed forecast of where the level is heading.
/// Drag across the chart to read a value.
struct MoistureChart: View {
    let readings: [MoistureReading]
    var idealMin: Double?
    var idealMax: Double?
    /// Logged waterings; only those inside the charted window are drawn.
    var waterings: [Date] = []
    /// Where the dashed forecast line ends. Nil draws no forecast.
    var forecastEnd: MoistureReading?

    @State private var selectedDate: Date?

    private func nearestReading(to date: Date) -> MoistureReading? {
        readings.min {
            abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date))
        }
    }

    private var selected: MoistureReading? {
        selectedDate.flatMap(nearestReading(to:))
    }

    /// Each in-window watering, pinned to the nearest charted sample so the marker
    /// sits on the line.
    private var wateringPoints: [MoistureReading] {
        guard let first = readings.first?.date, let last = readings.last?.date else { return [] }
        var seen = Set<Date>()
        return waterings
            // A watering logged by hand lands a few minutes after the newest sample.
            .filter { $0 >= first && $0 <= last.addingTimeInterval(15 * 60) }
            .compactMap(nearestReading(to:))
            .filter { seen.insert($0.date).inserted }
    }

    private var forecastLine: [MoistureReading] {
        guard let last = readings.last, let forecastEnd, forecastEnd.date > last.date else { return [] }
        return [last, forecastEnd]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            chart
            legend
        }
    }

    private var chart: some View {
        Chart {
            if let lo = idealMin, let hi = idealMax {
                RectangleMark(
                    yStart: .value("Ideal min", lo),
                    yEnd: .value("Ideal max", hi)
                )
                .foregroundStyle(.green.opacity(0.10))
            }
            if let lo = idealMin {
                RuleMark(y: .value("Minimum", lo))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .foregroundStyle(.red.opacity(0.45))
            }
            ForEach(readings) { reading in
                LineMark(
                    x: .value("Time", reading.date),
                    y: .value("Moisture", reading.value),
                    series: .value("Series", "Measured")
                )
                .interpolationMethod(.monotone)
                .foregroundStyle(.tint)
            }
            ForEach(forecastLine) { point in
                LineMark(
                    x: .value("Time", point.date),
                    y: .value("Moisture", point.value),
                    series: .value("Series", "Forecast")
                )
                .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 4]))
                .foregroundStyle(.orange)
            }
            ForEach(wateringPoints) { point in
                PointMark(
                    x: .value("Time", point.date),
                    y: .value("Moisture", point.value)
                )
                .symbol {
                    Image(systemName: "drop.fill")
                        .font(.caption2)
                        .foregroundStyle(.blue)
                }
            }
            if let selected {
                RuleMark(x: .value("Selected", selected.date))
                    .foregroundStyle(Color.secondary.opacity(0.4))
                    .annotation(position: .top,
                                overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                        VStack(spacing: 0) {
                            Text("\(Int(selected.value.rounded()))%")
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                            Text(selected.date, format: .dateTime.month(.abbreviated).day().hour().minute())
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                    }
            }
        }
        .chartYScale(domain: 0...100)
        .chartYAxis {
            AxisMarks(values: [0, 25, 50, 75, 100])
        }
        .chartXSelection(value: $selectedDate)
        .frame(height: 220)
    }

    private var legend: some View {
        HStack(spacing: 14) {
            if idealMin != nil {
                Label("Ideal range", systemImage: "square.fill")
                    .labelStyle(LegendLabelStyle(color: .green.opacity(0.45)))
            }
            if !wateringPoints.isEmpty {
                Label("Watered", systemImage: "drop.fill")
                    .labelStyle(LegendLabelStyle(color: .blue))
            }
            if !forecastLine.isEmpty {
                Label("Forecast", systemImage: "line.diagonal")
                    .labelStyle(LegendLabelStyle(color: .orange))
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }
}

private struct LegendLabelStyle: LabelStyle {
    let color: Color

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.foregroundStyle(color)
            configuration.title
        }
    }
}

/// Thins a long history down to a size a chart can draw smoothly.
///
/// 30 days at one sample every 5 minutes is ~8,600 points per plant, far more than
/// the chart has pixels for. Samples are averaged in equal-sized runs; the newest
/// sample is kept as-is so the line always ends on the current reading.
enum Downsample {
    static let maxPoints = 300

    static func moisture(_ readings: [MoistureReading], maxPoints: Int = maxPoints) -> [MoistureReading] {
        buckets(readings.map { ($0.date, $0.value) }, maxPoints: maxPoints)
            .map { MoistureReading(date: $0.0, value: $0.1) }
    }

    static func climate(_ points: [ClimatePoint], maxPoints: Int = maxPoints) -> [ClimatePoint] {
        buckets(points.map { ($0.date, $0.value) }, maxPoints: maxPoints)
            .map { ClimatePoint(id: UUID(), date: $0.0, value: $0.1) }
    }

    /// `samples` must be oldest-first, which is how the client returns them.
    static func buckets(_ samples: [(Date, Double)], maxPoints: Int) -> [(Date, Double)] {
        guard maxPoints > 1, samples.count > maxPoints, let last = samples.last else { return samples }
        let size = Int((Double(samples.count) / Double(maxPoints)).rounded(.up))
        var result: [(Date, Double)] = []
        result.reserveCapacity(maxPoints + 1)
        var start = 0
        while start < samples.count {
            let chunk = samples[start..<min(start + size, samples.count)]
            let mean = chunk.reduce(0) { $0 + $1.1 } / Double(chunk.count)
            result.append((chunk[chunk.startIndex + chunk.count / 2].0, mean))
            start += size
        }
        result[result.count - 1] = last
        return result
    }
}
