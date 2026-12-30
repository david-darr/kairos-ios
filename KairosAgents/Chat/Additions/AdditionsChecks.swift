import Foundation

// Checks for archiving, a bot in a chat and a bot's model for each job. All made up.

/// The desktop's answers through the real decoders, and the words the phone says about them.
nonisolated enum AdditionsDecodeChecks {
    private static func read<T: Decodable>(_ type: T.Type, _ json: String) throws -> T { try KJSON.decode(T.self, from: Data(json.utf8)) }
    private static func same<V: Equatable>(_ got: V, _ want: V) throws { if got != want { throw SampleMismatch("got \(got), want \(want)") } }

    static let all: [DecodeCheck] = [
        DecodeCheck("price.pause") {
            // A bot whose model has no price: nothing waits, so the card has no id, no Cancel and no Ask Kairos.
            let card = #"{"id":null,"kind":"chat","bot_id":"b1","bot_name":"Quill","session_id":"s1","state":"paused","reason":"price","title":"Paused: gpt-mini has no known price","body":"You have a monthly limit.","price":{"endpoint_id":"e1","model":"gpt-mini","name":"gpt-mini"}}"#
            let hold = try read(BotModelHoldDTO.self, card)
            try same([hold.jobID, hold.price?.model], [nil, "gpt-mini"])
            try same(BotModelWords.chatHoldButtons(hold).map(\.title), ["Add price", "Change model"])
            var job = hold
            job.jobID = "h1"
            try same(BotModelWords.holdButtons(job).map(\.title), ["Add price", "Change model", "Cancel the job"])
            // A sign-in that names no model can have no price.
            var signIn = hold
            signIn.price?.model = ""
            try same(BotModelWords.holdButtons(signIn).map(\.title), ["Change model"])
            // A chat opens with such a card, and with one this app cannot read.
            for (sent, kept) in [(card, true), (#"{"id":7,"state":[]}"#, false), ("null", false)] {
                let state = try read(BotChatStateDTO.self, #"{"messages":[],"running":false,"model_hold":\#(sent)}"#)
                try same(state.modelHold?.value != nil, kept)
            }
            // The list: idle says the label, work wins, an older desktop changes nothing, an unknown status is not Ready.
            func note(_ rest: String) throws -> String? { try read(AgentDTO.self, #"{"id":"b1","name":"Quill",\#(rest)}"#).statusNote }
            let paused = #""paused":{"reason":"price_unknown","label":"Paused: price unknown","text":"Paused: gpt-mini","endpoint_id":"e1","model":"gpt-mini","name":"gpt-mini"}"#
            try same([try note(#""status":"paused",\#(paused)"#), try note(#""status":"working",\#(paused)"#), try note(#""status":"idle""#), try note(#""status":"later""#)],
                     ["Paused: price unknown", nil, nil, "Status unknown"])
            return "no job, two ways on, the list's words"
        },
        DecodeCheck("price.save") {
            let sentence = "Paused: gpt-mini has no known price, and you have a monthly limit. Add its price or pick another model."
            try same([PricePause.refusal(APIError.server(status: 409, detail: sentence)), PricePause.refusal(APIError.server(status: 409, detail: "This routine is already running."))], [sentence, nil])
            // Four numbers or nothing: an open field is never 0, a thousands mark is never guessed.
            try same(["", " ", "0", "1.25", ".5", "1,250", "1.2.3", "-1", "1e3", "1000001"].map { PricePause.number($0, mark: ".") }, [nil, nil, 0, 1.25, 0.5, nil, nil, nil, nil, nil])
            try same([PricePause.number("1,25", mark: ","), PricePause.number("1.250", mark: ",")], [1.25, nil])
            try same(PricePause.rate(["1", "2", "", "0"], mark: ".") == nil, true)
            guard let rate = PricePause.rate(["1", "2", "0.1", "0"], mark: ".") else { throw SampleMismatch("no rate") }
            // The saved prices go along, and a list with one that cannot be read is not saved over.
            let saved = try read(BotPricesDTO.self, #"{"prices_override":{"mini-old":{"input":1.5,"output":6,"cache_read":0.15,"cache_write":1.875}}}"#)
            let body = PricePause.body(saved.pricesOverride, model: "gpt-mini", rate: rate)["prices_override"] as? [String: [String: Double]]
            try same(body?["mini-old"], ["input": 1.5, "output": 6, "cache_read": 0.15, "cache_write": 1.875])
            try same(body?["gpt-mini"], ["input": 1, "output": 2, "cache_read": 0.1, "cache_write": 0])
            try same((try? read(BotPricesDTO.self, #"{"prices_override":{"mini-old":{"input":1.5}}}"#)) == nil, true)
            let list = [BotPriceDTO(model: "a", name: "gpt"), BotPriceDTO(model: "b", name: "gpt-mini")]
            try same(PricePause.named(in: sentence, list)?.model, "b")
            // A computer that sends stop_at_limit pauses nothing: its line says what is not counted, and never "paused".
            let now = try read(PricePause.Limit.self, #"{"monthly_usd":40,"stop_at_limit":false}"#), before = try read(PricePause.Limit.self, #"{"monthly_usd":40}"#)
            try same([now.informs, before.informs], [true, false])
            try same(PricePause.limitLine(list, limited: true, informs: true), "No price is known for: gpt, gpt-mini. What it costs is not counted. Add a price to count it.")
            try same([PricePause.limitLine([], limited: true) == nil, PricePause.limitLine(list, limited: true) != PricePause.limitLine(list, limited: false)], [true, true])
            return "refusal, four numbers, the others kept"
        },
        DecodeCheck("archive.list") {
            let list = try read(ArchiveListDTO.self, """
            {"total": 3, "projects": [{"id": "p1", "name": "Bike shop", "count": 2}], "items": [
              {"id": "a", "title": "Stock check", "archived_at": 1764633600.5, "group": "g1", "project": "Bike shop", "with": 0, "schedule": "weekdays at 8:00", "bot": null, "surprise": [1]},
              {"id": "b", "title": "Tyre sizes", "archived_at": 1764633600, "group": "g1", "project": null, "with": 1, "schedule": null, "bot": null},
              {"id": "c", "title": "", "archived_at": 1761998400, "group": "g2", "with": 0, "bot": {"id": "quill", "name": "Quill", "color": "#aabbcc"}}]}
            """)
            let items = list.items ?? []
            try same(items.map { ArchiveWords.rowLine($0) }, ["Runs weekdays 8:00", "With 1 chat", "Quill"])
            try same(items.last?.name, "Chat")
            try same(ArchiveWords.months(items).map(\.items.count), [2, 1])
            return "\(items.count) chats, 2 months"
        },
        DecodeCheck("additions.where-the-switches-are") {
            // routes/phone_app_routes.py: session, and routes/field_report_routes.py: SCREENS, which has none of the three.
            let session = try read(PhoneSessionDTO.self, """
            {"account": {"username": "sample", "is_admin": true}, "device_id": "d1", "server": {"name": "Kairos", "version": "2.4.0-beta.2",
             "features": {"bot_model_choice": true, "chat_archive": true, "chat_archive_from_chat": false, "chat_bot": true}}}
            """)
            let on = session.server?.features?.on ?? []
            try same(["chat_archive", "chat_archive_from_chat", "chat_bot", "bot_model_choice"].map(on.contains), [true, false, true, true])
            let old = try read(PhoneSessionDTO.self, #"{"server": {"name": "Kairos", "version": "2.3.0"}}"#)
            try same(old.server?.features?.on ?? [], [])
            return "in the phone's session; none on an older desktop"
        },
        DecodeCheck("archive.open-chat") {
            // core/chat_archive.py: state. Every chat carries both with the feature on, so a wrong type closes every chat.
            func chat(_ state: String) throws -> ChatSessionDTO { try read(ChatSessionDTO.self, "{\"id\":\"a\",\"title\":\"Trip\",\"messages\":[],\(state)}") }
            let here = try chat(#""archived_at":null,"archive_waiting":false"#), waits = try chat(#""archived_at":null,"archive_waiting":true"#)
            let gone = try chat(#""archived_at":1764633600.5,"archive_waiting":false"#)
            try same([here.archiveWaiting, waits.archiveWaiting], [false, true])
            try same([here.archivedAt, gone.archivedAt], [nil, 1764633600.5])
            return "here, waiting, archived"
        },
        DecodeCheck("archive.any-form-opens") {
            // F93: whatever the desktop sends for these, the chat itself is read.
            func chat(_ state: String) throws -> ChatSessionDTO {
                try read(ChatSessionDTO.self, "{\"id\":\"a\",\"title\":\"Trip\",\"messages\":[{\"role\":\"user\",\"content\":\"Hi\"}]\(state)}")
            }
            let forms = ["true", "\"working\"", "1", "false", "\"\"", "0", "null", "[1]", "{\"why\":\"working\"}"]
            try same(try forms.map { try chat(",\"archive_waiting\":\($0)").archiveWaiting }, [true, true, true, false, false, false, nil, nil, nil])
            try same(try chat("").archiveWaiting, nil)
            let odd = try chat(",\"archived_at\":\"today\",\"attached_agent_id\":7,\"answerer\":\"kairos\",\"answer_faces\":[]")
            try same([odd.archivedAt == nil, odd.attachedAgentId == nil, odd.answerer == nil, odd.answerFaces == nil], [true, true, true, true])
            try same([odd.title, odd.messages?.first?.content == nil ? nil : "read"], ["Trip", "read"])
            let message = try read(ChatMessageDTO.self, #"{"role":"assistant","content":"Hi","answered_by":"Pia","answerer":true,"chat_archive":[]}"#)
            try same([message.answeredBy == nil, message.answerer == nil, message.chatArchive == nil], [true, true, true])
            let whole = try read(ChatMessageDTO.self, #"{"role":"assistant","content":"Hi","answered_by":{"id":"p","name":"Pia"}}"#)
            try same(whole.answeredBy?.name, "Pia")
            return "yes or no, words, a number, nothing and nonsense"
        },
        DecodeCheck("archive.desktop-answers") {
            // services/chat_archive_batches.py: apply's own words, and core/chat_archive.py: what was skipped.
            let card = ArchiveWords.card(try read(ArchiveBatchDTO.self, """
            {"id": "b", "state": "applied", "asked": 24, "done": 21, "waiting": 0, "missing": [], "problems": [
              {"id": "1", "title": "A", "why": "you wrote in it 3 minutes ago."}, {"id": "2", "title": "B", "why": "it was deleted."}, {"id": "3", "title": "C", "why": "it was archived already."}]}
            """))
            try same(card.notes.map(\.symbol), ["bubble.left", "trash", "archivebox"])
            try same(card.notes.first?.text, "A: you wrote in it 3 minutes ago.")
            let answer = try read(ArchiveAnswerDTO.self, #"{"group":"g","archived":[],"waiting":[],"skipped":[{"id":"a","title":"Trip","why":"already"}]}"#)
            try same(answer.skipped?.map(\.why), ["already"])
            return "three left alone, each with why"
        },
        DecodeCheck("archive.answer-words") {
            func words(_ json: String) throws -> String { ArchiveWords.archived(try read(ArchiveAnswerDTO.self, json)) }
            try same(try words(#"{"group":"g","archived":[{"id":"a","title":"Trip","with":0,"schedule":null}],"waiting":[],"skipped":[]}"#), "Archived “Trip”")
            try same(try words(#"{"group":"g","archived":[{"id":"a","title":"Trip","with":0,"schedule":"weekdays at 8:00"}],"waiting":[],"skipped":[]}"#), "Archived “Trip”. It still runs weekdays at 8:00.")
            try same(try words(#"{"group":null,"archived":[],"waiting":[{"id":"a","title":"Trip","why":"working"}],"skipped":[]}"#), "“Trip” archives when its reply ends.")
            try same(try words(#"{"group":null,"archived":[],"waiting":[{"id":"a","title":"Trip","why":"needs_you"}],"skipped":[]}"#), "“Trip” needs you first, then it archives.")
            try same(try words(#"{"group":"g","archived":[{"id":"a","with":2},{"id":"b","with":0}],"waiting":[{"id":"c","why":"working"}],"skipped":[]}"#), "Archived 4 chats. 1 goes when its reply ends.")
            return "5 sentences"
        },
        DecodeCheck("archive.card") {
            func card(_ json: String, _ left: Set<String> = []) throws -> ArchiveWords.Card { ArchiveWords.card(try read(ArchiveBatchDTO.self, json), left: left) }
            let preview = #"{"id":"b","state":"preview","reason":"Old","left":0,"items":[{"id":"1","title":"A","working":true,"with":0},{"id":"2","title":"B","schedule":"Mondays at 9:00","project_id":"p","project":"Bike"},{"id":"3","title":"C"}]}"#
            let whole = try card(preview)
            try same(whole.title, "Archive 3 chats?")
            try same(whole.notes.map(\.text), ["1 goes when its reply ends.", "1 schedule keeps running."])
            let fewer = try card(preview, ["1"])
            try same(fewer.title, "Archive 2 chats?")
            try same(fewer.sub, "1 of 3 left out")
            try same(try card(#"{"state":"applied","asked":24,"done":24,"waiting":0,"problems":[]}"#).title, "Archived 24 chats")
            let partly = try card(#"{"state":"applied","asked":24,"done":22,"waiting":0,"problems":[{"title":"A","why":"you wrote in it"},{"title":"B","why":"deleted"}]}"#)
            try same(partly.title, "Archived 22 of 24")
            try same(try card(#"{"state":"undone","back":24,"missing":[]}"#).title, "All 24 are back")
            try same(try card(#"{"state":"undone","back":23,"missing":[{"title":"A"}]}"#).sub, "A was deleted since")
            try same(try card(#"{"state":"cancelled"}"#).title, "Not archived")
            try same(ArchiveWords.card(nil).state, "gone")
            return "8 states"
        },
        DecodeCheck("setting.card") {
            func card(_ json: String) throws -> SettingChangeWords.Card { SettingChangeWords.card(try read(SettingChangeDTO.self, json)) }
            let made = try card(#"{"id":"a","setting":"reply_length","label":"Reply length","page":"chat","note":"","bot":"","kind":"normal","here":false,"state":"applied","device":"","before":"Direct","after":"Detailed","problem":""}"#)
            try same(made, .init(title: "Reply length", line: "Direct to Detailed", status: "Changed", undo: true))
            let there = try card(#"{"label":"Computer use","bot":"Pia","kind":"normal","here":true,"state":"waiting","before":"Off","after":"On","note":"It uses the screen."}"#)
            try same(there, .init(title: "Computer use, Pia", line: "Off to On", status: "Waiting for you", note: "Press Apply in Kairos on your computer.", cancel: true))
            // The desktop refuses these two from a phone, so the phone does not offer them.
            try same(try card(#"{"label":"Computer use","here":true,"state":"applied","before":"Off","after":"On"}"#).undo, false)
            try same(try card(#"{"label":"Motion","kind":"device","state":"applied","before":"On","after":"Off"}"#).undo, false)
            try same(try card(#"{"label":"Motion","kind":"device","state":"waiting","before":"","after":"Off"}"#).line, "Off")
            try same(try card(#"{"label":"Password","kind":"page","state":"page","before":"","after":"","note":"Its own page."}"#).open, true)
            try same(try card(#"{"label":"Quiet hours","state":"failed","before":"Off","after":"On","problem":"It was changed since."}"#).note, "It was changed since.")
            // services/chat_settings.py: view, for a list. Its two whole lists would hide what became of it.
            let list = try card(#"{"id":"b","title":"Models Pia may use","did":"Added Opus 5.6","label":"Models the bot may use","bot":"Pia","kind":"safety","here":false,"state":"applied","before":"Sonnet 5.6","after":"Sonnet 5.6, Opus 5.6"}"#)
            try same(list, .init(title: "Models Pia may use", line: "Added Opus 5.6", status: "Changed", undo: true))
            try same(try card(#"{"title":"Reply length","did":"","label":"Reply length","state":"applied","before":"Direct","after":"Detailed"}"#).line, "Direct to Detailed")
            return "7 states, and a list"
        },
        DecodeCheck("setting.messages") {
            let kept = #"{"role":"assistant","content":"Changed Reply length from Direct to Detailed.","type":"setting_change","setting_change":{"change_id":"abc"}}"#
            let odd = #"{"role":"assistant","content":"Changed Reply length.","type":"setting_change","setting_change":7}"#
            let chat = TranscriptParsing.entries([try read(ChatMessageDTO.self, kept), try read(ChatMessageDTO.self, odd)], modelName: "")
            try same(chat.map(\.settingChange), ["abc", nil])
            try same(chat.map(\.text), ["Changed Reply length from Direct to Detailed.", "Changed Reply length."])
            try same(chat.map(\.failure), [nil, nil])
            func bot(_ json: String, _ id: String) throws -> BotMessageDTO { try read(BotMessageDTO.self, #"{"id":"\#(id)","kind":"setting_change","# + String(json.dropFirst())) }
            let rows = TranscriptParsing.botEntries([try bot(kept, "1"), try bot(odd, "2")], botName: "Pia")
            try same(rows.map(\.settingChange), ["abc", nil])
            try same(rows.map(\.text), ["Changed Reply length from Direct to Detailed.", "Changed Reply length."])
            return "a card, or its sentence; never an empty row"
        },
        DecodeCheck("connectors.card") {
            func card(_ json: String) throws -> ConnectorGrantWords.Card { ConnectorGrantWords.card(try read(ConnectorGrantDTO.self, json)) }
            // services/connector_grants.py: view.
            let both = try card(#"{"id":"g","state":"preview","items":[{"kind":"bot","name":"Quill","before":[],"added":["Paper Files","Post Room"],"level":"read","notes":["Post Room is not included"],"result":null},{"kind":"task","name":"Monday report","before":["Post Room"],"added":["Paper Files"],"level":null,"notes":[],"result":null}]}"#)
            try same(both, .init(title: "Connectors for your bots and tasks", status: "Waiting for you", rows: [
                .init(name: "Quill", line: "Paper Files, Post Room: read only", notes: ["Post Room is not included"]), .init(name: "Monday report", line: "Paper Files")],
                                 allow: true, cancel: true))
            let done = try card(#"{"state":"applied","answered_on":"on Ana's phone","items":[{"kind":"bot","name":"Quill","added":["Paper Files"],"level":"write","result":"done"},{"kind":"bot","name":"Scout","added":["Paper Files"],"level":"read","result":"the bot was removed"}]}"#)
            try same(done, .init(title: "Connectors for your bots", status: "Applied on Ana's phone", rows: [
                .init(name: "Quill", line: "Paper Files: read and make changes"), .init(name: "Scout", line: "Paper Files: read only", result: "the bot was removed")], undo: true))
            try same(try card(#"{"state":"undone","answered_on":"on the computer","undone_on":"on Ana's phone","items":[]}"#).status, "Undone on Ana's phone")
            // Nothing may be allowed that the card does not say in full.
            for item in [#"{"kind":"bot","name":"Quill","added":["Paper Files"],"level":"everything"}"#, #"{"kind":"bot","name":"Quill","added":["Paper Files"]}"#,
                         #"{"kind":"bot","name":"Quill","added":[],"level":"read"}"#, #"{"kind":"bot","name":"","added":["Paper Files"],"level":"read"}"#,
                         #"{"kind":"task","name":"Report","added":["Paper Files"],"level":"write"}"#, #"{"kind":"room","name":"Shop","added":["Paper Files"]}"#] {
                let odd = try card(#"{"state":"preview","items":[{"kind":"bot","name":"Scout","added":["Post Room"],"level":"read"},"# + item + "]}")
                try same([odd.allow, odd.cancel, odd.note.isEmpty], [false, true, false])
            }
            try same(try card(#"{"state":"preview","items":[]}"#).allow, false)
            try same(try card(#"{"state":"later","items":[{"kind":"bot","name":"Scout","added":["Post Room"],"level":"read"}]}"#).allow, false)
            return "what it gives to whom, and no Allow for what it cannot say"
        },
        DecodeCheck("connectors.older-desktop") {
            // Kairos 2.3.5 (routes/phone_app_routes.py: session, _server) names no features, so no card is ever drawn there.
            let old = try read(PhoneSessionDTO.self, """
            {"account": {"username": "sample", "is_admin": true}, "device_id": "d1", "server": {"name": "Kairos", "version": "2.3.5"}, "addresses": [], "identity": null}
            """)
            try same((old.server?.features?.on ?? []).contains(DeskFeatures.Feature.connectorGrants.rawValue), false)
            let new = try read(PhoneSessionDTO.self, #"{"server": {"version": "2.4.0-beta.3", "features": {"connector_grants_on_phone": true}}}"#)
            try same((new.server?.features?.on ?? []).contains(DeskFeatures.Feature.connectorGrants.rawValue), true)
            return "nothing on 2.3.5"
        },
        DecodeCheck("connectors.messages") {
            let kept = #"{"role":"assistant","content":"Proposed connectors for 2 tasks.","type":"connector_grant","connector_grant":{"batch_id":"g1","count":2}}"#
            let odd = #"{"role":"assistant","content":"Proposed connectors for 2 tasks.","type":"connector_grant","connector_grant":7}"#
            let chat = TranscriptParsing.entries([try read(ChatMessageDTO.self, kept), try read(ChatMessageDTO.self, odd)], modelName: "")
            try same(chat.map(\.connectorGrant), ["g1", nil])
            try same(chat.map(\.text), Array(repeating: "Proposed connectors for 2 tasks.", count: 2))
            func bot(_ json: String, _ id: String) throws -> BotMessageDTO { try read(BotMessageDTO.self, #"{"id":"\#(id)","kind":"connector_grant","# + String(json.dropFirst())) }
            let rows = TranscriptParsing.botEntries([try bot(kept, "1"), try bot(odd, "2")], botName: "Pia")
            try same(rows.map(\.connectorGrant), ["g1", nil])
            try same(rows.map(\.text), Array(repeating: "Proposed connectors for 2 tasks.", count: 2))
            return "a card, or the sentence it always was"
        },
        DecodeCheck("chatbot.bars") {
            func bar(_ json: String) throws -> ChatBotWords.Bar? { ChatBotWords.bar(try read(ChatAnswererDTO.self, json)) }
            let bot = #""can_change":true,"bot":{"id":"p","name":"Pia","job":"Designer","avatar":{"shape":"cloud"}}"#
            try same(try bar("{\(bot),\"status\":\"ready\"}"), nil)
            try same(try bar("{\(bot),\"status\":\"off\"}")?.buttons.map(\.title), ["Ask Kairos", "Turn on"])
            try same(try bar("{\(bot),\"status\":\"archived\"}")?.text, "Pia is archived.")
            try same(try bar("{\(bot),\"status\":\"no_model\"}")?.blocks, true)
            try same(try bar("{\(bot),\"status\":\"ready\",\"waiting\":{\"index\":1,\"busy\":2}}")?.text, "Pia is busy. You are next.")
            try same(try bar("{\(bot),\"status\":\"ready\",\"pending\":{\"bot\":null}}")?.text, "Kairos answers after this reply.")
            try same(try bar("{\(bot),\"status\":\"ready\",\"moved\":{\"to\":{\"id\":\"1\",\"name\":\"Home\"},\"from\":{\"id\":\"2\",\"name\":\"Shop\"}}}")?.text, "Now in Home. Pia can use its files, not Shop’s.")
            try same(try bar(#"{"can_change":true,"bot":null,"status":"kairos","deleted":{"name":"Pia"}}"#)?.text, "Pia was deleted. Kairos answers now.")
            let guest = try bar(#"{"can_change":false,"bot":{"id":"p","name":"Pia"},"status":"off"}"#)
            try same(guest?.buttons.map(\.title), ["Ask Kairos"])
            return "9 states"
        },
        DecodeCheck("chatbot.line-and-access") {
            let first = try read(ChatAnswererLineDTO.self, #"{"id":"l","bot":{"id":"p","name":"Pia"},"before":null,"undo":true}"#)
            try same(ChatBotWords.line(first), "Pia answers from here")
            try same(ChatBotWords.canUndo(first, newest: true), false)
            let swapped = try read(ChatAnswererLineDTO.self, #"{"id":"l","bot":null,"before":{"id":"p","name":"Pia"},"undo":true}"#)
            try same(ChatBotWords.line(swapped), "Kairos answers from here")
            try same([ChatBotWords.canUndo(swapped, newest: true), ChatBotWords.canUndo(swapped, newest: false)], [true, false])
            let access = try read(ChatBotAccessDTO.self, #"{"bot":{"id":"p","name":"Pia"},"status":"ready","model":{"name":"Sonnet 5.6"},"brings":{"approvals":"Asks first","approval_mode":"ask","connections":[],"memory":"Its own notes"},"gives":{"project":null,"folder":null,"messages":"Everything said here"},"not_shared":["GitHub","Drive"]}"#)
            try same(ChatBotWords.brings(access).map(\.value), ["Asks first", "None", "Its own notes"])
            try same(ChatBotWords.gives(access).map(\.name), ["Project", "Messages"])
            try same(ChatBotWords.notShared(access), "Not shared: GitHub, Drive, connected for Kairos only.")
            return "Undo only where someone was replaced"
        },
        DecodeCheck("chatbot.reply-by") {
            let bot = try read(ChatAnsweredByDTO.self, #"{"id":"p","name":"Pia","job":"Designer"}"#), own = try read(ChatAnsweredByDTO.self, #"{"id":null,"name":"Kairos"}"#)
            try same(bot.name, "Pia")
            try same(own.id, nil)
            return "Pia, and Kairos without an id"
        },
        DecodeCheck("models.list") {
            let list = try read(BotModelListDTO.self, """
            {"bot_id": "p", "offered": true, "on": true, "usable": 0, "connected": true, "max": 12, "default": {"key": "a", "name": "Sonnet 5.6"}, "models": [
              {"key": "a", "endpoint_id": "e", "model": "s", "good_for": "everyday", "name": "Sonnet 5.6", "account": "Claude · Work", "kind": "claude_cli", "mark": "claude", "default": true, "ok": false, "why": "signed_out", "why_text": "Signed out"},
              {"key": "b", "good_for": "quick", "name": "Qwen 3", "account": "On your computer", "kind": "local", "mark": null, "ok": false, "why": "not_running", "why_text": "Not running"}]}
            """)
            try same(BotModelWords.switchLine(list), "None is connected. Jobs wait.")
            try same((list.models ?? []).map(BotModelWords.rowLine), ["Signed out", "Not running"])
            try same((list.models ?? []).map(BotModelWords.canFix), [true, true])
            let limit = try read(BotListModelDTO.self, #"{"key":"c","name":"Opus","ok":false,"why":"limit","why_text":"At its limit","until":1764633600}"#)
            try same([BotModelWords.isLost(limit), BotModelWords.canFix(limit)], [false, false])
            return "lost, not running and at its limit"
        },
        DecodeCheck("models.pick") {
            let pick = try read(BotModelPickDTO.self, #"{"key":"a","name":"Opus 5.6","mark":"claude","by":"bot","reason":"long write-up","detail":"A long write-up from nine pages.","not_used":[{"name":"Sonnet 5.6"},{"name":"Qwen 3","why":"not_running"}]}"#)
            try same(BotModelWords.pickLine(pick)?.why, "long write-up")
            try same(BotModelWords.pickDetail(pick), "A long write-up from nine pages.")
            try same(BotModelWords.notUsed(pick), "Sonnet 5.6, Qwen 3 (not running)")
            try same([BotModelWords.spell(250), BotModelWords.spell(3720), BotModelWords.spell(0.2)], ["4 min 10 s", "1 h 2 min", "1 s"])
            try same([BotModelWords.cost(0.38), BotModelWords.cost(0.004)], ["$0.38", "Under $0.01"])
            return "Opus 5.6 · long write-up"
        },
        DecodeCheck("models.hold-buttons") {
            func titles(_ reason: String, _ state: String = "waiting", _ fix: String = "[]") throws -> [String] {
                BotModelWords.holdButtons(try read(BotModelHoldDTO.self, "{\"id\":\"h\",\"state\":\"\(state)\",\"reason\":\"\(reason)\",\"fix\":\(fix)}")).map(\.title)
            }
            try same(try titles("none"), ["Connect a model"])
            try same(try titles("limit"), ["Use another model", "Cancel the job"])
            try same(try titles("lost", "waiting", #"[{"kind":"claude_cli","provider":"Claude","why":"signed_out"}]"#), ["Sign in to Claude", "Use another model"])
            try same(try titles("lost", "waiting", #"[{"kind":"local","name":"Qwen 3","why":"not_running"}]"#), ["Start Qwen 3", "Use another model"])
            try same(try titles("lost", "failed"), ["Try again", "Use another model"])
            try same(try titles("lost", "going"), [])
            // In the Inbox: a job nobody typed in a chat. Another model would not start it.
            try same([try titles("spend"), try titles("busy"), try titles("off")], [["Cancel the job"], ["Cancel the job"], ["Cancel the job"]])
            return "9 cards"
        },
        DecodeCheck("models.start-from-a-card") {
            // services/bot_model_holds.py: view. A fix has no `model`.
            let fixes = try read([BotModelHoldDTO.Fix].self, """
            [{"endpoint_id": "e1", "account": "On this computer", "provider": "Local", "kind": "local", "name": "qwen3-8b", "why": "not_running"},
             {"endpoint_id": "e2", "account": "Claude", "provider": "Claude", "kind": "claude_cli", "name": "Sonnet 5.6", "why": "signed_out"}]
            """)
            try same(fixes.map(BotModelWords.startable), ["qwen3-8b", nil])
            return "qwen3-8b is started by its name"
        },
        DecodeCheck("models.back-to-its-pick") {
            let own = LiveBackend.BotModelSend(endpoint: "ep-claude", version: "claude-sonnet-5-6", effort: "high")
            let follow = ChatSettings(approvals: [], followsBot: true)
            var set = ChatSettings()
            (set.modelID, set.versionID) = ("ep-codex", "gpt-6.1-sol")
            try same(LiveBackend.botModelSend(follow, picks: true, own: own), LiveBackend.BotModelSend())
            try same(LiveBackend.botModelSend(follow, picks: false, own: own), own)
            try same(LiveBackend.botModelSend(set, picks: true, own: own), LiveBackend.BotModelSend(endpoint: "ep-codex", version: "gpt-6.1-sol", effort: nil))
            return "no model named while the bot picks, its own when it does not"
        },
        DecodeCheck("live.item-fields") {
            // services/chat_live.py with chat_item_ids and chat_item_kinds: each packet names its item. The phone reads on.
            let packets = try read([ChatLivePacketDTO].self, """
            [{"type": "chunk", "sessionId": "s", "turnId": "t", "revision": 3, "chunk": "Hi", "kind": "text", "itemId": "t:text:0", "parentId": "t", "category": "answer", "evidence": null},
             {"type": "tool_step", "sessionId": "s", "turnId": "t", "revision": 4, "value": {"id": "1", "name": "read"}, "kind": "tool_step", "itemId": "t:step:0", "parentId": "t"},
             {"type": "file_status", "sessionId": "s", "turnId": "t", "revision": 5, "items": {"a": 1}, "kind": "file_status", "itemId": "t:files", "parentId": "t"}]
            """)
            try same(packets.map(\.type), ["chunk", "tool_step", "file_status"])
            try same([packets[0].chunk == "Hi", packets[1].step != nil, packets[2].items == nil], [true, true, true])
            return "named items, and a kind this app does not know"
        },
        DecodeCheck("models.in-a-chat") {
            let bot = #""session_id":"s","can_change":true,"bot":{"id":"p","name":"Pia"},"status":"no_model""#
            let hold = #"{"id":"h","kind":"chat","bot_id":"p","bot_name":"Pia","session_id":"s","state":"waiting","reason":"limit","until":1764633600.5,"missed":0,"job":"Write it","title":"Pia's models are used up","body":"This job starts by itself when one is free.","fix":[],"created_at":1,"index":4}"#
            let models = #"[{"key":"e|s|","endpoint_id":"e","model":"s","effort":null,"good_for":"hard","name":"Sonnet 5.6","account":"Claude","kind":"claude_cli","mark":"claude","ok":true,"why":null},7]"#
            let state = try read(ChatAnswererDTO.self, "{\(bot),\"model_hold\":\(hold),\"model_choice\":{\"on\":true,\"count\":1,\"usable\":1,\"models\":\(models),\"pinned\":\"e|s|\"}}")
            try same(state.modelHold?.value?.reason, "limit")
            try same(state.modelChoice?.value?.models?.map(\.key), ["e|s|"])
            try same(state.modelChoice?.value?.pinnedModel?.shownName, "Sonnet 5.6")
            try same(ChatBotWords.bar(state), nil)
            let picks = try read(ChatAnswererDTO.self, "{\(bot),\"model_hold\":null,\"model_choice\":{\"on\":true,\"models\":\(models),\"pinned\":null}}")
            try same([picks.modelHold == nil, picks.modelChoice?.value?.pinned == nil], [true, true])
            try same(ChatBotWords.bar(picks)?.key, "no_model")
            let old = try read(ChatAnswererDTO.self, "{\(bot)}"), odd = try read(ChatAnswererDTO.self, "{\(bot),\"model_hold\":7,\"model_choice\":\"odd\"}")
            try same([old.modelChoice == nil, odd.modelChoice?.value == nil, odd.modelHold?.value == nil, odd.bot?.name == "Pia"], [true, true, true, true])
            return "waiting, its own pick, an older desktop, odd values"
        },
        DecodeCheck("models.chat-buttons") {
            func titles(_ reason: String, _ state: String = "waiting") throws -> [String] {
                BotModelWords.chatHoldButtons(try read(BotModelHoldDTO.self, "{\"id\":\"h\",\"state\":\"\(state)\",\"reason\":\"\(reason)\",\"fix\":[{\"kind\":\"claude_cli\",\"provider\":\"Claude\",\"why\":\"signed_out\"}]}")).map(\.title)
            }
            let always = ["Ask Kairos", "Cancel the job"]
            try same(try titles("lost"), ["Sign in to Claude", "Use another model"] + always)
            try same(try titles("limit"), ["Use another model"] + always)
            try same(try titles("none"), ["Connect a model"] + always)
            try same(try titles("lost", "failed"), ["Try again", "Use another model"] + always)
            try same([try titles("spend"), try titles("busy"), try titles("off")], [always, always, always])
            try same(try titles("lost", "going"), [])
            return "Ask Kairos and Cancel on every one that waits"
        },
        DecodeCheck("models.chat-messages") {
            let messages = try read([ChatMessageDTO].self, """
            [{"role": "user", "content": "Write it"},
             {"role": "assistant", "content": "Here.", "run_id": "r1", "answered_by": {"id": "p", "name": "Pia"}, "model_pick": {"key": "a", "name": "Opus 5.6", "reason": "long write-up"}},
             {"role": "assistant", "content": "Odd.", "answered_by": {"id": "p", "name": "Pia"}, "model_pick": "odd"},
             {"role": "user", "content": "And this"},
             {"role": "assistant", "content": "You cancelled this.", "display_only": true, "kind": "stopped"}]
            """)
            let entries = TranscriptParsing.entries(messages, modelName: "Sonnet")
            try same(entries.map { $0.pick?.name }, [nil, "Opus 5.6", nil, nil, nil])
            try same(entries[1].runID, "r1")
            try same(entries[2].text, "Odd.")
            try same([entries[4].role == .note, entries[4].failure == nil], [true, true])
            return "the model under a reply, and the cancelled line"
        },
        DecodeCheck("models.pinned-in-bot-chat") {
            func pinned(_ value: String) throws -> String? { try read(BotModelChoiceDTO.self, "{\"on\":true,\"models\":[],\"pinned\":\(value)}").pinned }
            try same([try pinned("\"e|s|\""), try pinned("null"), try pinned("false")], ["e|s|", nil, nil])
            // The form builds 45 to 47 can read too (F93).
            try same([try pinned("true,\"pinned_key\":\"e|s|\""), try pinned("null,\"pinned_key\":null")], ["e|s|", nil])
            return "a key, or none"
        },
        DecodeCheck("models.routine-and-inbox") {
            let routine = try read(BotRoutineDTO.self, #"{"id":"r","bot_id":"p","model":null,"models":[{"key":"a","name":"Sonnet 5.6"},"odd"],"model_hold":{"id":"h","state":"waiting","reason":"limit","title":"Used up"},"recent_runs":[{"id":"x","status":"completed","model_pick":{"name":"Opus 5.6","reason":"hard job"}}]}"#)
            try same(routine.models?.compactMap(\.value).count, 1)
            try same(routine.modelHold?.value?.title, "Used up")
            try same(routine.recentRuns?.first?.value?.modelPick?.value?.name, "Opus 5.6")
            let old = try read(BotRoutineDTO.self, #"{"id":"r","bot_id":"p"}"#)
            try same(old.models == nil && old.modelHold == nil, true)
            let row = try read(BotInboxRowDTO.self, #"{"id":"item:1","kind":"model-hold","actions":[],"bucket":"needs-you","model_hold":{"id":"h","bot_id":"p","state":"waiting","reason":"none"}}"#)
            try same(row.modelHold?.value?.reason, "none")
            try same(BotsInboxWire.noticeLook(row.kind).needsYou, true)
            return "a routine's model, and the Inbox row"
        },
        DecodeCheck("approve.held-step") {
            // services/parked_steps.py: as_card. No choices, no revision, an empty target, and the text its lines shorten.
            let card = try read(BotCardDTO.self, #"{"id":"step-1","bot_id":"p","thread_id":"t","kind":"approval","parked":true,"status":"pending","waiting":true,"title":"Write a note","details":{"summary":"For Monday","lines":[{"label":"Text","value":"word word"},{"label":"","value":""}],"target":"","tool":"","whole":[{"label":"Text","value":"word word word"},{"label":"Odd","value":""}]},"choices":[],"created_at":1764633600.5,"expires_at":null,"outcome":{}}"#)
            guard let held = TranscriptParsing.request(card: card) else { throw SampleMismatch("no card") }
            let row = RequestChoices(held.choices)
            try same([row.no.map(\.label), [row.yes?.label ?? "none"], row.lasting.map(\.label)], [["Deny"], ["Allow once"], []])
            try same([held.held, held.target == "Text: word word", held.detail == "For Monday\nThe rest of the work goes on without it."], [true, true, true])
            try same(held.whole, [PendingRequest.Part(label: "Text", value: "word word word")])
            try same(held.choices.map { LiveBackend.cardAnswer(held, $0, revision: 0) }, [LiveBackend.CardAnswer(action: "deny"), LiveBackend.CardAnswer(action: "allow")])
            // An ordinary card is as before.
            let plain = try read(BotCardDTO.self, #"{"id":"c1","kind":"approval","status":"pending","revision":2,"title":"Run it?","details":{"summary":"","target":"ls"},"choices":[{"id":"once","label":"Allow once","behavior":"allow","scope":"once"}]}"#)
            let usual = TranscriptParsing.request(card: plain)
            try same([usual?.held == false, usual?.target == "ls", usual?.choices.map(\.id) == ["once"], usual?.whole.isEmpty == true], [true, true, true, true])
            try same(usual.map { LiveBackend.cardAnswer($0, $0.choices[0], revision: 2) }, LiveBackend.CardAnswer(action: "allow", choiceID: "once", remember: "once", revision: 2))
            return "Deny and Allow once, what it would do, and all of it"
        },
        DecodeCheck("make.finished-videos") {
            let read = try Self.read(MakeFinishedDTO.self, MakeFinishedSamples.list(pending: false))
            // One whose address leaves its folder and one without an id are not shown.
            try same([read.videos.count, read.skipped], [4, 2])
            try same(read.videos.map(\.place), [.chat, .bot("quill"), .room("launch", bot: "scout"), .chat])
            try same(read.videos.map(\.isForge), [false, false, false, true])
            try same(read.videos.map(\.plays), [true, true, true, false])
            try same(read.videos.map(\.fileName), ["garden tour.mp4", "news.mov", "x.mp4", "run.webm"])
            try same(read.videos.map { MakeHomeLive.finishedItem($0).detail }, ["0:04 · From a chat", "1:15 · From a chat", "From a chat", "0:12 · From a chat"])
            guard let base = APIClient.baseURL(from: "https://desk.example.com/kairos") else { throw SampleMismatch("no address") }
            let client = APIClient(base: base, token: "made-up")
            // The address is encoded already: once more would ask for a file that is not there.
            try same(client.makeFinishedRequest(read.videos[0].url, under: "/generated-files/").url?.absoluteString,
                     "https://desk.example.com/kairos/generated-files/1a2b3c4d5e6f_garden%20tour%20%231.mp4")
            try same(client.makeFinishedRequest(read.videos[0].picture ?? "", under: "/api/videos/finished/").url?.absoluteString,
                     "https://desk.example.com/kairos/api/videos/finished/0123456789abcdef01234567/picture?v=1793000300")
            for bad in ["https://else.example.com/generated-files/a.mp4", "/generated-files/../a.mp4", "/generated-files/a b.mp4", "/generated-files/a%zz.mp4", "/generated-files/"] {
                try same(MakeFinishedWire.path(bad, under: "/generated-files/") == nil, true)
            }
            return "four videos, their chats and their addresses"
        },
        DecodeCheck("approve.show-all") {
            // A bot's live card (bot_cards.py: open_card) and a model chat's request (core/permissions.py: Request.payload).
            #if DEBUG
            guard let mailing = TranscriptParsing.request(card: try read(BotCardDTO.self, String(decoding: SampleBackend.mailing, as: UTF8.self))) else { throw SampleMismatch("no card") }
            try same([mailing.held, mailing.detail.contains("board40")], [false, false])
            let parts = WholeText.parts(mailing), rows = WholeText.rows(parts)
            try same(parts.count, 40)
            try same([parts[19].label.contains("(Cc board20@garden.example)"), parts[39].label.contains("(Cc board40@garden.example)")], [true, true])
            try same([rows.contains { $0.text.contains("End of call 40.") }, rows.allSatisfy { LongText.fits($0.text, LongText.pagePiece) }, WholeText.opensInPlace(parts)], [true, true, false])
            #endif
            let live = try read(ChatPermissionDTO.self, #"{"id":"p1","kind":"permission","title":"Send an email","description":"To: sam@garden.example\nCc: ana@garden.example","whole":[{"label":"The whole text","value":"Dear Sam"},{"label":"Empty","value":""}],"choices":[]}"#)
            try same(TranscriptParsing.request(live).map(WholeText.parts), [PendingRequest.Part(label: "The whole text", value: "Dear Sam")])
            // An older desktop sends none: only what the card itself cuts is behind Show all.
            var old = PendingRequest(id: "o", kind: .approval, channel: .permission, title: "Run a command?", detail: "", target: "ls")
            try same(WholeText.parts(old).isEmpty, true)
            old.target = String(repeating: "word ", count: 60)
            old.detail = String(repeating: "All of it. ", count: 500)
            try same(WholeText.parts(old).map(\.value), [old.detail, old.target ?? ""])
            let row = try read(BotInboxRowDTO.self, #"{"id":"review:1","kind":"review","whole":[{"label":"The whole text","value":"Dear Sam"}]}"#)
            try same(TranscriptParsing.whole(row.whole).map(\.value), ["Dear Sam"])
            return "everyone in To and Cc, and every text"
        },
    ]
}

#if DEBUG
/// The whole path against the made-up desktop: store, requests and what the screens would show.
enum AdditionsChecks {
    private static var desk: ChatsStandIn { .shared }
    private static var store: ChatStore { .shared }

    private static func fresh(_ arrange: String = "") async {
        desk.reset()
        ChatsWire.forgetKept()
        desk.on = ["chat_archive", "chat_archive_from_chat", "chat_bot", "bot_model_choice"]
        desk.delay = 0
        desk.arrange(arrange)
        ActionNotices.shared.clear()
        await DeskFeatures.shared.refresh(force: true)
        store.letBack()
        await store.refreshHome()
        await ChatArchive.shared.refresh()
    }
    private static func atHome(_ id: String) -> Bool { store.conversations.contains { $0.id == id } }

    static func run() async -> [CheckOutcome] {
        let before = (desk.on, desk.delay)
        let outcomes = await runChecks([
            ("approve.lasting-twice", {
                // core/approval_confirm.py. The first answer changes nothing; the same one with the code does.
                let chat = "/api/permissions/req/answer", grant = "/api/phone/connector-grants/g1/apply"
                let done = #"{"status":"answered"}"#, applied = #"{"state":"applied","items":[]}"#
                let desk = try DeskStub.client(["POST " + chat: .init(json: done, confirm: "ab12"), "POST " + grant: .init(json: applied, confirm: "cd34")])
                _ = try await desk.client.permissionAnswer("req", choice: "session")
                let given: ConnectorGrantDTO = try await desk.client.confirmed(grant)
                try expect(given.state == "applied", "the card says \(given.state ?? "nothing")")
                try expect(DeskStub.log(desk.host) == ["POST " + chat, "POST " + chat, "POST " + grant, "POST " + grant], "\(DeskStub.log(desk.host))")
                try expect(DeskStub.sent(desk.host) == [#"{"choice":"session"}"#, #"{"choice":"session","confirm":"ab12"}"#, "{}", #"{"confirm":"cd34"}"#],
                           "\(DeskStub.sent(desk.host))")
                // "Allow once", and a desktop that asks for no code: sent once.
                let plain = try DeskStub.client(["POST " + chat: .init(json: done)])
                _ = try await plain.client.permissionAnswer("req", choice: "once")
                try expect(DeskStub.log(plain.host).count == 1, "sent \(DeskStub.log(plain.host).count) times")
                // A code that is not taken, and a refusal: never sent on and on.
                for (answer, times) in [(DeskStub.Answer(confirm: "ab12", takes: false), 2), (DeskStub.Answer(status: 409, json: #"{"detail":"Gone"}"#), 1)] {
                    let no = try DeskStub.client(["POST " + chat: answer])
                    var why = ""
                    do { _ = try await no.client.permissionAnswer("req", choice: "session") } catch { why = APIError.plain(error) }
                    try expect(!why.isEmpty && !why.contains("confirm code") && DeskStub.log(no.host).count == times, "\(why), \(DeskStub.log(no.host).count) times")
                }
                return "twice where it lasts, once where it does not"
            }),
            ("approve.on-2.3.5", {
                // Kairos 2.3.5, word for word: what it offers (core/permissions.py: _default_choices, _bot_choices) and what it
                // answers (routes/permission_routes.py: answer). Every lasting choice of its card goes through; the others are sent once.
                let asks = """
                {"id":"req","kind":"permission","tool":"write","target":"notes.md","title":"Write notes.md?","description":"","choices":[
                 {"id":"once","label":"Allow once","behavior":"allow","scope":"once"},
                 {"id":"session","label":"Always in this chat (notes.md)","behavior":"allow","scope":"session"},
                 {"id":"forever","label":"Always allow notes.md","behavior":"allow","scope":"forever"},
                 {"id":"team","label":"Allow for the whole team","behavior":"allow","scope":"team"},
                 {"id":"command","label":"Always allow this exact command here","behavior":"allow","scope":"command"},
                 {"id":"reject","label":"Reject","behavior":"deny","scope":"once"}]}
                """
                guard let card = TranscriptParsing.request(try KJSON.decode(ChatPermissionDTO.self, from: Data(asks.utf8))) else { throw CheckFailed("no card") }
                let row = RequestChoices(card.choices), path = "POST /api/permissions/req/answer", done = #"{"status":"answered"}"#
                try expect(row.lasting.map(\.id) == ["session", "forever", "team", "command"], "\(row.lasting.map(\.id))")
                for choice in row.lasting {
                    let desk = try DeskStub.client([path: .init(json: done, confirm: "9f3ac01b")])
                    _ = try await desk.client.permissionAnswer(card.id, choice: choice.id)
                    let first = #"{"choice":"\#(choice.id)"}"#, second = #"{"choice":"\#(choice.id)","confirm":"9f3ac01b"}"#
                    try expect(DeskStub.sent(desk.host) == [first, second], "\(DeskStub.sent(desk.host))")
                }
                for choice in [row.yes, row.no.first].compactMap({ $0 }) {
                    let desk = try DeskStub.client([path: .init(json: done)])
                    _ = try await desk.client.permissionAnswer(card.id, choice: choice.id)
                    try expect(DeskStub.sent(desk.host) == [#"{"choice":"\#(choice.id)"}"#], "\(DeskStub.sent(desk.host))")
                }
                return "in this chat, always, team and command twice; once and Reject one time"
            }),
            ("archive.one-and-undo", {
                await fresh()
                try expect(atHome("c-trip"), "the chat is not on Home to begin with")
                let was = ChatArchive.shared.total
                await ChatArchive.shared.archive(["c-trip"], title: "Weekend trip plan")
                try expect(!atHome("c-trip"), "still on Home")
                try expect(ChatArchive.shared.total == was + 1, "count \(ChatArchive.shared.total), was \(was)")
                try expect(ActionNotices.shared.now?.action == "Undo", "no Undo")
                ActionNotices.shared.press()
                try expect(await waitUntil { atHome("c-trip") }, "Undo did not bring it back")
                try expect(await waitUntil { ChatArchive.shared.total == was }, "count \(ChatArchive.shared.total) after Undo")
                return "gone, then back"
            }),
            ("archive.while-working", {
                await fresh()
                await ChatArchive.shared.archive(["c-zip"])
                try expect(atHome("c-zip"), "a chat still working left at once")
                try expect(ChatArchive.shared.waiting("c-zip") != nil, "it does not say it waits")
                await ChatArchive.shared.keep("c-zip")
                try expect(ChatArchive.shared.waiting("c-zip") == nil && atHome("c-zip"), "Undo did not keep it")
                return "waits for its reply; Undo keeps it"
            }),
            ("archive.refused", {
                await fresh("archive-refused")
                await ChatArchive.shared.archive(["c-trip"], title: "Weekend trip plan")
                try expect(atHome("c-trip"), "the row left though nothing was archived")
                try expect(ActionNotices.shared.now?.text == "Could not archive “Weekend trip plan”.", ActionNotices.shared.now?.text ?? "no notice")
                desk.failing = [:]
                ActionNotices.shared.press()
                try expect(await waitUntil { !atHome("c-trip") }, "Try again did nothing")
                return "says so, and Try again works"
            }),
            ("archive.several-and-never-deletes", {
                await fresh()
                await ChatArchive.shared.archive(["c-trip", "c-bike", "c-inbox"])
                try expect(!atHome("c-trip") && !atHome("c-bike") && !atHome("c-inbox"), "not all left")
                try expect(!desk.calls.contains { $0.hasPrefix("DELETE") }, "something was deleted")
                try expect(["c-trip", "c-bike", "c-inbox"].allSatisfy(desk.isArchived), "not all are in the archive")
                return ActionNotices.shared.now?.text ?? "no words"
            }),
            ("archive.restore-by-writing", {
                await fresh()
                let chat = store.modelChat("k-1")
                await chat.load()
                try expect(chat.archivedAt != nil, "an archived chat does not know it is")
                chat.send("One more thing")
                try expect(await waitUntil(5) { !desk.isArchived("k-1") && chat.archivedAt == nil }, "writing did not bring it back")
                return "back on Home"
            }),
            ("archive.old-desktop", {
                await fresh()
                desk.on = []
                await DeskFeatures.shared.refresh(force: true)
                try expect(!ChatArchive.shared.on && ChatArchive.shared.total == 0, "archive shows")
                try expect(!store.modelChat("c-garden").answerer.canChange, "the Bot row shows")
                try expect(!BotModels.of("quill").offered, "the model switch shows")
                return "nothing of the three shows"
            }),
            // Call in an ordinary chat: only where the desktop takes it. 2.3 has no route to ask; beta 2 answers no.
            ("calls.only-where-taken", {
                let calls = ChatCalls.shared
                defer { desk.chatCalls = true }
                desk.reset()
                desk.chatCalls = true
                await calls.refresh(force: true)
                try expect(calls.offered, "a desktop that takes calls has no Call")
                desk.failing = ["GET /api/agent-calls/features": 0]
                await calls.refresh(force: true)
                try expect(calls.offered, "one lost read took Call away")
                desk.failing = [:]
                desk.chatCalls = false
                await calls.refresh(force: true)
                try expect(!calls.offered, "Call is offered with chat_calls off")
                desk.chatCalls = true
                await calls.refresh(force: true)
                desk.chatCalls = nil
                await calls.refresh(force: true)
                try expect(!calls.offered, "Call is offered on a desktop without the route")
                desk.chatCalls = true
                await calls.refresh(force: true)
                calls.refused()
                try expect(!calls.offered, "Call stays after the desktop refused it")
                await calls.refresh(force: true)
                try expect(calls.offered, "Call never comes back")
                return "on: Call; off or an older desktop: none"
            }),
            // A chat can be on screen before the switches are read: a start from a notification.
            ("bot.open-before-the-switches", {
                await fresh()
                desk.on = []
                await DeskFeatures.shared.refresh(force: true)
                let chat = store.modelChat("c-bike")
                store.chatOnScreen(chatID: "c-bike", botID: nil, true)
                defer { store.chatOnScreen(chatID: "c-bike", botID: nil, false) }
                await chat.load()
                try expect(chat.answerer.state == nil, "the chat already knows who answers")
                desk.on = ["chat_archive", "chat_bot"]
                await DeskFeatures.shared.refresh(force: true)
                await store.refreshHome()
                try expect(chat.answerer.canChange, "the open chat has no Bot row until it is opened again")
                return "the Bot row comes with the switches"
            }),
            ("bot.add-switch-undo", {
                await fresh()
                let chat = store.modelChat("c-trip")
                await chat.load()
                try expect(desk.answerer("c-trip") == nil, "the chat itself says who answers, as no desktop does before a bot was added")
                try expect(chat.answerer.bot == nil && chat.answerer.canChange, "does not start with Kairos, or no bot can be added")
                await chat.answerer.choose(ChatsStandIn.face("scout"))
                try expect(chat.answerer.bot?.id == "scout", "Scout was not added")
                try expect(desk.lastBody["bot_id"] as? String == "scout", "sent \(desk.lastBody)")
                try expect(await waitUntil { chat.entries.contains { $0.answererLine?.bot?.id == "scout" } }, "no line in the chat")
                await chat.answerer.choose(nil)
                try expect(desk.lastBody["bot_id"] is NSNull, "Kairos was not sent as null")
                let line = chat.entries.last { $0.answererLine != nil }?.answererLine
                try expect(line.map { ChatBotWords.canUndo($0, newest: true) } == true, "the newest line has no Undo")
                await chat.answerer.undo(line: line?.id)
                try expect(chat.answerer.bot?.id == "scout", "Undo did not bring Scout back")
                return "Scout, Kairos, Undo"
            }),
            ("bot.reply-is-its-own", {
                await fresh()
                let chat = store.modelChat("c-garden")
                await chat.load()
                chat.send("Which bed gets the sun?")
                try expect(await waitUntil(25) { !chat.isBusy && chat.entries.last { $0.answeredBy != nil }?.answeredBy?.id == "quill" }, "the reply does not say Quill wrote it")
                return "headed Quill"
            }),
            ("bot.off-blocks-and-turns-on", {
                await fresh("bot-off")
                let answerer = store.modelChat("c-garden").answerer
                answerer.chatID = "c-garden"
                await answerer.refresh()
                try expect(answerer.blocks && answerer.bar?.key == "off", "bar \(answerer.bar?.key ?? "none")")
                await answerer.press(.askKairos)
                try expect(!answerer.blocks && answerer.forKairos, "Ask Kairos did not open the prompt")
                await answerer.press(.undoKairos)
                await answerer.press(.turnOn)
                try expect(answerer.bar == nil, "still \(answerer.bar?.text ?? "")")
                return "off, Ask Kairos, Turn on"
            }),
            ("bot.kept-on-the-desktop", {
                await fresh("bot-desk-only")
                let access = "/api/chat-bot/chats/c-trip/access", chats = "/api/chat-bot/bots/quill/chats"
                func asked(_ path: String) -> Int { desk.calls.filter { $0 == "GET \(path)" }.count }
                let was = (asked(access), asked(chats))
                for _ in 1...2 {
                    let one: ChatBotAccessDTO? = try await ChatsWire.askUnlessKept(.access, access)
                    let list: ChatBotChatsDTO? = try await ChatsWire.askUnlessKept(.chats, chats)
                    try expect(one == nil && list == nil, "it was read")
                }
                try expect(asked(access) == was.0 + 1 && asked(chats) == was.1 + 1, "asked again for what a phone may not open")
                // A desktop that opens it is read as before.
                await fresh()
                let open: ChatBotAccessDTO? = try await ChatsWire.askUnlessKept(.access, access)
                try expect(open?.brings != nil && !ChatsWire.keeps(.access), "an open desktop is not read")
                return "asked once, then not again; an open one is read"
            }),
            ("bot.refused", {
                await fresh("bot-refused")
                let answerer = store.modelChat("c-trip").answerer
                answerer.chatID = "c-trip"
                await answerer.choose(ChatsStandIn.face("scout"))
                try expect(answerer.bar?.failed == true, "no failed bar")
                desk.failing = [:]
                await answerer.press(.retry)
                try expect(answerer.bot?.id == "scout", "Try again did not add it")
                return "says so, and Try again adds it"
            }),
            ("models.list-changes", {
                await fresh()
                let models = BotModels.of("quill")
                await models.load(fresh: true)
                let start = models.models.map(\.key)
                try expect(start.count == 4, "\(start.count) models")
                let last = models.models[3]
                try expect(await models.remove(last), models.problem ?? "not removed")
                ActionNotices.shared.press()
                try expect(await waitUntil { models.models.map(\.key) == start }, "Undo put it back as \(models.models.map(\.key))")
                try expect(!(await models.remove(models.models[0])), "the default was removed")
                try expect(models.problem != nil, "nothing said why")
                await models.makeDefault(models.models[1])
                try expect(models.models.first?.key == start[1], "the default did not change")
                await models.setGoodFor(models.models[1], "hard")
                try expect(models.models[1].goodFor == "hard", "good for \(models.models[1].goodFor ?? "nothing")")
                return "remove, Undo, default, good for"
            }),
            ("models.hold", {
                await fresh("hold-lost")
                let chat = store.botChat("quill")
                await chat.load()
                try expect(chat.hold?.state == "waiting", "no waiting card")
                await chat.actOnHold("use", ["endpoint_id": "ep-codex", "model": "gpt-6.1-sol"])
                try expect(desk.calls.contains { $0.hasSuffix("/bot-model-holds/hold-1/use") }, "nothing was sent")
                try expect(chat.hold?.state != "waiting", "it still waits")
                return "another model starts the job"
            }),
            ("models.hold-cancel", {
                await fresh("hold-limit")
                let chat = store.botChat("quill")
                await chat.load()
                try expect(chat.hold?.reason == "limit", "no card")
                await chat.actOnHold("cancel")
                try expect(chat.hold == nil, "the card stayed")
                return "gone"
            }),
        ])
        desk.reset()
        (desk.on, desk.delay) = before
        await DeskFeatures.shared.refresh(force: true)
        return outcomes
    }
}
#endif
