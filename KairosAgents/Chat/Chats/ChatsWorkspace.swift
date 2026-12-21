import SwiftUI

/// Workspace (from •••): the chat's folder and how many files changed, then Files / Changes / Website.
/// - Files: the folder as a tree in one card; folders gold; a changed file shows +n −n, a new one NEW.
/// - Changes: one file at a time: its name and +n −n, then numbered lines with a + or − column on a soft ground.
/// - Website: the running site's state (GET .../workspace/website); Open website shows it full screen through the
///   desktop's preview (WebsitePreview). A desktop without those routes keeps the plain line (ChatsGaps.website).
/// Header: the folder's name and branch from GET .../workspace/summary (never its path), else the plain label.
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
    @State private var summary: WorkspaceSummaryDTO?
    @State private var website: WorkspaceWebsiteDTO?
    /// The website read: nil while unread or on a desktop without it.
    @State private var websiteProblem: String?
    @State private var showingSite = false
    /// The file open in the reader sheet. `readOff`: the desktop has no phone file read, so files go to Changes.
    @State private var reading: FileReadTarget?
    @State private var readOff = false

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
                        Text(folderLine)
                            .font(.system(size: 13, design: .monospaced)).foregroundStyle(Palette.inkFaint)
                            .lineLimit(1)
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
                        case .website: websiteView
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
        .sheet(item: $reading) { target in
            FileReaderSheet(sessionID: sessionID, target: target) {
                readOff = true
                if byPath[target.path] != nil {
                    fileIndex = changedFiles.firstIndex { $0.path == target.path } ?? 0
                    tab = .changes
                }
            }
        }
        .fullScreenCover(isPresented: $showingSite) {
            if let client = Connection.shared.client, let preview = website?.preview {
                WebsitePreview(client: client, previewPath: preview, title: website?.appName ?? summary?.folder ?? "Website") {
                    showingSite = false
                }
            }
        }
    }

    private var folderLine: String {
        guard let summary, let folder = summary.folder, !folder.isEmpty else { return ChatsGaps.folderPath }
        var parts = [folder]
        if let branch = summary.branch, !branch.isEmpty { parts.append(branch) }
        if let folders = summary.folders, folders > 1 { parts.append("\(folders) folders") }
        return parts.joined(separator: " · ")
    }

    // MARK: Website

    @ViewBuilder
    private var websiteView: some View {
        if let website {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Circle().fill(siteColor(website)).frame(width: 9, height: 9)
                    Text(siteLine(website)).font(KFont.ui(16, .medium)).foregroundStyle(Palette.ink)
                    Spacer(minLength: 0)
                }
                if let name = website.appName, !name.isEmpty {
                    Text(name).font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.inkDim)
                }
                if website.running == true, let started = website.startedAt {
                    Text("Started \(Date(timeIntervalSince1970: started).formatted(.relative(presentation: .named)))")
                        .font(KFont.ui(13.5, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint)
                }
                if website.running == true, website.preview == nil, website.desktop != true {
                    Text(ChatsGaps.website).font(KFont.ui(13.5, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint)
                }
                if website.running != true {
                    Text("Start it on your desktop. Starting and stopping stay on the computer.")
                        .font(KFont.ui(13.5, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .kDrawerCard()
        } else {
            DrawerUnavailable(line: websiteProblem ?? ChatsGaps.website)
        }
    }

    private func siteLine(_ site: WorkspaceWebsiteDTO) -> String {
        if site.running == true { return site.desktop == true ? "The app is running on your desktop" : (site.ready == true ? "Running" : "Starting") }
        if let code = site.exitCode, code != 0 { return "Stopped with an error (\(code))" }
        return "Not running"
    }

    private func siteColor(_ site: WorkspaceWebsiteDTO) -> Color {
        if site.running == true { return site.ready == true ? Palette.success : Palette.gold }
        return site.exitCode.map { $0 != 0 } == true ? Palette.danger : Palette.inkFaint
    }

    private var changedLine: String {
        guard let changes else { return "Reading the folder…" }
        let count = summary?.filesChanged ?? changes.totals?.files ?? changedFiles.count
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
            if entry.directory {
                toggle(entry.path)
            } else if !readOff {
                reading = FileReadTarget(path: entry.path, name: entry.name)
            } else if byPath[entry.path] != nil {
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
    private var shownChange: (WorkspaceChangeDTO, [ChatDiffLine])? {
        guard !changedFiles.isEmpty else { return nil }
        let file = changedFiles[min(fileIndex, changedFiles.count - 1)]
        let patch = (changes?.turns ?? []).lazy.compactMap { $0.files?.first { $0.path == file.path }?.patch }.first
        return (file, patch.map(ChatDiffLine.parse) ?? [])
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

    private func diffRow(_ line: ChatDiffLine) -> some View {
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
            Button {
                if website?.preview != nil { showingSite = true } else { told = websiteProblem ?? ChatsGaps.website }
            } label: {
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
        // The header and the Website tab: a desktop without these reads keeps the plain lines.
        summary = try? await client.workspaceSummary(sessionID: sessionID)
        do {
            website = try await client.workspaceWebsite(sessionID: sessionID)
        } catch {
            // 403: only an administrator sees the running site, as on the desktop.
            websiteProblem = error.plainWords
        }
    }

    private func loadTree(_ path: String) async {
        guard let client = Connection.shared.client else { return }
        if let found = try? await client.workspaceTree(sessionID: sessionID, path: path) { tree[path] = found.entries }
    }
}
