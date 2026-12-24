import Foundation
#if canImport(ActivityKit)
import ActivityKit
#endif

/// Manages the Lock Screen / Dynamic Island Live Activity for controlling the TV while locked.
@MainActor
final class LiveActivityManager: ObservableObject {
    @Published private(set) var isActive: Bool = false

    init() {
        refreshStatus()
    }

    func refreshStatus() {
        #if canImport(ActivityKit)
        isActive = !Activity<TVRemoteActivityAttributes>.activities.isEmpty
        #else
        isActive = false
        #endif
    }

    var canStart: Bool {
        #if canImport(ActivityKit)
        ActivityAuthorizationInfo().areActivitiesEnabled
        #else
        false
        #endif
    }

    @discardableResult
    func toggle(for device: TVDevice, transportLabel: String) -> Bool {
        if isActive {
            stopAll()
            return false
        } else {
            return start(for: device, transportLabel: transportLabel)
        }
    }

    @discardableResult
    func start(for device: TVDevice, transportLabel: String) -> Bool {
        #if canImport(ActivityKit)
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return false }
        let state = TVRemoteActivityAttributes.ContentState(
            tvName: device.name,
            brand: device.brand,
            transportLabel: transportLabel,
            lastAction: nil
        )
        if let existing = Activity<TVRemoteActivityAttributes>.activities.first {
            Task {
                await existing.update(ActivityContent(state: state, staleDate: nil))
            }
            isActive = true
            return true
        }
        let attributes = TVRemoteActivityAttributes(tvId: device.id.uuidString)
        do {
            _ = try Activity.request(
                attributes: attributes,
                content: ActivityContent(state: state, staleDate: nil),
                pushType: nil
            )
            isActive = true
            return true
        } catch {
            isActive = false
            return false
        }
        #else
        return false
        #endif
    }

    func stopAll() {
        #if canImport(ActivityKit)
        let running = Activity<TVRemoteActivityAttributes>.activities
        Task {
            for activity in running {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
            await MainActor.run {
                self.isActive = false
            }
        }
        #endif
        isActive = false
    }

    static func updateRunningActivities(
        tvName: String,
        brand: TVBrand,
        transportLabel: String,
        lastAction: String?
    ) async {
        #if canImport(ActivityKit)
        let state = TVRemoteActivityAttributes.ContentState(
            tvName: tvName,
            brand: brand,
            transportLabel: transportLabel,
            lastAction: lastAction
        )
        for activity in Activity<TVRemoteActivityAttributes>.activities {
            await activity.update(ActivityContent(state: state, staleDate: nil))
        }
        #endif
    }
}
