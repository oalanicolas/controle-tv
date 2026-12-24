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

        var succeeded = await sendLocalKey(key, to: device)
        let sentLocally = succeeded
        if !succeeded, device.hasCloudLink {
            succeeded = await sendCloudKey(device: device, key: key)
        }

        var status = succeeded ? actionLabel : "Sem conexão"
        // The TV is off the network: wake it. Never combined with the power key, which would turn it off again.
        if key == .power, !succeeded, let mac = device.macAddress, !mac.isEmpty,
           (try? WakeOnLAN.wake(macAddress: mac, ipAddress: device.hasLocalAddress ? device.ipAddress : nil)) != nil {
            succeeded = true
            status = "Ligando"
        }
        AppGroup.recordWidgetAction(status)
        await LiveActivityManager.updateRunningActivities(
            tvName: device.name,
            brand: device.brand,
            transportLabel: succeeded ? (sentLocally || status == "Ligando" ? "Wi-Fi" : "Nuvem") : "Sem conexão",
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

        var succeeded = false
        if let service = StreamingApp.defaults.first(where: { $0.id == appId }) {
            let outcome = await StreamingAppLauncher.launch(service: service, on: device)
            succeeded = outcome.success
        } else {
            // Raw TV app id (not one of the known services).
            if device.hasLocalAddress {
                switch device.brand {
                case .samsung:
                    let o = await StreamingAppLauncher.launchSamsungLocal(device: device, service: nil, candidates: [appId], installed: [])
                    succeeded = o.success
                case .lg:
                    let o = await StreamingAppLauncher.launchLGLocal(device: device, service: nil, fallbackCandidates: [appId])
                    succeeded = o.success
                }
            }
            if !succeeded, device.cloudProvider == .smartThings, let cid = device.cloudDeviceId {
                succeeded = (await StreamingAppLauncher.launchSmartThings(cloudDeviceId: cid, candidates: [appId])).success
            }
        }

        let status = succeeded ? appName : "Não abriu"
        AppGroup.recordWidgetAction(status)
        await LiveActivityManager.updateRunningActivities(
            tvName: device.name,
            brand: device.brand,
            transportLabel: device.hasLocalAddress ? "Wi-Fi" : "Nuvem",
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

    // MARK: - Local network

    static func sendLocalKey(_ key: RemoteKey, to device: TVDevice, ports: TVPorts? = nil) async -> Bool {
        // The power key is a toggle: with the TV off the network there is nothing to toggle.
        if key == .power, device.brand == .samsung, ports == nil,
           await SamsungTVController.fetchPower(ip: device.ipAddress) == .unreachable { return false }
        guard let socket = await OneShotTVSocket.open(device, ports: ports) else { return false }
        let sent: Bool
        switch device.brand {
        case .samsung:
            sent = await socket.send(TVMessage(await SamsungTVController.makeKeyPayload(key: SamsungTVController.samsungKeyCode(for: key))))
            // Closing right away can drop the key before the TV handles it.
            if sent { try? await Task.sleep(nanoseconds: 250_000_000) }
        case .lg:
            sent = await sendLGKey(key, through: socket)
        }
        await socket.close()
        return sent
    }

    private static func sendLGKey(_ key: RemoteKey, through socket: OneShotTVSocket) async -> Bool {
        func run(_ uri: String, _ payload: [String: Any]? = nil) async -> Bool {
            await socket.request(uri, payload: payload)?.isAccepted ?? false
        }
        switch key {
        case .power: return await run("ssap://system/turnOff")
        case .volumeUp: return await run("ssap://audio/volumeUp")
        case .volumeDown: return await run("ssap://audio/volumeDown")
        case .channelUp: return await run("ssap://tv/channelUp")
        case .channelDown: return await run("ssap://tv/channelDown")
        case .mute:
            let volume = await socket.request("ssap://audio/getVolume")?.payload
            let muted = volume?["muted"] as? Bool
                ?? (volume?["volumeStatus"] as? [String: Any])?["muteStatus"] as? Bool ?? false
            return await run("ssap://audio/setMute", ["mute": !muted])
        case .playPause:
            let players = await socket.request("ssap://com.webos.media/getForegroundAppInfo", timeout: 1)?
                .payload?["foregroundAppInfo"] as? [[String: Any]] ?? []
            let pause = await LGTVController.shouldPause(players: players) ?? !AppGroup.widgetPaused
            AppGroup.widgetPaused = pause
            return await run(pause ? "ssap://media.controls/pause" : "ssap://media.controls/play")
        case .play: return await run("ssap://media.controls/play")
        case .pause: return await run("ssap://media.controls/pause")
        case .stop: return await run("ssap://media.controls/stop")
        case .rewind: return await run("ssap://media.controls/rewind")
        case .fastForward: return await run("ssap://media.controls/fastForward")
        default:
            guard let name = await LGTVController.pointerButtonName(for: key),
                  let reply = await socket.request("ssap://com.webos.service.networkinput/getPointerInputSocket"),
                  let url = (reply.payload?["socketPath"] as? String).flatMap(URL.init(string:)) else { return false }
            return await socket.sendOnce(text: await LGTVController.makePointerButtonFrame(name: name), to: url)
        }
    }

    // MARK: - Cloud Fallback

    @MainActor
    private static func sendCloudKey(device: TVDevice, key: RemoteKey) async -> Bool {
        guard let cid = device.cloudDeviceId, !cid.isEmpty, let provider = device.cloudProvider else { return false }
        do {
            switch provider {
            case .smartThings:
                try await CloudAccounts().withSmartThings { client in
                    switch key {
                    case .power:
                        let isOn = try await client.status(deviceId: cid).power == "on"
                        try await client.send(deviceId: cid, capability: "switch", command: isOn ? "off" : "on")
                    case .mute:
                        let muted = try await client.status(deviceId: cid).muted ?? false
                        try await client.send(deviceId: cid, capability: "audioMute", command: muted ? "unmute" : "mute")
                    default:
                        var key = key
                        if key == .playPause {
                            AppGroup.widgetPaused.toggle()
                            key = AppGroup.widgetPaused ? .pause : .play
                        }
                        guard let cmd = SmartThingsAPI.command(for: key) else { throw CloudError.unsupported }
                        try await client.send(deviceId: cid, capability: cmd.capability, command: cmd.command, arguments: cmd.arguments)
                    }
                }
            case .lgThinQ:
                guard let token = KeychainStore.read(.lgThinQPAT),
                      let payload = LGThinQAPI.controlPayload(for: key, currentPower: "POWER_ON") else { return false }
                try await LGThinQClient(token: token).control(deviceId: cid, payload: payload)
            }
            return true
        } catch {
            return false
        }
    }
}
