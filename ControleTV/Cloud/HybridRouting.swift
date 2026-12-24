import Foundation

struct RoutingDecision: Equatable, Sendable {
    var transport: TVTransport
    /// True when local is still connecting and a cloud route exists, so a command can fall back to cloud if local fails.
    var allowCloudFallback: Bool
}

/// Pure routing logic: prefer local Wi-Fi when it is connected or still connecting; otherwise use the cloud.
enum HybridRouting {
    static func decide(
        preference: TransportPreference,
        hasLocal: Bool,
        localState: TVConnectionState,
        cloudAvailable: Bool
    ) -> RoutingDecision {
        switch preference {
        case .cloud:
            if cloudAvailable { return RoutingDecision(transport: .cloud, allowCloudFallback: false) }
        case .localWiFi:
            if hasLocal { return RoutingDecision(transport: .localWiFi, allowCloudFallback: false) }
        case .automatic:
            break
        }

        if hasLocal {
            switch localState {
            case .connected, .connecting, .pairing:
                return RoutingDecision(transport: .localWiFi, allowCloudFallback: cloudAvailable && preference == .automatic)
            case .disconnected, .failed:
                if cloudAvailable && preference == .automatic {
                    return RoutingDecision(transport: .cloud, allowCloudFallback: false)
                }
                return RoutingDecision(transport: .localWiFi, allowCloudFallback: false)
            }
        }
        if cloudAvailable {
            return RoutingDecision(transport: .cloud, allowCloudFallback: false)
        }
        return RoutingDecision(transport: hasLocal ? .localWiFi : .none, allowCloudFallback: false)
    }
}
