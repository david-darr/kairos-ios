import SwiftUI
import WebKit

/// A separate origin and data store for each opened tab. Every path is checked again at the native boundary.
final class CustomTabSchemeHandler: NSObject, WKURLSchemeHandler {
    private let policy: TabWebPolicy
    private let client: APIClient?
    private let fixture: TabWebFixture?
    private var jobs: [ObjectIdentifier: Task<Void, Never>] = [:]
    var onPageError: (TabPageState) -> Void = { _ in }
    var onNotice: (String) -> Void = { _ in }

    init(policy: TabWebPolicy, client: APIClient?, fixture: TabWebFixture?) {
        self.policy = policy
        self.client = client
        self.fixture = fixture
    }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        let key = ObjectIdentifier(task as AnyObject)
        jobs[key] = Task { [weak self] in await self?.serve(task, key: key) }
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {
        jobs.removeValue(forKey: ObjectIdentifier(task as AnyObject))?.cancel()
    }

    func cancelAll() {
        for job in jobs.values { job.cancel() }
        jobs.removeAll()
    }

    private func serve(_ task: any WKURLSchemeTask, key: ObjectIdentifier) async {
        let pageRequest = task.request
        guard let url = pageRequest.url,
              var target = policy.target(url, method: pageRequest.httpMethod ?? "GET") else {
            refuse(task, key, page: false)
            return
        }
        let isPage = target.scope == .page
        if let fixture {
            await serveFixture(fixture, target, task, key)
            return
        }
        guard let client, client === Connection.shared.client else {
            if isPage { onPageError(.offline) }
            finish(task, key, status: 503, type: "text/plain", data: Data())
            return
        }

        do {
            var body = try requestBody(pageRequest, method: target.method)
            for _ in 0..<6 {
                guard current(key, client) else { return }
                let signed = try client.tabWebRequest(target, slug: policy.slug, pageRequest: pageRequest, body: body)
                let sse = target.path == "/api/chat/live/events"
                let response: URLResponse
                let data: Data
                var stream: URLSession.AsyncBytes?
                if sse {
                    let (bytes, headers) = try await TabWebSession.shared.bytes(for: signed)
                    stream = bytes
                    response = headers
                    data = Data()
                } else {
                    (data, response) = try await TabWebSession.shared.data(for: signed)
                }
                guard current(key, client) else { stream?.task.cancel(); return }
                guard let http = response as? HTTPURLResponse else {
                    stream?.task.cancel()
                    throw URLError(.badServerResponse)
                }

                if (300..<400).contains(http.statusCode) {
                    stream?.task.cancel()
                    guard let location = http.value(forHTTPHeaderField: "Location"),
                          let next = policy.redirect(location, status: http.statusCode, from: target, base: client.base) else {
                        refuse(task, key, page: isPage)
                        return
                    }
                    if http.statusCode == 303 { body = nil }
                    target = next
                    continue
                }

                if let stream {
                    guard http.statusCode == 200, http.mimeType == "text/event-stream" else {
                        stream.task.cancel()
                        onNotice("Open this chat in Chats")
                        finish(task, key, status: http.statusCode, type: "text/plain", data: Data())
                        return
                    }
                    try await relay(stream, response: http, to: task, key: key, client: client)
                    return
                }

                let mime = http.value(forHTTPHeaderField: "Content-Type") ?? "application/octet-stream"
                if isPage && (http.statusCode != 200 || http.mimeType != "text/html") {
                    let detail = (try? KJSON.decode(APIErrorBody.self, from: data))?.text ?? ""
                    if http.statusCode == 401 && detail == "authentication required" {
                        Connection.shared.note(APIError.unauthorized)
                    } else {
                        onPageError(.pageResponse(status: http.statusCode, detail: detail))
                    }
                } else if target.scope == .owned, http.statusCode == 404,
                          (try? KJSON.decode(APIErrorBody.self, from: data))?.text == "This route is not available to this phone tab." {
                    onNotice(TabPageState.refusedLine)
                }
                finish(task, key, status: http.statusCode, type: mime, data: data,
                       extra: responseHeaders(http), head: target.method == "HEAD")
                return
            }
            refuse(task, key, page: isPage)
        } catch {
            guard current(key, client) else { return }
            if target.path == "/api/chat/live/events" { onNotice("Open this chat in Chats") }
            if let error = error as? URLError, error.code == .dataLengthExceedsMaximum {
                finish(task, key, status: 413, type: "text/plain", data: Data("That file is too large to send.".utf8))
            } else {
                if isPage {
                    let offline = (error as? URLError).map(APIError.from)?.isOffline == true
                    onPageError(offline ? .offline : .failed)
                }
                if jobs.removeValue(forKey: key) != nil {
                    // An SSE response may already have been started. Fail the task without sending a second header.
                    task.didFailWithError(URLError(.networkConnectionLost))
                }
            }
        }
    }

    private func requestBody(_ request: URLRequest, method: String) throws -> Data? {
        guard method != "GET", method != "HEAD" else { return nil }
        let limit = 64 * 1024 * 1024
        if let data = request.httpBody {
            guard data.count <= limit else { throw URLError(.dataLengthExceedsMaximum) }
            return data
        }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16_384)
        let size = buffer.count
        while true {
            let count = stream.read(&buffer, maxLength: size)
            guard count >= 0 else { throw URLError(.cannotDecodeContentData) }
            if count == 0 { return data }
            guard data.count <= limit - count else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(contentsOf: buffer.prefix(count))
        }
    }

    private func current(_ key: ObjectIdentifier, _ client: APIClient) -> Bool {
        jobs[key] != nil && !Task.isCancelled && client === Connection.shared.client
    }

    private func relay(_ stream: URLSession.AsyncBytes, response: HTTPURLResponse, to task: any WKURLSchemeTask,
                       key: ObjectIdentifier, client: APIClient) async throws {
        defer { stream.task.cancel() }
        guard let header = reply(task, status: response.statusCode, type: "text/event-stream; charset=utf-8") else {
            throw URLError(.badServerResponse)
        }
        task.didReceive(header)
        var chunk = Data()
        for try await byte in stream {
            guard current(key, client) else { return }
            chunk.append(byte)
            // Flush complete lines immediately, including blank event delimiters and keepalives.
            if byte == 10 || chunk.count == 16_384 {
                task.didReceive(chunk)
                chunk.removeAll(keepingCapacity: true)
            }
        }
        guard current(key, client) else { return }
        if !chunk.isEmpty { task.didReceive(chunk) }
        if jobs.removeValue(forKey: key) != nil { task.didFinish() }
    }

    private func responseHeaders(_ response: HTTPURLResponse) -> [String: String] {
        // Cookies, redirects, authentication challenges and other desktop headers stay native.
        var fields: [String: String] = [:]
        for name in ["Accept-Ranges", "Content-Range", "Retry-After"] {
            fields[name] = response.value(forHTTPHeaderField: name)
        }
        return fields
    }

    private func refuse(_ task: any WKURLSchemeTask, _ key: ObjectIdentifier, page: Bool) {
        if page { onPageError(.refused) }
        else { onNotice(TabPageState.refusedLine) }
        finish(task, key, status: 403, type: "text/plain; charset=utf-8", data: Data(TabPageState.refusedLine.utf8))
    }

    private func reply(_ task: any WKURLSchemeTask, status: Int, type: String,
                       extra: [String: String] = [:]) -> HTTPURLResponse? {
        guard let url = task.request.url else { return nil }
        var headers = extra
        headers["Content-Type"] = type
        headers["Cache-Control"] = "no-store"
        headers["Content-Security-Policy"] = TabWebPolicy.contentPolicy
        headers["Access-Control-Allow-Origin"] = "*"
        headers["X-Content-Type-Options"] = "nosniff"
        return HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)
    }

    private func finish(_ task: any WKURLSchemeTask, _ key: ObjectIdentifier, status: Int, type: String,
                        data: Data, extra: [String: String] = [:], head: Bool = false) {
        guard jobs.removeValue(forKey: key) != nil else { return }
        guard let response = reply(task, status: status, type: type, extra: extra) else {
            task.didFailWithError(URLError(.badServerResponse))
            return
        }
        task.didReceive(response)
        if !head && !data.isEmpty { task.didReceive(data) }
        task.didFinish()
    }

    private func serveFixture(_ fixture: TabWebFixture, _ target: TabWebPolicy.Target, _ task: any WKURLSchemeTask,
                              _ key: ObjectIdentifier) async {
        let body = try? requestBody(task.request, method: target.method)
        let result = fixture.response(to: target, body: body)
        if target.scope == .page && result.status != 200 {
            onPageError(.pageResponse(status: result.status, detail: result.body))
        }
        if target.path == "/api/chat/live/events", result.status == 200 {
            guard let header = reply(task, status: 200, type: result.type), jobs[key] != nil else { return }
            task.didReceive(header)
            task.didReceive(Data("data: first\n\n".utf8))
            try? await Task.sleep(for: .milliseconds(550))
            guard jobs.removeValue(forKey: key) != nil else { return }
            task.didReceive(Data("data: second\n\n".utf8))
            task.didFinish()
            return
        }
        finish(task, key, status: result.status, type: result.type, data: Data(result.body.utf8))
    }
}

struct CustomTabWebView: UIViewRepresentable {
    let policy: TabWebPolicy
    let look: String
    let client: APIClient?
    let fixture: TabWebFixture?
    let onState: (TabPageState) -> Void
    let onNotice: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onState: onState, onNotice: onNotice) }

    func makeUIView(context: Context) -> WKWebView {
        let coordinator = context.coordinator
        let handler = CustomTabSchemeHandler(policy: policy, client: client, fixture: fixture)
        handler.onPageError = { [weak coordinator] in coordinator?.fail($0) }
        handler.onNotice = { [weak coordinator] in coordinator?.onNotice($0) }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.dataDetectorTypes = []
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.setURLSchemeHandler(handler, forURLScheme: TabWebPolicy.scheme)

        // The shared module uses EventSource. Report transport failure even if WebKit never asks the scheme handler.
        config.userContentController.add(coordinator, name: "tabStreamError")
        config.userContentController.add(coordinator, name: "tabBlockedResource")
        config.userContentController.addUserScript(WKUserScript(source: Self.streamObserver,
                                                               injectionTime: .atDocumentStart, forMainFrameOnly: true))
        // The desktop's view root scrolls inside the page. Its first spacer scrolls away beneath the native header.
        config.userContentController.addUserScript(WKUserScript(source: Self.headerSpacer,
                                                               injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = coordinator
        view.uiDelegate = coordinator
        view.allowsLinkPreview = false
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        view.scrollView.contentInsetAdjustmentBehavior = .never
        coordinator.handler = handler
        coordinator.begin(view, url: policy.pageURL(look: look))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.onState = onState
        context.coordinator.onNotice = onNotice
    }

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.load?.cancel()
        coordinator.handler?.cancelAll()
        view.configuration.userContentController.removeScriptMessageHandler(forName: "tabStreamError")
        view.configuration.userContentController.removeScriptMessageHandler(forName: "tabBlockedResource")
        view.navigationDelegate = nil
        view.uiDelegate = nil
        view.stopLoading()
    }

    private static let headerSpacer = """
    (() => {
        const style = document.createElement("style");
        style.textContent = "#view-content[data-custom-tab]::before { content: ''; display: block; flex: 0 0 56px; }";
        document.head.append(style);
    })();
    """

    private static let streamObserver = #"""
    (() => {
        window.addEventListener("securitypolicyviolation", event => {
            if (event.blockedURI && event.blockedURI !== "inline") {
                window.webkit.messageHandlers.tabBlockedResource.postMessage(null);
            }
        });
        const NativeEventSource = window.EventSource;
        window.EventSource = class extends NativeEventSource {
            constructor(url, init) {
                super(url, init);
                if (this.url !== "kairostab://tab/api/chat/live/events") return;
                const showFallback = () => window.webkit.messageHandlers.tabStreamError.postMessage(null);
                let timer = setTimeout(showFallback, 12000);
                this.addEventListener("open", () => clearTimeout(timer));
                this.addEventListener("error", () => {
                    clearTimeout(timer);
                    timer = setTimeout(showFallback, 4000);
                });
                const close = this.close.bind(this);
                this.close = () => {
                    clearTimeout(timer);
                    close();
                };
            }
        };
    })();
    """#

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        var onState: (TabPageState) -> Void
        var onNotice: (String) -> Void
        var handler: CustomTabSchemeHandler?
        var load: Task<Void, Never>?
        private var initial: URL?
        private var failed = false

        init(onState: @escaping (TabPageState) -> Void, onNotice: @escaping (String) -> Void) {
            self.onState = onState
            self.onNotice = onNotice
        }

        func begin(_ view: WKWebView, url: URL?) {
            load = Task { [weak self, weak view] in
                do {
                    guard let url, let rules = try await WKContentRuleListStore.default().compileContentRuleList(
                        forIdentifier: "KairosCustomTab", encodedContentRuleList: TabWebPolicy.contentRules
                    ) else {
                        self?.fail(.failed)
                        return
                    }
                    guard !Task.isCancelled, let self, let view else { return }
                    view.configuration.userContentController.add(rules)
                    initial = url
                    view.load(URLRequest(url: url))
                } catch {
                    if !Task.isCancelled { self?.fail(.failed) }
                }
            }
        }

        func fail(_ state: TabPageState) {
            guard !failed else { return }
            failed = true
            onState(state)
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let initial, action.request.url == initial, action.targetFrame?.isMainFrame == true,
                  action.navigationType == .other, action.request.httpMethod == "GET" else { return .cancel }
            self.initial = nil
            return .allow
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if !failed { onState(.ready) }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
            fail(.failed)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
            fail(.failed)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { fail(.failed) }

        func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                     initiatedByFrame frame: WKFrameInfo,
                     completionHandler: @escaping @MainActor @Sendable ([URL]?) -> Void) {
            completionHandler(nil)
        }

        func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                     initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                     decisionHandler: @escaping @MainActor @Sendable (WKPermissionDecision) -> Void) {
            decisionHandler(.deny)
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame else { return }
            if message.name == "tabStreamError" { onNotice("Open this chat in Chats") }
            if message.name == "tabBlockedResource" { onNotice(TabPageState.refusedLine) }
        }
    }
}
