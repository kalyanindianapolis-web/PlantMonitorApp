import Foundation

/// Which climate_readings series a point belongs to — mirrors the `metric` CHECK
/// constraint in Postgres so a typo'd metric name fails to compile instead of failing
/// silently at query time.
enum ClimateMetric: String, CaseIterable, Sendable {
    case temperature = "temperature"
    case humidity    = "humidity"
    case setpoint    = "setpoint"
    case hvacAction  = "hvac_action"
}

/// What the thermostat is doing right now. Nest/HA report this as a string, but we
/// store it numerically (see climate-contract) so history queries sort and filter
/// like any other metric.
enum HvacAction: Int, Sendable {
    case unknown = -1, off = 0, idle = 1, heating = 2, cooling = 3

    var label: String {
        switch self {
        case .off: return "Off"
        case .idle: return "Idle"
        case .heating: return "Heating"
        case .cooling: return "Cooling"
        case .unknown: return "—"
        }
    }

    var systemImage: String {
        switch self {
        case .off: return "power"
        case .idle: return "thermometer.medium"
        case .heating: return "flame.fill"
        case .cooling: return "snowflake"
        case .unknown: return "questionmark"
        }
    }
}

/// A live thermostat reading for one Nest, from the `latest_climate` view.
struct ThermostatSnapshot: Identifiable, Hashable, Sendable {
    var id: String { entityId }
    let entityId: String
    let name: String
    let temperatureC: Double?
    let humidity: Double?
    let setpointC: Double?
    let hvacAction: HvacAction
    let recordedAt: Date?
}

/// One point on a climate history chart.
struct ClimatePoint: Identifiable, Sendable {
    let id: UUID
    let date: Date
    let value: Double
}

extension Double {
    /// Nest/HA always give Celsius; the UI converts at render time.
    var asFahrenheit: Double { self * 9 / 5 + 32 }
}
