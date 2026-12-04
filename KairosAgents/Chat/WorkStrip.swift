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
        guard let product = connectorName else { return nil }
        var key = product.lowercased().filter { $0.isLetter || $0.isNumber }
        let aliases = ["n8nofficial": "n8n", "prismapostgres": "prisma", "wordpresscom": "wordpress", "googlecalendar": "googlecalendar"]
        key = aliases[key] ?? key
        let name = "brand-" + key
        return UIImage(named: name) != nil ? name : nil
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
                            } else {
                                WorkMark(step: step, size: 13).frame(width: 18)
                                Text(step.plainLabel(running: !step.done))
                                    .font(KFont.ui(14, relativeTo: .footnote))
                                    .foregroundStyle(step.done ? Palette.inkDim : Palette.ink)
                                    .lineLimit(1)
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
