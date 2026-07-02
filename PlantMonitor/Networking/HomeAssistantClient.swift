import Foundation

enum HAError: LocalizedError {
    case notConfigured
    case badURL
    case unauthorized
    case http(Int)
    case decoding(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "Home Assistant URL or token is missing. Open Settings."
        case .badURL: return "The Home Assistant URL is invalid."
        case .unauthorized: return "Token rejected (401). Re-create the long-lived token in HA."
        case .http(let code): return "Home Assistant returned HTTP \(code)."
        case .decoding(let detail): return "Couldn't read the response: \(detail)"
        }
    }
}

/// Talks to Home Assistant's REST API over the local network.
/// Configuration: base URL in UserDefaults, token in the Keychain.
final class HomeAssistantClient {
    static let baseURLKey = "ha.baseURL"

    private let session: URLSession
    private let decoder = JSONDecoder.homeAssistant

    init(session: URLSession = .shared) {
        self.session = session
    }

    var baseURLString: String {
        get { UserDefaults.standard.string(forKey: Self.baseURLKey) ?? "http://homeassistant.local:8123" }
        set { UserDefaults.standard.set(newValue, forKey: Self.baseURLKey) }
    }

    var isConfigured: Bool { KeychainStore.hasToken && URL(string: baseURLString) != nil }

    // MARK: - Public API

    /// Hits `/api/` to confirm URL + token are valid.
    func testConnection() async throws {
        _ = try await getData(path: "/api/")
    }

    /// All moisture sensors (`*_moisture`), sorted by name.
    func fetchMoistureSensors() async throws -> [MoistureSensor] {
        let data = try await getData(path: "/api/states")
        let entities: [HAEntity]
        do {
            entities = try decoder.decode([HAEntity].self, from: data)
        } catch {
            throw HAError.decoding(error.localizedDescription)
        }
        let moisture = entities.filter {
            $0.entityId.hasPrefix("sensor.") && $0.entityId.hasSuffix("_moisture")
        }
        let prefix = MoistureSensor.commonDevicePrefix(of: moisture)
        return moisture
            .map { MoistureSensor(entity: $0, strippingPrefix: prefix) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// History samples for one entity since `start`.
    func fetchHistory(entityId: String, since start: Date) async throws -> [MoistureReading] {
        let stamp = ISO8601DateFormatter().string(from: start)
        let path = "/api/history/period/\(stamp)"
        let query = [URLQueryItem(name: "filter_entity_id", value: entityId),
                     URLQueryItem(name: "minimal_response", value: "true")]
        let data = try await getData(path: path, query: query)
        let series: [[HAHistoryPoint]]
        do {
            series = try decoder.decode([[HAHistoryPoint]].self, from: data)
        } catch {
            throw HAError.decoding(error.localizedDescription)
        }
        guard let points = series.first else { return [] }
        return points.compactMap { point in
            guard let value = Double(point.state), let date = point.lastChanged else { return nil }
            return MoistureReading(date: date, value: value)
        }
    }

    /// Sets the LED strip color (used to flash/locate a plant).
    func setLEDColor(entityId: String = "light.plant_leds", rgb: [Int]) async throws {
        let body: [String: Any] = ["entity_id": entityId, "rgb_color": rgb]
        _ = try await postJSON(path: "/api/services/light/turn_on", body: body)
    }

    // MARK: - Plumbing

    private func makeRequest(path: String, query: [URLQueryItem] = []) throws -> URLRequest {
        guard KeychainStore.hasToken, let token = KeychainStore.loadToken() else {
            throw HAError.notConfigured
        }
        guard var components = URLComponents(string: baseURLString) else { throw HAError.badURL }
        components.path += path
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw HAError.badURL }

        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 15
        return request
    }

    @discardableResult
    private func getData(path: String, query: [URLQueryItem] = []) async throws -> Data {
        let request = try makeRequest(path: path, query: query)
        return try await send(request)
    }

    @discardableResult
    private func postJSON(path: String, body: [String: Any]) async throws -> Data {
        var request = try makeRequest(path: path)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return try await send(request)
    }

    private func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw HAError.http(-1) }
        switch http.statusCode {
        case 200...299: return data
        case 401, 403: throw HAError.unauthorized
        default: throw HAError.http(http.statusCode)
        }
    }
}
