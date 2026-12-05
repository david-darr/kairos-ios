import SwiftUI

// Checks for the You > Settings live store. There is no test target, so each check runs the real store against stubbed
// desktop answers (YouSettingsSamples) and fails with what did not hold: a read that succeeds, a read that fails, and
// each change's request, its answer and its failure. The debug view `you.settings-checks` runs them as a list.

nonisolated enum YouSettingsChecks {
    static let all: [DecodeCheck] = [
        DecodeCheck("yousettings.integrations") { try MainActor.assumeIsolated { try integrations() } },
        DecodeCheck("yousettings.google") { try MainActor.assumeIsolated { try google() } },
        DecodeCheck("yousettings.images") { try MainActor.assumeIsolated { try images() } },
        DecodeCheck("yousettings.vault") { try MainActor.assumeIsolated { try vault() } },
        DecodeCheck("yousettings.phone") { try MainActor.assumeIsolated { try phone() } },
        DecodeCheck("yousettings.system") { try MainActor.assumeIsolated { try system() } },
        DecodeCheck("yousettings.runs") { try MainActor.assumeIsolated { try runs() } },
        DecodeCheck("yousettings.sandbox") { try MainActor.assumeIsolated { try sandbox() } },
        DecodeCheck("yousettings.checkpoints") { try MainActor.assumeIsolated { try checkpoints() } },
        DecodeCheck("yousettings.hooks") { try MainActor.assumeIsolated { try hooks() } },
        DecodeCheck("yousettings.store") { try MainActor.assumeIsolated { try store() } },
        DecodeCheck("yousettings.guards") { guards() },
        // One check per medium review finding; each failed on the code before the fix pass.
        DecodeCheck("yousettings.m1-hooks-undo") { try MainActor.assumeIsolated { try hookUndo() } },
        DecodeCheck("yousettings.m2-sandbox-desktop") { try MainActor.assumeIsolated { try sandboxDesktop() } },
        DecodeCheck("yousettings.m3-members") { try MainActor.assumeIsolated { try members() } },
        // Fails on b91c509: a stale list let the phone note a hook (or pause) the desktop had already switched off.
        DecodeCheck("yousettings.stale-switch-off") { try MainActor.assumeIsolated { try staleSwitchOff() } },
    ]

    /// The phone notes a switch-off as its own only when the fresh read just before sending shows it was still on.
    @MainActor private static func staleSwitchOff() throws -> String {
        let off = YouSettingsChange.hookEnabled(id: "h2", name: "Block deletes", on: false)
        try expect(YouSettingsLive.switchesHooksOff(off) && YouSettingsLive.switchesHooksOff(.hooksPaused(true))
                   && !YouSettingsLive.switchesHooksOff(.hookEnabled(id: "h2", name: "Block deletes", on: true)), "re-read first")

        // The phone's list says on; the desktop had already turned it off. The fresh read shows that, so nothing is
        // sent or noted, and the phone can never turn it on.
        let live = YouSettingsLive()
        live.apply(.hooks, .success(data(YouSettingsSamples.hooks)))
        live.apply(.hooks, .success(data(YouSettingsSamples.hooksGuardOff)))
        let refused = live.willSend(off)
        try expect(refused == "Block deletes is already off on your desktop, so nothing was sent.", "refused off")
        try expect(live.hookUndo.turnedOff.isEmpty && !live.allowed(.hookEnabled(id: "h2", name: "Block deletes", on: true)), "never on")

        // Gone from the desktop: refused too.
        try expect(live.willSend(.hookEnabled(id: "gone", name: "Gone", on: false)) != nil, "gone")

        // Already paused on the desktop while a command hook is on: not noted, so Resume stays on the desktop.
        let pausing = YouSettingsLive()
        let paused = YouSettingsSamples.hooks.replacingOccurrences(of: #""paused": false"#, with: #""paused": true"#)
        pausing.apply(.hooks, .success(data(paused)))
        try expect(pausing.willSend(.hooksPaused(true)) != nil && !pausing.hookUndo.paused
                   && !pausing.allowed(.hooksPaused(false)), "desktop's own pause")

        // Still on in the fresh read: noted, and it can be turned back on after.
        let fresh = YouSettingsLive()
        fresh.apply(.hooks, .success(data(YouSettingsSamples.hooks)))
        try expect(fresh.willSend(off) == nil, "sent")
        fresh.apply(.hooks, .success(data(YouSettingsSamples.hooksGuardOff)))
        try expect(fresh.allowed(.hookEnabled(id: "h2", name: "Block deletes", on: true)), "own switch-off undoes")
        return "already off or paused: nothing sent or noted; still on: noted and undoable"
    }

    private static func data(_ text: String) -> Data { Data(text.utf8) }
    private static let offline = APIError.offline("Your desktop did not answer. Check that Kairos is open and remote access is on.")

    private static func expect(_ holds: Bool, _ what: String) throws {
        if !holds { throw SampleMismatch(what) }
    }

    @MainActor private static func integrations() throws -> String {
        let live = YouSettingsLive()
        live.apply(.integrations, .success(data(YouSettingsSamples.integrations)))
        try expect(live.load(.integrations) == .loaded, "integrations not loaded")
        try expect(live.integrations.count == 4 && live.skippedIntegrations == 1, "integration rows")
        let calendar = live.integrations[0]
        try expect(calendar.host == "dav.example.com" && calendar.status == "42 synced" && calendar.canSync, "calendar row")
        try expect(live.integrations[1].status == "6 tools" && !live.integrations[1].localCommand, "tool server row")
        try expect(live.integrations[2].localCommand && live.integrations[2].status == "Not working", "local command row")
        try expect(live.integrations[3].status == "Not synced yet", "feed row")

        live.apply(.catalog, .success(data(YouSettingsSamples.catalog)))
        try expect(live.catalog.count == 2 && live.catalog[1].added && live.catalog[0].how == "Web address with a sign-in", "catalog")

        // A failed read keeps one plain sentence.
        let failing = YouSettingsLive()
        failing.apply(.integrations, .failure(offline))
        guard case .failed(let text)? = failing.load(.integrations), text.hasPrefix("Your integrations could not be read.") else {
            throw SampleMismatch("failed read")
        }

        // Sync, remove (a 404 counts as removed), and a refusal.
        let sync = YouSettingsChange.syncIntegration(id: "a1b2c3d4", name: "Shop calendar")
        let request = try sync.request()
        try expect(request.method == "POST" && request.path == "/api/integrations/a1b2c3d4/sync" && request.json == nil, "sync request")
        live.applyChange(sync, .success(data(#"{"ok": true, "count": 42}"#)))
        try expect(live.lastSaid == "Shop calendar synced: 42 items.", "sync answer")
        let remove = YouSettingsChange.removeIntegration(id: "f3a4b5c6", name: "Holidays")
        try expect(try remove.request().method == "DELETE", "remove request")
        live.applyChange(remove, .failure(APIError.server(status: 404, detail: "integration not found")))
        try expect(!live.integrations.contains { $0.id == "f3a4b5c6" }, "404 remove")
        live.applyChange(sync, .failure(APIError.server(status: 400, detail: "No address saved.")))
        try expect(live.notice[.integrations] == "Shop calendar did not sync. No address saved.", "refused sync")
        live.applyChange(sync, .failure(offline))
        try expect(live.notice[.integrations]?.hasPrefix("Your desktop did not confirm this.") == true, "lost sync")
        return "4 rows, 1 skipped, failed read, sync, 404 remove, refused, lost"
    }

    @MainActor private static func google() throws -> String {
        let live = YouSettingsLive()
        live.apply(.google, .success(data(YouSettingsSamples.google)))
        try expect(live.googleAccounts.count == 2 && live.googleAccounts[0].isDefault, "accounts")
        try expect(live.googleAccounts[0].uses == "Drive, Calendar, reads mail, sends mail", "uses")
        try expect(live.googleAccounts[1].problem == "Sign in again.", "problem")
        let change = YouSettingsChange.disconnectGoogle(id: "g2", email: "orders@example.com")
        try expect(try change.request().path == "/api/google/accounts/g2", "disconnect path")
        live.applyChange(change, .success(data(YouSettingsSamples.googleAfterDisconnect)))
        try expect(live.googleAccounts.map(\.id) == ["g1"], "after disconnect")
        live.applyChange(change, .failure(APIError.server(status: 500, detail: "")))
        try expect(live.notice[.google]?.hasPrefix("Your desktop did not confirm this.") == true, "lost disconnect")
        let failing = YouSettingsLive()
        failing.apply(.google, .success(data("[1, 2]")))
        guard case .failed? = failing.load(.google) else { throw SampleMismatch("unreadable answer") }
        return "2 accounts, disconnect, lost, unreadable"
    }

    @MainActor private static func images() throws -> String {
        let live = YouSettingsLive()
        live.apply(.images, .success(data(YouSettingsSamples.images)))
        guard let images = live.images else { throw SampleMismatch("no images") }
        try expect(images.configured && images.provider == "OpenAI" && images.host == "api.example.com" && images.limit == 20 && images.used == 3, "images")
        let limit = YouSettingsChange.imageLimit(5)
        let request = try limit.request()
        try expect(request.method == "PUT" && request.bodyText == #"{"daily_limit":5}"#, "limit body")
        live.applyChange(limit, .success(data(YouSettingsSamples.imagesLimitSaved)))
        try expect(live.images?.limit == 5 && live.lastSaid == "The daily limit is 5 images.", "limit saved")
        try expect((try? YouSettingsChange.imageLimit(900).request()) == nil, "limit range")
        live.applyChange(.imageTest, .success(data(#"{"ok": false, "error": "The image connection refused the request (401)."}"#)))
        try expect(live.imageTestResult?.hasSuffix("(401).") == true, "test answer")
        let member = YouSettingsLive()
        member.apply(.images, .failure(APIError.server(status: 403, detail: "Admin only")))
        try expect(member.load(.images) == .adminOnly, "member line")
        return "state, limit body and save, range, test, member"
    }

    @MainActor private static func vault() throws -> String {
        let live = YouSettingsLive()
        live.apply(.vault, .success(data(YouSettingsSamples.settings)))
        try expect(live.vaultFolder == "Shop Vault", "last folder only")
        live.applyChange(.vaultSync, .success(data(YouSettingsSamples.vaultSynced)))
        try expect(live.vaultResult == "Synced: 2 added, 1 updated.", "sync counts")
        live.applyChange(.vaultSync, .failure(offline))
        try expect(live.notice[.vault]?.hasPrefix("No answer came.") == true, "lost sync")
        return "folder name, sync, lost"
    }

    @MainActor private static func phone() throws -> String {
        let live = YouSettingsLive()
        live.apply(.phoneLine, .success(data(YouSettingsSamples.phone)))
        guard let line = live.phoneLine else { throw SampleMismatch("no line") }
        try expect(line.configured && line.provider == "Twilio" && line.number == "•••• 0000" && line.mobile == "•••• 4321", "masked numbers")
        try expect(line.host == "desk.example.com" && line.enabled && line.requirePin && line.pinSet && !line.others, "line flags")
        let off = YouSettingsChange.phoneOff
        try expect(try off.request().bodyText == #"{"enabled":false}"#, "off body")
        live.applyChange(off, .success(data(YouSettingsSamples.phoneOff)))
        try expect(live.phoneLine?.enabled == false && live.lastSaid == "The phone line is off.", "off saved")
        let block = YouSettingsChange.phoneBlock("+1 (555) 999-8888")
        try expect(try block.request().bodyText == #"{"blocked":true,"number":"+15559998888"}"#, "block body")
        try expect((try? YouSettingsChange.phoneBlock("call me").request()) == nil, "bad number")
        live.apply(.phoneCalls, .success(data(YouSettingsSamples.calls)))
        try expect(live.calls.count == 1 && live.blocked == ["+15559998888"], "calls")
        try expect(live.calls[0].title == "Bike parts supplier: Ask when the order ships", "call title")
        live.applyChange(block, .success(data(#"{"blocked": ["+15559998888", "+15550002222"]}"#)))
        try expect(live.blocked.count == 2, "block saved")
        let none = YouSettingsLive()
        none.apply(.phoneLine, .success(data(#"{"connection": {"configured": false}}"#)))
        try expect(none.phoneLine?.configured == false && !none.allowed(.phonePinOn), "not set up")
        return "masked, off, block, calls, not set up"
    }

    @MainActor private static func system() throws -> String {
        let live = YouSettingsLive()
        live.apply(.diagnostics, .success(data(YouSettingsSamples.diagnostics)))
        try expect(live.facts.count == 8 && live.facts[1].value == "128" && live.facts[0].value == "Found", "facts")
        live.apply(.logFiles, .success(data(YouSettingsSamples.logFiles)))
        try expect(live.logFiles.count == 2 && live.logFiles[1].size == "empty", "log files")
        live.logFilter.level = "ERROR"
        live.logFilter.text = "  retry  "
        let request = live.readRequest(.logs)
        try expect(request.path == "/api/system/logs" && (request.query["level"] ?? nil) == "ERROR" && (request.query["text"] ?? nil) == "retry"
                   && (request.query["name"] ?? nil) == "backend" && (request.query["since"] ?? nil) == nil, "logs query")
        live.apply(.logs, .success(data(YouSettingsSamples.logs)))
        try expect(live.logLines.count == 2 && !live.logLines[1].text.contains("madeupvalue") && live.logLines[1].level == "ERROR", "masked log")
        live.apply(.logs, .failure(APIError.server(status: 403, detail: "")))
        try expect(live.load(.logs) == .adminOnly, "log member line")
        return "8 facts, files, query, masked lines, member"
    }

    @MainActor private static func runs() throws -> String {
        let live = YouSettingsLive()
        live.runOutcome = "failed"
        try expect((live.readRequest(.runs).query["outcome"] ?? nil) == "failed", "outcome query")
        live.apply(.runs, .success(data(YouSettingsSamples.runs)))
        try expect(live.runs.count == 2 && live.runs[0].title == "Chat: Parts order" && live.runs[0].tone == .ok, "runs")
        try expect(live.runs[0].detail.contains("42s") && live.runs[1].detail.contains("tokens not reported") && live.runs[1].tone == .bad, "run detail")
        live.apply(.runs, .failure(offline))
        guard case .failed? = live.load(.runs) else { throw SampleMismatch("failed runs") }
        return "query, 2 runs, failed read"
    }

    @MainActor private static func sandbox() throws -> String {
        let live = YouSettingsLive()
        live.apply(.sandbox, .success(data(YouSettingsSamples.sandbox)))
        try expect(live.sandbox.count == 2 && live.sandbox[0].applicable && !live.sandbox[1].applicable, "changes")
        try expect(live.sandbox[0].files == ["modified: static/js/app.js", "added: docs/notes.md"], "files")
        live.applySandboxDiff("sb1", .success(data(YouSettingsSamples.sandboxDiff)))
        try expect(live.sandboxDiffs["sb1"]?.contains("+new") == true, "diff")
        let discard = YouSettingsChange.sandboxDiscard("sb1")
        let request = try discard.request()
        try expect(request.method == "DELETE" && request.path == "/api/sandbox/changes/sb1", "discard request")
        live.applyChange(discard, .success(data(YouSettingsSamples.ok)))
        try expect(live.sandbox.map(\.id) == ["sb2"], "discarded")
        live.applyChange(.sandboxDiscard("sb2"), .failure(APIError.server(status: 409, detail: "Busy.")))
        try expect(live.notice[.sandbox] == "The changes were not discarded. Busy.", "refused discard")
        live.applyChange(.sandboxDiscard("sb2"), .failure(APIError.server(status: 404, detail: "")))
        try expect(live.sandbox.isEmpty, "404 discard")
        return "2 sets, diff, discard, refused, 404 discard"
    }

    @MainActor private static func checkpoints() throws -> String {
        let live = YouSettingsLive()
        live.apply(.checkpoints, .success(data(YouSettingsSamples.checkpoints)))
        try expect(live.checkpoints.count == 1 && live.checkpoints[0].detail.contains("4 files")
                   && live.checkpoints[0].detail.contains("1 restored") && live.checkpoints[0].detail.contains("in shop-site"), "checkpoints")
        try expect(!live.checkpoints[0].detail.contains("example"), "no whole path")
        live.applyCheckpoint("cp1", .success(data(YouSettingsSamples.checkpointDetail)))
        let files = live.checkpointFiles["cp1"] ?? []
        try expect(files.count == 4 && files[0].state == "available" && files[0].folder == "shop-site", "detail")
        try expect(!files[0].added && files[3].added, "added file")
        let ready = files.filter { $0.state == "available" }.map { YouSettingsRestoreFile(root: $0.root, path: $0.path) }
        let restore = YouSettingsChange.checkpointRestore(id: "cp1", files: ready)
        try expect(try restore.request().bodyText == #"{"files":[{"path":"index.html","root":"C:\\Users\\example\\Projects\\shop-site"},{"path":"notes.txt","root":"C:\\Users\\example\\Projects\\shop-site"}]}"#, "restore body")
        try expect((try? YouSettingsChange.checkpointRestore(id: "cp1", files: []).request()) == nil, "nothing to restore")
        live.applyChange(restore, .success(data(#"{"restored": [{"path": "index.html"}, {"path": "notes.txt"}]}"#)))
        try expect(live.checkpointFiles["cp1"] == nil && live.lastSaid == "2 files are restored.", "restored")
        live.applyChange(restore, .failure(APIError.server(status: 409, detail: "Nothing was restored. index.html changed.")))
        try expect(live.notice[.checkpoints]?.hasPrefix("Nothing was restored.") == true, "conflict")
        return "1 changed, folder names only, detail, restore body, conflict"
    }

    @MainActor private static func hooks() throws -> String {
        let live = YouSettingsLive()
        live.apply(.hooks, .success(data(YouSettingsSamples.hooks)))
        try expect(live.hooks.count == 3 && live.hooksPaused == false, "hooks")
        try expect(live.hooks[0].event == "An agent sent a report or a question" && live.hooks[0].runs.first?.word == "OK", "hook row")
        try expect(live.hooks[1].isCommand && !live.hooks[0].isCommand, "command flag")
        try expect(!live.allowed(.hookEnabled(id: "h2", name: "Block deletes", on: true)), "command never on")
        try expect(live.allowed(.hookEnabled(id: "h2", name: "Block deletes", on: false)), "command off")
        try expect(!live.allowed(.hookTest(id: "h2", name: "Block deletes")) && live.allowed(.hookTest(id: "h1", name: "Post reports")), "test")
        try expect(!live.canResumeHooks && !live.allowed(.hooksPaused(false)) && live.allowed(.hooksPaused(true)), "resume")
        let off = YouSettingsChange.hookEnabled(id: "h1", name: "Post reports", on: false)
        let request = try off.request()
        try expect(request.method == "PATCH" && request.path == "/api/hooks/h1" && request.bodyText == #"{"enabled":false}"#, "off request")
        live.applyChange(off, .success(data(YouSettingsSamples.hookOff)))
        try expect(live.hooks[0].enabled == false && live.lastSaid == "Post reports is off.", "off saved")
        live.applyChange(.hookTest(id: "h1", name: "Post reports"), .success(data(YouSettingsSamples.hookTested)))
        try expect(live.hookResult["h1"] == "Test: OK, 200.", "test answer")
        live.applyChange(.hookTest(id: "h1", name: "Post reports"), .failure(offline))
        try expect(live.notice[.hooks]?.hasPrefix("No answer came, so it is not known") == true, "lost test")
        live.applyChange(.hookDelete(id: "h3", name: "Log results"), .success(data(YouSettingsSamples.ok)))
        try expect(!live.hooks.contains { $0.id == "h3" }, "deleted")
        live.applyChange(.hooksPaused(true), .success(data(#"{"paused": true}"#)))
        try expect(live.hooksPaused == true, "paused")
        return "3 hooks, command limits, off, test, lost, delete, pause"
    }

    @MainActor private static func store() throws -> String {
        let live = YouSettingsLive()
        live.apply(.skills, .success(data(YouSettingsSamples.skills)))
        live.apply(.addons, .success(data(YouSettingsSamples.addons)))
        live.apply(.tabs, .success(data(YouSettingsSamples.tabs)))
        live.apply(.community, .success(data(YouSettingsSamples.community)))
        try expect(live.skills.count == 2 && live.skills[1].problem != nil, "skills")
        try expect(live.addons.count == 2 && live.addons[0].enabled && !live.addons[1].installed, "addons")
        try expect(live.tabs.count == 3 && live.tabs[0].on && live.tabs[1].status == "Waiting for approval" && !live.tabs[2].userTab, "tabs")
        try expect(live.community.count == 2 && live.community[0].status == "Update available" && live.community[1].status == "Revoked", "community")
        let tabOff = YouSettingsChange.tabOff(slug: "crm", name: "Customers")
        try expect(try tabOff.request().bodyText == #"{"enabled":false}"#, "tab off body")
        live.applyChange(tabOff, .success(data(#"{"slug": "crm", "enabled": false, "restart_required": false}"#)))
        try expect(live.tabs[0].on == false, "tab off saved")
        let addonOff = YouSettingsChange.addonOff(id: "blender", name: "Blender")
        try expect(try addonOff.request().bodyText == #"{"action":"disable"}"#, "addon off body")
        live.applyChange(addonOff, .failure(APIError.server(status: 403, detail: "")))
        try expect(live.notice[.addons]?.hasPrefix("Blender was not turned off.") == true, "refused addon")
        return "skills, add-ons, tabs, community, tab off, refused"
    }

    /// M1: a switch-off from the phone is confirmed with what stops being guarded, and the phone can always undo it.
    @MainActor private static func hookUndo() throws -> String {
        let live = YouSettingsLive()
        live.apply(.hooks, .success(data(YouSettingsSamples.hooks)))
        guard let guardHook = live.hooks.first(where: { $0.id == "h2" }) else { throw SampleMismatch("no guard") }
        try expect(guardHook.isGuard && !live.hooks[0].isGuard, "guard flag")
        let pause = live.pauseWords()
        try expect(pause.hasPrefix("Block deletes stops checking tool calls") && pause.contains("resume them from this \(Device.noun)"), "pause words")
        let offWords = YouSettingsLive.offWords(guardHook)
        try expect(offWords.contains("Bash tool calls") && offWords.contains("unchecked"), "off words")

        // Turned off from the phone: it can be turned back on from the phone.
        live.willSend(.hookEnabled(id: "h2", name: "Block deletes", on: false))
        live.apply(.hooks, .success(data(YouSettingsSamples.hooksGuardOff)))
        try expect(live.hooks[1].enabled == false && live.canTurnBackOn(live.hooks[1]), "turn back on")
        try expect(live.allowed(.hookEnabled(id: "h2", name: "Block deletes", on: true)), "allowed back on")
        let on = try YouSettingsChange.hookEnabled(id: "h2", name: "Block deletes", on: true).request()
        try expect(on.method == "PATCH" && on.bodyText == #"{"enabled":true}"#, "on body")

        // A command hook the phone did not turn off stays desktop-only.
        let other = YouSettingsLive()
        other.apply(.hooks, .success(data(YouSettingsSamples.hooksGuardOff)))
        try expect(!other.allowed(.hookEnabled(id: "h2", name: "Block deletes", on: true)), "never on unless the phone turned it off")

        // Changed on the desktop since: turned on there.
        let changed = YouSettingsSamples.hooksGuardOff.replacingOccurrences(of: #""tool_pattern": "Bash""#, with: #""tool_pattern": "Write""#)
        live.apply(.hooks, .success(data(changed)))
        try expect(!live.allowed(.hookEnabled(id: "h2", name: "Block deletes", on: true)), "changed since")

        // Paused from the phone while a command hook is on: the phone can resume.
        let pausing = YouSettingsLive()
        pausing.apply(.hooks, .success(data(YouSettingsSamples.hooks)))
        try expect(!pausing.allowed(.hooksPaused(false)), "resume not offered before")
        pausing.willSend(.hooksPaused(true))
        let paused = YouSettingsSamples.hooks.replacingOccurrences(of: #""paused": false"#, with: #""paused": true"#)
        pausing.apply(.hooks, .success(data(paused)))
        try expect(pausing.hooksPaused == true && pausing.canResumeHooks && pausing.allowed(.hooksPaused(false)), "resume own pause")
        // Resumed somewhere else: the note is dropped.
        pausing.apply(.hooks, .success(data(YouSettingsSamples.hooks)))
        try expect(!pausing.hookUndo.paused, "note dropped")
        return "pause and off say what stops, own switch-offs undo, others stay desktop-only"
    }

    /// M2: applying sandbox changes is desktop-only, and diffs are masked like log lines.
    @MainActor private static func sandboxDesktop() throws -> String {
        for change in YouSettingsChange.examples {
            let request = try change.request()
            try expect(!(request.method == "POST" && request.path.hasPrefix("/api/sandbox/")), "a sandbox change is applied from the phone")
        }
        let live = YouSettingsLive()
        live.applySandboxDiff("sb1", .success(data(YouSettingsSamples.sandboxDiff)))
        let diff = live.sandboxDiffs["sb1"] ?? ""
        try expect(!diff.contains("madeupvalue") && !diff.contains("notreal") && diff.contains("api_key: ••••"), "diff masked")
        return "\(YouSettingsChange.examples.count) changes, none applies; diff masked"
    }

    /// M3: admin-only pages are hidden from members, Restore needs the computer permission, and its confirm says
    /// added files are deleted.
    @MainActor private static func members() throws -> String {
        let hidden = YouIndex.all.filter { !YouIndex.shown($0, paired: true, admin: false) }.map(\.title).sorted()
        try expect(hidden == ["Backups and system", "Image generation", "Logs", "Sandbox changes", "Users"], "hidden for members: \(hidden)")
        try expect(YouIndex.all.allSatisfy { YouIndex.shown($0, paired: true, admin: true) && YouIndex.shown($0, paired: false, admin: false) },
                   "admin and sample")
        try expect(!YouSettingsLive.restoreAllowed(admin: false, machineAccess: false), "member without permission")
        try expect(!YouSettingsLive.restoreAllowed(admin: false, machineAccess: nil), "permission not known")
        try expect(YouSettingsLive.restoreAllowed(admin: false, machineAccess: true) && YouSettingsLive.restoreAllowed(admin: true, machineAccess: nil),
                   "member with permission, admin")
        let live = YouSettingsLive()
        live.applyCheckpoint("cp1", .success(data(YouSettingsSamples.checkpointDetail)))
        let ready = (live.checkpointFiles["cp1"] ?? []).filter { $0.state == "available" }
        try expect(YouSettingsLive.restoreWords(ready)
                   == "1 file on your desktop goes back to how it was before this turn. 1 file this turn added is deleted.", "restore words")
        // The member image page keeps nothing from an admin read, so no key row is drawn.
        live.apply(.images, .success(data(YouSettingsSamples.images)))
        live.apply(.images, .failure(APIError.server(status: 403, detail: "")))
        try expect(live.images == nil && live.load(.images) == .adminOnly, "member images")
        return "5 pages hidden, restore permission, added files deleted, no member key row"
    }

    private static func guards() -> String {
        let refused = ["../x", "a/b", "", ".."].allSatisfy { (try? YouSettingsWire.segment($0)) == nil }
        let kept = (try? YouSettingsWire.segment("h1_a-b.c")) == "h1_a-b.c"
        let host = YouSettingsWire.host(.string("https://someone:notreal@example.com/a?b=c")) == "example.com"
        let masked = YouSettingsWire.maskedNumber("+1 555 123 4567") == "•••• 4567" && YouSettingsWire.maskedNumber("12") == "••••"
        return refused && kept && host && masked ? "bad ids refused, host only, numbers masked" : "FAILED"
    }
}

/// Debug only: every check above as a pass or fail list.
struct YouSettingsChecksView: View {
    private struct Outcome: Identifiable {
        let id: String
        let passed: Bool
        let detail: String
    }

    @State private var outcomes: [Outcome] = []

    var body: some View {
        SettingsPage("Settings checks", subtitle: "The live store against stubbed desktop answers.") {
            let failed = outcomes.filter { !$0.passed }
            SettingsGroup {
                StatusRow(title: "\(outcomes.count - failed.count) of \(outcomes.count) pass", symbol: failed.isEmpty ? "checkmark.seal" : "xmark.seal",
                          status: failed.isEmpty ? "All pass" : "\(failed.count) failed", tone: failed.isEmpty ? .ok : .bad)
            }
            SettingsGroup {
                ForEach(outcomes) { outcome in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(outcome.id).font(KFont.ui(14.5, .medium, relativeTo: .subheadline))
                            .foregroundStyle(outcome.passed ? Palette.ink : Palette.danger)
                        Text(outcome.detail).font(KFont.ui(12.5, relativeTo: .caption)).foregroundStyle(Palette.inkFaint)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }
            }
        }
        .environment(\.youShowsLive, true)
        .onAppear { if outcomes.isEmpty { outcomes = Self.runAll() } }
    }

    private static func runAll() -> [Outcome] {
        YouSettingsChecks.all.map { check in
            do {
                let detail = try check.run()
                return Outcome(id: check.id, passed: detail != "FAILED", detail: detail)
            } catch {
                return Outcome(id: check.id, passed: false, detail: String(describing: error))
            }
        }
    }
}
