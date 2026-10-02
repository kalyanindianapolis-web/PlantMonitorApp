import Foundation

enum SupabaseError: LocalizedError {
    case notConfigured
    case badURL
    case unauthorized
    case missingSchema
    case http(Int)
    case decoding(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "Supabase URL or anon key is missing. Open Settings."
        case .badURL: return "The Supabase project URL is invalid. It should look like https://abcdefgh.supabase.co"
        case .unauthorized: return "Key rejected. Check you pasted the anon (public) key from Supabase → Project Settings → API."
        case .missingSchema: return "Table not found. Run supabase/schema.sql in the Supabase SQL Editor first."
        case .http(let code): return "Supabase returned HTTP \(code)."
        case .decoding(let detail): return "Couldn't read the response: \(detail)"
        }
    }
}

/// Reads plant moisture from Supabase over PostgREST.
///
/// Unlike the old Home Assistant client this talks to a public HTTPS endpoint, so it
/// works anywhere — off Wi-Fi, off the home network, over cellular. Configuration:
/// project URL in UserDefaults, anon key in the Keychain.
///
/// This is read-only by design. The anon key is restricted to SELECT by row-level
/// security; writes are done by Home Assistant with the service_role key, which never
/// ships in the app.
final class SupabaseClient {
    static let baseURLKey = "supabase.baseURL"

    private let session: URLSession
    private let decoder = JSONDecoder.supabase

    init(session: URLSession = .shared) {
        self.session = session
    }

    /// Settings override first, then the credentials baked into the app. Family
    /// members install from TestFlight and never see a setup screen.
    var baseURLString: String {
        get {
            let stored = UserDefaults.standard.string(forKey: Self.baseURLKey) ?? ""
            return stored.isEmpty ? SupabaseDefaults.url : stored
        }
        set { UserDefaults.standard.set(newValue, forKey: Self.baseURLKey) }
    }

    /// A key the user saved in Settings, else the bundled one. Trimmed on use so a
    /// pasted trailing newline can't produce a malformed header.
    var resolvedKey: String? {
        let key = (KeychainStore.loadKey() ?? SupabaseDefaults.anonKey)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return key.isEmpty ? nil : key
    }

    var isConfigured: Bool {
        resolvedKey != nil && URL(string: baseURLString)?.host != nil
    }

    // MARK: - Public API

    /// Cheapest possible query that still proves URL + key + schema are all good.
    func testConnection() async throws {
        _ = try await getData(path: "/rest/v1/plants",
                              query: [URLQueryItem(name: "select", value: "entity_id"),
                                      URLQueryItem(name: "limit", value: "1")])
    }

    /// Every plant with its most recent reading, sorted by name.
    func fetchMoistureSensors() async throws -> [MoistureSensor] {
        let data = try await getData(path: "/rest/v1/latest_readings",
                                     query: [URLQueryItem(name: "order", value: "name.asc")])
        do {
            return try decoder.decode([LatestReading].self, from: data)
                .map(MoistureSensor.init(row:))
        } catch {
            throw SupabaseError.decoding(error.localizedDescription)
        }
    }

    /// History samples for one plant since `start`, oldest first.
    func fetchHistory(entityId: String, since start: Date) async throws -> [MoistureReading] {
        let data = try await getData(
            path: "/rest/v1/readings",
            query: [
                URLQueryItem(name: "select", value: "value,recorded_at"),
                URLQueryItem(name: "entity_id", value: "eq.\(entityId)"),
                URLQueryItem(name: "recorded_at", value: "gte.\(Self.timestamp(start))"),
                URLQueryItem(name: "order", value: "recorded_at.asc"),
            ])
        do {
            return try decoder.decode([ReadingRow].self, from: data)
                .map { MoistureReading(date: $0.recordedAt, value: $0.value) }
        } catch {
            throw SupabaseError.decoding(error.localizedDescription)
        }
    }

    /// Every thermostat with its most recent readings, sorted by name.
    func fetchThermostats() async throws -> [ThermostatSnapshot] {
        let data = try await getData(path: "/rest/v1/latest_climate",
                                     query: [URLQueryItem(name: "order", value: "name.asc")])
        do {
            return try decoder.decode([LatestClimate].self, from: data)
                .map { row in
                    ThermostatSnapshot(
                        entityId: row.entityId,
                        name: row.name,
                        temperatureC: row.temperatureC,
                        humidity: row.humidity,
                        setpointC: row.setpointC,
                        hvacAction: row.hvacAction.flatMap(HvacAction.init(rawValue:)) ?? .unknown,
                        recordedAt: row.recordedAt)
                }
        } catch {
            throw SupabaseError.decoding(error.localizedDescription)
        }
    }

    /// History samples for one thermostat's metric since `start`, oldest first.
    func fetchClimateHistory(entityId: String, metric: ClimateMetric, since start: Date) async throws -> [ClimatePoint] {
        let data = try await getData(
            path: "/rest/v1/climate_readings",
            query: [
                URLQueryItem(name: "select", value: "value,recorded_at"),
                URLQueryItem(name: "entity_id", value: "eq.\(entityId)"),
                URLQueryItem(name: "metric", value: "eq.\(metric.rawValue)"),
                URLQueryItem(name: "recorded_at", value: "gte.\(Self.timestamp(start))"),
                URLQueryItem(name: "order", value: "recorded_at.asc"),
            ])
        do {
            return try decoder.decode([ClimateReadingRow].self, from: data)
                .map { ClimatePoint(id: UUID(), date: $0.recordedAt, value: $0.value) }
        } catch {
            throw SupabaseError.decoding(error.localizedDescription)
        }
    }

    // MARK: - Plumbing

    /// Always UTC, so the offset renders as "Z". A "+00:00" offset would survive
    /// URLComponents unencoded and PostgREST would read the "+" as a space.
    private static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: date)
    }

    private func makeRequest(path: String, query: [URLQueryItem] = []) throws -> URLRequest {
        guard let key = resolvedKey else { throw SupabaseError.notConfigured }
        let trimmed = baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var components = URLComponents(string: trimmed) else {
            throw SupabaseError.badURL
        }
        // Tolerate a trailing slash on the pasted project URL.
        components.path = components.path.hasSuffix("/")
            ? String(components.path.dropLast()) + path
            : components.path + path
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url, url.host != nil else { throw SupabaseError.badURL }

        var request = URLRequest(url: url)
        request.setValue(key, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 15
        return request
    }

    @discardableResult
    private func getData(path: String, query: [URLQueryItem] = []) async throws -> Data {
        let request = try makeRequest(path: path, query: query)
        return try await send(request)
    }

    private func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw SupabaseError.http(-1) }
        switch http.statusCode {
        case 200...299: return data
        case 401, 403: throw SupabaseError.unauthorized
        case 404: throw SupabaseError.missingSchema
        default: throw SupabaseError.http(http.statusCode)
        }
    }
}
