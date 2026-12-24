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
    /// A command could not be sent because the connection died; it is retried after reconnecting.
    var onCommandSendFailed: (() -> Void)? { get set }
    /// The TV opened, changed or closed a text field.
    var onTextInputEvent: ((TVTextInputEvent) -> Void)? { get set }

    func connect()
    func disconnect()
    func sendKey(_ key: RemoteKey)
    func sendText(_ text: String)
    func sendEnter()
    /// Returns false when there is nothing this app can erase.
    @discardableResult func sendBackspace() -> Bool
    /// Makes the TV's focused text field hold exactly this text (live typing from the iPhone).
    func setFieldText(_ text: String)
    /// Confirms the text typed in the TV's field (closes the TV keyboard and submits).
    func submitText()
    func launchApp(_ app: StreamingApp)
    func switchInput(_ input: TVInputSource)
    func moveCursor(dx: Int, dy: Int)
    func clickCursor()
    func scrollCursor(dx: Int, dy: Int)
    /// Checks a connection that may have died unnoticed and reconnects if so.
    func verifyConnection()
}

extension TVController {
    var onTextInputEvent: ((TVTextInputEvent) -> Void)? {
        get { nil }
        set { }
    }
    func setFieldText(_ text: String) { sendText(text) }
    func submitText() { sendEnter() }
    var onCommandSendFailed: (() -> Void)? {
        get { nil }
        set { }
    }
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
    /// Automatic attempts after an unexpected drop or a failed connection, before asking the user.
    var retries = 2
    var retryDelay: TimeInterval = 1
    var pingInterval: TimeInterval = WebSocketKeepAlive.interval
    var pongTimeout: TimeInterval = WebSocketKeepAlive.pongTimeout
}

/// An app installed on the TV (reported by the TV itself).
struct TVInstalledApp: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let name: String
    let appType: Int?
}
