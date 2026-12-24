import Foundation

/// One-shot streaming app launcher shared by the app and the widgets.
/// Samsung: installed-app match -> REST POST :8001/api/v2/applications/<id> per candidate -> WebSocket ed.apps.launch.
/// LG: launch points reported by the TV -> ssap://system.launcher/launch per candidate, retrying on SSAP errors.
/// SmartThings cloud: custom.launchapp with the best known ID.
enum StreamingAppLauncher {

    struct Outcome: Sendable {
        var success: Bool
        var resolvedID: String?
        var via: String
        var notInstalled: Bool = false
    }

    // MARK: - Samsung REST (:8001)

    enum RESTResult: Sendable { case launched, notInstalled, unreachable }

    static func samsungRESTLaunch(ip: String, appId: String, timeout: TimeInterval = 2.5) async -> RESTResult {
        guard let url = URL(string: "http://\(ip):8001/api/v2/applications/\(appId)") else { return .unreachable }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = timeout
        do {
            let (_, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse else { return .unreachable }
            if (200...299).contains(http.statusCode) { return .launched }
            if http.statusCode == 404 { return .notInstalled }
            return .unreachable
        } catch {
            return .unreachable
        }
    }

    /// Returns true (installed), false (404) or nil (unknown / unreachable).
    static func samsungRESTInstalled(ip: String, appId: String) async -> Bool? {
        guard let url = URL(string: "http://\(ip):8001/api/v2/applications/\(appId)") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 2.0
        do {
            let (_, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse else { return nil }
            if (200...299).contains(http.statusCode) { return true }
            if http.statusCode == 404 { return false }
            return nil
        } catch {
            return nil
        }
    }

    static func launchSamsungLocal(
        ip: String,
        token: String?,
        candidates: [String],
        installed: [TVInstalledApp]
    ) async -> Outcome {
        // 1) REST launch, skipping IDs the TV says are not installed.
        var restReachable = false
        var sawNotInstalled = false
        for id in candidates {
            switch await samsungRESTLaunch(ip: ip, appId: id) {
            case .launched:
                return Outcome(success: true, resolvedID: id, via: "rest")
            case .notInstalled:
                restReachable = true
                sawNotInstalled = true
            case .unreachable:
                break
            }
        }

        // 2) WebSocket fallback (ed.apps.launch), preferring the installed app's type.
        let session = SamsungLaunchSession(ip: ip, token: token)
        let connected = await session.connect()
        if connected {
            // If the TV didn't give us its installed apps before, use the ones reported now.
            var list = installed
            if list.isEmpty { list = await session.requestInstalledApps(timeout: 1.5) }
            var ordered = candidates
            if !list.isEmpty {
                let reported = list.map(\.id)
                ordered = candidates.filter { reported.contains($0) } + candidates.filter { !reported.contains($0) }
                if !candidates.contains(where: { reported.contains($0) }) {
                    // Nothing known is installed: still try, but remember the hint.
                }
            }
            for id in ordered.prefix(3) {
                let type = list.first(where: { $0.id == id })?.appType
                let first = (type == 2) ? "DEEP_LINK" : "NATIVE_LAUNCH"
                let second = first == "DEEP_LINK" ? "NATIVE_LAUNCH" : "DEEP_LINK"
                await session.sendLaunch(appId: id, actionType: first)
                try? await Task.sleep(nanoseconds: 350_000_000)
                await session.sendLaunch(appId: id, actionType: second)
                try? await Task.sleep(nanoseconds: 250_000_000)
                // Only the first candidate gets both action types; extra candidates are tried if REST said "not installed".
                if !(restReachable && sawNotInstalled) { break }
            }
            session.close()
            return Outcome(success: true, resolvedID: ordered.first, via: "websocket")
        }
        session.close()
        return Outcome(success: false, resolvedID: nil, via: "none", notInstalled: restReachable && sawNotInstalled)
    }

    // MARK: - LG (SSAP)

    static func launchLGLocal(device: TVDevice, service: StreamingApp?, fallbackCandidates: [String]) async -> Outcome {
        for secure in [true, false] {
            let outcome = await lgAttempt(device: device, secure: secure, service: service, fallbackCandidates: fallbackCandidates)
            if let outcome { return outcome }
            if LocalNetworkTLSDelegate.consumeRejection(for: device.ipAddress) { break }
        }
        return Outcome(success: false, resolvedID: nil, via: "none")
    }

    /// nil means the connection itself failed (caller may retry insecure).
    private static func lgAttempt(device: TVDevice, secure: Bool, service: StreamingApp?, fallbackCandidates: [String]) async -> Outcome? {
        guard let url = await MainActor.run(body: { LGTVController.buildWebSocketURL(ip: device.ipAddress, secure: secure) }) else {
            return Outcome(success: false, resolvedID: nil, via: "none")
        }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 2.0
        let tls = LocalNetworkTLSDelegate()
        let session = URLSession(configuration: config, delegate: tls, delegateQueue: nil)
        let ws = session.webSocketTask(with: url)
        ws.resume()
        defer {
            ws.cancel(with: .goingAway, reason: nil)
            session.invalidateAndCancel()
        }

        func send(_ dict: [String: Any]) async throws {
            let data = try JSONSerialization.data(withJSONObject: dict)
            try await ws.send(.string(String(decoding: data, as: UTF8.self)))
        }
        func receiveJSON(timeout: Double) async throws -> [String: Any]? {
            try await withTimeout(seconds: timeout) {
                let msg = try await ws.receive()
                var text: String?
                switch msg {
                case .string(let s): text = s
                case .data(let d): text = String(data: d, encoding: .utf8)
                @unknown default: break
                }
                guard let text, let data = text.data(using: .utf8) else { return nil }
                return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            }
        }

        // Register
        do {
            try await withTimeout(seconds: 3.0) {
                try await send(await MainActor.run { LGTVController.makeHelloPayload(id: "l_hello") })
                _ = try? await receiveJSON(timeout: 1.5)
                try await send(await MainActor.run { LGTVController.makeRegisterPayload(id: "l_reg", clientKey: device.authToken) })
                for _ in 0..<5 {
                    guard let obj = try await receiveJSON(timeout: 2.0) else { continue }
                    let type = obj["type"] as? String
                    if type == "registered" { return }
                    if type == "error", (obj["id"] as? String) == "l_reg" { throw URLError(.userAuthenticationRequired) }
                }
                throw URLError(.timedOut)
            }
        } catch {
            return nil
        }

        // Ask the TV for its launch points and prefer a matching one.
        var candidates = fallbackCandidates
        if let service {
            try? await send(["id": "l_lp", "type": "request", "uri": "ssap://com.webos.applicationManager/listLaunchPoints"])
            let points: [TVInstalledApp] = (try? await withTimeout(seconds: 2.0) { () -> [TVInstalledApp] in
                for _ in 0..<6 {
                    guard let obj = try await receiveJSON(timeout: 2.0), (obj["id"] as? String) == "l_lp" else { continue }
                    let payload = obj["payload"] as? [String: Any]
                    let list = (payload?["launchPoints"] as? [[String: Any]]) ?? []
                    return list.compactMap { item in
                        guard let id = item["id"] as? String else { return nil }
                        return TVInstalledApp(id: id, name: (item["title"] as? String) ?? id, appType: nil)
                    }
                }
                return []
            }) ?? []
            if let match = StreamingAppResolver.matchInstalled(service: service, in: points) {
                candidates = [match.id] + candidates.filter { $0 != match.id }
            }
        }

        // Try candidates until one is accepted.
        for (index, id) in candidates.enumerated() {
            let reqId = "l_launch_\(index)"
            do {
                try await send(["id": reqId, "type": "request", "uri": "ssap://system.launcher/launch", "payload": ["id": id]])
                let verdict: Bool? = try await withTimeout(seconds: 2.0) { () -> Bool? in
                    for _ in 0..<6 {
                        guard let obj = try await receiveJSON(timeout: 2.0), (obj["id"] as? String) == reqId else { continue }
                        let type = obj["type"] as? String
                        if type == "error" { return false }
                        if let payload = obj["payload"] as? [String: Any], let ok = payload["returnValue"] as? Bool { return ok }
                        return true
                    }
                    return nil
                }
                if verdict == false { continue }
                return Outcome(success: true, resolvedID: id, via: "ssap")
            } catch {
                return Outcome(success: false, resolvedID: nil, via: "ssap")
            }
        }
        return Outcome(success: false, resolvedID: nil, via: "ssap", notInstalled: true)
    }

    // MARK: - SmartThings cloud

    static func launchSmartThings(cloudDeviceId: String, candidates: [String]) async -> Outcome {
        guard let token = KeychainStore.read(.smartThingsPAT) else {
            return Outcome(success: false, resolvedID: nil, via: "cloud")
        }
        let client = SmartThingsClient(token: token)
        for id in candidates.prefix(3) {
            do {
                try await client.send(deviceId: cloudDeviceId, capability: "custom.launchapp", command: "launchApp", arguments: [id])
                return Outcome(success: true, resolvedID: id, via: "cloud")
            } catch {
                continue
            }
        }
        return Outcome(success: false, resolvedID: nil, via: "cloud")
    }

    // MARK: - High level (widgets / controls)

    static func launch(service: StreamingApp, on device: TVDevice, preferCloud: Bool = false) async -> Outcome {
        let installed = AppGroup.loadInstalledApps(for: device.id)
        let cached = StreamingAppResolver.cachedID(tvId: device.id, serviceId: service.id)
        let candidates = StreamingAppResolver.candidates(for: service, brand: device.brand, installed: installed, cachedID: cached)

        var outcome = Outcome(success: false, resolvedID: nil, via: "none")
        if device.hasLocalAddress && !preferCloud {
            switch device.brand {
            case .samsung:
                outcome = await launchSamsungLocal(ip: device.ipAddress, token: device.authToken, candidates: candidates, installed: installed)
            case .lg:
                outcome = await launchLGLocal(device: device, service: service, fallbackCandidates: candidates)
            }
        }
        if !outcome.success, device.cloudProvider == .smartThings, let cid = device.cloudDeviceId, !cid.isEmpty {
            outcome = await launchSmartThings(cloudDeviceId: cid, candidates: candidates)
        }
        if outcome.success, let id = outcome.resolvedID {
            StreamingAppResolver.storeResolved(tvId: device.id, serviceId: service.id, appId: id)
        }
        return outcome
    }

    static func withTimeout<T: Sendable>(seconds: Double, operation: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                throw URLError(.timedOut)
            }
            guard let first = try await group.next() else { throw URLError(.timedOut) }
            group.cancelAll()
            return first
        }
    }
}

/// Short-lived Samsung WebSocket used only to launch apps when REST is unavailable.
final class SamsungLaunchSession: @unchecked Sendable {
    private let ip: String
    private let token: String?
    private var session: URLSession?
    private var ws: URLSessionWebSocketTask?
    private let tls = LocalNetworkTLSDelegate()
    private var secure = true

    init(ip: String, token: String?) {
        self.ip = ip
        self.token = token
    }

    func connect() async -> Bool {
        if await connectOnce(secure: true) { return true }
        if LocalNetworkTLSDelegate.consumeRejection(for: ip) { return false }
        return await connectOnce(secure: false)
    }

    private func connectOnce(secure: Bool) async -> Bool {
        guard let url = await MainActor.run(body: { SamsungTVController.buildWebSocketURL(ip: ip, secure: secure, token: token) }) else { return false }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 2.0
        let s = URLSession(configuration: config, delegate: tls, delegateQueue: nil)
        let task = s.webSocketTask(with: url)
        session = s
        ws = task
        task.resume()
        do {
            let ok = try await StreamingAppLauncher.withTimeout(seconds: 2.0) { () -> Bool in
                for _ in 0..<4 {
                    let msg = try await task.receive()
                    var text: String?
                    switch msg {
                    case .string(let str): text = str
                    case .data(let d): text = String(data: d, encoding: .utf8)
                    @unknown default: break
                    }
                    guard let text, let data = text.data(using: .utf8),
                          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                          let event = obj["event"] as? String else { continue }
                    if event == "ms.channel.connect" { return true }
                    if event == "ms.channel.unauthorized" || event == "ms.channel.timeOut" { return false }
                }
                return false
            }
            if !ok { close() }
            return ok
        } catch {
            close()
            return false
        }
    }

    func requestInstalledApps(timeout: Double) async -> [TVInstalledApp] {
        guard let ws else { return [] }
        let payload = await MainActor.run { SamsungTVController.makeInstalledAppsRequest() }
        guard let data = try? JSONSerialization.data(withJSONObject: payload) else { return [] }
        try? await ws.send(.string(String(decoding: data, as: UTF8.self)))
        let apps: [TVInstalledApp] = (try? await StreamingAppLauncher.withTimeout(seconds: timeout) { () -> [TVInstalledApp] in
            for _ in 0..<8 {
                let msg = try await ws.receive()
                var text: String?
                switch msg {
                case .string(let str): text = str
                case .data(let d): text = String(data: d, encoding: .utf8)
                @unknown default: break
                }
                guard let text, let d = text.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { continue }
                let parsed = await MainActor.run { SamsungTVController.parseInstalledApps(from: obj) }
                if !parsed.isEmpty { return parsed }
            }
            return []
        }) ?? []
        return apps
    }

    func sendLaunch(appId: String, actionType: String) async {
        guard let ws else { return }
        let payload: [String: Any] = [
            "method": "ms.channel.emit",
            "params": [
                "event": "ed.apps.launch",
                "to": "host",
                "data": [
                    "appId": appId,
                    "action_type": actionType
                ]
            ]
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload) else { return }
        try? await ws.send(.string(String(decoding: data, as: UTF8.self)))
    }

    func close() {
        ws?.cancel(with: .goingAway, reason: nil)
        session?.invalidateAndCancel()
        ws = nil
        session = nil
    }
}
