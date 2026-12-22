import SwiftUI

// The video page's sync line, the status label under each finished render, and the drawer before a model switch
// (Last screens sections 4 to 6). Each shows only when the desktop has it: studio_sync, studio_delivery_status,
// studio_switch.

/// GET /api/videos/{id}/renders/{file}/delivery: the one label a person reads first, and why.
nonisolated struct StudioDeliveryDTO: Decodable, Sendable, Equatable {
    var statusLabel: String?
    var statusReasons: [String]?
}

/// GET /api/videos/{id}/agent/switch: what a switch sends and never sends, in the desktop's words.
nonisolated struct StudioSwitchDTO: Decodable, Sendable, Equatable {
    nonisolated struct Resume: Decodable, Sendable, Equatable { var dropped: [String]? }
    var sends: [String]
    var neverSends: [String]
    var resume: Resume?
}

extension APIClient {
    func studioDelivery(video: String, file: String) async throws -> StudioDeliveryDTO {
        try await get("/api/videos/\(try MakeVideoWire.pathID(video))/renders/\(try MakeVideoWire.pathPart(file))/delivery")
    }

    func studioSwitch(video: String, endpointID: String?) async throws -> StudioSwitchDTO {
        try await get("/api/videos/\(try MakeVideoWire.pathID(video))/agent/switch", query: ["endpoint_id": endpointID])
    }
}

/// What one open video knows about Studio's newer parts.
@Observable final class StudioVideo {
    var parts = StudioPartsDTO()
    var sync: StudioSyncDTO?
    /// The desktop did not answer the last sync read.
    var offline = false
    /// By render file name. A file with no report has no label.
    var labels: [String: StudioDeliveryDTO] = [:]
    var connections: [StudioConnectionDTO] = []
    @ObservationIgnored private var asked = false

    var host: String {
        let name = sync?.host?.name ?? ""
        return name.isEmpty ? "Your desktop" : name
    }
    var labelsOn: Bool { parts.studioDeliveryStatus == true }
    var rendering: Bool { sync?.rendering?.isEmpty == false }
    var newerLayout: Bool { parts.studioSync == true || labelsOn }

    func refresh(video: String, files: [String]) async {
        guard !Connection.shared.usesSampleData, let client = Connection.shared.client else { return }
        if !asked {
            parts = await client.studioParts()
            asked = parts != StudioPartsDTO()
            if parts.studioSwitch == true { connections = (try? await client.studioCapabilities()) ?? [] }
        }
        if parts.studioSync == true {
            do {
                sync = try await client.studioSync(video: video)
                offline = false
            } catch let error as APIError where error.isOffline {
                offline = true
            } catch {
                // Refused or unreadable: the line is left out rather than guessed.
                sync = nil
                offline = false
            }
        }
        if labelsOn, !offline {
            for file in files where labels[file] == nil {
                do {
                    labels[file] = try await client.studioDelivery(video: video, file: file)
                } catch APIError.server(404, _) {
                    labels[file] = StudioDeliveryDTO()
                } catch {}
            }
        }
    }

    /// Read a file's report again (it was rendered or checked since).
    func forgetLabels() { labels = [:] }

    static func ago(_ time: Double, now: Date = Date()) -> String {
        let seconds = max(0, now.timeIntervalSince1970 - time)
        if seconds < 60 { return "just now" }
        if seconds < 3600 { return "\(Int(seconds / 60)) min ago" }
        if seconds < 86400 { return "\(Int(seconds / 3600)) h ago" }
        let days = Int(seconds / 86400)
        return days == 1 ? "yesterday" : "\(days) days ago"
    }
}

/// The line between the header and the picture: newest, rendering, behind, or no answer.
struct StudioSyncLine: View {
    let studio: StudioVideo
    /// The version on screen.
    let shown: Int
    /// There are changes made here that are not saved.
    let unsaved: Bool
    let seeJobs: () -> Void
    let retry: () -> Void
    let get: () -> Void

    var body: some View {
        if studio.parts.studioSync == true, studio.offline || studio.sync != nil {
            VStack(spacing: 8) {
                if studio.offline {
                    line(Image(systemName: "wifi.slash").foregroundStyle(Palette.inkDim), "\(studio.host) is not answering",
                         action: ("Try again", retry))
                } else if let sync = studio.sync {
                    let behind = sync.version > shown
                    if studio.rendering {
                        line(ProgressView().controlSize(.small).tint(Palette.gold), "Rendering on \(studio.host)",
                             action: studio.parts.studioJobs == true ? ("See jobs", seeJobs) : nil)
                    } else if !behind {
                        let when = sync.updated.map { " · \(StudioVideo.ago($0))" } ?? ""
                        line(Image(systemName: "checkmark").foregroundStyle(Palette.success), "Updated on \(studio.host)\(when)", action: nil)
                    }
                    if behind { card(sync.version) }
                }
            }
        }
    }

    private func line(_ mark: some View, _ text: String, action: (String, () -> Void)?) -> some View {
        HStack(spacing: 9) {
            mark.font(.system(size: 13, weight: .semibold))
            Text(text).font(KFont.ui(14.5, relativeTo: .subheadline)).foregroundStyle(Palette.inkDim)
            Spacer(minLength: 6)
            if let action {
                Button {
                    Haptics.tap()
                    action.1()
                } label: {
                    Text(action.0).font(KFont.ui(14.5, relativeTo: .subheadline)).foregroundStyle(Palette.goldText)
                        .frame(minHeight: 32).contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
            }
        }
        .padding(.horizontal, 4)
        .frame(minHeight: 32)
    }

    private func card(_ newest: Int) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("\(studio.host) has cut \(newest)").font(KFont.ui(15.5, .semibold)).foregroundStyle(Palette.ink)
                Text(unsaved ? "Your unsaved changes stay on top." : "You are looking at cut \(shown).")
                    .font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.inkDim)
            }
            Spacer(minLength: 6)
            PillButton(title: "Get cut \(newest)", look: .filled, action: get)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .kCard(radius: 22)
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Palette.gold.opacity(0.7), lineWidth: 1))
    }
}

/// The four labels, their marks, and what their drawer says.
nonisolated enum StudioLabel: String {
    case preview = "Ready to preview"
    case checked = "Master checked"
    case incomplete = "Review incomplete"
    case blocked = "Posting blocked"

    var symbol: String? {
        switch self {
        case .preview: nil
        case .checked: "checkmark"
        case .incomplete: "exclamationmark.circle"
        case .blocked: "lock"
        }
    }

    var words: String {
        switch self {
        case .preview: "This draft passed its checks. Render a master before you post."
        case .checked: "Every check on this file passed."
        case .incomplete: "You can watch it, but not everything was checked."
        case .blocked: "Kairos will not post this file until these are fixed."
        }
    }
}

extension StudioLabel {
    var color: Color {
        switch self {
        case .preview: Palette.inkDim
        case .checked: Palette.success
        case .incomplete: Palette.goldText
        case .blocked: Palette.danger
        }
    }
}

struct StudioLabelMark: View {
    let label: StudioLabel
    let open: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            open()
        } label: {
            HStack(spacing: 6) {
                if let symbol = label.symbol { Image(systemName: symbol).font(.system(size: 12, weight: .semibold)) }
                Text(label.rawValue).font(KFont.ui(13.5, .medium, relativeTo: .footnote))
            }
            .foregroundStyle(label.color)
            .frame(minHeight: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("\(label.rawValue), see why")
    }
}

/// A label's drawer: what it means, the desktop's reasons, and what can be done.
struct StudioLabelSheet: View {
    let label: StudioLabel
    /// "Workprint 16:9 · cut 4"
    let file: String
    let reasons: [String]
    let watch: () -> Void
    var renderMaster: () -> Void = {}
    var renderAgain: () -> Void = {}
    var askToFix: () -> Void = {}
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        StudioDrawer(title: label.rawValue, detail: file) {
            Text(label.words).font(KFont.ui(15.5)).foregroundStyle(Palette.ink)
                .padding(.horizontal, 4)
                .fixedSize(horizontal: false, vertical: true)
            if label == .checked {
                Text("The sound was measured, not listened to.")
                    .font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.inkDim)
                    .padding(.horizontal, 4)
            }
            if !reasons.isEmpty, label == .incomplete || label == .blocked {
                VStack(spacing: 0) {
                    ForEach(Array(reasons.prefix(6).enumerated()), id: \.offset) { index, reason in
                        if index > 0 { Palette.line.frame(height: 1) }
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Image(systemName: "exclamationmark.circle").font(.system(size: 14))
                                .foregroundStyle(label == .blocked ? Palette.danger : Palette.goldText)
                            Text(reason).font(KFont.ui(15, relativeTo: .subheadline)).foregroundStyle(Palette.ink)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(14)
                    }
                }
                .kCard(radius: 22)
            }
        } footer: {
            HStack(spacing: 8) {
                PillButton(title: "Watch", symbol: "play", wide: true) { then(watch) }
                switch label {
                case .preview: PillButton(title: "Render master", look: .main, wide: true) { then(renderMaster) }
                case .checked: EmptyView()
                case .incomplete: PillButton(title: "Render again", look: .main, wide: true) { then(renderAgain) }
                case .blocked: PillButton(title: "Ask Kairos to fix it", look: .main, wide: true) { then(askToFix) }
                }
            }
        }
    }

    private func then(_ action: @escaping () -> Void) {
        dismiss()
        action()
    }
}

/// "Switch to …?": what the new model gets and never gets, before anything changes.
struct StudioSwitchSheet: View {
    let video: String
    let endpointID: String?
    let newName: String
    let oldName: String
    let switchIt: () -> Void
    var pickAnother: () -> Void = {}
    /// The screenshots: a held answer, or gone, or nothing yet.
    var held: Held?
    enum Held { case answer(StudioSwitchDTO), loading, gone }
    @Environment(\.dismiss) private var dismiss
    @State private var answer: StudioSwitchDTO?
    @State private var gone = false
    @State private var problem: String?

    var body: some View {
        StudioDrawer(title: "Switch to \(newName)?", detail: answer == nil ? nil : "For this video, from its next message") {
            if gone {
                alert("This connection is gone", "It was removed on your desktop. Pick another model, or keep \(oldName).")
            } else if let problem {
                alert("Your desktop could not say what it gets", problem)
            } else if let answer {
                list("It gets", answer.sends, "checkmark", Palette.success)
                list("It never gets", answer.neverSends, "xmark", Palette.inkDim)
                ForEach(answer.resume?.dropped ?? [], id: \.self) { name in
                    Text("The \(name) stays with the other model.")
                        .font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.inkDim)
                        .padding(.horizontal, 4)
                }
            } else {
                VStack(spacing: 14) {
                    ProgressView().tint(Palette.gold)
                    Text("Asking your desktop what it gets").font(KFont.ui(15, relativeTo: .subheadline)).foregroundStyle(Palette.inkDim)
                }
                .frame(maxWidth: .infinity, minHeight: 180)
            }
        } footer: {
            HStack(spacing: 8) {
                PillButton(title: "Keep \(oldName)", wide: true) { dismiss() }
                if gone {
                    PillButton(title: "Pick another", look: .main, wide: true) {
                        dismiss()
                        pickAnother()
                    }
                } else if problem == nil {
                    PillButton(title: "Switch", look: answer == nil ? .plain : .main, wide: true) {
                        switchIt()
                        dismiss()
                    }
                    .disabled(answer == nil)
                    .opacity(answer == nil ? 0.55 : 1)
                }
            }
        }
        .task { await load() }
    }

    private func load() async {
        if let held {
            if case .answer(let value) = held { answer = value }
            if case .gone = held { gone = true }
            return
        }
        guard let client = Connection.shared.client else {
            problem = "Connect to your desktop first."
            return
        }
        do {
            answer = try await client.studioSwitch(video: video, endpointID: endpointID)
        } catch APIError.server(404, _) {
            gone = true
        } catch {
            problem = APIError.plain(error)
        }
    }

    private func alert(_ title: String, _ words: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "exclamationmark.circle").font(.system(size: 14)).foregroundStyle(Palette.danger)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(KFont.ui(15, .semibold)).foregroundStyle(Palette.ink)
                Text(words).font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.inkDim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .kCard(radius: 22)
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Palette.danger, lineWidth: 1))
    }

    @ViewBuilder private func list(_ title: String, _ lines: [String], _ symbol: String, _ color: Color) -> some View {
        StudioHeading(text: title)
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, text in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(color)
                    Text(text).font(KFont.ui(15, relativeTo: .subheadline)).foregroundStyle(Palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .kCard(radius: 22)
    }
}

/// The model row of "Ask Kairos": picking another shows what it gets first.
struct StudioAskModelRow: View {
    let video: String
    let live: MakeVideoLive
    @State private var picking: Pick?

    private struct Pick: Identifiable {
        var endpoint: String?
        var name: String
        var id: String { endpoint ?? "" }
    }

    private var studio: StudioVideo { live.studio }
    private func name(_ endpoint: String?) -> String {
        guard let endpoint, let found = studio.connections.first(where: { $0.id == endpoint }) else { return "your default model" }
        return found.model ?? found.name ?? "Model"
    }

    var body: some View {
        if studio.parts.studioSwitch == true, !studio.connections.isEmpty {
            Menu {
                Toggle("Your default model", isOn: Binding(get: { live.askEndpoint == nil }, set: { _ in choose(nil) }))
                ForEach(studio.connections.filter(\.canPlan)) { item in
                    Toggle(isOn: Binding(get: { live.askEndpoint == item.id }, set: { _ in choose(item.id) })) {
                        Text(item.name ?? item.model ?? "Model")
                        if item.name != nil, let model = item.model { Text(model) }
                    }
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "cpu").font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.goldText)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Model").font(KFont.ui(16, .medium)).foregroundStyle(Palette.ink)
                        Text(name(live.askEndpoint).prefix(1).uppercased() + name(live.askEndpoint).dropFirst())
                            .font(KFont.ui(13.5, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Text("Change").font(KFont.ui(14.5, relativeTo: .subheadline)).foregroundStyle(Palette.goldText)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 60)
                .kCard(radius: 22)
            }
            .sheet(item: $picking) { pick in
                StudioSwitchSheet(video: video, endpointID: pick.endpoint, newName: pick.name, oldName: name(live.askEndpoint),
                                  switchIt: { live.askEndpoint = pick.endpoint })
            }
        }
    }

    private func choose(_ endpoint: String?) {
        guard endpoint != live.askEndpoint else { return }
        picking = Pick(endpoint: endpoint, name: name(endpoint))
    }
}
