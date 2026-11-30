import SwiftUI

/// A 0-100% track with the plant's ideal range shaded and a marker at the current
/// reading, so "low" is visibly low for this plant rather than against a fixed scale.
struct RangeBar: View {
    let value: Double?
    let idealMin: Double
    let idealMax: Double
    let band: MoistureBand
    var height: CGFloat = 8

    private func fraction(_ percent: Double) -> CGFloat {
        CGFloat(min(max(percent / 100, 0), 1))
    }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Color(.systemGray5))
                Capsule()
                    .fill(Color.green.opacity(0.35))
                    .frame(width: max(width * (fraction(idealMax) - fraction(idealMin)), 0))
                    .offset(x: width * fraction(idealMin))
                if let value {
                    Capsule()
                        .fill(band == .unknown ? Color.secondary : band.color)
                        .frame(width: 5, height: height + 8)
                        .offset(x: min(max(width * fraction(value) - 2.5, 0), width - 5))
                }
            }
            .frame(height: height + 8)
        }
        .frame(height: height + 8)
        .accessibilityElement()
        .accessibilityLabel("Moisture against ideal range")
        .accessibilityValue(value == nil
            ? "No reading"
            : "\(Int((value ?? 0).rounded())) percent, ideal \(Int(idealMin)) to \(Int(idealMax)) percent")
    }
}
