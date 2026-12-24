import Foundation

@MainActor
final class LGTVController: TVController {
    var onStateChange: ((TVConnectionState) -> Void)?
    var onTokenReceived: ((String) -> Void)?
    var onVolumeUpdate: ((Int?, Bool?) -> Void)?
    var onInputsUpdate: (([TVInputSource]) -> Void)?

    var onMACReceived: ((String) -> Void)?
    var onNetworkIdReceived: ((String) -> Void)?

    private let device: TVDevice
    private let ports: TVPorts
    private let timing: TVWakeTiming
    private let sendWakePacket: (String, String) -> Void
    private var clientKey: String?
    private var macAddress: String?
    private let tlsDelegate: LocalNetworkTLSDelegate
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

    private var receivedMessage = false
    private var pending = PendingCommandQueue()
    /// Button frames waiting for the pointer socket the TV opens after registration.
    private var pendingPointerFrames: [String] = []
    private var pointerRequestId: String?
    private var playbackRequestId: String?
    /// Last known playback. Starts as playing, since pausing is what people usually reach for first.
    private var isPlaying = true
    private var wiredIsConnected = false
    private var wakeTask: Task<Void, Never>?
    var onCommandSendFailed: (() -> Void)?
    private var retryTask: Task<Void, Never>?
    private var retriesLeft = 0
    /// Not every TV answers pings, so silence only means a dead connection on one that has answered before.
    private var answersPings = false
    var onTextInputEvent: ((TVTextInputEvent) -> Void)?
    /// Id of the registerRemoteKeyboard subscription on the current socket.
    private var imeSubscriptionId: String?
    /// Text this app believes is in the TV's focused field, for live typing.
    private var fieldText = ""
    private var fieldTextKnown = false
    /// Serializes live edits so a deletion always reaches the TV before the insertion that follows it.
    private var textEditChain: Task<Void, Never>?

    init(
        device: TVDevice,
        ports: TVPorts = TVPorts(secure: 3001, insecure: 3000),
        timing: TVWakeTiming = TVWakeTiming(),
        sendWakePacket: @escaping (String, String) -> Void = { mac, ip in _ = try? WakeOnLAN.wake(macAddress: mac, ipAddress: ip) }
    ) {
        self.device = device
        self.tlsDelegate = LocalNetworkTLSDelegate(pinKey: device.id.uuidString)
        self.ports = ports
        self.timing = timing
        self.sendWakePacket = sendWakePacket
        self.clientKey = device.authToken
        self.macAddress = device.macAddress
    }

    // MARK: - Static Protocol Helpers (Unit Tested)

    static func buildWebSocketURL(ip: String, secure: Bool, port: Int? = nil) -> URL? {
        let scheme = secure ? "wss" : "ws"
        let port = port ?? (secure ? 3001 : 3000)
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

    static func extractNetworkId(from hello: [String: Any]) -> String? {
        guard let uuid = (hello["payload"] as? [String: Any])?["deviceUUID"] as? String, !uuid.isEmpty else { return nil }
        return uuid.lowercased()
    }

    /// What to do on Play/Pause, given the players reported by `getForegroundAppInfo`. Nil when unknown.
    static func shouldPause(players: [[String: Any]]) -> Bool? {
        let states = players.compactMap { ($0["playState"] as? String)?.lowercased() }
        if states.contains("playing") { return true }
        if states.contains("paused") || states.contains("stopped") { return false }
        return nil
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
        retriesLeft = timing.retries
        didFallbackToInsecure = false
        openMainSocket(secure: true)
    }

    func disconnect() {
        wakeTask?.cancel()
        wakeTask = nil
        retriesLeft = 0
        pending.removeAll()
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
        pointerSocket?.cancel(with: .goingAway, reason: nil)
        pointerSocket = nil
        mainSocket?.cancel(with: .goingAway, reason: nil)
        mainSocket = nil
        session?.invalidateAndCancel()
        session = nil
        pendingRequests.removeAll()
        pendingPointerFrames.removeAll()
        pointerRequestId = nil
        playbackRequestId = nil
        imeSubscriptionId = nil
    }

    private func openMainSocket(secure: Bool) {
        teardownSocket()
        receivedMessage = false
        guard let url = Self.buildWebSocketURL(
            ip: device.ipAddress, secure: secure, port: secure ? ports.secure : ports.insecure
        ) else {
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
                    guard let self, self.mainSocket === task else { return }
                    self.receivedMessage = true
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
                    guard let self, !Task.isCancelled, self.mainSocket === task else { return }
                    if LocalNetworkTLSDelegate.consumeRejection(for: self.device.id.uuidString) {
                        self.connectionLost("O certificado desta TV mudou. Por segurança a conexão foi bloqueada.")
                    } else if case .pairing = self.state {
                        self.connectionLost("A TV LG não autorizou a conexão. Tente novamente.")
                    } else if secure, !self.didFallbackToInsecure, LocalNetworkTLSDelegate.allowsInsecureFallback(
                        storedPin: LocalNetworkTLSDelegate.storedPin(for: self.device.id.uuidString),
                        receivedMessage: self.receivedMessage
                    ) {
                        self.didFallbackToInsecure = true
                        self.openMainSocket(secure: false)
                    } else {
                        self.connectionLost("Não foi possível conectar à TV LG.", retry: true)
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
                guard !Task.isCancelled, let self, self.mainSocket === task else { return }
                if self.state.isConnected { await self.checkAlive(task) }
            }
        }
    }

    private func checkAlive(_ task: URLSessionWebSocketTask) async {
        if await WebSocketKeepAlive.ping(task, timeout: timing.pongTimeout) {
            if mainSocket === task { answersPings = true }
        } else if mainSocket === task, state.isConnected, answersPings {
            connectionLost("Não foi possível conectar à TV LG.", retry: true)
        }
    }

    func verifyConnection() {
        guard state.isConnected, let task = mainSocket else { return }
        Task { [weak self] in await self?.checkAlive(task) }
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
            if let uuid = Self.extractNetworkId(from: json) {
                if let expected = device.networkId, expected != uuid {
                    connectionLost("Outra TV está usando o endereço \(device.ipAddress).")
                    return
                }
                onNetworkIdReceived?(uuid)
            }
            sendRegisterIfNeeded()

        case "registered":
            if let key = Self.extractClientKey(from: json) {
                self.clientKey = key
                onTokenReceived?(key)
            }
            tlsDelegate.commitPin()
            retriesLeft = timing.retries
            state = .connected
            bootstrapConnectedState()
            pending.drain().forEach { $0() }

        case "response":
            if id == registerRequestId, (payload?["pairingType"] as? String) == "PROMPT" {
                state = .pairing("Olhe para a tela da TV LG e clique em Permitir.")
                return
            }
            if id == pointerRequestId { pointerRequestId = nil }
            if let id, id == imeSubscriptionId {
                handleIMEUpdate(payload)
                return
            }
            guard let id, let uri = pendingRequests.removeValue(forKey: id) else { return }
            if uri == "ssap://com.webos.media/getForegroundAppInfo" {
                let players = payload?["foregroundAppInfo"] as? [[String: Any]] ?? []
                finishToggle(requestId: id, pause: Self.shouldPause(players: players))
                return
            }
            handleResponse(uri: uri, payload: payload)

        case "subscribed":
            if let id, id == imeSubscriptionId { handleIMEUpdate(payload) }

        case "error":
            if id == helloRequestId {
                sendRegisterIfNeeded()
                return
            }
            if id == registerRequestId {
                connectionLost("Pareamento recusado na TV LG. Tente novamente.")
                return
            }
            if let id {
                pendingRequests.removeValue(forKey: id)
                finishToggle(requestId: id, pause: nil)
                if id == pointerRequestId {
                    pointerRequestId = nil
                    pendingPointerFrames.removeAll()
                }
            }

        default:
            break
        }
    }

    private func bootstrapConnectedState() {
        sendSSAP(uri: "ssap://audio/getVolume")
        sendSSAP(uri: "ssap://tv/getExternalInputList")
        requestPointerSocket()
        subscribeRemoteKeyboard()
        if (macAddress ?? "").isEmpty {
            sendSSAP(uri: "ssap://com.webos.service.connectionmanager/getStatus")
            sendSSAP(uri: "ssap://com.webos.service.connectionmanager/getinfo")
        }
    }

    /// Tells us when a text field gets focus on the TV. Sent again on every new connection.
    private func subscribeRemoteKeyboard() {
        let id = nextRequestId(prefix: "ime")
        imeSubscriptionId = id
        fieldText = ""
        fieldTextKnown = false
        sendJSON([
            "id": id,
            "type": "subscribe",
            "uri": "ssap://com.webos.service.ime/registerRemoteKeyboard",
            "payload": ["subscribe": true]
        ])
    }

    private func handleIMEUpdate(_ payload: [String: Any]?) {
        guard let event = TVTextInputParser.lg(payload: payload) else { return }
        if event.kind == .began {
            if let text = event.text {
                fieldText = text
                fieldTextKnown = true
            } else {
                fieldText = ""
                fieldTextKnown = false
            }
        } else {
            fieldText = ""
            fieldTextKnown = false
        }
        onTextInputEvent?(event)
    }

    private func requestPointerSocket() {
        guard pointerRequestId == nil else { return }
        pointerRequestId = sendSSAP(uri: "ssap://com.webos.service.networkinput/getPointerInputSocket")
    }

    /// Picks the MAC of the adapter in use from `connectionmanager/getinfo`.
    static func extractMAC(from payload: [String: Any], wiredIsConnected: Bool) -> String? {
        func mac(_ key: String) -> String? {
            guard let raw = (payload[key] as? [String: Any])?["macAddress"] as? String,
                  let bytes = WakeOnLAN.parseMAC(raw), bytes.contains(where: { $0 != 0 }) else { return nil }
            return raw.uppercased()
        }
        let wired = mac("wiredInfo"), wifi = mac("wifiInfo")
        return wiredIsConnected ? (wired ?? wifi) : (wifi ?? wired)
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

        case "ssap://com.webos.service.connectionmanager/getStatus":
            wiredIsConnected = ((payload["wired"] as? [String: Any])?["state"] as? String) == "connected"

        case "ssap://com.webos.service.connectionmanager/getinfo":
            if let mac = Self.extractMAC(from: payload, wiredIsConnected: wiredIsConnected) {
                macAddress = mac
                onMACReceived?(mac)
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
        // URLSession holds these until the handshake completes.
        let frames = pendingPointerFrames
        pendingPointerFrames.removeAll()
        frames.forEach { sendPointerFrame($0) }
    }

    // MARK: - Commands

    func sendKey(_ key: RemoteKey) {
        if key == .power {
            pressPower()
            return
        }
        whenConnected { [weak self] in self?.sendConnectedKey(key) }
    }

    /// webOS has no toggle command: ask what is playing, then send play or pause.
    private func togglePlayback() {
        guard playbackRequestId == nil else { return }
        let id = sendSSAP(uri: "ssap://com.webos.media/getForegroundAppInfo")
        playbackRequestId = id
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            self?.finishToggle(requestId: id, pause: nil)
        }
    }

    /// Older firmware does not report playback; alternate from the last command sent instead.
    private func finishToggle(requestId: String?, pause: Bool?) {
        guard let requestId, requestId == playbackRequestId else { return }
        playbackRequestId = nil
        setPlaying(!(pause ?? isPlaying))
    }

    private func setPlaying(_ playing: Bool) {
        isPlaying = playing
        sendSSAP(uri: playing ? "ssap://media.controls/play" : "ssap://media.controls/pause")
    }

    private func pressPower() {
        if state.isConnected {
            sendSSAP(uri: "ssap://system/turnOff")
            return
        }
        if case .pairing = state { return }
        guard wakeTask == nil else { return }
        startWaking(mac: macAddress)
    }

    private func sendConnectedKey(_ key: RemoteKey) {
        switch key {
        case .volumeUp:
            sendSSAP(uri: "ssap://audio/volumeUp")
            refreshVolumeSoon()
        case .volumeDown:
            sendSSAP(uri: "ssap://audio/volumeDown")
            refreshVolumeSoon()
        case .mute:
            isMuted.toggle()
            sendSSAP(uri: "ssap://audio/setMute", payload: ["mute": isMuted])
            onVolumeUpdate?(nil, isMuted)
        case .channelUp:
            sendSSAP(uri: "ssap://tv/channelUp")
        case .channelDown:
            sendSSAP(uri: "ssap://tv/channelDown")
        case .playPause:
            togglePlayback()
        case .play:
            setPlaying(true)
        case .pause:
            setPlaying(false)
        case .stop:
            sendSSAP(uri: "ssap://media.controls/stop")
        case .rewind:
            sendSSAP(uri: "ssap://media.controls/rewind")
        case .fastForward:
            sendSSAP(uri: "ssap://media.controls/fastForward")
        case .source:
            sendSSAP(uri: "ssap://tv/getExternalInputList")
        default:
            if let buttonName = Self.pointerButtonName(for: key) {
                sendPointerFrame(Self.makePointerButtonFrame(name: buttonName))
            }
        }
    }

    func sendText(_ text: String) {
        guard !text.isEmpty else { return }
        whenConnected { [weak self] in
            guard let self else { return }
            self.fieldText = self.fieldTextKnown ? self.fieldText + text : text
            self.sendSSAP(uri: "ssap://com.webos.service.ime/insertText", payload: [
                "text": text,
                "replace": 0
            ])
        }
    }

    func sendEnter() {
        guard state.isConnected else { return }
        sendSSAP(uri: "ssap://com.webos.service.ime/sendEnterKey")
    }

    func sendBackspace() -> Bool {
        guard state.isConnected else { return true }
        if !fieldText.isEmpty { fieldText.removeLast() }
        sendSSAP(uri: "ssap://com.webos.service.ime/deleteCharacters", payload: ["count": 1])
        return true
    }

    /// Live typing: rewrites only what changed since the last text this app put in the field.
    /// When the field's contents are unknown, the whole text is replaced instead.
    func setFieldText(_ text: String) {
        whenConnected { [weak self] in
            guard let self else { return }
            if self.fieldTextKnown {
                let edit = TVTextEdit.between(self.fieldText, text)
                guard !edit.isEmpty else { return }
                if edit.deleteCount > 0 {
                    self.enqueueTextEdit(uri: "ssap://com.webos.service.ime/deleteCharacters", payload: ["count": edit.deleteCount])
                }
                if !edit.insert.isEmpty {
                    self.enqueueTextEdit(uri: "ssap://com.webos.service.ime/insertText", payload: ["text": edit.insert, "replace": 0])
                }
            } else {
                self.enqueueTextEdit(uri: "ssap://com.webos.service.ime/insertText", payload: ["text": text, "replace": 1])
            }
            self.fieldText = text
            self.fieldTextKnown = true
        }
    }

    func submitText() {
        guard state.isConnected else { return }
        sendSSAP(uri: "ssap://com.webos.service.ime/sendEnterKey")
        fieldText = ""
        fieldTextKnown = false
    }

    private func enqueueTextEdit(uri: String, payload: [String: Any]) {
        let previous = textEditChain
        textEditChain = Task { @MainActor [weak self] in
            await previous?.value
            guard let self, self.state.isConnected else { return }
            let id = self.nextRequestId()
            self.pendingRequests[id] = uri
            guard let socket = self.mainSocket,
                  let data = try? JSONSerialization.data(withJSONObject: Self.makeRequestPayload(id: id, uri: uri, payload: payload)),
                  let text = String(data: data, encoding: .utf8) else { return }
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                socket.send(.string(text)) { _ in continuation.resume() }
            }
        }
    }

    func launchApp(_ app: StreamingApp) {
        whenConnected { [weak self] in
            self?.sendSSAP(uri: "ssap://system.launcher/launch", payload: ["id": app.lgAppId])
        }
    }

    func switchInput(_ input: TVInputSource) {
        whenConnected { [weak self] in
            self?.sendSSAP(uri: "ssap://tv/switchInput", payload: ["inputId": input.id])
        }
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

    @discardableResult
    private func sendSSAP(uri: String, payload: [String: Any]? = nil) -> String {
        let id = nextRequestId()
        pendingRequests[id] = uri
        // Reads are repeated on reconnect anyway; power must never be replayed.
        let isCommand = !uri.contains("/get") && uri != "ssap://system/turnOff"
        sendJSON(
            Self.makeRequestPayload(id: id, uri: uri, payload: payload),
            retry: isCommand ? { [weak self] in _ = self?.sendSSAP(uri: uri, payload: payload) } : nil
        )
        return id
    }

    private func sendJSON(_ object: [String: Any], retry: (() -> Void)? = nil) {
        guard let socket = mainSocket,
              let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else {
            return
        }
        socket.send(.string(text)) { [weak self] error in
            guard error != nil else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let retry { self.pending.enqueue(retry); self.onCommandSendFailed?() }
                guard self.mainSocket === socket, self.state.isConnected else { return }
                self.connectionLost("Não foi possível conectar à TV LG.", retry: true)
            }
        }
    }

    /// Button presses wait for the pointer socket; cursor movement is only useful live.
    private func sendPointerFrame(_ frame: String) {
        guard let socket = pointerSocket else {
            if !frame.hasPrefix("type:move"), pendingPointerFrames.count < PendingCommandQueue.limit {
                pendingPointerFrames.append(frame)
            }
            requestPointerSocket()
            return
        }
        socket.send(.string(frame)) { [weak self] error in
            if error != nil {
                Task { @MainActor [weak self] in
                    guard let self, self.state.isConnected else { return }
                    if self.pointerSocket === socket { self.pointerSocket = nil }
                    self.sendPointerFrame(frame)
                }
            }
        }
    }

    /// Keeps trying to connect while the TV boots, without ever replaying the power key.
    private func startWaking(mac: String?) {
        wakeTask?.cancel()
        // A live attempt can finish; anything else is a dead socket that would block the retries.
        if state != .connecting { teardownSocket() }
        state = .connecting
        let hasMAC = !(mac ?? "").isEmpty
        wakeTask = Task { [weak self] in
            let deadline = Date().addingTimeInterval(min(self?.timing.wakeTimeout ?? 0, hasMAC ? .infinity : 10))
            while !Task.isCancelled, Date() < deadline {
                guard let self else { return }
                if self.state.isConnected { self.wakeTask = nil; return }
                if case .pairing = self.state, self.mainSocket != nil { self.wakeTask = nil; return }
                if let mac, !mac.isEmpty { self.sendWakePacket(mac, self.device.ipAddress) }
                if self.mainSocket == nil {
                    self.didFallbackToInsecure = false
                    self.openMainSocket(secure: true)
                }
                try? await Task.sleep(nanoseconds: UInt64(self.timing.wakeInterval * 1_000_000_000))
            }
            guard let self, !Task.isCancelled else { return }
            self.wakeTask = nil
            if !self.state.isConnected {
                self.teardownSocket()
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
                guard !Task.isCancelled, let self, self.mainSocket == nil else { return }
                self.didFallbackToInsecure = false
                self.openMainSocket(secure: true)
            }
        } else {
            state = .failed(message)
        }
    }
}
