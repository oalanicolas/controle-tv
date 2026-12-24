import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

/// Fast, one-shot TV command runner used by Home Screen widgets, Live Activities, and Control Center controls.
/// Tries local Wi-Fi first (~1.5s timeout), then automatically falls back to SmartThings / LG ThinQ cloud.
enum WidgetCommandRunner {

    static func sendKey(_ key: RemoteKey) async {
        let device = await MainActor.run { () -> TVDevice? in
            let store = TVStore()
            return store.selectedTV
        }
        guard let device else {
            AppGroup.recordWidgetAction("Nenhuma TV salva")
            return
        }

        let actionLabel = displayLabel(for: key)

        // For Power, also fire Wake-on-LAN in case the TV is asleep on LAN.
        if key == .power, let mac = device.macAddress, !mac.isEmpty {
            _ = try? WakeOnLAN.wake(macAddress: mac, ipAddress: device.hasLocalAddress ? device.ipAddress : nil)
        }

        var succeeded = false
        if device.hasLocalAddress {
            switch device.brand {
            case .samsung:
                succeeded = await sendSamsungLocal(device: device, payload: await MainActor.run { SamsungTVController.makeKeyPayload(key: SamsungTVController.samsungKeyCode(for: key)) })
            case .lg:
                succeeded = await sendLGLocalKey(device: device, key: key)
            }
        }

        if !succeeded, device.hasCloudLink {
            succeeded = await sendCloudKey(device: device, key: key)
        }

        let status = succeeded ? actionLabel : "Sem conexão"
        AppGroup.recordWidgetAction(status)
        await LiveActivityManager.updateRunningActivities(
            tvName: device.name,
            brand: device.brand,
            transportLabel: succeeded ? (device.hasLocalAddress ? "Wi-Fi" : "Nuvem") : "Sem conexão",
            lastAction: status
        )
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    static func launchApp(appId: String, appName: String) async {
        let device = await MainActor.run { () -> TVDevice? in
            let store = TVStore()
            return store.selectedTV
        }
        guard let device else {
            AppGroup.recordWidgetAction("Nenhuma TV salva")
            return
        }

        let streamingApp = StreamingApp.defaults.first(where: { $0.id == appId })
        let installed = AppGroup.loadInstalledApps(for: device.id)
        let resolvedSamsungId: String = {
            if let streamingApp,
               let match = installed.first(where: { item in
                   let n = item.name.lowercased()
                   if streamingApp.id == "max" {
                       return n == "max" || n.hasPrefix("max ") || n.contains("hbo")
                   }
                   return streamingApp.matchKeywords.contains(where: { n.contains($0) })
               }) {
                return match.id
            }
            return streamingApp?.samsungAppId ?? appId
        }()
        let resolvedLGId = streamingApp?.lgAppId ?? appId

        var succeeded = false
        if device.hasLocalAddress {
            switch device.brand {
            case .samsung:
                succeeded = await sendSamsungLocal(device: device, payload: await MainActor.run { SamsungTVController.makeAppLaunchPayload(appId: resolvedSamsungId) })
            case .lg:
                succeeded = await sendLGLocalSSAP(device: device, uri: "ssap://system.launcher/launch", payload: ["id": resolvedLGId])
            }
        }

        if !succeeded, device.cloudProvider == .smartThings, let cid = device.cloudDeviceId,
           let token = KeychainStore.read(.smartThingsPAT) {
            do {
                try await SmartThingsClient(token: token).send(
                    deviceId: cid,
                    capability: "custom.launchapp",
                    command: "launchApp",
                    arguments: [resolvedSamsungId]
                )
                succeeded = true
            } catch {
                succeeded = false
            }
        }

        let status = succeeded ? appName : "Sem conexão"
        AppGroup.recordWidgetAction(status)
        await LiveActivityManager.updateRunningActivities(
            tvName: device.name,
            brand: device.brand,
            transportLabel: succeeded ? (device.hasLocalAddress ? "Wi-Fi" : "Nuvem") : "Sem conexão",
            lastAction: status
        )
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    static func cycleActiveTV() async -> TVDevice? {
        let next = await MainActor.run { () -> TVDevice? in
            let store = TVStore()
            return store.cycleSelectedTV()
        }
        if let next {
            AppGroup.recordWidgetAction(next.name)
            await LiveActivityManager.updateRunningActivities(
                tvName: next.name,
                brand: next.brand,
                transportLabel: next.hasLocalAddress ? "Wi-Fi" : "Nuvem",
                lastAction: nil
            )
        }
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
        return next
    }

    static func displayLabel(for key: RemoteKey) -> String {
        switch key {
        case .power: return "Energia"
        case .volumeUp: return "Vol +"
        case .volumeDown: return "Vol −"
        case .mute: return "Mudo"
        case .playPause, .play, .pause: return "Play/Pause"
        case .back: return "Voltar"
        case .home: return "Início"
        case .up: return "Cima"
        case .down: return "Baixo"
        case .left: return "Esquerda"
        case .right: return "Direita"
        case .enter: return "OK"
        case .source: return "Entradas"
        default: return key.rawValue
        }
    }

    // MARK: - Samsung One-Shot Local Send

    private static func sendSamsungLocal(device: TVDevice, payload: [String: Any]) async -> Bool {
        if await sendSamsungAttempt(device: device, secure: true, payload: payload) {
            return true
        }
        if LocalNetworkTLSDelegate.consumeRejection(for: device.ipAddress) {
            return false
        }
        return await sendSamsungAttempt(device: device, secure: false, payload: payload)
    }

    private static func sendSamsungAttempt(device: TVDevice, secure: Bool, payload: [String: Any]) async -> Bool {
        guard let url = await SamsungTVController.buildWebSocketURL(ip: device.ipAddress, secure: secure, token: device.authToken),
              let jsonData = try? JSONSerialization.data(withJSONObject: payload),
              let jsonString = String(data: jsonData, encoding: .utf8) else {
            return false
        }

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 1.6
        config.timeoutIntervalForResource = 2.5
        let delegate = LocalNetworkTLSDelegate()
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        let ws = session.webSocketTask(with: url)
        ws.resume()
        defer {
            ws.cancel(with: .goingAway, reason: nil)
            session.invalidateAndCancel()
        }

        do {
            // Wait for initial ms.channel.connect with ~1.5s timeout
            let connected = try await withTimeout(seconds: 1.5) {
                let msg = try await ws.receive()
                if case .string(let text) = msg,
                   let data = text.data(using: .utf8),
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let event = obj["event"] as? String {
                    return event == "ms.channel.connect"
                }
                return true
            }
            guard connected else { return false }

            try await ws.send(.string(jsonString))
            try? await Task.sleep(nanoseconds: 250_000_000)
            return true
        } catch {
            return false
        }
    }

    // MARK: - LG One-Shot Local Send

    private static func sendLGLocalKey(device: TVDevice, key: RemoteKey) async -> Bool {
        switch key {
        case .power:
            return await sendLGLocalSSAP(device: device, uri: "ssap://system/turnOff")
        case .volumeUp:
            return await sendLGLocalSSAP(device: device, uri: "ssap://audio/volumeUp")
        case .volumeDown:
            return await sendLGLocalSSAP(device: device, uri: "ssap://audio/volumeDown")
        case .mute:
            return await sendLGLocalSSAP(device: device, uri: "ssap://audio/setMute", payload: ["mute": true])
        case .play, .playPause:
            return await sendLGLocalSSAP(device: device, uri: "ssap://media.controls/play")
        case .pause:
            return await sendLGLocalSSAP(device: device, uri: "ssap://media.controls/pause")
        default:
            if let buttonName = await LGTVController.pointerButtonName(for: key) {
                return await sendLGLocalPointerButton(device: device, buttonName: buttonName)
            }
            return false
        }
    }

    private static func sendLGLocalSSAP(device: TVDevice, uri: String, payload: [String: Any]? = nil) async -> Bool {
        if await sendLGAttempt(device: device, secure: true, uri: uri, payload: payload, pointerButton: nil) {
            return true
        }
        if LocalNetworkTLSDelegate.consumeRejection(for: device.ipAddress) {
            return false
        }
        return await sendLGAttempt(device: device, secure: false, uri: uri, payload: payload, pointerButton: nil)
    }

    private static func sendLGLocalPointerButton(device: TVDevice, buttonName: String) async -> Bool {
        if await sendLGAttempt(device: device, secure: true, uri: nil, payload: nil, pointerButton: buttonName) {
            return true
        }
        if LocalNetworkTLSDelegate.consumeRejection(for: device.ipAddress) {
            return false
        }
        return await sendLGAttempt(device: device, secure: false, uri: nil, payload: nil, pointerButton: buttonName)
    }

    private static func sendLGAttempt(
        device: TVDevice,
        secure: Bool,
        uri: String?,
        payload: [String: Any]?,
        pointerButton: String?
    ) async -> Bool {
        guard let url = await LGTVController.buildWebSocketURL(ip: device.ipAddress, secure: secure) else {
            return false
        }

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 1.6
        config.timeoutIntervalForResource = 3.0
        let delegate = LocalNetworkTLSDelegate()
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        let ws = session.webSocketTask(with: url)
        ws.resume()
        defer {
            ws.cancel(with: .goingAway, reason: nil)
            session.invalidateAndCancel()
        }

        func sendJSON(_ dict: [String: Any]) async throws {
            let data = try JSONSerialization.data(withJSONObject: dict)
            guard let text = String(data: data, encoding: .utf8) else { return }
            try await ws.send(.string(text))
        }

        do {
            try await withTimeout(seconds: 1.8) {
                try await sendJSON(await LGTVController.makeHelloPayload(id: "w_hello"))
                // Read hello response (or error) then register
                _ = try? await ws.receive()
                try await sendJSON(await LGTVController.makeRegisterPayload(id: "w_reg", clientKey: device.authToken))

                // Wait until registered
                for _ in 0..<4 {
                    let msg = try await ws.receive()
                    if case .string(let text) = msg,
                       let data = text.data(using: .utf8),
                       let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                       let type = obj["type"] as? String {
                        if type == "registered" { return }
                        if type == "error" { throw URLError(.userAuthenticationRequired) }
                    }
                }
            }

            if let uri {
                var req: [String: Any] = ["id": "w_cmd", "type": "request", "uri": uri]
                if let payload { req["payload"] = payload }
                try await sendJSON(req)
                try? await Task.sleep(nanoseconds: 250_000_000)
                return true
            }

            if let pointerButton {
                let req: [String: Any] = [
                    "id": "w_ptr",
                    "type": "request",
                    "uri": "ssap://com.webos.service.networkinput/getPointerInputSocket"
                ]
                try await sendJSON(req)
                let socketURL: URL? = try await withTimeout(seconds: 1.2) {
                    for _ in 0..<4 {
                        let msg = try await ws.receive()
                        if case .string(let text) = msg,
                           let data = text.data(using: .utf8),
                           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                           let pl = obj["payload"] as? [String: Any],
                           let path = pl["socketPath"] as? String,
                           let u = URL(string: path) {
                            return u
                        }
                    }
                    return nil
                }
                guard let socketURL else { return false }
                let ptr = session.webSocketTask(with: socketURL)
                ptr.resume()
                defer { ptr.cancel(with: .goingAway, reason: nil) }
                try await ptr.send(.string(await LGTVController.makePointerButtonFrame(name: pointerButton)))
                try? await Task.sleep(nanoseconds: 250_000_000)
                return true
            }
            return false
        } catch {
            return false
        }
    }

    // MARK: - Cloud Fallback

    private static func sendCloudKey(device: TVDevice, key: RemoteKey) async -> Bool {
        guard let cid = device.cloudDeviceId, !cid.isEmpty, let provider = device.cloudProvider else {
            return false
        }
        switch provider {
        case .smartThings:
            guard let token = KeychainStore.read(.smartThingsPAT) else { return false }
            let client = SmartThingsClient(token: token)
            do {
                if key == .power {
                    try await client.send(deviceId: cid, capability: "switch", command: "off")
                    return true
                }
                if key == .mute {
                    try await client.send(deviceId: cid, capability: "audioMute", command: "mute")
                    return true
                }
                guard let cmd = SmartThingsAPI.command(for: key) else { return false }
                try await client.send(deviceId: cid, capability: cmd.capability, command: cmd.command, arguments: cmd.arguments)
                return true
            } catch {
                return false
            }

        case .lgThinQ:
            guard let token = KeychainStore.read(.lgThinQPAT),
                  let payload = LGThinQAPI.controlPayload(for: key, currentPower: "POWER_ON") else {
                return false
            }
            do {
                try await LGThinQClient(token: token).control(deviceId: cid, payload: payload)
                return true
            } catch {
                return false
            }
        }
    }

    private static func withTimeout<T: Sendable>(seconds: Double, operation: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                throw URLError(.timedOut)
            }
            guard let first = try await group.next() else {
                throw URLError(.timedOut)
            }
            group.cancelAll()
            return first
        }
    }
}
