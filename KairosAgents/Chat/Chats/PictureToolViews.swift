import SwiftUI
import UIKit

// The picture tools' screens, opened from the viewer's bar and its ••• menu. No board shows them on the phone, so they
// are built from what is there: the viewer's header and glass bar for the tools that are drawn (Mark up, Comment,
// Erase), the chat's drawer for the ones that are not (Remove background, Resize), and the desktop's own question with
// Approve once and Cancel, as on the project pages.

/// A tool opened on a picture that is already on this phone.
struct PictureToolOpen: Identifiable {
    let tool: PictureTool
    let file: ChatFile
    let url: URL
    var id: String { tool.id + file.id }
}

/// What a running tool shows: waiting, the desktop's question, working, or why it stopped.
struct PictureRunCard: View {
    let tools: PictureTools
    let tool: PictureTool
    let cancel: () -> Void
    let again: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch tools.phase {
            case .idle:
                EmptyView()
            case .waiting:
                progress("Asking your desktop.")
            case .answering:
                progress("Sending your answer.")
            case .working:
                progress(tool.attaches ? "Adding it to your message." : "Making the copy.")
            case .asking(let request):
                DeskForgeRequestText(request: request)
                let allow = DeskForgeLive.onceChoice(request, allow: true) != nil
                HStack(spacing: 10) {
                    PillButton(title: "Cancel", look: .danger, wide: true, action: cancel)
                    if allow {
                        PillButton(title: "Approve once", look: .main, wide: true) {
                            Haptics.tap()
                            Task { await tools.answer(allow: true) }
                        }
                    }
                }
                if !allow { HintLine(text: "Approve this one in Kairos on your desktop.") }
            case .failed(let words):
                HintLine(text: words, symbol: "exclamationmark.circle", color: Palette.needsText)
                HStack(spacing: 10) {
                    PillButton(title: "Close", wide: true, action: cancel)
                    PillButton(title: "Try again", look: .main, wide: true, action: again)
                }
            }
        }
        .animation(Motion.snappy, value: tools.phase)
    }

    private func progress(_ words: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ProgressView().tint(Palette.goldText)
                Text(words).font(KFont.ui(15, .medium)).foregroundStyle(Palette.ink)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            PillButton(title: "Cancel", wide: true, action: cancel)
        }
    }
}

// MARK: - Remove background and Resize

struct PictureToolDrawer: View {
    let open: PictureToolOpen
    let tools: PictureTools
    let made: (PictureResultDTO) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var pixels: CGSize?
    @State private var width = ""
    @State private var height = ""
    @State private var linked = true
    @State private var refusal: String?
    @FocusState private var field: Side?
    private enum Side { case width, height }

    var body: some View {
        ChatDrawer(title: open.tool.title, estimate: 320) {
            if tools.phase == .idle {
                if open.tool == .resize { sizes }
            } else {
                PictureRunCard(tools: tools, tool: open.tool, cancel: { dismiss() }, again: go)
            }
        }
        .onAppear {
            pixels = PictureMath.pixels(open.url)
            if let pixels {
                width = String(Int(pixels.width))
                height = String(Int(pixels.height))
            }
            // As on the desktop: this one has nothing to choose, so it goes straight to the desktop's question.
            if open.tool == .removeBackground { go() }
        }
        // Swiped away, or closed: a tool that is running stops.
        .onDisappear { tools.cancel() }
    }

    private var sizes: some View {
        VStack(alignment: .leading, spacing: 14) {
            HintLine(text: "Resize a copy to a size in pixels. The original stays as it is.", color: Palette.inkDim)
            HStack(spacing: 10) {
                box("Width", $width, .width)
                Text("×").font(KFont.ui(16)).foregroundStyle(Palette.inkDim).accessibilityHidden(true)
                box("Height", $height, .height)
                Button {
                    Haptics.select()
                    linked.toggle()
                    if linked { follow(.width) }
                } label: {
                    Image(systemName: "link")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(linked ? Palette.goldText : Palette.inkFaint)
                        .frame(width: 44, height: 44)
                        .background(Palette.ink.opacity(linked ? 0.12 : 0.06), in: Circle())
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("Keep the shape")
                .accessibilityAddTraits(linked ? .isSelected : [])
            }
            if let refusal { HintLine(text: refusal, symbol: "exclamationmark.circle", color: Palette.needsText) }
            HStack(spacing: 10) {
                PillButton(title: "Cancel", wide: true) { dismiss() }
                PillButton(title: "Make a copy", look: .main, wide: true, action: go)
            }
        }
    }

    private func box(_ name: String, _ text: Binding<String>, _ side: Side) -> some View {
        TextField(name, text: text)
            .font(KFont.ui(16.5)).foregroundStyle(Palette.ink).monospacedDigit()
            .keyboardType(.numberPad)
            .multilineTextAlignment(.center)
            .focused($field, equals: side)
            .frame(maxWidth: .infinity, minHeight: 46)
            .kDrawerCard()
            .accessibilityLabel(name)
            .accessibilityIdentifier("picture-\(name.lowercased())")
            .onChange(of: text.wrappedValue) {
                refusal = nil
                if linked, field == side { follow(side) }
            }
    }

    private func follow(_ side: Side) {
        guard let pixels else { return }
        if side == .width, let value = Int(width), value > 0 {
            height = String(PictureMath.linkedHeight(width: min(value, PictureMath.side), pixels: pixels))
        } else if side == .height, let value = Int(height), value > 0 {
            width = String(PictureMath.linkedWidth(height: min(value, PictureMath.side), pixels: pixels))
        }
    }

    private func go() {
        field = nil
        var fields: [String: Any] = [:]
        if open.tool == .resize {
            refusal = PictureMath.refusal(width: Int(width), height: Int(height))
            guard refusal == nil, let w = Int(width), let h = Int(height) else { return }
            fields = ["width": w, "height": h]
        }
        tools.start(open.tool, on: open.file, fields: fields) { result in
            made(result)
            dismiss()
        }
    }
}

// MARK: - Mark up, Comment and Erase

struct PictureMarkPage: View {
    let open: PictureToolOpen
    let tools: PictureTools
    /// The result, and the words to put in the reply box with a marked picture.
    let made: (PictureResultDTO, _ words: String, _ picture: Data?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var picture: UIImage?
    @State private var pixels = CGSize.zero
    @State private var marks: PictureMarks
    @State private var from: CGPoint?
    @State private var note = ""
    @State private var problem: String?
    @FocusState private var writing: Bool

    init(open: PictureToolOpen, tools: PictureTools, marks: PictureMarks = PictureMarks(),
         made: @escaping (PictureResultDTO, String, Data?) -> Void) {
        self.open = open
        self.tools = tools
        self.made = made
        _marks = State(initialValue: marks)
    }

    var body: some View {
        VStack(spacing: 10) {
            header
            canvas
            foot
        }
        .background(Palette.ground.ignoresSafeArea())
        .actionNotice(bottom: 96, covering: true)
        .task {
            pixels = PictureMath.pixels(open.url) ?? .zero
            let url = open.url
            picture = await Task.detached(priority: .userInitiated) { ImageShrink.image(at: url, maxPixels: 2400) }.value
            if picture == nil || pixels == .zero { problem = "This picture could not be opened here." }
        }
        .onDisappear { tools.cancel() }
    }

    private var header: some View {
        ZStack {
            Text(open.tool.title)
                .font(KFont.ui(15.5, .medium, relativeTo: .subheadline))
                .foregroundStyle(Palette.ink)
                .padding(.horizontal, 15)
                .frame(height: 44)
                .kGlass(Capsule())
                .accessibilityAddTraits(.isHeader)
            HStack {
                GlassIconButton(symbol: "xmark", label: "Close \(open.tool.title)") { dismiss() }
                Spacer()
                if !marks.isEmpty, !tools.busy {
                    GlassIconButton(symbol: "arrow.uturn.backward", label: "Take back the last mark", action: takeBack)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
    }

    private var canvas: some View {
        GeometryReader { proxy in
            let frame = PictureMath.fit(pixels, in: proxy.size)
            ZStack {
                if let picture, frame.width > 0 {
                    let scale = frame.width / pixels.width
                    let line = max(2, PictureMath.line(pixels) * scale)
                    let path = marks.path(scale: scale, corner: line * 2)
                    let style = PictureMarks.style(line, box: marks.box != nil)
                    Image(uiImage: picture)
                        .resizable()
                        .overlay { path.stroke(Palette.gold, style: style) }
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .frame(width: frame.width, height: frame.height)
                        .contentShape(Rectangle())
                        .gesture(drawing(frame.size))
                        .accessibilityElement()
                        .accessibilityLabel("\(open.file.name). \(hint)")
                        .accessibilityIdentifier("picture-canvas")
                } else if problem == nil {
                    ProgressView().tint(Palette.gold)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minHeight: 120)
        .padding(.horizontal, 16)
    }

    private func drawing(_ drawn: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard !tools.busy else { return }
                let at = PictureMath.point(value.location, drawn: drawn, pixels: pixels)
                if open.tool == .markup {
                    if from == nil { marks.strokes.append([]) }
                    marks.strokes[marks.strokes.count - 1].append(at)
                    from = at
                } else {
                    let start = from ?? PictureMath.point(value.startLocation, drawn: drawn, pixels: pixels)
                    from = start
                    marks.box = PictureMath.box(start, at)
                }
            }
            .onEnded { _ in
                from = nil
                writing = false
            }
    }

    private func takeBack() {
        Haptics.select()
        if marks.box != nil { marks.box = nil } else { _ = marks.strokes.popLast() }
    }

    private var hint: String {
        switch open.tool {
        case .markup: "Draw on the picture. The marks go with your message."
        case .comment: marks.isEmpty ? "Drag over the part you mean." : "Say what you want there. It goes with your message."
        default: marks.isEmpty ? "Drag over what you want gone." : "Fill in the marked area in a new copy?"
        }
    }

    @ViewBuilder private var foot: some View {
        VStack(alignment: .leading, spacing: 12) {
            if tools.phase != .idle {
                PictureRunCard(tools: tools, tool: open.tool, cancel: { dismiss() }, again: go)
            } else {
                HintLine(text: problem ?? hint, symbol: problem == nil ? nil : "exclamationmark.circle",
                         color: problem == nil ? Palette.inkDim : Palette.needsText)
                if open.tool == .comment, !marks.isEmpty {
                    TextField("What should change here?", text: $note, axis: .vertical)
                        .font(KFont.ui(16.5)).foregroundStyle(Palette.ink)
                        .lineLimit(1...4)
                        .focused($writing)
                        .padding(.horizontal, 14).padding(.vertical, 11)
                        .kDrawerCard()
                        .accessibilityIdentifier("picture-note")
                }
                HStack(spacing: 10) {
                    PillButton(title: "Cancel", wide: true) { dismiss() }
                    PillButton(title: open.tool == .erase ? "Erase" : "Add to message", look: .main, wide: true, action: go)
                        .disabled(marks.isEmpty || picture == nil)
                        .opacity(marks.isEmpty || picture == nil ? 0.45 : 1)
                }
            }
        }
        .padding(14)
        .kCard(radius: 22)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private func go() {
        writing = false
        guard !marks.isEmpty, let picture else { return }
        if open.tool == .erase {
            guard let box = marks.box else { return }
            tools.start(.erase, on: open.file, fields: ["box": PictureMath.edges(box)]) { result in
                made(result, "", nil)
                dismiss()
            }
            return
        }
        guard let data = marks.drawn(on: picture, pixels: pixels, color: Palette.gold) else {
            problem = "The marked picture could not be made."
            return
        }
        let label = PictureMath.label(open.file.name, open.tool)
        let words = String(note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2000))
        tools.start(open.tool, on: open.file, fields: [
            "image": "data:image/png;base64," + data.base64EncodedString(), "label": String(label.prefix(200)), "note": words,
        ]) { result in
            made(result, words.isEmpty ? label : words, data)
            dismiss()
        }
    }
}
