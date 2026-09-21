import SwiftUI
import Charts

/// Line chart of thermostat temperature history. Unlike `MoistureChart`, the Y axis
/// is NOT a fixed 0...100 domain — temperature swings are narrow, so the axis
/// autoscales to the data (with padding) or the line would read as a flat hairline.
struct ClimateChart: View {
    let points: [ClimatePoint]
    var useFahrenheit: Bool

    /// Points converted to the display unit. `ClimatePoint.value` is always Celsius;
    /// Fahrenheit conversion happens here, at render time, and nowhere else.
    private var displayValues: [(id: UUID, date: Date, value: Double)] {
        points.map { point in
            (point.id, point.date, useFahrenheit ? point.value.asFahrenheit : point.value)
        }
    }

    /// Data-driven Y domain with a little breathing room above and below.
    private var yDomain: ClosedRange<Double> {
        let values = displayValues.map(\.value)
        guard let lo = values.min(), let hi = values.max() else { return 0...1 }
        if lo == hi { return (lo - 1)...(hi + 1) }
        let padding = max((hi - lo) * 0.15, 1)
        return (lo - padding)...(hi + padding)
    }

    var body: some View {
        Chart {
            ForEach(displayValues, id: \.id) { point in
                LineMark(
                    x: .value("Time", point.date),
                    y: .value("Temperature", point.value)
                )
                .interpolationMethod(.monotone)
                .foregroundStyle(.tint)
            }
        }
        .chartYScale(domain: yDomain)
        .frame(height: 220)
    }
}
