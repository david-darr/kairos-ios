import SwiftUI

/// Debug views for the Home and chats area, so the build can take a picture of any screen in it.
/// Launch with `-kDebugView chat.<name>` (see docs/DEV-GUIDE.md).
enum ChatDebug {
    static func view(_ name: String) -> AnyView? {
        switch name {
        // The decoders, as a pass or fail list.
        case "decoders": return AnyView(DecodeChecksView())

        // Pairing.
        case "connect":
            return AnyView(PairingForm(back: {}, skipTitle: "Look around first", onPaired: {}).kScreen())
        case "connect-filled":
            return AnyView(PairingForm(back: {}, skipTitle: "Look around first", onPaired: {},
                                       startAddress: "desk.example.com", startCode: "482913", startBusy: true).kScreen())
        case "connect-error":
            return AnyView(PairingForm(back: {}, skipTitle: "Look around first", onPaired: {},
                                       startAddress: "desk.example.com", startCode: "48291",
                                       startNote: "That code is not right or has expired.").kScreen())

        // The connection page in each state.
        case "connection":
            return AnyView(ConnectionScreen(connection: Connection(preview: .connected), sampleDevices: ChatDebug.devices))
        case "connection-offline":
            return AnyView(ConnectionScreen(connection: Connection(preview: .offline("Your desktop did not answer. Check that Kairos is open and remote access is on."))))
        case "connection-signedout":
            return AnyView(ConnectionScreen(connection: Connection(preview: .signedOut)))
        case "connection-none":
            return AnyView(ConnectionScreen(connection: Connection(preview: .sample)))

        #if DEBUG
        // Restart to update on that page: each state against a made-up desktop, and its checks.
        case "update-checks": return AnyView(ChecksPage(title: "Restart to update", run: RestartUpdateChecks.run))
        case "update-checks-2": return AnyView(ChecksPage(title: "Restart to update", page: 2, run: RestartUpdateChecks.run))
        case "update-checks-3": return AnyView(ChecksPage(title: "Restart to update", page: 3, run: RestartUpdateChecks.run))
        case let name where name.hasPrefix("update-"): return AnyView(RestartUpdatePicture(state: String(name.dropFirst(7))))

        // Photos and videos in a chat, and their checks.
        case "media-composer": return AnyView(MediaDebugBotChat(sent: false))
        case "media-sent": return AnyView(MediaDebugBotChat(sent: true))
        // The viewer's picture tools: pictures, one that can be pressed, and their checks.
        case "picture-checks": return AnyView(ChecksPage(title: "Picture tools", run: PictureToolsChecks.run))
        case "picture-checks-2": return AnyView(ChecksPage(title: "Picture tools", page: 2, run: PictureToolsChecks.run))
        case let name where name.hasPrefix("picture-"): return AnyView(PictureToolsDebug(state: String(name.dropFirst(8))))
        case "media-model": return AnyView(MediaDebugModelChat())
        // Real documents (PDF, text, sheet) in the chat file viewer, through the system preview.
        case "doc-pdf": return AnyView(DocDebugViewer(start: 0))
        case "doc-text": return AnyView(DocDebugViewer(start: 1))
        case "doc-sheet": return AnyView(DocDebugViewer(start: 2))
        case "doc-memory": return AnyView(DocMemoryViewer())
        case "media-checks": return AnyView(ChecksPage(title: "Chat media", run: ChatMediaChecks.run))
        case "media-checks-2": return AnyView(ChecksPage(title: "Chat media", page: 2, run: ChatMediaChecks.run))
        case "media-checks-3": return AnyView(ChecksPage(title: "Chat media", page: 3, run: ChatMediaChecks.run))
        case "media-checks-4": return AnyView(ChecksPage(title: "Chat media", page: 4, run: ChatMediaChecks.run))

        // What connected apps returned: the rules, each look, and the chat with all of them on the made-up desktop.
        case "app-results-checks": return AnyView(ChecksPage(title: "Results of connected apps", run: AppResultChecks.run))
        case "app-results-checks-2": return AnyView(ChecksPage(title: "Results of connected apps", page: 2, run: AppResultChecks.run))
        case "app-results": return AnyView(AppResultChat(chat: AppResultSamples.chat))
        case "app-results-long": return AnyView(AppResultChat(chat: AppResultSamples.long))
        case "app-results-words": return AnyView(AppResultChat(chat: AppResultSamples.words))
        case let name where name.hasPrefix("app-results-"): return AnyView(AppResultPage(look: String(name.dropFirst(12))))

        // Answering an approval in words, and permission or model changes typed in words.
        case "approval-checks": return AnyView(ApprovalTextChecksPage())
        case "approval-checks-2": return AnyView(ApprovalTextChecksPage(page: 2))
        case "approval-checks-3": return AnyView(ApprovalTextChecksPage(page: 3))
        case "approval-checks-4": return AnyView(ApprovalTextChecksPage(page: 4))
        case "additions-checks": return AnyView(ChecksPage(title: "Archive, bots, models", run: AdditionsChecks.run))
        case "additions-checks-2": return AnyView(ChecksPage(title: "Archive, bots, models", page: 2, run: AdditionsChecks.run))
        case "additions-checks-3": return AnyView(ChecksPage(title: "Archive, bots, models", page: 3, run: AdditionsChecks.run))
        case "bot-model-checks": return AnyView(ChecksPage(title: "A bot's models in a chat", run: BotChatModelChecks.run))
        case "bot-model-checks-2": return AnyView(ChecksPage(title: "A bot's models in a chat", page: 2, run: BotChatModelChecks.run))
        case "unsent-checks": return AnyView(ChecksPage(title: "Unsent text", run: UnsentTextChecks.run))
        case "row-model-checks": return AnyView(ChecksPage(title: "Models in the list", run: ChatRowModelChecks.run))
        case "row-model-checks-2": return AnyView(ChecksPage(title: "Models in the list", page: 2, run: ChatRowModelChecks.run))
        case "kip-checks": return AnyView(ChecksPage(title: "Kip's notes, Inbox and drafts", run: KipChecks.run))
        case "project-checks": return AnyView(NewChatProjectChecksPage())

        // Formulas in replies: pictures, taps, a reply arriving, a long one scrolling, and the checks.
        case "maths-tap": return AnyView(MathTapPage())
        case "maths-arriving": return AnyView(MathArrivingPage())
        case "maths-long": return AnyView(MathLongPage())
        case "maths-checks": return AnyView(ChecksPage(title: "Formulas", run: MathChecks.run))
        case "maths-checks-2": return AnyView(ChecksPage(title: "Formulas", page: 2, run: MathChecks.run))
        case "maths-checks-3": return AnyView(ChecksPage(title: "Formulas", page: 3, run: MathChecks.run))
        case "maths-checks-4": return AnyView(ChecksPage(title: "Formulas", page: 4, run: MathChecks.run))
        case let name where name.hasPrefix("maths-"): return AnyView(MathPage(name: String(name.dropFirst(6))))

        // The workspace file reader in each state.
        case let name where name.hasPrefix("file-"): return AnyView(FileReaderPicture(state: String(name.dropFirst(5))))
        case "speed-checks": return AnyView(ChecksPage(title: "A long chat, a reply arriving", run: ChatSpeedChecks.run))
        case "long-checks": return AnyView(ChecksPage(title: "Long messages", run: LongMessageChecks.run))
        case "chip-checks": return AnyView(ChecksPage(title: "What a message was sent with", run: ChatReferenceChecks.run))
        case "leftover-checks": return AnyView(ChecksPage(title: "Waiting, viewer, cards", run: ChatLeftoverChecks.run))
        case "leftover-checks-2": return AnyView(ChecksPage(title: "Waiting, viewer, cards", page: 2, run: ChatLeftoverChecks.run))
        case let name where name.hasPrefix("viewer-"): return AnyView(ViewerDebug(look: String(name.dropFirst(7))))
        case "approve": return AnyView(ApproveDebugChat())
        case "approval-hold": return AnyView(ApprovalTextDebugChat(look: .hold))
        case "approval-offer": return AnyView(ApprovalTextDebugChat(look: .offer))
        case "approval-offer-ended": return AnyView(ApprovalTextDebugChat(look: .ended))

        // A reply with many tool steps, as the one quiet work row: done, still running, and opened.
        case "steps": return AnyView(StepsDebugChat(running: false))
        case "steps-working": return AnyView(StepsDebugChat(running: true))
        #endif

        default: return nil
        }
    }

    static let devices = [
        PhoneDeviceDTO(id: "d_1", name: "iPhone", model: "iPhone17,1",
                       createdAt: FlexibleDate(date: Date(timeIntervalSince1970: 1_794_300_000)),
                       lastSeenAt: FlexibleDate(date: Date(timeIntervalSince1970: 1_794_390_000)), current: true),
        PhoneDeviceDTO(id: "d_2", name: "Old phone", model: "iPhone15,2",
                       createdAt: FlexibleDate(date: Date(timeIntervalSince1970: 1_790_000_000)),
                       lastSeenAt: nil, current: false),
    ]
}

#if DEBUG
/// Pictures: a reply that used a dozen tools, with the raw things the desktop sends (a path, a command, a JSON
/// blob, a tool search), so the work row can be seen keeping them out. `-kWorkOpen YES` opens the row.
struct StepsDebugChat: View {
    let running: Bool
    @State private var chat: ModelChatState?
    @State private var chatID = "debug-steps-" + UUID().uuidString

    var body: some View {
        Group {
            if let chat {
                ModelChatView(chatID: chatID, debugState: chat)
            } else {
                Color.clear.kScreen()
            }
        }
        .onAppear {
            if chat == nil { chat = ChatStore.shared.modelChat(chatID) }
        }
        .task {
            try? await Task.sleep(for: .seconds(1))
            guard let chat else { return }
            var run = RunState(turnID: "debug-steps", prompt: "Make a design for an updated version of the shop website",
                               text: running ? "" : "Here is the plan: a calm one page site with the shop's hours, prices and a booking button.",
                               status: running ? .processing : .done)
            let steps: [(String, String, Bool, Bool)] = [
                ("ToolSearch", "select:mcp__studio__read_skill,mcp__studio__design_create,mcp__studio__design_edit", true, false),
                ("Glob", "/Users/sam/shop-app/static", true, false),
                ("Read", "/Users/sam/notes/vault/Design - Handoff.md", true, false),
                ("mcp__hive_mind__use_skill", "{\"slug\": \"design-canvas\"}", true, false),
                ("Read", "/Users/sam/shop-app", true, true),
                ("Read", "/Users/sam/shop-app/specs/frontend-style.md", true, false),
                ("Grep", "colour tokens in static/css", true, false),
                ("Read", "/Users/sam/shop-app/static/css/style.css", true, false),
                ("Bash", "cd /Users/sam/shop-app && ls docs docs/img | head -50; wc -c docs/index.html; grep -oE 'href=\"https?://[^\"]+\"' docs/", true, false),
                ("mcp__claude_ai_Gmail__search_threads", "{\"query\": \"from:supplier\"}", true, false),
                ("Write", "/Users/sam/shop-app/docs/brief.md", true, false),
                ("mcp__studio__design_create", "{\"brief\": \"Updated shop website: marketing site for the bike shop, warm paper, ink, gold\"}", !running, false),
            ]
            for (index, item) in steps.enumerated() {
                var line = StepLine(id: "s\(index)", text: ChatFormat.oneLine(item.1), done: item.2, failed: item.3, name: item.0)
                line.started = Date(timeIntervalSinceNow: Double((index - steps.count) * 9))
                line.ended = item.2 ? line.started?.addingTimeInterval(Double(index % 4) * 21 + 2) : nil
                run.steps.append(line)
            }
            ChatStore.shared.debugSetRun(chatID, run)
            chat.screenChanged(open: true, visible: true)
        }
    }
}
#endif
