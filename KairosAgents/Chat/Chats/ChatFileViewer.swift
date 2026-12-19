import SwiftUI
import UIKit

/// Opening files (spec section 3, "Opening files"): a file opens full screen over the chat, in one frame for every kind.
/// - Header like the chat's: the back circle, the file's name in the centre capsule, Share and ••• on the right.
/// - One faint line under it: the kind and its size.
/// - At the bottom, a glass bar: Copy and Save to Files as small circles, then a wide "Ask about this", which puts the
///   file in the reply box and goes back to the chat.
/// - Several files: swipe between them; the bar becomes a strip of thumbnails (the open one ringed in gold) and
///   "2 of 5", which opens the grid of all of them (All / Made here / You added).
/// Kinds: a CSV is a sortable table (tap a header to sort; the sorted column has a gold ↑); code and plain text are
/// numbered lines with colours and a Wrap lines button; everything else uses today's page (pictures to pinch, the
/// system preview for PDFs and documents).
/// Not built from the boards: the table's Filter and Chart chips, the PDF "Page 1 of 2" chip, the website viewer,
/// the photo's dark glass, and Select / Save all / Share all in the grid.
struct ChatFileViewer: View {
    let files: [ChatFile]
    @State var index: Int
    let load: (ChatFile) async throws -> Data
    var thumbChat: String? = nil
    var fetch: ((ChatFile) async throws -> URL)? = nil
    let close: () -> Void
    /// Ask about this: the screen puts the file into the reply box.
    let ask: (ChatFile) -> Void

    @State private var shareURL: URL?
    @State private var copied = false
    @State private var showGrid = false
    @State private var saving: URL?

    private var current: ChatFile { files[min(max(0, index), files.count - 1)] }

    var body: some View {
        if files.isEmpty {
            Color.clear.onAppear(perform: close)
        } else {
            VStack(spacing: 6) {
                header
                Text(FileTypeTile.line(current))
                    .font(KFont.ui(13, relativeTo: .footnote))
                    .foregroundStyle(Palette.inkFaint)
                TabView(selection: $index) {
                    ForEach(Array(files.enumerated()), id: \.offset) { offset, file in
                        KindPage(file: file, load: load, fetch: fetch, active: abs(offset - index) <= 1) { url in
                            if offset == index { shareURL = url }
                        }
                        .padding(.horizontal, files.count > 1 ? 22 : 16)
                        .tag(offset)
                        .accessibilityLabel(file.name)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                bar
            }
            .background(Palette.ground.ignoresSafeArea())
            .animation(Motion.snappy, value: index)
            .onChange(of: index) { shareURL = nil }
            .sheet(isPresented: $showGrid) {
                FileGrid(files: files, current: index, load: load, thumbChat: thumbChat) { picked in
                    index = picked
                    showGrid = false
                }
            }
            .fileMover(isPresented: Binding(get: { saving != nil }, set: { if !$0 { saving = nil } }), file: saving) { _ in
                saving = nil
            }
        }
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
            if files.count > 1 {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(Array(files.enumerated()), id: \.offset) { offset, file in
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
                Button { showGrid = true } label: {
                    Text("\(index + 1) of \(files.count)")
                        .font(KFont.ui(14, .semibold, relativeTo: .footnote))
                        .foregroundStyle(Palette.ink)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .padding(.horizontal, 12)
                        .frame(height: 44)
                }
                .accessibilityLabel("File \(index + 1) of \(files.count). Show all files")
            } else {
                circle(copied ? "checkmark" : "doc.on.doc", label: current.kind == .image ? "Copy image" : "Copy", action: copy)
                circle("square.and.arrow.down", label: "Save to Files", action: save)
                    .disabled(shareURL == nil)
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
        if ext == "csv" || ext == "tsv" { return .table }
        if SourceText.codeExtensions.contains(ext) || file.kind == .text { return .code }
        return .other
    }

    private enum Kind { case table, code, other }

    var body: some View {
        Group {
            if kind == .other || file.sampleLook != nil || (tried && text == nil) {
                FilePage(file: file, load: load, fetch: fetch, active: active, ready: ready)
            } else if let text {
                if kind == .table {
                    SortableTable(rows: SourceText.csv(text, tab: file.ext.lowercased() == "tsv"))
                } else {
                    CodePage(text: text, language: file.ext.lowercased())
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

/// The table viewer: a full table with row numbers; tap a header to sort by it (a gold ↑ or ↓ marks it).
private struct SortableTable: View {
    let rows: [[String]]
    @State private var sortColumn: Int?
    @State private var ascending = true

    var body: some View {
        let header = rows.first ?? []
        let items = sorted(Array(rows.dropFirst()))
        VStack(alignment: .leading, spacing: 8) {
            if let sortColumn, sortColumn < header.count {
                Text("Sorted by \(header[sortColumn])")
                    .font(KFont.ui(13, .medium, relativeTo: .footnote))
                    .foregroundStyle(Palette.ink)
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(Palette.ink.opacity(0.08), in: Capsule())
            }
            ScrollView([.horizontal, .vertical]) {
                Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                    GridRow {
                        Text("").frame(width: 36)
                        ForEach(Array(header.enumerated()), id: \.offset) { column, name in
                            Button {
                                if sortColumn == column { ascending.toggle() } else { sortColumn = column; ascending = true }
                                Haptics.select()
                            } label: {
                                HStack(spacing: 4) {
                                    Text(name).font(KFont.ui(13.5, .semibold, relativeTo: .footnote)).foregroundStyle(Palette.inkDim)
                                    if sortColumn == column {
                                        Image(systemName: ascending ? "arrow.up" : "arrow.down")
                                            .font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.goldText)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .frame(minHeight: 40)
                            }
                            .accessibilityLabel("Sort by \(name)")
                        }
                    }
                    ForEach(Array(items.enumerated()), id: \.offset) { number, row in
                        Divider().gridCellUnsizedAxes(.horizontal)
                        GridRow {
                            Text("\(number + 1)")
                                .font(KFont.ui(12, relativeTo: .caption2)).foregroundStyle(Palette.inkFaint).monospacedDigit()
                                .frame(width: 36)
                            ForEach(0..<header.count, id: \.self) { column in
                                let value = column < row.count ? row[column] : ""
                                Text(value)
                                    .font(KFont.ui(14.5, relativeTo: .subheadline))
                                    .foregroundStyle(Palette.ink)
                                    .monospacedDigit()
                                    .lineLimit(1)
                                    .padding(.horizontal, 12)
                                    .frame(minHeight: 38)
                                    .gridColumnAlignment(TableCard.isNumber(value) ? .trailing : .leading)
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            .kCard(radius: 12)
        }
    }

    private func sorted(_ items: [[String]]) -> [[String]] {
        guard let column = sortColumn else { return items }
        return items.sorted { a, b in
            let x = column < a.count ? a[column] : "", y = column < b.count ? b[column] : ""
            let order: Bool
            if let dx = Double(x.replacingOccurrences(of: ",", with: "")), let dy = Double(y.replacingOccurrences(of: ",", with: "")) {
                order = dx < dy
            } else {
                order = x.localizedStandardCompare(y) == .orderedAscending
            }
            return ascending ? order : !order
        }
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
    let thumbChat: String?
    let pick: (Int) -> Void

    enum Filter: String, CaseIterable, Identifiable { case all = "All", made = "Made here", added = "You added"; var id: String { rawValue } }
    @State private var filter: Filter = .all

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("All files")
                    .font(KFont.ui(20, .semibold, relativeTo: .title3))
                    .foregroundStyle(Palette.ink)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 26)
                HStack(spacing: 8) {
                    ForEach(Filter.allCases) { item in
                        Button(item.rawValue) { filter = item }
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
                        Button { pick(offset) } label: {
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
                            .overlay { if offset == current { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.gold, lineWidth: 2) } }
                        }
                        .buttonStyle(PressStyle(scale: 0.97))
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 24)
        }
        .kDrawer([.large])
    }

    private var shown: [(offset: Int, element: ChatFile)] {
        Array(files.enumerated()).filter { _, file in
            let made = file.id.hasPrefix("/generated-files/") || file.id.hasPrefix("/generated-images/")
            switch filter {
            case .all: return true
            case .made: return made
            case .added: return !made
            }
        }
    }
}
