import SwiftUI

/// Workspace (from •••): the chat's folder and how many files changed, then Files / Changes / Website.
/// - Files: the folder as a tree in one card; folders gold; a changed file shows +n −n, a new one NEW.
/// - Changes: one file at a time: its name and +n −n, then numbered lines with a + or − column on a soft ground.
/// - Website: not readable from the phone yet (ChatsGaps.website), so it shows its unavailable state.
/// Foot: Open website, and Review changes (Next file while in Changes).
struct WorkspaceDrawer: View {
    let sessionID: String

    enum Tab: String, CaseIterable, Identifiable { case files = "Files", changes = "Changes", website = "Website"; var id: String { rawValue } }

    @State private var tab: Tab = .files
    @State private var tree: [String: [WorkspaceEntryDTO]] = [:]
    @State private var open: Set<String> = []
    @State private var changes: WorkspaceChangesDTO?
    @State private var problem: String?
    @State private var fileIndex = 0
    @State private var told: String?

    private var changedFiles: [WorkspaceChangeDTO] { changes?.files ?? [] }
    private var byPath: [String: WorkspaceChangeDTO] {
        Dictionary(changedFiles.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Workspace")
                        .font(KFont.ui(20, .semibold, relativeTo: .title3))
                        .foregroundStyle(Palette.ink)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ChatsGaps.folderPath)
                            .font(.system(size: 13, design: .monospaced)).foregroundStyle(Palette.inkFaint)
                        Text(changedLine).font(KFont.ui(15, .medium)).foregroundStyle(Palette.ink)
                    }
                    Picker("View", selection: $tab) {
                        ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if let problem {
                        DrawerUnavailable(line: problem, action: ("Try again", { Task { await load() } }))
                    } else {
                        switch tab {
                        case .files: filesView
                        case .changes: changesView
                        case .website: DrawerUnavailable(line: ChatsGaps.website)
                        }
                    }
                    if let told {
                        Text(told).font(KFont.ui(13.5, relativeTo: .footnote)).foregroundStyle(Palette.inkDim)
                    }
                    foot
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .toolbar(.hidden, for: .navigationBar)
        }
        .kDrawer([.large])
        .task { await load() }
    }

    private var changedLine: String {
        guard let changes else { return "Reading the folder…" }
        let count = changes.totals?.files ?? changedFiles.count
        return count == 1 ? "1 file changed this chat" : "\(count) files changed this chat"
    }

    // MARK: Files

    @ViewBuilder
    private var filesView: some View {
        if let root = tree[""] {
            VStack(spacing: 0) {
                if root.isEmpty { Text("This folder is empty.").font(KFont.ui(15)).foregroundStyle(Palette.inkDim).padding(20) }
                ForEach(rows(root, depth: 0), id: \.entry.path) { row in
                    treeRow(row.entry, depth: row.depth)
                }
            }
            .padding(.vertical, 6)
            .kDrawerCard()
        } else {
            ProgressView().tint(Palette.gold).frame(maxWidth: .infinity).padding(.vertical, 30)
        }
    }

    private struct Row { let entry: WorkspaceEntryDTO; let depth: Int }

    private func rows(_ entries: [WorkspaceEntryDTO], depth: Int) -> [Row] {
        entries.flatMap { entry -> [Row] in
            var out = [Row(entry: entry, depth: depth)]
            if entry.directory, open.contains(entry.path), let children = tree[entry.path] {
                out += rows(children, depth: depth + 1)
            }
            return out
        }
    }

    private func treeRow(_ entry: WorkspaceEntryDTO, depth: Int) -> some View {
        Button {
            if entry.directory { toggle(entry.path) } else if byPath[entry.path] != nil {
                fileIndex = changedFiles.firstIndex { $0.path == entry.path } ?? 0
                tab = .changes
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: entry.directory ? (open.contains(entry.path) ? "folder.fill" : "folder") : "doc")
                    .font(.system(size: 14))
                    .foregroundStyle(entry.directory ? Palette.goldText : Palette.inkDim)
                    .frame(width: 20)
                Text(entry.name)
                    .font(.system(size: 14, design: .monospaced))
                    .foregroundStyle(entry.directory ? Palette.goldText : Palette.ink)
                    .lineLimit(1)
                Spacer(minLength: 6)
                if let change = byPath[entry.path] { marks(change) }
            }
            .padding(.leading, 14 + CGFloat(depth) * 16)
            .padding(.trailing, 14)
            .frame(minHeight: 38)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.99))
    }

    @ViewBuilder
    private func marks(_ change: WorkspaceChangeDTO) -> some View {
        if change.status == "added" || change.status == "new" || change.status == "created" {
            Text("NEW").font(KFont.ui(11, .semibold, relativeTo: .caption2)).foregroundStyle(Palette.success)
        } else {
            HStack(spacing: 6) {
                if let added = change.added { Text("+\(added)").foregroundStyle(Palette.success) }
                if let removed = change.removed { Text("−\(removed)").foregroundStyle(Palette.danger) }
            }
            .font(.system(size: 12, weight: .medium, design: .monospaced))
        }
    }

    private func toggle(_ path: String) {
        if open.contains(path) { open.remove(path); return }
        open.insert(path)
        guard tree[path] == nil else { return }
        Task { await loadTree(path) }
    }

    // MARK: Changes

    /// The file shown in Changes, with its patch from the newest turn that has one.
    private var shownChange: (WorkspaceChangeDTO, [DiffLine])? {
        guard !changedFiles.isEmpty else { return nil }
        let file = changedFiles[min(fileIndex, changedFiles.count - 1)]
        let patch = (changes?.turns ?? []).lazy.compactMap { $0.files?.first { $0.path == file.path }?.patch }.first
        return (file, patch.map(DiffLine.parse) ?? [])
    }

    @ViewBuilder
    private var changesView: some View {
        if changes == nil {
            ProgressView().tint(Palette.gold).frame(maxWidth: .infinity).padding(.vertical, 30)
        } else if let shown = shownChange {
            let file = shown.0
            let lines = shown.1
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(file.path).font(.system(size: 13.5, weight: .medium, design: .monospaced)).foregroundStyle(Palette.ink).lineLimit(1)
                    Spacer()
                    marks(file)
                }
                .padding(12)
                Palette.line.frame(height: 1)
                if lines.isEmpty {
                    Text(file.binary == true ? "A binary file: no lines to show." : "The lines of this change are not in the reading.")
                        .font(KFont.ui(14)).foregroundStyle(Palette.inkDim).padding(14)
                } else {
                    ScrollView(.horizontal) {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(lines) { diffRow($0) }
                        }
                    }
                    .scrollIndicators(.hidden)
                }
            }
            .kDrawerCard()
        } else {
            DrawerUnavailable(line: "Nothing changed in this chat's folder.")
        }
    }

    private func diffRow(_ line: DiffLine) -> some View {
        let ground: Color = line.kind == .added ? Palette.success.opacity(0.14) : line.kind == .removed ? Palette.danger.opacity(0.14) : .clear
        let sign = line.kind == .added ? "+" : line.kind == .removed ? "−" : " "
        return HStack(spacing: 8) {
            Text(line.number.map(String.init) ?? "")
                .frame(width: 34, alignment: .trailing)
                .foregroundStyle(Palette.inkFaint)
            Text(line.kind == .hunk ? "" : sign)
                .frame(width: 10)
                .foregroundStyle(line.kind == .added ? Palette.success : Palette.danger)
            Text(line.text)
                .foregroundStyle(line.kind == .hunk ? Palette.inkFaint : Palette.ink)
                .fixedSize()
        }
        .font(.system(size: 12.5, design: .monospaced))
        .padding(.vertical, 1.5)
        .padding(.trailing, 12)
        .background(ground)
    }

    // MARK: Foot

    private var foot: some View {
        HStack(spacing: 10) {
            Button { told = ChatsGaps.website } label: {
                Text("Open website")
                    .font(KFont.ui(15.5, .semibold))
                    .foregroundStyle(ChatsAccent.ink)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(ChatsAccent.fill, in: Capsule())
            }
            Button {
                if tab == .changes, !changedFiles.isEmpty {
                    fileIndex = (fileIndex + 1) % changedFiles.count
                } else {
                    tab = .changes
                }
            } label: {
                Text(tab == .changes ? "Next file" : "Review changes")
                    .font(KFont.ui(15.5, .medium))
                    .foregroundStyle(Palette.ink)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(Palette.ink.opacity(0.08), in: Capsule())
            }
            .disabled(changedFiles.isEmpty)
        }
        .buttonStyle(PressStyle(scale: 0.97))
    }

    // MARK: Loading

    private func load() async {
        problem = nil
        guard let client = Connection.shared.client else {
            problem = "Connect to your desktop to see this chat's workspace."
            return
        }
        do {
            async let root = client.workspaceTree(sessionID: sessionID, path: "")
            async let changed = client.workspaceChanges(sessionID: sessionID)
            tree[""] = try await root.entries
            changes = try await changed
        } catch {
            problem = error.plainWords
        }
    }

    private func loadTree(_ path: String) async {
        guard let client = Connection.shared.client else { return }
        if let found = try? await client.workspaceTree(sessionID: sessionID, path: path) { tree[path] = found.entries }
    }
}
