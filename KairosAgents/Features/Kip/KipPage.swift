import SwiftUI

// Kip's page as the round table (Designs/Kip - Round Table/Kip tab/spec.md, iPhone). It is his chat's screen (BotChatView.swift) with
// another header and, between header and prompt bar, the section that is chosen. The conversation, the prompt bar, files, calls and
// approvals are the chat's own. The five sections show only after a press on "Kip".

/// Back · "Kip" with the section's name · the usage ring and •••.
struct KipHeader: View {
    let bot: Bot
    let section: String
    /// Kip himself is not in sight on this section, so his face stands beside his name.
    let showsFace: Bool
    let usage: Double?
    let popups: ChatPopups
    /// Where the small face is: his settings open from it.
    let face: (CGRect) -> Void
    let back: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            GlassIconButton(symbol: "chevron.left", label: "Back to Home", action: back)
            Spacer(minLength: 0)
            Button {
                Haptics.thud()
                popups.open = .sections
            } label: {
                HStack(spacing: 6) {
                    if showsFace { BotFace(bot: bot, size: 22).accessibilityHidden(true).onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }, action: face) }
                    Text(bot.name)
                        .font(KFont.ui(16, .semibold, relativeTo: .subheadline))
                        .foregroundStyle(Palette.ink)
                    Text(section)
                        .font(KFont.ui(12.5, relativeTo: .caption))
                        .foregroundStyle(Palette.inkDim)
                }
                .lineLimit(1)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .kGlass(Capsule(), interactive: true)
                .contentShape(Capsule())
            }
            .buttonStyle(PressStyle(scale: 0.96))
            .chatPopupSource(.name)
            .accessibilityLabel("\(bot.name), \(section)")
            .accessibilityHint("Shows the sections")
            Spacer(minLength: 0)
            Button {
                Haptics.thud()
                popups.open = .more
            } label: {
                HStack(spacing: 8) {
                    if let usage { ChatUsageRing(percent: usage, size: 28, line: 2.5) }
                    Image(systemName: "ellipsis").font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.ink)
                }
                .padding(.horizontal, usage == nil ? 0 : 9)
                .frame(minWidth: 44, minHeight: 44)
                .kGlass(Capsule(), interactive: true)
                .contentShape(Capsule())
            }
            .buttonStyle(PressStyle(scale: 0.96))
            .chatPopupSource(.header)
            .accessibilityLabel(usage.map { "More. \(Int($0.rounded())) percent of the plan used" } ?? "More")
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .kClearOfWindowControls()
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 8)
    }
}

/// What the "Kip" capsule grows into: the five sections, the current one filled.
struct KipSectionList: View {
    let current: KipSection
    let choose: (KipSection) -> Void

    var body: some View {
        VStack(spacing: 2) {
            ForEach(KipSection.allCases) { section in
                Button { Haptics.select(); choose(section) } label: {
                    Text(section.rawValue)
                        .font(KFont.ui(16.5, .medium))
                        .foregroundStyle(section == current ? Palette.ground : Palette.ink)
                        .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                        .padding(.horizontal, 20)
                        .background { if section == current { Capsule().fill(Palette.ink) } }
                        .contentShape(Capsule())
                }
                .buttonStyle(PressStyle(scale: 0.98))
                .accessibilityAddTraits(section == current ? .isSelected : [])
            }
        }
        .padding(7)
    }
}

/// The line and the words under or beside the table.
struct KipWordsView: View {
    let words: KipSaying
    var beside = false
    /// Smaller over an open sheet.
    var small = false

    var body: some View {
        VStack(alignment: beside ? .leading : .center, spacing: 3) {
            Text(words.line)
                .font(KFont.ui(14, relativeTo: .footnote))
                .foregroundStyle(words.amber ? Palette.needsText : Palette.inkDim)
                .contentTransition(.numericText())
            if !words.words.isEmpty {
                Text(words.words)
                    .font(KFont.display(beside || small ? 22 : 28, relativeTo: .title2))
                    .foregroundStyle(Palette.ink)
                    .multilineTextAlignment(beside ? .leading : .center)
                    .fixedSize(horizontal: false, vertical: true)
                    .id(words.words)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: beside ? .leading : .center)
        .animation(Motion.gentle, value: words.words)
        .accessibilityElement(children: .combine)
    }
}

/// A line of a list: its name, a note under it and one word or button at its right. Names wrap; nothing is cut.
struct KipLineView: View {
    let title: String
    var note = ""
    var tail = ""
    /// The word at the right does something: it is underlined, and the whole line presses it.
    var acts = false
    var press: (() -> Void)?

    var body: some View {
        if let press {
            Button { Haptics.tap(); press() } label: { inside }
                .buttonStyle(PressStyle(scale: 0.99))
        } else {
            inside.accessibilityElement(children: .combine)
        }
    }

    private var inside: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(KFont.ui(16, .medium)).foregroundStyle(Palette.ink)
                if !note.isEmpty { Text(note).font(KFont.ui(13.5, relativeTo: .footnote)).foregroundStyle(Palette.inkDim) }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            if !tail.isEmpty {
                Text(tail)
                    .font(KFont.ui(13.5, acts ? .semibold : .regular, relativeTo: .footnote))
                    .underline(acts)
                    .foregroundStyle(acts ? Palette.ink : Palette.inkDim)
                    .multilineTextAlignment(.trailing)
            }
        }
        .padding(.vertical, 11)
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }
}

/// Lines with a hair between them.
struct KipLines<Row: Identifiable, Content: View>: View {
    let rows: [Row]
    @ViewBuilder let content: (Row) -> Content

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 { Palette.line.frame(height: 1) }
                content(row)
            }
        }
    }
}

/// Overview: Kip and the table, what is going on, and what needs the person.
struct KipOverview: View {
    let bot: Bot
    let words: KipSaying
    let lit: String?
    let model: KipPageModel
    /// Something is open below: Kip gets smaller and stays above it.
    let small: Bool
    let face: (CGRect) -> Void
    let seat: (KipSeat) -> Void
    let open: (KipPageModel.Line) -> Void

    /// The person's own tabs a phone has, in the drawing's order from the right, and the bot that worked last.
    static func seats(bot: Bot?) -> [KipSeat] {
        var seats = [KipSeat(id: "files", label: "Files", symbol: "folder"), KipSeat(id: "calendar", label: "Calendar", symbol: "calendar"),
                     KipSeat(id: "tasks", label: "Tasks", symbol: "list.bullet"), KipSeat(id: "mail", label: "Mail", symbol: "envelope"),
                     KipSeat(id: "vault", label: "Vault", symbol: "books.vertical"), KipSeat(id: "browser", label: "Browser", symbol: "globe")]
        if let bot { seats.insert(KipSeat(id: "bot:" + bot.id, label: bot.name, symbol: "face.smiling", isBot: true), at: 0) }
        return seats
    }

    /// The first bot that works, else the first one there is.
    private var guest: Bot? {
        let bots = ChatStore.shared.bots.filter { !$0.isKip && $0.members.isEmpty }
        return bots.first { $0.status == .working } ?? bots.first
    }

    var body: some View {
        GeometryReader { geometry in
            let room = geometry.size
            // The table is 78 percent of its picture, so the picture may be a little wider than the screen.
            let wide = small ? min(room.width * 0.5, 200, room.height * 0.29) : min(room.width * 1.02, 430, max(220, (room.height - 150) / KipScene.ratio))
            ScrollView {
                VStack(spacing: small ? 4 : 2) {
                    KipTable(bot: bot, mood: words.mood, seats: small ? [] : Self.seats(bot: guest), lit: small ? nil : lit, amber: words.amber, face: face, press: seat)
                        .frame(width: wide)
                    KipWordsView(words: words, small: small).padding(.horizontal, 16)
                    if !small {
                        list("Now", model.now, tail: "")
                        list("Needs you", model.needs, tail: "Open")
                    }
                }
                // Not wider because of the picture: the lists keep the same edge on both sides.
                .frame(width: room.width)
                .padding(.bottom, 16)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
        }
    }

    @ViewBuilder
    private func list(_ title: String, _ all: [KipPageModel.Line], tail: String) -> some View {
        if !all.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(KFont.ui(14, .semibold, relativeTo: .footnote)).foregroundStyle(Palette.ink)
                    .padding(.bottom, 2).accessibilityAddTraits(.isHeader)
                KipLines(rows: Array(all.prefix(KipPageModel.most))) { line in
                    KipLineView(title: line.title, note: line.note, tail: tail, acts: !tail.isEmpty) { open(line) }
                }
                if all.count > KipPageModel.most {
                    Text("\(all.count - KipPageModel.most) more").font(KFont.ui(13.5, relativeTo: .footnote)).foregroundStyle(Palette.inkDim).padding(.top, 6)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 20)
        }
    }
}

/// How far a sheet is up.
enum KipSheetSize: Equatable { case half, whole }

/// What Kip or the person opened, over the page and under the prompt bar: solid, 38 pt top corners, a grabber. Half open, Kip stays above
/// it; pulled up it takes the page; pulled down it closes.
struct KipSheet<Content: View>: View {
    @Binding var size: KipSheetSize
    /// How much of the page Kip keeps while it is half open.
    let above: CGFloat
    let close: () -> Void
    @ViewBuilder let content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var drag: CGFloat = 0

    var body: some View {
        let top = max(0, (size == .half ? above : 0) + drag)
        VStack(spacing: 0) {
            Capsule().fill(Palette.inkFaint.opacity(0.7))
                .frame(width: 38, height: 4)
                .frame(maxWidth: .infinity, minHeight: 34)
                .contentShape(Rectangle())
                .gesture(pull)
                .accessibilityElement()
                .accessibilityLabel(size == .half ? "Open sheet, half" : "Open sheet, whole")
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: set(.whole)
                    case .decrement: size == .whole ? set(.half) : close()
                    @unknown default: break
                    }
                }
                .accessibilityAction(named: "Close", close)
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 38, topTrailingRadius: 38, style: .continuous))
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 38, topTrailingRadius: 38, style: .continuous)
                .fill(Palette.surfaceSolid)
                // It goes on under the prompt bar.
                .ignoresSafeArea(edges: .bottom)
        }
        .padding(.top, top)
        .accessibilityAction(.escape, close)
        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
    }

    private var pull: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .updating($drag) { value, drag, _ in drag = value.translation.height }
            .onEnded { value in
                let way = value.predictedEndTranslation.height
                if way < -80 { set(.whole) } else if way > 80 { size == .whole && way < 420 ? set(.half) : close() }
            }
    }

    private func set(_ next: KipSheetSize) { withAnimation(reduceMotion ? Motion.gentle : Motion.sheet) { size = next } }
}
