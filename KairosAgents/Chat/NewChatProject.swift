import SwiftUI

/// The project a new chat starts in: the picker under the new chat's heading, and what the phone says about folders.
/// The phone only ever sends a project's id. Folders are set on the desktop, and only an admin's chats get them.
enum NewChatProject {
    static func isAdmin(sample: Bool) -> Bool { sample || (Connection.shared.desktop?.isAdmin ?? false) }

    /// Under the picker, once a project is chosen.
    static func before(admin: Bool) -> String {
        admin ? "Uses the project's folder, if it has one on your desktop."
            : "Joins the project without its folder: only an admin's chats can use one."
    }

    /// Said once the chat is made: the folder it got, or that it got none. A member was told before.
    static func after(project: String?, folder: String?, admin: Bool) -> String? {
        let name = project ?? "this project"
        if let folder, let last = folder.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last {
            return "In \(name), working in the folder \(last)."
        }
        return admin ? "\(name) has no folder on your desktop, so this chat has none." : nil
    }
}

struct NewChatProjectPicker: View {
    let chat: ModelChatState
    let projects: [ChatProject]

    var body: some View {
        let chosen = projects.first { $0.id == chat.projectID }
        VStack(spacing: 8) {
            Menu {
                Button("No project", systemImage: chosen == nil ? "checkmark" : "minus") { chat.chooseProject(nil) }
                ForEach(projects) { project in
                    Button(project.name, systemImage: project.id == chosen?.id ? "checkmark" : "folder") {
                        chat.chooseProject(project.id)
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(chosen.map { "In \($0.name)" } ?? "No project")
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold))
                }
                .font(KFont.ui(14, .medium, relativeTo: .footnote))
                .foregroundStyle(Palette.inkDim)
                .padding(.horizontal, 14)
                .frame(height: 32)
                .kGlass(Capsule(), interactive: true)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Project: \(chosen?.name ?? "No project")")
            if chosen != nil {
                Text(NewChatProject.before(admin: NewChatProject.isAdmin(sample: chat.isSample)))
                    .font(KFont.ui(12.5, relativeTo: .caption))
                    .foregroundStyle(Palette.inkFaint)
                    .multilineTextAlignment(.center)
            }
        }
    }
}

// MARK: - Checks

#if DEBUG

/// What the desktop is asked for when a new chat starts, through the real chat state on the sample desktop.
@MainActor
enum NewChatProjectChecks {
    static func run() async -> [CheckOutcome] {
        await runChecks([
            ("create.body", {
                let with = APIClient.chatCreateBody(title: "New Chat", projectID: "p-shop")
                try expect(with == ["title": "New Chat", "project_id": "p-shop"], "body \(with)")
                let without = APIClient.chatCreateBody(title: "New Chat", projectID: nil)
                try expect(without == ["title": "New Chat"], "body \(without)")
                return "project_id sent only when a project is chosen"
            }),
            ("create.chosen", { try await started(choosing: ["p-shop"], expecting: "p-shop") }),
            ("create.changed", { try await started(choosing: ["p-shop", "p-home"], expecting: "p-home") }),
            ("create.none", { try await started(choosing: ["p-shop", nil], expecting: nil) }),
            ("open.unread", {
                let saved = ChatStore.shared.modelChat("check-unread-" + UUID().uuidString)
                try expect(!saved.showsEmptyState, "a saved chat not read yet shows the New chat screen")
                try expect(ChatStore.shared.modelChat(nil).showsEmptyState, "a new chat lost its screen")
                return "a saved chat is never drawn as a new one while it opens"
            }),
            ("create.words", {
                try expect(NewChatProject.after(project: "Bike shop", folder: "C:\\Projects\\shop", admin: true)
                    == "In Bike shop, working in the folder shop.", "folder line")
                try expect(NewChatProject.after(project: "Bike shop", folder: nil, admin: true)
                    == "Bike shop has no folder on your desktop, so this chat has none.", "no folder line")
                try expect(NewChatProject.after(project: "Bike shop", folder: nil, admin: false) == nil, "member")
                return "says which folder, or that there is none"
            }),
        ])
    }

    private static func started(choosing: [String?], expecting: String?) async throws -> String {
        let chat = ChatStore.shared.modelChat(nil)
        for project in choosing { chat.chooseProject(project) }
        SampleBackend.lastCreatedProject = "not asked"
        chat.send("Hello")
        let asked = await waitUntil { SampleBackend.lastCreatedProject != "not asked" }
        try expect(asked, "no chat was made")
        let got = SampleBackend.lastCreatedProject
        try expect(got == expecting, "asked for \(got ?? "none")")
        return "chose \(choosing.map { $0 ?? "none" }.joined(separator: ", ")); created with \(got ?? "no project")"
    }
}

struct NewChatProjectChecksPage: View {
    var body: some View {
        ChecksPage(title: "New chat project", page: 1, run: NewChatProjectChecks.run)
    }
}
#endif
