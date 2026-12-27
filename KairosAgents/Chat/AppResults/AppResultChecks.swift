#if DEBUG
import SwiftUI

/// The rules of a connected app's result (`-kDebugView chat.app-results-checks`), most of them the desktop's own
/// (scripts/test_chat_app_result.cjs), then how records arrive.
@MainActor
enum AppResultChecks {
    private nonisolated static func one(_ extra: [String: Any] = [:]) throws -> AppResult {
        guard let made = AppResultSamples.list([AppResultSamples.record("ar_1", extra)]).first else { throw CheckFailed("not read") }
        return made
    }

    private nonisolated static func file(_ number: Int, _ extra: [String: Any] = [:]) -> [String: Any] {
        AppResultSamples.media("f\(number)", "image", "Poster \(number).png", size: 2048, extra)
    }

    static func run() async -> [CheckOutcome] {
        await runChecks([
            ("results.read", {
                let read = AppResult.list(try KJSON.decode(JSONValue.self, from: #"""
                [{"id": "ar_1", "state": "something new", "app": {"name": " Two\nlines "}, "media": [{"key": "a", "kind": "hologram", "state": "ready", "url": "https://elsewhere.example/a.png"},
                  {"kind": "image", "state": "ready", "url": "/chat-files/1", "size": 1e40, "width": "wide"}, 7], "left_out": "x", "progress": 4, "cost": {"unit": "credits"}, "made_later": {"x": 1}},
                 {"state": "done"}, "text", {"id": ""}]
                """#))
                try expect(read.count == 1, "\(read.count) read")
                let result = read[0]
                try expect(result.state == .done && result.app.name == "Two lines" && result.media.count == 3, "\(result)")
                try expect(result.media[0].kind == .file && result.media[0].refused && result.media[0].url.isEmpty, "a file of another address is opened: \(result.media[0])")
                try expect(result.media[1].ready && result.media[1].size == nil, "\(result.media[1])")
                try expect(AppResult.list(nil).isEmpty && AppResult.list(.string("no")).isEmpty && AppResult.amountWords(result.cost).isEmpty, "something else in their place")
                return "unknown fields and values are no error; only the chat's own files open"
            }),
            ("results.which-show", {
                try expect(!(try one().shows), "a look-up has a result of its own")
                for extra: [String: Any] in [["media": [file(1)]], ["job": ["id": "j"]], ["cost": ["amount": 6]], ["need": "sign_in"], ["state": "uncertain"], ["expects": ["count": 3]], ["makes": true]] {
                    try expect(try one(extra).shows, "\(extra)")
                    try expect(!(try one(extra.merging(["dropped": true]) { $1 }).shows), "dropped \(extra)")
                }
                return "a look-up stays in the work strip"
            }),
            ("results.count", {
                func line(_ value: Any, _ total: Any) throws -> AppResult { try one(["state": "running", "progress": ["value": value, "total": total]]) }
                try expect(try line(2, 3).lineWords == "2 of 3", "2 of 3")
                for (value, total) in [(40.0, 100.0), (0.4, 1.0)] { try expect(try line(value, total).lineWords == "Working", "\(value) of \(total)") }
                try expect(try line(40, 100).counted?.part == 0.4, "the bar")
                try expect(try line(9, NSNull()).counted == nil, "a bar without a total")
                try expect(try one(["progress": ["value": 2, "total": 3]]).counted == nil, "a bar when it is done")
                try expect(AppResult.elapsedWords(20) == "20 s" && AppResult.elapsedWords(75) == "1 min 15 s" && AppResult.elapsedWords(-4) == "0 s", "the time")
                return "only what the app counts itself"
            }),
            ("results.price", {
                func words(_ cost: [String: Any]) throws -> String { try one(["cost": cost]).lineWords }
                let found = try [words(["amount": 6, "unit": "credits"]), words(["amount": 1, "unit": "credits"]), words(["unit": "credits"]), words(["amount": 0, "unit": "credits"]),
                                 words(["amount": 1234.5, "unit": "credits"]), words(["amount": 0.00000012, "unit": "USD"])]
                try expect(found == ["6 credits", "1 credit", "", "0 credits", "1,234.5 credits", "0.00000012 USD"], "\(found)")
                try expect(try one().lineWords.isEmpty, "a price nobody said")
                return "only when the app said so"
            }),
            ("results.states", {
                try expect(try one(["state": "failed", "text": "The prompt was refused."]).cardText == "The prompt was refused.", "its reason")
                try expect(try one(["state": "failed"]).cardText == "Pixel didn’t say why.", "no reason")
                let stopped = try one(["state": "stopped", "media": [file(1)], "expects": ["count": 3, "kind": "image"], "job": ["id": "j"]])
                try expect(stopped.cardText == "1 of 3 was ready and is kept. Pixel may still charge for all 3.", "\(stopped.cardText ?? "")")
                try expect(try one(["state": "stopped", "media": [file(1)]]).cardText == "What was ready is kept.", "a charge without a job")
                try expect(try one(["state": "stopped"]).cardText == "Nothing was ready yet.", "nothing kept")
                try expect(try one(["state": "uncertain"]).cardText == "It may still be made, and paid for.", "no answer")
                try expect(try one().cardText == nil && one(["state": "running"]).cardText == nil, "a card with nothing to say")
                let lines = AppResultSamples.list(AppResultSamples.states).map(\.lineWords)
                try expect(lines == ["Signed out", "Not connected", "Not made", "No answer"], "\(lines)")
                return "what is known, and nothing else"
            }),
            ("results.places", {
                func places(_ expects: [String: Any], _ media: [[String: Any]]? = nil, state: String = "running") throws -> [Bool] {
                    try one(["state": state, "expects": expects, "media": media ?? [file(1)]]).layout.seen.map(\.empty)
                }
                try expect(try places(["count": 3, "kind": "image", "ratio": "4:5"]) == [false, true, true], "three wanted")
                try expect(try places(["count": 3, "kind": "image"]) == [false] && places(["kind": "image", "ratio": "4:5"]) == [false], "places without a shape or a number")
                try expect(try places(["count": 3, "kind": "image", "ratio": "4:5"], state: "done") == [false], "empty places when it is over")
                try expect(try places(["count": 1, "kind": "image", "ratio": "4:5"], [file(1), file(2)]) == [false, false], "more than wanted")
                try expect(try one(["state": "running", "media": [file(1, ["state": "fetching", "url": NSNull()])]]).layout.seen.first?.empty == true, "a file on its way")
                return "held only when the request said how many and what shape"
            }),
            ("results.asked-after", {
                let start = AppResultSamples.record("ar_1", ["makes": true, "job": ["id": "j", "state": "pending"], "expects": ["count": 2, "kind": "picture", "ratio": "4:5"]])
                let asked = AppResultSamples.record("ar_2", ["about": "ar_1", "cost": ["amount": 6, "unit": "credits"], "media": [file(1), file(2)]])
                func shown(_ records: [[String: Any]]) -> [AppResult] { AppResult.shown(AppResultSamples.list(records)) }
                let lone = shown([start])
                try expect(lone[0].lineWords == "Working" && lone[0].layout.seen.map(\.empty) == [true, true], "answered, and the app still at it")
                try expect(lone[0].lineLabel == "Pixel, Studio North, making 2 pictures", lone[0].lineLabel)
                let both = shown([start, asked])
                try expect(both.count == 1 && both[0].id == "ar_1" && both[0].media.count == 2 && both[0].lineWords == "6 credits", "\(both)")
                try expect(Set(both[0].media.map(\.key)).count == 2, "two with one key")
                try expect(shown([start, asked, AppResultSamples.record("ar_3", ["about": "ar_2", "media": [file(1)]])])[0].media.count == 2, "the same file twice")
                try expect(shown([start, AppResultSamples.record("ar_2", ["about": "ar_1", "state": "running"])])[0].line == .working, "asked again")
                try expect(shown([AppResultSamples.record("ar_2", ["about": "ar_9", "media": [file(1)]])]).count == 1, "the earlier one is in another reply")
                let failed = shown([start.merging(["job": ["id": "j", "state": "failed"]]) { $1 }, AppResultSamples.record("ar_2", ["about": "ar_1", "text": "The prompt was refused."])])[0]
                try expect(failed.state == .failed && failed.cardText == "The prompt was refused.", "\(failed)")
                return "one thing the app makes is one result"
            }),
            ("results.rows", {
                func row(_ extra: [String: Any]) throws -> String {
                    try one(["media": [AppResultSamples.media("a", "file", "Print.pdf", size: 4 * 1_048_576, extra)]]).layout.rows.map(\.facts).joined()
                }
                let plain = try row([:])
                try expect(plain == "PDF, 4 MB", plain)
                try expect(try row(["state": "refused", "reason": "too_large", "size": 3 * 1_073_741_824]) == "Too large to keep here, 3 GB", "too large")
                try expect(try row(["state": "failed", "reason": "expired"]) == "The link has run out" && row(["state": "failed", "reason": "something new"]) == "Couldn’t be kept here", "reasons")
                try expect(try row(["state": "fetching", "url": NSNull()]) == "Arriving", "on its way")
                let left = try one(["media": [file(1)], "left_out": 3]).layout
                try expect(left.seen.count == 1 && left.rows.map(\.name) == ["3 more files"] && left.rows[0].facts == "Too many to keep here", "\(left.rows)")
                return "a file that could not be kept says why, and its neighbours stay"
            }),
            ("results.sizes", {
                let three = AppResultSizes(shape: 0.8, count: 3, room: 358)
                try expect(three.beside && three.large == CGSize(width: 282, height: 353) && three.small == CGSize(width: 68, height: 85), "\(three)")
                try expect(!AppResultSizes(shape: 0.8, count: 7, room: 358).beside && !AppResultSizes(shape: 16.0 / 9, count: 5, room: 358).beside, "too many beside it")
                let tall = AppResultSizes(shape: 0.5, count: 1, room: 358)
                try expect(tall.large == CGSize(width: 210, height: 420), "\(tall)")
                try expect(AppResultSizes(shape: 16.0 / 9, count: 1, room: 900).width == 640, "wider than it may be")
                try expect(AppResult.ratio("4:5") == 0.8 && AppResult.ratio("1080x1350") == 0.8 && AppResult.ratio("0:5") == nil && AppResult.ratio("wide") == nil && AppResult.ratio("4:0") == nil, "shapes")
                return "never taller than 420, never wider than the chat"
            }),
            ("results.far-as-tall-as-near", {
                let files = AppResultFiles(fetch: AppResultSamples.place)
                let posters = AppResultSamples.posters
                var records = AppResultSamples.states + AppResultSamples.files + [AppResultSamples.stopped, AppResultSamples.working(counts: true, since: 0), AppResultSamples.working(counts: false, since: 0)]
                for count in 1...9 { records.append(AppResultSamples.record("ar_n\(count)", ["media": posters("tall", count, count % 2 == 0) + [AppResultSamples.clip, AppResultSamples.tune]])) }
                records.append(AppResultSamples.record("ar_wide", ["media": [file(1, ["width": 1600, "height": 900]), file(2), file(3), file(4), file(5)]]))
                records.append(AppResultSamples.record("ar_plain", ["media": [AppResultSamples.media("video9", "video", "No size.mp4")]]))
                let results = AppResultSamples.list(records)
                var wrong: [String] = [], compared = 0
                for result in results {
                    for width in [288.0, 343, 361, 408, 700] {
                        for size in [DynamicTypeSize.small, .large, .accessibility2] {
                            @MainActor func height(_ near: Bool) -> CGFloat {
                                let view = AppResultView(result: result, live: false, files: files, thumbChat: nil, open: { _ in }, fixed: near).dynamicTypeSize(size)
                                return UIHostingController(rootView: view).sizeThatFits(in: CGSize(width: width, height: 100_000)).height
                            }
                            let near = height(true), far = height(false)
                            compared += 1
                            if near != far || near < 30 { wrong.append("\(result.id) at \(Int(width)): \(near) near, \(far) far") }
                        }
                    }
                }
                try expect(wrong.isEmpty, "\(wrong.count) of \(compared): \(wrong.prefix(4))")
                return "\(compared) sizes, no row changes its height"
            }),
            ("results.comes-and-goes", {
                guard let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { throw CheckFailed("no window") }
                let list = UIScrollView(frame: CGRect(x: 0, y: 0, width: 358, height: 600))
                list.contentSize = CGSize(width: 358, height: 9000)
                window.insertSubview(list, at: 0)
                defer { list.removeFromSuperview() }
                let result = AppResultSamples.list([AppResultSamples.record("ar_1", ["media": AppResultSamples.posters("comes") + [AppResultSamples.tune]])])[0]
                let key = AppResultContent.Key(result: result, parts: [.line, .seen, .bar, .sounds, .foot], live: false, saving: false, plain: false, type: .large)
                let block = AppResultBlockView(AppResultContent(key: key, files: AppResultFiles(fetch: AppResultSamples.place), act: { _ in }))
                block.frame = CGRect(x: 0, y: 4000, width: 358, height: block.plan(key, 358).height)
                let start = AppResultPicture.held
                list.addSubview(block)
                try? await Task.sleep(for: .seconds(1))
                try expect(AppResultPicture.held == start && block.subviews.count == 1, "far away it has \(block.subviews.count) parts and \(AppResultPicture.held - start) pictures")
                let tall = block.plan(key, 358).height
                list.contentOffset.y = 3800
                try expect(await waitUntil(10) { AppResultPicture.held == start + 4 }, "near it has \(AppResultPicture.held - start) pictures")
                try expect(block.subviews.count == 7 && block.plan(key, 358).height == tall, "\(block.subviews.count) parts, \(tall) and \(block.plan(key, 358).height) tall")
                list.contentOffset.y = 0
                try expect(await waitUntil(5) { AppResultPicture.held == start }, "it holds \(AppResultPicture.held - start) pictures once it is far")
                list.contentOffset.y = 3800
                try expect(await waitUntil(10) { AppResultPicture.held == start + 4 }, "it does not come back")
                // The rows above grow while the list stands still: its place has to be asked for again.
                block.frame.origin.y = 7000
                list.contentSize.height = 12_000
                try expect(await waitUntil(5) { AppResultPicture.held == start }, "it is not seen that it moved away")
                block.frame.origin.y = 4000
                list.contentSize.height = 9000
                try expect(await waitUntil(10) { AppResultPicture.held == start + 4 }, "it is not seen that it moved back")
                list.removeFromSuperview()
                try expect(AppResultPicture.held == start, "it holds pictures without a screen")
                return "its pictures are there near the screen, and only there"
            }),
            ("results.copies", {
                func long(_ picture: UIImage?) -> CGFloat { max(picture?.size.width ?? 0, picture?.size.height ?? 0) * (picture?.scale ?? 1) }
                let files = AppResultFiles(fetch: AppResultSamples.place)
                let file = try one(["media": AppResultSamples.posters("copies\(Int(Date().timeIntervalSince1970))", 1)]).media[0].file
                let small = try await files.picture(file, 300), place = try await files.url(file)
                try expect(long(small) == 300, "\(long(small))")
                let copy = AppResultCopies.read(place, 300), large = AppResultCopies.read(place, 1260)
                try expect(long(copy) == 300 && long(large) == 1260, "beside it: \(long(copy)), \(long(large))")
                // Another picture under the same name, and one that can be seen through.
                try await Task.sleep(for: .seconds(1.1))
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                let ring = UIGraphicsImageRenderer(size: CGSize(width: 800, height: 400), format: format).pngData { $0.cgContext.strokeEllipse(in: CGRect(x: 10, y: 10, width: 780, height: 380)) }
                try ring.write(to: place, options: .atomic)
                try expect(AppResultCopies.read(place, 300) == nil, "the earlier picture is shown")
                let next = try await files.picture(file, 300)
                try expect(next?.size == CGSize(width: 300, height: 150), "\(String(describing: next?.size))")
                try expect(![CGImageAlphaInfo.none, .noneSkipFirst, .noneSkipLast].contains(next?.cgImage?.alphaInfo ?? .none), "it is no longer clear")
                return "read once, then from its own small copy"
            }),
            ("results.link", {
                func link(_ url: Any) throws -> String? { try one(["links": [["url": url]]]).link?.absoluteString }
                try expect(try link("https://pixel.example/w") == "https://pixel.example/w", "its page")
                for bad: Any in ["http://pixel.example", "javascript:alert(1)", "kairos://open", "", 4] { try expect(try link(bad) == nil, "\(bad) opens") }
                return "only an https page the app gave"
            }),
            ("results.said-aloud", {
                let running = try one(["state": "running", "expects": ["count": 3, "kind": "image"]]), done = try one(["media": [file(1), file(2)], "cost": ["amount": 6, "unit": "credits"]])
                try expect(running.announcement(after: nil) == "Pixel, Studio North, making 3 pictures." && running.announcement(after: .working) == nil, "\(String(describing: running.announcement(after: nil)))")
                try expect(done.announcement(after: .working) == "Pixel is done: 2 pictures." && done.lineLabel == "Pixel, Studio North, 2 pictures, 6 credits", done.lineLabel)
                return "once for each change, never the seconds"
            }),
            ("results.arrive", {
                let backend = LiveBackend(connection: Connection.shared), store = ChatStore.shared
                let id = "check-apps", chat = store.modelChat(id)
                backend.onEvent = { store.apply($0) }
                store.debugSetRun(id, RunState(turnID: "t1", prompt: "Make a poster", startedAt: Date()))
                defer { store.debugSetRun(id, nil) }
                @MainActor func arrives(_ type: String, _ extra: [String: Any], turn: String = "t1") {
                    backend.handle(packet: AppResultSamples.packet(type, AppResultSamples.record("ar_1", extra), chat: id, turn: turn))
                }
                arrives("app_result", ["state": "running", "makes": true])
                try expect(chat.transcript.last?.appResults.map(\.state) == [.running], "it did not begin")
                arrives("app_result", ["state": "failed"], turn: "another")
                arrives("app_result", ["media": [file(1)]])
                try expect(chat.transcript.last?.appResults.map(\.state) == [.done] && chat.transcript.last?.appResults.first?.media.count == 1, "it did not end")
                backend.handle(packet: Data(#"{"type": "app_result", "sessionId": "check-apps", "turnId": "t1", "value": "nothing"}"#.utf8))
                try expect(chat.transcript.last?.appResults.count == 1, "nonsense changed it")
                return "each change in its place, in its own turn"
            }),
            ("results.saved-later", {
                let backend = LiveBackend(connection: Connection.shared), store = ChatStore.shared
                backend.onEvent = { store.apply($0) }
                let message = try JSONSerialization.data(withJSONObject: ["role": "assistant", "content": "", "ts": 1_766_480_000.5, "status": "complete", "app_results": [AppResultSamples.record("ar_1", ["media": [file(1, ["state": "fetching"])]])]] as [String: Any])
                let read = TranscriptParsing.entries([try KJSON.decode(ChatMessageDTO.self, from: message)], modelName: "Model")
                try expect(read.first?.appResults.count == 1 && read.first?.failure == TranscriptParsing.nothingSaid, "\(read)")
                let id = "check-apps-saved", chat = store.modelChat(id)
                store.apply(.followup(chatID: id, entry: read[0]))
                backend.handle(packet: AppResultSamples.packet("app_result_saved", AppResultSamples.record("ar_1", ["media": [file(1)]]), chat: id, turn: "r1"))
                try expect(chat.entries.last?.appResults.first?.readyMedia.count == 1, "the file did not take its place")
                let bot = try JSONSerialization.data(withJSONObject: ["id": "b1", "role": "assistant", "content": "", "app_results": [AppResultSamples.record("ar_1", ["makes": true])]] as [String: Any])
                try expect(TranscriptParsing.botEntries([try KJSON.decode(BotMessageDTO.self, from: bot)], botName: "Pia").first?.appResults.count == 1, "a bot's reply lost it")
                return "in the reply it belongs to, in chats and with bots"
            }),
            ("results.switch", {
                let records = AppResultSamples.list([AppResultSamples.record("ar_1", ["media": [file(1)]])]), desk = DeskFeatures.shared
                let before = desk.has(.appResults)
                defer { desk.debugSwitch(.appResults, before) }
                desk.debugSwitch(.appResults, false)
                try expect(AppResult.seen(records).isEmpty && AppResult.files(records).isEmpty, "shown while it is off")
                desk.debugSwitch(.appResults, true)
                try expect(AppResult.seen(records).count == 1 && AppResult.files(records).map(\.id) == ["/chat-files/f1"], "not shown while it is on")
                return "nothing while the desktop has it off"
            }),
            ("results.one-player", {
                let files = AppResultFiles(fetch: AppResultSamples.place)
                let clip = try one(["media": [AppResultSamples.clip]]).media[0].file, tune = try one(["media": [AppResultSamples.tune]]).media[0].file
                let first = AppResultPlayer(), second = AppResultPlayer(), start = AppResultPlayer.alive
                first.toggle(clip, files)
                try expect(await waitUntil(10) { first.playing && first.total > 3 }, "the video did not play: \(first.phase) \(first.total)")
                second.toggle(tune, files)
                try expect(await waitUntil(10) { second.playing && second.at > 0.2 }, "the sound did not play: \(second.phase) \(second.at)")
                try expect(!first.playing && first.player == nil && AppResultPlayer.alive == start + 1, "two at once: \(AppResultPlayer.alive - start)")
                second.pause()
                second.seek(to: 5.5)
                try expect(second.timeWords == "0:05 / 0:06", second.timeWords)
                second.toggle(tune, files)
                try expect(await waitUntil(10) { !second.playing }, "it did not end")
                second.free()
                try expect(AppResultPlayer.alive == start && second.phase == .idle, "a player is left")
                let bad = AppResultPlayer()
                bad.toggle(ChatFile(id: "/elsewhere/1", name: "No.mp4", kind: .video), files)
                try expect(await waitUntil(5) { bad.phase == .failed }, "a missing file is not said")
                return "one plays at a time, and none is left"
            }),
            ("results.wave", {
                let files = AppResultFiles(fetch: AppResultSamples.place), tune = try one(["media": [AppResultSamples.tune]]).media[0].file
                guard let wave = await AppResultWave.of(tune, files) else { throw CheckFailed("no wave") }
                try expect(wave.heights.count == 60 && wave.heights.max() == 1 && abs(wave.seconds - 6) < 0.1, "\(wave)")
                return "60 bars, 6 seconds"
            }),
        ])
    }
}
#endif
