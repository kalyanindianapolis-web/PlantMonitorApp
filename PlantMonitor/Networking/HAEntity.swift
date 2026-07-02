import Foundation

/// One entity as returned by Home Assistant's `GET /api/states`.
/// We only decode the attributes we use and ignore the rest.
struct HAEntity: Decodable {
    let entityId: String
    let state: String
    let attributes: Attributes
    let lastUpdated: Date?

    struct Attributes: Decodable {
        let friendlyName: String?
        let unitOfMeasurement: String?
        let rgbColor: [Int]?

        enum CodingKeys: String, CodingKey {
            case friendlyName = "friendly_name"
            case unitOfMeasurement = "unit_of_measurement"
            case rgbColor = "rgb_color"
        }
    }

    enum CodingKeys: String, CodingKey {
        case entityId = "entity_id"
        case state
        case attributes
        case lastUpdated = "last_updated"
    }
}

/// One historical sample from `GET /api/history/period/...`.
struct HAHistoryPoint: Decodable {
    let state: String
    let lastChanged: Date?

    enum CodingKeys: String, CodingKey {
        case state
        case lastChanged = "last_changed"
    }
}

extension JSONDecoder {
    /// HA emits ISO-8601 timestamps with fractional seconds and an offset,
    /// e.g. "2026-05-30T12:34:56.789012+00:00". The stock `.iso8601` strategy
    /// rejects fractional seconds, so we parse both forms ourselves.
    static var homeAssistant: JSONDecoder {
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
