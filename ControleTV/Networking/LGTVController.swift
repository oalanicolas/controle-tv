import Foundation

@MainActor
final class LGTVController: TVController {
    var onStateChange: ((TVConnectionState) -> Void)?
    var onTokenReceived: ((String) -> Void)?
    var onVolumeUpdate: ((Int?, Bool?) -> Void)?
    var onInputsUpdate: (([TVInputSource]) -> Void)?
    var onCommandSendFailed: (() -> Void)?

    private let device: TVDevice
    private var clientKey: String?
    private let tlsDelegate = LocalNetworkTLSDelegate()
    private var session: URLSession?
    private var mainSocket: URLSessionWebSocketTask?
    private var pointerSocket: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var pingTask: Task<Void, Never>?

    private var state: TVConnectionState = .disconnected {
        didSet { onStateChange?(state) }
    }
    private var isMuted: Bool = false
    private var didFallbackToInsecure = false
    private var requestCounter = 0
    private var registerRequestId = "register_0"
    private var helloRequestId = "hello_0"
    private var registerSentForSocket = false
    private var pendingRequests: [String: String] = [:] // id -> uri
    private var pendingCommands: [() -> Void] = []
    private var consecutiveConnectFailures = 0
    private var intentionalDisconnect = false

    init(device: TVDevice) {
        self.device = device
        self.clientKey = device.authToken
    }

    // MARK: - Static Protocol Helpers (Unit Tested)

    static func buildWebSocketURL(ip: String, secure: Bool) -> URL? {
        let scheme = secure ? "wss" : "ws"
        let port = secure ? 3001 : 3000
        return URL(string: "\(scheme)://\(ip):\(port)")
    }

    static let manifestPermissions: [String] = [
        "LAUNCH",
        "LAUNCH_WEBAPP",
        "APP_TO_APP",
        "CLOSE",
        "TEST_OPEN",
        "TEST_PROTECTED",
        "CONTROL_AUDIO",
        "CONTROL_DISPLAY",
        "CONTROL_INPUT_JOYSTICK",
        "CONTROL_INPUT_MEDIA_RECORDING",
        "CONTROL_INPUT_MEDIA_PLAYBACK",
        "CONTROL_INPUT_TV",
        "CONTROL_POWER",
        "READ_APP_STATUS",
        "READ_CURRENT_CHANNEL",
        "READ_INPUT_DEVICE_LIST",
        "READ_NETWORK_STATE",
        "READ_RUNNING_APPS",
        "READ_TV_CHANNEL_LIST",
        "WRITE_NOTIFICATION_TOAST",
        "READ_POWER_STATE",
        "READ_COUNTRY_INFO",
        "CONTROL_INPUT_TEXT",
        "CONTROL_MOUSE_AND_KEYBOARD",
        "READ_INSTALLED_APPS"
    ]

    static func makeRegisterPayload(id: String, clientKey: String?) -> [String: Any] {
        var payload: [String: Any] = [
            "forcePairing": false,
            "pairingType": "PROMPT",
            "manifest": [
                "manifestVersion": 1,
                "appVersion": "1.0.0",
                "signed": [
                    "created": "20261223",
                    "appId": "com.alanicolas.controletv",
                    "vendorId": "com.alanicolas",
                    "localizedAppNames": [
                        "": "Controle TV",
                        "pt-BR": "Controle TV"
                    ],
                    "localizedVendorNames": [
                        "": "Controle TV"
                    ],
                    "permissions": manifestPermissions,
                    "serial": "2f930e2d2cfe083771f68e4fe7bb07"
                ],
                "permissions": manifestPermissions
            ]
        ]
        if let clientKey, !clientKey.isEmpty {
            payload["client-key"] = clientKey
        }
        return [
            "type": "register",
            "id": id,
            "payload": payload
        ]
    }

    static func makeRequestPayload(id: String, uri: String, payload: [String: Any]? = nil) -> [String: Any] {
        var msg: [String: Any] = [
            "type": "request",
            "id": id,
            "uri": uri
        ]
        if let payload {
            msg["payload"] = payload
        }
        return msg
    }

    static func makeHelloPayload(id: String) -> [String: Any] {
        [
            "id": id,
            "type": "hello",
            "payload": [
                "sdkVersion": "1.1.0",
                "deviceModel": "iPhone",
                "OSVersion": "iOS",
                "resolution": "1179x2556",
                "appId": "com.alanicolas.controletv",
                "appName": "Controle TV",
                "appRegion": "pt-BR"
            ]
        ]
    }

    private func sendRegisterIfNeeded() {
        guard !registerSentForSocket else { return }
        registerSentForSocket = true
        registerRequestId = nextRequestId(prefix: "reg")
        let reg = Self.makeRegisterPayload(id: registerRequestId, clientKey: clientKey)
        sendJSON(reg)
    }

    static func extractClientKey(from message: [String: Any]) -> String? {
        guard (message["type"] as? String) == "registered",
              let payload = message["payload"] as? [String: Any],
              let key = payload["client-key"] as? String,
              !key.isEmpty else {
            return nil
        }
        return key
    }

    static func makePointerButtonFrame(name: String) -> String {
        "type:button\nname:\(name)\n\n"
    }

    static func makePointerMoveFrame(dx: Int, dy: Int, down: Bool = false) -> String {
        "type:move\ndx:\(dx)\ndy:\(dy)\ndown:\(down ? 1 : 0)\n\n"
    }

    static func makePointerClickFrame() -> String {
        "type:click\n\n"
    }

    static func makePointerScrollFrame(dx: Int, dy: Int) -> String {
        "type:scroll\ndx:\(dx)\ndy:\(dy)\n\n"
    }

    static func pointerButtonName(for key: RemoteKey) -> String? {
        switch key {
        case .up: return "UP"
        case .down: return "DOWN"
        case .left: return "LEFT"
        case .right: return "RIGHT"
        case .enter: return "ENTER"
        case .back: return "BACK"
        case .home: return "HOME"
        case .menu: return "MENU"
        case .exit: return "EXIT"
        case .info: return "INFO"
        case .num0: return "0"
        case .num1: return "1"
        case .num2: return "2"
        case .num3: return "3"
        case .num4: return "4"
        case .num5: return "5"
        case .num6: return "6"
        case .num7: return "7"
        case .num8: return "8"
        case .num9: return "9"
        default: return nil
        }
    }

    // MARK: - Connection Lifecycle

    func connect() {
        didFallbackToInsecure = false
        openMainSocket(secure: true)
    }

    func disconnect() {
        intentionalDisconnect = true
        pingTask?.cancel()
        pingTask = nil
        receiveTask?.cancel()
        receiveTask = nil
        pointerSocket?.cancel(with: .goingAway, reason: nil)
        pointerSocket = nil
        mainSocket?.cancel(with: .goingAway, reason: nil)
        mainSocket = nil
        session?.invalidateAndCancel()
        session = nil
        pendingRequests.removeAll()
        state = .disconnected
    }

    private func openMainSocket(secure: Bool) {
        disconnect()
        intentionalDisconnect = false
        guard let url = Self.buildWebSocketURL(ip: device.ipAddress, secure: secure) else {
            state = .failed("Endereço IP inválido.")
            return
        }

        state = .connecting

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 8
        config.waitsForConnectivity = false

        let newSession = URLSession(configuration: config, delegate: tlsDelegate, delegateQueue: nil)
        self.session = newSession

        let task = newSession.webSocketTask(with: url)
        self.mainSocket = task
        task.resume()

        startReceiveLoop(task: task, secure: secure)
        startPingLoop(task: task)

        // Connect SDK flow: SSAP "hello" first; "register" is sent when the TV answers hello
        // (or after a short timeout if the TV does not answer).
        helloRequestId = nextRequestId(prefix: "hello")
        registerSentForSocket = false
        sendJSON(Self.makeHelloPayload(id: helloRequestId))
        let helloID = helloRequestId
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard let self, self.mainSocket === task, self.helloRequestId == helloID else { return }
            self.sendRegisterIfNeeded()
        }
    }

    private func startReceiveLoop(task: URLSessionWebSocketTask, secure: Bool) {
        receiveTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    let msg = try await task.receive()
                    guard let self else { return }
                    switch msg {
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
                        self.openMainSocket(secure: false)
                    } else if self.state.isConnected && !self.intentionalDisconnect {
                        self.handleSilentDrop()
                    } else if case .connecting = self.state {
                        self.handleConnectFailure()
                    } else if case .disconnected = self.state {
                        // ignore
                    } else {
                        self.state = .failed("Não foi possível conectar à TV LG.")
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
                guard !Task.isCancelled, let self, self.mainSocket === task else { return }
                guard self.state.isConnected else { continue }
                let alive = await WebSocketKeepAlive.ping(task)
                guard !Task.isCancelled, self.mainSocket === task else { return }
                if !alive {
                    self.handleSilentDrop()
                    return
                }
            }
        }
    }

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
            state = .failed("Não foi possível conectar à TV LG.")
        }
    }

    private func scheduleReconnect(after seconds: Double) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard let self, !self.intentionalDisconnect else { return }
            if case .disconnected = self.state { self.connect() }
        }
    }

    func verifyConnectionOrReconnect() {
        guard let task = mainSocket, state.isConnected else {
            switch state {
            case .connected, .connecting, .pairing: break
            default: connect()
            }
            return
        }
        Task { @MainActor [weak self] in
            let alive = await WebSocketKeepAlive.ping(task, timeout: 2.5)
            guard let self, self.mainSocket === task else { return }
            if !alive { self.handleSilentDrop() }
        }
    }

    private func enqueueCommand(_ command: @escaping () -> Void) {
        if pendingCommands.count < 8 { pendingCommands.append(command) }
    }

    private func flushPendingCommands() {
        guard !pendingCommands.isEmpty else { return }
        let commands = pendingCommands
        pendingCommands.removeAll()
        for command in commands { command() }
    }

    private func handleIncomingText(_ text: String) {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = json["type"] as? String else {
            return
        }

        let id = json["id"] as? String
        let payload = json["payload"] as? [String: Any]

        switch type {
        case "hello":
            sendRegisterIfNeeded()

        case "registered":
            if let key = Self.extractClientKey(from: json) {
                self.clientKey = key
                onTokenReceived?(key)
            }
            state = .connected
            consecutiveConnectFailures = 0
            bootstrapConnectedState()
            flushPendingCommands()

        case "response":
            if id == registerRequestId, (payload?["pairingType"] as? String) == "PROMPT" {
                state = .pairing("Olhe para a tela da TV LG e clique em Permitir.")
                return
            }
            guard let id, let uri = pendingRequests.removeValue(forKey: id) else { return }
            handleResponse(uri: uri, payload: payload)

        case "error":
            if id == helloRequestId {
                sendRegisterIfNeeded()
                return
            }
            if id == registerRequestId {
                state = .failed("Pareamento recusado na TV LG. Tente novamente.")
            }

        default:
            break
        }
    }

    private func bootstrapConnectedState() {
        sendSSAP(uri: "ssap://audio/getVolume")
        sendSSAP(uri: "ssap://tv/getExternalInputList")
        sendSSAP(uri: "ssap://com.webos.service.networkinput/getPointerInputSocket")
    }

    private func handleResponse(uri: String, payload: [String: Any]?) {
        guard let payload else { return }

        switch uri {
        case "ssap://audio/getVolume":
            let volume = (payload["volume"] as? Int)
                ?? ((payload["volumeStatus"] as? [String: Any])?["volume"] as? Int)
            let muted = (payload["muted"] as? Bool)
                ?? ((payload["volumeStatus"] as? [String: Any])?["muteStatus"] as? Bool)
            if let muted { self.isMuted = muted }
            onVolumeUpdate?(volume, muted)

        case "ssap://tv/getExternalInputList":
            if let devices = payload["devices"] as? [[String: Any]] {
                let inputs = devices.compactMap { item -> TVInputSource? in
                    guard let id = item["id"] as? String,
                          let label = item["label"] as? String else { return nil }
                    return TVInputSource(
                        id: id,
                        label: label,
                        appId: item["appId"] as? String,
                        connected: (item["connected"] as? Bool) ?? false
                    )
                }
                onInputsUpdate?(inputs)
            }

        case "ssap://com.webos.service.networkinput/getPointerInputSocket":
            if let socketPath = payload["socketPath"] as? String,
               let url = URL(string: socketPath) {
                openPointerSocket(url: url)
            }

        default:
            break
        }
    }

    private func openPointerSocket(url: URL) {
        pointerSocket?.cancel(with: .goingAway, reason: nil)
        guard let session else { return }
        let socket = session.webSocketTask(with: url)
        self.pointerSocket = socket
        socket.resume()
    }

    // MARK: - Commands

    func sendKey(_ key: RemoteKey) {
        if key == .power {
            if state.isConnected {
                sendSSAP(retryKey: key, uri: "ssap://system/turnOff")
            } else if let mac = device.macAddress, !mac.isEmpty {
                _ = try? WakeOnLAN.wake(macAddress: mac, ipAddress: device.ipAddress)
            }
            return
        }

        if !state.isConnected {
            if key != .power {
                enqueueCommand { [weak self] in self?.sendKey(key) }
            }
            switch state {
            case .disconnected, .failed: connect()
            default: break
            }
            return
        }

        switch key {
        case .volumeUp:
            sendSSAP(retryKey: key, uri: "ssap://audio/volumeUp")
            refreshVolumeSoon()
        case .volumeDown:
            sendSSAP(retryKey: key, uri: "ssap://audio/volumeDown")
            refreshVolumeSoon()
        case .mute:
            isMuted.toggle()
            sendSSAP(retryKey: key, uri: "ssap://audio/setMute", payload: ["mute": isMuted])
            onVolumeUpdate?(nil, isMuted)
        case .channelUp:
            sendSSAP(retryKey: key, uri: "ssap://tv/channelUp")
        case .channelDown:
            sendSSAP(retryKey: key, uri: "ssap://tv/channelDown")
        case .play, .playPause:
            sendSSAP(retryKey: key, uri: "ssap://media.controls/play")
        case .pause:
            sendSSAP(retryKey: key, uri: "ssap://media.controls/pause")
        case .stop:
            sendSSAP(retryKey: key, uri: "ssap://media.controls/stop")
        case .rewind:
            sendSSAP(retryKey: key, uri: "ssap://media.controls/rewind")
        case .fastForward:
            sendSSAP(retryKey: key, uri: "ssap://media.controls/fastForward")
        case .source:
            sendSSAP(retryKey: key, uri: "ssap://tv/getExternalInputList")
        default:
            if let buttonName = Self.pointerButtonName(for: key) {
                sendPointerFrame(Self.makePointerButtonFrame(name: buttonName), retry: { [weak self] in self?.sendKey(key) })
            }
        }
    }

    func sendText(_ text: String) {
        guard !text.isEmpty else { return }
        if !state.isConnected { connect(); return }
        sendSSAP(uri: "ssap://com.webos.service.ime/insertText", payload: [
            "text": text,
            "replace": 0
        ])
    }

    func sendEnter() {
        guard state.isConnected else { return }
        sendSSAP(uri: "ssap://com.webos.service.ime/sendEnterKey")
    }

    func sendBackspace() {
        guard state.isConnected else { return }
        sendSSAP(uri: "ssap://com.webos.service.ime/deleteCharacters", payload: ["count": 1])
    }

    func launchApp(_ app: StreamingApp) {
        if !state.isConnected { connect(); return }
        sendSSAP(uri: "ssap://system.launcher/launch", payload: ["id": app.lgAppId])
    }

    func switchInput(_ input: TVInputSource) {
        if !state.isConnected { connect(); return }
        sendSSAP(uri: "ssap://tv/switchInput", payload: ["inputId": input.id])
    }

    func moveCursor(dx: Int, dy: Int) {
        guard state.isConnected else { return }
        sendPointerFrame(Self.makePointerMoveFrame(dx: dx, dy: dy, down: false))
    }

    func clickCursor() {
        guard state.isConnected else { return }
        sendPointerFrame(Self.makePointerClickFrame())
    }

    func scrollCursor(dx: Int, dy: Int) {
        guard state.isConnected else { return }
        sendPointerFrame(Self.makePointerScrollFrame(dx: dx, dy: dy))
    }

    private func refreshVolumeSoon() {
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard let self else { return }
            self.sendSSAP(uri: "ssap://audio/getVolume")
        }
    }

    private func nextRequestId(prefix: String = "req") -> String {
        requestCounter += 1
        return "\(prefix)_\(requestCounter)"
    }

    private func sendSSAP(retryKey: RemoteKey? = nil, uri: String, payload: [String: Any]? = nil) {
        let id = nextRequestId()
        pendingRequests[id] = uri
        let retry: (() -> Void)? = retryKey.map { k in { [weak self] in self?.sendKey(k) } }
        sendJSON(Self.makeRequestPayload(id: id, uri: uri, payload: payload), retry: retry)
    }

    private func sendJSON(_ object: [String: Any], retry: (() -> Void)? = nil) {
        guard let socket = mainSocket,
              let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else {
            return
        }
        socket.send(.string(text)) { [weak self] error in
            if error != nil {
                Task { @MainActor [weak self] in
                    guard let self, self.mainSocket === socket else { return }
                    if let retry { self.enqueueCommand { retry() } }
                    self.onCommandSendFailed?()
                    self.handleSilentDrop()
                }
            }
        }
    }

    private func sendPointerFrame(_ frame: String, retry: (() -> Void)? = nil) {
        guard let pointerSocket else {
            sendSSAP(uri: "ssap://com.webos.service.networkinput/getPointerInputSocket")
            return
        }
        pointerSocket.send(.string(frame)) { [weak self] error in
            if error != nil {
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.pointerSocket = nil
                    if let retry { self.enqueueCommand { retry() } }
                    self.sendSSAP(uri: "ssap://com.webos.service.networkinput/getPointerInputSocket")
                }
            }
        }
    }
}
