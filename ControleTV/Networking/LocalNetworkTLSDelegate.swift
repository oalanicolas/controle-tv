import Foundation
import CryptoKit
import Security

extension Notification.Name {
    /// Posted on the main queue when a LAN TV presents a certificate different from the pinned one.
    static let tvCertificateChanged = Notification.Name("com.alanicolas.controletv.tvCertificateChanged")
}

/// Trust-On-First-Use pinning for self-signed TV certificates (Samsung :8002, LG :3001).
/// Only private LAN IPv4 hosts are eligible. On first connection the leaf certificate SHA-256
/// is held for the attempt and stored only after the TV accepts the pairing (`commitPin`); later
/// connections must present the same certificate, otherwise the connection is rejected.
final class LocalNetworkTLSDelegate: NSObject, URLSessionDelegate, @unchecked Sendable {
    static let pinsKey = "com.alanicolas.controletv.tofuPins.v1"
    private static let lock = NSLock()

    /// Identifies the TV the certificate belongs to. Not the IP: the router may hand that to another device.
    private let pinKey: String

    init(pinKey: String) {
        self.pinKey = pinKey
    }

    static func isPrivateLANIPv4(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }

        var octets: [UInt8] = []
        octets.reserveCapacity(4)
        for part in parts {
            guard !part.isEmpty, part.allSatisfy(\.isASCII), let value = UInt8(part) else {
                return false
            }
            if part.count > 1 && part.first == "0" {
                return false
            }
            octets.append(value)
        }

        let a = octets[0]
        let b = octets[1]

        // 10.0.0.0/8
        if a == 10 { return true }
        // 172.16.0.0/12
        if a == 172 && (16...31).contains(b) { return true }
        // 192.168.0.0/16
        if a == 192 && b == 168 { return true }
        // 169.254.0.0/16 (link-local)
        if a == 169 && b == 254 { return true }

        return false
    }

    enum PinDecision: Equatable {
        case firstUse
        case match
        case mismatch
    }

    static func decide(stored: String?, presented: String) -> PinDecision {
        guard let stored, !stored.isEmpty else { return .firstUse }
        return stored.lowercased() == presented.lowercased() ? .match : .mismatch
    }

    static func fingerprint(of certificateData: Data) -> String {
        SHA256.hash(data: certificateData).map { String(format: "%02x", $0) }.joined()
    }

    /// `nil` is the store shared with the widgets: the Keychain copy when available, else this process's own.
    private static func loadPins(_ defaults: UserDefaults?) -> [String: String] {
        func pins(_ source: UserDefaults) -> [String: String]? { source.dictionary(forKey: pinsKey) as? [String: String] }
        if let defaults { return pins(defaults) ?? [:] }
        return AppGroup.loadSharedPins() ?? pins(AppGroup.defaults) ?? pins(.standard) ?? [:]
    }

    private static func savePins(_ pins: [String: String], _ defaults: UserDefaults?) {
        (defaults ?? AppGroup.defaults).set(pins, forKey: pinsKey)
        if defaults == nil { AppGroup.saveSharedPins(pins) }
    }

    static func storedPin(for key: String, defaults: UserDefaults? = nil) -> String? {
        lock.lock(); defer { lock.unlock() }
        return loadPins(defaults)[key]
    }

    static func storePin(_ fingerprint: String, for key: String, defaults: UserDefaults? = nil) {
        lock.lock(); defer { lock.unlock() }
        var pins = loadPins(defaults)
        pins[key] = fingerprint
        savePins(pins, defaults)
    }

    static func resetPin(for key: String, defaults: UserDefaults? = nil) {
        lock.lock(); defer { lock.unlock() }
        var pins = loadPins(defaults)
        pins.removeValue(forKey: key)
        savePins(pins, defaults)
    }

    /// Plain ws:// is only for older TVs that never completed a TLS session. Once a certificate is pinned,
    /// or the TV already answered on this attempt, falling back would expose the pairing key.
    static func allowsInsecureFallback(storedPin: String?, receivedMessage: Bool) -> Bool {
        (storedPin ?? "").isEmpty && !receivedMessage
    }

    /// Up to v1.1 pins were stored by IP address. Moves them to the TV saved with that address.
    static func migrateHostPins(to tvs: [(key: String, host: String)], defaults: UserDefaults? = nil) {
        lock.lock(); defer { lock.unlock() }
        var pins = loadPins(defaults)
        let hostPins = pins.filter { isPrivateLANIPv4($0.key) }
        guard !hostPins.isEmpty else { return }
        for tv in tvs where pins[tv.key] == nil {
            if let pin = hostPins[tv.host] { pins[tv.key] = pin }
        }
        hostPins.keys.forEach { pins.removeValue(forKey: $0) }
        savePins(pins, defaults)
    }

    /// Certificate seen on a first connection, waiting for the TV to accept the pairing.
    private var pendingPin: String?

    func commitPin() {
        Self.lock.lock()
        let pending = pendingPin
        pendingPin = nil
        Self.lock.unlock()
        if let pending { Self.storePin(pending, for: pinKey) }
    }

    /// Returns false when a different certificate shows up within the same first-use attempt.
    private func holdPin(_ fingerprint: String) -> Bool {
        Self.lock.lock(); defer { Self.lock.unlock() }
        if let pendingPin { return pendingPin == fingerprint }
        pendingPin = fingerprint
        return true
    }

    func discardPendingPin() {
        Self.lock.lock(); defer { Self.lock.unlock() }
        pendingPin = nil
    }

    static func leafFingerprint(of trust: SecTrust) -> String? {
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first else { return nil }
        let data = SecCertificateCopyData(leaf) as Data
        return fingerprint(of: data)
    }

    /// TVs whose last TLS handshake was rejected because the pinned certificate changed.
    private static var rejectedKeys = Set<String>()

    static func consumeRejection(for key: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return rejectedKeys.remove(key) != nil
    }

    private static func markRejected(_ key: String) {
        lock.lock(); defer { lock.unlock() }
        rejectedKeys.insert(key)
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        let space = challenge.protectionSpace
        if space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           Self.isPrivateLANIPv4(space.host),
           let trust = space.serverTrust {
            let host = space.host
            guard let presented = Self.leafFingerprint(of: trust) else {
                completionHandler(.cancelAuthenticationChallenge, nil)
                return
            }
            switch Self.decide(stored: Self.storedPin(for: pinKey), presented: presented) {
            case .firstUse:
                if holdPin(presented) {
                    completionHandler(.useCredential, URLCredential(trust: trust))
                } else {
                    completionHandler(.cancelAuthenticationChallenge, nil)
                }
            case .match:
                completionHandler(.useCredential, URLCredential(trust: trust))
            case .mismatch:
                Self.markRejected(pinKey)
                DispatchQueue.main.async { [pinKey] in
                    NotificationCenter.default.post(name: .tvCertificateChanged, object: nil, userInfo: ["host": host, "tv": pinKey])
                }
                completionHandler(.cancelAuthenticationChallenge, nil)
            }
            return
        }
        completionHandler(.performDefaultHandling, nil)
    }
}
