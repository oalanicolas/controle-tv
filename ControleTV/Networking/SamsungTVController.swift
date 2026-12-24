import Foundation

struct SamsungDeviceInfo: Equatable, Sendable {
    let name: String
    let modelName: String?
    let wifiMac: String?
    let tokenAuthSupport: Bool
}

@MainActor
final class SamsungTVController: TVController {
    var onStateChange: ((TVConnectionState) -> Void)?
    var onTokenReceived: ((String) -> Void)?
    var onVolumeUpdate: ((Int?, Bool?) -> Void)?
    var onInputsUpdate: (([TVInputSource]) -> Void)?
    var onAppsUpdate: (([TVInstalledApp]) -> Void)?
    var onTokenInvalidated: (() -> Void)?
    var onCommandSendFailed: (() -> Void)?
    private var didRepairAfterUnauthorized = false

    private let device: TVDevice
    private var token: String?
    private let tlsDelegate = LocalNetworkTLSDelegate()
    private var session: URLSession?
    private var webSocketTask: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var pingTask: Task<Void, Never>?
    private var state: TVConnectionState = .disconnected {
        didSet { onStateChange?(state) }
    }
    private var didFallbackToInsecure = false
    private var pendingKeyQueue: [RemoteKey] = []
    private var consecutiveConnectFailures = 0
    private var intentionalDisconnect = false

    init(device: TVDevice) {
        self.device = device
        self.token = device.authToken
    }

    // MARK: - Static Protocol Helpers (Unit Tested)

    static func buildWebSocketURL(
        ip: String,
        secure: Bool,
        appName: String = "ControleTV",
        token: String? = nil
    ) -> URL? {
        let scheme = secure ? "wss" : "ws"
        let port = secure ? 8002 : 8001
        let encodedName = Data(appName.utf8).base64EncodedString()
        var urlString = "\(scheme)://\(ip):\(port)/api/v2/channels/samsung.remote.control?name=\(encodedName)"
        if let token, !token.isEmpty {
            urlString += "&token=\(token)"
        }
        return URL(string: urlString)
    }

    static func samsungKeyCode(for key: RemoteKey) -> String {
        switch key {
        case .power: return "KEY_POWER"
        case .volumeUp: return "KEY_VOLUP"
        case .volumeDown: return "KEY_VOLDOWN"
        case .mute: return "KEY_MUTE"
        case .channelUp: return "KEY_CHUP"
        case .channelDown: return "KEY_CHDOWN"
        case .up: return "KEY_UP"
        case .down: return "KEY_DOWN"
        case .left: return "KEY_LEFT"
        case .right: return "KEY_RIGHT"
        case .enter: return "KEY_ENTER"
        case .back: return "KEY_RETURN"
        case .home: return "KEY_HOME"
        case .source: return "KEY_SOURCE"
        case .play: return "KEY_PLAY"
        case .pause: return "KEY_PAUSE"
        case .playPause: return "KEY_PLAY_BACK"
        case .stop: return "KEY_STOP"
        case .rewind: return "KEY_REWIND"
        case .fastForward: return "KEY_FF"
        case .menu: return "KEY_MENU"
        case .info: return "KEY_INFO"
        case .exit: return "KEY_EXIT"
        case .num0: return "KEY_0"
        case .num1: return "KEY_1"
        case .num2: return "KEY_2"
        case .num3: return "KEY_3"
        case .num4: return "KEY_4"
        case .num5: return "KEY_5"
        case .num6: return "KEY_6"
        case .num7: return "KEY_7"
        case .num8: return "KEY_8"
        case .num9: return "KEY_9"
        }
    }

    static func makeKeyPayload(key: String, cmd: String = "Click") -> [String: Any] {
        [
            "method": "ms.remote.control",
            "params": [
                "Cmd": cmd,
                "DataOfCmd": key,
                "Option": "false",
                "TypeOfRemote": "SendRemoteKey"
            ]
        ]
    }

    static func makeTextInputPayload(text: String) -> [String: Any] {
        let b64 = Data(text.utf8).base64EncodedString()
        return [
            "method": "ms.remote.control",
            "params": [
                "Cmd": b64,
                "DataOfCmd": "base64",
                "TypeOfRemote": "SendInputString"
            ]
        ]
    }

    static func makeAppLaunchPayload(appId: String) -> [String: Any] {
        [
            "method": "ms.channel.emit",
            "params": [
                "event": "ed.apps.launch",
                "to": "host",
                "data": [
                    "appId": appId,
                    "action_type": "DEEP_LINK"
                ]
            ]
        ]
    }

    static func parseDeviceInfo(data: Data) -> SamsungDeviceInfo? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let dev = root["device"] as? [String: Any]
        let name = (dev?["name"] as? String) ?? (root["name"] as? String)
        guard let validName = name, !validName.isEmpty else { return nil }
        let modelName = dev?["modelName"] as? String
        let wifiMac = dev?["wifiMac"] as? String

        let tokenAuth: Bool
        if let str = dev?["tokenAuthSupport"] as? String {
            tokenAuth = str.lowercased() == "true"
        } else if let boolVal = dev?["tokenAuthSupport"] as? Bool {
            tokenAuth = boolVal
        } else {
            tokenAuth = false
        }

        return SamsungDeviceInfo(
            name: validName,
            modelName: modelName,
            wifiMac: wifiMac,
            tokenAuthSupport: tokenAuth
        )
    }

    static func makeInstalledAppsRequest() -> [String: Any] {
        [
            "method": "ms.channel.emit",
            "params": [
                "event": "ed.installedApp.get",
                "to": "host"
            ]
        ]
    }

    static func parseInstalledApps(from message: [String: Any]) -> [TVInstalledApp] {
        guard let data = message["data"] as? [String: Any],
              let list = data["data"] as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let id = item["appId"] as? String, let name = item["name"] as? String else { return nil }
            let type = (item["app_type"] as? Int) ?? (item["app_type"] as? String).flatMap { Int($0) }
            return TVInstalledApp(id: id, name: name, appType: type)
        }
    }

    private func requestInstalledApps() {
        sendJSON(Self.makeInstalledAppsRequest())
    }

    /// Launches an app by its Tizen app id (used for apps reported by the TV).
    func launchAppById(_ appId: String) {
        if state.isConnected {
            sendJSON(Self.makeAppLaunchPayload(appId: appId))
        }
        Task { [ip = device.ipAddress] in
            _ = await Self.postLaunchREST(ip: ip, appId: appId)
        }
    }

    static func extractToken(from message: [String: Any]) -> String? {
        guard let data = message["data"] as? [String: Any],
              let token = data["token"] as? String,
              !token.isEmpty else {
            return nil
        }
        return token
    }

    // MARK: - Connection Lifecycle

    func connect() {
        didFallbackToInsecure = false
        openWebSocket(secure: true)
    }

    func disconnect() {
        intentionalDisconnect = true
        pingTask?.cancel()
        pingTask = nil
        receiveTask?.cancel()
        receiveTask = nil
        webSocketTask?.cancel(with: .goingAway, reason: nil)
        webSocketTask = nil
        session?.invalidateAndCancel()
        session = nil
        state = .disconnected
    }

    private func openWebSocket(secure: Bool) {
        disconnect()
        intentionalDisconnect = false
        guard let url = Self.buildWebSocketURL(ip: device.ipAddress, secure: secure, token: token) else {
            state = .failed("Endereço IP inválido.")
            return
        }

        state = token == nil
            ? .pairing("Olhe para a tela da TV Samsung e clique em Permitir.")
            : .connecting

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 8
        config.waitsForConnectivity = false

        let newSession = URLSession(configuration: config, delegate: tlsDelegate, delegateQueue: nil)
        self.session = newSession

        let task = newSession.webSocketTask(with: url)
        self.webSocketTask = task
        task.resume()

        startReceiveLoop(task: task, secure: secure)
        startPingLoop(task: task)
    }

    private func startReceiveLoop(task: URLSessionWebSocketTask, secure: Bool) {
        receiveTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    let message = try await task.receive()
                    guard let self else { return }
                    switch message {
                    case .string(let text):
                        self.handleIncomingText(text)
                    case .data(let data):
                        if let text = String(data: data, encoding: .utf8) {
                            self.handleIncomingText(text)
                        }
                    @unknown default:
                        break
                    }
                } catch {
                    guard let self, !Task.isCancelled else { return }
                    if LocalNetworkTLSDelegate.consumeRejection(for: self.device.ipAddress) {
                        self.state = .failed("O certificado desta TV mudou. Por segurança a conexão foi bloqueada.")
                    } else if secure && !self.didFallbackToInsecure && !self.state.isConnected {
                        self.didFallbackToInsecure = true
                        self.openWebSocket(secure: false)
                    } else if self.state.isConnected && !self.intentionalDisconnect {
                        self.handleSilentDrop()
                    } else if case .connecting = self.state {
                        self.handleConnectFailure()
                    } else if case .disconnected = self.state {
                        // ignore
                    } else {
                        self.state = .failed("Não foi possível conectar à TV Samsung.")
                    }
                    return
                }
            }
        }
    }

    private func startPingLoop(task: URLSessionWebSocketTask) {
        pingTask?.cancel()
        pingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(WebSocketKeepAlive.interval * 1_000_000_000))
                guard !Task.isCancelled, let self, self.webSocketTask === task else { return }
                guard self.state.isConnected else { continue }
                let alive = await WebSocketKeepAlive.ping(task)
                guard !Task.isCancelled, self.webSocketTask === task else { return }
                if !alive {
                    self.handleSilentDrop()
                    return
                }
            }
        }
    }

    /// Socket died without a clean close: mark disconnected and reconnect right away.
    private func handleSilentDrop() {
        guard !intentionalDisconnect else { return }
        state = .disconnected
        scheduleReconnect(after: 0.3)
    }

    private func handleConnectFailure() {
        consecutiveConnectFailures += 1
        if consecutiveConnectFailures <= 2 {
            state = .disconnected
            scheduleReconnect(after: 1.0)
        } else {
            state = .failed("Não foi possível conectar à TV Samsung.")
        }
    }

    private func scheduleReconnect(after seconds: Double) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard let self, !self.intentionalDisconnect else { return }
            if case .disconnected = self.state { self.connect() }
        }
    }

    /// Foreground check: ping now; if stale, reconnect.
    func verifyConnectionOrReconnect() {
        guard let task = webSocketTask, state.isConnected else {
            switch state {
            case .connected, .connecting, .pairing: break
            default: connect()
            }
            return
        }
        Task { @MainActor [weak self] in
            let alive = await WebSocketKeepAlive.ping(task, timeout: 2.5)
            guard let self, self.webSocketTask === task else { return }
            if !alive { self.handleSilentDrop() }
        }
    }

    private func handleIncomingText(_ text: String) {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let event = json["event"] as? String else {
            return
        }

        switch event {
        case "ed.installedApp.get":
            let apps = Self.parseInstalledApps(from: json)
            if !apps.isEmpty { onAppsUpdate?(apps) }
        case "ms.channel.connect":
            if let newToken = Self.extractToken(from: json) {
                self.token = newToken
                onTokenReceived?(newToken)
            }
            state = .connected
            didRepairAfterUnauthorized = false
            consecutiveConnectFailures = 0
            flushPendingKeys()
            requestInstalledApps()
        case "ms.channel.unauthorized":
            // Token revoked or permission denied on the TV: clear it and ask for a fresh pairing once.
            self.token = nil
            onTokenInvalidated?()
            if !didRepairAfterUnauthorized {
                didRepairAfterUnauthorized = true
                let secure = !didFallbackToInsecure
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    guard let self else { return }
                    self.openWebSocket(secure: secure)
                    self.state = .pairing("A TV Samsung pediu uma nova autorização. Olhe para a tela e clique em Permitir.")
                }
            } else {
                state = .failed("Acesso recusado na TV Samsung. Aceite o pedido na tela da TV e toque em Tentar.")
            }
        case "ms.channel.timeOut":
            state = .failed("Tempo esgotado aguardando permissão na TV Samsung.")
        default:
            break
        }
    }

    private func flushPendingKeys() {
        guard !pendingKeyQueue.isEmpty else { return }
        let keys = pendingKeyQueue
        pendingKeyQueue.removeAll()
        for key in keys {
            sendKey(key)
        }
    }

    // MARK: - Commands

    func sendKey(_ key: RemoteKey) {
        if key == .power && !state.isConnected, let mac = device.macAddress, !mac.isEmpty {
            _ = try? WakeOnLAN.wake(macAddress: mac, ipAddress: device.ipAddress)
        }

        if !state.isConnected {
            if pendingKeyQueue.count < 8 { pendingKeyQueue.append(key) }
            switch state {
            case .disconnected, .failed: connect()
            default: break // already connecting/pairing: flushed on connect
            }
            return
        }

        let code = Self.samsungKeyCode(for: key)
        sendJSON(Self.makeKeyPayload(key: code), retryKey: key)
    }

    func sendText(_ text: String) {
        guard !text.isEmpty else { return }
        if !state.isConnected { connect() }
        sendJSON(Self.makeTextInputPayload(text: text))
    }

    func sendEnter() {
        sendKey(.enter)
    }

    func sendBackspace() {
        sendKey(.back)
    }

    func launchApp(_ app: StreamingApp) {
        if state.isConnected {
            sendJSON(Self.makeAppLaunchPayload(appId: app.samsungAppId))
        }
        // Also fire REST fallback to port 8001 for Tizen models that prefer REST app launch
        Task { [ip = device.ipAddress, primary = app.samsungAppId, fallback = app.samsungFallbackId] in
            let ok = await Self.postLaunchREST(ip: ip, appId: primary)
            if !ok, let fallback {
                _ = await Self.postLaunchREST(ip: ip, appId: fallback)
            }
        }
    }

    private static func postLaunchREST(ip: String, appId: String) async -> Bool {
        guard let url = URL(string: "http://\(ip):8001/api/v2/applications/\(appId)") else { return false }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 2.0
        do {
            let (_, response) = try await URLSession.shared.data(for: req)
            if let http = response as? HTTPURLResponse {
                return (200...299).contains(http.statusCode)
            }
            return false
        } catch {
            return false
        }
    }

    func switchInput(_ input: TVInputSource) {
        sendKey(.source)
    }

    func moveCursor(dx: Int, dy: Int) {
        // Samsung Tizen touchpad translates swipes at the view layer into directional keys
    }

    func clickCursor() {
        sendKey(.enter)
    }

    func scrollCursor(dx: Int, dy: Int) {
        if dy < 0 { sendKey(.up) }
        else if dy > 0 { sendKey(.down) }
    }

    private func sendJSON(_ payload: [String: Any], retryKey: RemoteKey? = nil) {
        guard let task = webSocketTask,
              let data = try? JSONSerialization.data(withJSONObject: payload),
              let text = String(data: data, encoding: .utf8) else {
            return
        }
        task.send(.string(text)) { [weak self] error in
            if error != nil {
                Task { @MainActor [weak self] in
                    guard let self, self.webSocketTask === task else { return }
                    if let retryKey, self.pendingKeyQueue.count < 8 {
                        self.pendingKeyQueue.insert(retryKey, at: 0)
                    }
                    self.onCommandSendFailed?()
                    self.handleSilentDrop()
                }
            }
        }
    }
}
