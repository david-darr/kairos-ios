import SwiftUI
import UIKit

// What a connected app made, in the reply that asked for it (Designs/Chats/Connected apps, the P boards): the app line with
// its state or what it cost, what there is to know, then the pictures, videos, sounds and files. This part is for looking
// and saving: the buttons that send the chat something (Make another, Check, Try again) are not here yet.

enum AppResultLook {
    static let corner: CGFloat = 12
}

extension AppResult {
    /// What a reply shows of its records: nothing while the desktop has this off.
    static func seen(_ records: [AppResult]) -> [AppResult] {
        records.isEmpty || !DeskFeatures.shared.has(.appResults) ? [] : shown(records)
    }

    /// The files among them, for the chat's viewer and its list of files.
    static func files(_ records: [AppResult]) -> [ChatFile] { seen(records).flatMap { $0.readyMedia.map(\.file) } }
}

/// Every result of one reply, in the order of its calls.
struct AppResultList: View {
    let results: [AppResult]
    /// The reply is still being written here: its clock runs, and what changes is said aloud.
    let live: Bool
    let thumbChat: String?
    let open: (ChatFile) -> Void
    @State private var files: AppResultFiles

    init(results: [AppResult], live: Bool, thumbChat: String?, fetch: @escaping (ChatFile) async throws -> URL, open: @escaping (ChatFile) -> Void) {
        self.results = results
        self.live = live
        self.thumbChat = thumbChat
        self.open = open
        _files = State(initialValue: AppResultFiles(fetch: fetch))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(results) { AppResultView(result: $0, live: live, files: files, thumbChat: thumbChat, open: open) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onDisappear { files.end() }
    }
}

struct AppResultView: View {
    let result: AppResult
    let live: Bool
    let files: AppResultFiles
    let thumbChat: String?
    let open: (ChatFile) -> Void
    /// For checks: near or far, whatever the screen says.
    private let fixed: Bool?

    @State private var chosen: String?
    @State private var sharing: AppResultShare?
    @State private var saving = false
    @State private var notice: String?
    /// How often it was asked to open the app's page. The question and the share sheet are only there once they were asked
    /// for: SwiftUI works them out again for every frame of a scroll, for each result of the chat.
    @State private var asked = 0

    init(result: AppResult, live: Bool, files: AppResultFiles, thumbChat: String?, open: @escaping (ChatFile) -> Void, fixed: Bool? = nil) {
        self.result = result
        self.live = live
        self.files = files
        self.thumbChat = thumbChat
        self.open = open
        self.fixed = fixed
    }

    var body: some View {
        let (layout, text) = AppResultSpent.on("body") { (result.layout, result.cardText) }
        let foot = result.picked(chosen) != nil, under = !layout.rows.isEmpty || notice != nil
        VStack(alignment: .leading, spacing: 10) {
            if let text { card(text) }
            if text == nil || !layout.seen.isEmpty || !layout.sounds.isEmpty || (foot && !under) {
                block(Set<AppResultPlan.Part>([.seen, .bar, .sounds] + (text == nil ? [.line] : []) + (under ? [] : [.foot])))
            }
            ForEach(layout.rows) { row($0) }
            if let notice {
                Text(notice)
                    .font(KFont.ui(13, relativeTo: .footnote))
                    .foregroundStyle(Palette.inkFaint)
            }
            if foot, under { block([.foot]) }
        }
        .frame(maxWidth: AppResultSizes.widest, alignment: .leading)
        .background {
            if live { AppResultSaid(result: result) }
            if let sharing { AppResultSharing(share: sharing) }
            if asked > 0 { AppResultAsk(asked: asked, host: result.link?.host() ?? "", app: result.appName) { leave() } }
        }
    }

    private func block(_ parts: Set<AppResultPlan.Part>) -> some View {
        AppResultBlock(result: result, parts: parts, live: live, chosen: chosen, saving: saving, files: files, thumbChat: thumbChat, fixed: fixed) { act in
            switch act {
            case .choose(let key): chosen = key
            case .open(let file): open(file)
            case .save(let item): save(item)
            case .leave: leave()
            }
        }
    }

    /// The app line with what there is to know under it.
    private func card(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            block([.line])
            Text(verbatim: text)
                .font(KFont.ui(16, relativeTo: .body))
                .foregroundStyle(Palette.ink)
                .lineLimit(12)
                .textSelection(.enabled)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .kCard(radius: 14)
    }

    // MARK: Files

    private func row(_ item: AppResult.Media) -> some View {
        HStack(spacing: 11) {
            Image(systemName: item.refused ? "exclamationmark.circle" : "doc")
                .font(.system(size: 17))
                .foregroundStyle(item.refused ? Palette.goldText : Palette.inkDim)
                .frame(width: 20)
                .accessibilityHidden(true)
            if item.ready {
                Button { open(item.file) } label: { words(item) }
                    .buttonStyle(PressStyle(scale: 0.985))
                    .accessibilityLabel("Open \(item.name), \(item.facts)")
                Button { save(item) } label: {
                    Image(systemName: "arrow.down.to.line")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Palette.inkDim)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .disabled(saving)
                .accessibilityLabel("Save \(item.name)")
            } else {
                words(item).accessibilityElement(children: .combine)
                if item.refused, result.link != nil {
                    Button { asked += 1 } label: {
                        Text(verbatim: "Open in \(result.appName)")
                            .font(KFont.ui(14, .medium, relativeTo: .footnote))
                            .foregroundStyle(Palette.ink)
                            .lineLimit(1)
                            .padding(.horizontal, 13)
                            .frame(height: 34)
                            .overlay(Capsule().strokeBorder(Palette.lineStrong, lineWidth: 1))
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    .padding(.trailing, 6)
                }
            }
        }
        .padding(.leading, 13)
        .padding(.trailing, 4)
        .padding(.vertical, 6)
        .frame(minHeight: 56)
        .kCard(radius: AppResultLook.corner)
    }

    private func words(_ item: AppResult.Media) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: item.name.isEmpty ? "File" : item.name)
                .font(KFont.ui(15.5, .medium, relativeTo: .subheadline))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .truncationMode(.middle)
            Text(verbatim: item.facts)
                .font(KFont.ui(14, relativeTo: .footnote))
                .foregroundStyle(Palette.inkDim)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    // MARK: Save, and the app itself

    private func save(_ item: AppResult.Media) {
        guard !saving else { return }
        saving = true
        notice = nil
        Task {
            do {
                sharing = AppResultShare(url: try await files.url(item.file))
            } catch is CancellationError {
            } catch {
                notice = error.plainWords
            }
            saving = false
        }
    }

    private func leave() {
        if let link = result.link { UIApplication.shared.open(link) }
    }
}

/// What changes in a reply that is being written here, said aloud.
private struct AppResultSaid: View {
    let result: AppResult

    var body: some View {
        Color.clear.onChange(of: result.line) { before, _ in
            if let words = result.announcement(after: before) { AccessibilityNotification.Announcement(words).post() }
        }
    }
}

/// The share sheet, each time a file is ready for it.
private struct AppResultSharing: View {
    let share: AppResultShare
    @State private var shown: AppResultShare?

    var body: some View {
        Color.clear
            .sheet(item: $shown) { FilesShareSheet(urls: [$0.url]).presentationDetents([.medium, .large]) }
            .onChange(of: share.id, initial: true) { shown = share }
    }
}

/// "Open pixel.example?", each time it is asked.
private struct AppResultAsk: View {
    let asked: Int
    let host: String
    let app: String
    let leave: () -> Void
    @State private var shown = false

    var body: some View {
        Color.clear
            .confirmationDialog("Open \(host)?", isPresented: $shown, titleVisibility: .visible) {
                Button("Open in \(app)") { leave() }
            }
            .onChange(of: asked, initial: true) { shown = true }
    }
}

private struct AppResultShare: Identifiable {
    let url: URL
    let id = UUID()
}
