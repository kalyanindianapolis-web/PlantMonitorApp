import WidgetKit
import Foundation

struct PlantsEntry: TimelineEntry {
    let date: Date
    let plants: [PlantSnapshot]
    /// False until the app has been opened once and shared its plants.
    let isConfigured: Bool

    var summary: PlantSummary {
        PlantSummary(plants: plants, at: date, staleAfter: PlantSnapshot.widgetStaleAfter)
    }

    /// Example data for the widget gallery and loading placeholders.
    static let sample = PlantsEntry(date: .now, plants: [
        PlantSnapshot(id: "a", name: "Devils Ivy", value: 34, recordedAt: .now,
                      idealMin: 40, idealMax: 70, lossPerDay: 4),
        PlantSnapshot(id: "b", name: "Snake Plant", value: 22, recordedAt: .now,
                      idealMin: 15, idealMax: 40, lossPerDay: 1.4),
        PlantSnapshot(id: "c", name: "Ponytail Palm", value: 35, recordedAt: .now,
                      idealMin: 15, idealMax: 40, lossPerDay: 2.2),
        PlantSnapshot(id: "d", name: "ZZ Plant", value: 48, recordedAt: .now,
                      idealMin: 20, idealMax: 50, lossPerDay: 2.3),
    ], isConfigured: true)
}

/// Fetches the newest readings itself on each refresh, using the project address
/// and the ranges the app shared. If the fetch fails it shows what the app last saw.
struct PlantsProvider: TimelineProvider {
    /// How often iOS is asked to refresh. It treats this as a floor, not a promise.
    static let refreshInterval: TimeInterval = 30 * 60

    func placeholder(in context: Context) -> PlantsEntry { .sample }

    func getSnapshot(in context: Context, completion: @escaping (PlantsEntry) -> Void) {
        if context.isPreview {
            completion(.sample)
        } else {
            let data = SharedStore.load()
            completion(PlantsEntry(date: .now, plants: data?.plants ?? [], isConfigured: data != nil))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PlantsEntry>) -> Void) {
        Task {
            var data = SharedStore.load()
            if var current = data,
               let fresh = try? await LatestReadings.fetch(baseURL: current.baseURL, apiKey: current.apiKey) {
                for index in current.plants.indices {
                    guard let reading = fresh[current.plants[index].id] else { continue }
                    current.plants[index].value = reading.value
                    current.plants[index].recordedAt = reading.recordedAt
                }
                current.savedAt = .now
                SharedStore.save(current)
                data = current
            }

            let now = Date()
            let plants = data?.plants ?? []
            var entries = [PlantsEntry(date: now, plants: plants, isConfigured: data != nil)]
            // If no refresh arrives, redraw at the moment the first reading goes
            // stale so the widget stops vouching for it.
            let nextStale = plants
                .compactMap(\.recordedAt)
                .map { $0.addingTimeInterval(PlantSnapshot.widgetStaleAfter + 1) }
                .filter { $0 > now }
                .min()
            if let nextStale {
                entries.append(PlantsEntry(date: nextStale, plants: plants, isConfigured: data != nil))
            }
            completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(Self.refreshInterval))))
        }
    }
}

/// The one request the widget makes: every plant's newest reading.
enum LatestReadings {
    struct Reading {
        let value: Double?
        let recordedAt: Date?
    }

    private struct Row: Decodable {
        let entity_id: String
        let value: Double?
        let recorded_at: String?
    }

    static func fetch(baseURL: String, apiKey: String) async throws -> [String: Reading] {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: trimmed) else { throw URLError(.badURL) }
        components.path = (components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path)
            + "/rest/v1/latest_readings"
        components.queryItems = [URLQueryItem(name: "select", value: "entity_id,value,recorded_at")]
        guard let url = components.url else { throw URLError(.badURL) }

        var request = URLRequest(url: url)
        request.setValue(apiKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 10

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }

        // PostgREST renders timestamps with microseconds and an offset; accept the
        // plain form too.
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]

        let rows = try JSONDecoder().decode([Row].self, from: data)
        return Dictionary(rows.map { row in
            let date = row.recorded_at.flatMap { withFraction.date(from: $0) ?? plain.date(from: $0) }
            return (row.entity_id, Reading(value: row.value, recordedAt: date))
        }, uniquingKeysWith: { first, _ in first })
    }
}
