import Darwin
import Foundation
import Network
import os

@MainActor
final class TVDiscoveryService: ObservableObject {
    @Published private(set) var discoveredTVs: [TVDevice] = []
    @Published private(set) var isScanning: Bool = false
    @Published private(set) var scanProgress: Double = 0
    @Published private(set) var statusMessage: String?

    private var scanTask: Task<Void, Never>?
    private var browsers: [NWBrowser] = []
    private var bonjourHintsByName: [String: TVBrand] = [:]

    func startScan() {
        stopScan()
        discoveredTVs = []
        isScanning = true
        scanProgress = 0.05
        statusMessage = "Procurando TVs na rede Wi-Fi..."

        startBonjourBrowsers()

        scanTask = Task { [weak self] in
            guard let self else { return }
            guard let localIP = Self.localWiFiIPv4() else {
                self.statusMessage = "Conecte o iPhone ao Wi-Fi da mesma rede das suas TVs."
                self.isScanning = false
                self.scanProgress = 0
                return
            }

            let parts = localIP.split(separator: ".")
            guard parts.count == 4 else {
                self.isScanning = false
                return
            }
            let prefix = "\(parts[0]).\(parts[1]).\(parts[2])"
            let selfOctet = Int(parts[3]) ?? -1

            let candidates = (1...254).filter { $0 != selfOctet }.map { "\(prefix).\($0)" }
            let total = Double(candidates.count)
            var completed = 0.0

            await withTaskGroup(of: TVDevice?.self) { group in
                let maxConcurrent = 32
                var iterator = candidates.makeIterator()

                for _ in 0..<maxConcurrent {
                    if let ip = iterator.next() {
                        group.addTask { await Self.probeHost(ip: ip) }
                    }
                }

                for await found in group {
                    if Task.isCancelled { break }
                    completed += 1
                    self.scanProgress = min(0.98, 0.05 + (completed / total) * 0.93)
                    if let tv = found {
                        self.mergeDiscovered(tv)
                    }
                    if let nextIP = iterator.next() {
                        group.addTask { await Self.probeHost(ip: nextIP) }
                    }
                }
            }

            if !Task.isCancelled {
                self.scanProgress = 1.0
                self.isScanning = false
                self.statusMessage = self.discoveredTVs.isEmpty
                    ? "Nenhuma TV encontrada automaticamente. Você pode adicionar pelo IP."
                    : "\(self.discoveredTVs.count) TV(s) encontrada(s) na rede."
            }
        }
    }

    func stopScan() {
        scanTask?.cancel()
        scanTask = nil
        for browser in browsers {
            browser.cancel()
        }
        browsers.removeAll()
        isScanning = false
    }

    private func mergeDiscovered(_ device: TVDevice) {
        if let idx = discoveredTVs.firstIndex(where: { $0.ipAddress == device.ipAddress }) {
            var current = discoveredTVs[idx]
            if current.name.hasPrefix("LG webOS (") && !device.name.hasPrefix("LG webOS (") {
                current.name = device.name
            }
            if current.macAddress == nil { current.macAddress = device.macAddress }
            if current.networkId == nil { current.networkId = device.networkId }
            if current.modelName == nil { current.modelName = device.modelName }
            discoveredTVs[idx] = current
        } else {
            discoveredTVs.append(device)
        }
    }

    // MARK: - Bonjour Browsing

    private func startBonjourBrowsers() {
        let services: [(String, TVBrand?)] = [
            ("_samsungmsf._tcp", .samsung),
            ("_webostv._tcp", .lg),
            ("_lg-smart-tv._tcp", .lg),
            ("_airplay._tcp", nil)
        ]

        for (serviceType, inferredBrand) in services {
            let params = NWParameters()
            params.includePeerToPeer = false
            let browser = NWBrowser(for: .bonjour(type: serviceType, domain: "local."), using: params)
            browser.browseResultsChangedHandler = { [weak self] results, _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    for result in results {
                        if case let .service(name, _, _, _) = result.endpoint {
                            let lower = name.lowercased()
                            let brand: TVBrand?
                            if let inferredBrand {
                                brand = inferredBrand
                            } else if lower.contains("samsung") || lower.contains("qled") || lower.contains("the frame") {
                                brand = .samsung
                            } else if lower.contains("lg") || lower.contains("webos") || lower.contains("oled") {
                                brand = .lg
                            } else {
                                brand = nil
                            }
                            if let brand {
                                self.bonjourHintsByName[name] = brand
                                self.resolveBonjourEndpoint(result.endpoint, name: name, brand: brand)
                            }
                        }
                    }
                }
            }
            browser.start(queue: .global(qos: .utility))
            browsers.append(browser)
        }
    }

    private func resolveBonjourEndpoint(_ endpoint: NWEndpoint, name: String, brand: TVBrand) {
        let conn = NWConnection(to: endpoint, using: .tcp)
        let done = OSAllocatedUnfairLock(initialState: false)

        conn.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                let shouldFinish = done.withLock { flag -> Bool in
                    if flag { return false }
                    flag = true
                    return true
                }
                guard shouldFinish else { return }
                if let remote = conn.currentPath?.remoteEndpoint,
                   case let .hostPort(host, _) = remote {
                    let ip = Self.cleanIPv4Host(host)
                    if let ip, LocalNetworkTLSDelegate.isPrivateLANIPv4(ip) {
                        Task { @MainActor [weak self] in
                            self?.mergeDiscovered(TVDevice(name: name, brand: brand, ipAddress: ip))
                        }
                    }
                }
                conn.cancel()
            case .failed, .cancelled:
                conn.cancel()
            default:
                break
            }
        }
        conn.start(queue: .global(qos: .utility))
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.5) {
            let shouldCancel = done.withLock { flag -> Bool in
                if flag { return false }
                flag = true
                return true
            }
            if shouldCancel { conn.cancel() }
        }
    }

    nonisolated private static func cleanIPv4Host(_ host: NWEndpoint.Host) -> String? {
        if case let .ipv4(addr) = host {
            return addr.debugDescription.split(separator: "%").first.map(String.init)
        }
        return nil
    }

    // MARK: - Unicast /24 Probes

    static func probeForRefresh(ip: String) async -> TVDevice? { await probeHost(ip: ip) }

    private static func probeHost(ip: String) async -> TVDevice? {
        // 1. Samsung Tizen REST info probe (http://<ip>:8001/api/v2/)
        if let samsung = await probeSamsung(ip: ip) {
            return samsung
        }
        // 2. LG webOS SSAP port probe (3001 TLS or 3000 WS)
        let open3001 = await probeTCPPort(ip: ip, port: 3001, timeoutSeconds: 0.65)
        let open3000 = open3001 ? false : await probeTCPPort(ip: ip, port: 3000, timeoutSeconds: 0.55)
        if open3001 || open3000 {
            return TVDevice(
                name: "LG webOS (\(ip))",
                brand: .lg,
                ipAddress: ip,
                modelName: "LG Smart TV",
                networkId: await lgNetworkId(ip: ip, secure: open3001)
            )
        }
        return nil
    }

    /// Asks an LG TV who it is. "hello" needs no pairing and shows nothing on the screen.
    nonisolated static func lgNetworkId(ip: String, secure: Bool, port: Int? = nil) async -> String? {
        guard let url = await LGTVController.buildWebSocketURL(ip: ip, secure: secure, port: port),
              let hello = try? JSONSerialization.data(withJSONObject: ["type": "hello", "id": "hello_0", "payload": [String: Any]()])
        else { return nil }
        let session = URLSession(configuration: .ephemeral, delegate: DiscoveryTLSDelegate(), delegateQueue: nil)
        let task = session.webSocketTask(with: url)
        task.resume()
        let timeout = Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            task.cancel(with: .goingAway, reason: nil)
        }
        defer {
            timeout.cancel()
            task.cancel(with: .goingAway, reason: nil)
            session.invalidateAndCancel()
        }
        do {
            try await task.send(.string(String(decoding: hello, as: UTF8.self)))
            guard case .string(let text) = try await task.receive(),
                  let json = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { return nil }
            return await LGTVController.extractNetworkId(from: json)
        } catch {
            return nil
        }
    }

    // MARK: - Finding a saved TV that changed address

    enum LocateResult: Equatable {
        case moved(String)
        case sameAddress
        case notFound
    }

    /// Scans the Wi-Fi network for a saved TV, without touching the published results.
    static func locate(_ tv: TVDevice) async -> LocateResult {
        guard tv.networkId != nil || tv.macAddress != nil, let localIP = localWiFiIPv4(wifiOnly: true) else { return .notFound }
        let prefix = localIP.split(separator: ".").dropLast().joined(separator: ".")
        let hosts = (1...254).map { "\(prefix).\($0)" }.filter { $0 != localIP }
        return await locate(tv, hosts: hosts) { await probeHost(ip: $0) }
    }

    static func locate(
        _ tv: TVDevice, hosts: [String], probe: @escaping @Sendable (String) async -> TVDevice?
    ) async -> LocateResult {
        await withTaskGroup(of: TVDevice?.self) { group in
            var iterator = hosts.makeIterator()
            for _ in 0..<32 {
                if let ip = iterator.next() { group.addTask { await probe(ip) } }
            }
            for await found in group {
                if let found, tv.isSameTV(as: found) == true {
                    group.cancelAll()
                    return found.ipAddress == tv.ipAddress ? .sameAddress : .moved(found.ipAddress)
                }
                if Task.isCancelled { break }
                if let ip = iterator.next() { group.addTask { await probe(ip) } }
            }
            return .notFound
        }
    }

    private static func probeSamsung(ip: String) async -> TVDevice? {
        guard let url = URL(string: "http://\(ip):8001/api/v2/") else { return nil }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 0.7
        config.timeoutIntervalForResource = 0.75
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let info = SamsungTVController.parseDeviceInfo(data: data) else {
                return nil
            }
            return TVDevice(
                name: info.name,
                brand: .samsung,
                ipAddress: ip,
                macAddress: info.wifiMac,
                modelName: info.modelName,
                networkId: info.networkId
            )
        } catch {
            return nil
        }
    }

    private static func probeTCPPort(ip: String, port: UInt16, timeoutSeconds: Double) async -> Bool {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return false }
        let host = NWEndpoint.Host(ip)

        return await withCheckedContinuation { continuation in
            let conn = NWConnection(host: host, port: nwPort, using: .tcp)
            let resumed = OSAllocatedUnfairLock(initialState: false)

            @Sendable func finish(_ ok: Bool) {
                let shouldResume = resumed.withLock { flag -> Bool in
                    if flag { return false }
                    flag = true
                    return true
                }
                if shouldResume {
                    conn.cancel()
                    continuation.resume(returning: ok)
                }
            }

            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    finish(true)
                case .failed, .cancelled:
                    finish(false)
                default:
                    break
                }
            }
            conn.start(queue: .global(qos: .utility))

            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeoutSeconds) {
                finish(false)
            }
        }
    }

    // MARK: - Local Wi-Fi IPv4 via getifaddrs

    static func localWiFiIPv4(wifiOnly: Bool = false) -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var fallbackIP: String?
        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = ptr {
            let interface = current.pointee
            let family = interface.ifa_addr.pointee.sa_family
            if family == UInt8(AF_INET) {
                let name = String(cString: interface.ifa_name)
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let res = getnameinfo(
                    interface.ifa_addr,
                    socklen_t(interface.ifa_addr.pointee.sa_len),
                    &hostname,
                    socklen_t(hostname.count),
                    nil,
                    0,
                    NI_NUMERICHOST
                )
                if res == 0 {
                    let ip = String(cString: hostname)
                    if LocalNetworkTLSDelegate.isPrivateLANIPv4(ip) {
                        if name == "en0" {
                            return ip
                        }
                        if !wifiOnly, fallbackIP == nil {
                            fallbackIP = ip
                        }
                    }
                }
            }
            ptr = interface.ifa_next
        }
        return fallbackIP
    }
}

/// Accepts a LAN TV's self-signed certificate just to read its public identity. Never used to send credentials.
private final class DiscoveryTLSDelegate: NSObject, URLSessionDelegate {
    func urlSession(
        _ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        let space = challenge.protectionSpace
        if space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           LocalNetworkTLSDelegate.isPrivateLANIPv4(space.host), let trust = space.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }
}
