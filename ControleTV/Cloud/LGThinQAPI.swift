import Foundation

/// LG ThinQ Connect Open API.
/// Specs verified against LG's official SDK (thinq-connect/pythinqconnect):
/// base https://api-aic.lgthinq.com for Brazil, headers Authorization Bearer PAT, x-country,
/// x-message-id (base64url of UUID bytes, no padding), x-client-id, x-api-key, x-service-phase: OP.
/// NOTE: LG's published ThinQ Connect device profiles cover appliances only (no TV profile),
/// so TV discovery/control through this API may return nothing or "not supported".
enum LGThinQAPI {
    static let baseURL = "https://api-aic.lgthinq.com"
    /// Public application key shipped in LG's open-source ThinQ Connect SDK.
    static let apiKey = "v6GFvkweNo7DK7yD3ylIZ9w52aKBU0eJ7wLXkSR3"
    static let clientIDDefaultsKey = "com.alanicolas.controletv.lgthinq.clientId"

    static func clientID(defaults: UserDefaults = .standard) -> String {
        if let existing = defaults.string(forKey: clientIDDefaultsKey), !existing.isEmpty { return existing }
        let fresh = UUID().uuidString.lowercased()
        defaults.set(fresh, forKey: clientIDDefaultsKey)
        return fresh
    }

    static func messageID(for uuid: UUID = UUID()) -> String {
        let u = uuid.uuid
        let bytes = Data([u.0, u.1, u.2, u.3, u.4, u.5, u.6, u.7, u.8, u.9, u.10, u.11, u.12, u.13, u.14, u.15])
        return bytes.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func headers(token: String, clientID: String, messageID: String = messageID(), country: String = "BR") -> [String: String] {
        [
            "Authorization": "Bearer \(token)",
            "x-country": country,
            "x-message-id": messageID,
            "x-client-id": clientID,
            "x-api-key": apiKey,
            "x-service-phase": "OP"
        ]
    }

    static func makeRequest(path: String, method: String = "GET", token: String, clientID: String, body: Data? = nil) -> URLRequest? {
        guard let url = URL(string: baseURL + path) else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 10
        for (k, v) in headers(token: token, clientID: clientID) {
            req.setValue(v, forHTTPHeaderField: k)
        }
        if method == "POST" {
            req.setValue("true", forHTTPHeaderField: "x-conditional-control")
        }
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return req
    }

    /// Parses GET /devices. Accepts a bare array or { "response": [...] }.
    static func parseDeviceList(_ data: Data) -> [CloudTVCandidate] {
        guard let json = try? JSONSerialization.jsonObject(with: data) else { return [] }
        let items: [[String: Any]]
        if let arr = json as? [[String: Any]] {
            items = arr
        } else if let root = json as? [String: Any], let arr = root["response"] as? [[String: Any]] {
            items = arr
        } else {
            return []
        }
        return items.compactMap { tvCandidate(from: $0) }
    }

    static func tvCandidate(from item: [String: Any]) -> CloudTVCandidate? {
        let info = (item["deviceInfo"] as? [String: Any]) ?? item
        guard let id = (item["deviceId"] as? String) ?? (info["deviceId"] as? String) else { return nil }
        let type = (info["deviceType"] as? String) ?? ""
        guard type.uppercased().contains("TV") else { return nil }
        let alias = (info["alias"] as? String) ?? "TV LG"
        return CloudTVCandidate(
            id: id,
            name: alias,
            brand: .lg,
            provider: .lgThinQ,
            modelName: info["modelName"] as? String,
            deviceType: type
        )
    }

    static func parseState(_ data: Data) -> CloudTVStatus? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let state = (json["response"] as? [String: Any]) ?? json
        var status = CloudTVStatus()
        if let power = state["power"] as? [String: Any] {
            status.power = (power["power"] as? String) ?? (power["powerState"] as? String)
        }
        if let audio = (state["audio"] as? [String: Any]) ?? (state["media"] as? [String: Any]) {
            if let v = audio["volume"] as? Int { status.volume = v }
            if let m = audio["mute"] as? Bool { status.muted = m }
        }
        return status
    }

    /// ThinQ Connect control payloads for TVs are not documented by LG. We only map power,
    /// and report every other key as needing local Wi-Fi.
    static func controlPayload(for key: RemoteKey, currentPower: String?) -> [String: Any]? {
        switch key {
        case .power:
            let isOn = (currentPower ?? "").uppercased().contains("ON") || (currentPower ?? "").uppercased() == "POWER_ON"
            return ["power": ["power": isOn ? "POWER_OFF" : "POWER_ON"]]
        default:
            return nil
        }
    }
}

final class LGThinQClient: Sendable {
    let token: String
    let clientID: String
    private let session: URLSession

    init(token: String, clientID: String = LGThinQAPI.clientID(), session: URLSession = .shared) {
        self.token = token
        self.clientID = clientID
        self.session = session
    }

    private func perform(_ request: URLRequest?) async throws -> Data {
        guard let request else { throw CloudError.http(0, "URL inválida") }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw CloudError.network(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else { return data }
        if http.statusCode == 401 || http.statusCode == 403 { throw CloudError.unauthorized }
        guard (200...299).contains(http.statusCode) else {
            var message = String(data: data, encoding: .utf8)?.prefix(160).description
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let err = json["error"] as? [String: Any], let m = err["message"] as? String {
                message = m
            }
            throw CloudError.http(http.statusCode, message)
        }
        return data
    }

    func listTVs() async throws -> [CloudTVCandidate] {
        let data = try await perform(LGThinQAPI.makeRequest(path: "/devices", token: token, clientID: clientID))
        return LGThinQAPI.parseDeviceList(data)
    }

    /// Validates the token by listing devices (returns all devices count too).
    func validate() async throws -> Int {
        let data = try await perform(LGThinQAPI.makeRequest(path: "/devices", token: token, clientID: clientID))
        if let arr = try? JSONSerialization.jsonObject(with: data) as? [Any] { return arr.count }
        if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let arr = root["response"] as? [Any] { return arr.count }
        return 0
    }

    func state(deviceId: String) async throws -> CloudTVStatus {
        let data = try await perform(LGThinQAPI.makeRequest(path: "/devices/\(deviceId)/state", token: token, clientID: clientID))
        return LGThinQAPI.parseState(data) ?? CloudTVStatus()
    }

    func control(deviceId: String, payload: [String: Any]) async throws {
        let body = try? JSONSerialization.data(withJSONObject: payload)
        _ = try await perform(LGThinQAPI.makeRequest(path: "/devices/\(deviceId)/control", method: "POST", token: token, clientID: clientID, body: body))
    }
}
