import SwiftUI
@preconcurrency import WebKit

/// Samsung's login page. The redirect is intercepted before it loads, so the authorization code
/// never leaves the iPhone and the redirect address does not need a working page.
struct SmartThingsLoginSheet: View {
    @Environment(\.dismiss) private var dismiss
    let app: SmartThingsOAuthApp
    let onResult: (SmartThingsOAuth.CallbackResult) -> Void

    @State private var state = UUID().uuidString
    @State private var currentHost = ""

    var body: some View {
        NavigationStack {
            Group {
                if let url = SmartThingsOAuth.authorizationURL(app: app, state: state) {
                    LoginWebView(url: url, redirectURI: app.redirectURI, currentHost: $currentHost) { callback in
                        onResult(SmartThingsOAuth.parseCallback(callback, state: state))
                        dismiss()
                    }
                } else {
                    Text("Endereço de login inválido.")
                }
            }
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle(currentHost.isEmpty ? "SmartThings" : currentHost)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
            }
        }
    }
}

private struct LoginWebView: UIViewRepresentable {
    let url: URL
    let redirectURI: String
    @Binding var currentHost: String
    let onCallback: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.load(URLRequest(url: url))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        private let parent: LoginWebView
        private var finished = false

        init(_ parent: LoginWebView) { self.parent = parent }

        func webView(
            _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = action.request.url, SmartThingsOAuth.isCallback(url, redirectURI: parent.redirectURI) else {
                decisionHandler(.allow)
                return
            }
            decisionHandler(.cancel)
            guard !finished else { return }
            finished = true
            parent.onCallback(url)
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            parent.currentHost = webView.url?.host ?? ""
        }

        func webView(
            _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
            for action: WKNavigationAction, windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if action.targetFrame == nil { webView.load(action.request) }
            return nil
        }
    }
}
