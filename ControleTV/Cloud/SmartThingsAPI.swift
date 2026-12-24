import Foundation

struct CloudTVCandidate: Identifiable, Equatable, Hashable, Sendable {
    let id: String          // cloud device id
    let name: String
    let brand: TVBrand
    let provider: TVCloudProvider
    let modelName: String?
    let deviceType: String?
}

struct CloudTVStatus: Equatable, Sendable {
    var power: String?
    var volume: Int?
    var muted: Bool?
    var inputSource: String?
    var supportedInputs: [String] = []
}

enum CloudError: LocalizedError, Equatable {
    case unauthorized
    case expiredToken
    case http(Int, String?)
    case network(String)
    case unsupported

    var errorDescription: String? {
        switch self {
        case .unauthorized: return "Token inválido ou expirado."
        case .expiredToken: return "Login do SmartThings vencido. Abra Contas na Nuvem."
        case .http(let code, let msg): return msg.map { "Erro \(code): \($0)" } ?? "Erro \(code) na nuvem."
        case .network: return "Sem conexão com a internet."
        case .unsupported: return "Esse comando precisa do Wi-Fi local"
        }
    }
}

/// Samsung SmartThings REST API (https://api.smartthings.com/v1), PAT bearer auth.
enum SmartThingsAPI {
    static let baseURL = "https://api.smartthings.com/v1"

    static func makeRequest(path: String, method: String = "GET", token: String, body: Data? = nil) -> URLRequest? {
        guard let url = URL(string: baseURL + path) else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 10
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return req
    }

    static func capabilities(of device: [String: Any]) -> Set<String> {
        var caps = Set<String>()
        if let components = device["components"] as? [[String: Any]] {
            for comp in components {
                if let list = comp["capabilities"] as? [[String: Any]] {
                    for c in list {
                        if let id = c["id"] as? String { caps.insert(id) }
                    }
                }
            }
        }
        return caps
    }

    static let tvCapabilities: Set<String> = [
        "tvChannel", "samsungvd.tvChannel", "samsungvd.remoteControl", "mediaInputSource",
        "samsungvd.mediaInputSource", "custom.launchapp", "samsungvd.appControl"
    ]

    /// Returns a TV candidate if the SmartThings device looks like a TV.
    static func tvCandidate(from device: [String: Any]) -> CloudTVCandidate? {
        guard let id = device["deviceId"] as? String else { return nil }
        let typeName = (device["deviceTypeName"] as? String) ?? ""
        let ocfType = ((device["ocf"] as? [String: Any])?["ocfDeviceType"] as? String) ?? ""
        let category = ((device["components"] as? [[String: Any]])?.first?["categories"] as? [[String: Any]])?
            .compactMap { $0["name"] as? String } ?? []
        let caps = capabilities(of: device)

        let looksLikeTV = typeName.lowercased().contains("tv")
            || ocfType.lowercased().contains("tv")
            || category.contains(where: { $0.lowercased().contains("television") })
            || !caps.intersection(tvCapabilities).isEmpty
        guard looksLikeTV else { return nil }

        let manufacturer = ((device["manufacturerName"] as? String) ?? "").lowercased()
        let label = (device["label"] as? String) ?? (device["name"] as? String) ?? "TV"
        let brand: TVBrand = (manufacturer.contains("lg") || label.lowercased().hasPrefix("lg")) ? .lg : .samsung
        return CloudTVCandidate(
            id: id,
            name: label,
            brand: brand,
            provider: .smartThings,
            modelName: device["name"] as? String,
            deviceType: typeName.isEmpty ? ocfType : typeName
        )
    }

    static func parseDeviceList(_ data: Data) -> [CloudTVCandidate] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["items"] as? [[String: Any]] else { return [] }
        return items.compactMap { tvCandidate(from: $0) }
    }

    static func parseStatus(_ data: Data) -> CloudTVStatus? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let components = root["components"] as? [String: Any],
              let main = components["main"] as? [String: Any] else { return nil }

        func value(_ capability: String, _ attribute: String) -> Any? {
            ((main[capability] as? [String: Any])?[attribute] as? [String: Any])?["value"]
        }

        var status = CloudTVStatus()
        status.power = value("switch", "switch") as? String
        if let v = value("audioVolume", "volume") as? Int {
            status.volume = v
        } else if let d = value("audioVolume", "volume") as? Double {
            status.volume = Int(d)
        }
        if let m = value("audioMute", "mute") as? String {
            status.muted = (m == "muted")
        }
        status.inputSource = (value("mediaInputSource", "inputSource") as? String)
            ?? (value("samsungvd.mediaInputSource", "inputSource") as? String)
        if let inputs = value("mediaInputSource", "supportedInputSources") as? [String] {
            status.supportedInputs = inputs
        } else if let inputs = value("mediaInputSource", "supportedInputSources") as? [[String: Any]] {
            status.supportedInputs = inputs.compactMap { ($0["id"] as? String) ?? ($0["name"] as? String) }
        }
        return status
    }

    static func commandBody(capability: String, command: String, arguments: [Any] = [], component: String = "main") -> Data? {
        let cmd: [String: Any] = [
            "component": component,
            "capability": capability,
            "command": command,
            "arguments": arguments
        ]
        return try? JSONSerialization.data(withJSONObject: ["commands": [cmd]])
    }

    /// Maps a remote key to a SmartThings command. Returns nil when the cloud API has no equivalent.
    static func command(for key: RemoteKey) -> (capability: String, command: String, arguments: [Any])? {
        switch key {
        case .power: return nil // handled separately (on/off decided by status)
        case .volumeUp: return ("audioVolume", "volumeUp", [])
        case .volumeDown: return ("audioVolume", "volumeDown", [])
        case .mute: return nil // decided by current mute state
        case .channelUp: return ("tvChannel", "channelUp", [])
        case .channelDown: return ("tvChannel", "channelDown", [])
        case .up: return ("samsungvd.remoteControl", "send", ["UP"])
        case .down: return ("samsungvd.remoteControl", "send", ["DOWN"])
        case .left: return ("samsungvd.remoteControl", "send", ["LEFT"])
        case .right: return ("samsungvd.remoteControl", "send", ["RIGHT"])
        case .enter: return ("samsungvd.remoteControl", "send", ["OK"])
        case .back: return ("samsungvd.remoteControl", "send", ["BACK"])
        case .home: return ("samsungvd.remoteControl", "send", ["HOME"])
        case .menu: return ("samsungvd.remoteControl", "send", ["MENU"])
        case .exit: return ("samsungvd.remoteControl", "send", ["EXIT"])
        case .source: return ("samsungvd.remoteControl", "send", ["SOURCE"])
        case .info: return ("samsungvd.remoteControl", "send", ["INFO"])
        case .play: return ("mediaPlayback", "play", [])
        case .pause: return ("mediaPlayback", "pause", [])
        case .playPause: return ("mediaPlayback", "play", [])
        case .stop: return ("mediaPlayback", "stop", [])
        case .rewind: return ("mediaPlayback", "rewind", [])
        case .fastForward: return ("mediaPlayback", "fastForward", [])
        case .num0, .num1, .num2, .num3, .num4, .num5, .num6, .num7, .num8, .num9:
            return nil
        }
    }
}

final class SmartThingsClient: Sendable {
    let token: String
    private let session: URLSession

    init(token: String, session: URLSession = .shared) {
        self.token = token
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
            throw CloudError.http(http.statusCode, String(data: data, encoding: .utf8)?.prefix(160).description)
        }
        return data
    }

    func listTVs() async throws -> [CloudTVCandidate] {
        var results: [CloudTVCandidate] = []
        var path: String? = "/devices?max=200"
        var pages = 0
        while let p = path, pages < 10 {
            pages += 1
            let data = try await perform(SmartThingsAPI.makeRequest(path: p, token: token))
            guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { break }
            let items = (root["items"] as? [[String: Any]]) ?? []
            for item in items {
                if let tv = SmartThingsAPI.tvCandidate(from: item) {
                    results.append(tv)
                } else if let id = item["deviceId"] as? String,
                          SmartThingsAPI.capabilities(of: item).isEmpty,
                          let full = try? await perform(SmartThingsAPI.makeRequest(path: "/devices/\(id)", token: token)),
                          let dev = try? JSONSerialization.jsonObject(with: full) as? [String: Any],
                          let tv = SmartThingsAPI.tvCandidate(from: dev) {
                    results.append(tv)
                }
            }
            if let links = root["_links"] as? [String: Any],
               let next = links["next"] as? [String: Any],
               let href = next["href"] as? String,
               let url = URL(string: href) {
                let q = url.query.map { "?\($0)" } ?? ""
                path = url.path.replacingOccurrences(of: "/v1", with: "") + q
            } else {
                path = nil
            }
        }
        return results
    }

    func status(deviceId: String) async throws -> CloudTVStatus {
        let data = try await perform(SmartThingsAPI.makeRequest(path: "/devices/\(deviceId)/status", token: token))
        return SmartThingsAPI.parseStatus(data) ?? CloudTVStatus()
    }

    func send(deviceId: String, capability: String, command: String, arguments: [Any] = []) async throws {
        let body = SmartThingsAPI.commandBody(capability: capability, command: command, arguments: arguments)
        _ = try await perform(SmartThingsAPI.makeRequest(path: "/devices/\(deviceId)/commands", method: "POST", token: token, body: body))
    }
}
