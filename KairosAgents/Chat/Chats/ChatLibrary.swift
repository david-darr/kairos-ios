import SwiftUI
import WebKit

// Everything a chat holds on the desktop: its files, the pictures sent in it, and what was made in it (documents, code,
// diagrams and small apps), whether or not the messages on this phone show them. GET /api/sessions/{id}/phone/library
// names them; each opens through the route that already guards it. A desktop without the route changes nothing.

nonisolated struct ChatLibraryDTO: Decodable, Sendable {
    struct Picture: Decodable, Sendable { var id: String?; var url: String?; var at: Double? }
    struct Draft: Decodable, Sendable { var id: String?; var title: String?; var type: String?; var updated: Double?; var url: String?; var versions: Int? }
    struct File: Decodable, Sendable { var id: String?; var name: String?; var origin: String?; var url: String?; var size: Double?; var exists: Bool?; var at: Double? }
    var files: [File]?
    var images: [Picture]?
    var drafts: [Draft]?
}

nonisolated enum ChatLibrary {
    /// What the chat's messages on this phone do not already show, in the shapes the viewer opens.
    struct More: Hashable, Sendable {
        var files: [ChatFile] = []
        var times: [String: Date] = [:]
        /// By the file's id: "sent", "model" or "generated".
        var origins: [String: String] = [:]
    }

    static let draftPrefix = "make:"

    static func more(_ read: ChatLibraryDTO, shown: [ChatFile]) -> More {
        var out = More()
        var seen = Set(shown.map(\.id))
        func add(_ file: ChatFile, at: Double?, origin: String) {
            if let at, at > 0 { out.times[file.id] = Date(timeIntervalSince1970: at) }
            out.origins[file.id] = origin
            if seen.insert(file.id).inserted { out.files.append(file) }
        }
        for row in read.files ?? [] {
            guard let url = row.url, !url.isEmpty else { continue }
            let name = ChatFile.cleanName(row.name ?? "File")
            var file = ChatFile(id: url, name: name, kind: ChatFile.kind(forName: name), size: row.size.map { Int($0) })
            file.missing = row.exists == false
            add(file, at: row.at, origin: row.origin ?? "model")
        }
        for (n, row) in (read.images ?? []).enumerated() {
            guard let id = row.id, !id.isEmpty, let url = row.url, url.hasPrefix("/api/chat/images/") else { continue }
            // A picture that is one of the chat's files too is listed once.
            guard !seen.contains(where: { $0.contains(id) }) else { continue }
            add(ChatFile(id: url, name: "Picture \(n + 1).jpg", kind: .image), at: row.at, origin: "sent")
        }
        for row in read.drafts ?? [] {
            guard let id = row.id, !id.isEmpty, id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else { continue }
            let type = row.type ?? "document"
            add(draft(id: id, type: type, version: max(1, row.versions ?? 1), title: row.title ?? "Untitled"), at: row.updated, origin: "generated")
        }
        return out
    }

    /// A document, code, diagram or app made in the chat, as a file the viewer opens. Its type is in its id.
    static func draft(id: String, type: String, version: Int, title: String) -> ChatFile {
        let ext = ["app": "html", "document": "md", "diagram": "svg"][type] ?? "txt"
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: "-")
        return ChatFile(id: "\(draftPrefix)\(type):\(id):\(version)", name: "\(name.isEmpty ? "Untitled" : String(name.prefix(80))).\(ext)", kind: .text)
    }

    struct DraftID: Hashable, Sendable { var type: String; var id: String }
    static func draftID(_ file: String) -> DraftID? {
        guard file.hasPrefix(draftPrefix) else { return nil }
        let parts = file.dropFirst(draftPrefix.count).split(separator: ":").map(String.init)
        return parts.count == 3 ? DraftID(type: parts[0], id: parts[1]) : nil
    }

    /// Drawn as a page (an app or a diagram), not read as text.
    static func isPage(_ file: ChatFile) -> Bool { file.ext == "SVG" || draftID(file.id)?.type == "app" }

    /// "Document", "App": the word for a draft's kind. nil for an ordinary file.
    static func word(_ file: ChatFile) -> String? {
        guard let draft = draftID(file.id) else { return nil }
        return ["app": "App", "document": "Document", "diagram": "Diagram", "code": "Code"][draft.type] ?? "Draft"
    }
}

extension APIClient {
    func chatLibrary(_ sessionID: String) async throws -> ChatLibraryDTO? {
        try await APIClient.unlessMissing { try await get("/api/sessions/\(sessionID)/phone/library") }
    }

    /// The newest version of something made in the chat: an app as one self-contained page, anything else as its own text.
    func chatDraft(_ draft: ChatLibrary.DraftID) async throws -> Data {
        try await bytes("/api/makes/\(draft.id)/\(draft.type == "app" ? "export" : "download")")
    }
}

/// An app or a diagram made in the chat, in a web view of its own: no address, no cookies, nothing of Kairos in reach,
/// and no way to leave it but a link the person taps, which opens in Safari.
struct ChatPageView: UIViewRepresentable {
    let html: String
    let runs: Bool

    /// A diagram is only a picture: it is wrapped in a page that fits it to the screen, and nothing in it runs.
    static func page(_ text: String, svg: Bool) -> String {
        guard svg else { return text }
        return "<!doctype html><meta name=viewport content='width=device-width'><style>body{margin:0;display:grid;place-items:center;min-height:100vh}img{max-width:100%;height:auto}</style><img alt='' src='data:image/svg+xml;base64,\(Data(text.utf8).base64EncodedString())'>"
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = runs
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.isOpaque = false
        view.backgroundColor = .clear
        view.loadHTMLString(html, baseURL: nil)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = action.request.url else { return .cancel }
            if action.navigationType == .linkActivated, url.scheme == "https" || url.scheme == "http" {
                await UIApplication.shared.open(url)
                return .cancel
            }
            return ["about", "data", "blob"].contains(url.scheme ?? "") ? .allow : .cancel
        }
    }
}
