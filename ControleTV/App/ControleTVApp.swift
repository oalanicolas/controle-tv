import SwiftUI

@main
struct ControleTVApp: App {
    @StateObject private var store: TVStore
    @StateObject private var viewModel: RemoteViewModel

    @Environment(\.scenePhase) private var scenePhase

    init() {
        let tvStore = TVStore()
        let discovery = TVDiscoveryService()
        _store = StateObject(wrappedValue: tvStore)
        _viewModel = StateObject(wrappedValue: RemoteViewModel(store: tvStore, discovery: discovery))
    }

    var body: some Scene {
        WindowGroup {
            MainRemoteView(viewModel: viewModel, store: store)
                .preferredColorScheme(.dark)
                .onChange(of: scenePhase) { _, phase in
                    switch phase {
                    case .background: viewModel.appDidEnterBackground()
                    case .active: viewModel.appDidBecomeActive()
                    default: break
                    }
                }
        }
    }
}
