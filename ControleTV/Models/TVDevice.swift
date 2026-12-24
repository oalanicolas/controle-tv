import Foundation
import SwiftUI

enum TVBrand: String, Codable, CaseIterable, Identifiable, Sendable {
    case samsung
    case lg

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .samsung: return "Samsung"
        case .lg: return "LG"
        }
    }

    var systemName: String {
        switch self {
        case .samsung: return "Samsung Tizen"
        case .lg: return "LG webOS"
        }
    }

    var shortBadge: String {
        switch self {
        case .samsung: return "Tizen"
        case .lg: return "webOS"
        }
    }

    var accentColor: Color {
        switch self {
        case .samsung: return Color(red: 0.28, green: 0.56, blue: 0.98)
        case .lg: return Color(red: 0.88, green: 0.22, blue: 0.42)
        }
    }

    var iconName: String {
        switch self {
        case .samsung: return "tv"
        case .lg: return "tv.fill"
        }
    }
}

enum TVCloudProvider: String, Codable, CaseIterable, Sendable {
    case smartThings
    case lgThinQ

    var displayName: String {
        switch self {
        case .smartThings: return "SmartThings"
        case .lgThinQ: return "LG ThinQ"
        }
    }
}

enum TVTransport: String, Sendable, Equatable {
    case localWiFi
    case cloud
    case none

    var label: String {
        switch self {
        case .localWiFi: return "Wi-Fi"
        case .cloud: return "Nuvem"
        case .none: return "Offline"
        }
    }

    var symbol: String {
        switch self {
        case .localWiFi: return "wifi"
        case .cloud: return "cloud.fill"
        case .none: return "wifi.slash"
        }
    }
}

enum TransportPreference: String, Sendable, Equatable {
    case automatic
    case localWiFi
    case cloud
}

struct TVDevice: Identifiable, Codable, Equatable, Hashable, Sendable {
    let id: UUID
    var name: String
    var brand: TVBrand
    /// Empty when the TV was added only through the cloud.
    var ipAddress: String
    var macAddress: String?
    var modelName: String?
    var authToken: String?
    var lastConnected: Date?
    var cloudDeviceId: String?
    var cloudProvider: TVCloudProvider?
    /// Identifier the TV announces on the network. Only used to find it again after an IP change;
    /// anyone can announce it, so trust comes from the pinned certificate.
    var networkId: String?

    init(
        id: UUID = UUID(),
        name: String,
        brand: TVBrand,
        ipAddress: String,
        macAddress: String? = nil,
        modelName: String? = nil,
        authToken: String? = nil,
        lastConnected: Date? = nil,
        cloudDeviceId: String? = nil,
        cloudProvider: TVCloudProvider? = nil,
        networkId: String? = nil
    ) {
        self.id = id
        self.name = name
        self.brand = brand
        self.ipAddress = ipAddress
        self.macAddress = macAddress
        self.modelName = modelName
        self.authToken = authToken
        self.lastConnected = lastConnected
        self.cloudDeviceId = cloudDeviceId
        self.cloudProvider = cloudProvider
        self.networkId = networkId
    }

    var hasLocalAddress: Bool {
        !ipAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var hasCloudLink: Bool {
        !(cloudDeviceId ?? "").isEmpty && cloudProvider != nil
    }

    var addressSummary: String {
        if hasLocalAddress && hasCloudLink { return "\(ipAddress) · Nuvem" }
        if hasLocalAddress { return ipAddress }
        if hasCloudLink { return "Somente nuvem · \(cloudProvider?.displayName ?? "")" }
        return "Sem endereço"
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, brand, ipAddress, macAddress, modelName, authToken, lastConnected, cloudDeviceId, cloudProvider, networkId
    }

    /// Backward compatible: v1.0 entries have no cloud fields, and cloud-only TVs may have no IP.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "TV"
        brand = try c.decodeIfPresent(TVBrand.self, forKey: .brand) ?? .samsung
        ipAddress = try c.decodeIfPresent(String.self, forKey: .ipAddress) ?? ""
        macAddress = try c.decodeIfPresent(String.self, forKey: .macAddress)
        modelName = try c.decodeIfPresent(String.self, forKey: .modelName)
        authToken = try c.decodeIfPresent(String.self, forKey: .authToken)
        lastConnected = try c.decodeIfPresent(Date.self, forKey: .lastConnected)
        cloudDeviceId = try c.decodeIfPresent(String.self, forKey: .cloudDeviceId)
        cloudProvider = try? c.decodeIfPresent(TVCloudProvider.self, forKey: .cloudProvider)
        networkId = try c.decodeIfPresent(String.self, forKey: .networkId)
    }

    /// Whether both entries are the same physical TV, by network identifier or MAC. Nil when it cannot be told.
    func isSameTV(as other: TVDevice) -> Bool? {
        guard brand == other.brand else { return false }
        if let mine = networkId, let theirs = other.networkId { return mine == theirs }
        if let mine = macAddress.flatMap(WakeOnLAN.parseMAC), let theirs = other.macAddress.flatMap(WakeOnLAN.parseMAC),
           mine == theirs { return true }
        return nil
    }
}

enum TVConnectionState: Equatable, Sendable {
    case disconnected
    case connecting
    case pairing(String)
    case connected
    case failed(String)

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    var statusLabel: String {
        switch self {
        case .disconnected: return "Desconectada"
        case .connecting: return "Conectando..."
        case .pairing: return "Aguardando aprovação na TV"
        case .connected: return "Conectada"
        case .failed: return "Sem conexão"
        }
    }

    var dotColor: Color {
        switch self {
        case .disconnected: return Color(white: 0.45)
        case .connecting, .pairing: return Color(red: 0.98, green: 0.75, blue: 0.22)
        case .connected: return Color(red: 0.22, green: 0.84, blue: 0.48)
        case .failed: return Color(red: 0.95, green: 0.32, blue: 0.32)
        }
    }
}

enum RemoteKey: String, CaseIterable, Sendable {
    case power
    case volumeUp
    case volumeDown
    case mute
    case channelUp
    case channelDown
    case up
    case down
    case left
    case right
    case enter
    case back
    case home
    case source
    case play
    case pause
    case playPause
    case stop
    case rewind
    case fastForward
    case menu
    case info
    case exit
    case num0, num1, num2, num3, num4, num5, num6, num7, num8, num9
}

struct StreamingApp: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let name: String
    let symbol: String
    let tintHex: UInt32
    let samsungAppId: String
    let samsungFallbackId: String?
    let lgAppId: String

    var tintColor: Color {
        let r = Double((tintHex >> 16) & 0xFF) / 255.0
        let g = Double((tintHex >> 8) & 0xFF) / 255.0
        let b = Double(tintHex & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }

    static let defaults: [StreamingApp] = [
        StreamingApp(
            id: "netflix",
            name: "Netflix",
            symbol: "film.fill",
            tintHex: 0xE50914,
            samsungAppId: "3201907018807",
            samsungFallbackId: "11101200001",
            lgAppId: "netflix"
        ),
        StreamingApp(
            id: "youtube",
            name: "YouTube",
            symbol: "play.rectangle.fill",
            tintHex: 0xFF2828,
            samsungAppId: "111299001912",
            samsungFallbackId: nil,
            lgAppId: "youtube.leanback.v4"
        ),
        StreamingApp(
            id: "prime",
            name: "Prime Video",
            symbol: "play.tv.fill",
            tintHex: 0x00A8E1,
            samsungAppId: "3201910019365",
            samsungFallbackId: nil,
            lgAppId: "amazon"
        ),
        StreamingApp(
            id: "disney",
            name: "Disney+",
            symbol: "sparkles.tv.fill",
            tintHex: 0x1D6CE0,
            samsungAppId: "3201901017640",
            samsungFallbackId: nil,
            lgAppId: "com.disney.disneyplus-prod"
        ),
        StreamingApp(
            id: "appletv",
            name: "Apple TV",
            symbol: "appletv.fill",
            tintHex: 0xD4D4D8,
            samsungAppId: "3201807016597",
            samsungFallbackId: nil,
            lgAppId: "com.apple.appletv"
        ),
        StreamingApp(
            id: "globoplay",
            name: "Globoplay",
            symbol: "play.circle.fill",
            tintHex: 0xF94C10,
            samsungAppId: "3201908019041",
            samsungFallbackId: nil,
            lgAppId: "globoplay"
        ),
        StreamingApp(
            id: "max",
            name: "Max",
            symbol: "sparkles",
            tintHex: 0x3B5BFF,
            samsungAppId: "3202301029760",
            samsungFallbackId: nil,
            lgAppId: "com.wbd.stream"
        ),
        StreamingApp(
            id: "spotify",
            name: "Spotify",
            symbol: "music.note",
            tintHex: 0x1DB954,
            samsungAppId: "3201606009684",
            samsungFallbackId: nil,
            lgAppId: "spotify-beehive"
        )
    ]
}

struct TVInputSource: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let label: String
    let appId: String?
    let connected: Bool
}
