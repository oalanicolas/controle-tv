import SwiftUI

@main
struct ControleTVApp: App {
    @StateObject private var store: TVStore
    @StateObject private var viewModel: RemoteViewModel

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
        }
    }
}
