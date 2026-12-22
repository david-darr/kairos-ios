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
    /// Which of the drawn states a picture shows.
    var sampleCase = SampleCase.ready
    nonisolated enum SampleCase: Sendable { case ready, empty, sending, error, lost, offline }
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
    private var connected: Bool { sample ? sampleCase != .offline : Connection.shared.client != nil }
    /// With no desktop there is nothing to send to, however much is written.
    private var canSend: Bool { connected && !trimmed.isEmpty }

    private static let noDesktop = "Connect to your desktop to make a video."
    private static let noVideo = "Your desktop started it without saying which video. Look in Studio."

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Say what it is about. Kairos plans it in its own chat, and nothing posts without you.")
                    .font(KFont.ui(15, relativeTo: .subheadline)).foregroundStyle(Palette.inkDim)
                    .padding(.horizontal, 4)
                TextField("What is the video about?", text: $idea, axis: .vertical)
                    .lineLimit(4...10)
                    .font(KFont.ui(17))
                    .foregroundStyle(sending ? Palette.inkDim : Palette.ink)
                    .focused($typing)
                    .disabled(sending)
                    .padding(16)
                    .frame(maxWidth: .infinity, minHeight: 126, alignment: .topLeading)
                    .kCard(radius: 22)
                    .contentShape(Rectangle())
                    .onTapGesture { typing = true }
                label("Format")
                formats
                label("Model")
                modelCard
                Text("Reference videos and saved styles are on your desktop.")
                    .font(KFont.ui(13, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint)
                    .padding(.horizontal, 4)
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 16)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .top, spacing: 0) { header }
        .safeAreaInset(edge: .bottom, spacing: 0) { footer }
        .kScreen()
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(item: $started) { VideoEditorScreen(projectID: $0) }
        .task { await load() }
    }

    private var header: some View {
        ZStack {
            Text("New video")
                .font(KFont.ui(16, .semibold)).foregroundStyle(Palette.ink)
                .padding(.horizontal, 16)
                .frame(height: 44)
                .kGlass(Capsule())
                .accessibilityAddTraits(.isHeader)
            HStack {
                GlassIconButton(symbol: "xmark", label: "Close") { dismiss() }
                Spacer()
            }
        }
        .kClearOfWindowControls()
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 8)
        .background { HeaderFade() }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(KFont.ui(13, .semibold, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint)
            .padding(.horizontal, 4)
            .padding(.bottom, -6)
    }

    /// Wide, Tall or Square: the chosen one is gold, each with a small outline of its shape.
    private var formats: some View {
        HStack(spacing: 0) {
            format("Wide 16:9", "16:9", CGSize(width: 17, height: 11))
            format("Tall 9:16", "9:16", CGSize(width: 10, height: 16))
            format("Square 1:1", "1:1", CGSize(width: 12, height: 12))
        }
        .padding(3)
        .kCard(radius: 24, raised: true)
    }

    private func format(_ title: String, _ value: String, _ shape: CGSize) -> some View {
        let picked = aspect == value
        return Button {
            Haptics.select()
            withAnimation(Motion.snappy) { aspect = value }
        } label: {
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .strokeBorder(lineWidth: 1.4)
                    .frame(width: shape.width, height: shape.height)
                Text(title).font(KFont.ui(14.5, picked ? .medium : .regular, relativeTo: .subheadline)).lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(picked ? Palette.onGold : Palette.inkDim)
            .frame(maxWidth: .infinity, minHeight: 42)
            .background(picked ? Palette.gold : .clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle(scale: 0.97))
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    /// The error card, when there is one, and Send, within reach of the thumb.
    private var footer: some View {
        VStack(spacing: 12) {
            if let problem {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: "exclamationmark.circle").font(.system(size: 14)).foregroundStyle(Palette.danger)
                    Text(problem).font(KFont.ui(14.5, relativeTo: .subheadline)).foregroundStyle(Palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .kCard(radius: 22)
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Palette.danger, lineWidth: 1))
            }
            Button { Task { await send() } } label: {
                Group {
                    if sending { ProgressView().tint(ChatsAccent.ink) } else {
                        Text("Send").font(KFont.ui(16.5, .semibold))
                            .foregroundStyle(canSend ? ChatsAccent.ink : Palette.inkDim)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 50)
                // Solid grey when it cannot be used, so the word still reads.
                .background(canSend ? ChatsAccent.fill : Palette.surface2, in: Capsule())
            }
            .buttonStyle(PressStyle(scale: 0.97))
            .disabled(!canSend || sending)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    private var modelCard: some View {
        Menu {
            Toggle("Your default model", isOn: Binding(get: { chosen == nil }, set: { _ in chosen = nil }))
            ForEach(connections.filter(\.canPlan)) { item in
                Toggle(isOn: Binding(get: { chosen == item.id }, set: { _ in chosen = item.id })) {
                    Text(item.name ?? item.model ?? "Model")
                    if item.name != nil, let model = item.model { Text(model) }
                }
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "cpu").font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.goldText)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model?.name ?? "Your default model").font(KFont.ui(16, .medium)).foregroundStyle(Palette.ink)
                    Text(model?.model ?? "The connection Studio uses by default")
                        .font(KFont.ui(13.5, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint).lineLimit(1)
                }
                Spacer(minLength: 0)
                Text("Change").font(KFont.ui(14.5, relativeTo: .subheadline)).foregroundStyle(Palette.goldText)
            }
            .padding(16)
            .kCard(radius: 22)
        }
    }

    private func load() async {
        if sample {
            connections = [StudioConnectionDTO(id: "a", name: "Kairos models", model: "claude-opus")]
            if sampleCase != .empty && sampleCase != .offline {
                idea = "Three ways to clean a bike chain in under a minute"
                chosen = "a"
            }
            switch sampleCase {
            case .sending: sending = true
            case .error: problem = APIError.noAnswer
            case .lost: problem = Self.noVideo
            case .offline: problem = Self.noDesktop
            case .ready, .empty: break
            }
            return
        }
        guard let client = Connection.shared.client else {
            problem = Self.noDesktop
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
                problem = Self.noVideo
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
