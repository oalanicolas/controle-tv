import XCTest
@testable import ControleTV

@MainActor
final class ControleTVTests: XCTestCase {

    // MARK: - LocalNetworkTLSDelegate Private LAN Validation

    func testPrivateLANIPv4Accepted() {
        XCTAssertTrue(LocalNetworkTLSDelegate.isPrivateLANIPv4("10.0.0.1"))
        XCTAssertTrue(LocalNetworkTLSDelegate.isPrivateLANIPv4("10.255.255.254"))
        XCTAssertTrue(LocalNetworkTLSDelegate.isPrivateLANIPv4("172.16.0.1"))
        XCTAssertTrue(LocalNetworkTLSDelegate.isPrivateLANIPv4("172.31.255.254"))
        XCTAssertTrue(LocalNetworkTLSDelegate.isPrivateLANIPv4("192.168.0.1"))
        XCTAssertTrue(LocalNetworkTLSDelegate.isPrivateLANIPv4("192.168.1.42"))
        XCTAssertTrue(LocalNetworkTLSDelegate.isPrivateLANIPv4("169.254.10.20"))
    }

    func testPublicAndInvalidHostsRejected() {
        XCTAssertFalse(LocalNetworkTLSDelegate.isPrivateLANIPv4("8.8.8.8"))
        XCTAssertFalse(LocalNetworkTLSDelegate.isPrivateLANIPv4("1.1.1.1"))
        XCTAssertFalse(LocalNetworkTLSDelegate.isPrivateLANIPv4("172.15.0.1"))
        XCTAssertFalse(LocalNetworkTLSDelegate.isPrivateLANIPv4("172.32.0.1"))
        XCTAssertFalse(LocalNetworkTLSDelegate.isPrivateLANIPv4("192.169.1.1"))
        XCTAssertFalse(LocalNetworkTLSDelegate.isPrivateLANIPv4("127.0.0.1"))
        XCTAssertFalse(LocalNetworkTLSDelegate.isPrivateLANIPv4("example.com"))
        XCTAssertFalse(LocalNetworkTLSDelegate.isPrivateLANIPv4("192.168.1.999"))
        XCTAssertFalse(LocalNetworkTLSDelegate.isPrivateLANIPv4("192.168.01.1"))
        XCTAssertFalse(LocalNetworkTLSDelegate.isPrivateLANIPv4(""))
    }

    // MARK: - Samsung Tizen Protocol Tests

    func testSamsungWebSocketURLBuilding() {
        let expectedName = Data("ControleTV".utf8).base64EncodedString()

        let wssNoToken = SamsungTVController.buildWebSocketURL(ip: "192.168.1.42", secure: true)
        XCTAssertEqual(
            wssNoToken?.absoluteString,
            "wss://192.168.1.42:8002/api/v2/channels/samsung.remote.control?name=\(expectedName)"
        )

        let wssWithToken = SamsungTVController.buildWebSocketURL(
            ip: "192.168.1.42",
            secure: true,
            token: "98765432"
        )
        XCTAssertEqual(
            wssWithToken?.absoluteString,
            "wss://192.168.1.42:8002/api/v2/channels/samsung.remote.control?name=\(expectedName)&token=98765432"
        )

        let wsFallback = SamsungTVController.buildWebSocketURL(ip: "192.168.1.42", secure: false)
        XCTAssertEqual(
            wsFallback?.absoluteString,
            "ws://192.168.1.42:8001/api/v2/channels/samsung.remote.control?name=\(expectedName)"
        )
    }

    func testSamsungKeyPayloadEncoding() throws {
        let payload = SamsungTVController.makeKeyPayload(key: "KEY_VOLUP")
        XCTAssertEqual(payload["method"] as? String, "ms.remote.control")
        let params = try XCTUnwrap(payload["params"] as? [String: String])
        XCTAssertEqual(params["Cmd"], "Click")
        XCTAssertEqual(params["DataOfCmd"], "KEY_VOLUP")
        XCTAssertEqual(params["Option"], "false")
        XCTAssertEqual(params["TypeOfRemote"], "SendRemoteKey")

        // Verify valid JSON serialization
        let data = try JSONSerialization.data(withJSONObject: payload)
        XCTAssertFalse(data.isEmpty)
    }

    func testSamsungTextInputPayloadEncoding() throws {
        let payload = SamsungTVController.makeTextInputPayload(text: "Olá TV")
        XCTAssertEqual(payload["method"] as? String, "ms.remote.control")
        let params = try XCTUnwrap(payload["params"] as? [String: String])
        XCTAssertEqual(params["TypeOfRemote"], "SendInputString")
        XCTAssertEqual(params["DataOfCmd"], "base64")
        XCTAssertEqual(params["Cmd"], Data("Olá TV".utf8).base64EncodedString())
    }

    func testSamsungRestDeviceInfoParsing() throws {
        let jsonString = """
        {
          "device": {
            "name": "[TV] Samsung QLED 65",
            "modelName": "QN65Q80CAGXZD",
            "wifiMac": "AA:BB:CC:11:22:33",
            "tokenAuthSupport": "true"
          }
        }
        """
        let data = try XCTUnwrap(jsonString.data(using: .utf8))
        let info = try XCTUnwrap(SamsungTVController.parseDeviceInfo(data: data))
        XCTAssertEqual(info.name, "[TV] Samsung QLED 65")
        XCTAssertEqual(info.modelName, "QN65Q80CAGXZD")
        XCTAssertEqual(info.wifiMac, "AA:BB:CC:11:22:33")
        XCTAssertTrue(info.tokenAuthSupport)
    }

    func testSamsungTokenExtraction() {
        let msg: [String: Any] = [
            "event": "ms.channel.connect",
            "data": ["token": "12345678"]
        ]
        XCTAssertEqual(SamsungTVController.extractToken(from: msg), "12345678")
    }

    // MARK: - Wake-on-LAN Tests

    func testWakeOnLANMagicPacketBytes() throws {
        let packet = try XCTUnwrap(WakeOnLAN.makeMagicPacket(macAddress: "AA:BB:CC:11:22:33"))
        XCTAssertEqual(packet.count, 102)

        // First 6 bytes must be 0xFF
        XCTAssertEqual(Array(packet.prefix(6)), [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF])

        // Next 96 bytes must be 16 repetitions of MAC
        let expectedMAC: [UInt8] = [0xAA, 0xBB, 0xCC, 0x11, 0x22, 0x33]
        for i in 0..<16 {
            let start = 6 + i * 6
            let slice = Array(packet[start..<(start + 6)])
            XCTAssertEqual(slice, expectedMAC, "Mismatch at repetition \(i)")
        }

        // Dash-separated format works too
        XCTAssertEqual(WakeOnLAN.makeMagicPacket(macAddress: "aa-bb-cc-11-22-33"), packet)
        // Invalid MAC returns nil
        XCTAssertNil(WakeOnLAN.makeMagicPacket(macAddress: "ZZ:BB:CC:11:22:33"))
        XCTAssertNil(WakeOnLAN.makeMagicPacket(macAddress: "AA:BB"))
        // Subnet broadcast helper
        XCTAssertEqual(WakeOnLAN.subnetBroadcast(for: "192.168.1.42"), "192.168.1.255")
        XCTAssertNil(WakeOnLAN.subnetBroadcast(for: "8.8.8.8"))
    }

    // MARK: - LG webOS SSAP Protocol Tests

    func testLGRegisterPayloadWithAndWithoutClientKey() throws {
        let withoutKey = LGTVController.makeRegisterPayload(id: "reg_1", clientKey: nil)
        XCTAssertEqual(withoutKey["type"] as? String, "register")
        XCTAssertEqual(withoutKey["id"] as? String, "reg_1")
        let p1 = try XCTUnwrap(withoutKey["payload"] as? [String: Any])
        XCTAssertEqual(p1["pairingType"] as? String, "PROMPT")
        XCTAssertNil(p1["client-key"])
        let manifest = try XCTUnwrap(p1["manifest"] as? [String: Any])
        let permissions = try XCTUnwrap(manifest["permissions"] as? [String])
        XCTAssertTrue(permissions.contains("CONTROL_AUDIO"))
        XCTAssertTrue(permissions.contains("CONTROL_POWER"))
        XCTAssertTrue(permissions.contains("CONTROL_INPUT_TEXT"))

        let withKey = LGTVController.makeRegisterPayload(id: "reg_2", clientKey: "abc123key")
        let p2 = try XCTUnwrap(withKey["payload"] as? [String: Any])
        XCTAssertEqual(p2["client-key"] as? String, "abc123key")
    }

    func testLGRequestFramingAndClientKeyParsing() throws {
        let req = LGTVController.makeRequestPayload(
            id: "req_4",
            uri: "ssap://audio/setMute",
            payload: ["mute": true]
        )
        XCTAssertEqual(req["type"] as? String, "request")
        XCTAssertEqual(req["id"] as? String, "req_4")
        XCTAssertEqual(req["uri"] as? String, "ssap://audio/setMute")
        let inner = try XCTUnwrap(req["payload"] as? [String: Any])
        XCTAssertEqual(inner["mute"] as? Bool, true)

        let registeredMsg: [String: Any] = [
            "type": "registered",
            "id": "reg_1",
            "payload": ["client-key": "deadbeef12345678"]
        ]
        XCTAssertEqual(LGTVController.extractClientKey(from: registeredMsg), "deadbeef12345678")
    }

    func testLGPointerInputFrames() {
        XCTAssertEqual(
            LGTVController.makePointerButtonFrame(name: "UP"),
            "type:button\nname:UP\n\n"
        )
        XCTAssertEqual(
            LGTVController.makePointerMoveFrame(dx: 12, dy: -5, down: false),
            "type:move\ndx:12\ndy:-5\ndown:0\n\n"
        )
        XCTAssertEqual(
            LGTVController.makePointerMoveFrame(dx: 3, dy: 4, down: true),
            "type:move\ndx:3\ndy:4\ndown:1\n\n"
        )
        XCTAssertEqual(
            LGTVController.makePointerClickFrame(),
            "type:click\n\n"
        )
        XCTAssertEqual(
            LGTVController.makePointerScrollFrame(dx: 0, dy: -3),
            "type:scroll\ndx:0\ndy:-3\n\n"
        )
    }
}

extension ControleTVTests {
    // MARK: - SmartThings

    func testSmartThingsTVFiltering() throws {
        let json = """
        { "items": [
          { "deviceId": "tv-1", "name": "Samsung QLED", "label": "Sala", "manufacturerName": "Samsung Electronics",
            "components": [ { "id": "main", "capabilities": [ { "id": "switch" }, { "id": "tvChannel" }, { "id": "samsungvd.remoteControl" } ] } ] },
          { "deviceId": "tv-2", "name": "Frame", "label": "Quarto", "deviceTypeName": "TV",
            "ocf": { "ocfDeviceType": "oic.d.tv" }, "components": [] },
          { "deviceId": "bulb-1", "name": "Lâmpada", "label": "Lâmpada",
            "components": [ { "id": "main", "capabilities": [ { "id": "switch" }, { "id": "switchLevel" } ] } ] }
        ] }
        """
        let tvs = SmartThingsAPI.parseDeviceList(Data(json.utf8))
        XCTAssertEqual(tvs.map(\.id), ["tv-1", "tv-2"])
        XCTAssertEqual(tvs.first?.name, "Sala")
        XCTAssertEqual(tvs.first?.brand, .samsung)
        XCTAssertEqual(tvs.first?.provider, .smartThings)
    }

    func testSmartThingsStatusParsing() throws {
        let json = """
        { "components": { "main": {
            "switch": { "switch": { "value": "on" } },
            "audioVolume": { "volume": { "value": 17 } },
            "audioMute": { "mute": { "value": "muted" } },
            "mediaInputSource": {
              "inputSource": { "value": "HDMI1" },
              "supportedInputSources": { "value": ["HDMI1", "HDMI2", "digitalTv"] }
            }
        } } }
        """
        let status = try XCTUnwrap(SmartThingsAPI.parseStatus(Data(json.utf8)))
        XCTAssertEqual(status.power, "on")
        XCTAssertEqual(status.volume, 17)
        XCTAssertEqual(status.muted, true)
        XCTAssertEqual(status.inputSource, "HDMI1")
        XCTAssertEqual(status.supportedInputs, ["HDMI1", "HDMI2", "digitalTv"])
    }

    func testSmartThingsCommandBodies() throws {
        let nav = try XCTUnwrap(SmartThingsAPI.command(for: .enter))
        XCTAssertEqual(nav.capability, "samsungvd.remoteControl")
        XCTAssertEqual(nav.command, "send")
        let body = try XCTUnwrap(SmartThingsAPI.commandBody(capability: nav.capability, command: nav.command, arguments: nav.arguments))
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        let commands = try XCTUnwrap(root["commands"] as? [[String: Any]])
        XCTAssertEqual(commands.count, 1)
        XCTAssertEqual(commands[0]["component"] as? String, "main")
        XCTAssertEqual(commands[0]["capability"] as? String, "samsungvd.remoteControl")
        XCTAssertEqual(commands[0]["arguments"] as? [String], ["OK"])

        XCTAssertEqual(SmartThingsAPI.command(for: .back)?.arguments as? [String], ["BACK"])
        XCTAssertEqual(SmartThingsAPI.command(for: .home)?.arguments as? [String], ["HOME"])
        XCTAssertEqual(SmartThingsAPI.command(for: .volumeUp)?.command, "volumeUp")
        XCTAssertEqual(SmartThingsAPI.command(for: .channelDown)?.capability, "tvChannel")
        XCTAssertEqual(SmartThingsAPI.command(for: .fastForward)?.command, "fastForward")
        XCTAssertNil(SmartThingsAPI.command(for: .num5))

        let req = try XCTUnwrap(SmartThingsAPI.makeRequest(path: "/devices/abc/commands", method: "POST", token: "pat123", body: body))
        XCTAssertEqual(req.url?.absoluteString, "https://api.smartthings.com/v1/devices/abc/commands")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer pat123")
        XCTAssertEqual(req.httpMethod, "POST")
    }

    // MARK: - LG ThinQ Connect

    func testLGThinQHeadersAndMessageID() throws {
        let uuid = try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000000"))
        let mid = LGThinQAPI.messageID(for: uuid)
        XCTAssertEqual(mid.count, 22)
        XCTAssertFalse(mid.contains("="))

        let headers = LGThinQAPI.headers(token: "lgpat", clientID: "client-1", messageID: "abc")
        XCTAssertEqual(headers["Authorization"], "Bearer lgpat")
        XCTAssertEqual(headers["x-country"], "BR")
        XCTAssertEqual(headers["x-message-id"], "abc")
        XCTAssertEqual(headers["x-client-id"], "client-1")
        XCTAssertEqual(headers["x-api-key"], LGThinQAPI.apiKey)
        XCTAssertEqual(headers["x-service-phase"], "OP")

        let req = try XCTUnwrap(LGThinQAPI.makeRequest(path: "/devices/x/control", method: "POST", token: "lgpat", clientID: "client-1"))
        XCTAssertEqual(req.url?.absoluteString, "https://api-aic.lgthinq.com/devices/x/control")
        XCTAssertEqual(req.value(forHTTPHeaderField: "x-conditional-control"), "true")
    }

    func testLGThinQDeviceParsingAndControlPayloads() throws {
        let json = """
        { "response": [
          { "deviceId": "lg-tv-1", "deviceInfo": { "deviceType": "DEVICE_TV", "alias": "LG Sala", "modelName": "OLED55C3" } },
          { "deviceId": "wash-1", "deviceInfo": { "deviceType": "DEVICE_WASHER", "alias": "Lavadora" } }
        ] }
        """
        let tvs = LGThinQAPI.parseDeviceList(Data(json.utf8))
        XCTAssertEqual(tvs.count, 1)
        XCTAssertEqual(tvs.first?.id, "lg-tv-1")
        XCTAssertEqual(tvs.first?.name, "LG Sala")
        XCTAssertEqual(tvs.first?.provider, .lgThinQ)

        let bare = """
        [ { "deviceId": "lg-tv-2", "deviceInfo": { "deviceType": "DEVICE_TV", "alias": "Quarto" } } ]
        """
        XCTAssertEqual(LGThinQAPI.parseDeviceList(Data(bare.utf8)).first?.id, "lg-tv-2")

        let off = try XCTUnwrap(LGThinQAPI.controlPayload(for: .power, currentPower: "POWER_ON"))
        XCTAssertEqual((off["power"] as? [String: String])?["power"], "POWER_OFF")
        let on = try XCTUnwrap(LGThinQAPI.controlPayload(for: .power, currentPower: "POWER_OFF"))
        XCTAssertEqual((on["power"] as? [String: String])?["power"], "POWER_ON")
        XCTAssertNil(LGThinQAPI.controlPayload(for: .up, currentPower: nil))
    }

    // MARK: - TVDevice backward compatibility

    func testTVDeviceDecodesLegacyJSONWithoutCloudFields() throws {
        let legacy = """
        [ { "id": "11111111-1111-1111-1111-111111111111", "name": "Sala", "brand": "samsung",
            "ipAddress": "192.168.1.42", "macAddress": "AA:BB:CC:11:22:33", "authToken": "1234" } ]
        """
        let decoded = try JSONDecoder().decode([TVDevice].self, from: Data(legacy.utf8))
        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(decoded[0].ipAddress, "192.168.1.42")
        XCTAssertEqual(decoded[0].authToken, "1234")
        XCTAssertNil(decoded[0].cloudDeviceId)
        XCTAssertNil(decoded[0].cloudProvider)
        XCTAssertTrue(decoded[0].hasLocalAddress)
        XCTAssertFalse(decoded[0].hasCloudLink)
    }

    func testTVDeviceCloudOnlyRoundTrip() throws {
        let tv = TVDevice(name: "Nuvem", brand: .samsung, ipAddress: "", cloudDeviceId: "abc", cloudProvider: .smartThings)
        let data = try JSONEncoder().encode(tv)
        let back = try JSONDecoder().decode(TVDevice.self, from: data)
        XCTAssertEqual(back, tv)
        XCTAssertFalse(back.hasLocalAddress)
        XCTAssertTrue(back.hasCloudLink)

        let missingIP = """
        { "name": "Sem IP", "brand": "lg", "cloudDeviceId": "lg-1", "cloudProvider": "lgThinQ" }
        """
        let decoded = try JSONDecoder().decode(TVDevice.self, from: Data(missingIP.utf8))
        XCTAssertEqual(decoded.ipAddress, "")
        XCTAssertEqual(decoded.cloudProvider, .lgThinQ)
    }

    // MARK: - Hybrid routing

    func testHybridRoutingPrefersLocalThenFallsBackToCloud() {
        // Local connected -> local
        XCTAssertEqual(HybridRouting.decide(preference: .automatic, hasLocal: true, localState: .connected, cloudAvailable: true).transport, .localWiFi)
        // Local still connecting -> local, with cloud fallback allowed
        let connecting = HybridRouting.decide(preference: .automatic, hasLocal: true, localState: .connecting, cloudAvailable: true)
        XCTAssertEqual(connecting.transport, .localWiFi)
        XCTAssertTrue(connecting.allowCloudFallback)
        // Local failed (5G / other Wi-Fi) -> cloud
        XCTAssertEqual(HybridRouting.decide(preference: .automatic, hasLocal: true, localState: .failed("x"), cloudAvailable: true).transport, .cloud)
        XCTAssertEqual(HybridRouting.decide(preference: .automatic, hasLocal: true, localState: .disconnected, cloudAvailable: true).transport, .cloud)
        // Local failed and no cloud -> stays local (shows failure)
        XCTAssertEqual(HybridRouting.decide(preference: .automatic, hasLocal: true, localState: .failed("x"), cloudAvailable: false).transport, .localWiFi)
        // Cloud-only TV
        XCTAssertEqual(HybridRouting.decide(preference: .automatic, hasLocal: false, localState: .disconnected, cloudAvailable: true).transport, .cloud)
        // Nothing available
        XCTAssertEqual(HybridRouting.decide(preference: .automatic, hasLocal: false, localState: .disconnected, cloudAvailable: false).transport, .none)
        // Manual preferences
        XCTAssertEqual(HybridRouting.decide(preference: .cloud, hasLocal: true, localState: .connected, cloudAvailable: true).transport, .cloud)
        XCTAssertEqual(HybridRouting.decide(preference: .localWiFi, hasLocal: true, localState: .failed("x"), cloudAvailable: true).transport, .localWiFi)
    }

    // MARK: - Protocol improvements

    func testTOFUPinDecision() {
        XCTAssertEqual(LocalNetworkTLSDelegate.decide(stored: nil, presented: "aa"), .firstUse)
        XCTAssertEqual(LocalNetworkTLSDelegate.decide(stored: "aa", presented: "AA"), .match)
        XCTAssertEqual(LocalNetworkTLSDelegate.decide(stored: "aa", presented: "bb"), .mismatch)
        XCTAssertEqual(LocalNetworkTLSDelegate.fingerprint(of: Data("abc".utf8)),
                       "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    func testSamsungInstalledAppsParsingAndLGHello() throws {
        let json = """
        { "event": "ed.installedApp.get", "data": { "data": [
            { "appId": "111299001912", "app_type": 2, "name": "YouTube" },
            { "appId": "3201907018807", "app_type": 2, "name": "Netflix" }
        ] }, "from": "host" }
        """
        let msg = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let apps = SamsungTVController.parseInstalledApps(from: msg)
        XCTAssertEqual(apps.map(\.name), ["YouTube", "Netflix"])
        XCTAssertEqual(apps.first?.id, "111299001912")
        XCTAssertEqual(SamsungTVController.makeInstalledAppsRequest()["method"] as? String, "ms.channel.emit")

        let hello = LGTVController.makeHelloPayload(id: "hello_1")
        XCTAssertEqual(hello["type"] as? String, "hello")
        XCTAssertNotNil(hello["payload"] as? [String: Any])
    }

    // MARK: - Widget & App Group Storage (v1.5)

    func testTVStoreAppGroupMigrationAndCycle() {
        let sourceSuite = "test.controletv.legacy.\(UUID().uuidString)"
        let destSuite = "test.controletv.group.\(UUID().uuidString)"
        let source = UserDefaults(suiteName: sourceSuite)!
        let dest = UserDefaults(suiteName: destSuite)!
        defer {
            source.removePersistentDomain(forName: sourceSuite)
            dest.removePersistentDomain(forName: destSuite)
        }

        let tv1 = TVDevice(name: "Sala", brand: .samsung, ipAddress: "192.168.1.42")
        let tv2 = TVDevice(name: "Quarto", brand: .lg, ipAddress: "192.168.1.58")
        let legacyStore = TVStore(defaults: source, migrateStandard: false)
        legacyStore.upsert(tv1, select: true)
        legacyStore.upsert(tv2, select: false)

        TVStore.migrateIfNeeded(from: source, to: dest)
        let migrated = TVStore(defaults: dest, migrateStandard: false)
        XCTAssertEqual(migrated.savedTVs.count, 2)
        XCTAssertEqual(migrated.selectedTV?.name, "Sala")

        // Cycling switches Sala -> Quarto -> Sala
        let next1 = migrated.cycleSelectedTV()
        XCTAssertEqual(next1?.name, "Quarto")
        XCTAssertEqual(migrated.selectedTV?.name, "Quarto")

        let next2 = migrated.cycleSelectedTV()
        XCTAssertEqual(next2?.name, "Sala")
        XCTAssertEqual(migrated.selectedTV?.name, "Sala")
    }

    func testWidgetCommandRunnerLabelsAndActionFeedback() {
        XCTAssertEqual(WidgetCommandRunner.displayLabel(for: .power), "Energia")
        XCTAssertEqual(WidgetCommandRunner.displayLabel(for: .volumeUp), "Vol +")
        XCTAssertEqual(WidgetCommandRunner.displayLabel(for: .volumeDown), "Vol −")
        XCTAssertEqual(WidgetCommandRunner.displayLabel(for: .mute), "Mudo")
        XCTAssertEqual(WidgetCommandRunner.displayLabel(for: .playPause), "Play/Pause")

        let suite = "test.controletv.widget.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        defer { d.removePersistentDomain(forName: suite) }
        AppGroup.recordWidgetAction("Vol +", defaults: d)
        XCTAssertEqual(AppGroup.recentWidgetAction(maxAge: 10, defaults: d), "Vol +")
    }

    // MARK: - v1.6 streaming resolution & hardware volume

    func testStreamingCandidateIDs() {
        let defaults = StreamingApp.defaults
        let netflix = defaults.first { $0.id == "netflix" }!
        let max = defaults.first { $0.id == "max" }!
        let prime = defaults.first { $0.id == "prime" }!

        let samsungNetflix = StreamingAppResolver.candidates(for: netflix, brand: .samsung, installed: [], cachedID: nil)
        XCTAssertEqual(samsungNetflix.first, "3201907018807")
        XCTAssertTrue(samsungNetflix.contains("11101200001"))

        let samsungPrime = StreamingAppResolver.candidates(for: prime, brand: .samsung, installed: [], cachedID: nil)
        XCTAssertTrue(samsungPrime.contains("3201512006785"))

        let lgMax = StreamingAppResolver.candidates(for: max, brand: .lg, installed: [], cachedID: nil)
        XCTAssertEqual(lgMax.first, "com.wbd.stream")
        XCTAssertTrue(lgMax.contains("com.hbo.hbomax"))

        // Installed app reported by the TV comes before known IDs; cached working ID comes first.
        let installed = [TVInstalledApp(id: "tv-netflix-id", name: "Netflix", appType: 2)]
        let withInstalled = StreamingAppResolver.candidates(for: netflix, brand: .samsung, installed: installed, cachedID: nil)
        XCTAssertEqual(withInstalled.first, "tv-netflix-id")
        let withCache = StreamingAppResolver.candidates(for: netflix, brand: .samsung, installed: installed, cachedID: "cached-id")
        XCTAssertEqual(withCache.first, "cached-id")
        XCTAssertEqual(Set(withCache).count, withCache.count)
    }

    func testStreamingFuzzyMatching() {
        let defaults = StreamingApp.defaults
        func svc(_ id: String) -> StreamingApp { defaults.first { $0.id == id }! }
        XCTAssertTrue(StreamingAppResolver.matches(service: svc("max"), name: "HBO Max"))
        XCTAssertTrue(StreamingAppResolver.matches(service: svc("max"), name: "Max"))
        XCTAssertFalse(StreamingAppResolver.matches(service: svc("max"), name: "Max Music"))
        XCTAssertTrue(StreamingAppResolver.matches(service: svc("prime"), name: "Amazon Prime Video"))
        XCTAssertTrue(StreamingAppResolver.matches(service: svc("disney"), name: "Disney+"))
        XCTAssertTrue(StreamingAppResolver.matches(service: svc("appletv"), name: "Apple TV"))
        XCTAssertTrue(StreamingAppResolver.matches(service: svc("youtube"), name: "YouTube"))
        XCTAssertFalse(StreamingAppResolver.matches(service: svc("youtube"), name: "YouTube Kids"))
        XCTAssertFalse(StreamingAppResolver.matches(service: svc("netflix"), name: "YouTube"))

        let apps = [
            TVInstalledApp(id: "a", name: "YouTube Kids", appType: 2),
            TVInstalledApp(id: "b", name: "YouTube", appType: 2),
            TVInstalledApp(id: "c", name: "HBO Max", appType: 2)
        ]
        XCTAssertEqual(StreamingAppResolver.matchInstalled(service: svc("youtube"), in: apps)?.id, "b")
        XCTAssertEqual(StreamingAppResolver.matchInstalled(service: svc("max"), in: apps)?.id, "c")
        XCTAssertEqual(StreamingAppResolver.normalize("  Disney + "), "disney")
    }

    func testHardwareVolumeDirection() {
        XCTAssertEqual(HardwareVolumeLogic.direction(observed: 0.5625, neutral: 0.5), .up)
        XCTAssertEqual(HardwareVolumeLogic.direction(observed: 0.4375, neutral: 0.5), .down)
        XCTAssertEqual(HardwareVolumeLogic.direction(observed: 0.5, neutral: 0.5), HardwareVolumeLogic.Direction.none)
        XCTAssertEqual(HardwareVolumeLogic.direction(observed: 0.502, neutral: 0.5), HardwareVolumeLogic.Direction.none)
        XCTAssertEqual(HardwareVolumeLogic.neutral, 0.5)
    }
    func testKeepAliveSettings() {
        XCTAssertEqual(WebSocketKeepAlive.interval, 15)
        XCTAssertLessThanOrEqual(WebSocketKeepAlive.pongTimeout, 5)
    }

    func testMACAddressMatching() {
        XCTAssertTrue(MACAddress.matches("AA:BB:CC:11:22:33", "aa-bb-cc-11-22-33"))
        XCTAssertFalse(MACAddress.matches("AA:BB:CC:11:22:33", "AA:BB:CC:11:22:34"))
        XCTAssertFalse(MACAddress.matches(nil, "AA:BB:CC:11:22:33"))
        XCTAssertNil(MACAddress.normalized("123"))
    }

    func testAddressRefreshIdentity() {
        let saved = TVDevice(name: "[TV] Sala", brand: .samsung, ipAddress: "192.168.1.42", macAddress: "AA:BB:CC:11:22:33")
        let moved = TVDevice(name: "[TV] Sala", brand: .samsung, ipAddress: "192.168.1.57", macAddress: "aa:bb:cc:11:22:33")
        let other = TVDevice(name: "[TV] Quarto", brand: .samsung, ipAddress: "192.168.1.58", macAddress: "AA:BB:CC:99:99:99")
        XCTAssertTrue(TVAddressRefresher.isSameTV(saved, moved, strict: true))
        XCTAssertFalse(TVAddressRefresher.isSameTV(saved, other, strict: true))
        let lgSaved = TVDevice(name: "LG webOS (192.168.1.60)", brand: .lg, ipAddress: "192.168.1.60")
        let lgFound = TVDevice(name: "LG webOS (192.168.1.61)", brand: .lg, ipAddress: "192.168.1.61")
        XCTAssertFalse(TVAddressRefresher.isSameTV(lgSaved, lgFound, strict: true))
    }
}
