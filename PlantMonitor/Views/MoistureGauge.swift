import SwiftUI

/// Circular moisture gauge colored by band (red/yellow/green), matching the LEDs.
struct MoistureGauge: View {
    let value: Double?
    var size: CGFloat = 90

    private var band: MoistureBand { MoistureBand(value: value) }
    private var fraction: Double { min(max((value ?? 0) / 100, 0), 1) }

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color(.systemGray5), lineWidth: size * 0.11)
            Circle()
                .trim(from: 0, to: value == nil ? 0 : fraction)
                .stroke(band.color, style: StrokeStyle(lineWidth: size * 0.11, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeInOut, value: fraction)
            VStack(spacing: 0) {
                Text(value == nil ? "—" : "\(Int((value ?? 0).rounded()))")
                    .font(.system(size: size * 0.30, weight: .bold, design: .rounded))
                    .monospacedDigit()
                if value != nil {
                    Text("%")
                        .font(.system(size: size * 0.16, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel("Moisture")
        .accessibilityValue(value == nil ? "Unavailable" : "\(Int((value ?? 0).rounded())) percent, \(band.label)")
    }
}
