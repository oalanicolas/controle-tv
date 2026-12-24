import Foundation

/// WebSocket keep-alive helpers shared by the Samsung and LG controllers.
enum WebSocketKeepAlive {
    /// Interval between keep-alive pings while connected.
    static let interval: TimeInterval = 15
    /// How long to wait for the pong before declaring the socket dead.
    static let pongTimeout: TimeInterval = 5

    /// Sends a ping and returns false if it errors or no pong arrives within the timeout.
    static func ping(_ task: URLSessionWebSocketTask, timeout: TimeInterval = pongTimeout) async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let box = PingResultBox(continuation)
            task.sendPing { error in
                box.finish(error == nil)
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                box.finish(false)
            }
        }
    }
}

private final class PingResultBox: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Bool, Never>?

    init(_ continuation: CheckedContinuation<Bool, Never>) {
        self.continuation = continuation
    }

    func finish(_ value: Bool) {
        lock.lock()
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.resume(returning: value)
    }
}

/// Normalizes MAC addresses for comparison ("AA:BB:CC:11:22:33" == "aa-bb-cc-11-22-33").
enum MACAddress {
    static func normalized(_ mac: String?) -> String? {
        guard let mac else { return nil }
        let cleaned = mac.lowercased().filter { $0.isHexDigit }
        return cleaned.count == 12 ? cleaned : nil
    }

    static func matches(_ a: String?, _ b: String?) -> Bool {
        guard let x = normalized(a), let y = normalized(b) else { return false }
        return x == y
    }
}
