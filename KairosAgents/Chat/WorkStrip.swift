import SwiftUI

// A reply's tool steps as one quiet row (David, 2026-12-04: the raw list of commands, paths and JSON was too much).
// "Worked through 12 steps" once it is done, "Working · Reading files" while it runs. A tap opens it to one plain line
// per step. The words follow the desktop's work strip (jarvis-app static/js/chatWorkModel.js, core/work_steps.py):
// the tool's name decides the kind, and what the tool was given is never shown, apart from a file's own name.

/// What sort of work a step was.
nonisolated enum WorkKind: Hashable, Sendable {
    case terminal, edit, read, search, web, browser, computer, memory, skills, agent, connector, other

    private static let terminalNames: Set<String> = ["bash", "powershell", "shell", "exec_command", "run_command", "run_shell", "execute_bash", "terminal"]
    private static let editNames: Set<String> = ["edit", "write", "multiedit", "notebookedit", "apply_patch", "edit_file", "write_file", "create_file", "replace_in_file"]
    private static let readNames: Set<String> = ["read", "glob", "grep", "ls", "read_file", "list_dir", "list_files", "list_directory", "find_files", "search_files"]
    private static let searchNames: Set<String> = ["websearch", "web_search", "search_web"]
    private static let webNames: Set<String> = ["webfetch", "web_fetch", "fetch_url", "http_get", "fetch"]

    /// The same sorting the desktop does (core/work_steps.py kind_of); a connector's call is any `mcp__server__tool`
    /// that is not the desktop's own hive mind.
    static func of(name rawName: String) -> WorkKind {
        var text = rawName.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("mcp__") {
            let parts = text.dropFirst(5).components(separatedBy: "__")
            if parts.first == "hive_mind", parts.count > 1 {
                text = parts.dropFirst().joined(separator: "__")
            } else {
                return .connector
            }
        }
        let low = text.lowercased()
        if terminalNames.contains(low) { return .terminal }
        if editNames.contains(low) { return .edit }
        if readNames.contains(low) { return .read }
        if searchNames.contains(low) { return .search }
        if webNames.contains(low) { return .web }
        if low.contains("skill") { return .skills }
        if low.contains("browser") { return .browser }
        if low == "computer" || low.hasSuffix("__computer") { return .computer }
        if ["note", "memory", "remember", "recall", "vault"].contains(where: { low.contains($0) }) { return .memory }
        if ["task", "agent", "start_chat", "message_chat"].contains(low) || low.hasPrefix("spawn") { return .agent }
        return .other
    }

    var symbol: String {
        switch self {
        case .terminal: "terminal"
        case .edit: "pencil"
        case .read: "doc.text"
        case .search: "magnifyingglass"
        case .web: "globe"
        case .browser: "safari"
        case .computer: "desktopcomputer"
        case .memory: "brain"
        case .skills: "sparkles"
        case .agent: "person.2"
        case .connector: "puzzlepiece.extension"
        case .other: "wrench.and.screwdriver"
        }
    }

    /// What the header says while a step of this kind runs.
    var runningPhrase: String {
        switch self {
        case .terminal: "Running a command"
        case .edit: "Editing files"
        case .read: "Reading files"
        case .search: "Searching the web"
        case .web: "Opening a page"
        case .browser: "Using the browser"
        case .computer: "Using the computer"
        case .memory: "Checking memory"
        case .skills: "Using a skill"
        case .agent: "Working with an agent"
        case .connector: "Using a connector"
        case .other: "Using a tool"
        }
    }
}

/// The bundled product logos (Simple Icons, CC0, in the asset catalog as `brand-<key>`), with each product's own colour as
/// the desktop has it (connectorIcons.js).
nonisolated enum BrandLogo {
    static func of(_ names: String?...) -> (asset: String, color: UInt32)? {
        let aliases = ["n8nofficial": "n8n", "prismapostgres": "prisma", "wordpresscom": "wordpress"]
        for name in names.compactMap({ $0 }) {
            let plain = name.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
            let key = aliases[plain] ?? plain
            if let color = colors[key], UIImage(named: "brand-" + key) != nil { return ("brand-" + key, color) }
        }
        return nil
    }

    static let colors: [String: UInt32] = [
        "airtable": 0x18BFFF, "algolia": 0x003DFF, "alltrails": 0x142800, "asana": 0xF06A6A, "atlassian": 0x0052CC, "betterstack": 0x000000, "box": 0x0061D5, 
        "buildkite": 0x14CC80, "calendly": 0x006BFF, "circleci": 0x343434, "clickup": 0x7B68EE, "cloudflare": 0xF38020, "cloudinary": 0x3448C5, 
        "confluence": 0x172B4D, "datadog": 0x632CA6, "discord": 0x5865F2, "dropbox": 0x0061FF, "figma": 0xF24E1E, "github": 0x181717, "gitlab": 0xFC6D26, 
        "gmail": 0xEA4335, "google": 0x4285F4, "googlecalendar": 0x4285F4, "googledocs": 0x4285F4, "googledrive": 0x4285F4, "googleforms": 0x7248B9, 
        "googlesheets": 0x34A853, "googleslides": 0xFBBC04, "grafana": 0xF46800, "hubspot": 0xFF7A59, "huggingface": 0xFFD21E, "imessage": 0x34DA50, 
        "indeed": 0x003A9B, "intercom": 0x6AFDEF, "jira": 0x0052CC, "linear": 0x5E6AD2, "matrix": 0x000000, "mattermost": 0x0058CC, "miro": 0x050038, 
        "mixpanel": 0x7856FF, "n8n": 0xFF91AC, "neon": 0x34D59A, "netlify": 0x00C7B7, "notion": 0x000000, "paypal": 0x002991, "postman": 0xFF6C37, 
        "prisma": 0x2D3748, "railway": 0x0B0D0E, "robinhood": 0xCCFF00, "sentry": 0x362D59, "signal": 0x3B45FD, "square": 0x3E4348, "strava": 0xFC4C02, 
        "stripe": 0x635BFF, "supabase": 0x3FCF8E, "telegram": 0x26A5E4, "todoist": 0xE44332, "trivago": 0xE32851, "unrealengine": 0x0E1128, "vercel": 0x000000, 
        "webflow": 0x146EF5, "whatsapp": 0x25D366, "wolfram": 0xDD1100, "wordpress": 0x21759B, "zapier": 0xFF4F00
    ]
}

extension StepLine {
    nonisolated var kind: WorkKind { WorkKind.of(name: name) }

    /// "Gmail" for `mcp__claude_ai_Gmail__search_threads`: the server's own words, not the call.
    nonisolated var connectorName: String? {
        guard name.hasPrefix("mcp__") else { return nil }
        var server = name.dropFirst(5).components(separatedBy: "__").first ?? ""
        for prefix in ["claude_ai_", "plugin_"] where server.hasPrefix(prefix) { server = String(server.dropFirst(prefix.count)) }
        let words = server.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ").trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty else { return nil }
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    /// The bundled brand logo (Simple Icons, CC0, in the asset catalog as `brand-<key>`) for this connector, if the
    /// app has one. The tile with the product's first letter is the fallback.
    nonisolated var brandAsset: String? {
        connectorName.flatMap { BrandLogo.of($0)?.asset }
    }

    /// A file's own name, only for a step that read or wrote one. Never a folder, a path or what a tool was given.
    nonisolated var fileName: String? {
        let lowName = name.lowercased()
        guard kind == .edit || ["read", "read_file"].contains(lowName) else { return nil }
        let first = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let piece = (first.components(separatedBy: ", ").first ?? "").trimmingCharacters(in: .whitespaces)
        guard !piece.isEmpty, !piece.hasPrefix("{"), !piece.hasPrefix("Using ") else { return nil }
        guard let last = piece.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last else { return nil }
        let file = String(last)
        guard file.contains("."), file.count <= 40, !file.contains(" ") || piece == file else { return nil }
        return file
    }

    /// One plain line: "Read frontend-style.md", "Searched the code", "Ran a command". Present tense while it runs.
    nonisolated func plainLabel(running: Bool) -> String {
        // A line already in plain words (the sample desktop's) is shown as it is.
        if name.isEmpty { return ChatFormat.oneLine(text) }
        let lowName = name.lowercased()
        switch kind {
        case .terminal:
            return running ? "Running a command" : "Ran a command"
        case .edit:
            let verb = running ? (lowName == "write" ? "Writing" : "Editing") : (lowName == "write" ? "Wrote" : "Edited")
            return verb + " " + (fileName ?? "a file")
        case .read:
            switch lowName {
            case "grep", "search_files": return running ? "Searching the code" : "Searched the code"
            case "read", "read_file": return (running ? "Reading " : "Read ") + (fileName ?? "a file")
            default: return running ? "Looking through files" : "Looked through files"
            }
        case .search: return running ? "Searching the web" : "Searched the web"
        case .web: return running ? "Opening a web page" : "Opened a web page"
        case .browser: return running ? "Using the browser" : "Used the browser"
        case .computer: return running ? "Using the computer" : "Used the computer"
        case .memory: return running ? "Checking memory" : "Checked memory"
        case .skills: return running ? "Using a skill" : "Used a skill"
        case .agent: return running ? "Working with an agent" : "Worked with an agent"
        case .connector:
            let product = connectorName ?? "a connector"
            return (running ? "Using " : "Used ") + product
        case .other:
            if lowName == "toolsearch" { return running ? "Looking up tools" : "Looked up tools" }
            return running ? "Using a tool" : "Used a tool"
        }
    }
}

/// The one quiet row a reply's tool steps collapse into. Closed, it says how much work there was (or what is running
/// now); open, it lists one plain line per step. It draws no motion of its own while the steps change.
struct WorkStrip: View {
    let steps: [StepLine]
    /// Narration between tool calls, shown first when the row is open.
    var notes = ""
    /// The reply is still being written.
    let running: Bool
    @State private var open: Bool

    init(steps: [StepLine], notes: String = "", running: Bool) {
        self.steps = steps
        self.notes = notes
        self.running = running
        #if DEBUG
        // Pictures: -kWorkOpen YES starts the row open.
        _open = State(initialValue: UserDefaults.standard.bool(forKey: "kWorkOpen"))
        #else
        _open = State(initialValue: false)
        #endif
    }

    private var current: StepLine? { steps.last(where: { !$0.done }) ?? steps.last }

    private var headline: String {
        if running {
            if let current, current.kind == .connector, let product = current.connectorName { return "Working · Using " + product }
            return "Working · " + (current?.kind.runningPhrase ?? "Starting")
        }
        return "Worked through \(steps.count) step\(steps.count == 1 ? "" : "s")"
    }

    /// Each kind of work once, in the order it first came up.
    private var marks: [StepLine] {
        var seen = Set<String>()
        var result: [StepLine] = []
        for step in steps {
            let key = step.kind == .connector ? "c:" + (step.connectorName ?? "") : "k:\(step.kind)"
            if seen.insert(key).inserted { result.append(step) }
        }
        return Array(result.prefix(4))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(Motion.gentle) { open.toggle() }
            } label: {
                HStack(spacing: 8) {
                    if running {
                        ProgressView().controlSize(.mini).tint(Palette.inkDim).frame(width: 16, height: 16)
                    }
                    Text(headline)
                        .font(KFont.ui(14.5, relativeTo: .subheadline))
                        .foregroundStyle(Palette.inkDim)
                        .lineLimit(1)
                    HStack(spacing: 5) {
                        ForEach(marks) { mark in WorkMark(step: mark, size: 13) }
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Palette.inkFaint)
                        .rotationEffect(.degrees(open ? 90 : 0))
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel(headline)
            .accessibilityHint(open ? "Hides the steps" : "Shows the steps")

            if open {
                VStack(alignment: .leading, spacing: 8) {
                    if !notes.isEmpty {
                        Text(notes)
                            .font(KFont.ui(13.5, relativeTo: .footnote))
                            .foregroundStyle(Palette.inkFaint)
                            .padding(.bottom, 2)
                    }
                    ForEach(steps) { step in
                        HStack(spacing: 9) {
                            if step.failed {
                                Image(systemName: "exclamationmark.circle")
                                    .font(.system(size: 13))
                                    .foregroundStyle(Palette.inkFaint)
                                    .frame(width: 18)
                                Text(step.plainLabel(running: false) + " · didn't go through")
                                    .font(KFont.ui(13.5, relativeTo: .footnote))
                                    .foregroundStyle(Palette.inkFaint)
                                    .lineLimit(1)
                                StepTime(step: step)
                            } else {
                                WorkMark(step: step, size: 13).frame(width: 18)
                                Text(step.plainLabel(running: !step.done))
                                    .font(KFont.ui(14, relativeTo: .footnote))
                                    .foregroundStyle(step.done ? Palette.inkDim : Palette.ink)
                                    .lineLimit(1)
                                StepTime(step: step)
                            }
                        }
                    }
                }
                .padding(.leading, 4)
                .padding(.bottom, 6)
                .transition(.opacity)
            }
        }
    }
}

/// How long a step took, or a running one's time so far, at the end of its line. Nothing where the desktop does not say.
struct StepTime: View {
    let step: StepLine

    var body: some View {
        if let begun = step.started, !step.done || step.ended != nil {
            Spacer(minLength: 6)
            Group {
                if step.done, let length = step.duration() {
                    Text(ChatWorkCard.clock(length))
                } else {
                    Text(begun, style: .timer)
                }
            }
            .font(KFont.ui(12.5, .medium, relativeTo: .caption))
            .foregroundStyle(Palette.goldText)
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
        }
    }
}

/// A step's small logo: a glyph for the kind of tool, a monogram for a connector.
private struct WorkMark: View {
    let step: StepLine
    let size: CGFloat

    var body: some View {
        if step.kind == .connector, let logo = step.brandAsset {
            Image(logo)
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .foregroundStyle(Palette.inkFaint)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else if step.kind == .connector, let initial = step.connectorName?.first {
            Text(String(initial))
                .font(KFont.ui(size - 4, .semibold))
                .foregroundStyle(Palette.ground)
                .frame(width: size + 1, height: size + 1)
                .background(Palette.inkFaint, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                .accessibilityHidden(true)
        } else {
            Image(systemName: step.kind.symbol)
                .font(.system(size: size - 1))
                .foregroundStyle(Palette.inkFaint)
                .accessibilityHidden(true)
        }
    }
}
