import SwiftUI

// Studio's Create screen on the phone (audit row 44, ios-studio-handover.md): an idea, a format, a model and Send.
// It saves the desktop's creation draft and starts it (PUT then POST .../start, host feature studio_drafts), which
// makes one video project and its Studio chat, then opens that video. Shown only when the desktop advertises drafts.
// Planning into shots, reference videos and saved styles stay on the desktop.

/// GET /api/tab-studio/features: only the part this screen needs.
nonisolated struct StudioPartsDTO: Decodable, Sendable { var studioDrafts: Bool? }

/// GET /api/tab-studio/capabilities: the model connections and whether each can plan a video.
nonisolated struct StudioCapabilitiesDTO: Decodable, Sendable { var connections: [StudioConnectionDTO] }

nonisolated struct StudioConnectionDTO: Decodable, Sendable, Identifiable, Hashable {
    var id: String
    var name: String?
    var model: String?
    var canPlan: Bool

    private enum Keys: String, CodingKey { case id, name, model, tasks }
    private struct Task: Decodable { var supported: Bool? }
    private struct Tasks: Decodable { var planAndEdit: Task? }

    init(from decoder: any Decoder) throws {
        let box = try decoder.container(keyedBy: Keys.self)
        id = try box.decode(String.self, forKey: .id)
        name = try? box.decodeIfPresent(String.self, forKey: .name)
        model = try? box.decodeIfPresent(String.self, forKey: .model)
        // A connection without a plain yes or no stays offered; the desktop checks it again at Send.
        canPlan = (try? box.decodeIfPresent(Tasks.self, forKey: .tasks))?.planAndEdit?.supported ?? true
    }

    init(id: String, name: String, model: String?) {
        self.id = id; self.name = name; self.model = model; canPlan = true
    }
}

nonisolated struct StudioDraftDTO: Decodable, Sendable { var revision: Int }
nonisolated struct StudioStartDTO: Decodable, Sendable { var videoId: String? }

extension APIClient {
    /// False on a desktop without Studio's drafts (or with the Studio tab off).
    func studioDraftsOn() async -> Bool {
        let parts: StudioPartsDTO? = try? await get("/api/tab-studio/features")
        return parts?.studioDrafts == true
    }

    func studioCapabilities() async throws -> [StudioConnectionDTO] {
        let answer: StudioCapabilitiesDTO = try await get("/api/tab-studio/capabilities")
        return answer.connections
    }

    func studioSaveDraft(id: String, revision: Int, idea: String, aspect: String, endpointID: String?) async throws -> StudioDraftDTO {
        var body: [String: Any] = ["expected_revision": revision, "idea": idea, "style": ["kind": "auto"],
                                   "targets": [["aspect": aspect]]]
        if let endpointID { body["binding"] = ["endpoint_id": endpointID] }
        return try await request("PUT", "/api/tab-studio/drafts/\(id)", json: body)
    }

    /// A retried request id answers with the same receipt, so a lost reply never makes a second project.
    func studioStartDraft(id: String, requestID: String) async throws -> StudioStartDTO {
        try await request("POST", "/api/tab-studio/drafts/\(id)/start", json: ["request_id": requestID])
    }
}

struct StudioCreateScreen: View {
    /// The screenshots: held connections, no desktop, and Send does nothing.
    var sample = false
    @Environment(\.dismiss) private var dismiss
    @State private var idea = ""
    @State private var aspect = "16:9"
    @State private var connections: [StudioConnectionDTO] = []
    @State private var chosen: String?
    @State private var problem: String?
    @State private var sending = false
    @State private var draftID = UUID().uuidString
    @State private var requestID = UUID().uuidString
    @State private var revision = 0
    @State private var started: String?
    @FocusState private var typing: Bool

    private var trimmed: String { idea.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var model: StudioConnectionDTO? { connections.first { $0.id == chosen } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("New video")
                    .font(KFont.ui(26, .semibold, relativeTo: .title2)).foregroundStyle(Palette.ink)
                Text("Say what it is about. Kairos plans it in its own chat, and nothing posts without you.")
                    .font(KFont.ui(14.5)).foregroundStyle(Palette.inkDim)
                TextField("What is the video about?", text: $idea, axis: .vertical)
                    .lineLimit(4...10)
                    .font(KFont.ui(17))
                    .foregroundStyle(Palette.ink)
                    .focused($typing)
                    .padding(14)
                    .kCard(radius: 22)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Format").font(KFont.ui(13, .semibold)).foregroundStyle(Palette.inkFaint)
                    Picker("Format", selection: $aspect) {
                        Text("Wide 16:9").tag("16:9")
                        Text("Tall 9:16").tag("9:16")
                        Text("Square 1:1").tag("1:1")
                    }
                    .pickerStyle(.segmented)
                }
                modelCard
                Text("Reference videos and saved styles are on your desktop.")
                    .font(KFont.ui(13)).foregroundStyle(Palette.inkFaint)
                if let problem {
                    Text(problem).font(KFont.ui(14)).foregroundStyle(Palette.danger)
                }
                Button { Task { await send() } } label: {
                    Group {
                        if sending { ProgressView().tint(ChatsAccent.ink) } else {
                            Text("Send").font(KFont.ui(16.5, .semibold)).foregroundStyle(ChatsAccent.ink)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(ChatsAccent.fill, in: Capsule())
                }
                .buttonStyle(PressStyle(scale: 0.97))
                .disabled(trimmed.isEmpty || sending)
                .opacity(trimmed.isEmpty ? 0.45 : 1)
            }
            .padding(18)
        }
        .scrollDismissesKeyboard(.interactively)
        .kScreen()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close") { dismiss() }
            }
        }
        .navigationDestination(item: $started) { VideoEditorScreen(projectID: $0) }
        .task { await load() }
    }

    private var modelCard: some View {
        Menu {
            Button("Your default model") { chosen = nil }
            ForEach(connections.filter(\.canPlan)) { item in
                Button(item.name ?? item.model ?? "Model") { chosen = item.id }
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "cpu").font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.goldText)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model?.name ?? "Your default model").font(KFont.ui(16, .medium)).foregroundStyle(Palette.ink)
                    Text(model?.model ?? "The connection Studio uses by default")
                        .font(KFont.ui(13)).foregroundStyle(Palette.inkFaint).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.inkFaint)
            }
            .padding(14)
            .kCard(radius: 22)
        }
    }

    private func load() async {
        if sample {
            idea = "Three ways to clean a bike chain in under a minute"
            connections = [StudioConnectionDTO(id: "a", name: "Kairos models", model: "claude-opus")]
            chosen = "a"
            return
        }
        guard let client = Connection.shared.client else {
            problem = "Connect to your desktop to make a video."
            return
        }
        connections = (try? await client.studioCapabilities()) ?? []
    }

    private func send() async {
        guard !sample, !trimmed.isEmpty, !sending, let client = Connection.shared.client else { return }
        sending = true
        problem = nil
        typing = false
        defer { sending = false }
        do {
            let saved = try await client.studioSaveDraft(id: draftID, revision: revision, idea: trimmed, aspect: aspect, endpointID: chosen)
            revision = saved.revision
            let receipt = try await client.studioStartDraft(id: draftID, requestID: requestID)
            guard let video = receipt.videoId else {
                problem = "Your desktop started it without saying which video. Look in Studio."
                return
            }
            // The next idea is a new draft, never this one again.
            draftID = UUID().uuidString
            requestID = UUID().uuidString
            revision = 0
            started = video
        } catch {
            problem = error.plainWords
        }
    }
}
