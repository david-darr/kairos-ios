#if DEBUG
import SwiftUI
import UIKit

// Debug only: a made-up desktop for the viewer's picture tools, pictures of each state (`chat.picture-<state>`), a chat
// the tap tests press (`chat.picture-chat`), and the checks (`chat.picture-checks`).

/// Answers the picture routes the way the desktop does: it asks first, makes a new picture, and never changes the old one.
@MainActor final class PictureToolsStandIn {
    static let source = "/generated-images/0a1b2c3d4e5f_shop-window.png"

    var features: PictureFeaturesDTO? = PictureFeaturesDTO(replyMedia: true, tools: true, cutout: true)
    var copies: [PictureCopyDTO] = []
    /// Says no with these words once it is allowed.
    var refusal: String?
    /// The desktop refuses the answer itself, as for an account that is not the owner's.
    var answerError: APIError?
    /// The request is refused before anything is asked.
    var startError: APIError?
    /// The line drops after it was made.
    var losesAnswer = false
    var asks = true
    var pace: Duration = .milliseconds(20)

    private(set) var started: [(path: String, body: [String: Any])] = []
    private(set) var answers: [String] = []
    private(set) var ended = 0
    private var waiting: CheckedContinuation<String, Never>?

    static func picture() -> Data {
        let data = ChatMediaSamples.picture(top: Color(hex: 0x6FA3C7), bottom: Color(hex: 0xC9DCE6), sun: Color(hex: 0xFFF4D6))
        FileCache.shared.keep(data, for: source)
        return data
    }

    var desk: PictureDesk {
        PictureDesk(features: { self.features }, copies: { _ in self.copies }, start: { path, body in
            if let error = self.startError { throw error }
            self.started.append((path, body))
            return AsyncThrowingStream { lines in
                let work = Task { @MainActor in await self.run(body, lines) }
                lines.onTermination = { _ in
                    work.cancel()
                    Task { @MainActor in
                        self.ended += 1
                        self.reply("deny")
                    }
                }
            }
        }, answer: { _, choice in
            try? await Task.sleep(for: self.pace)
            if let error = self.answerError { throw error }
            self.answers.append(choice)
            self.reply(choice)
        })
    }

    private func reply(_ choice: String) {
        waiting?.resume(returning: choice)
        waiting = nil
    }

    static let titles = ["remove_background": "Remove the background?", "erase": "Erase the marked area?", "resize": "Resize the picture?",
                         "markup": "Attach your marks?", "comment": "Attach the marked area?"]

    static func permission(_ tool: String) -> String {
        """
        data: {"permission":{"id":"ask-1","kind":"permission","tool":"image_\(tool)","title":"\(titles[tool] ?? "")",\
        "description":"A new copy of shop-window.png. The original stays as it is. Runs on this computer.","target":"chat pictures",\
        "arguments":{"tool":"\(tool)","picture":"shop-window.png"},"choices":[\
        {"id":"once","label":"Allow once","behavior":"allow","scope":"once"},\
        {"id":"always","label":"Always allow","behavior":"allow","scope":"always"},\
        {"id":"deny","label":"Don't allow","behavior":"deny","scope":"once"}]}}
        """
    }

    private func run(_ body: [String: Any], _ lines: AsyncThrowingStream<String, Error>.Continuation) async {
        let tool = body["tool"] as? String ?? "", from = body["url"] as? String ?? ""
        try? await Task.sleep(for: pace)
        if asks {
            lines.yield(Self.permission(tool))
            let choice = await withCheckedContinuation { waiting = $0 }
            guard choice == "once", !Task.isCancelled else {
                lines.yield("data: {\"error\":\"Not allowed.\"}")
                lines.finish()
                return
            }
        }
        try? await Task.sleep(for: pace)
        guard !Task.isCancelled else { return }
        if let refusal {
            lines.yield("data: {\"error\":\"\(refusal)\"}")
            lines.finish()
            return
        }
        if tool == "markup" || tool == "comment" {
            lines.yield("data: {\"status\":{\"id\":\"att-1\",\"filename\":\"shop-window-\(tool == "markup" ? "marked" : "area").png\",\"size\":9,\"url\":\"/chat-files/att-1\",\"label\":\"Shop window\"}}")
            lines.finish()
            return
        }
        let suffix = ["erase": "erased", "resize": "resized"][tool] ?? "cut-out"
        let name = "shop-window-\(suffix).png", url = "/generated-images/copy\(copies.count + 1)_\(name)"
        if let old = FileCache.shared.data(from).flatMap(UIImage.init), let data = Self.make(tool, old, body) { FileCache.shared.keep(data, for: url) }
        copies.append(PictureCopyDTO(source: from, url: url, name: name, tool: tool, at: Double(copies.count + 1)))
        if losesAnswer {
            lines.finish(throwing: APIError.offline("Your desktop did not answer."))
            return
        }
        lines.yield("data: {\"status\":{\"source\":\"\(from)\",\"url\":\"\(url)\",\"name\":\"\(name)\",\"tool\":\"\(tool)\",\"at\":1796126400.5}}")
        lines.finish()
    }

    private static func make(_ tool: String, _ old: UIImage, _ body: [String: Any]) -> Data? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        var size = old.size
        if let width = body["width"] as? Int, let height = body["height"] as? Int { size = CGSize(width: width, height: height) }
        return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            old.draw(in: CGRect(origin: .zero, size: size))
            if tool == "erase", let box = body["box"] as? [Double], box.count == 4 {
                UIColor(red: 0.62, green: 0.76, blue: 0.84, alpha: 1).setFill()
                context.fill(CGRect(x: box[0], y: box[1], width: box[2] - box[0], height: box[3] - box[1]))
            }
        }
    }

    static let file = ChatFile(id: source, name: "shop-window.png", kind: .image)

    func tools() async -> PictureTools {
        let tools = PictureTools()
        tools.chat = { "chat-1" }
        tools.standIn = desk
        await tools.refresh()
        return tools
    }
}

/// One state for a picture, or a whole chat to press in.
struct PictureToolsDebug: View {
    let state: String
    @State private var stand = PictureToolsStandIn()
    @State private var tools: PictureTools?
    @State private var chat: ModelChatState?
    @State private var open: PictureToolOpen?

    var body: some View {
        Group {
            if let chat {
                ModelChatView(chatID: "debug-pictures", debugState: chat)
            } else if let tools, let open, open.tool.draws {
                PictureMarkPage(open: open, tools: tools, marks: marks) { _, _, _ in }
            } else if let tools {
                ChatFileViewer(files: [PictureToolsStandIn.file], index: 0, load: { _ in PictureToolsStandIn.picture() }, close: {},
                               pictures: tools, attach: { _, _, _ in }, ask: { _ in })
                    .sheet(item: $open) { PictureToolDrawer(open: $0, tools: tools) { _ in } }
            } else {
                Color.clear.kScreen()
            }
        }
        .task { await fill() }
    }

    private var tool: PictureTool? {
        PictureTool.allCases.first { state == $0.rawValue || state.hasPrefix($0.rawValue + "-") }
    }

    /// A loop drawn round the sun.
    private func ring(_ step: Int) -> CGPoint {
        let turn = Double(step) / 40 * 2 * Double.pi
        return CGPoint(x: 435 + 90 * cos(turn), y: 182 + 90 * sin(turn))
    }

    private var marks: PictureMarks {
        if state == "markup" {
            return PictureMarks(strokes: [(0...40).map(ring)])
        }
        return state == "erase-start" ? PictureMarks() : PictureMarks(box: CGRect(x: 350, y: 110, width: 170, height: 150))
    }

    private func fill() async {
        let data = PictureToolsStandIn.picture()
        if state.hasPrefix("chat") {
            // The desktop answers slowly enough to press Cancel.
            stand.pace = .seconds(1)
            if state == "chat-off" { stand.features = nil }
            if state == "chat-refused" { stand.refusal = "The background is not one plain colour, so it was left as it is. This tool removes plain backgrounds only." }
            let one = ChatStore.shared.modelChat("debug-pictures")
            one.pictures.standIn = stand.desk
            chat = one
            try? await Task.sleep(for: .seconds(1))
            ChatStore.shared.debugSetRun("debug-pictures", RunState(turnID: "debug-pictures", prompt: "Draw the shop window",
                text: "Here is the window.\n\n![Shop window](\(PictureToolsStandIn.source))", status: .done))
            one.screenChanged(open: true, visible: true)
            return
        }
        let made = await stand.tools()
        tools = made
        guard let tool, let url = FileCache.temporaryURL(for: PictureToolsStandIn.file, data: data) else { return }
        if state.hasSuffix("-failed") {
            stand.asks = false
            stand.refusal = "The background is not one plain colour, so it was left as it is. This tool removes plain backgrounds only."
        }
        if state.hasSuffix("-working") {
            stand.asks = false
            stand.pace = .seconds(600)
        }
        open = PictureToolOpen(tool: tool, file: PictureToolsStandIn.file, url: url)
        if state == "erase-asking" {
            try? await Task.sleep(for: .seconds(1))
            made.start(.erase, on: PictureToolsStandIn.file, fields: ["box": [350.0, 110, 520, 260]]) { _ in }
        }
    }
}

// MARK: - Checks

enum PictureToolsChecks {
    private static let file = PictureToolsStandIn.file

    private static func asked(_ tools: PictureTools) async -> Bool {
        await waitUntil(3) { if case .asking = tools.phase { true } else { false } }
    }

    static func run() async -> [CheckOutcome] {
        _ = PictureToolsStandIn.picture()
        return await runChecks([
            ("tools.by-flag", {
                let desk = PictureToolsStandIn(), tools = await desk.tools()
                try expect(tools.tools(for: file) == PictureTool.allCases, "all on gave \(tools.tools(for: file))")
                for (features, want) in [
                    (PictureFeaturesDTO(replyMedia: true, tools: true, cutout: false), [PictureTool.markup, .comment, .resize]),
                    (PictureFeaturesDTO(replyMedia: true, tools: false, cutout: true), [.removeBackground, .erase]),
                    (PictureFeaturesDTO(replyMedia: true), []),
                    (PictureFeaturesDTO(replyMedia: false, tools: true, cutout: true), []),
                ] {
                    desk.features = features
                    await tools.refresh()
                    try expect(tools.tools(for: file) == want, "\(features) gave \(tools.tools(for: file))")
                }
                return "each tool follows its own switch, and the replies' switch"
            }),
            ("tools.old-desktop", {
                let desk = PictureToolsStandIn(), tools = await desk.tools()
                desk.features = nil
                await tools.refresh()
                try expect(tools.tools(for: file).isEmpty, "shown on a desktop without the route")
                tools.start(.erase, on: file, fields: ["box": [0.0, 0, 9, 9]]) { _ in }
                try expect(desk.started.isEmpty && tools.phase == .idle, "sent anyway")
                return "a 404 hides every tool"
            }),
            ("tools.own-pictures", {
                let tools = await PictureToolsStandIn().tools()
                let others = [
                    ChatFile(id: "/chat-files/ab12", name: "Mine.png", kind: .image),
                    ChatFile(id: "/generated-files/a.pdf", name: "a.pdf", kind: .pdf),
                    ChatFile(id: "/generated-images/clip.mp4", name: "clip.mp4", kind: .video),
                    ChatFile(id: "/generated-images/gone.png", name: "gone.png", kind: .image, missing: true),
                    ChatFile(id: "https://example.com/generated-images/a.png", name: "a.png", kind: .image),
                ]
                for other in others { try expect(tools.tools(for: other).isEmpty, "shown on \(other.id)") }
                tools.chat = { nil }
                try expect(tools.tools(for: file).isEmpty, "shown in a chat that is not on the desktop")
                return "only pictures this chat made"
            }),
            ("erase.box", {
                let drawn = CGSize(width: 320, height: 240), pixels = CGSize(width: 1280, height: 960)
                let a = PictureMath.point(CGPoint(x: 200, y: 180), drawn: drawn, pixels: pixels)
                let b = PictureMath.point(CGPoint(x: 100, y: -40), drawn: drawn, pixels: pixels)
                guard let box = PictureMath.box(a, b) else { throw CheckFailed("no box") }
                try expect(PictureMath.edges(box) == [400, 0, 800, 720], "\(PictureMath.edges(box))")
                try expect(PictureMath.box(a, CGPoint(x: a.x + 3, y: a.y + 90)) == nil, "a tap made a box")
                let fit = PictureMath.fit(pixels, in: CGSize(width: 320, height: 500))
                try expect(fit == CGRect(x: 0, y: 130, width: 320, height: 240), "\(fit)")
                return "in the picture's own pixels, kept inside it"
            }),
            ("resize.sizes", {
                let pixels = CGSize(width: 1600, height: 900)
                try expect(PictureMath.linkedHeight(width: 800, pixels: pixels) == 450, "height")
                try expect(PictureMath.linkedWidth(height: 90, pixels: pixels) == 160, "width")
                try expect(PictureMath.linkedHeight(width: 1, pixels: pixels) == 1, "never under 1")
                try expect(PictureMath.refusal(width: 1, height: 8000) == nil, "1 and 8000 are fine")
                for (width, height) in [(0, 10), (10, 8001), (nil, 10)] as [(Int?, Int?)] {
                    try expect(PictureMath.refusal(width: width, height: height) == "Use a size from 1 to 8000 pixels.", "took \(String(describing: width))")
                }
                return "keeps the shape; 1 to 8000"
            }),
            ("run.asks-first", {
                let desk = PictureToolsStandIn(), tools = await desk.tools()
                var made: PictureResultDTO?
                tools.start(.resize, on: file, fields: ["width": 320, "height": 240]) { made = $0 }
                try expect(await asked(tools), "it never asked: \(tools.phase)")
                try expect(desk.copies.isEmpty && made == nil, "made before the answer")
                try expect(desk.started[0].path == "/api/chat/media/chat-1/edit", desk.started[0].path)
                try expect(Set(desk.started[0].body.keys) == ["tool", "url", "width", "height"], "sent \(desk.started[0].body.keys)")
                await tools.answer(allow: true)
                try expect(await waitUntil(3) { made != nil }, "nothing came: \(tools.phase)")
                try expect(desk.answers == ["once"], "answered \(desk.answers)")
                try expect(tools.phase == .idle && made?.name == "shop-window-resized.png", "\(tools.phase)")
                return "asked, allowed once, one copy"
            }),
            ("run.placed", {
                let desk = PictureToolsStandIn(), tools = await desk.tools()
                desk.asks = false
                let after = ChatFile(id: "/generated-files/b.pdf", name: "b.pdf", kind: .pdf)
                for tool in [PictureTool.removeBackground, .erase] {
                    var made = false
                    tools.start(tool, on: file, fields: tool == .erase ? ["box": [1.0, 1, 90, 90]] : [:]) { _ in made = true }
                    try expect(await waitUntil(3) { made }, "\(tool) did not finish")
                }
                let names = tools.placed([file, after]).map(\.name)
                try expect(names == ["shop-window.png", "shop-window-cut-out.png", "shop-window-erased.png", "b.pdf"], "\(names)")
                try expect(tools.placed(tools.placed([file, after])).count == 4, "placed twice")
                let copy = tools.placed([file])[1]
                try expect(tools.tools(for: copy) == PictureTool.allCases, "a copy has no tools")
                return "after its source, the source still there"
            }),
            ("run.cancel", {
                let desk = PictureToolsStandIn(), tools = await desk.tools()
                var made = false
                tools.start(.removeBackground, on: file) { _ in made = true }
                try expect(await asked(tools), "it never asked")
                tools.cancel()
                try expect(tools.phase == .idle, "still \(tools.phase)")
                try expect(await waitUntil(3) { desk.ended == 1 }, "the request stayed open")
                try await Task.sleep(for: .milliseconds(120))
                try expect(!made && desk.copies.isEmpty && !desk.answers.contains("once"), "made anyway")
                // While it works.
                desk.asks = false
                desk.pace = .milliseconds(300)
                tools.start(.removeBackground, on: file) { _ in made = true }
                try await Task.sleep(for: .milliseconds(60))
                tools.cancel()
                try await Task.sleep(for: .milliseconds(800))
                try expect(!made && desk.copies.isEmpty && tools.phase == .idle, "finished after Cancel")
                return "nothing made, the request closed"
            }),
            ("run.once", {
                let desk = PictureToolsStandIn(), tools = await desk.tools()
                tools.start(.removeBackground, on: file) { _ in }
                tools.start(.removeBackground, on: file) { _ in }
                try expect(await asked(tools), "it never asked")
                tools.start(.resize, on: file, fields: ["width": 9, "height": 9]) { _ in }
                try expect(desk.started.count == 1, "started \(desk.started.count)")
                tools.cancel()
                return "one tool at a time"
            }),
            ("run.refused", {
                let desk = PictureToolsStandIn(), tools = await desk.tools()
                desk.asks = false
                desk.refusal = "Mark the area to erase first."
                tools.start(.erase, on: file, fields: ["box": [0.0, 0, 1, 1]]) { _ in }
                try expect(await waitUntil(3) { tools.phase == .failed("Mark the area to erase first.") }, "\(tools.phase)")
                desk.startError = .server(status: 409, detail: "Another picture tool is waiting for your answer.")
                tools.start(.erase, on: file, fields: ["box": [0.0, 0, 9, 9]]) { _ in }
                try expect(await waitUntil(3) { tools.phase == .failed("Another picture tool is waiting for your answer.") }, "\(tools.phase)")
                return "the desktop's own words"
            }),
            ("run.not-allowed-here", {
                let desk = PictureToolsStandIn(), tools = await desk.tools()
                desk.answerError = .server(status: 404, detail: "request not found")
                tools.start(.removeBackground, on: file) { _ in }
                try expect(await asked(tools), "it never asked")
                await tools.answer(allow: true)
                try expect(tools.phase == .failed("That question is no longer waiting. Try again."), "\(tools.phase)")
                desk.answerError = .offline("Your desktop did not answer.")
                tools.start(.removeBackground, on: file) { _ in }
                try expect(await asked(tools), "it never asked again")
                await tools.answer(allow: true)
                try expect(await asked(tools), "a lost answer closed the question: \(tools.phase)")
                tools.cancel()
                return "a lost answer can be given again"
            }),
            ("run.lost", {
                let desk = PictureToolsStandIn(), tools = await desk.tools()
                desk.asks = false
                desk.losesAnswer = true
                var made: PictureResultDTO?
                tools.start(.removeBackground, on: file) { made = $0 }
                try expect(await waitUntil(3) { made != nil }, "made, yet it says \(tools.phase)")
                try expect(tools.copies.count == 1 && tools.phase == .idle, "\(tools.copies.count) copies")
                return "the copy is found when the answer was lost"
            }),
            ("marks.sent", {
                let desk = PictureToolsStandIn(), tools = await desk.tools()
                desk.asks = false
                guard let picture = UIImage(data: PictureToolsStandIn.picture()) else { throw CheckFailed("no picture") }
                let marks = PictureMarks(box: CGRect(x: 100, y: 100, width: 200, height: 120))
                let pixels = CGSize(width: picture.size.width * picture.scale, height: picture.size.height * picture.scale)
                guard let png = marks.drawn(on: picture, pixels: pixels, color: Palette.gold), let back = UIImage(data: png) else { throw CheckFailed("no PNG") }
                try expect(back.size == pixels, "drawn at \(back.size)")
                try expect(png.starts(with: [0x89, 0x50, 0x4E, 0x47]), "not a PNG")
                try expect(png != picture.pngData(), "nothing was drawn")
                var made: PictureResultDTO?
                tools.start(.comment, on: file, fields: ["image": "data:image/png;base64,AAAA", "label": "x", "note": "Make it blue"]) { made = $0 }
                try expect(await waitUntil(3) { made != nil }, "\(tools.phase)")
                try expect(desk.started[0].path.hasSuffix("/marks") && made?.id == "att-1", "\(desk.started[0].path)")
                try expect(tools.copies.isEmpty, "a marked picture counted as a copy")
                let label = PictureMath.label("shop-window_2.png", .comment)
                try expect(label == "Shop window 2 · the area you marked", label)
                return label
            }),
            ("marks.on-message", {
                let tray = AttachmentTray { _, _ in throw ChatFailure("Uploaded again.") }
                try expect(tray.addReady(name: "marked.png", picture: Data([1]), remoteID: "att-1"), "not taken")
                try expect(tray.takeForSend()?.map(\.remoteID) == ["att-1"], "not sent with the message")
                return "goes as it is, not uploaded again"
            }),
        ])
    }
}
#endif
