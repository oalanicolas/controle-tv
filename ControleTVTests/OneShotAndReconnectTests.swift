import XCTest
@testable import ControleTV

/// Widgets, app launches and automatic reconnection against a simulated TV.
@MainActor
final class OneShotAndReconnectTests: XCTestCase {
    private var tv: MockTV!
    override func setUp() async throws { tv = MockTV() }
    override func tearDown() async throws { tv.stop() }

    private func device(_ brand: TVBrand, token: String? = "saved") -> TVDevice {
        TVDevice(name: "Teste", brand: brand, ipAddress: "127.0.0.1", authToken: token)
    }
    private var ports: TVPorts { TVPorts(secure: 1, insecure: tv.port) }

    private func wait(_ timeout: TimeInterval = 4, until condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return condition()
    }

    // MARK: - Launching apps

    func testLaunchGivesUpWhenTheTVNeverAnswers() async throws {
        try await tv.start() // accepts the connection and stays silent
        for brand in [TVBrand.samsung, .lg] {
            let start = Date()
            let socket = await OneShotTVSocket.open(device(brand), ports: ports)
            XCTAssertNil(socket)
            XCTAssertLessThan(Date().timeIntervalSince(start), 6, "\(brand) ficou preso esperando a TV")
        }
    }

    func testSamsungLaunchFinishesWhenTheTVDoesNotListApps() async throws {
        tv.behaveAsSamsung()
        try await tv.start()
        let start = Date()
        let outcome = await StreamingAppLauncher.launchSamsungLocal(
            device: device(.samsung), service: nil, candidates: ["111"], installed: [], ports: ports, rest: { _, _ in .unreachable }
        )
        XCTAssertLessThan(Date().timeIntervalSince(start), 4)
        XCTAssertTrue(outcome.success)
        XCTAssertFalse(outcome.confirmed, "Sem resposta da TV não dá para afirmar que o app abriu")
    }

    func testSamsungMissingAppIsReportedInsteadOfPretendingItOpened() async throws {
        tv.behaveAsSamsung()
        try await tv.start()
        let outcome = await StreamingAppLauncher.launchSamsungLocal(
            device: device(.samsung), service: nil, candidates: ["111", "222"], installed: [], ports: ports, rest: { _, _ in .notInstalled }
        )
        XCTAssertFalse(outcome.success)
        XCTAssertTrue(outcome.notInstalled)
    }

    func testLGLaunchTriesTheNextIdWhenTheTVRefusesOne() async throws {
        tv.behaveAsLG()
        let base = tv.onMessage
        tv.onMessage = { msg, send in
            let id = msg["id"] as? String ?? ""
            guard msg["uri"] as? String == "ssap://system.launcher/launch" else { base?(msg, send); return }
            let app = (msg["payload"] as? [String: Any])?["id"] as? String
            send(app == "bom" ? ["type": "response", "id": id, "payload": ["returnValue": true]]
                              : ["type": "error", "id": id, "error": "500"])
        }
        try await tv.start()
        let outcome = await StreamingAppLauncher.launchLGLocal(
            device: device(.lg), service: nil, fallbackCandidates: ["ruim", "bom"], ports: ports
        )
        XCTAssertEqual(outcome.resolvedID, "bom")
    }

    // MARK: - Widgets

    private func answerSSAP(muted: Bool, playState: String) {
        tv.behaveAsLG(playState: playState)
        let base = tv.onMessage
        tv.onMessage = { msg, send in
            let id = msg["id"] as? String ?? "", uri = msg["uri"] as? String ?? ""
            if uri == "ssap://audio/getVolume" {
                send(["type": "response", "id": id, "payload": ["returnValue": true, "volume": 9, "muted": muted]])
            } else if uri.hasPrefix("ssap://media.controls") || uri == "ssap://audio/setMute" {
                send(["type": "response", "id": id, "payload": ["returnValue": true]])
            } else { base?(msg, send) }
        }
    }

    func testLGWidgetUnmutesAndPauses() async throws {
        answerSSAP(muted: true, playState: "playing")
        try await tv.start()
        let muted = await WidgetCommandRunner.sendLocalKey(.mute, to: device(.lg), ports: ports)
        XCTAssertTrue(muted)
        let sent = tv.messages.last { $0["uri"] as? String == "ssap://audio/setMute" }?["payload"] as? [String: Any]
        XCTAssertEqual(sent?["mute"] as? Bool, false, "O widget só silenciava, nunca devolvia o som")

        let paused = await WidgetCommandRunner.sendLocalKey(.playPause, to: device(.lg), ports: ports)
        XCTAssertTrue(paused)
        XCTAssertEqual(tv.requests("ssap://media.controls/pause"), 1)
        XCTAssertEqual(tv.requests("ssap://media.controls/play"), 0)
    }

    func testWidgetArrowAndSamsungKey() async throws {
        tv.behaveAsLG()
        try await tv.start()
        let arrow = await WidgetCommandRunner.sendLocalKey(.up, to: device(.lg), ports: ports)
        XCTAssertTrue(arrow)
        XCTAssertEqual(tv.rawTexts, ["type:button\nname:UP\n\n"])
        tv.stop()

        tv = MockTV()
        tv.behaveAsSamsung()
        try await tv.start()
        let volume = await WidgetCommandRunner.sendLocalKey(.volumeUp, to: device(.samsung), ports: ports)
        XCTAssertTrue(volume)
        XCTAssertEqual(tv.samsungKeys, ["KEY_VOLUP"])
    }

    func testLGWidgetWithoutKeyDoesNotOpenAPairingPrompt() async throws {
        tv.behaveAsLG()
        try await tv.start()
        let sent = await WidgetCommandRunner.sendLocalKey(.volumeUp, to: device(.lg, token: nil), ports: ports)
        XCTAssertFalse(sent)
        XCTAssertEqual(tv.count(type: "register"), 0)
    }

    // MARK: - Reconnecting

    func testReconnectsByItselfAfterADrop() async throws {
        for brand in [TVBrand.samsung, .lg] {
            let tv = MockTV()
            if brand == .lg { tv.behaveAsLG() } else { tv.behaveAsSamsung() }
            try await tv.start()
            var state = TVConnectionState.disconnected
            let timing = TVWakeTiming(retryDelay: 0.3)
            let ports = TVPorts(secure: 1, insecure: tv.port)
            let controller: TVController = brand == .lg
                ? LGTVController(device: device(brand), ports: ports, timing: timing)
                : SamsungTVController(device: device(brand), ports: ports, timing: timing)
            controller.onStateChange = { state = $0 }
            controller.connect()
            let connected = await wait { state.isConnected }
            XCTAssertTrue(connected)
            let port = tv.port
            tv.stop()
            let dropped = await wait { !state.isConnected }
            XCTAssertTrue(dropped)
            try await tv.start(port: port)
            let back = await wait { state.isConnected }
            XCTAssertTrue(back, "\(brand) não voltou sozinha")
            controller.disconnect()
            tv.stop()
        }
    }

    func testRetriesAreLimited() async throws {
        var states: [TVConnectionState] = []
        let controller = SamsungTVController(
            device: device(.samsung), ports: TVPorts(secure: 1, insecure: 1), timing: TVWakeTiming(retryDelay: 0.1)
        )
        controller.onStateChange = { states.append($0) }
        controller.connect()
        let failed = await wait { if case .failed = states.last { return true }; return false }
        XCTAssertTrue(failed)
        controller.disconnect()
    }

    func testTVThatIgnoresPingsStaysConnected() async throws {
        tv.behaveAsSamsung()
        try await tv.start()
        var states: [TVConnectionState] = []
        // The simulated TV does not reply to pings (NWProtocolWebSocket.Options.autoReplyPing is off).
        let controller = SamsungTVController(
            device: device(.samsung), ports: ports, timing: TVWakeTiming(pingInterval: 0.1, pongTimeout: 0.1)
        )
        controller.onStateChange = { states.append($0) }
        controller.connect()
        _ = await wait { states.last?.isConnected == true }
        try await Task.sleep(nanoseconds: 700_000_000)
        XCTAssertEqual(states.last, .connected)
        XCTAssertEqual(tv.connectionCount, 1)
        controller.disconnect()
    }

    // MARK: - Storage shared with the widgets (needs a signed build)

    func testWidgetsSeeTheSameTVKeyAndCertificate() throws {
        guard AppGroup.sharedKeychainAccessGroup != nil else { throw XCTSkip("Build sem assinatura: sem Keychain compartilhado") }
        let store = TVStore()
        let tv = TVDevice(name: "Compartilhada", brand: .lg, ipAddress: "10.9.8.7", authToken: "segredo")
        let previous = store.selectedTVId
        store.upsert(tv, select: true)
        LocalNetworkTLSDelegate.storePin("abc", for: tv.id.uuidString)
        defer { store.delete(id: tv.id); store.selectedTVId = previous; store.persist() }

        let shared = try XCTUnwrap(AppGroup.loadSharedTVState())
        XCTAssertEqual(shared.selectedTVId, tv.id)
        XCTAssertNil(shared.savedTVs.first { $0.id == tv.id }?.authToken, "A chave fica só no item próprio do Keychain")
        XCTAssertEqual(TVStore().selectedTV?.authToken, "segredo")
        XCTAssertEqual(AppGroup.loadSharedPins()?[tv.id.uuidString], "abc")
    }
}
