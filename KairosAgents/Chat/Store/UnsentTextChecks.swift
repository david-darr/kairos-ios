#if DEBUG
import Foundation

/// Checks that unsent words stay in their own box, come back, and never reach another account. The words are made up.
enum UnsentTextChecks {
    /// One phone: who it is paired as, and its file.
    private final class Phone {
        var account = "https://desk.example.com|alex"
        let file = URL.temporaryDirectory.appending(path: "unsent-\(UUID().uuidString).json")
        /// The app as it starts: nothing in memory.
        func open() -> UnsentText {
            let box = UnsentText(account: { self.account }, file: file)
            box.follow()
            return box
        }
        var hasFile: Bool { FileManager.default.fileExists(atPath: file.path) }
        func clean() { try? FileManager.default.removeItem(at: file) }
    }

    static func run() async -> [CheckOutcome] {
        await runChecks([
            ("box.each-its-own, closed and reopened", {
                let phone = Phone()
                defer { phone.clean() }
                let box = phone.open()
                let words = [UnsentText.chat("a"): "to a", UnsentText.chat("b"): "to b", UnsentText.bot("kip"): "to Kip",
                             UnsentText.bot("a"): "to a bot", UnsentText.newChat(inProject: nil): "new",
                             UnsentText.newChat(inProject: "p"): "new in p", UnsentText.room("a"): "to a room"]
                for (place, text) in words { box.set(text, at: place) }
                // Not flushed by hand: typing alone gets to the file.
                try expect(await waitUntil { phone.hasFile }, "nothing was saved")
                let again = phone.open()
                for (place, text) in words { try expect(again.text(place) == text, "\(place) holds \(again.text(place))") }
                try expect(again.rooms == ["a": "to a room"], "rooms \(again.rooms)")
                again.set("", at: UnsentText.chat("a"))
                again.flush()
                try expect(phone.open().text(UnsentText.chat("a")).isEmpty, "sent words came back")
                return "7 boxes, all back; a cleared one stays empty"
            }),
            ("box.another-account", {
                let phone = Phone()
                defer { phone.clean() }
                let box = phone.open()
                box.set("private", at: UnsentText.bot("kip"))
                box.set("room words", at: UnsentText.room("r"))
                box.flush()
                phone.account = "https://desk.example.com|sam"
                try expect(box.text(UnsentText.bot("kip")).isEmpty && box.rooms.isEmpty, "shown before the change was handled")
                box.follow()
                try expect(box.text(UnsentText.bot("kip")).isEmpty && !phone.hasFile, "kept for the other account")
                try expect(box.takeDroppedRooms() && !box.takeDroppedRooms(), "said once")
                box.set("mine", at: UnsentText.bot("kip"))
                box.flush()
                phone.account = "https://other.example.com|sam"
                try expect(phone.open().text(UnsentText.bot("kip")).isEmpty, "shown on another desktop")
                return "another account or desktop sees nothing"
            }),
            ("box.unpaired", {
                let phone = Phone()
                defer { phone.clean() }
                let box = phone.open()
                box.set("private", at: UnsentText.chat("a"))
                box.flush()
                box.erase()
                phone.account = UnsentText.sample
                box.follow()
                try expect(!phone.hasFile && box.text(UnsentText.chat("a")).isEmpty, "words outlived the pairing")
                box.set("sample words", at: UnsentText.chat("a"))
                box.flush()
                try expect(!phone.hasFile, "sample words were saved")
                return "gone with the pairing; samples are never saved"
            }),
            ("box.locked-file", {
                let phone = Phone()
                defer { phone.clean() }
                // A folder in the file's place: it is there and cannot be read.
                try FileManager.default.createDirectory(at: phone.file, withIntermediateDirectories: true)
                let box = phone.open()
                box.set("typed", at: UnsentText.chat("a"))
                box.flush()
                try expect(phone.hasFile && box.text(UnsentText.chat("a")) == "typed", "written over, or lost")
                try FileManager.default.removeItem(at: phone.file)
                box.flush()
                try expect(phone.open().text(UnsentText.chat("a")) == "typed", "not saved once it could be")
                return "an unreadable file is left alone, then saved"
            }),
            ("chat.new-left-and-back", {
                let project = "check-" + UUID().uuidString
                let first = ChatStore.shared.newModelChat(inProject: project)
                first.typed("half a thought")
                let back = ChatStore.shared.newModelChat(inProject: project)
                try expect(back.composer.text == "half a thought" && back.composer.card == nil, "came back as \(back.composer.text)")
                try expect(ChatStore.shared.newModelChat(inProject: project + "-2").composer.text.isEmpty, "shown in another project")
                try expect(ChatStore.shared.modelChat(nil).composer.text.isEmpty, "shown in a chat Make starts")
                back.sendComposer()
                back.typed("typed since")
                try expect(await waitUntil { back.id != nil }, "no chat was made")
                try expect(ChatStore.shared.newModelChat(inProject: project).composer.text.isEmpty, "New chat kept sent words")
                try expect(UnsentText.shared.text(UnsentText.chat(back.id ?? "")) == "typed since", "the made chat lost what was typed since")
                back.fill("")
                return "back in New chat; sending clears it; later words follow the chat"
            }),
            ("chat.failed-send-after-leaving", {
                let id = "check-unsent-" + UUID().uuidString
                let chat = ChatStore.shared.modelChat(id)
                chat.typed("first")
                chat.sendComposer()
                try expect(chat.composer.text.isEmpty && UnsentText.shared.text(UnsentText.chat(id)).isEmpty, "sending did not clear it")
                chat.typed("second")
                // No screen is up to put the words back.
                try expect(await waitUntil { chat.restoredDraft != nil }, "the refusal never came")
                try expect(UnsentText.shared.text(UnsentText.chat(id)) == "first\nsecond", "holds \(chat.composer.text)")
                chat.fill("")
                return "refused words come back before what was typed since"
            }),
            ("chat.edit-sets-aside", {
                let id = "check-edit-" + UUID().uuidString
                let chat = ChatStore.shared.modelChat(id)
                chat.typed("unsent")
                chat.beginEdit("an old message")
                chat.typed("an old message, changed")
                try expect(UnsentText.shared.text(UnsentText.chat(id)) == "unsent", "an edit was kept as unsent words")
                chat.endEdit()
                try expect(chat.composer.text == "unsent", "came back as \(chat.composer.text)")
                chat.fill("")
                return "an edit never replaces the unsent words"
            }),
            ("bots.each-its-own", {
                let one = ChatStore.shared.botChat("check-one"), two = ChatStore.shared.botChat("check-two")
                one.draft = "for one"
                try expect(two.draft.isEmpty && ChatStore.shared.botChat("check-one").draft == "for one", "mixed up")
                one.draft = ""
                try expect(UnsentText.shared.text(UnsentText.bot("check-one")).isEmpty, "not cleared")
                return "each bot has its own box"
            }),
            ("words.put-back", {
                try expect(UnsentText.putBack("a", before: "") == "a" && UnsentText.putBack("a", before: " a ") == "a", "doubled")
                try expect(UnsentText.putBack("a", before: "b") == "a\nb" && UnsentText.putBack("", before: "b") == "b", "lost")
                return "nothing doubled, nothing lost"
            }),
        ])
    }
}
#endif
