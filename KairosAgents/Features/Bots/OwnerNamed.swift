import SwiftUI

// "Named for its team" (F292): the programs and tools the owner named when they asked for the team. The phone shows
// them and can turn one off; only the computer turns one on. Hidden unless the desktop says `team_owner_named`.

nonisolated struct OwnerNamedDTO: Decodable, Sendable {
    nonisolated struct Item: Decodable, Sendable, Identifiable, Equatable {
        let id: String
        let title: String
        let detail: String?
        let on: Bool
        let note: String?

        /// The part, then the desktop's sentence about what stops it, when there is one.
        var line: String { [detail, note].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " \u{00B7} ") }
    }
    let items: [Item]
}

struct OwnerNamedSection: View {
    let botID: String
    @State private var items: [OwnerNamedDTO.Item] = []
    @State private var busy: String?
    @State private var said: String?
    @Environment(\.dynamicTypeSize) private var textSize

    private var path: String { "/api/agents/\(ChatsWire.part(botID))/owner-named" }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if DeskFeatures.shared.has(.ownerNamed), !items.isEmpty {
                BotsSection(title: "Named for its team") {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { RowLine(inset: 16) }
                        row(item)
                    }
                }
                Text("At Full, also after reading the web").font(KFont.ui(13, relativeTo: .footnote))
                    .foregroundStyle(Palette.inkFaint).padding(.horizontal, 6)
                if items.contains(where: { !$0.on }) {
                    HintLine(text: "Turned on only in Kairos on the computer it runs on.", symbol: "desktopcomputer").padding(.horizontal, 4)
                }
                if let said {
                    HintLine(text: said, symbol: "info.circle").padding(.horizontal, 4)
                }
            }
        }
        .task(id: DeskFeatures.shared.has(.ownerNamed) ? BotsKnowledgeLive.connectionKey : "") { await load() }
    }

    private func row(_ item: OwnerNamedDTO.Item) -> some View {
        // At the large text sizes the word and the button go under the name, which keeps the whole width.
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).font(KFont.ui(16)).foregroundStyle(Palette.ink)
                if !item.line.isEmpty {
                    Text(item.line).font(KFont.ui(13, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !textSize.isAccessibilitySize { Spacer(minLength: 8) }
            Text(item.on ? "Allowed" : "Off").font(KFont.ui(15)).foregroundStyle(Palette.inkDim)
            if item.on {
                Button("Turn off") { Task { await turnOff(item) } }
                    .font(KFont.ui(14.5, .semibold, relativeTo: .subheadline))
                    .foregroundStyle(Palette.ink)
                    .fixedSize()
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(Palette.ink.opacity(0.1), in: Capsule())
                    .buttonStyle(PressStyle(scale: 0.98))
                    .disabled(busy != nil)
                    .accessibilityLabel("Turn off \(item.title)")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
    }

    private func load() async {
        guard DeskFeatures.shared.has(.ownerNamed) else { return }
        do {
            let read: OwnerNamedDTO = try await ChatsWire.ask("GET", path)
            items = read.items
        } catch {
            // Off or gone (404): no group. Anything else keeps what is shown.
            if case APIError.server(let status, _) = error, status == 404 { items = [] }
        }
    }

    private func turnOff(_ item: OwnerNamedDTO.Item) async {
        busy = item.id
        said = nil
        do {
            let after: OwnerNamedDTO = try await ChatsWire.ask("PUT", "\(path)/\(ChatsWire.part(item.id))", json: ["on": false])
            items = after.items
        } catch {
            said = ChatsWire.refusal(error) ?? "Your desktop did not answer."
            await load()
        }
        busy = nil
    }
}
