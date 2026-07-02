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

/// Line chart of moisture history, with the plant's ideal band shaded.
struct MoistureChart: View {
    let readings: [MoistureReading]
    var idealMin: Double?
    var idealMax: Double?

    var body: some View {
        Chart {
            if let lo = idealMin, let hi = idealMax {
                RectangleMark(
                    yStart: .value("Ideal min", lo),
                    yEnd: .value("Ideal max", hi)
                )
                .foregroundStyle(.green.opacity(0.10))
            }
            ForEach(readings) { reading in
                LineMark(
                    x: .value("Time", reading.date),
                    y: .value("Moisture", reading.value)
                )
                .interpolationMethod(.monotone)
                .foregroundStyle(.tint)
            }
        }
        .chartYScale(domain: 0...100)
        .chartYAxis {
            AxisMarks(values: [0, 25, 50, 75, 100])
        }
        .frame(height: 220)
    }
}
