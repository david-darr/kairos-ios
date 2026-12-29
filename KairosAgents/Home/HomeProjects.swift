import SwiftUI

// Chat projects (core/projects.py on the desktop): shared instructions and documents for the chats in
// them. Home shows them as a row of chips; a project opens to its own chats.

/// The projects as one row of 34-point chips (folder, name, chat count), then a round + for a new project.
/// The row scrolls sideways when the chips are wider than the screen.
struct ProjectsRow: View {
    let projects: [ChatProject]
    let open: (ChatProject) -> Void

    @State private var creating = false
    @ScaledMetric(relativeTo: .footnote) private var chipHeight: CGFloat = 34
    private var store: ChatStore { ChatStore.shared }

    var body: some View {
        // 3 + the chips' own 5 above their 34 points of 44 make the board's 8.
        VStack(alignment: .leading, spacing: 3) {
            SectionLabel(text: "Projects").modifier(OnDrawing()).padding(.horizontal, 4)
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(projects) { project in
                        Button {
                            Haptics.tap()
                            open(project)
                        } label: {
                            chip(project)
                        }
                        .buttonStyle(PressStyle(scale: 0.96))
                        .accessibilityLabel("\(project.name), \(countWords(project))")
                    }
                    Button {
                        Haptics.tap()
                        creating = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Palette.inkDim)
                            .frame(width: chipHeight, height: chipHeight)
                            .overlay(Circle().strokeBorder(Palette.line, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle(scale: 0.92))
                    .accessibilityLabel("New project")
                }
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
            .frame(minHeight: 44)
        }
        .sheet(isPresented: $creating) {
            NewProjectSheet { open($0) }
        }
    }

    private func chats(_ project: ChatProject) -> Int { store.chats(inProject: project.id).count }

    private func countWords(_ project: ChatProject) -> String {
        chats(project) == 1 ? "1 chat" : "\(chats(project)) chats"
    }

    private func chip(_ project: ChatProject) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "folder")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Palette.goldText)
            Text(project.name)
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
            Text("\(chats(project))")
                .foregroundStyle(Palette.inkFaint)
                .monospacedDigit()
        }
        .font(KFont.ui(13.5, relativeTo: .footnote))
        .padding(.horizontal, 12)
        .frame(height: chipHeight)
        .background(Palette.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(Palette.line, lineWidth: 1))
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

/// "Move to project" in a chat's long-hold menu.
struct ProjectMenu: View {
    let conversation: Conversation
    @Environment(ChromeState.self) private var chrome
    private var store: ChatStore { ChatStore.shared }

    var body: some View {
        if !store.projects.isEmpty {
            Menu {
                ForEach(store.projects) { project in
                    Button(project.name, systemImage: project.id == conversation.projectID ? "checkmark" : "folder") {
                        move(to: project.id == conversation.projectID ? nil : project.id, name: project.name)
                    }
                }
                if conversation.projectID != nil {
                    Divider()
                    Button("Take out of the project", systemImage: "folder.badge.minus") { move(to: nil, name: nil) }
                }
            } label: {
                Label("Move to project", systemImage: "folder")
            }
        }
    }

    private func move(to projectID: String?, name: String?) {
        Haptics.select()
        Task {
            if let problem = await store.move(chat: conversation.id, toProject: projectID) {
                chrome.say(problem)
            } else {
                chrome.say(name.map { "Moved to \($0)" } ?? "Taken out of the project")
            }
        }
    }
}

/// One project: its instructions, its chats, and a new chat in it.
struct ProjectScreen: View {
    let projectID: String

    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss
    @State private var swiped: String?
    @State private var deleting: Conversation?
    private var archive: ChatArchive { ChatArchive.shared }
    private var store: ChatStore { ChatStore.shared }

    var body: some View {
        let project = store.project(projectID)
        let chats = store.chats(inProject: projectID)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let project {
                    if !project.instructions.isEmpty || project.documentCount > 0 {
                        VStack(alignment: .leading, spacing: 6) {
                            if !project.instructions.isEmpty {
                                Text(project.instructions)
                                    .font(KFont.ui(15, relativeTo: .subheadline))
                                    .foregroundStyle(Palette.inkDim)
                                    .lineLimit(4)
                            }
                            if project.documentCount > 0 {
                                Label(project.documentCount == 1 ? "1 document" : "\(project.documentCount) documents", systemImage: "doc.on.doc")
                                    .font(KFont.ui(13, relativeTo: .footnote))
                                    .foregroundStyle(Palette.inkFaint)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .kCard(radius: 20)
                    }

                    Button {
                        Haptics.tap()
                        router.push(.newChatInProject(projectID), on: .home)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "plus")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(Palette.onGold)
                                .frame(width: 34, height: 34)
                                .background(Palette.gold, in: Circle())
                            Text("New chat in this project")
                                .font(KFont.ui(16, .medium))
                                .foregroundStyle(Palette.ink)
                            Spacer(minLength: 0)
                        }
                        .padding(12)
                        .kCard(radius: 20, raised: true)
                    }
                    .buttonStyle(PressStyle(scale: 0.985))

                    if chats.isEmpty {
                        Text("No chats in this project yet. Start one above, or hold a chat on Home and move it here.")
                            .font(KFont.ui(14.5, relativeTo: .subheadline))
                            .foregroundStyle(Palette.inkFaint)
                            .frame(maxWidth: .infinity)
                            .multilineTextAlignment(.center)
                            .padding(.top, 20)
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(chats.enumerated()), id: \.element.id) { index, conversation in
                                ArchiveSwipeRow(id: conversation.id, open: $swiped, enabled: archive.on, tap: { router.open(conversation) },
                                                archive: { Task { await archive.archive([conversation.id], title: conversation.title) } },
                                                delete: { deleting = conversation }) {
                                    ConversationRow(conversation: conversation)
                                }
                                .contextMenu {
                                    ProjectMenu(conversation: conversation)
                                    if archive.on, archive.waiting(conversation.id) == nil {
                                        Button("Archive", systemImage: "archivebox") {
                                            Task { await archive.archive([conversation.id], title: conversation.title) }
                                        }
                                    }
                                }
                                .arrives(min(index, 12) + 1)
                            }
                        }
                    }
                    if archive.count(inProject: projectID) > 0 {
                        ArchivedCountRow(count: archive.count(inProject: projectID)) { router.push(.archive(projectID), on: .home) }
                            .padding(.top, chats.isEmpty ? 0 : -12)
                    }
                } else {
                    Text("This project is no longer on your desktop.")
                        .font(KFont.ui(15, relativeTo: .subheadline))
                        .foregroundStyle(Palette.inkDim)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 60)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 30)
        }
        .scrollIndicators(.hidden)
        .refreshable { await store.refreshHome() }
        .safeAreaInset(edge: .top, spacing: 0) {
            ZStack {
                Text(project?.name ?? "Project")
                    .font(KFont.ui(17, .semibold, relativeTo: .headline))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .padding(.horizontal, 64)
                HStack {
                    GlassIconButton(symbol: "chevron.left", label: "Back to Home") { dismiss() }
                    Spacer()
                }
            }
            .kClearOfWindowControls()
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 10)
            .background { HeaderFade() }
        }
        .kScreen()
        .actionNotice()
        .confirmationDialog("Delete this chat?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                guard let chat = deleting else { return }
                deleting = nil
                Task {
                    let state = store.modelChat(chat.id)
                    let gone = await state.delete()
                    ActionNotices.shared.show(gone ? "Chat deleted" : state.notice ?? "Could not delete that chat.", symbol: "trash", failed: !gone, seconds: 4)
                }
            }
            Button("Keep it", role: .cancel) { deleting = nil }
        } message: {
            Text("The chat and its messages are removed from your desktop. This cannot be undone.")
        }
        .onChange(of: store.generation) { dismiss() }
    }
}

/// A name and instructions for a new project, made on the desktop.
struct NewProjectSheet: View {
    let made: (ChatProject) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var instructions = ""
    @State private var saving = false
    @State private var problem: String?
    @FocusState private var naming: Bool

    var body: some View {
        FittedSheet(estimate: 460) {
            VStack(alignment: .leading, spacing: 16) {
                Text("New project")
                    .font(KFont.ui(20, .semibold, relativeTo: .title3))
                    .foregroundStyle(Palette.ink)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 30)

                TextField("Name", text: $name)
                    .font(KFont.ui(16.5))
                    .foregroundStyle(Palette.ink)
                    .focused($naming)
                    .padding(14)
                    .kCard(radius: 18)

                TextField("Instructions every chat in it follows (optional)", text: $instructions, axis: .vertical)
                    .font(KFont.ui(16))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(3...6)
                    .padding(14)
                    .kCard(radius: 18)

                if let problem {
                    Text(problem)
                        .font(KFont.ui(14, relativeTo: .footnote))
                        .foregroundStyle(Palette.danger)
                }

                Button(action: save) {
                    Text(saving ? "Making it" : "Make project")
                        .font(KFont.ui(16, .semibold))
                        .foregroundStyle(Palette.onGold)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Palette.gold, in: Capsule())
                        .opacity(trimmedName.isEmpty || saving ? 0.5 : 1)
                }
                .buttonStyle(PressStyle(scale: 0.97))
                .disabled(trimmedName.isEmpty || saving)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 24)
        }
        .onAppear { naming = true }
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func save() {
        guard !trimmedName.isEmpty else { return }
        saving = true
        problem = nil
        Task {
            do {
                let project = try await ChatStore.shared.createProject(
                    name: trimmedName, instructions: instructions.trimmingCharacters(in: .whitespacesAndNewlines))
                Haptics.success()
                dismiss()
                made(project)
            } catch {
                saving = false
                problem = error.plainWords
            }
        }
    }
}
