import Foundation

enum SupabaseError: LocalizedError {
    case notConfigured
    case badURL
    case unauthorized
    /// Sign-in was refused: wrong email or password, or no such account.
    case invalidLogin
    case missingSchema
    case http(Int)
    case decoding(String)
    /// A Postgres CHECK constraint rejected the write (HTTP 400) — e.g. a setpoint
    /// outside 10-30°C. The bare status code tells the user nothing useful, so this
    /// case carries PostgREST's response body text instead.
    case constraintViolation(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "Supabase URL or anon key is missing. Open Settings."
        case .badURL: return "The Supabase project URL is invalid. It should look like https://abcdefgh.supabase.co"
        case .unauthorized: return "Key rejected. Check you pasted the anon (public) key from Supabase → Project Settings → API."
        case .invalidLogin: return "Wrong email or password."
        case .missingSchema: return "Table not found. Run supabase/schema.sql in the Supabase SQL Editor first."
        case .http(let code): return "Supabase returned HTTP \(code)."
        case .decoding(let detail): return "Couldn't read the response: \(detail)"
        case .constraintViolation(let detail): return "Supabase rejected the request: \(detail)"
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

    /// History samples for one plant since `start`, oldest first. Paged, so a long
    /// range returns every sample rather than only the first 1,000.
    func fetchHistory(entityId: String, since start: Date) async throws -> [MoistureReading] {
        try await getAllRows(
            ReadingRow.self,
            path: "/rest/v1/readings",
            query: [
                URLQueryItem(name: "select", value: "value,recorded_at"),
                URLQueryItem(name: "entity_id", value: "eq.\(entityId)"),
                URLQueryItem(name: "recorded_at", value: "gte.\(Self.timestamp(start))"),
                URLQueryItem(name: "order", value: "recorded_at.asc"),
            ])
            .map { MoistureReading(date: $0.recordedAt, value: $0.value) }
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
                        recordedAt: row.recordedAt,
                        // hvac_mode is stored numerically (see climate_modes.sql), unlike
                        // HvacMode's own String rawValue (used for the commands table), so
                        // the code->case mapping has to be done by hand here.
                        hvacMode: row.hvacMode.flatMap { code in
                            switch code {
                            case 0: return HvacMode.off
                            case 1: return HvacMode.heat
                            case 2: return HvacMode.cool
                            case 3: return HvacMode.heatCool
                            default: return nil
                            }
                        },
                        presetEco: row.presetMode.flatMap { $0 == 1 ? true : ($0 == 0 ? false : nil) })
                }
        } catch {
            throw SupabaseError.decoding(error.localizedDescription)
        }
    }

    /// History samples for one thermostat's metric since `start`, oldest first.
    func fetchClimateHistory(entityId: String, metric: ClimateMetric, since start: Date) async throws -> [ClimatePoint] {
        try await getAllRows(
            ClimateReadingRow.self,
            path: "/rest/v1/climate_readings",
            query: [
                URLQueryItem(name: "select", value: "value,recorded_at"),
                URLQueryItem(name: "entity_id", value: "eq.\(entityId)"),
                URLQueryItem(name: "metric", value: "eq.\(metric.rawValue)"),
                URLQueryItem(name: "recorded_at", value: "gte.\(Self.timestamp(start))"),
                URLQueryItem(name: "order", value: "recorded_at.asc"),
            ])
            .map { ClimatePoint(id: UUID(), date: $0.recordedAt, value: $0.value) }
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

    /// Not `private`: SupabaseAuth builds auth-endpoint requests through this too, so
    /// the URL-assembly logic (trailing-slash tolerance, query items, apikey header)
    /// exists in exactly one place.
    ///
    /// `apikey` always carries the anon key — that's what identifies the Supabase
    /// project — even for an authenticated call. `accessToken`, when supplied,
    /// replaces only the `Authorization` bearer so Supabase can tell *this* caller
    /// apart from an anonymous one; put the JWT in `apikey` instead and the request
    /// fails.
    func makeRequest(path: String, query: [URLQueryItem] = [], method: String = "GET",
                      body: Data? = nil, accessToken: String? = nil) throws -> URLRequest {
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
        request.httpMethod = method
        request.setValue(key, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(accessToken ?? key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        request.timeoutInterval = 15
        return request
    }

    /// Rows asked for per request. Supabase caps a response at 1,000 rows by default
    /// ("Max rows" under Project Settings > Data API) and silently drops the rest, so
    /// anything longer has to be paged. Must not exceed that setting: a page shorter
    /// than this is taken to be the last one.
    private static let pageSize = 1000
    /// Backstop against an unbounded loop: more than 60 days of 5-minute samples.
    private static let maxRows = 20_000

    /// Fetches every row matching `query`, one page at a time. `query` must carry a
    /// stable `order`, or offset paging can skip or repeat rows.
    private func getAllRows<Row: Decodable>(_ type: Row.Type, path: String,
                                            query: [URLQueryItem]) async throws -> [Row] {
        var rows: [Row] = []
        while rows.count < Self.maxRows {
            let data = try await getData(path: path, query: query + [
                URLQueryItem(name: "limit", value: String(Self.pageSize)),
                URLQueryItem(name: "offset", value: String(rows.count)),
            ])
            let page: [Row]
            do {
                page = try decoder.decode([Row].self, from: data)
            } catch {
                throw SupabaseError.decoding(error.localizedDescription)
            }
            rows += page
            if page.count < Self.pageSize { break }
        }
        return rows
    }

    @discardableResult
    private func getData(path: String, query: [URLQueryItem] = []) async throws -> Data {
        let request = try makeRequest(path: path, query: query)
        return try await send(request)
    }

    /// POSTs an already-encoded JSON body, for writes. `Prefer: return=minimal` skips
    /// PostgREST echoing the inserted row back, since callers here only care whether
    /// the insert succeeded.
    private func postJSON(path: String, body: Data, accessToken: String?) async throws -> Data {
        var request = try makeRequest(path: path, method: "POST", body: body, accessToken: accessToken)
        request.setValue("return=minimal", forHTTPHeaderField: "Prefer")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw SupabaseError.http(-1) }
        switch http.statusCode {
        case 200...299: return data
        case 401, 403: throw SupabaseError.unauthorized
        case 400:
            let detail = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            throw SupabaseError.constraintViolation((detail?.isEmpty == false ? detail : nil) ?? "Request rejected (HTTP 400).")
        case 404: throw SupabaseError.missingSchema
        default: throw SupabaseError.http(http.statusCode)
        }
    }

    /// Inserts a row into the generic `commands` table for the executor (Home
    /// Assistant poller) to pick up. Requires a signed-in user: `anon` has no RLS
    /// policy on this table at all, by design — the anon key ships in the binary.
    func sendCommand(_ command: ThermostatCommand, to entityId: String, accessToken: String) async throws {
        struct Payload: Encodable {
            let entity_id: String
            let command: String
            let num_value: Double?
            let text_value: String?
        }
        let payload = Payload(entity_id: entityId, command: command.name,
                               num_value: command.numValue, text_value: command.textValue)
        let body: Data
        do {
            body = try JSONEncoder().encode(payload)
        } catch {
            throw SupabaseError.decoding(error.localizedDescription)
        }
        _ = try await postJSON(path: "/rest/v1/commands", body: body, accessToken: accessToken)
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
