import Foundation

/// How fast a plant is drying, measured from its moisture history since the last
/// watering. Drives "about N days of water left" and the dashed line on the chart.
struct DryingForecast: Equatable {
    /// Percentage points of moisture lost per day. Always positive.
    let lossPerDay: Double
    /// Start of the dry-down the rate was measured over.
    let measuredFrom: Date

    /// A rise this large above the recent low is treated as a watering, which
    /// restarts the dry-down. Smaller than `WateringDetector.threshold` on purpose:
    /// a light top-up that isn't worth logging still resets the slope.
    static let wateringJump: Double = 8
    /// Moisture falls quickly for a few hours after watering while the pot drains.
    /// That stretch is skipped so it doesn't make the plant look thirstier than it is.
    static let settleTime: TimeInterval = 6 * 3600
    /// Shortest dry-down worth fitting a line to.
    static let minimumSpan: TimeInterval = 12 * 3600
    /// Only this much of the newest dry-down is fitted. Soil dries quickly at first
    /// and then slows, so a line through the whole spell overstates how fast the
    /// plant is losing water today. It also keeps the figure the same whether the
    /// caller loaded a week or a month of history.
    static let fitWindow: TimeInterval = 4 * 86_400
    /// Below this the soil is effectively holding steady; no forecast is offered.
    static let minimumLossPerDay: Double = 0.05

    /// `readings` must be oldest first. Returns nil when there is no measurable
    /// dry-down yet: too little data, just watered, or the level isn't falling.
    init?(readings: [MoistureReading]) {
        guard readings.count >= 12, let newest = readings.last?.date else { return nil }

        // Find where the current dry-down began: the last watering-sized rise.
        var start = 0
        var low = readings[0].value
        for (index, reading) in readings.enumerated().dropFirst() {
            if reading.value - low > Self.wateringJump {
                start = index
                low = reading.value
            } else {
                low = min(low, reading.value)
            }
        }

        var segment = Array(readings[start...])
        if start > 0 {
            // Begin at the post-watering peak, then skip the drainage period if that
            // still leaves enough to measure.
            if let peak = segment.indices.max(by: { segment[$0].value < segment[$1].value }) {
                segment = Array(segment[peak...])
            }
            if let first = segment.first?.date {
                let settled = segment.filter { $0.date >= first.addingTimeInterval(Self.settleTime) }
                if let settledFirst = settled.first?.date,
                   newest.timeIntervalSince(settledFirst) >= Self.minimumSpan {
                    segment = settled
                }
            }
        }

        segment = segment.filter { $0.date >= newest.addingTimeInterval(-Self.fitWindow) }

        guard segment.count >= 6, let first = segment.first?.date,
              newest.timeIntervalSince(first) >= Self.minimumSpan else { return nil }

        // Least-squares slope of moisture against time in days.
        let xs = segment.map { $0.date.timeIntervalSince(first) / 86_400 }
        let ys = segment.map(\.value)
        let n = Double(segment.count)
        let meanX = xs.reduce(0, +) / n
        let meanY = ys.reduce(0, +) / n
        var covariance = 0.0, variance = 0.0
        for (x, y) in zip(xs, ys) {
            covariance += (x - meanX) * (y - meanY)
            variance += (x - meanX) * (x - meanX)
        }
        guard variance > 0 else { return nil }
        let loss = -(covariance / variance)
        guard loss >= Self.minimumLossPerDay else { return nil }

        lossPerDay = loss
        measuredFrom = first
    }

    /// Days until `current` falls to `minimum` at this rate. Zero if already there.
    func daysLeft(current: Double, minimum: Double) -> Double {
        max(0, (current - minimum) / lossPerDay)
    }

    /// "about 9 days of water left", for a days-left figure.
    static func waterLeftText(days: Double) -> String {
        switch days {
        case ..<1: return "less than a day of water left"
        case ..<1.5: return "about 1 day of water left"
        case 60...: return "more than 60 days of water left"
        default: return "about \(Int(days.rounded())) days of water left"
        }
    }
}
