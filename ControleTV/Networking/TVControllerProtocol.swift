import Foundation

@MainActor
protocol TVController: AnyObject {
    var onStateChange: ((TVConnectionState) -> Void)? { get set }
    var onTokenReceived: ((String) -> Void)? { get set }
    var onVolumeUpdate: ((Int?, Bool?) -> Void)? { get set }
    var onInputsUpdate: (([TVInputSource]) -> Void)? { get set }
    var onAppsUpdate: (([TVInstalledApp]) -> Void)? { get set }
    var onTokenInvalidated: (() -> Void)? { get set }
    var onMACReceived: ((String) -> Void)? { get set }
    var onNetworkIdReceived: ((String) -> Void)? { get set }

    func connect()
    func disconnect()
    func sendKey(_ key: RemoteKey)
    func sendText(_ text: String)
    func sendEnter()
    /// Returns false when there is nothing this app can erase.
    @discardableResult func sendBackspace() -> Bool
    func launchApp(_ app: StreamingApp)
    func switchInput(_ input: TVInputSource)
    func moveCursor(dx: Int, dy: Int)
    func clickCursor()
    func scrollCursor(dx: Int, dy: Int)
}

extension TVController {
    var onNetworkIdReceived: ((String) -> Void)? {
        get { nil }
        set { }
    }
    var onMACReceived: ((String) -> Void)? {
        get { nil }
        set { }
    }
    var onAppsUpdate: (([TVInstalledApp]) -> Void)? {
        get { nil }
        set { }
    }
    var onTokenInvalidated: (() -> Void)? {
        get { nil }
        set { }
    }
}

struct TVPorts {
    let secure: Int
    let insecure: Int
}

/// How long to keep reconnecting after sending the Wake-on-LAN packet.
struct TVWakeTiming {
    var wakeTimeout: TimeInterval = 45
    var wakeInterval: TimeInterval = 3
}

/// An app installed on the TV (reported by the TV itself).
struct TVInstalledApp: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let name: String
    let appType: Int?
}
