import Charts
import PDFKit
import SwiftUI
import UIKit

// The viewer's pieces for one kind of file (spec section 3, "Opening files"): the table's Sorted, Filter and Chart chips,
// the PDF's pages with "Page 1 of 2", and sending several files out at once.

// MARK: - Table

/// What the table shows: the rows a filter leaves, in the order a column gives. Plain values, so it can be checked.
nonisolated enum TableLook {
    struct Row: Hashable, Identifiable, Sendable {
        /// Its place in the file, from 1.
        let id: Int
        let cells: [String]
        func cell(_ column: Int) -> String { column < cells.count ? cells[column] : "" }
    }

    static func rows(_ table: [[String]]) -> [Row] {
        table.dropFirst().enumerated().filter { $0.element.contains { !$0.isEmpty } }.map { Row(id: $0.offset + 1, cells: $0.element) }
    }

    /// "$1,200", "4.7", "−3%" as numbers. nil for words.
    static func number(_ text: String) -> Double? {
        let plain = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "−", with: "-")
        let down = plain.hasPrefix("-") || (plain.hasPrefix("(") && plain.hasSuffix(")"))
        let digits = plain.trimmingCharacters(in: CharacterSet(charactersIn: "$€£¥%+-() "))
        guard let first = digits.first, first.isNumber || first == ".", let value = Double(digits) else { return nil }
        return down ? -value : value
    }

    static func shown(_ rows: [Row], filter: String, sortedBy column: Int?, ascending: Bool) -> [Row] {
        let wanted = filter.trimmingCharacters(in: .whitespaces)
        let left = wanted.isEmpty ? rows : rows.filter { row in row.cells.contains { $0.localizedCaseInsensitiveContains(wanted) } }
        guard let column else { return left }
        let keyed = left.map { (row: $0, number: number($0.cell(column)), words: $0.cell(column)) }
        return keyed.sorted { a, b in
            switch (a.number, b.number) {
            case (let x?, let y?): return x == y ? a.row.id < b.row.id : (x < y) == ascending
            // Words after numbers, empty cells last, whichever way it runs.
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil):
                if a.words.isEmpty != b.words.isEmpty { return b.words.isEmpty }
                let order = a.words.localizedStandardCompare(b.words)
                return order == .orderedSame ? a.row.id < b.row.id : (order == .orderedAscending) == ascending
            }
        }.map(\.row)
    }

    /// The columns a chart can draw: most of their cells are numbers. The first column names the bars.
    static func charted(_ rows: [Row], columns: Int) -> [Int] {
        guard columns > 1, !rows.isEmpty else { return [] }
        return (1..<columns).filter { column in rows.filter { number($0.cell(column)) != nil }.count * 2 > rows.count }
    }
}

/// The table viewer: chips for the sort, a filter and a chart, then the table with row numbers. Tap a header to sort by it
/// (a gold ↑ or ↓ marks it).
struct SortableTable: View {
    let table: [[String]]
    private static let step = 200
    @State private var sortColumn: Int?
    @State private var ascending = true
    @State private var filtering = false
    @State private var filter = ""
    @State private var charting = false
    @State private var chartColumn: Int?
    @State private var all: [TableLook.Row] = []
    @State private var shown: [TableLook.Row] = []
    @State private var limit = SortableTable.step
    @FocusState private var typing: Bool

    private var header: [String] { table.first ?? [] }
    private var chartable: [Int] { TableLook.charted(all, columns: header.count) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            chips
            if filtering { filterField }
            if charting, let column = chartColumn ?? chartable.first {
                chart(column)
            } else if shown.isEmpty, !all.isEmpty {
                Text("No rows match")
                    .font(KFont.ui(15, relativeTo: .subheadline))
                    .foregroundStyle(Palette.inkDim)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                grid
            }
        }
        .onAppear {
            guard all.isEmpty else { return }
            all = TableLook.rows(table)
            look()
        }
        .onChange(of: filter) { look() }
        .onChange(of: sortColumn) { look() }
        .onChange(of: ascending) { look() }
    }

    private func look() {
        limit = Self.step
        shown = TableLook.shown(all, filter: filter, sortedBy: sortColumn, ascending: ascending)
    }

    private var chips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                Menu {
                    ForEach(Array(header.enumerated()), id: \.offset) { column, name in
                        Button { sort(column) } label: {
                            if sortColumn == column { Label(name, systemImage: ascending ? "arrow.up" : "arrow.down") } else { Text(name) }
                        }
                    }
                    if sortColumn != nil { Button("As in the file") { sortColumn = nil } }
                } label: {
                    ViewerChip(text: sortColumn.flatMap { $0 < header.count ? "Sorted by \(header[$0])" : nil } ?? "Sort", on: sortColumn != nil)
                }
                Button {
                    withAnimation(Motion.snappy) { filtering.toggle() }
                    if filtering { typing = true } else { filter = "" }
                } label: {
                    ViewerChip(text: filter.isEmpty ? "Filter" : "\(shown.count) of \(all.count) rows", on: filtering)
                }
                .accessibilityLabel("Filter")
                .accessibilityValue(filter.isEmpty ? "Off" : "\(shown.count) of \(all.count) rows")
                if !chartable.isEmpty {
                    Button { withAnimation(Motion.snappy) { charting.toggle() } } label: { ViewerChip(text: "Chart", on: charting) }
                        .accessibilityAddTraits(charting ? .isSelected : [])
                }
            }
            .buttonStyle(PressStyle())
        }
        .scrollIndicators(.hidden)
    }

    private func sort(_ column: Int) {
        Haptics.select()
        if sortColumn == column { ascending.toggle() } else { sortColumn = column; ascending = true }
    }

    private var filterField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 14, weight: .medium)).foregroundStyle(Palette.inkFaint)
            TextField("Rows with these words", text: $filter)
                .font(KFont.ui(15.5))
                .foregroundStyle(Palette.ink)
                .focused($typing)
                .submitLabel(.done)
                .autocorrectionDisabled()
            if !filter.isEmpty {
                Button { filter = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 15)).foregroundStyle(Palette.inkFaint).frame(width: 36, height: 44)
                }
                .accessibilityLabel("Clear the filter")
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .frame(minHeight: 44)
        .background(Palette.ink.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .transition(.opacity)
    }

    private var grid: some View {
        ScrollView([.horizontal, .vertical]) {
            VStack(alignment: .leading, spacing: 0) {
                Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                    GridRow {
                        Text("").frame(width: 36)
                        ForEach(Array(header.enumerated()), id: \.offset) { column, name in
                            Button { sort(column) } label: {
                                HStack(spacing: 4) {
                                    Text(name).font(KFont.ui(13.5, .semibold, relativeTo: .footnote)).foregroundStyle(Palette.inkDim)
                                    if sortColumn == column {
                                        Image(systemName: ascending ? "arrow.up" : "arrow.down")
                                            .font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.goldText)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .frame(minHeight: 44)
                            }
                            .accessibilityLabel("Sort by \(name)")
                        }
                    }
                    // Only so many at once: a grid lays out every row it holds.
                    ForEach(Array(shown.prefix(limit).enumerated()), id: \.element.id) { number, row in
                        Divider().gridCellUnsizedAxes(.horizontal)
                        GridRow {
                            Text("\(number + 1)")
                                .font(KFont.ui(12, relativeTo: .caption2)).foregroundStyle(Palette.inkFaint).monospacedDigit()
                                .frame(width: 36)
                            ForEach(0..<header.count, id: \.self) { column in
                                let value = row.cell(column)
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
                if shown.count > limit {
                    Button("Show \(min(Self.step, shown.count - limit)) more of \(shown.count)") { limit += Self.step }
                        .font(KFont.ui(14, .medium, relativeTo: .footnote))
                        .foregroundStyle(Palette.goldText)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                }
            }
            .padding(.vertical, 4)
        }
        .kCard(radius: 12)
    }

    /// Bars for one column, in the table's order, named by the first column.
    private func chart(_ column: Int) -> some View {
        let bars = Array(shown.filter { TableLook.number($0.cell(column)) != nil }.prefix(40))
        return VStack(alignment: .leading, spacing: 8) {
            if chartable.count > 1 {
                Menu {
                    ForEach(chartable, id: \.self) { one in Button(header[one]) { chartColumn = one } }
                } label: {
                    HStack(spacing: 5) {
                        Text(header[column]).font(KFont.ui(14, .semibold, relativeTo: .footnote))
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(Palette.goldText)
                    .frame(minHeight: 44)
                }
                .accessibilityLabel("Column: \(header[column])")
            } else {
                Text(header[column]).font(KFont.ui(14, .semibold, relativeTo: .footnote)).foregroundStyle(Palette.inkDim).padding(.top, 10)
            }
            ScrollView {
                Chart(bars) { row in
                    BarMark(x: .value(header[column], TableLook.number(row.cell(column)) ?? 0), y: .value(header[0], "\(row.id)"), height: .fixed(16))
                        .foregroundStyle(Palette.gold)
                        .cornerRadius(4)
                        .annotation(position: .trailing) {
                            Text(row.cell(column)).font(KFont.ui(12, .medium, relativeTo: .caption)).foregroundStyle(Palette.inkDim)
                        }
                        .accessibilityLabel(row.cell(0))
                        .accessibilityValue(row.cell(column))
                }
                .chartYScale(domain: bars.map { "\($0.id)" })
                .chartYAxis {
                    AxisMarks(preset: .extended, position: .leading) { mark in
                        AxisValueLabel {
                            if let id = mark.as(String.self), let row = bars.first(where: { "\($0.id)" == id }) {
                                Text(row.cell(0)).font(KFont.ui(13, relativeTo: .footnote)).foregroundStyle(Palette.ink).lineLimit(1)
                            }
                        }
                    }
                }
                .chartXAxis(.hidden)
                .frame(height: CGFloat(bars.count) * 36 + 12)
                if shown.count > bars.count {
                    Text("The first \(bars.count) of \(shown.count) rows")
                        .font(KFont.ui(13, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint).frame(maxWidth: .infinity).padding(.vertical, 8)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .kCard(radius: 12)
    }
}

/// A chip over a file: gold when it is on.
struct ViewerChip: View {
    let text: String
    var on = false

    var body: some View {
        Text(text)
            .font(KFont.ui(14, .medium, relativeTo: .footnote))
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 13)
            .frame(minHeight: 34)
            .background(on ? Palette.gold.opacity(0.28) : Palette.ink.opacity(0.08), in: Capsule())
            .overlay(Capsule().strokeBorder(on ? Palette.gold : Palette.line, lineWidth: 1))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
    }
}

// MARK: - PDF

/// White pages one under the other on the look's ground, and a "Page 1 of 2" chip.
struct PDFPages: View {
    let document: PDFDocument
    @State private var page = 1

    /// nil for a file PDFKit cannot read, or one with a password (the system preview asks for it).
    static func open(_ url: URL) -> PDFDocument? {
        guard let document = PDFDocument(url: url), !document.isLocked, document.pageCount > 0 else { return nil }
        return document
    }

    static func chip(_ page: Int, of count: Int) -> String { "Page \(min(max(1, page), count)) of \(count)" }

    var body: some View {
        PDFPaper(document: document, page: $page)
            .overlay(alignment: .bottom) {
                Text(Self.chip(page, of: document.pageCount))
                    .font(KFont.ui(13.5, .medium, relativeTo: .footnote))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .padding(.horizontal, 13)
                    .frame(minHeight: 32)
                    .background(Color.black.opacity(0.55), in: Capsule())
                    .padding(.bottom, 14)
                    .allowsHitTesting(false)
            }
    }
}

private struct PDFPaper: UIViewRepresentable {
    let document: PDFDocument
    @Binding var page: Int

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.backgroundColor = .clear
        view.pageBreakMargins = UIEdgeInsets(top: 8, left: 0, bottom: 8, right: 0)
        view.document = document
        view.autoScales = true
        context.coordinator.watch(view) { page = $0 }
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        if view.document !== document {
            view.document = document
            view.autoScales = true
        }
    }

    static func dismantleUIView(_ view: PDFView, coordinator: Coordinator) { coordinator.stop() }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        private var token: NSObjectProtocol?

        func watch(_ view: PDFView, changed: @escaping (Int) -> Void) {
            token = NotificationCenter.default.addObserver(forName: .PDFViewPageChanged, object: view, queue: .main) { [weak view] _ in
                MainActor.assumeIsolated {
                    guard let view, let document = view.document, let now = view.currentPage else { return }
                    changed(document.index(for: now) + 1)
                }
            }
        }

        func stop() {
            if let token { NotificationCenter.default.removeObserver(token) }
            token = nil
        }
    }
}

// MARK: - Several files out at once

/// Files copied into one folder under their own names, to share or to save. Two files of one name keep both.
nonisolated enum FilesOut {
    struct Made: Sendable {
        var urls: [URL] = []
        var missed = 0
    }

    static func names(_ wanted: [String]) -> [String] {
        var used: Set<String> = []
        return wanted.map { name in
            let clean = name.replacingOccurrences(of: "/", with: "-")
            let ext = (clean as NSString).pathExtension, stem = (clean as NSString).deletingPathExtension
            var out = clean.isEmpty ? "File" : clean
            var n = 2
            while !used.insert(out.lowercased()).inserted {
                out = ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)"
                n += 1
            }
            return out
        }
    }

    @MainActor
    static func collect(_ files: [ChatFile], load: (ChatFile) async throws -> Data, fetch: ((ChatFile) async throws -> URL)?,
                        step: (Int) -> Void) async -> Made {
        var made = Made()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("files-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (n, file) in files.enumerated() {
            guard !Task.isCancelled else { break }
            step(n + 1)
            let name = names(files.map(\.name))[n]
            let to = folder.appendingPathComponent(name)
            do {
                if let known = file.local ?? FileCache.shared.data(file.id) {
                    try known.write(to: to)
                } else if file.sampleLook != nil || file.missing {
                    made.missed += 1
                    continue
                } else if let here = FileCache.placed(file) {
                    try FileManager.default.copyItem(at: here, to: to)
                } else if let fetch {
                    try FileManager.default.copyItem(at: try await fetch(file), to: to)
                } else {
                    try await load(file).write(to: to)
                }
                made.urls.append(to)
            } catch {
                made.missed += 1
            }
        }
        return made
    }

    static func missedLine(_ missed: Int, of count: Int) -> String? {
        guard missed > 0 else { return nil }
        if missed == count { return count == 1 ? "That file could not be read." : "Those files could not be read." }
        return missed == 1 ? "1 file could not be read." : "\(missed) files could not be read."
    }
}

struct FilesShareSheet: UIViewControllerRepresentable {
    let urls: [URL]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: urls, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
