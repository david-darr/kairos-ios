import SwiftUI

// A file of a chat's workspace, read only on the phone (iPhone Chats, rows 26 and 27): its lines with the lines the
// chat added marked, and the chat's own change to it as a diff. The desktop decides what can be shown
// (GET .../workspace/phone/file, host feature phone_workspace_read) and says why in words when it cannot.

/// The file the sheet opens on.
struct FileReadTarget: Identifiable, Hashable {
    let path: String
    let name: String
    var id: String { path }
}

struct FileReaderSheet: View {
    let sessionID: String
    let target: FileReadTarget
    /// The desktop has no phone file read (404): the drawer falls back to its Changes tab.
    let unavailable: () -> Void
    /// The screenshots read a file that is held here (no desktop); `start` is the view it opens on.
    var sample: PhoneFileDTO?
    var start: Mode = .file
    /// The screenshots' other states: nothing answered yet, an error's words, or no desktop.
    var sampleState: SampleState?
    @Environment(\.dismiss) private var dismiss

    enum Mode: String, CaseIterable, Identifiable { case file = "File", change = "Change"; var id: String { rawValue } }
    enum SampleState { case loading, failed, offline }

    /// What went wrong, and whether it is that there is no desktop at all.
    private struct Problem: Equatable { var words: String; var offline = false }

    @State private var file: PhoneFileDTO?
    @State private var problem: Problem?
    @State private var mode: Mode = .file

    private var diff: PhoneFileDiffDTO? { file?.available == true ? file?.diff : nil }

    var body: some View {
        VStack(spacing: 14) {
            header
            if diff != nil { segment }
            content
        }
        .padding(.horizontal, 16)
        .padding(.top, 22)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Palette.surfaceSolid.ignoresSafeArea())
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(38)
        .task { mode = start; await load() }
    }

    private var header: some View {
        HStack(spacing: 12) {
            GlassIconButton(symbol: "xmark", label: "Close file") { dismiss() }
            VStack(alignment: .leading, spacing: 1) {
                Text(target.name)
                    .font(KFont.ui(18, .semibold)).foregroundStyle(Palette.ink)
                    .lineLimit(1).truncationMode(.middle)
                // One line: only the folder gives way when it is long.
                HStack(spacing: 0) {
                    if !folder.isEmpty { Text(folder).lineLimit(1).truncationMode(.tail) }
                    if !facts.isEmpty { Text(folder.isEmpty ? facts : " · " + facts).lineLimit(1).fixedSize() }
                }
                .font(KFont.ui(13.5, relativeTo: .footnote))
                .foregroundStyle(Palette.inkFaint)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var folder: String {
        target.path.split(separator: "/").dropLast().joined(separator: "/")
    }

    /// Size and lines, once read.
    private var facts: String {
        guard let file, file.available else { return "" }
        var parts: [String] = []
        if let size = file.size { parts.append(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)) }
        if let lines = file.lines { parts.append(lines == 1 ? "1 line" : "\(lines.formatted()) lines") }
        return parts.joined(separator: " · ")
    }

    /// File or Change, gold like the Workspace drawer.
    private var segment: some View {
        HStack(spacing: 0) {
            ForEach(Mode.allCases) { item in
                let chosen = mode == item
                Button {
                    Haptics.select()
                    withAnimation(Motion.snappy) { mode = item }
                } label: {
                    Text(item.rawValue)
                        .font(KFont.ui(14.5, chosen ? .medium : .regular, relativeTo: .subheadline))
                        .foregroundStyle(chosen ? Palette.onGold : Palette.inkDim)
                        .frame(maxWidth: .infinity, minHeight: 42)
                        .background(chosen ? Palette.gold : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(PressStyle(scale: 0.97))
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
        .padding(3)
        .kCard(radius: 24, raised: true)
    }

    @ViewBuilder
    private var content: some View {
        if let problem {
            note(symbol: problem.offline ? "wifi.slash" : "exclamationmark.circle", tint: Palette.danger, line: problem.words) {
                PillButton(title: "Try again", look: .filled) { self.problem = nil; Task { await load() } }
            }
        } else if let file {
            if !file.available {
                note(symbol: "doc.text", tint: Palette.goldText, line: file.reason ?? "This file cannot be shown on your phone.") {
                    EmptyView()
                }
            } else if mode == .change, let patch = diff?.patch {
                let lines = ChatDiffLine.parse(patch)
                card(count: lines.count) {
                    ForEach(lines) { line in diffRow(line) }
                }
                if diff?.truncated == true { cutShort("Only the start of this change is shown here.") }
            } else {
                let lines = (file.content ?? "").components(separatedBy: "\n")
                let added = Set(file.addedLines ?? [])
                card(count: lines.count) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { index, text in
                        row(number: index + 1, sign: nil, text: text, band: added.contains(index + 1) ? Palette.success.opacity(0.17) : .clear)
                    }
                }
                if file.truncated == true {
                    cutShort("Only the start of this file is shown here. Open it on your desktop to read the rest.")
                }
            }
        } else {
            VStack(spacing: 12) {
                ProgressView().tint(Palette.gold)
                Text("Opening the file").font(KFont.ui(15, relativeTo: .subheadline)).foregroundStyle(Palette.inkDim)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func note<Action: View>(symbol: String, tint: Color, line: String, @ViewBuilder action: () -> Action) -> some View {
        VStack(spacing: 16) {
            Image(systemName: symbol).font(.system(size: 26)).foregroundStyle(tint)
            Text(line)
                .font(KFont.ui(16))
                .foregroundStyle(Palette.ink)
                .multilineTextAlignment(.center)
            action()
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The text in its card: as tall as a short file, scrolling inside when it is longer than the drawer.
    private func card<Rows: View>(count: Int, @ViewBuilder rows: () -> Rows) -> some View {
        let inner = rows()
        let scrolling = ScrollView { LazyVStack(alignment: .leading, spacing: 0) { inner }.padding(.vertical, 12) }
            .scrollIndicators(.hidden)
        return Group {
            if count > 80 {
                scrolling.frame(maxHeight: .infinity)
            } else {
                ViewThatFits(in: .vertical) {
                    VStack(alignment: .leading, spacing: 0) { inner }.padding(.vertical, 12)
                    scrolling
                }
            }
        }
        .frame(maxWidth: .infinity)
        .background(Palette.ground)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func row(number: Int?, sign: String?, text: String, band: Color) -> some View {
        HStack(alignment: .top, spacing: 0) {
            Text(number.map(String.init) ?? "")
                .foregroundStyle(Palette.inkFaint)
                .padding(.trailing, 10)
                .frame(width: 42, alignment: .trailing)
            if let sign { Text(sign).foregroundStyle(Palette.ink).frame(width: 14, alignment: .leading) }
            Text(text.isEmpty ? " " : text).foregroundStyle(Palette.ink).frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 13, design: .monospaced))
        .padding(.vertical, 2)
        .padding(.trailing, 14)
        .background(band)
    }

    @ViewBuilder
    private func diffRow(_ line: ChatDiffLine) -> some View {
        if line.kind == .hunk {
            Text(line.text)
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(Palette.inkFaint)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.bottom, 6)
        } else {
            row(number: line.number,
                sign: line.kind == .added ? "+" : line.kind == .removed ? "−" : " ",
                text: line.text,
                band: line.kind == .added ? Palette.success.opacity(0.17) : line.kind == .removed ? Palette.danger.opacity(0.17) : .clear)
        }
    }

    /// Stays in view under the card.
    private func cutShort(_ line: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "doc.text").font(.system(size: 14)).foregroundStyle(Palette.goldText)
            Text(line).font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.inkDim)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 6)
    }

    private func load() async {
        switch sampleState {
        case .loading: return
        case .failed: problem = Problem(words: APIError.noAnswer); return
        case .offline: problem = Problem(words: "Connect to your desktop to read this file.", offline: true); return
        case nil: break
        }
        if let sample { file = sample; return }
        guard let client = Connection.shared.client else {
            problem = Problem(words: "Connect to your desktop to read this file.", offline: true)
            return
        }
        do {
            guard let found = try await client.workspacePhoneFile(sessionID: sessionID, path: target.path) else {
                unavailable()
                dismiss()
                return
            }
            file = found
        } catch {
            problem = Problem(words: error.plainWords)
        }
    }
}

extension PhoneFileDTO {
    /// The file the screenshots read (no desktop): a component the chat added, with its change.
    static var debug: PhoneFileDTO {
        let body = """
        import { Skeleton } from "./ui";

        export function ReviewsSkeleton({ rows = 3 }) {
          return (
            <div className="reviews" aria-busy="true">
              {Array.from({ length: rows }, (_, i) => (
                <Skeleton key={i} height={64} />
              ))}
            </div>
          );
        }
        """
        let patch = """
        @@ -1,5 +1,12 @@
        +import { Skeleton } from "./ui";
        +
        +export function ReviewsSkeleton({ rows = 3 }) {
        +  return (
        +    <div className="reviews" aria-busy="true">
        +      {Array.from({ length: rows }, (_, i) => (
        +        <Skeleton key={i} height={64} />
        +      ))}
        +    </div>
        +  );
        +}
        """
        return PhoneFileDTO(available: true, reason: nil, reasonCode: nil, path: "src/ReviewsSkeleton.jsx",
                            name: "ReviewsSkeleton.jsx", size: 412, language: "jsx", content: body, truncated: false,
                            lines: 11, addedLines: Array(1...11), removedLines: [],
                            diff: PhoneFileDiffDTO(status: "added", added: 11, removed: 0, patch: patch, truncated: false,
                                                   binary: false, tooLarge: false))
    }
}

#if DEBUG
/// Every state of the reader over an empty page, for the screenshots: `-kDebugView chat.file-<state>`.
struct FileReaderPicture: View {
    let state: String
    @State private var shown = false

    var body: some View {
        Color.clear.kScreen()
            .onAppear { shown = true }
            .sheet(isPresented: $shown) {
                FileReaderSheet(sessionID: "c-bike", target: target, unavailable: {}, sample: sample,
                                start: state.hasSuffix("change") ? .change : .file, sampleState: sampleState)
            }
    }

    private var target: FileReadTarget {
        state.hasPrefix("cut")
            ? FileReadTarget(path: "data/counters.csv", name: "counters.csv")
            : FileReadTarget(path: "src/components/ReviewsSkeleton.jsx", name: "ReviewsSkeleton.jsx")
    }

    private var sampleState: FileReaderSheet.SampleState? {
        switch state {
        case "loading": .loading
        case "error": .failed
        case "offline": .offline
        default: nil
        }
    }

    private var sample: PhoneFileDTO {
        var file = PhoneFileDTO.debug
        let reasons = ["binary": "This is not a text file, so it cannot be shown here.",
                       "large": "This file is too large to show here.",
                       "left": "This file is not in the chat’s workspace any more.",
                       "outside": "This file is outside what this chat may read.",
                       "nospace": "This chat has no workspace."]
        if let reason = reasons[state] {
            file.available = false
            file.reason = reason
            file.diff = nil
        }
        if state.hasPrefix("cut") {
            let places = ["North counter,Harbour,7:00,15:00", "South counter,Old Town,8:00,16:00", "Station kiosk,Central,6:00,20:00",
                          "Market stall,Riverside,9:00,14:00", "Garden cafe,Hillside,10:00,18:00"]
            file.content = (["name,city,opens,closes"] + (0..<120).map { places[$0 % places.count] }).joined(separator: "\n")
            file.size = 98_304
            file.lines = 2_140
            file.truncated = true
            file.addedLines = []
            file.diff?.truncated = true
        }
        return file
    }
}
#endif
