import SwiftUI

/// Everything made on the paired desktop in one grid: designs, videos, slides and files, the most recently changed
/// first, with a search box and one filter per kind. Each card carries its kind as a badge and opens the real
/// thing: a design in the design viewer, a video in the editor, a file full screen. Nothing here is a sample: not
/// paired, the screen says so in one sentence.
struct MakeGalleryScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(MakeToast.self) private var toast
    @State private var query = ""
    @State private var filter: MadeKind?
    @State private var liveFile: MakeHomeFileViewing?
    @State private var creating = false
    @State private var starting = false
    @State private var openID: String?
    @State private var notice: String?
    private let live = MakeHomeLive.shared

    private var paired: Bool { MakeHomeLive.paired }

    private var all: [MakeItem] { paired && live.showing ? live.recent : [] }

    /// The kinds that have something, in shelf order, for the filter chips.
    private var kinds: [MadeKind] {
        let present = Set(all.map(\.kind))
        return [MadeKind.design, .video, .deck, .document, .sheet, .image].filter { present.contains($0) }
    }

    private var shown: [MakeItem] {
        let words = query.trimmingCharacters(in: .whitespaces)
        return all.filter { item in
            (filter == nil || item.kind == filter)
                && (words.isEmpty || item.title.localizedCaseInsensitiveContains(words)
                    || Self.badge(item).localizedCaseInsensitiveContains(words))
        }
    }

    private var subtitle: String? {
        guard paired, live.showing, live.load == .loaded else { return nil }
        return all.count == 1 ? "1 made" : "\(all.count) made"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if paired {
                    searchField
                    if kinds.count > 1 { filterChips }
                    if MakeDesignLive.shared.creating {
                        MakeHomeLine(text: "Making a blank design on your desktop.")
                    }
                    if let notice {
                        MakeHomeLine(text: notice, action: "OK") { self.notice = nil }
                    }
                    lines
                    results
                } else {
                    MakeViewerEmpty(symbol: "desktopcomputer", title: "Not connected to a desktop",
                                    detail: "Pair this app with Kairos on your desktop to see what you made.")
                        .padding(.top, 90)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 30)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .refreshable { if paired { await live.loadLive() } }
        .safeAreaInset(edge: .top, spacing: 0) {
            MakeHeader(title: "All makes", subtitle: subtitle, back: { dismiss() }) {
                if paired {
                    GlassIconButton(symbol: "plus", label: "New design") { creating = true }
                    MakeTrashLink()
                }
            }
        }
        .kScreen()
        .fullScreenCover(item: $liveFile) { start in
            MakeFileCover(files: start.files, index: start.index)
        }
        .sheet(isPresented: $creating) {
            MakeCreateSheet(canDescribe: false, note: "To make slides, a web page or files, describe it on Make.") { choice in
                creating = false
                create(choice)
            }
        }
        .sheet(isPresented: $starting) { MakeDesignStartLive() }
        .navigationDestination(item: $openID) { id in DesignScreen(designID: id) }
        .task(id: MakeHomeLive.connectionKey) {
            live.followConnection()
            await live.loadLiveIfNeeded()
        }
    }

    // MARK: Search and filters

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Palette.inkFaint)
            TextField("Search everything you made", text: $query)
                .font(KFont.ui(16))
                .foregroundStyle(Palette.ink)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !query.isEmpty {
                Button { withAnimation(Motion.snappy) { query = "" } } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(Palette.inkFaint)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, 14)
        .frame(minHeight: 48)
        .kCard(radius: 16, raised: true)
    }

    private var filterChips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                chip("All", symbol: nil, kind: nil)
                ForEach(kinds) { kind in
                    chip(MakeHomeLive.shelfTitle(kind), symbol: kind.symbol, kind: kind)
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private func chip(_ title: String, symbol: String?, kind: MadeKind?) -> some View {
        Button {
            Haptics.select()
            withAnimation(Motion.snappy) { filter = kind }
        } label: {
            Chip(text: title, symbol: symbol, filled: filter == kind)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityAddTraits(filter == kind ? .isSelected : [])
    }

    // MARK: States

    @ViewBuilder
    private var lines: some View {
        if !live.showing || live.load == .idle || (live.load == .loading && all.isEmpty) {
            MakeHomeLine(text: "Reading what you made from your desktop.")
        } else if case .failed(let why) = live.load {
            MakeHomeLine(text: why, action: "Try again") { Task { await live.loadLive() } }
        }
        if let problem = live.videosProblem {
            MakeHomeLine(text: problem, action: "Try again") { Task { await live.loadLive() } }
        }
        if let problem = live.designsProblem {
            MakeHomeLine(text: problem, action: "Try again") { Task { await live.loadLive() } }
        }
    }

    @ViewBuilder
    private var results: some View {
        if !shown.isEmpty {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, item in
                    cell(item)
                        .buttonStyle(PressStyle(scale: 0.97))
                        .arrives(min(index, 8))
                }
            }
            if live.skipped > 0 {
                HintLine(text: live.skipped == 1 ? "1 item could not be read by this app." : "\(live.skipped) items could not be read by this app.")
            }
        } else if !all.isEmpty {
            VStack(spacing: 12) {
                MakeViewerEmpty(symbol: "magnifyingglass", title: "Nothing matches",
                                detail: "Try another word, or show everything again.")
                MakePillButton(title: "Show everything") {
                    withAnimation(Motion.snappy) {
                        query = ""
                        filter = nil
                    }
                }
            }
            .padding(.top, 50)
        } else if live.showing && live.load == .loaded {
            VStack(spacing: 14) {
                MakeViewerEmpty(symbol: "sparkles", title: "Nothing made yet",
                                detail: "Start a design here, or describe what you want on Make. What your assistant makes for you shows up here too.")
                MakePillButton(title: "New design", symbol: "plus", filled: true) { creating = true }
            }
            .padding(.top, 60)
        }
    }

    // MARK: Cards

    /// The kind as the badge says it. A file carries the desktop's own word for it when it gave one.
    static func badge(_ item: MakeItem) -> String {
        switch item.kind {
        case .design: "Design"
        case .video: "Video"
        case .deck: "Slides"
        default: item.detail.isEmpty ? "File" : item.detail
        }
    }

    @ViewBuilder
    private func cell(_ item: MakeItem) -> some View {
        switch live.opens[item.id] {
        case .some(.design(let id)):
            NavigationLink(value: MakeRoute.design(id)) { card(item, linked: true) }
        case .some(.video(let id)):
            NavigationLink(value: MakeRoute.editor(id)) { card(item, linked: true) }
        case .some(.finished(let video)):
            NavigationLink(value: MakeRoute.finished(video)) { card(item, linked: true) }
        case .some(.file):
            Button {
                Haptics.tap()
                liveFile = live.fileViewing(item)
            } label: { card(item, linked: true) }
        case .none:
            card(item, linked: false)
        }
    }

    private func card(_ item: MakeItem, linked: Bool) -> some View {
        let badge = Self.badge(item)
        var parts: [String] = []
        if !item.detail.isEmpty && item.detail != badge { parts.append(item.detail) }
        if !item.when.isEmpty { parts.append(item.when) }
        if !linked { parts.append("Open it on your desktop") }
        return VStack(alignment: .leading, spacing: 6) {
            MakeThumbArt(item: item)
                .frame(maxWidth: .infinity)
                .frame(height: 112)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(alignment: .topLeading) {
                    HStack(spacing: 4) {
                        Image(systemName: item.kind.symbol).font(.system(size: 10, weight: .semibold))
                        Text(badge).font(KFont.ui(11.5, .semibold, relativeTo: .caption2)).lineLimit(1)
                    }
                    .foregroundStyle(Palette.cream)
                    .padding(.horizontal, 7)
                    .frame(height: 22)
                    .background(Color.black.opacity(0.55), in: Capsule())
                    .padding(7)
                }
                // Labels on a small picture: they grow with the text size only as far as the picture has room.
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
            Text(item.title)
                .font(KFont.ui(15, .medium, relativeTo: .subheadline))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
            Text(parts.isEmpty ? badge : parts.joined(separator: " · "))
                .font(KFont.ui(12.5, relativeTo: .caption))
                .foregroundStyle(Palette.inkFaint)
                .lineLimit(1)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .kCard(radius: 22)
        .opacity(linked ? 1 : 0.7)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.title), \(badge)\(item.when.isEmpty ? "" : ", \(item.when)")")
    }

    // MARK: New

    private func create(_ choice: MakeCreateChoice) {
        switch choice {
        case .blankDesign:
            notice = nil
            Task {
                // The New sheet closes first, so the design can open over this screen.
                try? await Task.sleep(for: .seconds(0.45))
                let made = await MakeDesignLive.shared.make()
                switch made.outcome {
                case .saved:
                    Haptics.success()
                    if let id = made.id { openID = id }
                    await live.loadLive()
                case .busy:
                    toast.say("A design is already being made.")
                case .failed(let words), .unconfirmed(let words):
                    notice = words
                }
            }
        case .designWithModel:
            Task {
                try? await Task.sleep(for: .seconds(0.45))
                starting = true
            }
        case .describe:
            break
        }
    }
}
