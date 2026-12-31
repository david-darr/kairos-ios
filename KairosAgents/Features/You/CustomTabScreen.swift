import SwiftUI

struct CustomTabScreen: View {
    let slug: String
    var fixture: TabWebFixture?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.inkLook) private var inkLook
    @Environment(AppRouter.self) private var router

    @State private var state = TabPageState.loading
    @State private var notice: String?
    @State private var reloads = 0
    @State private var render: Render?
    @State private var rememberedLabel: PhoneTabLabel?
    @State private var details = false
    @State private var askOff = false
    @State private var turningOff = false

    private let connection = Connection.shared
    private let tabs = TabsStore.shared

    private struct LoadID: Hashable {
        let client: ObjectIdentifier?
        let account: String?
        let state: Connection.State
        let look: String
        let reloads: Int
    }

    private struct Render {
        let id: LoadID
        let entry: PhoneTab?
        let client: APIClient?
    }

    private var loadID: LoadID {
        LoadID(client: connection.client.map { ObjectIdentifier($0) }, account: TabsStore.account,
               state: connection.state, look: TabWebPolicy.look(dark: scheme == .dark, ink: inkLook && DeskFeatures.shared.has(.ink)), reloads: reloads)
    }

    private var label: PhoneTabLabel {
        fixture?.entry.label ?? tabs.labels.first { $0.slug == slug } ?? rememberedLabel
            ?? (router.pinnedTab?.slug == slug ? router.pinnedTab : nil)
            ?? PhoneTabLabel(slug: slug, name: "Tab", iconSVG: nil)
    }

    private var canTurnOff: Bool {
        state == .ready && (fixture != nil || (YouAccessLive.isAdmin && render?.entry != nil))
    }

    var body: some View {
        let id = loadID
        ZStack {
            if let render, render.id == id, state == .loading || state == .ready {
                CustomTabWebView(policy: TabWebPolicy(slug: slug, routes: render.entry?.routes ?? []),
                                 look: id.look, client: render.client, fixture: fixture) { next in
                    if id == loadID { state = next }
                } onNotice: { words in
                    if id == loadID { notice = words }
                }
                .id(id)
                .opacity(state == .ready ? 1 : 0)
                .accessibilityHidden(state != .ready)
                .ignoresSafeArea(edges: .bottom)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .top, spacing: 0) { header }
        .overlay {
            if state != .ready {
                VStack(spacing: 12) {
                    if state == .loading { ProgressView().tint(Palette.gold) }
                    Text(state.line)
                        .font(KFont.ui(16))
                        .foregroundStyle(Palette.inkDim)
                        .multilineTextAlignment(.center)
                    if state != .loading && state != .off {
                        YouPillButton(title: "Reload", prominent: true, action: reload)
                    }
                }
                .padding(.horizontal, 28)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let notice, state == .ready {
                HStack(spacing: 8) {
                    Text(notice).font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.ink)
                    Spacer(minLength: 0)
                    Button("Dismiss", systemImage: "xmark") { self.notice = nil }
                        .labelStyle(.iconOnly)
                        .foregroundStyle(Palette.inkDim)
                        .frame(width: 44, height: 44)
                }
                .padding(.leading, 14)
                .padding(.trailing, 4)
                .kCard(radius: 16, raised: true)
                .padding(.horizontal, 16)
            }
        }
        .kScreen()
        .task(id: id) { await open(id) }
        .sheet(isPresented: $details) {
            SettingsPage("Tab details") {
                SettingsGroup("Your tab") {
                    HStack(spacing: 12) {
                        PhoneTabIcon(tab: label)
                        RowLabel(title: label.name, detail: (render?.entry).map { $0.kind == "prebuilt" ? "Prebuilt tab" : "Custom tab" })
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
            }
            .environment(\.youShowsLive, true)
        }
        .confirmationDialog("Turn off \(label.name)?", isPresented: $askOff, titleVisibility: .visible) {
            Button("Turn off", role: .destructive) { Task { await turnOff() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Turn it on again on your desktop.")
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            GlassIconButton(symbol: "chevron.left", label: "Back") { dismiss() }
            PhoneTabIcon(tab: label)
            Text(label.name)
                .font(KFont.ui(20, .semibold, relativeTo: .title3))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
            Spacer()
            Menu {
                Button("Reload", systemImage: "arrow.clockwise", action: reload)
                Button("Tab details", systemImage: "info.circle") { details = true }
                if canTurnOff {
                    Button("Turn off", systemImage: "power", role: .destructive) { askOff = true }
                        .disabled(turningOff)
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .frame(width: 44, height: 44)
                    .kGlass(Circle(), interactive: true)
            }
            .accessibilityLabel("Tab actions")
        }
        .kClearOfWindowControls()
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 8)
        .background { HeaderFade() }
    }

    private func reload() {
        state = .loading
        reloads += 1
    }

    private func open(_ id: LoadID) async {
        notice = nil
        render = nil
        state = .loading
        if let fixture {
            if let fixed = fixture.initialState {
                state = fixed
            } else {
                render = Render(id: id, entry: fixture.entry, client: nil)
            }
            return
        }

        if let found = tabs.labels.first(where: { $0.slug == slug }) { rememberedLabel = found }
        switch id.state {
        case .sample: state = .unavailable
        case .connecting: break
        case .offline: state = .offline
        case .signedOut: state = .desktop(APIError.unauthorized.plain)
        case .connected:
            guard let client = connection.client else { state = .offline; return }
            await tabs.refresh()
            guard !Task.isCancelled, id == loadID else { return }
            let entry = tabs.entry(slug)
            if let entry { rememberedLabel = entry.label }
            if tabs.offline {
                state = .offline
            } else {
                render = Render(id: id, entry: entry, client: client)
            }
        }
    }

    private func turnOff() async {
        guard !turningOff else { return }
        if fixture != nil { state = .off; return }
        guard let client = render?.client, client === connection.client, let current = render?.entry else { return }
        turningOff = true
        defer { turningOff = false }
        do {
            try await client.turnOffPhoneTab(current)
            guard client === connection.client else { return }
            state = .off
            await tabs.refreshAfterTurningOff(slug)
        } catch {
            guard client === connection.client else { return }
            let api = error as? APIError ?? (error as? URLError).map(APIError.from)
            notice = api?.plain ?? "\(current.name) was not turned off."
            if let api { connection.note(api) }
        }
    }
}
