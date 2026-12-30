import SwiftUI

/// Debug views for the Bots area, so the build can take a picture of any screen in it.
/// Launch with `-kDebugView bots.<name>` (see docs/DEV-GUIDE.md).
enum BotsDebug {
    static func view(_ name: String) -> AnyView? {
        let store = BotsStore.shared
        if let view = BotSkillDebug.view(name) { return view }
        #if DEBUG
        if let view = make(name) { return view }
        #endif
        switch name {
        case "inbox": return page(BotPanelRoot(botID: "kip", startTab: .inbox, presented: true))
        case "kip-today": return page(BotPanelRoot(botID: "kip", presented: true))
        case "kip-inbox": return page(KipInboxScreen())
        case "inbox-scout": return page(BotPanelRoot(botID: "scout", startTab: .inbox, presented: true))
        case "settings": return page(BotPanelRoot(botID: "scout", startTab: .access, presented: true))
        case "page-routines": return page(BotPanelRoot(botID: "scout", startTab: .routines, presented: true))
        case "kip-details": return page(BotPanelRoot(botID: "kip", startTab: .details, presented: true))
        case "kip-look": return page(BotPanelRoot(botID: "kip", startTab: .look, presented: true))
        case "kip-settings": return page(BotPanelRoot(botID: "kip", startTab: .settings, presented: true))
        case "allsettings": return page(BotsDestination(route: .allSettings("scout")))
        case "notifications": return page(BotNotificationsScreen(botID: "kip"))
        case "activity": return page(BotActivityScreen(botID: "kip"))
        case "report": return page(BotReportScreen(botID: "kip"))
        case "raise-full": return page(ApprovalSettings(botID: "scout").sheet(isPresented: .constant(true)) {
            RaiseLevelSheet(botName: "Scout", from: .ask, to: .full) {}
        })
        case "routines": return page(RoutinesScreen(botID: "scout"))
        case "routines-kip": return page(RoutinesScreen(botID: "kip"))
        case "routine-new": return page(RoutineEditorScreen(botID: "kip", routineID: nil))
        case "routine-interval": return page(RoutineEditorScreen(botID: "scout", routineID: store.routines.first { $0.mode == .interval }?.id))
        case "trigger-webhook": return page(TriggerEditorScreen(botID: "ledger", triggerID: nil, webhook: true))
        case "trigger-app": return page(TriggerEditorScreen(botID: "kip", triggerID: store.triggers.first { $0.kind == .appEvent }?.id, webhook: false))
        case "calendar": return page(AutomationCalendarScreen(botID: nil))
        case "automations": return page(AutomationsScreen())
        case "team": return page(TeamScreen(teamID: "content"))
        case "team-settings": return page(TeamScreen(teamID: "content", openSheet: .settings))
        case "team-memory": return page(TeamScreen(teamID: "content", openSheet: .memory))
        case "team-report": return page(TeamReportScreen(teamID: "content"))
        case "team-map": return page(TeamMapScreen())
        case "departments": return page(DepartmentsScreen())
        case "maker": return page(BotMakerScreen())
        case "create-simple": return page(BotMakerScreen(openCreate: DraftBox(draft: NewBotDraft())))
        case "create-advanced": return page(BotMakerScreen(openCreate: DraftBox(draft: store.readyBots[2].draft, advanced: true)))
        case "ready-made": return page(ReadyMadeScreen())
        case "archived": return page(ArchivedBotsScreen())
        case "packages": return page(PackagesScreen())
        case "package-preview": return page(PackagesScreen(preview: true))
        case "package-share": return page(PackagesScreen(startTab: "Share"))
        case "all-bots": return page(AllBotsScreen())
        case "all-bots-reorder": return page(AllBotsScreen(startEditing: true))
        case "room": return page(RoomScreen(roomID: "launch"))
        #if DEBUG
        case "price-pause": return AnyView(PricePauseDebug().task { await DeskFeatures.shared.refresh(force: true) })
        case "price-call": return AnyView(PricePauseDebug.call.task { await DeskFeatures.shared.refresh(force: true) })
        case "owner-named":
            return page(BotsPage("Access and grants", subtitle: "What it can reach", live: true) { OwnerNamedSection(botID: "quill") }
                .task { await DeskFeatures.shared.refresh(force: true) })
        case "price-bot", "price-list":
            // This runs again on each change of the store: once is enough.
            if let index = store.bots.firstIndex(where: { $0.id == "quill" }), store.bots[index].paused == nil {
                store.bots[index].status = .online
                store.bots[index].paused = PricePauseDebug.paused
                store.bots[index].statusNote = PricePauseDebug.paused.label
                // The rows of the list, not the cards over it.
                if name == "price-list" { store.needs = [] }
            }
            return name == "price-list" ? page(AllBotsScreen()) : page(BotPanelRoot(botID: "quill", presented: true))
        case "room-files": return page(BotRoomFilesDebug(.picked))
        case "room-files-refused": return page(BotRoomFilesDebug(.refused))
        case "room-files-lost": return page(BotRoomFilesDebug(.lost))
        case "room-files-only": return page(BotRoomFilesDebug(.only))
        case "room-files-checks": return AnyView(ChecksPage(title: "Files in a room", run: BotRoomFilesChecks.run))
        case "room-pasted":
            // Long messages in a room (real-tap checks). This runs more than once; they are added once.
            if let index = store.rooms.firstIndex(where: { $0.id == "launch" }), !store.rooms[index].messages.contains(where: { $0.text.count > 10_000 }) {
                store.rooms[index].working = []
                for number in 1...8 {
                    store.rooms[index].messages.append(RoomMessage(from: number % 2 == 1 ? "you" : "scout",
                                                                   text: PastedChat.transcript(number, characters: 60_000 + number * 5_000, lines: 1_500), time: "9:41"))
                }
            }
            return page(RoomScreen(roomID: "launch").overlay(alignment: .top) { FootprintBadge().allowsHitTesting(false) })
        case "room-long":
            // A made-up long room, and one more message later (real-tap checks).
            if let index = store.rooms.firstIndex(where: { $0.id == "launch" }), store.rooms[index].messages.count < 20 {
                store.rooms[index].working = []
                for number in 1...24 {
                    store.rooms[index].messages.append(RoomMessage(from: number % 3 == 0 ? "you" : "scout",
                                                                   text: "Room message \(number). The shop opens at nine and the ramp is still out on Sunday.", time: "9:41"))
                }
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(30))
                    store.rooms[index].messages.append(RoomMessage(from: "scout", text: "Room message 25, the late one.", time: "9:42"))
                }
            }
            return page(RoomScreen(roomID: "launch"))
        #endif
        case "room-settings": return page(RoomScreen(roomID: "launch", openSheet: .settings))
        default:
            if name.hasPrefix("set-") {
                let raw = String(name.dropFirst(4))
                if let settingsPage = BotSettingsPage(rawValue: raw) {
                    return page(BotSettingsScreen(botID: raw == "look" ? "scout" : "kip", page: settingsPage))
                }
            }
            return nil
        }
    }

    #if DEBUG
    /// The paired maker, with made-up answers (`bots.make-<name>`).
    private static func make(_ name: String) -> AnyView? {
        guard name.hasPrefix("make-") else { return nil }
        let live = BotMakeLive.shared
        func form(_ part: BotCreateSheet.Part) -> AnyView {
            live.debugFill()
            var draft = live.draft(live.ready[0], .ready)
            draft.toolServers = ["m1"]
            draft.modelID = "e1"
            draft.modelTouched = true
            return page(Color.clear.kScreen().sheet(isPresented: .constant(true)) {
                BotCreateSheet(start: draft, advanced: true, live: true, openPart: part)
            })
        }
        switch name {
        case "make-page": live.debugFill(); return page(BotMakerScreen())
        case "make-page-off": live.debugFill(describe: false); return page(BotMakerScreen())
        case "make-page-nomodel": live.debugFill(models: false); return page(BotMakerScreen())
        case "make-page-old": live.debugFill(old: true); return page(BotMakerScreen())
        case "make-page-failed":
            live.debugFill(state: .failed("Your desktop could not be read. " + APIError.noAnswer))
            return page(BotMakerScreen())
        case "make-ready": live.debugFill(); return page(ReadyMadeScreen())
        case "make-simple":
            live.debugFill()
            return page(BotMakerScreen(openCreate: DraftBox(draft: live.blank())))
        case "make-identity": return form(.identity)
        case "make-soul": return form(.soul)
        case "make-model": return form(.model)
        case "make-routines": return form(.routines)
        case "make-access": return form(.access)
        case "make-delivery": return form(.delivery)
        case "make-checks": return AnyView(ChecksPage(title: "Making a bot", run: BotMakeSendChecks.run))
        default: return nil
        }
    }
    #endif

    private static func page<V: View>(_ view: V) -> AnyView {
        AnyView(view.botsDestinations())
    }
}
