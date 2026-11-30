import Foundation
import Observation

/// Supabase Auth (GoTrue) for the write path. Reads stay anonymous through the
/// bundled anon key (see SupabaseClient) — anyone can pull that key out of the app
/// binary, so `anon` has no RLS access to the `commands` table at all. Writing a
/// command requires a real signed-in user. The session is cached in the Keychain so
/// a household member who signed in once stays signed in across cold launches.
@Observable
final class SupabaseAuth {
    private static let sessionAccount = "supabase-session"
    /// Refresh this far ahead of actual expiry so a request fired right as the token
    /// lapses doesn't lose a race with the server's clock.
    private static let refreshMargin: TimeInterval = 60

    private let client: SupabaseClient
    private let session: URLSession

    private var cached: Session?

    var isSignedIn: Bool { cached != nil }
    var email: String?

    /// What's persisted to the Keychain. Plain `Codable` — this JSON never goes over
    /// the wire, it only round-trips through local storage, so there's no need to
    /// match Supabase's snake_case wire format here.
    private struct Session: Codable {
        let accessToken: String
        let refreshToken: String
        let expiresAt: Date
        let email: String?
    }

    /// Shape of a `/auth/v1/token` response, for both the password and refresh_token
    /// grants.
    private struct TokenResponse: Decodable {
        let accessToken: String
        let refreshToken: String
        let expiresIn: Double
        let user: User?

        struct User: Decodable { let email: String? }

        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
            case refreshToken = "refresh_token"
            case expiresIn = "expires_in"
            case user
        }
    }

    init(client: SupabaseClient = SupabaseClient(), session: URLSession = .shared) {
        self.client = client
        self.session = session
        // Restore synchronously so `isSignedIn` is correct the instant the app
        // launches, before any network round trip.
        if let raw = KeychainStore.load(account: Self.sessionAccount),
           let data = raw.data(using: .utf8),
           let restored = try? JSONDecoder().decode(Session.self, from: data) {
            cached = restored
            email = restored.email
        }
    }

    func signIn(email: String, password: String) async throws {
        struct Payload: Encodable { let email: String; let password: String }
        let body = try JSONEncoder().encode(Payload(email: email, password: password))
        let data: Data
        do {
            data = try await tokenRequest(grantType: "password", body: body)
        } catch SupabaseError.unauthorized {
            // The token endpoint answers 400 for bad credentials. Reported as-is it
            // read "Key rejected", which sent people looking at the wrong thing.
            throw SupabaseError.invalidLogin
        }
        try store(from: data, fallbackEmail: email)
    }

    func signOut() {
        cached = nil
        email = nil
        KeychainStore.delete(account: Self.sessionAccount)
    }

    /// Cached token, refreshed via the refresh_token grant when within 60s of expiry.
    func validAccessToken() async throws -> String {
        guard let current = cached else { throw SupabaseError.unauthorized }
        if current.expiresAt.timeIntervalSinceNow > Self.refreshMargin {
            return current.accessToken
        }
        struct Payload: Encodable { let refresh_token: String }
        do {
            let body = try JSONEncoder().encode(Payload(refresh_token: current.refreshToken))
            let data = try await tokenRequest(grantType: "refresh_token", body: body)
            try store(from: data, fallbackEmail: current.email)
            return cached!.accessToken
        } catch SupabaseError.unauthorized {
            // A stale/revoked refresh token must not leave the app stuck
            // "signed in" but failing every write forever — drop the session so the
            // user sees the sign-in sheet again instead of a silent dead end.
            signOut()
            throw SupabaseError.unauthorized
        }
    }

    // MARK: - Plumbing

    /// Builds the request through `SupabaseClient.makeRequest` so URL assembly and
    /// the apikey header stay in one place; `apikey` must be the anon key here too —
    /// Supabase identifies the *project* from it even on the token endpoint.
    private func tokenRequest(grantType: String, body: Data) async throws -> Data {
        let request = try client.makeRequest(
            path: "/auth/v1/token",
            query: [URLQueryItem(name: "grant_type", value: grantType)],
            method: "POST",
            body: body)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw SupabaseError.http(-1) }
        switch http.statusCode {
        case 200...299: return data
        case 400, 401: throw SupabaseError.unauthorized
        default: throw SupabaseError.http(http.statusCode)
        }
    }

    private func store(from data: Data, fallbackEmail: String?) throws {
        let decoded: TokenResponse
        do {
            decoded = try JSONDecoder().decode(TokenResponse.self, from: data)
        } catch {
            throw SupabaseError.decoding(error.localizedDescription)
        }
        let resolvedEmail = decoded.user?.email ?? fallbackEmail
        let newSession = Session(accessToken: decoded.accessToken,
                                  refreshToken: decoded.refreshToken,
                                  expiresAt: Date().addingTimeInterval(decoded.expiresIn),
                                  email: resolvedEmail)
        cached = newSession
        email = resolvedEmail
        guard let json = try? JSONEncoder().encode(newSession),
              let text = String(data: json, encoding: .utf8) else { return }
        KeychainStore.save(text, account: Self.sessionAccount)
    }
}
