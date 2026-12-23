import SwiftUI
import UIKit

// Home's part of archiving: the swipe, the waiting row, the count at the foot, and picking several.

// MARK: - What a chat's row says

/// The bot that answers in a chat, whose face takes the model mark's place.
enum ChatRowBot {
    static func of(_ conversation: Conversation) -> Bot? {
        guard DeskFeatures.shared.has(.chatBot), let id = conversation.answererID else { return nil }
        return ChatStore.shared.bots.first { $0.id == id }
    }
}

/// The row's time, or Undo while the chat waits to be archived.
struct ChatRowTime: View {
    let conversation: Conversation

    var body: some View {
        if ChatArchive.shared.waiting(conversation.id) != nil {
            Button { Haptics.tap(); Task { await ChatArchive.shared.keep(conversation.id) } } label: {
                Text("Undo")
                    .font(KFont.ui(15, .semibold, relativeTo: .subheadline))
                    .foregroundStyle(Palette.goldText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .padding(.vertical, -12)
            .accessibilityLabel("Undo, do not archive")
        } else {
            Text(conversation.time)
        }
    }
}

/// The row's second line, or what it waits for before it is archived.
struct ChatRowLine: View {
    let conversation: Conversation

    var body: some View {
        switch ChatArchive.shared.waiting(conversation.id) {
        case .some("needs_you"): Text("Needs you first, then archives")
        case .some: Text("Archives when its reply ends")
        case nil: Text(conversation.preview.isEmpty ? " " : conversation.preview)
        }
    }
}

// MARK: - Swipe

/// A chat's row that slides left: a short swipe shows Archive and Delete, a full one archives. It never deletes by swipe.
struct ArchiveSwipeRow<Content: View>: View {
    let id: String
    /// The one row that is open.
    @Binding var open: String?
    let enabled: Bool
    let tap: () -> Void
    let archive: () -> Void
    let delete: () -> Void
    @ViewBuilder var content: Content

    @State private var shift: CGFloat = 0
    @State private var width: CGFloat = 390
    @State private var full = false
    /// A swipe just ended on this row: the finger lifting is not a tap.
    @State private var swipedAt = Date.distantPast
    private let reveal: CGFloat = 122

    var body: some View {
        Button {
            guard Date().timeIntervalSince(swipedAt) > 0.3 else { return }
            if open != nil { close() } else { tap() }
        } label: {
            content
        }
        .buttonStyle(PressStyle(scale: 0.985))
        .offset(x: shift)
        // Over the row, not behind it: behind, the row takes their taps.
        .overlay(alignment: .trailing) { if shift < 0 { buttons } }
        // The words slide out at the row's own edge, as drawn.
        .mask { Rectangle().padding(.vertical, -4).padding(.horizontal, shift < 0 ? 0 : -16) }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .gesture(RowSwipe(enabled: enabled, isOpen: { open == id }, moved: moved, ended: ended))
        .onChange(of: open) { if open != id, shift != 0 { withAnimation(Motion.snappy) { shift = 0 } } }
        .onChange(of: open == id, initial: true) { if open == id, shift == 0 { shift = -reveal } }
        .onChange(of: enabled) { if !enabled { close() } }
        .accessibilityActions {
            if enabled {
                Button("Archive", action: archive)
                Button("Delete", action: delete)
            }
        }
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            Button { Haptics.tap(); close(); archive() } label: {
                Image(systemName: "archivebox")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(Palette.onGold)
                    .frame(width: full ? max(52, -shift - 68) : 52, height: 52)
                    .background(Palette.gold, in: Capsule())
            }
            .accessibilityLabel("Archive")
            .accessibilityIdentifier("swipe-archive")
            Button { Haptics.tap(); close(); delete() } label: {
                Image(systemName: "trash")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(Palette.danger)
                    .frame(width: 52, height: 52)
                    .kGlass(Circle(), interactive: true)
            }
            .opacity(full ? 0 : 1)
            .accessibilityLabel("Delete")
            .accessibilityIdentifier("swipe-delete")
        }
        .buttonStyle(PressStyle(scale: 0.92))
        .opacity(min(1, -shift / 70))
        .scaleEffect(min(1, 0.7 + -shift / 260), anchor: .trailing)
        .animation(Motion.snappy, value: full)
    }

    private func moved(_ x: CGFloat) {
        let start: CGFloat = open == id ? -reveal : 0
        shift = min(0, start + x)
        let past = -shift > width * 0.6
        if past != full {
            full = past
            if past { Haptics.thud() }
        }
        if open != nil, open != id { open = nil }
    }

    private func ended(_ x: CGFloat, _ speed: CGFloat) {
        swipedAt = Date()
        if full {
            full = false
            withAnimation(Motion.snappy) { shift = -width }
            open = nil
            archive()
            // It leaves the list by itself. If the desktop said no, or it waits for a reply, it slides back.
            Task {
                try? await Task.sleep(for: .seconds(0.7))
                withAnimation(Motion.snappy) { shift = 0 }
            }
            return
        }
        let stays = shift < -reveal / 2 && speed < 250 || speed < -350
        withAnimation(Motion.snappy) { shift = stays ? -reveal : 0 }
        open = stays ? id : (open == id ? nil : open)
    }

    private func close() {
        open = nil
        withAnimation(Motion.snappy) { shift = 0 }
    }
}

/// A sideways pan that leaves up-and-down to the list. It starts only for a swipe to the left (or either way once open).
private struct RowSwipe: UIGestureRecognizerRepresentable {
    let enabled: Bool
    let isOpen: () -> Bool
    let moved: (CGFloat) -> Void
    let ended: (CGFloat, CGFloat) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var enabled = true
        var isOpen: () -> Bool = { false }

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard enabled, let pan = gesture as? UIPanGestureRecognizer else { return false }
            let speed = pan.velocity(in: pan.view)
            return abs(speed.x) > abs(speed.y) * 1.3 && (speed.x < 0 || isOpen())
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer && other.view is UIScrollView
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        context.coordinator.enabled = enabled
        context.coordinator.isOpen = isOpen
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
        context.coordinator.enabled = enabled
        context.coordinator.isOpen = isOpen
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let x = pan.translation(in: pan.view).x
        switch pan.state {
        case .began, .changed: moved(x)
        case .ended: ended(x, pan.velocity(in: pan.view).x)
        case .cancelled, .failed: ended(0, 0)
        default: break
        }
    }
}

// MARK: - The count at the foot of a list

struct ArchivedCountRow: View {
    let count: Int
    let open: () -> Void

    var body: some View {
        Button { Haptics.tap(); open() } label: {
            HStack(spacing: 12) {
                Image(systemName: "archivebox").font(.system(size: 14, weight: .medium)).frame(width: 20)
                Text("Archived").font(KFont.ui(15, relativeTo: .subheadline))
                Text("\(count)").font(KFont.ui(15, relativeTo: .subheadline)).foregroundStyle(Palette.inkFaint).monospacedDigit()
                Spacer(minLength: 0)
            }
            .foregroundStyle(Palette.inkDim)
            .padding(.leading, 14)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.985))
        .accessibilityLabel("Archived, \(ArchiveWords.chats(count))")
        .accessibilityIdentifier("archived-row")
    }
}

// MARK: - Picking several

struct PickTick: View {
    let on: Bool
    /// Some of the chats under it are ticked.
    var part = false
    var size: CGFloat = 26

    var body: some View {
        ZStack {
            if on || part {
                Circle().fill(Palette.gold)
                Image(systemName: part ? "minus" : "checkmark").font(.system(size: size * 0.42, weight: .bold)).foregroundStyle(Palette.onGold)
            } else {
                Circle().strokeBorder(Palette.inkFaint, lineWidth: 1.2)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct GlassWordButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(KFont.ui(15.5, .medium, relativeTo: .subheadline))
                .foregroundStyle(Palette.ink)
                .padding(.horizontal, 20)
                .frame(minWidth: 60, minHeight: 44)
                .contentShape(Capsule())
        }
        .buttonStyle(PressStyle(scale: 0.94))
        .kGlass(Capsule(), interactive: true)
    }
}

struct PickHeader: View {
    let count: Int
    let all: Bool
    let chooseAll: () -> Void
    let done: () -> Void

    var body: some View {
        HStack {
            GlassWordButton(title: all ? "None" : "All", action: chooseAll)
            Spacer()
            Text("\(count) selected")
                .font(KFont.ui(15.5, .medium, relativeTo: .subheadline))
                .foregroundStyle(Palette.ink)
                .contentTransition(.numericText())
                .padding(.horizontal, 16)
                .frame(height: 44)
                .kGlass(Capsule())
            Spacer()
            GlassWordButton(title: "Done", action: done)
        }
        .kClearOfWindowControls()
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 10)
        .background { HeaderFade() }
    }
}

struct PickFoot: View {
    let count: Int
    let projects: [ChatProject]
    let archive: (() -> Void)?
    let move: (ChatProject?) -> Void
    let delete: () -> Void

    var body: some View {
        HStack(spacing: 9) {
            if let archive {
                Button { Haptics.tap(); archive() } label: {
                    HStack(spacing: 9) {
                        Image(systemName: "archivebox").font(.system(size: 15, weight: .medium))
                        Text("Archive").font(KFont.ui(17, .medium))
                    }
                    .foregroundStyle(ChatsAccent.ink)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(ChatsAccent.fill, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(PressStyle(scale: 0.97))
                .accessibilityIdentifier("pick-archive")
            }
            Menu {
                ForEach(projects) { project in Button(project.name, systemImage: "folder") { move(project) } }
                Divider()
                Button("Take out of the project", systemImage: "folder.badge.minus") { move(nil) }
            } label: {
                round("folder", Palette.ink)
            }
            .accessibilityLabel("Move to project")
            Button { Haptics.tap(); delete() } label: { round("trash", Palette.danger) }
                .buttonStyle(PressStyle(scale: 0.92))
                .accessibilityLabel("Delete")
        }
        .disabled(count == 0)
        .opacity(count == 0 ? 0.5 : 1)
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
    }

    private func round(_ symbol: String, _ color: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 18, weight: .medium))
            .foregroundStyle(color)
            .frame(width: 54, height: 54)
            .contentShape(Circle())
            .kGlass(Circle(), interactive: true)
    }
}
