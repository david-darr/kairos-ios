import SwiftUI
import WebKit

// The running website of a chat, opened on the phone (Workspace › Website › Open website).
//
// The desktop serves the site through GET /api/sessions/{id}/workspace/website/preview/{path} (specs/phone-api.md,
// "Phone Chats"), which needs the phone's token on every request, the page's own scripts, styles and pictures too.
// A web view cannot add a header to the requests a page makes, so the page is loaded from a scheme of the app's own
// (`kairos-site://preview/...`): WebKit hands every request on it to WebsiteSchemeHandler, which sends it to the
// desktop signed. The scheme's root maps to the preview path, so an absolute path in the page (`/assets/app.js`)
// stays inside the preview. The desktop always answers with a sandbox policy (no same-origin): the site runs as an
// opaque origin and never as Kairos. Nothing is kept between openings (a non-persistent data store).

/// Signs and sends each request the preview makes. Only GET reaches the desktop (it answers 405 to anything else).
final class WebsiteSchemeHandler: NSObject, WKURLSchemeHandler {
    static let scheme = "kairos-site"

    private let client: APIClient
    /// "/api/sessions/{id}/workspace/website/preview/", as the website read gave it.
    private let previewPath: String
    private let session: URLSession
    /// When the desktop took the page it just sent (its X-Captured-At), for the "Captured" line under the title.
    var onCaptured: ((Date) -> Void)?
    /// Requests WebKit stopped (the page went away): their answers are dropped.
    private var stopped = Set<ObjectIdentifier>()
    private var running: [ObjectIdentifier: Task<Void, Never>] = [:]

    init(client: APIClient, previewPath: String) {
        self.client = client
        self.previewPath = previewPath.hasSuffix("/") ? previewPath : previewPath + "/"
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 120
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        session = URLSession(configuration: config)
        super.init()
    }

    /// The address the web view opens first.
    static var root: URL { URL(string: "\(scheme)://preview/")! }

    /// The desktop request for one of the page's: the same path and query, under the preview path, with the token.
    func desktopRequest(for asked: URLRequest) throws -> URLRequest {
        guard let url = asked.url, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw APIError.badAddress
        }
        var request = try client.urlRequest("GET", previewPath)
        guard let base = request.url?.absoluteString else { throw APIError.badAddress }
        var tail = parts.percentEncodedPath
        while tail.hasPrefix("/") { tail.removeFirst() }
        let query = parts.percentEncodedQuery.map { "?" + $0 } ?? ""
        guard let full = URL(string: base + tail + query) else { throw APIError.badAddress }
        request.url = full
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(asked.value(forHTTPHeaderField: "Accept") ?? "*/*", forHTTPHeaderField: "Accept")
        if let language = asked.value(forHTTPHeaderField: "Accept-Language") {
            request.setValue(language, forHTTPHeaderField: "Accept-Language")
        }
        return request
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        let key = ObjectIdentifier(urlSchemeTask)
        guard let asked = urlSchemeTask.request.url else {
            urlSchemeTask.didFailWithError(URLError(.badURL))
            return
        }
        let request: URLRequest
        do {
            guard (urlSchemeTask.request.httpMethod ?? "GET").uppercased() == "GET" else { throw URLError(.unsupportedURL) }
            request = try desktopRequest(for: urlSchemeTask.request)
        } catch {
            urlSchemeTask.didFailWithError(error)
            return
        }
        running[key] = Task { [weak self] in
            let answer: (Data, URLResponse)?
            do {
                answer = try await self?.session.data(for: request)
            } catch {
                answer = nil
            }
            guard let self else { return }
            self.running[key] = nil
            guard !self.stopped.contains(key) else {
                self.stopped.remove(key)
                return
            }
            guard let answer, let http = answer.1 as? HTTPURLResponse else {
                urlSchemeTask.didFailWithError(URLError(.cannotConnectToHost))
                return
            }
            let data = answer.0
            // Only the headers the desktop passes on (it already filters them), and always its sandbox policy.
            var headers: [String: String] = [:]
            for name in ["Content-Type", "Content-Language", "Last-Modified", "ETag", "Content-Security-Policy"] {
                if let value = http.value(forHTTPHeaderField: name) { headers[name] = value }
            }
            if let stamp = http.value(forHTTPHeaderField: "X-Captured-At"), let seconds = TimeInterval(stamp),
               (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased().contains("html") {
                self.onCaptured?(Date(timeIntervalSince1970: seconds))
            }
            let shown: URLResponse = HTTPURLResponse(url: asked, statusCode: http.statusCode, httpVersion: "HTTP/1.1", headerFields: headers)
                ?? URLResponse(url: asked, mimeType: http.mimeType, expectedContentLength: data.count, textEncodingName: http.textEncodingName)
            urlSchemeTask.didReceive(shown)
            urlSchemeTask.didReceive(data)
            urlSchemeTask.didFinish()
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
        let key = ObjectIdentifier(urlSchemeTask)
        if let task = running[key] {
            stopped.insert(key)
            task.cancel()
        }
    }
}

/// The site, full screen: Close, its name, and Reload. Opens at the site's root.
struct WebsitePreview: View {
    let client: APIClient
    let previewPath: String
    let title: String
    let close: () -> Void
    @State private var reloads = 0
    @State private var loading = true
    @State private var failed: String?
    @State private var captured: Date?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                GlassIconButton(symbol: "xmark", label: "Close website", action: close)
                VStack(spacing: 1) {
                    Text(title)
                        .font(KFont.ui(16, .semibold))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    if let captured {
                        Text("Captured \(captured.formatted(date: .omitted, time: .shortened))")
                            .font(KFont.ui(12)).foregroundStyle(Palette.inkFaint)
                    }
                }
                .frame(maxWidth: .infinity)
                GlassIconButton(symbol: "arrow.clockwise", label: "Reload") {
                    failed = nil
                    reloads += 1
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            ZStack {
                WebsiteWebView(client: client, previewPath: previewPath, reloads: reloads, loading: $loading, failed: $failed, captured: $captured)
                    .ignoresSafeArea(edges: .bottom)
                if let failed {
                    DrawerUnavailable(line: failed, action: ("Try again", { self.failed = nil; reloads += 1 }))
                        .padding(24)
                } else if loading {
                    ProgressView().tint(Palette.gold)
                }
            }
        }
        .background(Palette.ground.ignoresSafeArea())
    }
}

private struct WebsiteWebView: UIViewRepresentable {
    let client: APIClient
    let previewPath: String
    let reloads: Int
    @Binding var loading: Bool
    @Binding var failed: String?
    @Binding var captured: Date?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let handler = WebsiteSchemeHandler(client: client, previewPath: previewPath)
        let stamp = $captured
        handler.onCaptured = { stamp.wrappedValue = $0 }
        config.setURLSchemeHandler(handler, forURLScheme: WebsiteSchemeHandler.scheme)
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.allowsBackForwardNavigationGestures = true
        view.isOpaque = false
        context.coordinator.reloads = reloads
        view.load(URLRequest(url: WebsiteSchemeHandler.root))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.parent = self
        guard context.coordinator.reloads != reloads else { return }
        context.coordinator.reloads = reloads
        if view.url == nil { view.load(URLRequest(url: WebsiteSchemeHandler.root)) } else { view.reload() }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var parent: WebsiteWebView
        var reloads = 0
        init(_ parent: WebsiteWebView) { self.parent = parent }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            parent.loading = true
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            parent.loading = false
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
            done(error)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
            done(error)
        }

        /// Links to other sites open in Safari; the preview's own pages stay here.
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = action.request.url, let scheme = url.scheme?.lowercased() else { return .cancel }
            if scheme == WebsiteSchemeHandler.scheme || scheme == "about" || scheme == "data" || scheme == "blob" { return .allow }
            if scheme == "https" || scheme == "http", action.navigationType == .linkActivated {
                await UIApplication.shared.open(url)
            }
            return .cancel
        }

        private func done(_ error: any Error) {
            parent.loading = false
            if (error as? URLError)?.code == .cancelled { return }
            parent.failed = "The website did not load. It may have stopped on your desktop."
        }
    }
}
