#if DEBUG
import SwiftUI

// Debug only: files in a room, against the made-up desktop's room (launch with `-kMadeUpDesk YES`).

/// The room with files in its messages, one waiting its turn, and two in the composer; or a message with a file the desktop
/// refused; or one with two files, of which the desktop lost one; or one with only a file, pinned and waiting.
struct BotRoomFilesDebug: View {
    enum Show { case picked, refused, lost, only }
    let show: Show
    private let live = BotRoomLiveStore.shared

    init(_ show: Show) {
        self.show = show
        MadeUpDesk.room {
            if show == .only { _ = $0.addFilesOnly("launch", count: 1) }
            guard show == .picked else { return }
            $0.working = true
            $0.queue = [["id": "q1", "state": "pending", "thread_id": "t1", "text": "Files only"]]
        }
    }

    var body: some View {
        RoomScreen(roomID: "launch").task {
            live.drafts["launch"] = ""
            guard show != .only, await waitUntil(8, { live.takesFiles && live.canSend("launch") }) else { return }
            let tray = live.tray("launch")
            tray.addReady(name: "Shop front.jpg", picture: ChatMediaSamples.photo, remoteID: "f0000001")
            live.drafts["launch"] = "And the shop front for the back page."
            if show == .refused {
                MadeUpDesk.room { $0.refusals = [(422, "Attach at most four images in one message.")] }
                live.send("launch")
            } else if show == .lost {
                tray.addReady(name: "Side door.jpg", picture: ChatMediaSamples.photo, remoteID: "lost")
                live.send("launch")
            } else {
                tray.debugInsert(ChatMediaSamples.item("Opening hours.pdf", kind: .pdf, data: Data(count: 180_000), phase: .uploading, progress: 0.45))
            }
        }
    }
}

enum BotRoomFilesChecks {
    private static var live: BotRoomLiveStore { .shared }
    private static let room = "room-a"
    private static var tray: AttachmentTray { live.tray(room) }
    private static var sends: [[String: Any]] { MadeUpDesk.room { $0.sends } }

    /// The room open on a desktop that answers `features`, with nothing typed, picked or sent.
    private static func open(_ features: String?) async throws {
        MadeUpDesk.room {
            $0 = MadeUpRoom()
            $0.features = features
        }
        live.outgoing = []
        live.messages[room] = nil
        tray.items.forEach(tray.remove)
        live.drafts[room] = ""
        await live.open(room)
        try expect(live.canSend(room), "the made-up room did not open")
    }

    /// Pick a file and wait until it is up. Answers the desktop's id for it.
    private static func pick(_ name: String) async throws -> String {
        tray.add(PreparedMedia(name: name, data: Data("Tune-up 45".utf8), kind: .text))
        try expect(await waitUntil { !tray.isUploading && !tray.hasFailed && !tray.isEmpty }, "\(name) did not go up")
        guard let id = tray.items.last?.remoteID else { throw CheckFailed("no id for \(name)") }
        return id
    }

    private static func ids(_ body: [String: Any]?) -> [String]? { body?["attachment_ids"] as? [String] }

    static func run() async -> [CheckOutcome] {
        await runChecks([
            ("room-files.switch", {
                for (answer, want) in [(MadeUpRoom.on, true), (nil, false), (MadeUpRoom.on, true), (MadeUpRoom.off, false), (#"{"bots_redesign": true}"#, false)] {
                    try await open(answer)
                    try expect(live.takesFiles == want, "\(answer ?? "404") gave \(live.takesFiles)")
                }
                return "+ only when the desktop says so: not for a 404, off, or a missing key"
            }),
            ("room-files.words-only", {
                try await open(MadeUpRoom.on)
                live.drafts[room] = "Only words"
                live.send(room)
                try expect(await waitUntil { live.outgoing.isEmpty }, "not sent")
                try expect(Set(sends.last?.keys.map { $0 } ?? []) == ["text", "send_id", "thread_id"], "the body has \(sends.last?.keys.sorted() ?? [])")
                return "a message without files is sent exactly as before"
            }),
            ("room-files.sent", {
                try await open(MadeUpRoom.on)
                let picked = [try await pick("Prices.txt"), try await pick("Hours.txt")]
                live.send(room)
                try expect(await waitUntil { live.outgoing.isEmpty }, "not sent")
                try expect(ids(sends.last) == picked && sends.last?["text"] as? String == "", "sent \(sends.last ?? [:])")
                try expect(tray.isEmpty, "the files stayed in the composer")
                let shown = live.shownMessages(room).last.map(live.files(of:)) ?? []
                try expect(shown.map(\.name) == ["Prices.txt", "Hours.txt"], "the message shows \(shown.map(\.name))")
                try expect(try await live.fileData(shown[0]) == Data("Tune-up 45".utf8), "its bytes are not the file's")
                return "two files and no words: ids sent, shown on the message, and read back"
            }),
            ("room-files.retry", {
                try await open(MadeUpRoom.on)
                let picked = try await pick("Prices.txt")
                MadeUpDesk.room { $0.refusals = [(500, "")] }
                live.drafts[room] = "The prices"
                live.send(room)
                try expect(await waitUntil { if case .notSent? = live.outgoing.first?.state { true } else { false } }, "not held after a lost answer")
                live.sendAgain(live.outgoing[0].sendID)
                try expect(await waitUntil { live.outgoing.isEmpty }, "the retry did not go")
                try expect(sends.count == 2 && ids(sends[0]) == [picked] && NSDictionary(dictionary: sends[0]).isEqual(to: sends[1]), "the retry sent \(sends)")
                return "the same send id and the same files both times"
            }),
            ("room-files.edit", {
                try await open(MadeUpRoom.on)
                let picked = try await pick("Prices.txt")
                MadeUpDesk.room { $0.refusals = [(422, "Attach at most four images in one message.")] }
                live.drafts[room] = "The prices"
                live.send(room)
                try expect(await waitUntil { if case .refused? = live.outgoing.first?.state { true } else { false } }, "not refused")
                try expect(live.outgoing[0].state == .refused("Attach at most four images in one message."), "says \(live.outgoing[0].state)")
                live.edit(live.outgoing[0].sendID)
                try expect(live.outgoing.isEmpty && live.drafts[room] == "The prices" && tray.items.map(\.remoteID) == [picked], "not put back")
                live.send(room)
                try expect(await waitUntil { live.outgoing.isEmpty }, "not sent after the edit")
                try expect(ids(sends.last) == [picked], "the edit lost the file")
                return "the desktop's reason, then the words and the file are back, and go"
            }),
            ("room-files.odd-row", {
                let page = try KJSON.decode(BotRmMessagesDTO.self, from: #"""
                {"messages": [
                  {"id": "m1", "text": "a", "attachments": "none"},
                  {"id": "m2", "text": "b", "attachments": [7, null, {"id": "x"}, {"filename": "far.png", "url": "https://example.com/far.png"},
                    {"id": "f1", "filename": "Prices.txt", "size": 1e300, "url": "/api/bot-rooms/room-a/files/f1"}]},
                  {"id": "m3", "text": "c"}]}
                """#)
                let (rows, skipped) = BotRoutineWire.items(page.messages)
                try expect(rows.count == 3 && skipped == 0, "\(skipped) messages lost")
                try expect(rows.map { $0.files.map(\.name) } == [[], ["Prices.txt"], []], "files read as \(rows.map { $0.files.map(\.name) })")
                return "every message kept, and only the good file shown"
            }),
            ("room-files.lost", {
                try await open(MadeUpRoom.on)
                let (kept, lost) = (try await pick("Prices.txt"), try await pick("Door code.txt"))
                MadeUpDesk.room { $0.lose(lost) }
                live.drafts[room] = "The prices"
                live.send(room)
                try expect(await waitUntil { live.outgoing.isEmpty }, "still a bubble with Send again: \(String(describing: live.outgoing.first?.state))")
                try expect(live.drafts[room] == "The prices" && tray.items.map(\.remoteID) == [kept], "in the box: \(live.drafts[room] ?? ""), \(tray.items.map(\.file.name))")
                try expect(live.lost[room] == "Door code.txt is gone from your desktop. Attach it again.", "says \(live.lost[room] ?? "nothing")")
                try expect(live.shownMessages(room).allSatisfy { $0.text != "The prices" }, "it was stored")
                let before = sends.count
                live.send(room)
                try expect(await waitUntil { live.outgoing.isEmpty && tray.isEmpty }, "not sent after")
                try expect(sends.dropFirst(before).map { ids($0) } == [[kept]], "then sent \(sends.dropFirst(before).map { ids($0) ?? [] })")
                try expect(live.lost[room] == nil, "it still says so after the next send")
                // The only file is the lost one: no need to ask.
                let only = try await pick("Hours.txt")
                MadeUpDesk.room { $0.lose(only) }
                live.drafts[room] = "The hours"
                live.send(room)
                try expect(await waitUntil { live.outgoing.isEmpty && live.drafts[room] == "The hours" } && tray.isEmpty, "the lost file went back in the box")
                // The desktop cannot be asked: Send again asks again, and the message itself is never sent twice.
                live.drafts[room] = ""
                let two = [try await pick("Prices.txt"), try await pick("Hours.txt")]
                MadeUpDesk.room {
                    $0.lose(two[1])
                    $0.sends = []
                    $0.deafToAsking = true
                }
                live.drafts[room] = "Both"
                live.send(room)
                try expect(await waitUntil { if case .refused? = live.outgoing.first?.state { true } else { false } }, "not kept when it cannot ask")
                MadeUpDesk.room { $0.deafToAsking = false }
                live.sendAgain(live.outgoing[0].sendID)
                try expect(await waitUntil { live.outgoing.isEmpty } && tray.items.map(\.remoteID) == [two[0]], "Send again did not put it back")
                try expect(sends.filter { ids($0) == two }.count == 1, "Send again sent the lost file")
                return "the lost file is named, the rest is back in the box, and only that is sent"
            }),
            ("room-files.held", {
                for (count, want) in [(1, "1 photo"), (2, "2 files")] {
                    try await open(MadeUpRoom.off)
                    let id = MadeUpDesk.room { $0.addFilesOnly(room, count: count) }
                    await live.open(room)
                    guard let message = live.shownMessages(room).first(where: { $0.id == id }) else { throw CheckFailed("no message") }
                    try expect(await waitUntil { live.queue[room]?.isEmpty == false }, "nothing waits")
                    let said = [live.held(message), live.line(message), live.queue[room]?.first.map { live.line($0, in: room) }]
                    try expect(said.allSatisfy { $0 == want }, "bubble, pin and waiting row say \(said.map { $0 ?? "nothing" })")
                    try expect(live.files(of: message).isEmpty, "a file shows")
                    MadeUpDesk.room { $0.features = MadeUpRoom.on }
                    await live.readFeatures()
                    try expect(live.held(message) == nil && live.files(of: message).count == count, "switched on, the files do not show")
                }
                return "switched off, a message with only files says 1 photo or 2 files"
            }),
            ("room-files.other-desktop", {
                try await open(MadeUpRoom.on)
                _ = try await pick("Prices.txt")
                let before = tray
                defer {
                    Connection.shared.debugMadeUp(as: PairedDesktop.sample.username)
                    live.followConnection()
                }
                Connection.shared.debugMadeUp(as: "robin")
                live.followConnection()
                try expect(before.isEmpty && tray.isEmpty && !live.takesFiles, "the file followed to another account")
                return "the picked file is gone, and the new desktop is asked first"
            }),
            ("room-files.switched-off", {
                try await open(MadeUpRoom.on)
                _ = try await pick("Prices.txt")
                try expect(!live.files(room).isEmpty, "the room had no files to hide")
                MadeUpDesk.room { $0.features = MadeUpRoom.off }
                await live.readFeatures()
                live.drafts[room] = "Only words"
                live.send(room)
                try expect(await waitUntil { live.outgoing.isEmpty }, "not sent")
                try expect(ids(sends.last) == nil && live.files(room).isEmpty, "files were sent or shown")
                return "nothing picked goes with the words, and no file shows"
            }),
            ("room-files.first-page", {
                guard let client = Connection.shared.client else { throw CheckFailed("not paired") }
                let path = "/api/bot-rooms/room-a/files/f1"
                let own = try client.chatThumbFileRequest(sessionId: "room-a", url: path, download: false, rangeEnd: 9)
                let chat = try client.chatThumbFileRequest(sessionId: "s1", url: "/chat-files/f1", download: false, rangeEnd: nil)
                try expect(own.url?.path == path && own.url?.query == nil, "a room's file is read at \(own.url?.absoluteString ?? "")")
                try expect(chat.url?.path == "/api/chat/artifacts/content", "a chat's file is read at \(chat.url?.absoluteString ?? "")")
                return "a video's first frame comes from the room's own address"
            }),
        ])
    }
}
#endif
