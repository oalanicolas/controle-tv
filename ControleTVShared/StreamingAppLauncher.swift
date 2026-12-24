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
        /// False when the TV took the request without saying whether the app opened.
        var confirmed: Bool = true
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

    static func launchSamsungLocal(
        device: TVDevice, service: StreamingApp?, candidates: [String], installed: [TVInstalledApp], ports: TVPorts? = nil,
        rest: (String, String) async -> RESTResult = { await samsungRESTLaunch(ip: $0, appId: $1) }
    ) async -> Outcome {
        // 1) REST: the only path where the TV confirms the launch.
        var missing = Set<String>()
        attempts: for id in candidates {
            switch await rest(device.ipAddress, id) {
            case .launched: return Outcome(success: true, resolvedID: id, via: "rest")
            case .notInstalled: missing.insert(id)
            case .unreachable: break attempts // The next ID would only wait for the same timeout.
            }
        }

        // 2) Control channel, using the apps the TV reports when it does.
        guard let socket = await OneShotTVSocket.open(device, ports: ports) else {
            return Outcome(success: false, resolvedID: nil, via: "none", notInstalled: missing.count == candidates.count)
        }
        var apps = installed
        if apps.isEmpty {
            _ = await socket.send(TVMessage(await SamsungTVController.makeInstalledAppsRequest()))
            if let reply = await socket.wait(1.5, for: { $0["event"] as? String == "ed.installedApp.get" }) {
                apps = await SamsungTVController.parseInstalledApps(from: reply.json)
            }
        }
        let reported = service.flatMap { StreamingAppResolver.matchInstalled(service: $0, in: apps) }?.id
            ?? candidates.first { id in apps.contains { $0.id == id } }
        guard let id = reported ?? candidates.first(where: { !missing.contains($0) }) else {
            await socket.close()
            return Outcome(success: false, resolvedID: nil, via: "websocket", notInstalled: true)
        }
        let isNative = apps.first { $0.id == id }?.appType == 4
        let sent = await socket.send(TVMessage([
            "method": "ms.channel.emit",
            "params": ["event": "ed.apps.launch", "to": "host",
                       "data": ["appId": id, "action_type": isNative ? "NATIVE_LAUNCH" : "DEEP_LINK"]]
        ]))
        if sent { try? await Task.sleep(nanoseconds: 300_000_000) }
        await socket.close()
        return Outcome(success: sent, resolvedID: id, via: "websocket", confirmed: false)
    }

    // MARK: - LG (SSAP)

    static func launchLGLocal(
        device: TVDevice, service: StreamingApp?, fallbackCandidates: [String], ports: TVPorts? = nil
    ) async -> Outcome {
        guard let socket = await OneShotTVSocket.open(device, ports: ports) else {
            return Outcome(success: false, resolvedID: nil, via: "none")
        }
        let outcome = await launchLG(service: service, candidates: fallbackCandidates, through: socket)
        await socket.close()
        return outcome
    }

    private static func launchLG(service: StreamingApp?, candidates: [String], through socket: OneShotTVSocket) async -> Outcome {
        var candidates = candidates
        if let service,
           let points = await socket.request("ssap://com.webos.applicationManager/listLaunchPoints")?.payload?["launchPoints"] as? [[String: Any]] {
            let apps = points.compactMap { item in
                (item["id"] as? String).map { TVInstalledApp(id: $0, name: (item["title"] as? String) ?? $0, appType: nil) }
            }
            if let match = StreamingAppResolver.matchInstalled(service: service, in: apps) {
                candidates = [match.id] + candidates.filter { $0 != match.id }
            }
        }
        for id in candidates {
            guard let reply = await socket.request("ssap://system.launcher/launch", payload: ["id": id], timeout: 4) else {
                return Outcome(success: false, resolvedID: nil, via: "ssap")
            }
            if reply.isAccepted { return Outcome(success: true, resolvedID: id, via: "ssap") }
        }
        return Outcome(success: false, resolvedID: nil, via: "ssap", notInstalled: true)
    }

    // MARK: - SmartThings cloud

    @MainActor
    static func launchSmartThings(cloudDeviceId: String, candidates: [String]) async -> Outcome {
        let cloud = CloudAccounts()
        for id in candidates.prefix(3) {
            do {
                try await cloud.withSmartThings {
                    try await $0.send(deviceId: cloudDeviceId, capability: "custom.launchapp", command: "launchApp", arguments: [id])
                }
                return Outcome(success: true, resolvedID: id, via: "cloud", confirmed: false)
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
                outcome = await launchSamsungLocal(device: device, service: service, candidates: candidates, installed: installed)
            case .lg:
                outcome = await launchLGLocal(device: device, service: service, fallbackCandidates: candidates)
            }
        }
        if !outcome.success, device.cloudProvider == .smartThings, let cid = device.cloudDeviceId, !cid.isEmpty {
            outcome = await launchSmartThings(cloudDeviceId: cid, candidates: candidates)
        }
        if outcome.success, outcome.confirmed, let id = outcome.resolvedID {
            StreamingAppResolver.storeResolved(tvId: device.id, serviceId: service.id, appId: id)
        }
        return outcome
    }
}
