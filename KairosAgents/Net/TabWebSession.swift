import Foundation

/// A cookie-free, uncached session. Make's preview delegate rejects automatic redirects.
nonisolated enum TabWebSession {
    static let shared: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 45
        configuration.timeoutIntervalForResource = 24 * 60 * 60 // Chat sends periodic SSE keepalives.
        configuration.waitsForConnectivity = false
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        return URLSession(configuration: configuration, delegate: MakeVideoWebSession(), delegateQueue: nil)
    }()
}

extension APIClient {
    /// Start from the app's signing code every time. Page-supplied credentials, scope, origin and cookies
    /// never travel to the desktop, and the web view never receives this request.
    func tabWebRequest(_ target: TabWebPolicy.Target, slug: String, pageRequest: URLRequest, body: Data?) throws -> URLRequest {
        guard var desktop = URLComponents(url: base, resolvingAgainstBaseURL: false),
              desktop.user == nil, desktop.password == nil, desktop.fragment == nil,
              desktop.scheme == "https" || desktop.scheme == "http", desktop.host != nil else { throw APIError.badAddress }
        desktop.percentEncodedPath = TabWebPolicy.basePath(desktop) + target.parts.percentEncodedPath
        desktop.percentEncodedQuery = target.parts.percentEncodedQuery
        guard let destination = desktop.url else { throw APIError.badAddress }
        var request = try urlRequest(target.method, "/")
        request.url = destination
        request.timeoutInterval = 45
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        for header in ["Accept", "Range", "Last-Event-ID"] {
            if let value = pageRequest.value(forHTTPHeaderField: header) {
                request.setValue(value, forHTTPHeaderField: header)
            }
        }
        if let body {
            request.httpBody = body
            request.setValue(pageRequest.value(forHTTPHeaderField: "Content-Type"), forHTTPHeaderField: "Content-Type")
        }
        if target.scope == .owned { request.setValue(slug, forHTTPHeaderField: "X-Kairos-Phone-Tab") }
        return request
    }
}
