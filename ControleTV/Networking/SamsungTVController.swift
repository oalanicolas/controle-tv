import Foundation

struct SamsungDeviceInfo: Equatable, Sendable {
    let name: String
    let modelName: String?
    let wifiMac: String?
    let tokenAuthSupport: Bool
    var networkId: String?
}

enum SamsungPowerProbe: Equatable, Sendable {
    case on
    /// The TV answers on the network with the screen off.
    case standby
    case unreachable
}

@MainActor
final class SamsungTVController: TVController {
    var onStateChange: ((TVConnectionState) -> Void)?
    var onTokenReceived: ((String) -> Void)?
    var onVolumeUpdate: ((Int?, Bool?) -> Void)?
    var onInputsUpdate: (([TVInputSource]) -> Void)?
    var onAppsUpdate: (([TVInstalledApp]) -> Void)?
    var onTokenInvalidated: (() -> Void)?
    private var didRepairAfterUnauthorized = false

    private let device: TVDevice
    private let ports: TVPorts
    private let timing: TVWakeTiming
    private let sendWakePacket: (String, String) -> Void
    private let probePower: (String) async -> SamsungPowerProbe
    private var token: String?
    private let tlsDelegate: LocalNetworkTLSDelegate
    private var session: URLSession?
    private var webSocketTask: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var pingTask: Task<Void, Never>?
    private var state: TVConnectionState = .disconnected {
        didSet { onStateChange?(state) }
    }
    private var didFallbackToInsecure = false
    private var receivedMessage = false
    private var pending = PendingCommandQueue()
    private var wakeTask: Task<Void, Never>?
    var onCommandSendFailed: (() -> Void)?
    private var retryTask: Task<Void, Never>?
    private var retriesLeft = 0
    /// Not every TV answers pings, so silence only means a dead connection on one that has answered before.
    private var answersPings = false
    private var wokeByUser = false
    private var isProbingPower = false
    /// Text this app last put in the TV's focused field. The TV replaces the whole field on each
    /// SendInputString, so erasing means sending it again without the last character.
    private var fieldText = ""
    var onTextInputEvent: ((TVTextInputEvent) -> Void)?
    /// True between ms.remote.imeStart and ms.remote.imeEnd.
    private(set) var tvTextFieldOpen = false
    private var lastTVText: String?

    init(
        device: TVDevice,
        ports: TVPorts = TVPorts(secure: 8002, insecure: 8001),
        timing: TVWakeTiming = TVWakeTiming(),
        sendWakePacket: @escaping (String, String) -> Void = { mac, ip in _ = try? WakeOnLAN.wake(macAddress: mac, ipAddress: ip) },
        probePower: @escaping (String) async -> SamsungPowerProbe = SamsungTVController.fetchPower
    ) {
        self.device = device
        self.tlsDelegate = LocalNetworkTLSDelegate(pinKey: device.id.uuidString)
        self.ports = ports
        self.timing = timing
        self.sendWakePacket = sendWakePacket
        self.probePower = probePower
        self.token = device.authToken
    }

    // MARK: - Static Protocol Helpers (Unit Tested)

    static func buildWebSocketURL(
        ip: String,
        secure: Bool,
        appName: String = "ControleTV",
        token: String? = nil,
        port: Int? = nil
    ) -> URL? {
        let scheme = secure ? "wss" : "ws"
        let port = port ?? (secure ? 8002 : 8001)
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
            tokenAuthSupport: tokenAuth,
            networkId: [dev?["duid"], dev?["id"], root["id"]]
                .compactMap { $0 as? String }.first { !$0.isEmpty }?.lowercased()
        )
    }

    /// Older firmware omits PowerState; if it answers at all, the TV is on.
    static func parsePower(data: Data) -> SamsungPowerProbe {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return .unreachable }
        let value = (root["device"] as? [String: Any])?["PowerState"] as? String
        return value?.lowercased() == "standby" ? .standby : .on
    }

    static func fetchPower(ip: String) async -> SamsungPowerProbe {
        guard let data = await fetchInfo(ip: ip) else { return .unreachable }
        return parsePower(data: data)
    }

    static func fetchDeviceInfo(ip: String) async -> SamsungDeviceInfo? {
        await fetchInfo(ip: ip).flatMap(parseDeviceInfo)
    }

    private static func fetchInfo(ip: String) async -> Data? {
        guard let url = URL(string: "http://\(ip):8001/api/v2/") else { return nil }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 1.5
        config.timeoutIntervalForResource = 2
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        return try? await session.data(from: url).0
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
        retriesLeft = timing.retries
        didFallbackToInsecure = false
        openWebSocket(secure: true)
    }

    func disconnect() {
        wakeTask?.cancel()
        wakeTask = nil
        retriesLeft = 0
        wokeByUser = false
        pending.removeAll()
        fieldText = ""
        tvTextFieldOpen = false
        tlsDelegate.discardPendingPin()
        teardownSocket()
        state = .disconnected
    }

    private func teardownSocket() {
        retryTask?.cancel()
        retryTask = nil
        pingTask?.cancel()
        pingTask = nil
        receiveTask?.cancel()
        receiveTask = nil
        webSocketTask?.cancel(with: .goingAway, reason: nil)
        webSocketTask = nil
        session?.invalidateAndCancel()
        session = nil
    }

    private func openWebSocket(secure: Bool) {
        teardownSocket()
        receivedMessage = false
        guard let url = Self.buildWebSocketURL(
            ip: device.ipAddress, secure: secure, token: token, port: secure ? ports.secure : ports.insecure
        ) else {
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
                    guard let self, self.webSocketTask === task else { return }
                    self.receivedMessage = true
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
                    guard let self, !Task.isCancelled, self.webSocketTask === task else { return }
                    if LocalNetworkTLSDelegate.consumeRejection(for: self.device.id.uuidString) {
                        self.connectionLost("O certificado desta TV mudou. Por segurança a conexão foi bloqueada.")
                    } else if secure, !self.didFallbackToInsecure, LocalNetworkTLSDelegate.allowsInsecureFallback(
                        storedPin: LocalNetworkTLSDelegate.storedPin(for: self.device.id.uuidString),
                        receivedMessage: self.receivedMessage
                    ) {
                        self.didFallbackToInsecure = true
                        self.openWebSocket(secure: false)
                    } else {
                        // Without a key, trying again would show the permission prompt again.
                        self.connectionLost("Não foi possível conectar à TV Samsung.", retry: self.token != nil)
                    }
                    return
                }
            }
        }
    }

    private func startPingLoop(task: URLSessionWebSocketTask) {
        pingTask?.cancel()
        answersPings = false
        pingTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let interval = self?.timing.pingInterval else { return }
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                guard !Task.isCancelled, let self, self.webSocketTask === task else { return }
                if self.state.isConnected { await self.checkAlive(task) }
            }
        }
    }

    private func checkAlive(_ task: URLSessionWebSocketTask) async {
        if await WebSocketKeepAlive.ping(task, timeout: timing.pongTimeout) {
            if webSocketTask === task { answersPings = true }
        } else if webSocketTask === task, state.isConnected, answersPings {
            connectionLost("Não foi possível conectar à TV Samsung.", retry: true)
        }
    }

    func verifyConnection() {
        guard state.isConnected, let task = webSocketTask else { return }
        Task { [weak self] in await self?.checkAlive(task) }
    }

    private func handleIncomingText(_ text: String) {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let event = json["event"] as? String else {
            return
        }

        switch event {
        case "ms.remote.imeStart", "ms.remote.imeUpdate", "ms.remote.imeEnd", "ms.remote.imeDone":
            guard var ime = TVTextInputParser.samsung(json: json) else { return }
            switch ime.kind {
            case .began:
                tvTextFieldOpen = true
                fieldText = ""
                lastTVText = nil
            case .updated:
                // Our own SendInputString comes back as an update; only report real changes.
                guard ime.text != lastTVText else { return }
                lastTVText = ime.text
                ime.field = .text
            case .ended:
                tvTextFieldOpen = false
                lastTVText = nil
            }
            onTextInputEvent?(ime)
        case "ed.installedApp.get":
            let apps = Self.parseInstalledApps(from: json)
            if !apps.isEmpty { onAppsUpdate?(apps) }
        case "ms.channel.connect":
            if let newToken = Self.extractToken(from: json) {
                self.token = newToken
                onTokenReceived?(newToken)
            }
            tlsDelegate.commitPin()
            retriesLeft = timing.retries
            state = .connected
            didRepairAfterUnauthorized = false
            pending.drain().forEach { $0() }
            finishWaking()
            requestInstalledApps()
        case "ms.channel.unauthorized":
            // Token revoked or permission denied on the TV: clear it and ask for a fresh pairing once.
            self.token = nil
            onTokenInvalidated?()
            teardownSocket()
            if !didRepairAfterUnauthorized {
                didRepairAfterUnauthorized = true
                let secure = !didFallbackToInsecure
                state = .pairing("A TV Samsung pediu uma nova autorização. Olhe para a tela e clique em Permitir.")
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    guard let self, self.webSocketTask == nil, self.token == nil else { return }
                    self.openWebSocket(secure: secure)
                    self.state = .pairing("A TV Samsung pediu uma nova autorização. Olhe para a tela e clique em Permitir.")
                }
            } else {
                state = .failed("Acesso recusado na TV Samsung. Aceite o pedido na tela da TV e toque em Tentar.")
            }
        case "ms.channel.timeOut":
            teardownSocket()
            state = .failed("Tempo esgotado aguardando permissão na TV Samsung.")
        default:
            break
        }
    }

    // MARK: - Commands

    func sendKey(_ key: RemoteKey) {
        if key == .power && !state.isConnected {
            pressPowerWhileOffline()
            return
        }
        whenConnected { [weak self] in self?.sendConnectedKey(key) }
    }

    private func sendConnectedKey(_ key: RemoteKey) {
        if Self.leavesTextField(key) { fieldText = "" }
        // Power is a toggle: replaying it could switch the TV back.
        sendJSON(
            Self.makeKeyPayload(key: Self.samsungKeyCode(for: key)),
            retry: key == .power ? nil : { [weak self] in self?.sendConnectedKey(key) }
        )
    }

    private static func leavesTextField(_ key: RemoteKey) -> Bool {
        switch key {
        case .power, .up, .down, .left, .right, .enter, .back, .home, .source, .menu, .exit: return true
        default: return false
        }
    }

    /// KEY_POWER is a toggle, so check the TV before using it: if it is off, wake it instead.
    private func pressPowerWhileOffline() {
        if case .pairing = state { return }
        guard wakeTask == nil, !isProbingPower else { return }
        isProbingPower = true
        Task { [weak self] in
            guard let self else { return }
            let power = await self.probePower(self.device.ipAddress)
            self.isProbingPower = false
            guard self.wakeTask == nil else { return }
            if power == .on {
                self.whenConnected { [weak self] in self?.sendConnectedKey(.power) }
            } else if !self.state.isConnected {
                self.startWaking(mac: self.device.macAddress)
            }
        }
    }

    /// Some models accept the connection with the screen still off; only then is KEY_POWER needed.
    private func finishWaking() {
        guard wokeByUser else { return }
        wokeByUser = false
        Task { [weak self] in
            guard let self, await self.probePower(self.device.ipAddress) == .standby, self.state.isConnected else { return }
            self.sendConnectedKey(.power)
        }
    }

    func sendText(_ text: String) {
        guard !text.isEmpty else { return }
        whenConnected { [weak self] in
            self?.fieldText = text
            self?.sendJSON(Self.makeTextInputPayload(text: text))
        }
    }

    func sendEnter() {
        sendKey(.enter)
    }

    /// Samsung replaces the whole field on every SendInputString, so the full text is sent each time.
    func setFieldText(_ text: String) {
        whenConnected { [weak self] in
            guard let self else { return }
            self.fieldText = text
            self.sendJSON(Self.makeTextInputPayload(text: text))
        }
    }

    /// SendInputEnd closes the TV's on-screen keyboard and confirms the text (Done/Search).
    /// When the keyboard was not reported open, KEY_ENTER submits instead.
    func submitText() {
        whenConnected { [weak self] in
            guard let self else { return }
            if self.tvTextFieldOpen {
                self.sendJSON(Self.makeInputEndPayload())
            } else {
                self.sendConnectedKey(.enter)
            }
            self.fieldText = ""
        }
    }

    static func makeInputEndPayload() -> [String: Any] {
        [
            "method": "ms.remote.control",
            "params": [
                "TypeOfRemote": "SendInputEnd"
            ]
        ]
    }

    func sendBackspace() -> Bool {
        guard state.isConnected, !fieldText.isEmpty else { return false }
        fieldText.removeLast()
        sendJSON(Self.makeTextInputPayload(text: fieldText))
        return true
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

    private func sendJSON(_ payload: [String: Any], retry: (() -> Void)? = nil) {
        guard let task = webSocketTask,
              let data = try? JSONSerialization.data(withJSONObject: payload),
              let text = String(data: data, encoding: .utf8) else {
            return
        }
        task.send(.string(text)) { [weak self] error in
            guard error != nil else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let retry { self.pending.enqueue(retry); self.onCommandSendFailed?() }
                guard self.webSocketTask === task, self.state.isConnected else { return }
                self.connectionLost("Não foi possível conectar à TV Samsung.", retry: true)
            }
        }
    }

    /// Keeps trying to connect while the TV boots, without ever replaying the power key.
    private func startWaking(mac: String?) {
        wakeTask?.cancel()
        wokeByUser = true
        // A live attempt can finish; anything else is a dead socket that would block the retries.
        if state != .connecting { teardownSocket() }
        state = .connecting
        let hasMAC = !(mac ?? "").isEmpty
        wakeTask = Task { [weak self] in
            let deadline = Date().addingTimeInterval(min(self?.timing.wakeTimeout ?? 0, hasMAC ? .infinity : 10))
            while !Task.isCancelled, Date() < deadline {
                guard let self else { return }
                if self.state.isConnected { self.wakeTask = nil; return }
                if case .pairing = self.state, self.webSocketTask != nil { self.wakeTask = nil; return }
                if let mac, !mac.isEmpty { self.sendWakePacket(mac, self.device.ipAddress) }
                if self.webSocketTask == nil {
                    self.didFallbackToInsecure = false
                    self.openWebSocket(secure: true)
                }
                try? await Task.sleep(nanoseconds: UInt64(self.timing.wakeInterval * 1_000_000_000))
            }
            guard let self, !Task.isCancelled else { return }
            self.wakeTask = nil
            if !self.state.isConnected {
                self.teardownSocket()
                self.wokeByUser = false
                self.state = .failed(hasMAC
                    ? "A TV não respondeu ao sinal para ligar. Verifique o endereço MAC e a opção de ligar pela rede na TV."
                    : "A TV não respondeu. Para ligá-la pelo app, informe o endereço MAC dela.")
            }
        }
    }

    /// Runs now if connected; otherwise reconnects if needed and runs once the TV lets us in.
    /// While the TV shows its permission prompt the press is ignored, so the prompt stays open.
    private func whenConnected(_ action: @escaping () -> Void) {
        switch state {
        case .connected:
            action()
        case .connecting:
            pending.enqueue(action)
        case .pairing:
            break
        case .disconnected, .failed:
            pending.enqueue(action)
            connect()
        }
    }

    /// Closes the current attempt. While waking the TV the retry loop keeps going.
    private func connectionLost(_ message: String, retry: Bool = false) {
        teardownSocket()
        if wakeTask != nil {
            state = .connecting
        } else if retry, retriesLeft > 0 {
            retriesLeft -= 1
            state = .connecting
            retryTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64((self?.timing.retryDelay ?? 0) * 1_000_000_000))
                guard !Task.isCancelled, let self, self.webSocketTask == nil else { return }
                self.didFallbackToInsecure = false
                self.openWebSocket(secure: true)
            }
        } else {
            state = .failed(message)
        }
    }
}
