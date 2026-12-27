#if DEBUG
import AVFoundation
import SwiftUI
import UIKit

/// What a made-up app returned, for pictures and checks: posters, a clip, a tune, files, and every state. Nothing is real.
nonisolated enum AppResultSamples {
    static let chat = "s-apps", long = "s-apps-long", words = "s-apps-words"

    // MARK: Records

    private static let app: [String: Any] = ["product": "pixel", "name": "Pixel", "color": "#26262B", "account": "Studio North", "kind": "remote"]
    private static let link: [[String: Any]] = [["title": "Winter market", "url": "https://pixel.example/w/winter-market", "host": "pixel.example"]]

    static func record(_ id: String, _ extra: [String: Any] = [:]) -> [String: Any] {
        ["v": 1, "id": id, "tool": "mcp__Pixel__make", "at": 1_794_300_010.0, "app": app, "action": "Made", "state": "done", "text": "", "media": [Any](), "links": link]
            .merging(extra) { $1 }
    }

    static func media(_ id: String, _ kind: String, _ name: String, size: Int = 2_300_000, _ extra: [String: Any] = [:]) -> [String: Any] {
        ["key": id, "id": id, "kind": kind, "name": name, "mime": "", "size": size, "state": "ready", "url": "/chat-files/\(id)"].merging(extra) { $1 }
    }

    static func posters(_ start: String, _ count: Int = 3, sized: Bool = true) -> [[String: Any]] {
        (1...count).map { media("\(start)\($0)", "image", "Winter market \($0).png", sized ? ["width": 1080, "height": 1350] : [:]) }
    }

    static var clip: [String: Any] { media("video1", "video", "Slow snow.mp4", ["width": 1280, "height": 720]) }
    static var tune: [String: Any] { media("sound1", "audio", "Market tune.wav", size: 264_644) }

    /// The states of a call that did not simply end well.
    static var states: [[String: Any]] {
        [record("ar_out", ["need": "sign_in", "makes": true]),
         record("ar_none", ["need": "connect", "makes": true, "app": app.merging(["account": ""]) { $1 }]),
         record("ar_fail", ["state": "failed", "makes": true, "text": "Pixel refused the prompt. No credits were used."]),
         record("ar_unsure", ["state": "uncertain", "makes": true, "job": ["id": "j1", "state": "uncertain"]])]
    }

    static var files: [[String: Any]] {
        [record("ar_files", ["media": [media("paper1", "file", "Market poster, print.pdf", size: 4_194_304),
                                       media("big", "video", "Market clip, full size.mov", size: 3_221_225_472, ["state": "refused", "reason": "too_large", "url": NSNull()])]])]
    }

    static var stopped: [String: Any] {
        record("ar_stop", ["state": "stopped", "job": ["id": "j2", "state": "stopped"], "expects": ["count": 3, "kind": "image", "ratio": "4:5"], "media": posters("stop", 1)])
    }

    static func working(counts: Bool, since: Double) -> [String: Any] {
        record("ar_work", ["state": "running", "at": since, "expects": ["count": 3, "kind": "image", "ratio": "4:5"],
                           "progress": counts ? ["value": 1, "total": 3] : NSNull(), "media": counts ? posters("work", 1) : [Any]()])
    }

    static func list(_ records: [[String: Any]]) -> [AppResult] {
        guard let data = try? JSONSerialization.data(withJSONObject: records) else { return [] }
        return AppResult.list(try? KJSON.decode(JSONValue.self, from: data))
    }

    static func packet(_ type: String, _ record: [String: Any], chat: String, turn: String) -> Data {
        (try? JSONSerialization.data(withJSONObject: ["type": type, "sessionId": chat, "turnId": turn, "runId": turn, "revision": 3, "value": record])) ?? Data()
    }

    // MARK: The chat on the made-up desktop

    private static func message(_ role: String, _ words: String, _ at: Int, _ results: [[String: Any]] = []) -> [String: Any] {
        ["role": role, "content": words, "ts": 1_794_300_000.0 + Double(at), "status": "complete", "run_id": "run_\(at)"].merging(results.isEmpty ? [:] : ["app_results": results]) { $1 }
    }

    private static var talk: [[String: Any]] {
        [message("user", "Make three posters for the winter market.", 0),
         message("assistant", "Three posters. The first has the most room for the date.", 1, [record("ar_posters", ["media": posters("poster"), "cost": ["amount": 6, "unit": "credits"]])]),
         message("user", "Make a clip from the first one.", 2),
         message("assistant", "Four seconds of slow snow.", 3, [record("ar_clip", ["media": [clip]])]),
         message("user", "And a short tune.", 4),
         message("assistant", "Here it is.", 5, [record("ar_tune", ["media": [tune], "cost": ["amount": 1, "unit": "credits"]])]),
         message("user", "I need one for print too.", 6),
         message("assistant", "The poster for print is here. The full clip was too large.", 7, files),
         message("user", "Make another clip.", 8),
         message("assistant", "Pixel did not answer.", 9, [states[3]])]
    }

    /// Thirty replies that each brought three posters, every third one a clip, and in between a tune.
    private static var longTalk: [[String: Any]] {
        (0..<30).flatMap { number -> [[String: Any]] in
            var media = posters("long\(number)-")
            if number % 3 == 1 { media.append(clip.merging(["key": "clip\(number)"]) { $1 }) }
            if number % 3 == 2 { media.append(tune.merging(["key": "tune\(number)"]) { $1 }) }
            return [message("user", "Make set \(number + 1) for the winter market.", number * 2),
                    message("assistant", "Set \(number + 1) is ready.", number * 2 + 1, [record("ar_long\(number)", ["media": media])])]
        }
    }

    /// As long on the screen as `longTalk` (22,000 points), with words only: what scrolling that far costs without any
    /// picture. A shorter one is at its top before the swipes are done and then costs nothing; the test looks at the way.
    private static var wordTalk: [[String: Any]] {
        (0..<30).flatMap { number -> [[String: Any]] in
            let part = "The market opens at nine and the lights go on at dusk. Every stall brings its own table, and the harbour keeps the pier free of snow."
            return [message("user", "Make set \(number + 1) for the winter market.", number * 2),
                    message("assistant", (["Set \(number + 1) is ready."] + Array(repeating: part, count: number % 3 == 0 ? 7 : 6)).joined(separator: "\n\n"), number * 2 + 1)]
        }
    }

    /// Every file of the long chat, laid where the app keeps a chat's files, so a measurement holds no drawing of samples.
    /// `seen`: with the copies the app makes when a picture is first shown, as in a chat that was opened before.
    static func layLong(seen: Bool) async {
        let files = longTalk.flatMap { list($0["app_results"] as? [[String: Any]] ?? []) }.flatMap(\.media).map(\.file)
        for file in files {
            let place = await FileCache.place(for: file)
            await Task.detached {
                autoreleasepool {
                    if let data = AppResultSamples.file(file.id)?.data { try? data.write(to: place, options: .atomic) }
                    if seen, file.kind == .image { AppResultCopies.make(place, AppResultCopies.sizes) }
                }
            }.value
        }
    }

    /// For the measurements (`-kPlayerFirst YES`): iOS's own player used once on a film and a sound and let go, with nothing
    /// of a chat. What it leaves is what iOS loads for any app that plays something.
    static func playerOnce() async {
        let layer = AVPlayerLayer()
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        layer.frame = CGRect(x: 0, y: 0, width: 2, height: 2)
        window?.layer.addSublayer(layer)
        for name in ["video1.mp4", "sound1.wav"] {
            let place = FileManager.default.temporaryDirectory.appending(path: name)
            guard let data = file("/chat-files/" + name)?.data, (try? data.write(to: place)) != nil else { continue }
            let item = AVPlayerItem(url: place), player = AVPlayer(playerItem: item)
            layer.player = player
            _ = try? await item.asset.load(.duration)
            if name.hasPrefix("sound") { _ = await Task.detached { AppResultWave(place) }.value }
            try? await Task.sleep(for: .seconds(1.5))
            layer.player = nil
            try? FileManager.default.removeItem(at: place)
        }
        layer.removeFromSuperlayer()
    }

    /// The made-up desktop's answer for what is asked here, or nil.
    static func answer(_ method: String, _ url: URL) -> (status: Int, type: String, data: Data)? {
        func json(_ value: Any) -> (status: Int, type: String, data: Data) { (200, "application/json", (try? JSONSerialization.data(withJSONObject: value)) ?? Data()) }
        guard method == "GET" else { return nil }
        switch url.path {
        case "/api/phone/session" where UserDefaults.standard.bool(forKey: "kAppResults"):
            return json(["server": ["features": ["chat_app_results": true]]])
        case "/api/sessions/\(chat)": return json(["id": chat, "title": "Winter market", "updated_at": 1_794_300_020.0, "messages": talk])
        case "/api/sessions/\(long)": return json(["id": long, "title": "Many posters", "updated_at": 1_794_300_020.0, "messages": longTalk])
        case "/api/sessions/\(words)": return json(["id": words, "title": "Many words", "updated_at": 1_794_300_020.0, "messages": wordTalk])
        case "/api/chat/artifacts/content":
            let asked = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "url" }?.value ?? ""
            return file(asked)
        default: return nil
        }
    }

    // MARK: The files

    static func file(_ address: String) -> (status: Int, type: String, data: Data)? {
        guard address.hasPrefix("/chat-files/") else { return nil }
        let id = address.dropFirst("/chat-files/".count)
        if id.hasPrefix("video") { return (200, "video/mp4", MadeUpDesk.film) }
        if id.hasPrefix("sound") { return (200, "audio/wav", tuneData) }
        if id.hasPrefix("paper") { return (200, "application/pdf", paper) }
        return (200, "image/png", poster(id.unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }))
    }

    /// Where a sample file lies on this phone, for the pages that are not a chat.
    static func place(_ file: ChatFile) async throws -> URL {
        guard let data = self.file(file.id)?.data else { throw ChatFailure("There is no such sample.") }
        let url = await FileCache.place(for: file)
        try data.write(to: url, options: .atomic)
        return url
    }

    private static func plain(_ size: CGSize) -> UIGraphicsImageRenderer {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format)
    }

    /// A drawn evening over hills, 1080 by 1350, its colours from the number.
    private static func poster(_ number: Int) -> Data {
        let hue = CGFloat(number % 12) / 12
        return plain(CGSize(width: 1080, height: 1350)).pngData { context in
            let page = context.cgContext
            for band in 0..<18 {
                UIColor(hue: hue, saturation: 0.6, brightness: 0.25 + CGFloat(band) * 0.035, alpha: 1).setFill()
                page.fill(CGRect(x: 0, y: band * 50, width: 1080, height: 50))
            }
            UIColor(hue: 0.12, saturation: 0.35, brightness: 1, alpha: 1).setFill()
            page.fillEllipse(in: CGRect(x: 640, y: 420, width: 220, height: 220))
            UIColor(hue: hue, saturation: 0.55, brightness: 0.22, alpha: 1).setFill()
            page.fillEllipse(in: CGRect(x: -260, y: 640, width: 1000, height: 700))
            page.fillEllipse(in: CGRect(x: 420, y: 700, width: 1000, height: 700))
            UIColor(hue: hue, saturation: 0.6, brightness: 0.12, alpha: 1).setFill()
            page.fill(CGRect(x: 0, y: 1080, width: 1080, height: 270))
            let words: [NSAttributedString.Key: Any] = [.font: UIFont.italicSystemFont(ofSize: 110), .foregroundColor: UIColor.white]
            ("Winter market" as NSString).draw(at: CGPoint(x: 190, y: 110), withAttributes: words)
        }
    }

    private static let paper: Data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 420, height: 595)).pdfData { context in
        context.beginPage()
        ("Winter market, for print" as NSString).draw(at: CGPoint(x: 60, y: 90), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 22)])
    }

    /// Six seconds of soft notes, as a WAV file.
    private static let tuneData: Data = {
        let rate = 22_050, count = rate * 6
        var samples = [Int16](repeating: 0, count: count)
        let notes = [440.0, 523.25, 659.25, 587.33, 523.25, 440.0, 392.0, 440.0]
        for index in 0..<count {
            let at = Double(index) / Double(rate), note = Int(at / 0.75) % notes.count
            let into = at.truncatingRemainder(dividingBy: 0.75)
            samples[index] = Int16(sin(at * notes[note] * 2 * .pi) * exp(-into * 4) * Double(4_000 + note * 2_500))
        }
        var data = Data()
        func add(_ text: String) { data.append(contentsOf: text.utf8) }
        func add(_ number: UInt32) { withUnsafeBytes(of: number.littleEndian) { data.append(contentsOf: $0) } }
        func short(_ number: UInt16) { withUnsafeBytes(of: number.littleEndian) { data.append(contentsOf: $0) } }
        add("RIFF"); add(UInt32(36 + count * 2)); add("WAVEfmt "); add(UInt32(16)); short(1); short(1)
        add(UInt32(rate)); add(UInt32(rate * 2)); short(2); short(16); add("data"); add(UInt32(count * 2))
        samples.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }()
}

// MARK: - Pages for pictures

/// One look of the results, as in a chat: `-kDebugView chat.app-results-<look>`.
struct AppResultPage: View {
    let look: String
    @State private var since = Date().timeIntervalSince1970 - 20

    private var records: [[String: Any]] {
        switch look {
        case "pictures": [AppResultSamples.record("ar_1", ["media": AppResultSamples.posters("poster")])]
        case "one": [AppResultSamples.record("ar_1", ["media": AppResultSamples.posters("poster", 1, sized: false), "cost": ["amount": 2, "unit": "credits"]])]
        case "many": [AppResultSamples.record("ar_1", ["media": AppResultSamples.posters("poster", 7)])]
        case "video": [AppResultSamples.record("ar_1", ["media": [AppResultSamples.clip]]), AppResultSamples.record("ar_2", ["media": [AppResultSamples.tune], "cost": ["amount": 4, "unit": "credits"]])]
        case "files": AppResultSamples.files + [AppResultSamples.stopped]
        case "working": [AppResultSamples.working(counts: false, since: since)]
        case "counting": [AppResultSamples.working(counts: true, since: since)]
        default: AppResultSamples.states
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Three posters. The first has the most room for the date.").font(KFont.ui(17)).foregroundStyle(Palette.ink)
                AppResultList(results: AppResult.shown(AppResultSamples.list(records)), live: look == "working" || look == "counting", thumbChat: nil,
                              fetch: AppResultSamples.place) { _ in }
            }
            .padding(16)
        }
        .kScreen()
    }
}

/// The chat with everything in it, on the made-up desktop (`-kMadeUpDesk YES`; its switch is `-kAppResults YES`). With
/// `-kCost YES` a line says what the app has used, for the measurements, and the chat can be closed and opened again.
struct AppResultChat: View {
    let chat: String
    /// `-kClosed YES`: nothing is opened before the first press.
    @State private var shown = !UserDefaults.standard.bool(forKey: "kClosed")
    @State private var times = 0
    @State private var line = "not measured"
    @State private var ready = false
    @State private var frames = AppResultFrames()
    private let costs = UserDefaults.standard.bool(forKey: "kCost")

    var body: some View {
        ZStack(alignment: .trailing) {
            if ready, shown { ModelChatView(chatID: chat) } else { Palette.ground.ignoresSafeArea() }
            if costs, ready {
                VStack(alignment: .trailing, spacing: 6) {
                    ForEach(["Measure", "Shut", "Five", "Alone", "Scroll"], id: \.self) { name in
                        Button { press(name) } label: {
                            Text(verbatim: name).font(.system(size: 13)).foregroundStyle(.white).frame(width: 76, height: 48).background(.black, in: .rect(cornerRadius: 10))
                        }
                    }
                    Text(verbatim: line).font(.system(size: 9)).foregroundStyle(.white).frame(width: 76).background(.black).accessibilityIdentifier("cost")
                }
            }
        }
        .task {
            await DeskFeatures.shared.refresh(force: true)
            if costs { await AppResultSamples.layLong(seen: !UserDefaults.standard.bool(forKey: "kFresh")) }
            if UserDefaults.standard.bool(forKey: "kPlayerFirst") { await AppResultSamples.playerOnce() }
            ready = true
            if !shown {
                try? await Task.sleep(for: .seconds(5))
                tell()
            }
        }
    }

    private func press(_ name: String) {
        switch name {
        case "Shut": shown = false
        case "Five": Task { await five() }
        case "Alone": Task { await alone() }
        case "Scroll": Task { await scroll() }
        default: measure()
        }
    }

    /// Opened and closed five times more; then the memory iOS counts, with the chat closed.
    private func five() async {
        line = "opening"
        for _ in 1...5 {
            shown = true
            try? await Task.sleep(for: .seconds(1.5))
            shown = false
            try? await Task.sleep(for: .seconds(1))
        }
        times += 5
        try? await Task.sleep(for: .seconds(3))
        tell()
    }

    /// Sixty-five openings with nobody looking: what a test asks for while a chat is open makes the app list all of it for
    /// VoiceOver, and that takes memory too. All the readings are shown at the end.
    private func alone() async {
        var found = [FootprintBadge.megabytes()], left = 0
        for _ in 1...13 {
            await five()
            found.append(FootprintBadge.megabytes())
            left += AppResultPicture.held + AppResultPlayer.alive + ChatRowCount.places
            line = "opening"
        }
        line = "alone left \(left) memory \(found.map { "\($0)" }.joined(separator: " "))"
    }

    private func tell() { line = "opened \(times) memory \(FootprintBadge.megabytes()) pictures \(AppResultPicture.held) players \(AppResultPlayer.alive) screens \(ChatRowCount.places)" }

    /// To the top of the chat and back in 28 swipes, each fast at first and slower to its end as a finger's is, moved by the
    /// app itself: a test tool reads the whole chat around each of its swipes, on the app's main thread, and that came out
    /// larger than what was to be measured. Then ten seconds in which nothing may happen.
    private func scroll() async {
        line = "scrolling"
        try? await Task.sleep(for: .seconds(3))
        guard let list = Self.list() else { return line = "alone none" }
        let before = Self.seconds, main = AppResultSpent.thread
        _ = AppResultSpent.turn()
        var highest = list.contentOffset.y, gone = 0.0
        _ = frames.turn()
        for swipe in 0..<28 {
            let from = list.contentOffset.y, start = CACurrentMediaTime(), way = swipe < 14 ? -1500.0 : 1500.0
            frames.move = {
                let place = from + way * (1 - exp((start - CACurrentMediaTime()) / 0.3))
                let top = -list.adjustedContentInset.top, end = max(top, list.contentSize.height + list.adjustedContentInset.bottom - list.bounds.height)
                let next = min(end, max(top, place))
                gone += abs(next - list.contentOffset.y)
                list.contentOffset.y = next
                highest = min(highest, list.contentOffset.y)
            }
            try? await Task.sleep(for: .seconds(1.2))
        }
        frames.move = nil
        try? await Task.sleep(for: .seconds(1))
        let seen = frames.turn(), used = Self.seconds - before, pictures = AppResultPicture.held, players = AppResultPlayer.alive
        let rest = Self.seconds, own = AppResultSpent.thread - main, parts = AppResultSpent.turn()
        try? await Task.sleep(for: .seconds(10))
        line = "alone cpu \(String(format: "%.2f", used)) rest \(String(format: "%.2f", Self.seconds - rest)) highest \(Int(highest)) tall \(Int(list.contentSize.height)) way \(Int(gone)) pictures \(pictures) players \(players) \(seen) main \(String(format: "%.2f", own)) parts \(parts.isEmpty ? "-" : parts)"
    }

    private static func list() -> UIScrollView? {
        func all(_ view: UIView) -> [UIScrollView] { ((view as? UIScrollView).map { [$0] } ?? []) + view.subviews.flatMap(all) }
        return UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).flatMap(all)
            .filter { $0.window != nil && $0.contentSize.height > 3000 }.max { $0.contentSize.height < $1.contentSize.height }
    }

    /// The processor time the app has used.
    private static var seconds: Double {
        var used = rusage()
        getrusage(RUSAGE_SELF, &used)
        return Double(used.ru_utime.tv_sec + used.ru_stime.tv_sec) + Double(used.ru_utime.tv_usec + used.ru_stime.tv_usec) / 1_000_000
    }

    /// The frames are watched from one press to the next, so nothing runs for it while the chat is left alone.
    private func measure() {
        line = "cpu \(String(format: "%.2f", Self.seconds)) memory \(FootprintBadge.megabytes()) peak \(FootprintBadge.megabytes(highest: true)) pictures \(AppResultPicture.held) players \(AppResultPlayer.alive) \(frames.turn())"
    }
}

/// How often the screen waited for the app: gaps of more than 50 ms between two frames, and the longest.
private final class AppResultFrames: NSObject {
    private var link: CADisplayLink?
    private var last = 0.0, late = 0, worst = 0.0, sum = 0.0
    /// Called once a frame, to move the list.
    var move: (() -> Void)?

    /// Starts watching, or stops and says what it saw.
    func turn() -> String {
        if let link {
            link.invalidate()
            self.link = nil
            return "late \(late) longest \(Int(worst * 1000)) sum \(Int(sum * 1000))"
        }
        (last, late, worst, sum) = (0, 0, 0, 0)
        let made = CADisplayLink(target: self, selector: #selector(tick))
        made.add(to: .main, forMode: .common)
        link = made
        return "late 0 longest 0"
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        if last > 0 {
            worst = max(worst, now - last)
            if now - last > 0.05 {
                late += 1
                sum += now - last
            }
        }
        last = now
        move?()
    }
}
#endif
