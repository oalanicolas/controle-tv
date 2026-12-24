import Foundation

/// What kind of text field the TV has focused, so the iPhone keyboard can match it.
enum TVTextFieldKind: String, Equatable, Sendable {
    case text
    case search
    case email
    case password
    case url
    case number
    case phone
}

/// A text field opening, changing or closing on the TV.
struct TVTextInputEvent: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// The TV opened (focused) a text field.
        case began
        /// The TV reported the current contents of the focused field.
        case updated
        /// The TV closed its text field.
        case ended
    }

    var kind: Kind
    var field: TVTextFieldKind
    /// Current text of the field, when the TV tells us.
    var text: String?

    init(kind: Kind, field: TVTextFieldKind = .text, text: String? = nil) {
        self.kind = kind
        self.field = field
        self.text = text
    }
}

/// Turns the TVs' keyboard messages into TVTextInputEvent.
enum TVTextInputParser {
    // MARK: Samsung

    /// Samsung sends the field type in ms.remote.imeStart as "input" or "password"
    /// (the official multiscreen SDK treats anything that is not "input" as a password field).
    static func samsung(event: String, data: Any?) -> TVTextInputEvent? {
        switch event {
        case "ms.remote.imeStart":
            return TVTextInputEvent(kind: .began, field: samsungFieldKind(data))
        case "ms.remote.imeUpdate":
            guard let text = samsungText(data) else { return nil }
            return TVTextInputEvent(kind: .updated, text: text)
        case "ms.remote.imeEnd", "ms.remote.imeDone":
            return TVTextInputEvent(kind: .ended)
        default:
            return nil
        }
    }

    static func samsung(json: [String: Any]) -> TVTextInputEvent? {
        guard let event = json["event"] as? String else { return nil }
        return samsung(event: event, data: json["data"])
    }

    static func samsungFieldKind(_ data: Any?) -> TVTextFieldKind {
        var raw: String?
        if let string = data as? String {
            raw = string
        } else if let dict = data as? [String: Any] {
            raw = (dict["inputType"] as? String) ?? (dict["type"] as? String)
        }
        guard let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !value.isEmpty else {
            return .text
        }
        switch value {
        case "input", "default", "text": return .text
        case "password": return .password
        case "email": return .email
        case "search": return .search
        case "url": return .url
        case "number": return .number
        case "tel", "phone": return .phone
        default:
            // Older plugin password fields announce themselves with this marker.
            if value.contains("password") || value.contains("pa$$word") { return .password }
            return .text
        }
    }

    /// ms.remote.imeUpdate carries the field contents in base64 (plain text on some models).
    static func samsungText(_ data: Any?) -> String? {
        if let dict = data as? [String: Any] {
            return samsungText(dict["value"] ?? dict["text"] ?? dict["data"])
        }
        guard let string = data as? String else { return nil }
        if string.isEmpty { return "" }
        if let decoded = Data(base64Encoded: string), let text = String(data: decoded, encoding: .utf8),
           !text.unicodeScalars.contains(where: { $0.value < 0x20 && $0 != "\n" && $0 != "\t" }) {
            return text
        }
        return string
    }

    // MARK: LG

    /// Payload of the ssap://com.webos.service.ime/registerRemoteKeyboard subscription.
    /// Returns nil for the plain acknowledgement that carries no field information.
    static func lg(payload: [String: Any]?) -> TVTextInputEvent? {
        guard let payload else { return nil }
        let widget = payload["currentWidget"] as? [String: Any]
        guard let focused = bool(widget?["focus"]) ?? bool(payload["focus"]) else {
            return nil
        }
        guard focused else { return TVTextInputEvent(kind: .ended) }

        let hidden = bool(widget?["hiddenText"]) ?? bool(payload["hiddenText"]) ?? false
        let contentType = ((widget?["contentType"] ?? payload["contentType"]) as? String)?.lowercased()
        var field = lgFieldKind(contentType)
        if hidden { field = .password }

        let text = (widget?["value"] ?? widget?["text"] ?? payload["value"]) as? String
        return TVTextInputEvent(kind: .began, field: field, text: text)
    }

    static func lgFieldKind(_ contentType: String?) -> TVTextFieldKind {
        switch contentType {
        case "password": return .password
        case "email": return .email
        case "url": return .url
        case "number", "numeric": return .number
        case "tel", "phonenumber", "phone": return .phone
        case "search": return .search
        default: return .text
        }
    }

    private static func bool(_ value: Any?) -> Bool? {
        if let b = value as? Bool { return b }
        if let n = value as? NSNumber { return n.boolValue }
        if let s = value as? String {
            switch s.lowercased() {
            case "true", "1": return true
            case "false", "0": return false
            default: return nil
            }
        }
        return nil
    }
}

/// What to send so the TV field that holds "old" ends up holding "new".
struct TVTextEdit: Equatable, Sendable {
    /// Characters (grapheme clusters) to delete right before the cursor, i.e. the end of the old text.
    var deleteCount: Int
    /// Text to insert at the cursor after deleting.
    var insert: String

    var isEmpty: Bool { deleteCount == 0 && insert.isEmpty }

    /// Keeps the common beginning and rewrites only the part that changed, so typing one letter
    /// costs one insertion and a backspace costs one deletion.
    static func between(_ old: String, _ new: String) -> TVTextEdit {
        let a = Array(old)
        let b = Array(new)
        var common = 0
        while common < a.count, common < b.count, a[common] == b[common] { common += 1 }
        return TVTextEdit(deleteCount: a.count - common, insert: String(b[common...]))
    }
}
import Foundation

/// What the keyboard sheet shows about the TV's text field.
struct KeyboardContext: Equatable {
    var field: TVTextFieldKind = .search
    var initialText: String = ""
    var tvName: String = "sua TV"
    /// Opened by the TV focusing a text field, not by the keyboard button.
    var openedByTV = false
    /// Bumped when initialText must be applied to the sheet again.
    var syncID = 0
}
