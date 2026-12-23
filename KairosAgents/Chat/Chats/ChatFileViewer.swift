import SwiftUI
import UIKit

/// Opening files (spec section 3, "Opening files"): a file opens full screen over the chat, in one frame for every kind.
/// - Header like the chat's: the back circle, the file's name in the centre capsule, Share and ••• on the right.
/// - One faint line under it: the kind and its size.
/// - At the bottom, a glass bar: Copy and Save to Files as small circles, then a wide "Ask about this", which puts the
///   file in the reply box and goes back to the chat.
/// - Several files: swipe between them; the bar becomes a strip of thumbnails (the open one ringed in gold) and
///   "2 of 5", which opens the grid of all of them (All / Made here / You added).
/// Kinds: a CSV is a sortable table with Filter and Chart; code and plain text are numbered lines with colours and a Wrap
/// lines button; a photo runs edge to edge under dark glass; a PDF is white pages with "Page 1 of 2"; everything else uses
/// the system preview. A website has its own viewer (ChatsWebsite.swift).
/// - A picture the chat made also has the desktop's picture tools (PictureTools.swift), in the bar and in •••, when the
///   desktop says it has them.
struct ChatFileViewer: View {
    let files: [ChatFile]
    @State var index: Int
    let load: (ChatFile) async throws -> Data
    var thumbChat: String? = nil
    var fetch: ((ChatFile) async throws -> URL)? = nil
    let close: () -> Void
    /// The desktop's picture tools for this chat. nil where the viewer has none.
    var pictures: PictureTools? = nil
    /// A marked picture is ready on the desktop: it goes on the message being written, with these words.
    var attach: ((PictureResultDTO, _ words: String, _ picture: Data?) -> Void)? = nil
    /// Ask about this: the screen puts the file into the reply box.
    let ask: (ChatFile) -> Void

    /// Each file already on this phone's disk, by its id. A page next to the open one is read before it is swiped to.
    @State private var placedURLs: [String: URL] = [:]
    @State private var copied = false
    @State var showGrid = false
    @State private var saving: URL?
    /// How far the header and the bar reach in, so a photo can run under them and everything else stops at them.
    @State private var headerHeight: CGFloat = 80
    @State private var barHeight: CGFloat = 72

    private var photo: Bool { Self.isPhoto(current) }
    private static func isPhoto(_ file: ChatFile) -> Bool { file.kind == .image && !ChatLibrary.isPage(file) }
    @State private var drawing: PictureToolOpen?
    @State private var asking: PictureToolOpen?
    /// The open file's id, so a copy that joins the list never turns the viewer to another file.
    @State private var openID: String?

    /// The chat's files, with the copies the tools made after their source.
    private var shown: [ChatFile] { pictures?.placed(files) ?? files }
    private var shareURL: URL? { placedURLs[current.id] }
    private var tools: [PictureTool] { pictures?.tools(for: current) ?? [] }
    private var current: ChatFile { shown[min(max(0, index), shown.count - 1)] }

    var body: some View {
        if shown.isEmpty {
            Color.clear.onAppear(perform: close)
        } else {
            GeometryReader { screen in
                ZStack {
                    TabView(selection: $index) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { offset, file in
                            KindPage(file: file, load: load, fetch: fetch, active: abs(offset - index) <= 1) { url in
                                placedURLs[file.id] = url
                            }
                            .padding(Self.isPhoto(file) ? EdgeInsets() : EdgeInsets(
                                top: screen.safeAreaInsets.top + headerHeight + 6, leading: shown.count > 1 ? 22 : 16,
                                bottom: screen.safeAreaInsets.bottom + barHeight + 6, trailing: shown.count > 1 ? 22 : 16))
                            .tag(offset)
                            .accessibilityLabel(file.name)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    .ignoresSafeArea()
                    if photo { shades }
                    VStack(spacing: 6) {
                        VStack(spacing: 6) {
                            header
                            if !photo { about }
                        }
                        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { headerHeight = $0 }
                        Spacer(minLength: 0)
                        VStack(spacing: 10) {
                            if photo { about }
                            bar
                        }
                        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { barHeight = $0 }
                    }
                }
            }
            // Dark glass over a photo, whatever the app's look.
            .environment(\.colorScheme, photo ? .dark : scheme)
            .background((photo ? Color.black : Palette.ground).ignoresSafeArea())
            .animation(Motion.snappy, value: index)
            .onAppear { openID = current.id }
            .onChange(of: index) { openID = current.id }
            .onChange(of: shown.map(\.id)) { _, ids in
                if let openID, let place = ids.firstIndex(of: openID), place != index { index = place }
            }
            .sheet(isPresented: $showGrid) {
                FileGrid(files: shown, current: index, load: load, fetch: fetch, thumbChat: thumbChat) { picked in
                    index = picked
                    showGrid = false
                }
            }
            .fileMover(isPresented: Binding(get: { saving != nil }, set: { if !$0 { saving = nil } }), file: saving) { _ in
                saving = nil
            }
            .task { await pictures?.refresh() }
            .sheet(item: $asking) { open in
                if let pictures { PictureToolDrawer(open: open, tools: pictures, made: showCopy) }
            }
            .fullScreenCover(item: $drawing) { open in
                if let pictures {
                    PictureMarkPage(open: open, tools: pictures) { result, words, picture in
                        if open.tool.attaches { attach?(result, words, picture) } else { showCopy(result) }
                    }
                }
            }
            .actionNotice(bottom: 72, covering: true)
        }
    }

    private func pick(_ tool: PictureTool) {
        guard let shareURL else { return }
        Haptics.tap()
        let open = PictureToolOpen(tool: tool, file: current, url: shareURL)
        if tool.draws { drawing = open } else { asking = open }
    }

    /// The new picture is next to the one it was made from: turn to it.
    private func showCopy(_ made: PictureResultDTO) {
        guard let url = made.url, let place = shown.firstIndex(where: { $0.id == url }) else { return }
        Haptics.success()
        openID = url
        withAnimation(Motion.snappy) { index = place }
        ActionNotices.shared.show("Made a copy: \(shown[place].name)", symbol: "checkmark", seconds: 4)
    }

    @ViewBuilder private var toolButtons: some View {
        ForEach(tools) { tool in
            Button(tool.title, systemImage: tool.symbol) { pick(tool) }
        }
    }

    @Environment(\.colorScheme) private var scheme

    private var about: some View {
        Text(FileTypeTile.line(current))
            .font(KFont.ui(13, photo ? .medium : .regular, relativeTo: .footnote))
            .foregroundStyle(photo ? Color.white : Palette.inkFaint)
            .shadow(color: .black.opacity(photo ? 0.5 : 0), radius: 3)
    }

    /// Keeps the header and the bar readable over a bright picture.
    private var shades: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom).frame(height: 150)
            Spacer(minLength: 0)
            LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom).frame(height: 190)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private var header: some View {
        HStack {
            GlassIconButton(symbol: "chevron.left", label: "Back to the chat", action: close)
            Spacer(minLength: 8)
            Text(current.name)
                .font(KFont.ui(15.5, .medium, relativeTo: .subheadline))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .padding(.horizontal, 15)
                .frame(height: 44)
                .kGlass(Capsule())
            Spacer(minLength: 8)
            HStack(spacing: 0) {
                Group {
                    if let shareURL {
                        ShareLink(item: shareURL) { Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44) }
                    } else {
                        ShareLink(item: current.name) { Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44) }
                    }
                }
                .accessibilityLabel("Share")
                Menu {
                    Button("All files", systemImage: "square.grid.2x2") { showGrid = true }
                    Button("Ask about this", systemImage: "text.bubble") { ask(current) }
                    if !tools.isEmpty {
                        Section("Picture tools") { toolButtons }
                            .disabled(shareURL == nil)
                    }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 44, height: 44)
                }
                .accessibilityLabel("More")
            }
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 2)
            .kGlass(Capsule(), interactive: true)
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
    }

    @ViewBuilder
    private var bar: some View {
        HStack(spacing: 8) {
            if shown.count > 1 {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(Array(shown.enumerated()), id: \.offset) { offset, file in
                                Button {
                                    Haptics.select()
                                    withAnimation(Motion.snappy) { index = offset }
                                } label: {
                                    FileArt(file: file, load: load, thumbChat: thumbChat)
                                        .frame(width: 44, height: 44)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .strokeBorder(offset == index ? Palette.gold : Palette.line, lineWidth: offset == index ? 2 : 1))
                                }
                                .buttonStyle(PressStyle())
                                .id(offset)
                                .accessibilityLabel("Show \(file.name)")
                            }
                        }
                        .padding(.leading, 8)
                    }
                    .scrollIndicators(.hidden)
                    .onChange(of: index) { withAnimation(Motion.snappy) { proxy.scrollTo(index, anchor: .center) } }
                }
                toolsMenu
                Button { showGrid = true } label: {
                    Text("\(index + 1) of \(shown.count)")
                        .font(KFont.ui(14, .semibold, relativeTo: .footnote))
                        .foregroundStyle(Palette.ink)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .padding(.horizontal, 12)
                        .frame(height: 44)
                }
                .accessibilityLabel("File \(index + 1) of \(shown.count). Show all files")
            } else {
                circle(copied ? "checkmark" : "doc.on.doc", label: current.kind == .image ? "Copy image" : "Copy", action: copy)
                circle("square.and.arrow.down", label: "Save to Files", action: save)
                    .disabled(shareURL == nil)
                toolsMenu
                Button { ask(current) } label: {
                    Text("Ask about this")
                        .font(KFont.ui(16, .semibold))
                        .foregroundStyle(ChatsAccent.ink)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(ChatsAccent.fill, in: Capsule())
                }
            }
        }
        .buttonStyle(PressStyle(scale: 0.95))
        .padding(6)
        .kGlass(Capsule())
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    /// The desktop's picture tools, only while this picture has some.
    @ViewBuilder private var toolsMenu: some View {
        if !tools.isEmpty {
            Menu { toolButtons } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Palette.ink)
                    .frame(width: 44, height: 44)
                    .background(Palette.ink.opacity(0.08), in: Circle())
            }
            .disabled(shareURL == nil)
            .accessibilityLabel("Picture tools")
        }
    }

    private func circle(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Palette.ink)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 44, height: 44)
                .background(Palette.ink.opacity(0.08), in: Circle())
        }
        .accessibilityLabel(label)
    }

    private func copy() {
        if current.kind == .image, let data = current.local ?? FileCache.shared.data(current.id), let image = UIImage(data: data) {
            UIPasteboard.general.image = image
        } else if let url = shareURL, let text = try? String(contentsOf: url, encoding: .utf8), text.count < 1_000_000 {
            UIPasteboard.general.string = text
        } else {
            UIPasteboard.general.string = current.name
        }
        Haptics.success()
        withAnimation(Motion.snappy) { copied = true }
        Task {
            try? await Task.sleep(for: .seconds(1.4))
            withAnimation(Motion.snappy) { copied = false }
        }
    }

    /// Save to Files moves a copy, so the cached file stays where the viewer reads it.
    private func save() {
        guard let shareURL else { return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("save-\(UUID().uuidString)", isDirectory: true)
        let copy = folder.appendingPathComponent(current.name)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: shareURL, to: copy)
            saving = copy
        } catch {
            Haptics.warning()
        }
    }
}

// MARK: - Kinds

/// One file in the viewer: a sortable table for a CSV, numbered coloured lines for code and text, else today's page.
private struct KindPage: View {
    let file: ChatFile
    let load: (ChatFile) async throws -> Data
    let fetch: ((ChatFile) async throws -> URL)?
    let active: Bool
    let ready: (URL) -> Void

    @State private var text: String?
    @State private var tried = false

    private var kind: Kind {
        let ext = file.ext.lowercased()
        if ChatLibrary.isPage(file) { return .page }
        if ext == "md" || ext == "markdown" { return .document }
        if ext == "csv" || ext == "tsv" { return .table }
        if SourceText.codeExtensions.contains(ext) || file.kind == .text { return .code }
        return .other
    }

    private enum Kind { case table, code, document, page, other }

    var body: some View {
        Group {
            if kind == .other || file.sampleLook != nil || (tried && text == nil) {
                FilePage(file: file, load: load, fetch: fetch, active: active, bare: true, ready: ready)
            } else if let text {
                switch kind {
                case .table: SortableTable(table: SourceText.csv(text, tab: file.ext.lowercased() == "tsv"))
                case .document: DocumentPage(text: text)
                case .page:
                    ChatPageView(html: ChatPageView.page(text, svg: file.ext == "SVG"), runs: file.ext != "SVG")
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                case .code, .other: CodePage(text: text, language: file.ext.lowercased())
                }
            } else {
                ProgressView().tint(Palette.gold).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: "\(file.id)|\(active)") {
            guard active, kind != .other, file.sampleLook == nil, text == nil else { return }
            do {
                let data: Data
                if let known = file.local ?? FileCache.shared.data(file.id) {
                    data = known
                } else {
                    data = try await load(file)
                }
                // Only small text is drawn here; a big file goes to the system preview instead.
                if data.count < 2_000_000, let decoded = String(data: data, encoding: .utf8) {
                    text = decoded
                    if let url = FileCache.temporaryURL(for: file, data: data) { ready(url) }
                }
            } catch {}
            tried = true
        }
    }
}

/// A document drawn as Kairos draws a reply, on a card; the page's own words on the other side.
private struct DocumentPage: View {
    let text: String
    @State private var source = false

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            Button { withAnimation(Motion.snappy) { source.toggle() } } label: { ViewerChip(text: source ? "Document" : "Source") }
                .buttonStyle(PressStyle())
            if source {
                CodePage(text: text, language: "md")
            } else {
                ScrollView {
                    MarkdownText(text: text, streaming: false)
                        .padding(18)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .kCard(radius: 12)
            }
        }
    }
}

nonisolated enum SourceText {
    static let codeExtensions: Set<String> = [
        "swift", "py", "js", "ts", "tsx", "jsx", "json", "html", "css", "md", "sh", "rb", "go", "rs", "java", "kt", "c",
        "h", "cpp", "m", "sql", "yaml", "yml", "toml", "xml", "txt", "log",
    ]

    /// A small CSV reader: quoted fields, doubled quotes, commas (or tabs) inside quotes.
    static func csv(_ text: String, tab: Bool = false) -> [[String]] {
        let separator: Character = tab ? "\t" : ","
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var chars = Array(text).makeIterator()
        var pending: Character? = nil
        while true {
            let c: Character
            if let held = pending {
                c = held
                pending = nil
            } else if let next = chars.next() {
                c = next
            } else {
                break
            }
            if quoted {
                if c == "\"" {
                    if let next = chars.next() {
                        if next == "\"" { field.append("\"") } else { quoted = false; pending = next }
                    } else {
                        quoted = false
                    }
                } else {
                    field.append(c)
                }
            } else if c == "\"" {
                quoted = true
            } else if c == separator {
                row.append(field)
                field = ""
            } else if c == "\n" || c == "\r\n" {
                row.append(field)
                rows.append(row)
                row = []
                field = ""
            } else if c != "\r" {
                field.append(c)
            }
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }
        return rows
    }
}

/// The code viewer: a chip for the language, Wrap lines, then numbered lines with syntax colours.
private struct CodePage: View {
    let text: String
    let language: String
    @State private var wrap = false

    var body: some View {
        let lines = text.components(separatedBy: "\n")
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(language.isEmpty ? "text" : language)
                    .font(KFont.ui(13, .medium, relativeTo: .footnote))
                    .foregroundStyle(Palette.ink)
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(Palette.ink.opacity(0.08), in: Capsule())
                Spacer()
                Button(wrap ? "Don't wrap" : "Wrap lines") { wrap.toggle() }
                    .font(KFont.ui(13, .medium, relativeTo: .footnote))
                    .foregroundStyle(Palette.goldText)
                    .frame(minHeight: 44)
            }
            ScrollView(wrap ? .vertical : [.horizontal, .vertical]) {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { number, line in
                        HStack(alignment: .top, spacing: 10) {
                            Text("\(number + 1)")
                                .frame(width: 34, alignment: .trailing)
                                .foregroundStyle(Palette.inkFaint.opacity(0.7))
                            Text(ReplyCache.colored(line, language: language))
                                .fixedSize(horizontal: !wrap, vertical: true)
                                .textSelection(.enabled)
                        }
                        .font(.system(size: 13, design: .monospaced))
                    }
                }
                .padding(12)
            }
            .kCard(radius: 12)
        }
    }
}

// MARK: - All files

/// All files: chips All / Made here / You added; a two-column grid of cards (a small preview, the name, the kind),
/// the open file ringed in gold.
private struct FileGrid: View {
    let files: [ChatFile]
    let current: Int
    let load: (ChatFile) async throws -> Data
    var fetch: ((ChatFile) async throws -> URL)? = nil
    let thumbChat: String?
    let pick: (Int) -> Void

    enum Filter: String, CaseIterable, Identifiable { case all = "All", made = "Made here", added = "You added"; var id: String { rawValue } }
    @State private var filter: Filter = .all
    @State private var selecting = false
    @State private var picked: Set<Int> = []
    /// "Getting 2 of 6": reading the files from the desktop before they go out.
    @State private var getting: (now: Int, of: Int)?
    @State private var note: String?
    @State private var sharing: SharedFiles?
    @State private var saving: [URL] = []

    private struct SharedFiles: Identifiable { let id = UUID(); let urls: [URL] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(spacing: 4) {
                    Text("All files")
                        .font(KFont.ui(20, .semibold, relativeTo: .title3))
                        .foregroundStyle(Palette.ink)
                    Text(total)
                        .font(KFont.ui(13, relativeTo: .footnote))
                        .foregroundStyle(Palette.inkFaint)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 26)
                HStack(spacing: 8) {
                    ForEach(Filter.allCases) { item in
                        Button("\(item.rawValue) \(files.filter { fits($0, item) }.count)") { filter = item; picked = [] }
                            .font(KFont.ui(14, item == filter ? .semibold : .medium, relativeTo: .footnote))
                            .foregroundStyle(item == filter ? ChatsAccent.ink : Palette.ink)
                            .padding(.horizontal, 14)
                            .frame(height: 34)
                            .background(item == filter ? AnyShapeStyle(ChatsAccent.fill) : AnyShapeStyle(Palette.ink.opacity(0.08)), in: Capsule())
                            .frame(minHeight: 44)
                    }
                }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    ForEach(shown, id: \.offset) { offset, file in
                        Button {
                            if selecting {
                                Haptics.select()
                                if picked.remove(offset) == nil { picked.insert(offset) }
                            } else {
                                pick(offset)
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                FileArt(file: file, load: load, thumbChat: thumbChat)
                                    .frame(height: 110)
                                    .frame(maxWidth: .infinity)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                Text(file.name).font(KFont.ui(14, .medium)).foregroundStyle(Palette.ink).lineLimit(1)
                                Text(FileTypeTile.line(file)).font(KFont.ui(12, relativeTo: .caption)).foregroundStyle(Palette.inkFaint)
                            }
                            .padding(8)
                            .kCard(radius: 14)
                            .overlay {
                                if selecting ? picked.contains(offset) : offset == current {
                                    RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.gold, lineWidth: 2)
                                }
                            }
                            .overlay(alignment: .topTrailing) {
                                if selecting {
                                    Image(systemName: picked.contains(offset) ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 22, weight: .medium))
                                        .foregroundStyle(picked.contains(offset) ? AnyShapeStyle(Palette.gold) : AnyShapeStyle(Color.white))
                                        .background(Color.black.opacity(0.35), in: Circle())
                                        .padding(14)
                                }
                            }
                        }
                        .buttonStyle(PressStyle(scale: 0.97))
                        .accessibilityAddTraits(selecting && picked.contains(offset) ? .isSelected : [])
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 24)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { bar }
        .kDrawer([.large])
        .sheet(item: $sharing) { FilesShareSheet(urls: $0.urls).presentationDetents([.medium, .large]) }
        .fileMover(isPresented: Binding(get: { !saving.isEmpty }, set: { if !$0 { saving = [] } }), files: saving) { _ in saving = [] }
    }

    private var total: String {
        let size = files.compactMap(\.size).reduce(0, +)
        let count = files.count == 1 ? "1 file" : "\(files.count) files"
        return size > 0 ? count + " · " + ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file) : count
    }

    /// The files that go out: the picked ones while selecting, else everything the chip shows.
    private var going: [ChatFile] { shown.filter { !selecting || picked.contains($0.offset) }.map(\.element) }

    private var bar: some View {
        VStack(spacing: 8) {
            if let note {
                Text(note)
                    .font(KFont.ui(13.5, .medium, relativeTo: .footnote))
                    .foregroundStyle(Palette.ink)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 34)
                    .kGlass(Capsule())
                    .transition(.opacity)
            }
            HStack(spacing: 8) {
                circle(selecting ? "xmark" : "checkmark", label: selecting ? "Stop selecting" : "Select") {
                    withAnimation(Motion.snappy) { selecting.toggle(); picked = [] }
                }
                circle("square.and.arrow.down", label: selecting ? "Save \(going.count) to Files" : "Save all to Files") { send { saving = $0 } }
                    .disabled(going.isEmpty || getting != nil)
                Button { send { sharing = SharedFiles(urls: $0) } } label: {
                    HStack(spacing: 8) {
                        if getting != nil { ProgressView().tint(Palette.ink) }
                        Text(getting.map { "Getting \($0.now) of \($0.of)" } ?? (selecting ? (picked.isEmpty ? "Choose files" : "Share \(picked.count)") : "Share all \(going.count)"))
                            .monospacedDigit()
                    }
                    .font(KFont.ui(16, .semibold))
                    .foregroundStyle(Palette.ink)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Palette.ink.opacity(0.1), in: Capsule())
                }
                .disabled(going.isEmpty || getting != nil)
            }
            .buttonStyle(PressStyle(scale: 0.95))
            .padding(6)
            .kGlass(Capsule())
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .animation(Motion.snappy, value: note)
    }

    private func circle(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Palette.ink)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 44, height: 44)
                .background(Palette.ink.opacity(0.08), in: Circle())
        }
        .accessibilityLabel(label)
    }

    private func send(_ out: @escaping ([URL]) -> Void) {
        let files = going
        guard !files.isEmpty, getting == nil else { return }
        Haptics.tap()
        note = nil
        getting = (1, files.count)
        Task {
            let made = await FilesOut.collect(files, load: load, fetch: fetch) { getting = ($0, files.count) }
            getting = nil
            note = FilesOut.missedLine(made.missed, of: files.count)
            if !made.urls.isEmpty { out(made.urls) }
        }
    }

    private func fits(_ file: ChatFile, _ filter: Filter) -> Bool {
        let made = file.id.hasPrefix("/generated-files/") || file.id.hasPrefix("/generated-images/")
        switch filter {
        case .all: return true
        case .made: return made
        case .added: return !made
        }
    }

    private var shown: [(offset: Int, element: ChatFile)] {
        Array(files.enumerated()).filter { fits($0.element, filter) }
    }
}
