import SwiftUI

// Studio's Create screen on the phone (audit row 44, ios-studio-handover.md): an idea, a format, a model and Send.
// It saves the desktop's creation draft and starts it (PUT then POST .../start, host feature studio_drafts), which
// makes one video project and its Studio chat, then opens that video. Shown only when the desktop advertises drafts.
// Reference videos and a style are chosen here too (StudioRefs.swift); planning into shots stays on the desktop.

/// GET /api/tab-studio/features: which of Studio's parts this desktop has turned on. A part it does not name is off.
nonisolated struct StudioPartsDTO: Decodable, Sendable, Equatable {
    var studioDrafts: Bool?
    var studioStoryboard: Bool?
    var studioReferences: Bool?
    var studioStyleTraits: Bool?
    var studioJobs: Bool?
    var studioCancel: Bool?
    var studioSwitch: Bool?
    var studioSync: Bool?
    var studioDeliveryStatus: Bool?
}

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

nonisolated struct StudioDraftDTO: Decodable, Sendable {
    nonisolated struct Style: Decodable, Sendable { var kind: String?; var packId: String?; var version: Int?; var reportId: String? }
    nonisolated struct Target: Decodable, Sendable { var aspect: String? }
    nonisolated struct Binding: Decodable, Sendable { var endpointId: String? }
    nonisolated struct Reference: Decodable, Sendable { var kind: String; var url: String?; var id: String?; var filename: String?
        /// What reading the video gave, and what the person takes from it.
        var reportId: String?; var take: [String: Bool]?
    }
    var revision: Int
    var idea: String?
    var style: Style?
    var targets: [Target]?
    var binding: Binding?
    var references: [Reference]?
    /// Set once the draft has been started.
    var videoId: String?
}
nonisolated struct StudioStartDTO: Decodable, Sendable { var videoId: String? }

extension APIClient {
    /// False on a desktop without Studio's drafts (or with the Studio tab off).
    func studioDraftsOn() async -> Bool {
        await studioParts().studioDrafts == true
    }

    /// Everything off on a desktop that does not answer this.
    func studioParts() async -> StudioPartsDTO {
        (try? await get("/api/tab-studio/features")) ?? StudioPartsDTO()
    }

    func studioCapabilities() async throws -> [StudioConnectionDTO] {
        let answer: StudioCapabilitiesDTO = try await get("/api/tab-studio/capabilities")
        return answer.connections
    }

    func studioSaveDraft(id: String, revision: Int, idea: String, aspect: String, endpointID: String?,
                         style: StudioStyle = .auto, references: [[String: Any]] = []) async throws -> StudioDraftDTO {
        try await request("PUT", "/api/tab-studio/drafts/\(id)",
                          json: Self.studioDraftBody(revision: revision, idea: idea, aspect: aspect, endpointID: endpointID,
                                                     style: style, references: references))
    }

    static func studioDraftBody(revision: Int, idea: String, aspect: String, endpointID: String?, style: StudioStyle,
                                references: [[String: Any]]) -> [String: Any] {
        var body: [String: Any] = ["expected_revision": revision, "idea": idea, "style": style.json,
                                   "targets": [["aspect": aspect]]]
        if let endpointID { body["binding"] = ["endpoint_id": endpointID] }
        // Left out when there are none: a desktop from before references refuses a field it does not know.
        if !references.isEmpty { body["references"] = references }
        return body
    }

    /// The draft as it stands now, asked after a save was refused because it had changed.
    func studioDraft(id: String) async throws -> StudioDraftDTO {
        try await get("/api/tab-studio/drafts/\(id)")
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
    nonisolated enum SampleCase: Sendable {
        case ready, empty, sending, error, lost, offline, reading, refs, style, changed
        case refEmpty, refReading, refReady, refLong, refTraits, refTrouble
    }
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
    @State private var parts = StudioPartsDTO()
    @State private var refs = StudioReferences()
    @State private var style = StudioStyle.auto
    @State private var packs: StudioPacksDTO?
    /// The draft as another device saved it, until the person picks one.
    @State private var theirs: StudioDraftDTO?
    @State private var drawer: Drawer?
    @State private var openTraits: String?

    private enum Drawer: String, Identifiable { case references, style; var id: String { rawValue } }

    private var trimmed: String { idea.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var model: StudioConnectionDTO? { connections.first { $0.id == chosen } }
    private var connected: Bool { sample ? sampleCase != .offline : Connection.shared.client != nil }
    /// With no desktop there is nothing to send to, however much is written.
    private var canSend: Bool { connected && !trimmed.isEmpty && theirs == nil }
    private var referencesOn: Bool { parts.studioReferences == true }
    private var formatWords: String { aspect == "9:16" ? "Tall 9:16" : aspect == "1:1" ? "Square 1:1" : "Wide 16:9" }

    private static let noDesktop = "Connect to your desktop to make a video."
    private static let noVideo = "Your desktop started it without saying which video. Look in Studio."

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(theirs == nil ? "Say what it is about. Kairos plans it in its own chat, and nothing posts without you."
                     : "You have two versions of this idea. Pick one to go on.")
                    .font(KFont.ui(15, relativeTo: .subheadline)).foregroundStyle(Palette.inkDim)
                    .padding(.horizontal, 4)
                if let theirs { conflictCard(theirs) }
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
                choices
                if connected, !referencesOn {
                    Text("Reference videos are on your desktop.")
                        .font(KFont.ui(13, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint)
                        .padding(.horizontal, 4)
                }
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
        .onDisappear { refs.stop() }
        .sheet(item: $drawer) { which in
            switch which {
            case .references:
                StudioReferencesSheet(refs: refs, format: formatWords, traitsOn: parts.studioStyleTraits == true, openTraits: openTraits)
            case .style:
                StudioStyleSheet(style: $style, packs: packs, reference: refs.read)
            }
        }
        // A style taken from a video goes when the video does.
        .onChange(of: refs.items) {
            if case .reference(let report, _) = style, !refs.items.contains(where: { $0.record?.reportId == report }) { style = .auto }
        }
    }

    /// Reference, Style and Model, one card.
    private var choices: some View {
        VStack(spacing: 0) {
            if referencesOn {
                choiceRow("play.rectangle", "Reference", refs.summary, refs.items.isEmpty ? "Add" : "Open", bar: readingProgress) {
                    openTraits = nil
                    drawer = .references
                }
                Palette.line.frame(height: 1)
            }
            if packs != nil {
                choiceRow("paintbrush", "Style", style.words, "Change") { drawer = .style }
                Palette.line.frame(height: 1)
            }
            modelRow
        }
        .kCard(radius: 22)
    }

    private var readingProgress: Double? {
        guard let reading = refs.reading else { return nil }
        if case .reading(let progress) = reading.phase { return progress }
        return 0
    }

    private func choiceRow(_ symbol: String, _ title: String, _ detail: String, _ action: String, bar: Double? = nil,
                           open: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            typing = false
            open()
        } label: {
            rowFace(symbol, title, detail, action, bar: bar)
        }
        .buttonStyle(PressStyle())
    }

    private func rowFace(_ symbol: String, _ title: String, _ detail: String, _ action: String, bar: Double? = nil) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.goldText).frame(width: 20)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(KFont.ui(16, .medium)).foregroundStyle(Palette.ink)
                Text(detail).font(KFont.ui(13.5, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint)
                    .lineLimit(1).truncationMode(.middle)
                if let bar { StudioBar(value: bar).padding(.top, 3) }
            }
            Spacer(minLength: 0)
            Text(action).font(KFont.ui(14.5, relativeTo: .subheadline)).foregroundStyle(Palette.goldText)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, minHeight: 62, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func conflictCard(_ other: StudioDraftDTO) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "arrow.triangle.branch").font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.goldText)
                VStack(alignment: .leading, spacing: 3) {
                    Text("This draft changed on your desktop").font(KFont.ui(15.5, .semibold)).foregroundStyle(Palette.ink)
                    Text("There it says: “\(other.idea ?? "")”.")
                        .font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.inkDim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 8) {
                PillButton(title: "Use that one", wide: true) { take(other) }
                PillButton(title: "Keep mine", look: .main, wide: true) {
                    revision = other.revision
                    theirs = nil
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .kCard(radius: 22)
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Palette.gold.opacity(0.7), lineWidth: 1))
    }

    private func take(_ other: StudioDraftDTO) {
        idea = other.idea ?? idea
        if let value = other.targets?.first?.aspect { aspect = value }
        chosen = other.binding?.endpointId
        refs.keep(other.references ?? [])
        style = .auto
        if let kept = other.style, let pack = kept.packId {
            if kept.kind == "builtin" {
                style = .builtIn(id: pack, name: packs?.builtIn?.first { $0.id == pack }?.name ?? pack)
            } else if kept.kind == "saved", let version = kept.version {
                style = .saved(id: pack, version: version, name: packs?.packs?.first { $0.id == pack }?.name ?? "Saved style")
            }
        }
        if other.style?.kind == "reference",
           let item = refs.items.first(where: { $0.reportID != nil && $0.reportID == other.style?.reportId }), let report = item.reportID {
            style = .reference(report: report, name: item.name)
        }
        revision = other.revision
        theirs = nil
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
            if refs.reading != nil {
                Text("Send now and the video starts without this reference.")
                    .font(KFont.ui(13.5, relativeTo: .footnote)).foregroundStyle(Palette.inkDim)
                    .multilineTextAlignment(.center)
            }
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

    private var modelRow: some View {
        Menu {
            Toggle("Your default model", isOn: Binding(get: { chosen == nil }, set: { _ in chosen = nil }))
            ForEach(connections.filter(\.canPlan)) { item in
                Toggle(isOn: Binding(get: { chosen == item.id }, set: { _ in chosen = item.id })) {
                    Text(item.name ?? item.model ?? "Model")
                    if item.name != nil, let model = item.model { Text(model) }
                }
            }
        } label: {
            rowFace("cpu", "Model", modelWords, "Change")
        }
    }

    private var modelWords: String {
        guard let model else { return "Your default model" }
        return [model.name, model.model].compactMap { $0 }.joined(separator: " · ")
    }

    private func load() async {
        if sample {
            loadSample()
            return
        }
        guard let client = Connection.shared.client else {
            problem = Self.noDesktop
            return
        }
        async let listed = try? client.studioCapabilities()
        async let turnedOn = client.studioParts()
        async let styles = try? client.studioPacks()
        connections = await listed ?? []
        parts = await turnedOn
        packs = await styles
    }

    private func send() async {
        guard !sample, canSend, !sending, let client = Connection.shared.client else { return }
        sending = true
        problem = nil
        typing = false
        defer { sending = false }
        do {
            let saved = try await save(client)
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
            refs.stop()
            refs = StudioReferences()
            style = .auto
            started = video
        } catch APIError.server(409, let words) {
            // The draft changed somewhere else: show both and never write over it.
            if let other = try? await client.studioDraft(id: draftID), other.revision != revision {
                theirs = other
            } else {
                requestID = UUID().uuidString
                problem = words.isEmpty ? "This draft changed. Try again." : words
            }
        } catch let error as APIError where error.isOffline {
            problem = "Your desktop did not answer. Your idea is still here."
        } catch {
            problem = error.plainWords
        }
    }

    /// Save the draft. When the only other change is this same save, whose answer was lost, carry on with it.
    private func save(_ client: APIClient) async throws -> StudioDraftDTO {
        let list = refs.json(traits: parts.studioStyleTraits == true)
        do {
            return try await client.studioSaveDraft(id: draftID, revision: revision, idea: trimmed, aspect: aspect,
                                                    endpointID: chosen, style: style, references: list)
        } catch APIError.server(409, let words) {
            if let other = try? await client.studioDraft(id: draftID), other.idea == trimmed.split(whereSeparator: \.isWhitespace).joined(separator: " "),
               other.targets?.first?.aspect == aspect, other.binding?.endpointId == chosen, StudioReferences.same(other.references ?? [], as: list) {
                return other
            }
            throw APIError.server(status: 409, detail: words)
        }
    }

    private func loadSample() {
        let held = sampleCase
        connections = [StudioConnectionDTO(id: "a", name: "Kairos models", model: "Opus 5.6")]
        parts.studioReferences = true
        parts.studioStyleTraits = true
        packs = StudioLastSample.packs
        if held != .empty && held != .offline {
            idea = "Three ways to clean a bike chain in under a minute"
            chosen = "a"
        }
        switch held {
        case .sending: sending = true
        case .error: problem = "Your desktop did not answer. Your idea is still here."
        case .lost: problem = Self.noVideo
        case .offline: problem = Self.noDesktop
        case .reading, .refs, .style, .refReading, .refReady, .refTraits:
            aspect = "9:16"
        case .changed:
            theirs = StudioDraftDTO(revision: 2, idea: "Three ways to clean a bike chain, with a brush and without")
        case .ready, .empty, .refEmpty, .refLong, .refTrouble: break
        }
        StudioLastSample.fill(refs, for: held)
        if held == .refs || held == .style { style = .reference(report: StudioLastSample.report, name: "ride-lab.mp4") }
        if held == .style { drawer = .style }
        if [.refEmpty, .refReading, .refReady, .refLong, .refTraits, .refTrouble].contains(held) {
            if held == .refTraits { openTraits = refs.items.first?.id }
            drawer = .references
        }
    }
}
