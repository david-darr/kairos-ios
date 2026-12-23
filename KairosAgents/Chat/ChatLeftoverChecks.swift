#if DEBUG
import PDFKit
import SwiftUI
import UIKit

/// Checks for the parts of the chat boards built last: a message that waits for the desktop, the viewer's table, PDF and
/// Save all, the attach row and the approve card. Everything here is made up.
enum ChatLeftoverChecks {
    private final class Phone {
        var account = "https://desk.example.com|alex"
        let file = URL.temporaryDirectory.appending(path: "waiting-\(UUID().uuidString).json")
        func open() -> WaitingText {
            let waiting = WaitingText(box: UnsentText(account: { self.account }, file: file))
            waiting.follow()
            return waiting
        }
        func clean() { try? FileManager.default.removeItem(at: file) }
    }

    private static func away(_ work: () async throws -> String) async throws -> String {
        WaitingText.shared.pretendAway = true
        defer { WaitingText.shared.pretendAway = false }
        return try await work()
    }

    private static let table = [["Shop", "Tune-up", "Wait"], ["Corner Cycles", "$65", "2 days"], ["Spoke & Co", "$1,079", "Same day"],
                                ["Ride Lab", "$58", "1 week"], ["Old Mill", "", "?"]]

    static func run() async -> [CheckOutcome] {
        await runChecks([
            ("waiting.survives-closing", {
                let phone = Phone()
                defer { phone.clean() }
                let place = UnsentText.chat("a")
                phone.open().add(.init(text: "first"), at: place)
                let again = phone.open()
                again.add(.init(text: "said", spoken: true), at: place)
                let last = phone.open().items(at: place)
                try expect(last.map(\.text) == ["first", "said"] && last.map(\.spoken) == [false, true], "holds \(last)")
                try expect(phone.open().places == [place], "places \(phone.open().places)")
                phone.account = "https://desk.example.com|sam"
                try expect(phone.open().items(at: place).isEmpty, "another account saw it")
                return "in order, after two closings; another account sees none"
            }),
            ("waiting.goes-when-back", {
                let store = ChatStore.shared
                let chat = store.modelChat("c-bike")
                await chat.load()
                SampleBackend.lastModelSend = nil
                let before = chat.entries.count
                _ = try await away {
                    chat.fill("When do the bulbs go in?")
                    chat.sendComposer()
                    chat.send("And the roses?")
                    return ""
                }
                try expect(chat.waiting.map(\.text) == ["When do the bulbs go in?", "And the roses?"], "waiting \(chat.waiting.map(\.text))")
                try expect(chat.composer.text.isEmpty && SampleBackend.lastModelSend == nil && chat.entries.count == before, "it was sent, or its words stayed in the box")
                await store.sendWaiting()
                try expect(chat.waiting.isEmpty, "still waiting")
                try expect(await waitUntil { SampleBackend.lastModelSend?.text == "When do the bulbs go in?" }, "the first did not go")
                try expect(chat.queue.map(\.text) == ["And the roses?"], "queue \(chat.queue.map(\.text))")
                for item in chat.queue { chat.removeQueued(item) }
                chat.stop()
                return "the first goes, the next queues behind its reply"
            }),
            ("waiting.with-files-stays-in-the-box", {
                let chat = ChatStore.shared.modelChat("c-trip")
                await chat.load()
                chat.tray.debugInsert(ChatMediaSamples.composer[0])
                defer { chat.tray.remove(ChatMediaSamples.composer[0]) }
                _ = try await away { chat.fill("This one"); chat.sendComposer(); return "" }
                try expect(chat.waiting.isEmpty && chat.composer.text == "This one" && !chat.tray.isEmpty, "the message or its photo is gone")
                try expect(chat.notice == ModelChatState.filesAwayLine, chat.notice ?? "said nothing")
                chat.fill("")
                return ModelChatState.filesAwayLine
            }),
            ("waiting.bot", {
                let chat = ChatStore.shared.botChat(SampleData.kip.id)
                await chat.load()
                _ = try await away { chat.send("Remind me about the tyres"); return "" }
                let item = try require(chat.waiting.first, "nothing waits")
                try expect(item.thread == chat.threadID, "it lost its conversation")
                chat.editWaiting(item)
                try expect(chat.waiting.isEmpty && chat.draft == "Remind me about the tyres", "Edit did not bring it back")
                chat.draft = ""
                _ = try await away { chat.send("Remind me about the tyres"); return "" }
                await chat.sendWaiting()
                try expect(chat.waiting.isEmpty && chat.entries.contains { $0.text == "Remind me about the tyres" }, "it did not go")
                return "waits, comes back to edit, goes when the desktop is back"
            }),
            ("table.sort-filter-chart", {
                let rows = TableLook.rows(table)
                func names(_ shown: [TableLook.Row]) -> [String] { shown.map { $0.cell(0) } }
                let up = names(TableLook.shown(rows, filter: "", sortedBy: 1, ascending: true))
                try expect(up == ["Ride Lab", "Corner Cycles", "Spoke & Co", "Old Mill"], "up \(up)")
                let down = names(TableLook.shown(rows, filter: "", sortedBy: 1, ascending: false))
                try expect(down == ["Spoke & Co", "Corner Cycles", "Ride Lab", "Old Mill"], "down \(down)")
                try expect(names(TableLook.shown(rows, filter: " DAY", sortedBy: nil, ascending: true)) == ["Corner Cycles", "Spoke & Co"], "filter")
                try expect(TableLook.charted(rows, columns: 3) == [1], "charts \(TableLook.charted(rows, columns: 3))")
                try expect(TableLook.number("−3%") == -3 && TableLook.number("(1,200)") == -1200 && TableLook.number("2 days") == nil && TableLook.number("-") == nil, "numbers")
                return "money sorts as numbers, empty last; words filter; one column charts"
            }),
            ("pdf.pages", {
                let url = try require(FileCache.temporaryURL(for: DocDebugFiles.all[0], data: DocDebugFiles.pdf), "not written")
                let document = try require(PDFPages.open(url), "not opened")
                try expect(PDFPages.chip(2, of: document.pageCount) == "Page 2 of 3", PDFPages.chip(2, of: document.pageCount))
                let words = FileManager.default.temporaryDirectory.appendingPathComponent("not-a-pdf.pdf")
                try Data("words".utf8).write(to: words)
                try expect(PDFPages.open(words) == nil, "words opened as a PDF")
                return "Page 2 of 3"
            }),
            ("files.save-all", {
                let two = DocDebugFiles.all + [DocDebugFiles.all[1], ChatFile(id: "gone", name: "Gone.txt", kind: .text, missing: true)]
                var steps: [Int] = []
                let made = await FilesOut.collect(two, load: { _ in throw ChatFailure("Not paired.") }, fetch: nil) { steps.append($0) }
                let names = made.urls.map(\.lastPathComponent)
                try expect(names == ["Quarterly plan.pdf", "Notes.txt", "Budget.csv", "Notes 2.txt"], "\(names)")
                try expect(made.missed == 1 && steps == [1, 2, 3, 4, 5], "missed \(made.missed), steps \(steps)")
                try expect(FilesOut.missedLine(1, of: 5) == "1 file could not be read." && FilesOut.missedLine(0, of: 5) == nil, "words")
                return names.joined(separator: ", ")
            }),
            ("attach.short-line", {
                let lines = ChatMediaSamples.composer.map(StagedStrip.shortLine)
                try expect(lines[1] == "Uploading 45%" && lines[2] == "Not sent. Tap to retry" && !lines[0].isEmpty, "\(lines)")
                return lines.joined(separator: ", ")
            }),
            ("approve.every-choice-shown", {
                let once = PendingRequest.Choice(id: "once", label: "Allow once", allows: true)
                let chat = PendingRequest.Choice(id: "session", label: "Allow for this chat", allows: true, scope: "session")
                let no = PendingRequest.Choice(id: "reject", label: "Deny", allows: false)
                // The desktop lists a longer yes first: the filled button is still the one that allows this once.
                let row = RequestChoices([chat, no, once])
                try expect(row.yes == once && row.no == [no] && row.lasting == [chat], "\(row)")
                let only = RequestChoices([chat, no])
                try expect(only.yes == chat && only.lasting.isEmpty, "\(only)")
                return "Deny, Allow once; Allow for this chat under them"
            }),
        ])
    }

    private static func require<T>(_ value: T?, _ why: String) throws -> T {
        guard let value else { throw CheckFailed(why) }
        return value
    }
}

/// Pictures: one file, or all of them, in the full-screen viewer.
struct ViewerDebug: View {
    let look: String

    static let prices = ChatFile(id: "/generated-files/debug-prices.csv", name: "prices.csv", kind: .sheet, size: 96, local: Data("""
        Shop,Tune-up,Wait,Rating
        Corner Cycles,$65,2 days,4.7
        Spoke & Co,$79,Same day,4.8
        Ride Lab,$58,1 week,4.4
        """.utf8))
    static let photo = ChatFile(id: "debug-shop-front", name: "shop-front.jpg", kind: .image, size: 2_100_000,
                                local: ChatMediaSamples.picture(top: Color(hex: 0xF3B37A), bottom: Color(hex: 0xC8607A), sun: Color(hex: 0xFFE6A8), width: 600, height: 1100))
    static let code = ChatFile(id: "/generated-files/debug-cheapest.py", name: "cheapest.py", kind: .text, size: 180,
                               local: Data("import csv\n\ndef cheapest(path):\n    with open(path) as f:\n        rows = list(csv.DictReader(f))\n    # lowest price first\n    return sorted(rows, key=price)\n".utf8))

    private var files: [ChatFile] {
        switch look {
        case "table": return [Self.prices]
        case "photo": return [Self.photo]
        case "pdf": return [DocDebugFiles.all[0]]
        default: return [Self.prices, Self.code, Self.photo, DocDebugFiles.all[0], DocDebugFiles.all[1]]
        }
    }

    var body: some View {
        ChatFileViewer(files: files, index: 0, load: { _ in throw ChatFailure("Not paired.") }, close: {}, ask: { _ in }, showGrid: look == "all")
    }
}

/// Pictures: the approve card in its chat.
struct ApproveDebugChat: View {
    var body: some View { ModelChatView(chatID: "c-approve") }
}
#endif
