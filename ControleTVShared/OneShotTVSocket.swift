import Foundation

/// A JSON message exchanged with a TV.
struct TVMessage: @unchecked Sendable {
    let json: [String: Any]
    init(_ json: [String: Any]) { self.json = json }
    subscript(key: String) -> Any? { json[key] }
    var payload: [String: Any]? { json["payload"] as? [String: Any] }
}

/// Short-lived connection used by widgets and app launches.
/// `URLSessionWebSocketTask.receive()` ignores task cancellation, so racing it against a timer never
/// returns when the TV stays silent. Messages are collected by one loop here and callers wait on that.
actor OneShotTVSocket {
    private let session: URLSession
    private let task: URLSessionWebSocketTask
    private let tls: LocalNetworkTLSDelegate?
    private var inbox: [TVMessage] = []
    private(set) var receivedMessage = false
    private var isClosed = false

    init(url: URL, pinKey: String) {
        let tls = LocalNetworkTLSDelegate(pinKey: pinKey)
        self.tls = tls
        session = URLSession(configuration: .ephemeral, delegate: tls, delegateQueue: nil)
        task = session.webSocketTask(with: url)
        task.resume()
        Task { await self.pump() }
    }

    /// Short-lived socket with a caller-supplied TLS delegate, used by discovery to read a TV identity.
    init(url: URL, delegate: URLSessionDelegate) {
        self.tls = nil
        session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        task = session.webSocketTask(with: url)
        task.resume()
        Task { await self.pump() }
    }

    private func pump() async {
        while !isClosed {
            guard let message = try? await task.receive() else { isClosed = true; return }
            let data: Data
            switch message {
            case .string(let text): data = Data(text.utf8)
            case .data(let raw): data = raw
            @unknown default: continue
            }
            receivedMessage = true
            if let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] { inbox.append(TVMessage(json)) }
        }
    }

    /// First message accepted by `match`; nil on timeout or if the connection drops.
    func wait(_ timeout: TimeInterval, for match: @Sendable (TVMessage) -> Bool) async -> TVMessage? {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if let index = inbox.firstIndex(where: match) {
                let found = inbox[index]
                inbox.removeSubrange(...index)
                return found
            }
            if isClosed || Date() >= deadline || Task.isCancelled { return nil }
            try? await Task.sleep(nanoseconds: 15_000_000)
        }
    }

    func send(_ message: TVMessage) async -> Bool {
        guard let data = try? JSONSerialization.data(withJSONObject: message.json) else { return false }
        return await send(text: String(decoding: data, as: UTF8.self))
    }

    func send(text: String) async -> Bool {
        (try? await task.send(.string(text))) != nil
    }

    /// Opens a second socket on the same trusted session (LG pointer input).
    func sendOnce(text: String, to url: URL) async -> Bool {
        let pointer = session.webSocketTask(with: url)
        pointer.resume()
        // The send only completes after the handshake; give up if the TV never answers it.
        let guardTask = Task { try await Task.sleep(nanoseconds: 2_000_000_000); pointer.cancel() }
        let sent = (try? await pointer.send(.string(text))) != nil
        guardTask.cancel()
        if sent { try? await Task.sleep(nanoseconds: 250_000_000) }
        pointer.cancel(with: .goingAway, reason: nil)
        return sent
    }

    func trust() { tls?.commitPin() }

    func close() {
        isClosed = true
        task.cancel(with: .goingAway, reason: nil)
        session.invalidateAndCancel()
    }
}

extension OneShotTVSocket {
    /// Connects and waits until the TV accepts commands. Tries ws:// only for TVs that never used TLS.
    static func open(_ device: TVDevice, ports: TVPorts? = nil) async -> OneShotTVSocket? {
        guard device.hasLocalAddress else { return nil }
        let key = device.id.uuidString
        let ports = ports ?? (device.brand == .lg ? TVPorts(secure: 3001, insecure: 3000) : TVPorts(secure: 8002, insecure: 8001))
        for secure in [true, false] {
            let url = await MainActor.run {
                device.brand == .lg
                    ? LGTVController.buildWebSocketURL(ip: device.ipAddress, secure: secure, port: secure ? ports.secure : ports.insecure)
                    : SamsungTVController.buildWebSocketURL(
                        ip: device.ipAddress, secure: secure, token: device.authToken, port: secure ? ports.secure : ports.insecure)
            }
            guard let url else { return nil }
            let socket = OneShotTVSocket(url: url, pinKey: key)
            // Sending waits for the handshake, which takes a minute to fail when the TV is off.
            let watchdog = Task {
                try await Task.sleep(nanoseconds: 4_000_000_000)
                await socket.close()
            }
            let ready = device.brand == .lg ? await socket.registerLG(device) : await socket.waitForSamsung()
            watchdog.cancel()
            if ready {
                await socket.trust()
                return socket
            }
            let answered = await socket.receivedMessage
            await socket.close()
            guard !LocalNetworkTLSDelegate.consumeRejection(for: key), LocalNetworkTLSDelegate.allowsInsecureFallback(
                storedPin: LocalNetworkTLSDelegate.storedPin(for: key), receivedMessage: answered
            ) else { return nil }
        }
        return nil
    }

    private func waitForSamsung() async -> Bool {
        let events: Set<String> = ["ms.channel.connect", "ms.channel.unauthorized", "ms.channel.timeOut"]
        let answer = await wait(2.5) { events.contains($0["event"] as? String ?? "") }
        return answer?["event"] as? String == "ms.channel.connect"
    }

    /// Without a saved key the TV would only show a pairing prompt nobody is waiting for.
    private func registerLG(_ device: TVDevice) async -> Bool {
        guard let key = device.authToken, !key.isEmpty else { return false }
        guard await send(TVMessage(await LGTVController.makeHelloPayload(id: "s_hello"))) else { return false }
        let hello = await wait(1.5) { $0["id"] as? String == "s_hello" }
        if let expected = device.networkId, let hello,
           let uuid = await LGTVController.extractNetworkId(from: hello.json), uuid != expected { return false }
        guard await send(TVMessage(await LGTVController.makeRegisterPayload(id: "s_reg", clientKey: key))) else { return false }
        let answer = await wait(2.5) {
            $0["type"] as? String == "registered" || ($0["type"] as? String == "error" && $0["id"] as? String == "s_reg")
        }
        return answer?["type"] as? String == "registered"
    }

    /// Sends an SSAP request. nil means the TV did not answer; otherwise the reply, which may be an error.
    func request(_ uri: String, payload: [String: Any]? = nil, timeout: TimeInterval = 2) async -> TVMessage? {
        let id = "s_" + UUID().uuidString.prefix(8)
        guard await send(TVMessage(await LGTVController.makeRequestPayload(id: id, uri: uri, payload: payload))) else { return nil }
        return await wait(timeout) { $0["id"] as? String == id }
    }
}

extension TVMessage {
    /// Whether an SSAP reply reports success.
    var isAccepted: Bool {
        json["type"] as? String != "error" && (payload?["returnValue"] as? Bool ?? true)
    }
}
