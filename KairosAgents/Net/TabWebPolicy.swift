import Foundation

nonisolated struct PhoneTabRoute: Decodable, Equatable, Sendable {
    let path: String
    let method: String
}

nonisolated enum TabPageState: Equatable, Sendable {
    case loading, ready, offline, off, approval, changed, unavailable, refused, failed
    case desktop(String)

    static let refusedLine = "This tab asked for something the phone does not allow."

    var line: String {
        switch self {
        case .loading: "Opening your tab."
        case .ready: ""
        case .offline: "Your desktop is not reachable. Tabs open when it is back."
        case .off: "This tab is off."
        case .approval: "This tab needs your approval on the desktop."
        case .changed: "This tab was removed or changed. Restart Kairos to load the current version."
        case .unavailable: "This tab is not available in this account."
        case .refused: Self.refusedLine
        case .failed: "This tab’s page could not load."
        case .desktop(let words): words
        }
    }

    static func pageResponse(status: Int, detail: String) -> Self {
        switch (status, detail) {
        case (409, Self.off.line): .off
        case (409, Self.approval.line): .approval
        case (409, Self.changed.line): .changed
        case (404, Self.unavailable.line): .unavailable
        case (403, Self.refusedLine): .refused
        case (502...504, _): .offline
        case (400..<500, let words) where !words.isEmpty: .desktop(words)
        default: .failed
        }
    }
}

/// The web view can name a desktop path, but it cannot choose a desktop or sign a request.
nonisolated struct TabWebPolicy: Sendable {
    enum Scope: Equatable, Sendable { case page, asset, shared, owned }
    struct Target: Sendable {
        let parts: URLComponents
        let method: String
        let scope: Scope
        var path: String { parts.path }
    }

    static let scheme = "kairostab"
    static let host = "tab"
    static let origin = "\(scheme)://\(host)"
    static let contentRules = #"""
    [{"trigger":{"url-filter":".*"},"action":{"type":"block"}},
     {"trigger":{"url-filter":"^kairostab://tab/","url-filter-is-case-sensitive":true},
      "action":{"type":"ignore-previous-rules"}}]
    """#
    static let contentPolicy = """
    default-src 'none'; script-src kairostab:; style-src kairostab: 'unsafe-inline'; \
    img-src kairostab:; font-src kairostab:; media-src kairostab:; connect-src kairostab:; \
    frame-src 'none'; object-src 'none'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'
    """

    let slug: String
    let routes: [PhoneTabRoute]

    var pagePath: String { "/api/phone/tabs/\(slug)/page" }

    static func validSlug(_ slug: String) -> Bool {
        slug.range(of: #"^[A-Za-z][A-Za-z0-9_]*$"#, options: .regularExpression) == (slug.startIndex..<slug.endIndex)
    }

    static let looks = ["night", "light", "ink", "ink-light"]
    /// Ink is asked for only where the desktop has it; an older one would not know the word.
    static func look(dark: Bool, ink: Bool) -> String { ink ? (dark ? "ink" : "ink-light") : (dark ? "night" : "light") }

    func pageURL(look: String) -> URL? {
        guard Self.validSlug(slug), Self.looks.contains(look) else { return nil }
        return URL(string: Self.origin + pagePath + "?look=" + look)
    }

    func target(_ url: URL, method: String) -> Target? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == Self.scheme, parts.host == Self.host, parts.port == nil else { return nil }
        return target(parts, method: method)
    }

    private func target(_ parts: URLComponents, method: String) -> Target? {
        guard Self.validSlug(slug), parts.user == nil, parts.password == nil, parts.fragment == nil,
              Self.canonical(parts) else { return nil }
        let path = parts.path
        let read = method == "GET" || method == "HEAD"
        let scope: Scope
        if path == pagePath {
            guard method == "GET", let query = parts.percentEncodedQuery,
                  Self.looks.map({ "look=" + $0 }).contains(query) else { return nil }
            scope = .page
        } else if read && (path == "/tab-files/\(slug)/view.js" || path == "/tab-files/\(slug)/view.css"
                           || path == "/custom-views/\(slug).js") {
            scope = .asset
        } else if read && path.hasPrefix("/static/") && path.count > "/static/".count {
            scope = .shared
        } else if Self.chatRoutes.contains(where: { $0.method == method && Self.matches($0.path, path) }) {
            scope = .shared
        } else {
            guard path.hasPrefix("/api/"), path != "/api/phone/tabs", !path.hasPrefix("/api/phone/tabs/"),
                  routes.contains(where: { $0.method == method && Self.matches($0.path, path) }) else { return nil }
            scope = .owned
        }
        return Target(parts: parts, method: method, scope: scope)
    }

    /// Reject ambiguous spellings. The validated raw path and query are used unchanged on the wire.
    private static func canonical(_ parts: URLComponents) -> Bool {
        let raw = parts.percentEncodedPath.lowercased()
        guard let path = parts.percentEncodedPath.removingPercentEncoding else { return false }
        return path.hasPrefix("/") && !path.contains("//")
            && !raw.contains("%2f") && !raw.contains("%5c")
            && !path.contains(where: { "\\%?#".contains($0) })
            && !path.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 })
            && !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." })
    }

    /// Match the desktop router's escaped literals and built-in path converters.
    private static let parameter = try? NSRegularExpression(pattern: #"\{[A-Za-z_][A-Za-z0-9_]*(?::([A-Za-z_][A-Za-z0-9_]*))?\}"#)

    static func matches(_ template: String, _ path: String) -> Bool {
        guard template.contains("{"), let parameter else { return template == path }
        let source = template as NSString
        let parameters = parameter.matches(in: template, range: NSRange(location: 0, length: source.length))
        var expression = #"\A"#
        var end = 0
        for match in parameters {
            let before = source.substring(with: NSRange(location: end, length: match.range.location - end))
            expression += NSRegularExpression.escapedPattern(for: before)
            let converter = match.range(at: 1)
            let type = converter.location == NSNotFound ? "str" : source.substring(with: converter)
            switch type {
            case "str": expression += "[^/]+"
            case "path": expression += ".*"
            case "int": expression += "[0-9]+"
            case "float": expression += #"[0-9]+(?:\.[0-9]+)?"#
            case "uuid": expression += "[0-9A-Fa-f]{8}(?:-?[0-9A-Fa-f]{4}){3}-?[0-9A-Fa-f]{12}"
            default: return false
            }
            end = NSMaxRange(match.range)
        }
        expression += NSRegularExpression.escapedPattern(for: source.substring(from: end)) + #"\z"#
        return path.range(of: expression, options: .regularExpression) != nil
    }

    static func sameOrigin(_ parts: URLComponents, _ base: URLComponents) -> Bool {
        parts.scheme?.lowercased() == base.scheme?.lowercased()
            && parts.host?.lowercased() == base.host?.lowercased()
            && (parts.port ?? (parts.scheme?.lowercased() == "https" ? 443 : 80))
                == (base.port ?? (base.scheme?.lowercased() == "https" ? 443 : 80))
    }

    func redirect(_ location: String, status: Int, from source: Target, base: URL) -> Target? {
        let method: String
        switch status {
        case 303: method = source.method == "HEAD" ? "HEAD" : "GET"
        case 307, 308: method = source.method
        case 301, 302:
            guard source.method == "GET" || source.method == "HEAD" else { return nil }
            method = source.method
        default: return nil
        }
        guard !location.contains(where: \.isWhitespace),
              !location.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }),
              !location.hasPrefix("//"),
              var parts = URLComponents(string: location),
              let desktop = URLComponents(url: base, resolvingAgainstBaseURL: false),
              parts.scheme == nil && parts.host == nil || Self.sameOrigin(parts, desktop) else { return nil }
        // Strip the desktop's optional base path before applying the tab's path rules.
        let prefix = Self.basePath(desktop)
        guard parts.percentEncodedPath.hasPrefix(prefix + "/") else { return nil }
        parts.percentEncodedPath = String(parts.percentEncodedPath.dropFirst(prefix.count))
        guard let destination = target(parts, method: method),
              (source.scope == .owned) == (destination.scope == .owned),
              (source.scope == .page) == (destination.scope == .page) else { return nil }
        return destination
    }

    static func basePath(_ desktop: URLComponents) -> String {
        let path = desktop.percentEncodedPath
        return path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    /// The shared chat's concrete methods and paths, within the desktop report's session prefixes.
    private static let chatRoutes: [PhoneTabRoute] = [
        "/api/sessions/{id}", "/api/chat/live/events", "/api/chat/live/snapshot",
        "/api/chat/files", "/api/chat/references", "/api/chat/artifacts",
        "/api/chat/artifacts/content", "/api/chat/artifacts/office", "/api/chat/images/{id}/{attachment}",
        "/api/models/choices", "/api/models/quotas", "/api/models/{id}/catalog", "/api/auth/status",
    ].map { PhoneTabRoute(path: $0, method: "GET") } + [
        "/api/sessions/{id}/model", "/api/sessions/{id}/permission-mode",
        "/api/chat/live", "/api/chat/live/stop", "/api/chat/validate-attachments", "/api/chat/attachments",
        "/api/permissions/{id}/answer", "/api/permissions/{id}/respond",
    ].map { PhoneTabRoute(path: $0, method: "POST") }
}
