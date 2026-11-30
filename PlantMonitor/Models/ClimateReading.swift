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
    /// What the thermostat is SET TO, not what it's doing (that's `hvacAction`).
    /// Optional because a thermostat that hasn't reported this metric yet must
    /// render as unknown, not as a guessed mode.
    let hvacMode: HvacMode?
    /// Whether the eco preset is active. Optional for the same reason as
    /// `hvacMode` — nil means "never reported", not "off".
    let presetEco: Bool?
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

/// Mirrors the `set_hvac_mode` text_value CHECK constraint in the `commands` table —
/// a typo'd mode fails to compile instead of failing silently server-side.
enum HvacMode: String, CaseIterable, Hashable, Sendable {
    case off, heat, cool, heatCool = "heat_cool"

    var label: String {
        switch self {
        case .off: return "Off"
        case .heat: return "Heat"
        case .cool: return "Cool"
        case .heatCool: return "Auto"
        }
    }
}

/// A user-initiated write to the `commands` table. Kept as an enum rather than loose
/// strings so a caller can't assemble a (command, numValue, textValue) combination the
/// server-side CHECK constraints would reject.
enum ThermostatCommand: Sendable {
    case setTemperature(celsius: Double)
    case setHvacMode(HvacMode)
    case setPreset(eco: Bool)

    var name: String {
        switch self {
        case .setTemperature: return "set_temperature"
        case .setHvacMode: return "set_hvac_mode"
        case .setPreset: return "set_preset_mode"
        }
    }

    var numValue: Double? {
        switch self {
        case .setTemperature(let celsius): return celsius
        case .setHvacMode, .setPreset: return nil
        }
    }

    var textValue: String? {
        switch self {
        case .setTemperature: return nil
        case .setHvacMode(let mode): return mode.rawValue
        case .setPreset(let eco): return eco ? "eco" : "none"
        }
    }
}
