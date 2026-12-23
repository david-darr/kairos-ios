import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import UIKit

// The full-screen viewer's picture tools, as the desktop has them (services/chat_media_edits.py): Remove background,
// Erase and Resize make a new picture on the desktop and leave the original as it is; Mark up and Comment put the
// marked picture on the message being written. Each one asks through the desktop's own approval before it does anything,
// and closing the request stops it. No model and no outside service is used by any of them.

nonisolated enum PictureTool: String, CaseIterable, Identifiable, Sendable {
    case markup, comment
    case removeBackground = "remove_background"
    case erase, resize

    var id: String { rawValue }
    var title: String {
        switch self {
        case .markup: "Mark up"
        case .comment: "Comment"
        case .removeBackground: "Remove background"
        case .erase: "Erase"
        case .resize: "Resize"
        }
    }
    var symbol: String {
        switch self {
        case .markup: "pencil.tip"
        case .comment: "text.bubble"
        case .removeBackground: "scissors"
        case .erase: "eraser"
        case .resize: "arrow.up.left.and.arrow.down.right"
        }
    }
    /// It is drawn on the picture first.
    var draws: Bool { self == .markup || self == .comment || self == .erase }
    /// It ends as a picture on the message, not as a copy in the chat.
    var attaches: Bool { self == .markup || self == .comment }
}

// MARK: - What the desktop sends

/// GET /api/chat/media/features. A desktop without the route has none of it.
nonisolated struct PictureFeaturesDTO: Decodable, Sendable, Equatable {
    var replyMedia: Bool?
    var tools: Bool?
    var cutout: Bool?

    func has(_ tool: PictureTool) -> Bool {
        guard replyMedia == true else { return false }
        switch tool {
        case .removeBackground, .erase: return cutout == true
        case .markup, .comment, .resize: return tools == true
        }
    }
}

/// A picture a tool made in this chat, and the one it was made from.
nonisolated struct PictureCopyDTO: Decodable, Sendable, Hashable {
    var source: String?
    var url: String?
    var name: String?
    var tool: String?
    var at: Double?
}
nonisolated struct PictureCopiesDTO: Decodable, Sendable { var copies: [PictureCopyDTO]? }

/// What a finished tool answers: a copy, or the marked picture waiting to go with the next message.
nonisolated struct PictureResultDTO: Decodable, Sendable, Hashable {
    var source: String?
    var url: String?
    var name: String?
    var tool: String?
    var at: Double?
    var id: String?
    var filename: String?
}

/// One line of the approval stream: what it asks, then what it made or why not.
nonisolated struct PicturePacketDTO: Decodable, Sendable {
    var permission: ChatPermissionDTO?
    var status: PictureResultDTO?
    var error: String?
    var finished = false

    private enum CodingKeys: String, CodingKey { case permission, status, error }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        permission = try? box.decodeIfPresent(ChatPermissionDTO.self, forKey: .permission)
        status = try? box.decodeIfPresent(PictureResultDTO.self, forKey: .status)
        error = try? box.decodeIfPresent(String.self, forKey: .error)
        finished = box.contains(.status)
    }
}

/// The desktop's picture routes, so the checks and the tap tests can answer for them.
struct PictureDesk {
    var features: () async throws -> PictureFeaturesDTO?
    var copies: (_ chat: String) async throws -> [PictureCopyDTO]
    /// The stream's lines. Ending it early stops the tool on the desktop.
    var start: (_ path: String, _ body: [String: Any]) async throws -> AsyncThrowingStream<String, Error>
    var answer: (_ request: String, _ choice: String) async throws -> Void

    static func live(_ client: APIClient) -> PictureDesk {
        PictureDesk(
            features: { try await APIClient.unlessMissing { try await client.get("/api/chat/media/features") } },
            copies: { chat in
                let answer: PictureCopiesDTO? = try await APIClient.unlessMissing {
                    try await client.get("/api/chat/media/\(PictureTools.part(chat))/copies")
                }
                return answer?.copies ?? []
            },
            start: { path, body in
                let bytes = try await client.deskForgeApprovalStream(path, json: body)
                return AsyncThrowingStream { lines in
                    let reading = Task {
                        do {
                            for try await line in bytes.lines { lines.yield(line) }
                            lines.finish()
                        } catch {
                            lines.finish(throwing: error)
                        }
                    }
                    lines.onTermination = { _ in
                        reading.cancel()
                        bytes.task.cancel()
                    }
                }
            },
            answer: { request, choice in _ = try await client.permissionAnswer(request, choice: choice) })
    }
}

// MARK: - A chat's tools

/// Which tools this chat's pictures have, the copies made so far, and the one tool that is running.
@Observable
final class PictureTools {
    enum Phase: Equatable {
        case idle
        /// Sent; the desktop has not asked yet.
        case waiting
        case asking(ChatPermissionDTO)
        case answering
        /// Allowed; the desktop is making it.
        case working
        case failed(String)
    }

    private(set) var features = PictureFeaturesDTO()
    private(set) var copies: [PictureCopyDTO] = []
    private(set) var phase: Phase = .idle
    /// The chat on the desktop. nil for a sample chat, which has no tools.
    @ObservationIgnored var chat: () -> String? = { nil }
    @ObservationIgnored var standIn: PictureDesk?
    @ObservationIgnored private var running: Task<Void, Never>?
    /// Which run is the newest: a late line of an earlier one changes nothing.
    @ObservationIgnored private var run = 0

    static let stopped = "The picture tool stopped before it finished."

    private var desk: PictureDesk? { standIn ?? Connection.shared.client.map(PictureDesk.live) }

    var busy: Bool {
        switch phase {
        case .idle, .failed: false
        default: true
        }
    }

    /// One path piece, so an id can never reach another route.
    nonisolated static func part(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-_."))) ?? ""
    }

    /// A picture the chat made. The desktop's tools take no other file.
    nonisolated static func isOwn(_ file: ChatFile) -> Bool {
        file.kind == .image && file.sampleLook == nil && !file.missing && file.id.hasPrefix("/generated-images/")
    }

    func tools(for file: ChatFile) -> [PictureTool] {
        guard chat() != nil, Self.isOwn(file) else { return [] }
        return PictureTool.allCases.filter(features.has)
    }

    func refresh() async {
        guard let id = chat(), let desk else { return }
        do {
            guard let read = try await desk.features(), id == chat() else {
                features = PictureFeaturesDTO()
                return
            }
            features = read
        } catch {
            // Not reached: what is known stays.
            return
        }
        await readCopies()
    }

    private func readCopies() async {
        guard features.replyMedia == true, let id = chat(), let desk, let read = try? await desk.copies(id), id == chat() else { return }
        copies = read
    }

    /// The files with each copy right after the picture it was made from.
    func placed(_ files: [ChatFile]) -> [ChatFile] {
        guard features.replyMedia == true, !copies.isEmpty else { return files }
        var seen = Set(files.map(\.id))
        var result: [ChatFile] = []
        func add(_ file: ChatFile) {
            result.append(file)
            for copy in copies where copy.source == file.id {
                guard let url = copy.url, url.hasPrefix("/generated-images/"), seen.insert(url).inserted else { continue }
                add(ChatFile(id: url, name: copy.name ?? String(url.split(separator: "/").last ?? "Picture"), kind: .image))
            }
        }
        for file in files { add(file) }
        return result
    }

    // MARK: Running one

    /// Start a tool on a picture. `done` is called once, with what the desktop made.
    func start(_ tool: PictureTool, on file: ChatFile, fields: [String: Any] = [:], done: @escaping (PictureResultDTO) -> Void) {
        guard !busy, tools(for: file).contains(tool), let id = chat(), let desk else { return }
        run += 1
        let mine = run
        phase = .waiting
        let path = "/api/chat/media/\(Self.part(id))/\(tool.attaches ? "marks" : "edit")"
        let body = fields.merging(["tool": tool.rawValue, "url": file.id]) { _, ours in ours }
        let before = Set(copies.compactMap(\.url))
        running = Task {
            let end = await read(desk, path, body, mine)
            guard mine == run else { return }
            switch end {
            case .made(let result):
                if !tool.attaches, let url = result.url, !copies.contains(where: { $0.url == url }) {
                    copies.append(PictureCopyDTO(source: result.source ?? file.id, url: url, name: result.name, tool: result.tool, at: result.at))
                }
                phase = .idle
                done(result)
            case .refused(let words):
                phase = .failed(words)
            case .lost(let words):
                // The answer was lost, but the copy may have been made.
                if !tool.attaches {
                    await readCopies()
                    guard mine == run else { return }
                    if let copy = copies.first(where: { $0.source == file.id && $0.tool == tool.rawValue && !before.contains($0.url ?? "") }) {
                        phase = .idle
                        done(PictureResultDTO(source: copy.source, url: copy.url, name: copy.name, tool: copy.tool, at: copy.at))
                        return
                    }
                }
                phase = .failed(words)
            }
        }
    }

    private enum End { case made(PictureResultDTO), refused(String), lost(String) }

    private func read(_ desk: PictureDesk, _ path: String, _ body: [String: Any], _ mine: Int) async -> End {
        do {
            for try await line in try await desk.start(path, body) {
                guard mine == run else { return .lost("") }
                guard let payload = LiveEventStream.payload(of: line),
                      let packet = try? KJSON.decode(PicturePacketDTO.self, from: Data(payload.utf8)) else { continue }
                if let error = packet.error { return .refused(error) }
                if packet.finished {
                    guard let result = packet.status, result.url != nil || result.id != nil else { return .lost(Self.stopped) }
                    return .made(result)
                }
                if let request = packet.permission, request.id != nil { phase = .asking(request) }
            }
            return .lost(Self.stopped)
        } catch let error as APIError {
            if case .server(let status, _) = error, (400..<500).contains(status) { return .refused(error.plain) }
            return .lost(error.plain)
        } catch {
            return .lost(Self.stopped)
        }
    }

    /// Answer the desktop's question, for this one time only.
    func answer(allow: Bool) async {
        guard case .asking(let request) = phase, let id = request.id, let desk,
              let choice = DeskForgeLive.onceChoice(request, allow: allow) else { return }
        let mine = run
        phase = .answering
        do {
            try await desk.answer(id, choice)
            if mine == run, phase == .answering { phase = .working }
        } catch {
            guard mine == run, phase == .answering else { return }
            if case APIError.server(404, _) = error {
                let mayAnswer = standIn != nil || Connection.shared.desktop?.isAdmin != false
                stop()
                phase = .failed(mayAnswer ? "That question is no longer waiting. Try again."
                                : "Your desktop does not let this account approve picture tools yet.")
            } else {
                phase = .asking(request)
                ActionNotices.shared.show(APIError.plain(error), failed: true)
            }
        }
    }

    /// Cancel: say no when it is asking, and close the request, which stops the tool on the desktop.
    func cancel() {
        if case .asking(let request) = phase, let id = request.id, let desk, let no = DeskForgeLive.onceChoice(request, allow: false) {
            Task { try? await desk.answer(id, no) }
        }
        let made = phase == .working
        stop()
        // Cancelled as it finished: the copy is there after all.
        if made { Task { await readCopies() } }
    }

    private func stop() {
        run += 1
        running?.cancel()
        running = nil
        phase = .idle
    }
}

// MARK: - Sizes and marks

nonisolated enum PictureMath {
    static let side = 8000

    /// The picture's own size, the right way up.
    static func pixels(_ url: URL) -> CGSize? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (facts[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let height = (facts[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue, width > 0, height > 0 else { return nil }
        // Orientations 5 to 8 lie on their side.
        let turned = ((facts[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1) >= 5
        return turned ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }

    /// Where the whole picture sits in a space.
    static func fit(_ picture: CGSize, in space: CGSize) -> CGRect {
        guard picture.width > 0, picture.height > 0, space.width > 0, space.height > 0 else { return .zero }
        let scale = min(space.width / picture.width, space.height / picture.height)
        let size = CGSize(width: picture.width * scale, height: picture.height * scale)
        return CGRect(x: (space.width - size.width) / 2, y: (space.height - size.height) / 2, width: size.width, height: size.height)
    }

    /// A finger's place in the picture's own pixels, kept inside it.
    static func point(_ at: CGPoint, drawn: CGSize, pixels: CGSize) -> CGPoint {
        guard drawn.width > 0, drawn.height > 0 else { return .zero }
        return CGPoint(x: min(max(0, at.x / drawn.width), 1) * pixels.width, y: min(max(0, at.y / drawn.height), 1) * pixels.height)
    }

    /// The box between two points. nil under 4 pixels: that was a tap.
    static func box(_ a: CGPoint, _ b: CGPoint) -> CGRect? {
        let box = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
        return box.width < 4 || box.height < 4 ? nil : box
    }

    /// [left, top, right, bottom], as the desktop takes it.
    static func edges(_ box: CGRect) -> [Double] { [box.minX, box.minY, box.maxX, box.maxY].map(Double.init) }

    /// The other side when the picture keeps its shape.
    static func linkedHeight(width: Int, pixels: CGSize) -> Int { max(1, Int((Double(width) * pixels.height / pixels.width).rounded())) }
    static func linkedWidth(height: Int, pixels: CGSize) -> Int { max(1, Int((Double(height) * pixels.width / pixels.height).rounded())) }

    static func refusal(width: Int?, height: Int?) -> String? {
        guard let width, let height, (1...side).contains(width), (1...side).contains(height) else { return "Use a size from 1 to 8000 pixels." }
        return nil
    }

    static func line(_ pixels: CGSize) -> CGFloat { max(3, (max(pixels.width, pixels.height) / 240).rounded()) }

    /// "Shop window · your marks": what the marked picture is called on the message.
    static func label(_ name: String, _ tool: PictureTool) -> String {
        var base = name.replacingOccurrences(of: #"\.[A-Za-z0-9]{1,8}$"#, with: "", options: .regularExpression)
        base = base.replacingOccurrences(of: "[-_]+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        if base.isEmpty { base = "Picture" }
        base = base.prefix(1).uppercased() + base.dropFirst()
        switch tool {
        case .markup: return base + " · your marks"
        case .comment: return base + " · the area you marked"
        default: return base
        }
    }
}

/// What was drawn on a picture, in its own pixels.
nonisolated struct PictureMarks: Equatable, Sendable {
    var strokes: [[CGPoint]] = []
    var box: CGRect?
    var isEmpty: Bool { strokes.isEmpty && box == nil }

    /// The marks at a size, for the screen and for the picture that is sent.
    func path(scale: CGFloat, corner: CGFloat) -> Path {
        Path { path in
            for stroke in strokes {
                guard let first = stroke.first else { continue }
                path.move(to: CGPoint(x: first.x * scale, y: first.y * scale))
                // A tap is a dot.
                if stroke.count == 1 { path.addLine(to: CGPoint(x: first.x * scale + 0.1, y: first.y * scale)) }
                for point in stroke.dropFirst() { path.addLine(to: CGPoint(x: point.x * scale, y: point.y * scale)) }
            }
            if let box {
                path.addRoundedRect(in: CGRect(x: box.minX * scale, y: box.minY * scale, width: box.width * scale, height: box.height * scale),
                                    cornerSize: CGSize(width: corner, height: corner))
            }
        }
    }

    static func style(_ line: CGFloat, box: Bool) -> StrokeStyle {
        box ? StrokeStyle(lineWidth: max(1.5, line * 0.6), dash: [line * 2.2, line * 1.6])
            : StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round)
    }

    /// The picture with the marks on it, as a PNG the desktop takes (20 MB at most). It is a picture for the message, so a
    /// very large one is drawn smaller; the original is not touched.
    @MainActor func drawn(on picture: UIImage, pixels: CGSize, color: Color, limit: Int = 20 * 1024 * 1024) -> Data? {
        var size = CGSize(width: picture.size.width * picture.scale, height: picture.size.height * picture.scale)
        guard size.width > 0, pixels.width > 0 else { return nil }
        for _ in 0..<4 {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let scale = size.width / pixels.width
            let line = PictureMath.line(size)
            let data = UIGraphicsImageRenderer(size: size, format: format).pngData { context in
                picture.draw(in: CGRect(origin: .zero, size: size))
                let style = Self.style(line, box: box != nil)
                let cg = context.cgContext
                cg.setStrokeColor(UIColor(color).cgColor)
                cg.addPath(path(scale: scale, corner: line * 2).strokedPath(style).cgPath)
                cg.setFillColor(UIColor(color).cgColor)
                cg.fillPath()
            }
            if data.count <= limit { return data }
            size = CGSize(width: (size.width * 0.7).rounded(), height: (size.height * 0.7).rounded())
        }
        return nil
    }
}
