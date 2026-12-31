#if DEBUG
import SwiftUI

enum CustomTabChecks {
    static func run() -> [CheckOutcome] {
        let cases: [(String, () throws -> String)] = [
            ("Tabs · Decode the desktop list", list),
            ("Tabs · Draw native icons", icons),
            ("Tabs · Match path and method", paths),
            ("Tabs · Refuse other paths", denied),
            ("Tabs · Validate each redirect", redirects),
            ("Tabs · Sign only in native code", signing),
            ("Tabs · Show desktop refusal words", states),
        ]
        return cases.map { name, check in
            do {
                return CheckOutcome(id: name, passed: true, detail: try check())
            } catch {
                return CheckOutcome(id: name, passed: false, detail: String(describing: error))
            }
        }
    }

    private static let policy = TabWebPolicy(slug: "crm", routes: [
        PhoneTabRoute(path: "/api/tab-crm/tasks/{task_id:int}", method: "PATCH"),
        PhoneTabRoute(path: "/api/tab-crm/tasks/{task_id:int}", method: "GET"),
        PhoneTabRoute(path: "/api/tab-crm/files/{name:path}", method: "GET"),
        PhoneTabRoute(path: "/api/tab-crm/people/{id}", method: "GET"),
    ])
    private static let base = URL(string: "https://desktop.example")!

    private static func target(_ path: String, _ method: String = "GET") -> TabWebPolicy.Target? {
        guard let url = URL(string: TabWebPolicy.origin + path) else { return nil }
        return policy.target(url, method: method)
    }

    private static func list() throws -> String {
        let entries = try JSONDecoder().decode([PhoneTab].self, from: Data(TabWebFixture.list.utf8))
        try expect(entries.count == 2 && entries[0].slug == "crm" && entries[1].hasView, "List shape")
        try expect(entries[0].routes.map(\.method) == ["GET", "POST"] && entries[1].style == "own", "Route or style missing")
        let cache = try JSONEncoder().encode(entries.map(\.label))
        let text = String(decoding: cache, as: UTF8.self)
        try expect(!text.contains("/api/") && !text.contains("routes") && !text.contains("style"), "Routing data was cached")
        let old = TabWebFixture.list.replacingOccurrences(of: #"{"path": "/api/tab-crm/tasks", "method": "POST"}"#,
                                                        with: #""/api/tab-crm/tasks""#)
        try expect((try? JSONDecoder().decode([PhoneTab].self, from: Data(old.utf8))) == nil, "A route without a method decoded")
        return "Route methods required. The cache keeps labels."
    }

    private static func icons() throws -> String {
        for tab in TabWebFixture.entries {
            let drawing = tab.iconSVG.flatMap { PhoneTabDrawing($0) }
            try expect(drawing?.path.isEmpty == false, "\(tab.name) icon")
        }
        let all = #"<svg viewBox="0 0 24 24"><rect x="1" y="1" width="8" height="8" rx="1"/><line x2="12" y2="12"/><polyline points="12,2 21,3 14,8"/><path d="M1 1 Q4 8 7 1 t6 0 C15 1 16 5 17 4 s4 8 4 0 Z"/></svg>"#
        try expect(PhoneTabDrawing(all) != nil, "Supported stroke geometry did not parse")
        try expect(PhoneTabDrawing(#"<svg><image href="https://desktop.example/icon"/></svg>"#) == nil, "Image element parsed")
        try expect(PhoneTabDrawing(#"<svg><path d="M1 1 X5 8"/></svg>"#) == nil, "Invalid command parsed")
        return "CRM, School and stroke paths draw. Unsupported SVG falls back."
    }

    private static func paths() throws -> String {
        try expect(target("/api/phone/tabs/crm/page?look=light")?.scope == .page, "Page")
        try expect(target("/api/phone/tabs/crm/page?look=ink-light")?.scope == .page, "Ink page")
        try expect(TabWebPolicy.look(dark: true, ink: true) == "ink" && TabWebPolicy.look(dark: false, ink: true) == "ink-light"
                   && TabWebPolicy.look(dark: true, ink: false) == "night" && TabWebPolicy.look(dark: false, ink: false) == "light", "the look asked for")
        try expect(target("/static/js/sessionChat.js")?.scope == .shared, "Static")
        try expect(target("/tab-files/crm/view.js")?.scope == .asset, "View script")
        try expect(target("/tab-files/crm/view.css")?.scope == .asset, "View style")
        try expect(target("/custom-views/crm.js")?.scope == .asset, "Legacy view")
        try expect(target("/api/tab-crm/tasks/42", "PATCH")?.scope == .owned, "Scoped write")
        try expect(target("/api/tab-crm/people/Anne%20Lee?x=a+b&x=c%2Bd")?.parts.percentEncodedQuery == "x=a+b&x=c%2Bd",
                   "The query changed")
        try expect(target("/api/tab-crm/files/a/b")?.scope == .owned, "Path converter")
        try expect(TabWebPolicy.matches("/api/tab-crm/files/{name:path}/meta", "/api/tab-crm/files/a/b/meta"), "Path converter with suffix")
        try expect(TabWebPolicy.matches("/api/tab-crm/records/{id:int}.json", "/api/tab-crm/records/42.json"), "Parameter with suffix")
        try expect(!TabWebPolicy.matches("/api/tab-crm/records/{id:int}.json", "/api/tab-crm/records/42xjson"), "Unescaped literal")
        try expect(target("/api/chat/live/events")?.scope == .shared, "Chat stream")
        try expect(target("/api/sessions/abc/model", "POST")?.scope == .shared, "Chat model")
        try expect(target("/api/permissions/req/answer", "POST")?.scope == .shared, "Chat answer")
        return "Page, assets, scoped writes and session chat."
    }

    private static func denied() throws -> String {
        for (path, method) in [
            ("/api/phone/tabs", "GET"), ("/api/phone/tabs/school/page?look=light", "GET"),
            ("/api/phone/tabs/crm/page?look=other", "GET"), ("/tab-files/school/view.js", "GET"),
            ("/tab-files/crm/secret", "GET"), ("/static-evil/a.js", "GET"), ("/static/x", "POST"),
            ("/static/%2e%2e/api/health", "GET"), ("/static/%252e%252e/x", "GET"),
            ("/static//x", "GET"), ("/static/x%5Cy", "GET"), ("/static/x%00y", "GET"),
            ("/api/tab-crm/people/a%2fb", "GET"), ("/api/tab-crm/people/a/b", "GET"),
            ("/api/tab-crm/tasks/id", "PATCH"), ("/api/tab-crm/tasks/42", "DELETE"),
            ("/api/tab-crm/tasks/42/", "PATCH"), ("/api/permissions/req", "DELETE"),
            ("/api/chat/live/elsewhere", "GET"), ("/api/sessions/abc", "PATCH"),
            ("/api/speech/providers", "GET"), ("/api/agent-calls/a", "GET"),
        ] {
            try expect(target(path, method) == nil, "\(method) \(path) passed")
        }
        for url in ["https://tab/static/app.js", "kairostab://other/static/app.js", "kairostab://user@tab/static/app.js",
                    "kairostab://tab:443/static/app.js"] {
            try expect(URL(string: url).flatMap { policy.target($0, method: "GET") } == nil, "\(url) passed")
        }
        return "Other tabs, wrong methods, encoded separators and other origins are blocked."
    }

    private static func redirects() throws -> String {
        let write = try required(target("/api/tab-crm/tasks/42", "PATCH"))
        let read = try required(target("/static/js/one.js", "HEAD"))
        for code in [307, 308] {
            try expect(policy.redirect("/api/tab-crm/tasks/43", status: code, from: write, base: base)?.method == "PATCH",
                       "\(code) lost the method")
        }
        try expect(policy.redirect("/api/tab-crm/tasks/43", status: 303, from: write, base: base)?.method == "GET", "303 did not switch")
        try expect(policy.redirect("https://desktop.example/static/js/two.js", status: 302, from: read, base: base)?.method == "HEAD",
                   "HEAD changed")
        try expect(policy.redirect("/static/js/two.js", status: 303, from: read, base: base)?.method == "HEAD", "303 changed HEAD")
        for code in [301, 302] {
            try expect(policy.redirect("/api/tab-crm/tasks/43", status: code, from: write, base: base) == nil, "\(code) followed a write")
        }
        for location in ["https://other.example/static/a", "http://desktop.example/static/a", "//desktop.example/static/a",
                         "https://desktop.example:444/static/a", "https://user@desktop.example/static/a",
                         "/static/%2E%2E/api/phone/tabs", "/static/a#fragment", "next.js", "/tab-files/school/view.js",
                         "/api/tab-crm/tasks/42", "/static/a, /static/b"] {
            try expect(policy.redirect(location, status: 307, from: read, base: base) == nil, "\(location) passed")
        }
        try expect(policy.redirect("/static/app.js", status: 303, from: write, base: base) == nil, "Scoped redirect escaped its owner")
        try expect(policy.redirect("/api/tab-crm/people/sam", status: 307, from: write, base: base) == nil, "New method was not checked")
        return "Same origin, same scope and the actual redirected method."
    }

    private static func signing() throws -> String {
        let client = APIClient(base: base, token: "fixture-phone-token")
        var page = URLRequest(url: URL(string: TabWebPolicy.origin + "/api/tab-crm/tasks/42")!)
        page.setValue("page-authorization", forHTTPHeaderField: "Authorization")
        page.setValue("school", forHTTPHeaderField: "X-Kairos-Phone-Tab")
        page.setValue("page-session", forHTTPHeaderField: "Cookie")
        page.setValue("foreign.example", forHTTPHeaderField: "Host")
        page.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body = Data(#"{"done":true}"#.utf8)
        let owned = try client.tabWebRequest(required(target("/api/tab-crm/tasks/42", "PATCH")),
                                              slug: "crm", pageRequest: page, body: body)
        try expect(owned.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-phone-token", "Page chose authorization")
        try expect(owned.value(forHTTPHeaderField: "X-Kairos-Phone-Tab") == "crm", "Page chose the tab")
        try expect(owned.value(forHTTPHeaderField: "Cookie") == nil && owned.value(forHTTPHeaderField: "Host") == nil,
                   "Page headers were forwarded")
        try expect(owned.httpBody == body && owned.url?.host == base.host, "Payload or desktop changed")
        let shared = try client.tabWebRequest(required(target("/static/app.js")), slug: "crm", pageRequest: page, body: nil)
        try expect(shared.value(forHTTPHeaderField: "X-Kairos-Phone-Tab") == nil, "The shared request was scoped")
        try expect(page.url?.scheme == "kairostab" && page.value(forHTTPHeaderField: "Authorization") == "page-authorization",
                   "The signed request was exposed")
        return "Only the signed desktop request contains the phone token."
    }

    private static func states() throws -> String {
        let replies: [(Int, String, TabPageState)] = [
            (409, "This tab is off.", .off),
            (409, "This tab needs your approval on the desktop.", .approval),
            (409, "This tab was removed or changed. Restart Kairos to load the current version.", .changed),
            (404, "This tab is not available in this account.", .unavailable),
            (404, "This tab has no screen of its own.", .desktop("This tab has no screen of its own.")),
            (403, "This tab asked for something the phone does not allow.", .refused),
            (503, "", .offline),
            (500, "", .failed),
        ]
        for (code, detail, expected) in replies {
            try expect(TabPageState.pageResponse(status: code, detail: detail) == expected, "\(code) \(detail)")
        }
        try expect(TabPageState.offline.line == "Your desktop is not reachable. Tabs open when it is back.", "Offline words")
        return "Off, approval, changed, unavailable, refused, offline and failed."
    }

    private static func required<T>(_ value: T?) throws -> T {
        guard let value else { throw CheckFailed("Expected an allowed target") }
        return value
    }
}
#endif
