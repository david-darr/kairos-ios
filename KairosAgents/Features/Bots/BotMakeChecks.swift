import SwiftUI

/// Checks for making a bot while paired: what is read, the one body that is sent, and that one form makes one bot.
/// The data is made up.
nonisolated enum BotMakeChecks {
    static let defaultsJSON = """
    {"defaults": {"role": "Helps out", "soul": "Be brief.", "color": "#e8c39e", "keep_signed_in": true,
      "memory_seed": [{"section": "Preferences", "text": "Short answers."}], "daily_run_cap": 20,
      "routines": [{"name": "Morning note", "prompt": "Say what is new.", "schedule_kind": "daily", "run_time": "07:30", "report_when": "always"}]},
     "model_selection": {"endpoint_id": "e1", "model_override": null, "model_effort": null, "source": "x"},
     "suggested_name": "Juniper"}
    """

    static let presetsJSON = """
    [{"id": "p1", "name": "Shop helper", "role": "Compares prices", "blurb": "", "soul": "Compare three shops.",
      "avatar": {"version": 4, "character": "ajar", "shape": "tall", "color": "#CDBFD9", "eyes": "sleepy", "glasses": "round", "extra": "none", "texture": "clay"},
      "routines": [{"name": "Weekly look", "prompt": "Look again.", "schedule_kind": "daily", "run_time": "09:00", "weekdays": [0, 4], "time_zone": "Europe/Paris", "report_when": "notable"}],
      "memory_seed": [], "source": "saved"}, "not a preset"]
    """

    static let templatesJSON = """
    {"teams": {"version": 1}, "ready": {"version": 1, "categories": [{"id": "everyday", "label": "Everyday"}, {"id": "work", "label": "Work"}],
     "bots": [{"id": "compass", "category": "everyday", "name": "Compass", "role": "Plans the day and keeps the list honest",
       "blurb": "Turns a pile of intentions into an order you can follow.", "try_asking": "What fits today, and in what order?", "soul": "Plan the day.",
       "look": {"color": "b9d2e3", "shape": "squircle", "acc": "scarf"}, "memory_seed": [{"section": "About this work", "text": "Keeps a daily plan."}],
       "routines": [{"name": "Morning plan", "prompt": "Write the plan.", "schedule_kind": "interval", "interval_seconds": 5400, "report_when": "always"}]},
      {"id": "margin", "category": "work", "name": "Margin", "role": "Reads long papers and says what matters",
       "blurb": "Brings back the point, with the page it came from.", "try_asking": "What does this report ask of us?", "soul": "Read closely.",
       "look": {"color": "b5c7a5", "shape": "tall", "acc": "spectacles"}}]}}
    """

    private static func defaults() throws -> BotMakeDefaultsDTO? {
        try KJSON.decode(BotMakeDefaultsViewDTO.self, from: defaultsJSON).defaults
    }

    private static func expect(_ held: Bool, _ what: String) throws {
        if !held { throw SampleMismatch(what) }
    }

    private static func profile(_ body: [String: Any]) -> [String: Any] { body["profile"] as? [String: Any] ?? [:] }

    static let all: [DecodeCheck] = [
        DecodeCheck("botmake.simple") {
            let saved = try defaults()
            let base = BotMakeWire.blank(saved)
            try expect(base.job == "Helps out" && base.colorHex == 0xE8C39E && base.routines.count == 1, "defaults under a blank bot")
            var draft = base
            draft.name = "  Juniper   Two "
            draft.colorHex = 0xB5C7A5
            let body = BotMakeWire.body(draft, base: base, defaults: saved)
            try expect(JSONSerialization.isValidJSONObject(body), "not JSON")
            try expect(Set(body.keys) == ["profile", "approval_mode", "use_defaults", "origin"], "simple keys \(body.keys.sorted())")
            try expect(body["use_defaults"] as? Bool == true && body["approval_mode"] as? String == "full", "defaults and approval")
            let sent = profile(body)
            try expect(sent["name"] as? String == "Juniper Two" && sent["color"] as? String == "#b5c7a5", "name and colour")
            try expect((sent["avatar"] as? [String: Any])?["shape"] as? String == "round", "look")
            return "a name and a look; the desktop fills the rest"
        },
        DecodeCheck("botmake.more") {
            let saved = try defaults()
            let base = BotMakeWire.blank(saved)
            var draft = base
            draft.name = "Juniper"
            draft.introduction = "Hello"
            draft.notes = []
            draft.routines[0].on = false
            draft.toolServers = ["m2", "m1"]
            draft.channel = "telegram"
            draft.approval = .edits
            draft.modelTouched = true
            draft.modelID = "e2"
            let body = BotMakeWire.body(draft, base: base, defaults: saved)
            try expect((body["routines"] as? [Any])?.isEmpty == true && (body["memory_seed"] as? [Any])?.isEmpty == true, "cleared lists are sent")
            try expect(body["integration_ids"] as? [String] == ["m1", "m2"] && body["keep_signed_in"] as? Bool == true, "access")
            try expect(body["approval_mode"] as? String == "edits" && body["use_defaults"] as? Bool == true, "approval")
            let model = body["model"] as? [String: Any]
            try expect(model?["endpoint_id"] as? String == "e2" && model?["model_override"] is NSNull, "model")
            try expect(profile(body)["deliver_to_channel"] as? String == "telegram", "channel")
            draft.instructions = ""
            let cleared = BotMakeWire.body(draft, base: base, defaults: saved)
            try expect(cleared["use_defaults"] as? Bool == false && profile(cleared)["soul"] as? String == "", "a cleared text stays cleared")
            return "everything changed is sent; cleared stays cleared"
        },
        DecodeCheck("botmake.approval") {
            let saved = try defaults()
            func sent(_ draft: NewBotDraft) -> String? { BotMakeWire.body(draft, base: draft, defaults: saved)["approval_mode"] as? String }
            var start = BotMakeWire.starters[0]
            for kind in [BotMakeWire.StartKind.preset, .ready, .sentence] {
                start.approvalMode = nil
                try expect(sent(BotMakeWire.draft(from: start, kind: kind, defaults: saved, taken: [])) == "full", "\(kind) names none")
                start.approvalMode = "auto"
                try expect(sent(BotMakeWire.draft(from: start, kind: kind, defaults: saved, taken: [])) == "auto", "\(kind) names auto")
            }
            let named = try KJSON.decode(BotMakeDefaultsViewDTO.self, from: #"{"defaults": {"approval_mode": "edits"}}"#).defaults
            try expect(sent(BotMakeWire.blank(named)) == "edits", "a saved default is kept")
            start.approvalMode = nil
            try expect(sent(BotMakeWire.draft(from: start, kind: .preset, defaults: named, taken: [])) == "edits", "the default is under a start")
            var changed = BotMakeWire.blank(saved)
            changed.approval = .ask
            try expect(sent(changed) == "ask", "changed to Ask on the form")
            try expect(sent(BotMakeWire.blank(saved, approval: .ask)) == "ask" && BotMakeWire.named("custom") == .ask
                       && BotMakeWire.named("whatever") == nil, "an account that starts at Ask")
            return "Full unless something names another"
        },
        DecodeCheck("botmake.preset") {
            let saved = try defaults()
            let list = BotSetWire.items(try KJSON.decode([BotSetLossy<BotMakeStartDTO>].self, from: presetsJSON)).items
            try expect(list.count == 1, "a broken preset is left out")
            var draft = BotMakeWire.draft(from: list[0], kind: .preset, defaults: saved, taken: ["shop helper", "Shop helper 2"])
            try expect(draft.name == "Shop helper 3" && draft.accessory == .spectacles && draft.shape == .tall, "start \(draft.name)")
            let body = BotMakeWire.body(draft, base: draft, defaults: saved)
            let look = profile(body)["avatar"] as? [String: Any]
            try expect(look?["eyes"] as? String == "sleepy" && look?["version"] as? Int == 4, "the stored look is kept whole")
            try expect((body["origin"] as? [String: Any])?["id"] as? String == "p1", "origin")
            let routine = (body["routines"] as? [[String: Any]])?.first
            try expect(routine?["weekdays"] as? [Int] == [0, 4] && routine?["time_zone"] as? String == "Europe/Paris"
                       && routine?["run_time"] as? String == "09:00" && routine?["report_when"] as? String == "notable", "routine")
            draft.colorHex = 0xD9B260
            let changed = profile(BotMakeWire.body(draft, base: draft, defaults: saved))["avatar"] as? [String: Any]
            try expect(changed?["version"] as? Int == 4 && changed?["color"] as? String == "#D9B260" && changed?["glasses"] as? String == "round"
                       && changed?["eyes"] as? String == "sleepy" && changed?["shape"] as? String == "tall", "a new colour changes the colour alone")
            return "a preset keeps its look, days and time zone"
        },
        DecodeCheck("botlook.kept") {
            func look(_ json: String) throws -> AgentAvatarDTO { try KJSON.decode(AgentAvatarDTO.self, from: json) }
            func same(_ sent: [String: Any], _ json: String) throws -> Bool { try look(json).raw == AgentAvatarDTO(sent: sent).raw }
            let cat = try look(##"{"version":4,"character":"ajar","shape":"cat","color":"#B9D2E3","eyes":"wide","glasses":"round","extra":"cape","texture":"clay","equipment":"longbow","later":"kept"}"##)
            let blue = cat.with(shape: nil, color: 0xD9B260, accessory: nil)
            try expect(try same(blue, ##"{"version":4,"character":"ajar","shape":"cat","color":"#D9B260","eyes":"wide","glasses":"round","extra":"cape","texture":"clay","equipment":"longbow","later":"kept"}"##),
                       "a new colour keeps the cat and all it wears")
            let laurel = cat.with(shape: .tall, color: nil, accessory: .laurel)
            try expect(laurel["shape"] as? String == "tall" && laurel["glasses"] as? String == "none" && laurel["extra"] as? String == "laurel"
                       && laurel["eyes"] as? String == "wide" && laurel["equipment"] as? String == "longbow" && laurel["acc"] == nil, "a new shape and accessory")
            try expect(cat.accessory == .spectacles && AgentAvatarDTO(sent: laurel).accessory == .laurel, "a version 4 accessory is shown")
            let old = try look(##"{"version":3,"character":"ajar","shape":"round","color":"#D9B260","acc":"quill","finish":"halftone"}"##)
            try expect(try same(old.with(shape: nil, color: nil, accessory: .spectacles), ##"{"version":3,"character":"ajar","shape":"round","color":"#D9B260","acc":"spectacles","finish":"halftone"}"##), "version 3 stays 3")
            let fresh = AgentAvatarDTO([:]).with(shape: .hex, color: 0xD9B260, accessory: MascotAccessory.none)
            try expect(try same(fresh, ##"{"version":3,"character":"ajar","shape":"hex","color":"#D9B260","acc":"none","finish":"flat"}"##), "a bot without a look")
            return "a saved look keeps what this app does not draw"
        },
        DecodeCheck("botmake.ready") {
            let saved = try defaults()
            let page = try KJSON.decode(BotMakeTemplatesDTO.self, from: templatesJSON)
            let ready = BotSetWire.items(page.ready?.bots).items
            try expect(ready.count == 2 && ready[0].tryAsking != nil, "ready-made bots")
            var draft = BotMakeWire.draft(from: ready[0], kind: .ready, defaults: saved, taken: [])
            try expect(draft.routines.map(\.on) == [true, false] && draft.notes.count == 2, "its routine is off, beside the saved one")
            let body = BotMakeWire.body(draft, base: draft, defaults: saved)
            try expect((body["routines"] as? [Any])?.count == 1 && profile(body)["soul"] as? String == "Plan the day.", "only what is on")
            draft.routines[1].on = true
            let both = BotMakeWire.body(draft, base: draft, defaults: saved)["routines"] as? [[String: Any]]
            try expect(both?.last?["interval_seconds"] as? Int == 5_400, "every 90 minutes")
            return "routines off until turned on"
        },
        DecodeCheck("botmake.sentence") {
            let answer = try KJSON.decode(BotMakeSentenceDTO.self, from: """
            {"kind": "bot", "draft": {"profile": {"name": "Post", "role": "Checks the inbox", "soul": "Be calm."},
             "routines": [{"name": "Morning", "prompt": "Check.", "schedule_kind": "daily", "run_time": "08:00"}],
             "approval_mode": "ask", "memory_seed": []}}
            """)
            guard let raw = answer.draft, var start = raw.profile else { throw SampleMismatch("no draft") }
            start.routines = raw.routines
            var draft = BotMakeWire.draft(from: start, kind: .sentence, defaults: nil, taken: [])
            draft.drafted = true
            let body = BotMakeWire.body(draft, base: draft, defaults: nil)
            try expect((body["origin"] as? [String: Any])?["kind"] as? String == "blank", "an origin the desktop takes")
            try expect((body["routines"] as? [Any])?.count == 1 && profile(body)["soul"] as? String == "Be calm.", "sent whole")
            let team = try KJSON.decode(BotMakeSentenceDTO.self, from: #"{"kind": "team", "draft_id": "d1", "summary": {"bots": 3}}"#)
            try expect(team.kind == "team" && team.draft == nil, "a team is not a bot")
            return "a draft is sent whole"
        },
        DecodeCheck("botmake.describe-off") {
            try expect(!BotMakeWire.describes(APIError.server(status: 404, detail: "")), "404 is off")
            try expect(!BotMakeWire.describes(APIError.server(status: 405, detail: "")), "405 is off")
            try expect(!BotMakeWire.describes(APIError.offline("x")), "offline is not on")
            try expect(BotMakeWire.describes(APIError.server(status: 422, detail: "Describe the bot or team first.")), "422 is on")
            return "hidden on a 404"
        },
        DecodeCheck("botmake.problems") {
            var draft = NewBotDraft()
            try expect(BotMakeWire.problems(draft, taken: []).first?.text == "Give the bot a name to create it.", "no name")
            draft.name = "kip"
            try expect(BotMakeWire.problems(draft, taken: ["Kip"]).first?.part == .name, "taken")
            draft.name = "Juniper"
            var routine = Routine(botID: "", name: "", instructions: "")
            routine.on = false
            draft.routines = [routine]
            try expect(BotMakeWire.problems(draft, taken: []).isEmpty, "a routine that is off stops nothing")
            draft.routines[0].on = true
            try expect(BotMakeWire.problems(draft, taken: []).first?.text == "Routine 1 needs a name and what to do.", "routine")
            try expect(BotMakeWire.sentence("an agent called Kip already exists") == "A bot called Kip already exists.", "words")
            let error = APIClient.failure(status: 500, contentType: "application/json",
                                          body: Data(#"{"detail": "Disk full.", "cleanup_errors": ["routine r1"]}"#.utf8), method: "POST")
            try expect(error.plain.contains("routine r1"), "leftovers are said")
            return "plain reasons"
        },
    ]
}

#if DEBUG
/// One form makes one bot: a double tap, a refusal, and answers that never came.
enum BotMakeSendChecks {
    private final class Desk {
        var bots: [AgentDTO]
        var sends = 0
        /// What a create does: make it or not, then answer or throw.
        var makes = true
        var fails: APIError?
        var rosterFails = false

        init() throws { bots = [try Desk.bot("kip", "Kip")] }

        static func bot(_ id: String, _ name: String) throws -> AgentDTO {
            try KJSON.decode(AgentDTO.self, from: "{\"id\": \"\(id)\", \"name\": \"\(name)\"}")
        }

        func roster() async throws -> [AgentDTO] {
            if rosterFails { throw APIError.offline(APIError.noAnswer) }
            return bots
        }

        func send(_ body: [String: Any]) async throws -> BotMakeAnswerDTO {
            sends += 1
            try? await Task.sleep(for: .milliseconds(30))
            let name = (body["profile"] as? [String: Any])?["name"] as? String ?? ""
            let made = try Desk.bot("b\(sends)", name)
            if makes { bots.append(made) }
            if let fails { throw fails }
            return BotMakeAnswerDTO(agent: made, warnings: nil)
        }
    }

    nonisolated private static let form = UUID()

    private static func press(_ sender: BotMakeSender, _ desk: Desk, _ name: String, form: UUID = form) async -> BotMakeOutcome {
        await sender.create(form: form, name: name, body: ["profile": ["name": name]], roster: desk.roster, send: desk.send)
    }

    private static func word(_ outcome: BotMakeOutcome) -> String {
        switch outcome {
        case .made(let agent, _): "made \(agent.id)"
        case .refused: "refused"
        case .unsure: "unsure"
        case .busy: "busy"
        }
    }

    static func run() async -> [CheckOutcome] {
        var out: [CheckOutcome] = []
        func check(_ id: String, _ work: () async throws -> (String, String)) async {
            do {
                let (got, want) = try await work()
                out.append(CheckOutcome(id: id, passed: got == want, detail: got == want ? got : "got \(got), want \(want)"))
            } catch {
                out.append(CheckOutcome(id: id, passed: false, detail: String(describing: error)))
            }
        }
        await check("double tap") {
            let desk = try Desk(), sender = BotMakeSender()
            async let one = press(sender, desk, "Juniper")
            async let two = press(sender, desk, "Juniper")
            let words = [word(await one), word(await two)].sorted()
            return ("\(words) \(desk.sends)", "[\"busy\", \"made b1\"] 1")
        }
        await check("answer lost, bot made") {
            let desk = try Desk(), sender = BotMakeSender()
            desk.fails = .offline(APIError.unconfirmed)
            return ("\(word(await press(sender, desk, "Juniper"))) \(desk.sends)", "made b1 1")
        }
        await check("lost, then pressed again under a new name") {
            let desk = try Desk(), sender = BotMakeSender()
            desk.fails = .offline(APIError.unconfirmed)
            desk.makes = false
            let first = word(await press(sender, desk, "Juniper"))
            // The desktop finishes after the phone gave up.
            desk.bots.append(try Desk.bot("late", "Juniper"))
            let second = word(await press(sender, desk, "Willow"))
            return ("\(first), \(second), \(desk.sends)", "unsure, made late, 1")
        }
        await check("lost and not made, pressed again") {
            let desk = try Desk(), sender = BotMakeSender()
            desk.fails = .offline(APIError.noAnswer)
            desk.makes = false
            let first = word(await press(sender, desk, "Juniper"))
            desk.fails = nil
            desk.makes = true
            return ("\(first), \(word(await press(sender, desk, "Juniper"))), \(desk.sends)", "unsure, made b2, 2")
        }
        await check("another form after a lost answer") {
            let desk = try Desk(), sender = BotMakeSender()
            desk.fails = .offline(APIError.noAnswer)
            desk.makes = false
            _ = await press(sender, desk, "Juniper")
            desk.bots.append(try Desk.bot("late", "Juniper"))
            desk.fails = nil
            return (word(await press(sender, desk, "Willow", form: UUID())), "made b2")
        }
        await check("the desktop refuses") {
            let desk = try Desk(), sender = BotMakeSender()
            desk.fails = .server(status: 400, detail: "name is limited to 100 characters")
            desk.makes = false
            return (word(await press(sender, desk, "Juniper")), "refused")
        }
        await check("the desktop failed and undid it") {
            let desk = try Desk(), sender = BotMakeSender()
            desk.fails = .server(status: 500, detail: "disk full")
            desk.makes = false
            return (word(await press(sender, desk, "Juniper")), "refused")
        }
        await check("the name is taken") {
            let desk = try Desk(), sender = BotMakeSender()
            return ("\(word(await press(sender, desk, "kip"))) \(desk.sends)", "refused 0")
        }
        await check("offline: nothing is sent") {
            let desk = try Desk(), sender = BotMakeSender()
            desk.rosterFails = true
            return ("\(word(await press(sender, desk, "Juniper"))) \(desk.sends)", "refused 0")
        }
        return out
    }
}
#endif
