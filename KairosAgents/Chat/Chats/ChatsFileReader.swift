import SwiftUI

// A file of a chat's workspace, read only on the phone (iPhone Chats, rows 26 and 27): its lines with the lines the
// chat added marked, and the chat's own change to it as a diff. The desktop decides what can be shown
// (GET .../workspace/phone/file, host feature phone_workspace_read) and says why in words when it cannot.

/// Scrolls both ways, with short content at the top left (a two-axis ScrollView centres it).
private struct TopLeadingScroll<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        GeometryReader { space in
            ScrollView([.vertical, .horizontal]) {
                content.frame(minWidth: space.size.width, minHeight: space.size.height, alignment: .topLeading)
            }
        }
    }
}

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
    @Environment(\.dismiss) private var dismiss

    enum Mode: String, CaseIterable, Identifiable { case file = "File", change = "Change"; var id: String { rawValue } }

    @State private var file: PhoneFileDTO?
    @State private var problem: String?
    @State private var mode: Mode = .file

    private var diff: PhoneFileDiffDTO? { file?.available == true ? file?.diff : nil }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                GlassIconButton(symbol: "xmark", label: "Close file") { dismiss() }
                Text(target.name)
                    .font(KFont.ui(16, .semibold)).foregroundStyle(Palette.ink)
                    .lineLimit(1).frame(maxWidth: .infinity)
                Color.clear.frame(width: 44, height: 44)
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            Text(subline)
                .font(.system(size: 12.5, design: .monospaced)).foregroundStyle(Palette.inkFaint)
                .lineLimit(2).multilineTextAlignment(.center).padding(.horizontal, 18).padding(.bottom, 8)
            if diff != nil {
                Picker("View", selection: $mode) {
                    ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).padding(.horizontal, 16).padding(.bottom, 8)
            }
            content
        }
        .background(Palette.ground.ignoresSafeArea())
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .task { mode = start; await load() }
    }

    /// Size and lines, once read.
    private var subline: String {
        guard let file, file.available else { return target.path }
        var parts = [target.path]
        if let size = file.size { parts.append(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)) }
        if let lines = file.lines { parts.append("\(lines) lines") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var content: some View {
        if let problem {
            DrawerUnavailable(line: problem, action: ("Try again", { self.problem = nil; Task { await load() } })).padding(20)
            Spacer(minLength: 0)
        } else if let file {
            if !file.available {
                DrawerUnavailable(line: file.reason ?? "This file cannot be shown on your phone.").padding(20)
                Spacer(minLength: 0)
            } else if mode == .change, let patch = diff?.patch {
                diffView(patch, truncated: diff?.truncated == true)
            } else {
                fileView(file)
            }
        } else {
            ProgressView().tint(Palette.gold).frame(maxWidth: .infinity).padding(.top, 40)
            Spacer(minLength: 0)
        }
    }

    private func fileView(_ file: PhoneFileDTO) -> some View {
        let lines = (file.content ?? "").components(separatedBy: "\n")
        let added = Set(file.addedLines ?? [])
        return TopLeadingScroll {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(lines.enumerated()), id: \.offset) { index, text in
                    let marked = added.contains(index + 1)
                    HStack(spacing: 10) {
                        Text("\(index + 1)").frame(width: 38, alignment: .trailing).foregroundStyle(Palette.inkFaint)
                        Text(text.isEmpty ? " " : text).foregroundStyle(Palette.ink).fixedSize()
                    }
                    .font(.system(size: 12.5, design: .monospaced))
                    .padding(.vertical, 1.5).padding(.trailing, 14)
                    .frame(minWidth: 0, alignment: .leading)
                    .background(marked ? Palette.success.opacity(0.14) : .clear)
                }
                if file.truncated == true {
                    Text("Only the start of this file is shown here. Open it on your desktop to read the rest.")
                        .font(KFont.ui(13.5)).foregroundStyle(Palette.inkDim).padding(14)
                }
            }
            .padding(.vertical, 6)
        }
        .scrollIndicators(.hidden)
    }

    private func diffView(_ patch: String, truncated: Bool) -> some View {
        let lines = ChatDiffLine.parse(patch)
        return TopLeadingScroll {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(lines) { line in
                    let ground: Color = line.kind == .added ? Palette.success.opacity(0.14) : line.kind == .removed ? Palette.danger.opacity(0.14) : .clear
                    let sign = line.kind == .added ? "+" : line.kind == .removed ? "−" : " "
                    HStack(spacing: 8) {
                        Text(line.number.map(String.init) ?? "").frame(width: 34, alignment: .trailing).foregroundStyle(Palette.inkFaint)
                        Text(line.kind == .hunk ? "" : sign).frame(width: 10).foregroundStyle(line.kind == .added ? Palette.success : Palette.danger)
                        Text(line.text).foregroundStyle(line.kind == .hunk ? Palette.inkFaint : Palette.ink).fixedSize()
                    }
                    .font(.system(size: 12.5, design: .monospaced))
                    .padding(.vertical, 1.5).padding(.trailing, 14)
                    .background(ground)
                }
                if truncated {
                    Text("Only the start of this change is shown here.").font(KFont.ui(13.5)).foregroundStyle(Palette.inkDim).padding(14)
                }
            }
            .padding(.vertical, 6)
        }
        .scrollIndicators(.hidden)
    }

    private func load() async {
        if let sample { file = sample; return }
        guard let client = Connection.shared.client else {
            problem = "Connect to your desktop to read this file."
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
            problem = error.plainWords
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
