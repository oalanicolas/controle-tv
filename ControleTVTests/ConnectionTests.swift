import Network
import XCTest
@testable import ControleTV

/// Minimal WebSocket server standing in for a TV. Records every text frame it receives.
@MainActor
final class MockTV {
    private var listener: NWListener?
    private var connections: [NWConnection] = []
    private(set) var messages: [[String: Any]] = []
    private(set) var rawTexts: [String] = []
    private(set) var connectionCount = 0
    private(set) var port = 0
    var onConnect: ((@escaping ([String: Any]) -> Void) -> Void)?
    var onMessage: (([String: Any], @escaping ([String: Any]) -> Void) -> Void)?

    func start(port requested: Int? = nil) async throws {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.defaultProtocolStack.applicationProtocols.insert(NWProtocolWebSocket.Options(), at: 0)
        let requestedPort = requested.flatMap { NWEndpoint.Port(rawValue: UInt16($0)) } ?? .any
        let listener = try NWListener(using: params, on: requestedPort)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] conn in
            MainActor.assumeIsolated { self?.accept(conn) }
        }
        listener.start(queue: .main)
        for _ in 0..<100 where (listener.port?.rawValue ?? 0) == 0 || listener.state != .ready {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        port = Int(listener.port?.rawValue ?? 0)
    }

    func stop() {
        connections.forEach { $0.cancel() }
        connections = []
        listener?.cancel()
        listener = nil
    }

    private func accept(_ conn: NWConnection) {
        connections.append(conn)
        connectionCount += 1
        let send: ([String: Any]) -> Void = { object in
            let data = try? JSONSerialization.data(withJSONObject: object)
            let context = NWConnection.ContentContext(
                identifier: "text", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)]
            )
            conn.send(content: data, contentContext: context, completion: .idempotent)
        }
        conn.stateUpdateHandler = { [weak self] state in
            if case .ready = state { MainActor.assumeIsolated { self?.onConnect?(send) } }
        }
        conn.start(queue: .main)
        receive(conn, send)
    }

    private func receive(_ conn: NWConnection, _ send: @escaping ([String: Any]) -> Void) {
        conn.receiveMessage { [weak self] data, _, _, error in
            MainActor.assumeIsolated {
                guard let self, error == nil, let data, !data.isEmpty else { return }
                if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    self.messages.append(object)
                    self.onMessage?(object, send)
                } else {
                    self.rawTexts.append(String(decoding: data, as: UTF8.self))
                }
                self.receive(conn, send)
            }
        }
    }

    // MARK: Inspection

    func count(type: String) -> Int { messages.filter { ($0["type"] as? String) == type }.count }

    func requests(_ uri: String) -> Int { messages.filter { ($0["uri"] as? String) == uri }.count }

    var samsungKeys: [String] {
        messages.compactMap { $0["params"] as? [String: Any] }
            .filter { ($0["TypeOfRemote"] as? String) == "SendRemoteKey" }
            .compactMap { $0["DataOfCmd"] as? String }
    }

    var samsungTexts: [String] {
        messages.compactMap { $0["params"] as? [String: Any] }
            .filter { ($0["TypeOfRemote"] as? String) == "SendInputString" }
            .compactMap { ($0["Cmd"] as? String).flatMap { Data(base64Encoded: $0) } }
            .map { String(decoding: $0, as: UTF8.self) }
    }

    // MARK: Behaviors

    func behaveAsLG(pairingDelay: TimeInterval = 0, uuid: String? = nil, playState: String? = nil) {
        onMessage = { [weak self] msg, send in
            let id = msg["id"] as? String ?? ""
            let payload = msg["payload"] as? [String: Any]
            switch (msg["type"] as? String, msg["uri"] as? String) {
            case ("hello", _):
                send(["type": "hello", "id": id, "payload": uuid.map { ["deviceUUID": $0] } ?? [:]])
            case ("register", _):
                if payload?["client-key"] != nil {
                    send(["type": "registered", "id": id, "payload": ["client-key": "saved"]])
                } else {
                    send(["type": "response", "id": id, "payload": ["pairingType": "PROMPT"]])
                    DispatchQueue.main.asyncAfter(deadline: .now() + pairingDelay) {
                        send(["type": "registered", "id": id, "payload": ["client-key": "new"]])
                    }
                }
            case (_, "ssap://com.webos.service.networkinput/getPointerInputSocket"):
                let port = self?.port ?? 0
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    send(["type": "response", "id": id, "payload": ["socketPath": "ws://127.0.0.1:\(port)/pointer"]])
                }
            case (_, "ssap://com.webos.media/getForegroundAppInfo"):
                if let playState {
                    send(["type": "response", "id": id, "payload": ["foregroundAppInfo": [["appId": "netflix", "playState": playState]]]])
                } else {
                    send(["type": "error", "id": id, "error": "404 no such service"])
                }
            case (_, "ssap://com.webos.service.connectionmanager/getStatus"):
                send(["type": "response", "id": id, "payload": ["wired": ["state": "disconnected"]]])
            case (_, "ssap://com.webos.service.connectionmanager/getinfo"):
                send(["type": "response", "id": id, "payload": [
                    "wiredInfo": ["macAddress": "11:11:11:11:11:11"], "wifiInfo": ["macAddress": "aa:bb:cc:dd:ee:ff"]
                ]])
            default: break
            }
        }
    }

    func behaveAsSamsung() {
        onConnect = { send in send(["event": "ms.channel.connect", "data": ["token": "T"]]) }
    }
}

private final class MemoryTokenStore: TVTokenStore {
    var values: [UUID: String] = [:]
    var failsToSave = false
    func token(for id: UUID) -> String? { values[id] }
    func save(_ token: String, for id: UUID) -> Bool {
        if failsToSave { return false }
        values[id] = token
        return true
    }
    func delete(for id: UUID) { values[id] = nil }
}

@MainActor
final class ConnectionTests: XCTestCase {
    private let host = "127.0.0.1"
    private var tv: MockTV!

    override func setUp() async throws {
        tv = MockTV()
    }

    override func tearDown() async throws {
        tv.stop()
    }

    private func device(_ brand: TVBrand, token: String?, mac: String? = "AA:BB:CC:11:22:33") -> TVDevice {
        TVDevice(name: "Teste", brand: brand, ipAddress: host, macAddress: mac, authToken: token)
    }

    /// Port 1 refuses connections, like an older TV without TLS.
    private func ports(_ insecure: Int) -> TVPorts { TVPorts(secure: 1, insecure: insecure) }

    private func wait(_ timeout: TimeInterval = 5, until condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return condition()
    }

    private func pause(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    // MARK: - LG

    func testLGKeyPressesDoNotRestartPairing() async throws {
        tv.behaveAsLG(pairingDelay: 1.2)
        try await tv.start()
        let controller = LGTVController(device: device(.lg, token: nil), ports: ports(tv.port))
        var state = TVConnectionState.disconnected
        controller.onStateChange = { state = $0 }
        controller.connect()
        for _ in 0..<4 {
            await pause(0.25)
            controller.sendKey(.volumeUp)
        }
        let connected = await wait { state == .connected }
        XCTAssertTrue(connected)
        XCTAssertEqual(tv.count(type: "register"), 1, "Cada toque reabria o pedido de pareamento")
        controller.disconnect()
    }

    func testLGFirstPressAfterDropIsDeliveredOnce() async throws {
        tv.behaveAsLG()
        try await tv.start()
        let controller = LGTVController(device: device(.lg, token: "saved"), ports: ports(tv.port))
        controller.sendKey(.up) // disconnected: reconnects and waits for the pointer socket
        let delivered = await wait { !self.tv.rawTexts.isEmpty }
        XCTAssertTrue(delivered)
        await pause(0.3)
        XCTAssertEqual(tv.rawTexts, ["type:button\nname:UP\n\n"])
        XCTAssertEqual(tv.requests("ssap://com.webos.service.networkinput/getPointerInputSocket"), 1)
        controller.disconnect()
    }

    func testLGLearnsMACAndUsesItToWake() async throws {
        tv.behaveAsLG()
        try await tv.start()
        var woken: [String] = []
        let controller = LGTVController(
            device: device(.lg, token: "saved", mac: nil), ports: ports(tv.port),
            timing: TVWakeTiming(wakeTimeout: 5, wakeInterval: 0.2),
            sendWakePacket: { mac, _ in woken.append(mac) }
        )
        var learned: String?
        var state = TVConnectionState.disconnected
        controller.onMACReceived = { learned = $0 }
        controller.onStateChange = { state = $0 }
        controller.connect()
        let gotMAC = await wait { learned != nil }
        XCTAssertTrue(gotMAC)
        XCTAssertEqual(learned, "AA:BB:CC:DD:EE:FF")

        let port = tv.port
        tv.stop()
        let dropped = await wait { !state.isConnected }
        XCTAssertTrue(dropped)
        controller.sendKey(.power)
        await pause(0.5)
        XCTAssertEqual(woken.first, "AA:BB:CC:DD:EE:FF")
        XCTAssertEqual(state, .connecting)
        try await tv.start(port: port)
        let back = await wait { state.isConnected }
        XCTAssertTrue(back)
        await pause(0.3)
        XCTAssertEqual(tv.requests("ssap://system/turnOff"), 0)
        controller.disconnect()
    }

    func testLGPlayPauseFollowsWhatTheTVIsDoing() async throws {
        // (reported state, presses, expected play, expected pause)
        let cases: [(String?, Int, Int, Int)] = [("playing", 1, 0, 1), ("paused", 1, 1, 0), (nil, 2, 1, 1)]
        for (playState, presses, play, pause) in cases {
            let tv = MockTV()
            tv.behaveAsLG(playState: playState)
            try await tv.start()
            let controller = LGTVController(device: device(.lg, token: "saved"), ports: ports(tv.port))
            for press in 1...presses {
                controller.sendKey(.playPause)
                let sent = await wait {
                    tv.requests("ssap://media.controls/play") + tv.requests("ssap://media.controls/pause") == press
                }
                XCTAssertTrue(sent)
            }
            XCTAssertEqual(tv.requests("ssap://media.controls/play"), play, playState ?? "sem estado")
            XCTAssertEqual(tv.requests("ssap://media.controls/pause"), pause, playState ?? "sem estado")
            controller.disconnect()
            tv.stop()
        }
    }

    func testLGKeyIsNotSentToAnotherTVAtTheSameAddress() async throws {
        tv.behaveAsLG(uuid: "OUTRA")
        try await tv.start()
        let probed = await TVDiscoveryService.lgNetworkId(ip: host, secure: false, port: tv.port)
        XCTAssertEqual(probed, "outra")
        var saved = device(.lg, token: "segredo")
        saved.networkId = "minha"
        let controller = LGTVController(device: saved, ports: ports(tv.port))
        var failed = false
        controller.onStateChange = { if case .failed = $0 { failed = true } }
        controller.connect()
        let blocked = await wait { failed }
        XCTAssertTrue(blocked)
        await pause(0.2)
        XCTAssertEqual(tv.count(type: "register"), 0)
        controller.disconnect()
    }

    func testLGDiscoveryGivesUpWhenTheTVNeverAnswers() async throws {
        try await tv.start() // accepts the connection and stays silent
        let start = Date()
        let silent = await TVDiscoveryService.lgNetworkId(ip: host, secure: false, port: tv.port)
        XCTAssertNil(silent)
        XCTAssertLessThan(Date().timeIntervalSince(start), 4, "A descoberta LG ficou presa esperando a TV muda")
    }

    func testMACExtractionPrefersAdapterInUse() {
        let both: [String: Any] = ["wiredInfo": ["macAddress": "11:22:33:44:55:66"], "wifiInfo": ["macAddress": "aa:bb:cc:dd:ee:ff"]]
        XCTAssertEqual(LGTVController.extractMAC(from: both, wiredIsConnected: true), "11:22:33:44:55:66")
        XCTAssertEqual(LGTVController.extractMAC(from: both, wiredIsConnected: false), "AA:BB:CC:DD:EE:FF")
        XCTAssertNil(LGTVController.extractMAC(from: ["wifiInfo": ["macAddress": "00:00:00:00:00:00"]], wiredIsConnected: false))
    }

    // MARK: - Samsung

    func testSamsungWakeDoesNotSendPowerWhenTVComesOn() async throws {
        tv.behaveAsSamsung()
        try await tv.start()
        let port = tv.port
        tv.stop()
        var power = SamsungPowerProbe.unreachable
        var wakes = 0
        let controller = SamsungTVController(
            device: device(.samsung, token: "T"), ports: ports(port),
            timing: TVWakeTiming(wakeTimeout: 6, wakeInterval: 0.2),
            sendWakePacket: { _, _ in wakes += 1 }, probePower: { _ in power }
        )
        var state = TVConnectionState.disconnected
        controller.onStateChange = { state = $0 }
        controller.sendKey(.power)
        controller.sendKey(.power) // impatient second press
        await pause(0.6)
        XCTAssertGreaterThan(wakes, 0)
        power = .on
        try await tv.start(port: port)
        let connected = await wait { state.isConnected }
        XCTAssertTrue(connected)
        await pause(0.4)
        XCTAssertEqual(tv.samsungKeys, [], "KEY_POWER desligaria a TV que acabou de ligar")
        controller.disconnect()
    }

    func testSamsungStandbyGetsPowerKey() async throws {
        tv.behaveAsSamsung()
        try await tv.start()
        let controller = SamsungTVController(
            device: device(.samsung, token: "T"), ports: ports(tv.port),
            timing: TVWakeTiming(wakeTimeout: 5, wakeInterval: 0.2),
            sendWakePacket: { _, _ in }, probePower: { _ in .standby }
        )
        controller.sendKey(.power)
        let sent = await wait { !self.tv.samsungKeys.isEmpty }
        XCTAssertTrue(sent)
        await pause(0.4)
        XCTAssertEqual(tv.samsungKeys, ["KEY_POWER"])
        controller.disconnect()
    }

    func testSamsungBackspaceErasesInsteadOfGoingBack() async throws {
        tv.behaveAsSamsung()
        try await tv.start()
        let controller = SamsungTVController(device: device(.samsung, token: "T"), ports: ports(tv.port))
        var state = TVConnectionState.disconnected
        controller.onStateChange = { state = $0 }
        controller.sendText("abc") // also covers text typed before the connection is up
        let connected = await wait { state.isConnected }
        XCTAssertTrue(connected)
        XCTAssertTrue(controller.sendBackspace())
        XCTAssertTrue(controller.sendBackspace())
        let received = await wait { self.tv.samsungTexts.count == 3 }
        XCTAssertTrue(received)
        XCTAssertEqual(tv.samsungTexts, ["abc", "ab", "a"])
        controller.sendKey(.back) // left the text field: nothing of ours to erase
        XCTAssertFalse(controller.sendBackspace())
        await pause(0.2)
        XCTAssertEqual(tv.samsungKeys, ["KEY_RETURN"])
        controller.disconnect()
    }

    func testSamsungPowerStateParsing() {
        let parse = { (s: String) in SamsungTVController.parsePower(data: Data(s.utf8)) }
        XCTAssertEqual(parse(#"{"device":{"PowerState":"standby"}}"#), .standby)
        XCTAssertEqual(parse(#"{"device":{"PowerState":"on"}}"#), .on)
        XCTAssertEqual(parse(#"{"device":{"name":"TV"}}"#), .on)
        XCTAssertEqual(parse("x"), .unreachable)
    }

    // MARK: - Security

    func testPinnedTVNeverFallsBackToPlainWebSocket() async throws {
        tv.behaveAsSamsung()
        try await tv.start()
        for brand in TVBrand.allCases {
            let target = device(brand, token: "segredo")
            LocalNetworkTLSDelegate.storePin("aa", for: target.id.uuidString)
            defer { LocalNetworkTLSDelegate.resetPin(for: target.id.uuidString) }
            let controller: TVController = brand == .lg
                ? LGTVController(device: target, ports: ports(tv.port))
                : SamsungTVController(device: target, ports: ports(tv.port))
            var failed = false
            controller.onStateChange = { if case .failed = $0 { failed = true } }
            controller.connect()
            let gaveUp = await wait { failed }
            XCTAssertTrue(gaveUp)
            controller.disconnect()
        }
        XCTAssertEqual(tv.connectionCount, 0)
    }

    func testTokensLiveOutsideUserDefaultsAndMigrate() throws {
        let suite = "ConnectionTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = "com.alanicolas.controletv.savedTVs.v1"
        let stored = { String(decoding: defaults.data(forKey: key) ?? Data(), as: UTF8.self) }
        let legacy = device(.samsung, token: "segredo-antigo")
        defaults.set(try JSONEncoder().encode([legacy]), forKey: key)

        // Keychain unavailable: keep the pairing rather than lose it.
        let tokens = MemoryTokenStore()
        tokens.failsToSave = true
        XCTAssertEqual(TVStore(defaults: defaults, tokens: tokens).savedTVs.first?.authToken, "segredo-antigo")
        XCTAssertTrue(stored().contains("segredo-antigo"))

        tokens.failsToSave = false
        let store = TVStore(defaults: defaults, tokens: tokens)
        XCTAssertEqual(store.savedTVs.first?.authToken, "segredo-antigo")
        XCTAssertFalse(stored().contains("segredo-antigo"))
        store.updateToken(for: legacy.id, token: "segredo-novo")
        XCTAssertFalse(stored().contains("segredo-novo"))
        XCTAssertEqual(TVStore(defaults: defaults, tokens: tokens).savedTVs.first?.authToken, "segredo-novo")
        store.delete(id: legacy.id)
        XCTAssertNil(tokens.token(for: legacy.id))
    }

    // MARK: - Wake-on-LAN and queue

    func testWakePacketGoesDirectlyToTheTVFirst() {
        XCTAssertEqual(WakeOnLAN.targets(for: "192.168.1.42"), ["192.168.1.42", "192.168.1.255", "255.255.255.255"])
        XCTAssertEqual(WakeOnLAN.targets(for: nil), ["255.255.255.255"])
    }

    func testPendingCommandsExpire() {
        var queue = PendingCommandQueue()
        var ran: [String] = []
        let now = Date()
        queue.enqueue(at: now.addingTimeInterval(-60)) { ran.append("antigo") }
        queue.enqueue(at: now) { ran.append("recente") }
        queue.drain(now: now).forEach { $0() }
        XCTAssertEqual(ran, ["recente"])
        XCTAssertTrue(queue.drain(now: now).isEmpty)
    }
}

/// Going to the background and back, through the view model.
@MainActor
final class BackgroundReconnectTests: XCTestCase {
    func testViewModelClosesAndReopensConnection() async throws {
        let suite = "BackgroundReconnectTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = TVStore(defaults: defaults, tokens: MemoryTokenStore())
        store.upsert(TVDevice(name: "Teste", brand: .lg, ipAddress: "127.0.0.1", authToken: "saved"), select: true)
        let viewModel = RemoteViewModel(store: store, discovery: TVDiscoveryService(), launchArgs: [])
        XCTAssertEqual(viewModel.connectionState, .connecting)
        viewModel.appDidEnterBackground()
        viewModel.appDidBecomeActive()
        XCTAssertEqual(viewModel.connectionState, .connecting)
        viewModel.appDidEnterBackground()
    }
}
