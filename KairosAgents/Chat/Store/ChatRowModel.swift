import SwiftUI

/// The model a chat's row names in the chat lists: the same name and logo as the chat's own prompt bar.
nonisolated struct ChatRowModel: Hashable, Sendable {
    var name: String
    var logo: String?

    /// The model settings hold, or nil when none is chosen.
    init?(_ settings: ChatSettings) {
        guard settings.modelID != nil else { return nil }
        name = settings.versionName ?? settings.modelName
        logo = settings.logo
    }

    /// The model of a chat the desktop listed. `version` is the exact model chosen in the chat: nil or empty when none is,
    /// or when the desktop has not said, and then the connection's own name shows, never a guessed version.
    /// `fallback` is the default on this phone, for a chat with no model yet.
    @MainActor static func of(endpointID: String?, version: String?, choices: [ModelChoiceDTO], catalogs: [String: [ModelCatalogEntryDTO]],
                   fallback: ChatSettings) -> ChatRowModel? {
        guard let endpointID, !endpointID.isEmpty else {
            guard choices.contains(where: { $0.id == fallback.modelID }) else { return nil }
            return ChatRowModel(fallback)
        }
        // A connection that was removed: nothing to name.
        guard let choice = choices.first(where: { $0.id == endpointID }) else { return nil }
        var settings = ChatSettings()
        settings.modelID = endpointID
        settings.modelName = choice.name ?? "Model"
        settings.source = LiveBackend.sourceWord(kind: choice.kind, model: choice.model)
        settings.mark = choice.mark
        // Until the connection's list of models is read, its raw id is not shown.
        if let version, !version.isEmpty, let catalog = catalogs[endpointID] {
            settings.versionID = version
            settings.versionName = catalog.first { $0.id == version }?.displayName ?? version
        }
        return ChatRowModel(settings)
    }
}

/// Text the desktop may leave out: `missing` (an older desktop) is not the same as null.
nonisolated enum SentText: Decodable, Hashable, Sendable {
    case missing
    case sent(String?)

    init(from decoder: Decoder) throws {
        let box = try decoder.singleValueContainer()
        self = .sent(box.decodeNil() ? nil : try box.decode(String.self))
    }
}

extension KeyedDecodingContainer {
    nonisolated func decode(_ type: SentText.Type, forKey key: Key) throws -> SentText {
        contains(key) ? .sent(try decodeIfPresent(String.self, forKey: key)) : .missing
    }
}

// MARK: - In a row

/// The model's logo in the round place at the front of a chat's row, or the star when there is none to show.
struct ChatRowMark: View {
    let model: ChatRowModel?

    var body: some View {
        Group {
            if let logo = model?.logo {
                ModelLogoView(key: logo, size: 21).foregroundStyle(ModelLogo.tint(logo))
            } else {
                Image(systemName: "sparkle")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(Palette.inkDim)
                    .accessibilityHidden(true)
            }
        }
        .frame(width: 46, height: 46)
        .background(Palette.surfaceRaised, in: Circle())
        .overlay(Circle().strokeBorder(Palette.line, lineWidth: 1))
    }
}

/// The model's name in a chat's row. A long one is cut short, so the title keeps its place.
struct ChatRowModelName: View {
    let model: ChatRowModel
    var logo = false
    var widest: CGFloat = 112

    var body: some View {
        UpTo(width: widest) {
            HStack(spacing: 4) {
                if logo { ModelLogoView(key: model.logo, size: 11).foregroundStyle(ModelLogo.tint(model.logo)) }
                Text(model.name).lineLimit(1)
            }
        }
        .foregroundStyle(Palette.inkFaint)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Model: \(model.name)")
    }
}

/// As wide as what is in it, up to `width`.
private struct UpTo: Layout {
    let width: CGFloat

    private func offer(_ view: LayoutSubview) -> ProposedViewSize {
        ProposedViewSize(width: min(view.sizeThatFits(.unspecified).width, width), height: nil)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first.map { $0.sizeThatFits(offer($0)) } ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first.map { $0.place(at: bounds.origin, proposal: offer($0)) }
    }

    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGFloat? {
        subviews.first.map { bounds.minY + $0.dimensions(in: offer($0))[guide] }
    }
}
