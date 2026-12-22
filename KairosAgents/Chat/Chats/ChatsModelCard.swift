import SwiftUI

/// The model card (David's reference, 2026-12-19): a glass card that grows up from the model pill.
/// - Top: the model's name (24 semibold); under it the model id and the connection; at the right, its usage ring.
/// - Accounts: a row of chips, one per connection the desktop offers (ModelOption), the current one filled.
/// - Models: a second row with that connection's models, the current one filled.
/// - Thinking: the level and a short line, with a slider of the model's own stops.
/// - Fast (a switch, when the model has it) and Approve ("Ask first" / "Full access", which still asks to confirm).
/// - Foot: Set as default: new chats on this phone start with it (ChatDefaultModel; the desktop keeps no default).
struct ChatModelCard: View {
    let chat: ModelChatState
    let usage: ChatUsageReading?
    let askFullAccess: () -> Void
    let say: (String) -> Void

    @State private var options: [ModelOption] = []
    @State private var account: String?
    @State private var versions: [String: [ModelVersion]] = [:]

    private var settings: ChatSettings { chat.settings }
    /// The model and version saved as the default while this card was open ("model|version").
    @State private var savedDefault: String?
    private var isDefault: Bool {
        if let savedDefault { return savedDefault == settings.modelID.map { $0 + "|" + (settings.versionID ?? "") } }
        return ChatDefaultModel.isDefault(settings)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        ModelLogoView(key: settings.logo, size: 22).foregroundStyle(Palette.ink)
                        Text(settings.versionName ?? settings.modelName)
                            .font(KFont.ui(24, .semibold, relativeTo: .title2))
                            .foregroundStyle(Palette.ink)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    Text([settings.versionID, settings.source].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(KFont.ui(13, relativeTo: .footnote))
                        .foregroundStyle(Palette.inkFaint)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
                ChatUsageRing(percent: usage?.ring)
            }

            if options.count > 1 {
                chips(options.map { ($0.id, $0.name, $0.logo) }, current: account ?? settings.modelID) { id in
                    account = id
                    Task { await loadVersions(id) }
                }
            }

            let shown = versions[account ?? settings.modelID ?? ""] ?? []
            if !shown.isEmpty {
                chips(shown.map { ($0.id, $0.name, nil) }, current: account == nil || account == settings.modelID ? settings.versionID : nil) { id in
                    guard let option = options.first(where: { $0.id == (account ?? settings.modelID) }),
                          let version = shown.first(where: { $0.id == id }) else { return }
                    Haptics.select()
                    chat.apply { ModelPickerList.pick(option, version, into: &$0) }
                    account = nil
                }
            }

            if !settings.efforts.isEmpty { thinking }

            HStack(spacing: 10) {
                if let fast = settings.fast {
                    Toggle(isOn: Binding(get: { fast }, set: { on in chat.apply { $0.fast = on } })) {
                        Text("Fast").font(KFont.ui(15.5, .medium)).foregroundStyle(Palette.ink)
                    }
                    .tint(ChatsAccent.fill)
                    .padding(.horizontal, 12)
                    .frame(height: 46)
                    .background(Palette.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                Button(action: cycleApproval) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Approve").font(KFont.ui(12, relativeTo: .caption)).foregroundStyle(Palette.inkFaint)
                        Text(settings.approval).font(KFont.ui(15.5, .medium)).foregroundStyle(Palette.ink)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .frame(height: 46)
                    .background(Palette.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle(scale: 0.97))
                .accessibilityHint("Changes whether the model asks before it acts")
            }

            Button {
                ChatDefaultModel.save(settings)
                savedDefault = settings.modelID.map { $0 + "|" + (settings.versionID ?? "") }
                Haptics.success()
                say("New chats on this \(Device.noun) start with \(settings.versionName ?? settings.modelName).")
            } label: {
                Text(isDefault ? "Your default" : "Set as default")
                    .font(KFont.ui(15.5, .medium))
                    .foregroundStyle(Palette.goldText)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .disabled(settings.modelID == nil || isDefault)
        }
        .padding(18)
        .task {
            guard options.isEmpty else { return }
            options = await chat.options()
            if let id = settings.modelID { await loadVersions(id) }
        }
    }

    private var thinking: some View {
        let stops = settings.efforts
        let index = settings.effort.flatMap { stops.firstIndex(of: $0) } ?? max(0, stops.count / 2 - (stops.count % 2 == 0 ? 1 : 0))
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Thinking").font(KFont.ui(15.5, .medium)).foregroundStyle(Palette.ink)
                Spacer()
                Text(ChatModelCard.thinkingLine(settings.effort ?? stops[index]))
                    .font(KFont.ui(13.5, relativeTo: .footnote)).foregroundStyle(Palette.inkDim)
            }
            if stops.count > 1 {
                Slider(value: Binding(get: { Double(index) }, set: { value in
                    let picked = stops[Int(value.rounded())]
                    guard picked != settings.effort else { return }
                    Haptics.select()
                    chat.apply { $0.effort = picked }
                }), in: 0...Double(stops.count - 1), step: 1)
                .tint(ChatsAccent.fill)
                .accessibilityValue(ChatSettings.effortWord(stops[index]))
                HStack {
                    ForEach(stops, id: \.self) { stop in
                        Text(ChatSettings.effortWord(stop))
                            .font(KFont.ui(11.5, relativeTo: .caption2))
                            .foregroundStyle(stop == stops[index] ? Palette.ink : Palette.inkFaint)
                        if stop != stops.last { Spacer(minLength: 0) }
                    }
                }
                .accessibilityHidden(true)
            }
        }
    }

    nonisolated static func thinkingLine(_ effort: String) -> String {
        let word = ChatSettings.effortWord(effort)
        switch effort.lowercased() {
        case "minimal", "low": return "\(word) · Quick answers"
        case "medium", "med": return "\(word) · Thinks it through"
        case "high": return "\(word) · Takes its time"
        case "xhigh", "max": return "\(word) · Thinks as long as it needs"
        default: return word
        }
    }

    private func chips(_ items: [(String, String, String?)], current: String?, pick: @escaping (String) -> Void) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(items, id: \.0) { item in
                    let id = item.0
                    let name = item.1
                    let on = id == current
                    Button { pick(id) } label: {
                        HStack(spacing: 6) {
                            ModelLogoView(key: item.2)
                            Text(name)
                        }
                            .font(KFont.ui(14, on ? .semibold : .medium, relativeTo: .footnote))
                            .foregroundStyle(on ? ChatsAccent.ink : Palette.ink)
                            .padding(.horizontal, 14)
                            .frame(height: 34)
                            .background(on ? AnyShapeStyle(ChatsAccent.fill) : AnyShapeStyle(Palette.ink.opacity(0.08)), in: Capsule())
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(PressStyle(scale: 0.95))
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private func loadVersions(_ id: String) async {
        guard versions[id] == nil else { return }
        versions[id] = await chat.versions(of: id)
    }

    private func cycleApproval() {
        let all = settings.approvals
        guard all.count > 1 else {
            say("Only an admin of the desktop can give a chat full access.")
            return
        }
        let index = all.firstIndex(of: settings.approval) ?? 0
        let next = all[(index + 1) % all.count]
        if next == "Full access" { askFullAccess() } else { chat.apply { $0.approval = next } }
    }
}
