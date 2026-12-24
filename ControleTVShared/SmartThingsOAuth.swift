import Foundation

/// Credentials of the API Access App the user registered with Samsung, plus the tokens issued to it.
/// Kept as a single Keychain item: the refresh token is single-use, so both tokens change together.
struct SmartThingsOAuthCredential: Codable, Equatable, Sendable {
    var app: SmartThingsOAuthApp
    var accessToken: String
    var refreshToken: String
    var issuedAt: Date
    var expiresAt: Date

    /// Renew at 75% of the lifetime, as Samsung recommends.
    func needsRefresh(now: Date) -> Bool {
        now >= issuedAt.addingTimeInterval(expiresAt.timeIntervalSince(issuedAt) * 0.75)
    }
}

struct SmartThingsOAuthApp: Codable, Equatable, Sendable {
    var clientID: String
    var clientSecret: String
    var redirectURI: String

    /// SmartThings only redirects to https addresses registered with the app.
    var isValid: Bool {
        guard !clientID.isEmpty, !clientSecret.isEmpty, let url = URL(string: redirectURI) else { return false }
        return url.scheme?.lowercased() == "https" && !(url.host ?? "").isEmpty
    }
}

enum SmartThingsOAuth {
    static let authorizeURL = "https://api.smartthings.com/oauth/authorize"
    static let tokenURL = "https://api.smartthings.com/oauth/token"
    static let scopes = "r:devices:* x:devices:*"

    enum CallbackResult: Equatable {
        case code(String)
        case denied
        case invalid
    }

    static func authorizationURL(app: SmartThingsOAuthApp, state: String) -> URL? {
        URL(string: authorizeURL + "?" + form([
            ("client_id", app.clientID), ("scope", scopes), ("response_type", "code"),
            ("redirect_uri", app.redirectURI), ("state", state)
        ]))
    }

    static func isCallback(_ url: URL, redirectURI: String) -> Bool {
        guard let expected = URL(string: redirectURI) else { return false }
        func path(_ u: URL) -> String { u.path.isEmpty ? "/" : u.path }
        return url.scheme?.lowercased() == "https" && url.host?.lowercased() == expected.host?.lowercased()
            && url.port == expected.port && path(url) == path(expected)
    }

    static func parseCallback(_ url: URL, state: String) -> CallbackResult {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard value("state") == state else { return .invalid }
        if value("error") != nil { return .denied }
        guard let code = value("code"), !code.isEmpty else { return .invalid }
        return .code(code)
    }

    static func codeRequest(app: SmartThingsOAuthApp, code: String) -> URLRequest? {
        tokenRequest(app: app, fields: [
            ("grant_type", "authorization_code"), ("code", code),
            ("client_id", app.clientID), ("redirect_uri", app.redirectURI)
        ])
    }

    static func refreshRequest(app: SmartThingsOAuthApp, refreshToken: String) -> URLRequest? {
        tokenRequest(app: app, fields: [
            ("grant_type", "refresh_token"), ("refresh_token", refreshToken), ("client_id", app.clientID)
        ])
    }

    private static func tokenRequest(app: SmartThingsOAuthApp, fields: [(String, String)]) -> URLRequest? {
        guard let url = URL(string: tokenURL) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        let basic = Data("\(app.clientID):\(app.clientSecret)".utf8).base64EncodedString()
        request.setValue("Basic \(basic)", forHTTPHeaderField: "Authorization")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = Data(form(fields).utf8)
        return request
    }

    static func form(_ fields: [(String, String)]) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return fields.map { key, value in
            "\(key)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")"
        }.joined(separator: "&")
    }

    static func parseTokens(_ data: Data, app: SmartThingsOAuthApp, now: Date) -> SmartThingsOAuthCredential? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = json["access_token"] as? String, !access.isEmpty,
              let refresh = json["refresh_token"] as? String, !refresh.isEmpty else { return nil }
        let lifetime = (json["expires_in"] as? Double) ?? 86_399
        return SmartThingsOAuthCredential(
            app: app, accessToken: access, refreshToken: refresh,
            issuedAt: now, expiresAt: now.addingTimeInterval(lifetime)
        )
    }
}

/// Hands out a valid access token, renewing it when needed. All callers share one renewal,
/// because using the same refresh token twice would invalidate the login.
@MainActor
final class SmartThingsSession {
    private(set) var credential: SmartThingsOAuthCredential?
    private let urlSession: URLSession
    private let persist: (SmartThingsOAuthCredential?) -> Void
    private let reload: () -> SmartThingsOAuthCredential?
    private let now: () -> Date
    private var renewal: Task<String, Error>?

    init(
        credential: SmartThingsOAuthCredential?,
        urlSession: URLSession = .shared,
        now: @escaping () -> Date = Date.init,
        reload: @escaping () -> SmartThingsOAuthCredential? = { nil },
        persist: @escaping (SmartThingsOAuthCredential?) -> Void
    ) {
        self.credential = credential
        self.urlSession = urlSession
        self.now = now
        self.reload = reload
        self.persist = persist
    }

    func signIn(app: SmartThingsOAuthApp, code: String) async throws {
        let fresh = try await exchange(SmartThingsOAuth.codeRequest(app: app, code: code), app: app)
        store(fresh)
    }

    func signOut() {
        renewal?.cancel()
        renewal = nil
        store(nil)
    }

    /// `rejected` is an access token the API just refused; it forces a renewal unless one already happened.
    func accessToken(rejected: String? = nil) async throws -> String {
        // A widget may have renewed the login meanwhile, which invalidates the refresh token held here.
        if credential != nil, renewal == nil, let saved = reload(), saved.issuedAt > (credential?.issuedAt ?? .distantPast) {
            credential = saved
        }
        guard let current = credential else { throw CloudError.unauthorized }
        let wasRejected = rejected == current.accessToken
        if !wasRejected && !current.needsRefresh(now: now()) { return current.accessToken }
        if let renewal { return try await renewal.value }

        let task = Task { () throws -> String in
            defer { renewal = nil }
            do {
                let fresh = try await exchange(
                    SmartThingsOAuth.refreshRequest(app: current.app, refreshToken: current.refreshToken), app: current.app
                )
                // Signed out or signed in again meanwhile: do not bring the old login back.
                guard credential == current else { throw CloudError.unauthorized }
                store(fresh)
                return fresh.accessToken
            } catch CloudError.network(let message) {
                if !wasRejected && now() < current.expiresAt { return current.accessToken }
                throw CloudError.network(message)
            }
        }
        renewal = task
        return try await task.value
    }

    private func store(_ value: SmartThingsOAuthCredential?) {
        credential = value
        persist(value)
    }

    private func exchange(_ request: URLRequest?, app: SmartThingsOAuthApp) async throws -> SmartThingsOAuthCredential {
        guard let request else { throw CloudError.http(0, "URL inválida") }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await urlSession.data(for: request)
        } catch {
            throw CloudError.network(error.localizedDescription)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if [400, 401, 403].contains(status) { throw CloudError.unauthorized }
        guard (200...299).contains(status) else { throw CloudError.http(status, nil) }
        guard let fresh = SmartThingsOAuth.parseTokens(data, app: app, now: now()) else {
            throw CloudError.http(status, "Resposta inesperada do SmartThings")
        }
        return fresh
    }
}
