import SwiftUI
import WebKit

/// Unraid ≥ 7.2 ships an "API Key Authorization" page: an app sends the user
/// to `/Tools/ApiKeyAuthorize`, the user logs in and approves, and the page
/// redirects to `redirect_uri?api_key=…&state=…`.
///
/// The page only accepts https or `http://localhost` redirect URIs, so we use
/// a localhost URL and intercept it inside the web view before it loads.
struct AuthorizeView: View {
    @Environment(AppModel.self) private var model
    let baseUrl: URL
    let readOnly: Bool
    let allowSelfSigned: Bool
    /// Called with the created API key, or nil if the user backed out.
    let onFinish: (String?) -> Void

    @State private var state = AuthorizeView.randomToken()
    @State private var url: URL?
    @State private var progress = 0.0
    @State private var error: String?
    @State private var reloadToken = 0

    static let callbackHost = "localhost"
    static let callbackPath = "/towerdeck-callback"

    static func randomToken() -> String {
        (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    }

    private func makeUrl() -> URL {
        var c = URLComponents(url: baseUrl, resolvingAgainstBaseURL: false)!
        c.path = "/Tools/ApiKeyAuthorize"
        // Key names may only contain letters, numbers and spaces; a suffix keeps
        // several devices from colliding.
        c.queryItems = [
            URLQueryItem(name: "name", value: "TowerDeck \(Int.random(in: 1000...9999))"),
            URLQueryItem(name: "description", value: "TowerDeck mobile app"),
            URLQueryItem(name: "scopes", value: readOnly ? "role:viewer" : "role:admin"),
            URLQueryItem(name: "redirect_uri", value: "http://\(Self.callbackHost)\(Self.callbackPath)"),
            URLQueryItem(name: "state", value: state),
        ]
        return c.url!
    }

    var body: some View {
        let s = model.strings
        NavigationStack {
            VStack(spacing: 0) {
                if progress < 1 {
                    ProgressView(value: progress).progressViewStyle(.linear)
                }
                if let error {
                    HStack {
                        Text(error).font(.subheadline)
                        Spacer()
                        Button(s.retry) {
                            self.error = nil
                            reloadToken += 1
                        }
                    }
                    .padding()
                    .background(Color.red.opacity(0.12))
                }
                if let url {
                    AuthorizeWebView(url: url, allowSelfSigned: allowSelfSigned, reloadToken: reloadToken,
                                     progress: $progress, onError: { error = $0 }, onCallback: handle)
                } else {
                    Spacer()
                }
            }
            .onAppear { if url == nil { url = makeUrl() } }
            .navigationTitle(s.authorizeTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(s.cancel) { onFinish(nil) }
                }
            }
        }
    }

    private func handle(_ callback: URL) {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let value = { (name: String) in items.first { $0.name == name }?.value }
        guard value("state") == state else {
            error = "State mismatch – please try again."
            return
        }
        if let key = value("api_key"), !key.isEmpty {
            onFinish(key)
        } else {
            error = value("error") ?? "Authorization was cancelled."
        }
    }
}

private struct AuthorizeWebView: UIViewRepresentable {
    let url: URL
    let allowSelfSigned: Bool
    let reloadToken: Int
    @Binding var progress: Double
    let onError: (String) -> Void
    let onCallback: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        // Fresh session each time: no cookies from an earlier login linger.
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        context.coordinator.observation = view.observe(\.estimatedProgress) { webView, _ in
            DispatchQueue.main.async { context.coordinator.parent.progress = webView.estimatedProgress }
        }
        view.load(URLRequest(url: url))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.reloadToken != reloadToken {
            context.coordinator.reloadToken = reloadToken
            if view.url == nil { view.load(URLRequest(url: url)) } else { view.reload() }
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var parent: AuthorizeWebView
        var reloadToken: Int
        var observation: NSKeyValueObservation?
        private var reopenCount = 0

        init(_ parent: AuthorizeWebView) {
            self.parent = parent
            reloadToken = parent.reloadToken
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if let url = action.request.url, url.host() == AuthorizeView.callbackHost,
               url.path() == AuthorizeView.callbackPath {
                decisionHandler(.cancel)
                parent.onCallback(url)
                return
            }
            decisionHandler(.allow)
        }

        /// Unraid sends a signed-out visitor to `/login`, and after signing in
        /// the login page always goes to the start page, so the authorize
        /// request is lost. Once the user is signed in and on any other page of
        /// the server, open the authorize page again.
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard let current = webView.url, current.host() == parent.url.host(),
                  current.path() != parent.url.path(),
                  !current.path().hasPrefix("/login"),
                  reopenCount < 3 else { return }
            reopenCount += 1
            webView.load(URLRequest(url: parent.url))
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            report(error)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            report(error)
        }

        private func report(_ error: Error) {
            // Cancelled loads (our callback interception) are not errors.
            if (error as NSError).code == NSURLErrorCancelled { return }
            parent.onError(error.localizedDescription)
        }

        func webView(_ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge,
                     completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            // Same opt-in as the API client: self-signed certificates only when allowed.
            if parent.allowSelfSigned,
               challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
               let trust = challenge.protectionSpace.serverTrust {
                // WebKit evaluates the trust again, so mark this certificate as
                // an accepted exception first.
                if let exceptions = SecTrustCopyExceptions(trust) {
                    SecTrustSetExceptions(trust, exceptions)
                }
                completionHandler(.useCredential, URLCredential(trust: trust))
            } else {
                completionHandler(.performDefaultHandling, nil)
            }
        }
    }
}
