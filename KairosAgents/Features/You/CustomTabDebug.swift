import SwiftUI

/// Bundled desktop-shaped replies for the screenshot gallery. The same scheme handler enforces the paths.
enum TabWebFixture: Equatable {
    case crm, school, loading, offline, off, approval, changed, unavailable, noScreen, refused, failed, stream

    static let list = #"""
    [
      {
        "slug": "crm", "name": "CRM", "kind": "user", "has_view": true, "style": "shared",
        "icon_svg": "<svg viewBox=\"0 0 24 24\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.6\"><path d=\"M15 21v-2a4 4 0 0 0-4-4H5a4 4 0 0 0-4 4v2\"/><circle cx=\"8\" cy=\"7\" r=\"4\"/><path d=\"M20 8v6m-3-3h6M17 21v-2a4 4 0 0 0-2-3.5\"/></svg>",
        "routes": [{"path": "/api/tab-crm/tasks", "method": "GET"}, {"path": "/api/tab-crm/tasks", "method": "POST"}]
      },
      {
        "slug": "school", "name": "School", "kind": "prebuilt", "has_view": true, "style": "own",
        "icon_svg": "<svg viewBox=\"0 0 24 24\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.6\"><path d=\"M12 3L1 8l11 5 9-4.1V17\"/><path d=\"M5 10.5V16c0 1.5 3 3.5 7 3.5s7-2 7-3.5v-5.5\"/></svg>",
        "routes": [{"path": "/api/tab-school/tasks", "method": "GET"}, {"path": "/api/tab-school/tasks", "method": "POST"}]
      }
    ]
    """#

    static let entries = (try? JSONDecoder().decode([PhoneTab].self, from: Data(list.utf8))) ?? []

    var entry: PhoneTab {
        let slug = self == .school ? "school" : "crm"
        return Self.entries.first(where: { $0.slug == slug })
            ?? PhoneTab(slug: slug, name: slug, iconSVG: nil, kind: "user", hasView: true, style: "shared", routes: [])
    }

    var initialState: TabPageState? {
        switch self {
        case .loading: .loading
        case .offline: .offline
        default: nil
        }
    }

    typealias Reply = (status: Int, type: String, body: String)

    func response(to target: TabWebPolicy.Target, body: Data?) -> Reply {
        if target.scope == .page {
            switch self {
            case .off: return (409, "text/plain", TabPageState.off.line)
            case .approval: return (409, "text/plain", TabPageState.approval.line)
            case .changed: return (409, "text/plain", TabPageState.changed.line)
            case .unavailable: return (404, "text/plain", TabPageState.unavailable.line)
            case .noScreen: return (404, "text/plain", "This tab has no screen of its own.")
            case .failed: return (500, "text/plain", "")
            default:
                return (200, "text/html; charset=utf-8", html(light: target.parts.percentEncodedQuery?.hasSuffix("light") == true))
            }
        }

        switch target.path {
        case "/static/phone/phoneTabHost.js":
            return (200, "text/javascript", """
            const root = document.documentElement;
            const mod = await import(root.dataset.viewUrl);
            await mod.render(document.getElementById("view-content"), root.dataset.tabSlug);
            """)
        case "/tab-files/\(entry.slug)/view.js":
            return (200, "text/javascript", script)
        case "/api/tab-\(entry.slug)/tasks":
            if target.method == "POST" {
                let fields = body.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Bool]
                return (fields?["done"] == true ? 200 : 422, "application/json", "{}")
            }
            let sample = self == .school
                ? #"["Prepare the term schedule","Review the applications","Send the school a quote"]"#
                : #"["Call Northgate Motors","Follow up with Patel","Send the school a quote"]"#
            return (200, "application/json", sample)
        case "/api/chat/live/events":
            return (200, "text/event-stream; charset=utf-8", "")
        default:
            return (404, "text/plain", "This tab is not available in this account.")
        }
    }

    private func html(light: Bool) -> String {
        """
        <!doctype html>
        <html lang="en" data-tab-slug="\(entry.slug)" data-view-url="/tab-files/\(entry.slug)/view.js">
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
        <style>
        * { box-sizing: border-box; }
        html, body { margin: 0; height: 100%; }
        :root {
          color-scheme: \(light ? "light" : "dark");
          --ink: \(light ? "#27231b" : "#f4eddf");
          --dim: \(light ? "#6d6050" : "#bcb09e");
          --card: \(light ? "#f2ece1" : "#211f1b");
          --line: \(light ? "#dcd2c1" : "#3e372c");
        }
        body { color: var(--ink); font: 16px -apple-system, sans-serif; }
        /* Exercise the phone theme's vertical safe-area padding in the screenshot fixtures. */
        #view-content {
          height: 100%; overflow: auto; display: flex; flex-direction: column;
          padding: calc(4px + env(safe-area-inset-top, 0px)) 18px calc(20px + env(safe-area-inset-bottom, 0px));
          scroll-padding-block: env(safe-area-inset-top, 0px) env(safe-area-inset-bottom, 0px);
        }
        h1 { font: italic 44px Georgia, serif; margin: 8px 0 4px; }
        h2 { font-size: 19px; margin: 26px 0 10px; }
        p { color: var(--dim); margin: 0 0 14px; }
        article { padding: 16px; background: var(--card); border: 1px solid var(--line);
                  border-radius: 20px; margin-bottom: 9px; }
        button { border: 1px solid var(--line); color: var(--ink); background: transparent;
                 border-radius: 20px; padding: 10px 16px; font: inherit; margin-top: 8px; }
        </style>
        <main data-custom-tab="true" id="view-content"></main>
        <script type="module" src="/static/phone/phoneTabHost.js"></script>
        </html>
        """
    }

    private var script: String {
        let description = self == .school ? "Your next school tasks" : "Your contacts and follow-ups"
        let markup = self == .stream
            ? "<h1>CRM</h1><h2>Team chat</h2><article role='status'>Waiting for chat</article>"
            : "<h1>\(entry.name)</h1><p>\(description)</p><h2>To do</h2>"
        let literal = (try? JSONEncoder().encode(markup)).map { String(decoding: $0, as: UTF8.self) } ?? "null"
        return """
        export async function render(root, slug) {
            root.innerHTML = \(literal);
            if (\(self == .stream)) {
                const source = new EventSource("/api/chat/live/events");
                const seen = [];
                source.onmessage = event => {
                    seen.push(event.data);
                    root.querySelector("article").textContent = seen.length === 2 ? "Two live events received" : "Chat connected";
                    if (seen.length === 2) source.close();
                };
                return;
            }
            const url = `/api/tab-${slug}/tasks`;
            const items = await fetch(url).then(reply => reply.json());
            for (const item of items) {
                const card = document.createElement("article");
                const label = document.createElement("div");
                label.textContent = item;
                const done = document.createElement("button");
                done.textContent = "Mark done";
                done.onclick = async () => {
                    const reply = await fetch(url, {
                        method: "POST", headers: {"Content-Type": "application/json"}, body: JSON.stringify({done: true})
                    });
                    if (reply.ok) done.textContent = "Done";
                };
                card.append(label, done);
                root.append(card);
            }
            if (\(self == .refused)) await fetch("/api/system/tabs");
        }
        """
    }
}

enum CustomTabDebug {
    static func view(_ name: String) -> AnyView? {
        #if DEBUG
        let fixture: TabWebFixture
        switch name {
        case "tabs-list": return AnyView(YouSettingsAddTabScreen(fixture: TabWebFixture.entries))
        case "tabs-saved": return AnyView(YouSettingsAddTabScreen(fixture: TabWebFixture.entries, fixtureOffline: true))
        case "tabs-jump":
            return AnyView(JumpChromePanel(previewTabs: TabWebFixture.entries.map(\.label)).kScreen())
        case "tabs-search":
            return AnyView(SearchLiveView(startQuery: "CRM", previewTabs: TabWebFixture.entries.map(\.label)))
        case "tabs-pin":
            return AnyView(HomeView().overlay(alignment: .bottom) { BottomChrome(previewPin: TabWebFixture.crm.entry.label) })
        case "tabs-sample": return AnyView(AddedTabScreen(title: "CRM"))
        case "tabs-crm": fixture = .crm
        case "tabs-school": fixture = .school
        case "tabs-stream": fixture = .stream
        case "tabs-loading": fixture = .loading
        case "tabs-offline": fixture = .offline
        case "tabs-off": fixture = .off
        case "tabs-approval": fixture = .approval
        case "tabs-changed": fixture = .changed
        case "tabs-unavailable": fixture = .unavailable
        case "tabs-no-screen": fixture = .noScreen
        case "tabs-refused": fixture = .refused
        case "tabs-failed": fixture = .failed
        case "tabs-checks": return AnyView(ChecksPage(title: "Custom tab checks") { CustomTabChecks.run() })
        default: return nil
        }
        return AnyView(CustomTabScreen(slug: fixture.entry.slug, fixture: fixture))
        #else
        return nil
        #endif
    }
}
