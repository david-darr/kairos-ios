import SwiftUI

extension ChatRowModel {
    /// The connection these settings use, or nil when no model is chosen.
    nonisolated init?(_ settings: ChatSettings) {
        guard settings.modelID != nil else { return nil }
        self.init(name: settings.modelName, logo: settings.logo)
    }

    /// The model of a chat the desktop listed, from its connection. `fallback` is the default on this phone, for a chat
    /// with no model yet. nil for a connection the desktop no longer has.
    @MainActor static func of(endpointID: String?, choices: [ModelChoiceDTO], fallback: ChatSettings) -> ChatRowModel? {
        guard let endpointID, !endpointID.isEmpty else {
            guard choices.contains(where: { $0.id == fallback.modelID }) else { return nil }
            return ChatRowModel(fallback)
        }
        guard let choice = choices.first(where: { $0.id == endpointID }) else { return nil }
        var settings = ChatSettings()
        settings.modelID = endpointID
        settings.modelName = choice.name ?? "Model"
        settings.source = LiveBackend.sourceWord(kind: choice.kind, model: choice.model)
        settings.mark = choice.mark
        return ChatRowModel(settings)
    }
}

/// The model's logo in the round place at the front of a chat's row, or the star when there is none to show.
struct ChatRowMark: View {
    let model: ChatRowModel?
    var size: CGFloat = 46

    var body: some View {
        Group {
            if let logo = model?.logo {
                ModelLogoView(key: logo, size: size * 0.46).foregroundStyle(ModelLogo.tint(logo))
            } else {
                Image(systemName: "sparkle")
                    .font(.system(size: size * 0.39, weight: .medium))
                    .foregroundStyle(Palette.inkDim)
            }
        }
        .frame(width: size, height: size)
        .background(Palette.surfaceRaised, in: Circle())
        .overlay(Circle().strokeBorder(Palette.line, lineWidth: 1))
        .saysModel(model)
    }
}

extension View {
    /// The logo says nothing by itself: VoiceOver reads whose model it is, after the row's own words.
    func saysModel(_ model: ChatRowModel?) -> some View {
        accessibilityElement(children: .ignore)
            .accessibilityLabel(model.map { "Model: \($0.name)" } ?? "")
            .accessibilityHidden(model == nil)
            .accessibilitySortPriority(-1)
    }
}
