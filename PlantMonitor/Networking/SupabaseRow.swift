import Foundation

/// One row of the `latest_readings` view — a plant plus its most recent sample.
/// `value` and `recordedAt` are optional because the view LEFT JOINs readings, so a
/// plant that has never reported comes back with nulls (rendered as "Offline").
struct LatestReading: Decodable {
    let entityId: String
    let name: String
    let value: Double?
    let recordedAt: Date?

    enum CodingKeys: String, CodingKey {
        case entityId = "entity_id"
        case name
        case value
        case recordedAt = "recorded_at"
    }
}

/// One historical sample from the `readings` table.
struct ReadingRow: Decodable {
    let value: Double
    let recordedAt: Date

    enum CodingKeys: String, CodingKey {
        case value
        case recordedAt = "recorded_at"
    }
}

/// One row of the `latest_climate` view — a thermostat plus its most recent readings.
/// All metric columns and `recorded_at` are optional because the view LEFT JOINs
/// `climate_readings`, so a thermostat that has never reported comes back with nulls.
struct LatestClimate: Decodable {
    let entityId: String
    let name: String
    let temperatureC: Double?
    let humidity: Double?
    let setpointC: Double?
    let hvacAction: Int?
    let recordedAt: Date?
    let hvacMode: Int?
    let presetMode: Int?

    enum CodingKeys: String, CodingKey {
        case entityId = "entity_id"
        case name
        case temperatureC = "temperature_c"
        case humidity
        case setpointC = "setpoint_c"
        case hvacAction = "hvac_action"
        case recordedAt = "recorded_at"
        case hvacMode = "hvac_mode"
        case presetMode = "preset_mode"
    }
}

/// One historical sample from the `climate_readings` table.
struct ClimateReadingRow: Decodable {
    let value: Double
    let recordedAt: Date

    enum CodingKeys: String, CodingKey {
        case value
        case recordedAt = "recorded_at"
    }
}

extension JSONDecoder {
    /// PostgREST renders `timestamptz` as ISO-8601 with microsecond precision and an
    /// offset, e.g. "2026-09-05T21:38:00.123456+00:00". The stock `.iso8601` strategy
    /// rejects fractional seconds, so we parse both forms ourselves.
    static var supabase: JSONDecoder {
        let decoder = JSONDecoder()
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]

        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let raw = try container.decode(String.self)
            if let date = withFraction.date(from: raw) ?? plain.date(from: raw) {
                return date
            }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unrecognized date: \(raw)"
            )
        }
        return decoder
    }
}
