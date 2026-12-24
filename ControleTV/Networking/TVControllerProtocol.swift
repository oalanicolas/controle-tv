import Foundation

@MainActor
protocol TVController: AnyObject {
    var onStateChange: ((TVConnectionState) -> Void)? { get set }
    var onTokenReceived: ((String) -> Void)? { get set }
    var onVolumeUpdate: ((Int?, Bool?) -> Void)? { get set }
    var onInputsUpdate: (([TVInputSource]) -> Void)? { get set }
    var onAppsUpdate: (([TVInstalledApp]) -> Void)? { get set }
    var onTokenInvalidated: (() -> Void)? { get set }
    /// Reports a command that failed to send (socket died silently) and is being retried after reconnect.
    var onCommandSendFailed: (() -> Void)? { get set }

    func connect()
    func disconnect()
    func sendKey(_ key: RemoteKey)
    func sendText(_ text: String)
    func sendEnter()
    func sendBackspace()
    func launchApp(_ app: StreamingApp)
    func switchInput(_ input: TVInputSource)
    func moveCursor(dx: Int, dy: Int)
    func clickCursor()
    func scrollCursor(dx: Int, dy: Int)
    /// Called when the app returns to the foreground: ping the socket and reconnect if it went stale.
    func verifyConnectionOrReconnect()
}

extension TVController {
    var onAppsUpdate: (([TVInstalledApp]) -> Void)? {
        get { nil }
        set { }
    }
    var onTokenInvalidated: (() -> Void)? {
        get { nil }
        set { }
    }
    var onCommandSendFailed: (() -> Void)? {
        get { nil }
        set { }
    }
    func verifyConnectionOrReconnect() {}
}

/// An app installed on the TV (reported by the TV itself).
struct TVInstalledApp: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let name: String
    let appType: Int?
}
