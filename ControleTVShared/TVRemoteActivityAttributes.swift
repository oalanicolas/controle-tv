import Foundation
#if canImport(ActivityKit)
import ActivityKit

/// Live Activity attributes for controlling the TV directly from the Lock Screen and Dynamic Island.
struct TVRemoteActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        var tvName: String
        var brand: TVBrand
        var transportLabel: String
        var lastAction: String?
    }

    var tvId: String
}
#endif
