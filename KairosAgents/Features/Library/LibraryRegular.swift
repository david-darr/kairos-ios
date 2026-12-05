import SwiftUI

extension EnvironmentValues {
    /// Wide layout: Mail's list opens a message in the pane beside it instead of in a sheet.
    @Entry var mailPane: MailPane? = nil
    /// Wide layout: Calendar opens an event in the pane beside it instead of in a sheet.
    @Entry var calOpen: ((CalOccurrence) -> Void)? = nil
    /// The event open in that pane, so the calendar can mark it.
    @Entry var calSelectedID: String? = nil
}

/// What Mail's list needs to drive the pane beside it.
struct MailPane {
    var selectedID: String?
    var open: (MailItem) -> Void
}

/// Library in the wide layout. The same sections as the phone, under the same header and glass switch.
/// Mail and Calendar are a list with the chosen item beside it; Files, Notes and Tasks fill the column.
struct LibraryRegular: View {
    @Environment(AppRouter.self) private var router

    var body: some View {
        @Bindable var router = router
        Group {
            switch router.librarySection {
            case .mail: LibraryMailSplit()
            case .calendar: LibraryCalendarSplit()
            case .files: single { LibraryFilesSection() }
            case .notes: single { LibraryNotesSection() }
            case .tasks: single { LibraryTasksSection() }
            }
        }
        .id(router.librarySection)
        .transition(.opacity)
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                TabHeader(title: "Library") {
                    GlassIconButton(symbol: "magnifyingglass", label: "Search") { router.sheet = .search }
                }
                GlassSwitch(items: LibrarySection.allCases, selection: $router.librarySection) { $0.rawValue }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }
        }
        .kScreen(glowAt: UnitPoint(x: 0.5, y: -0.08))
        .animation(Motion.gentle, value: router.librarySection)
    }

    private func single<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView {
            content()
                .frame(maxWidth: 1040, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.top, 6)
                .padding(.bottom, 40)
        }
        .scrollIndicators(.hidden)
    }
}

/// The empty side of a split: Kip and one plain sentence.
private struct PaneHint: View {
    let text: String

    var body: some View {
        VStack(spacing: 12) {
            Mascot(size: 64)
            Text(text)
                .font(KFont.ui(15.5, relativeTo: .subheadline))
                .foregroundStyle(Palette.inkDim)
                .multilineTextAlignment(.center)
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Mail

/// Mail as list and detail: the triage list on the left, the chosen message on the right.
private struct LibraryMailSplit: View {
    @Environment(AppRouter.self) private var router
    @Environment(ChromeState.self) private var chrome
    @State private var store = MailStore.shared
    @State private var selectedID: String?
    @State private var drafting: MailItem?

    private var selected: MailItem? { store.items.first { $0.id == selectedID } }

    var body: some View {
        HStack(spacing: 0) {
            ScrollView {
                LibraryMailSection()
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
            .environment(\.mailPane, MailPane(selectedID: selectedID, open: { selectedID = $0.id }))
            .frame(width: 400)

            Palette.line.frame(width: 1)

            Group {
                if let item = selected {
                    MailMessageSheet(
                        item: item, store: store,
                        onDraft: { drafting = item },
                        onHandled: {
                            Haptics.success()
                            withAnimation(Motion.snappy) { store.markHandled(item.id) }
                            chrome.say("Marked as handled")
                        }
                    )
                    .frame(maxWidth: 660)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .id(item.id)
                } else {
                    PaneHint(text: store.items.isEmpty ? "Nothing needs you in Mail right now." : "Pick a message to read it here.")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .onAppear(perform: pickFirst)
        .onChange(of: store.items) { pickFirst() }
        .sheet(item: $drafting) { item in
            MailDraftSheet(item: item, store: store,
                           onSent: { chrome.say($0) },
                           onSaved: { chrome.say("Draft saved. It waits for you here.") })
                .environment(router)
                .environment(chrome)
        }
    }

    /// The pane is never left on a message that is gone: the first that needs a reply shows instead.
    private func pickFirst() {
        if selected == nil { selectedID = (store.needsReply.first ?? store.items.first)?.id }
    }
}

// MARK: - Calendar

/// Calendar with the chosen event beside it, where the phone shows a sheet.
private struct LibraryCalendarSplit: View {
    @Environment(AppRouter.self) private var router
    @Environment(ChromeState.self) private var chrome
    @State private var store = CalStore.shared
    @State private var selected: CalOccurrence?
    @State private var sheet: CalSheet?

    var body: some View {
        HStack(spacing: 0) {
            ScrollView {
                LibraryCalendarSection()
                    .padding(.horizontal, 20)
                    .padding(.top, 6)
                    .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
            .environment(\.calOpen, { item in
                Haptics.tap()
                selected = item
            })
            .environment(\.calSelectedID, selected?.id)
            .frame(maxWidth: .infinity)

            Palette.line.frame(width: 1)

            Group {
                if let item = selected {
                    CalDetailSheet(
                        store: store, item: item,
                        onEdit: { sheet = .edit(item, .this) },
                        onDelete: { sheet = .delete(item) },
                        onComplete: {
                            selected = nil
                            complete(item)
                        },
                        onOpenSource: {
                            if item.event.source == .notes {
                                router.open(.notes)
                            } else {
                                router.push(.page(item.event.tabName ?? "Tab"), on: .library)
                            }
                        }
                    )
                    .id(item.id)
                } else {
                    PaneHint(text: "Pick an event to see it here.")
                }
            }
            .frame(width: 380)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .onAppear {
            // The build's picture opens on an event, the way a person would have one open.
            if router.debugScreen == "ipad-calendar", selected == nil {
                store.followConnection()
                selected = store.nextOccurrence(titled: "Bike shop stock check") ?? store.items(on: store.today).first
            }
        }
        .onChange(of: sheet == nil) {
            // Back from Edit or Delete: show the event as it is now, or nothing if it is gone or moved.
            guard sheet == nil, let item = selected else { return }
            selected = store.items(on: item.start).first { $0.id == item.id }
        }
        .sheet(item: $sheet) { current in
            Group {
                switch current {
                case .edit(let item, let scope):
                    CalEventEditor(store: store, editing: item, scope: scope,
                                   onSaved: { chrome.say($0) },
                                   onDelete: { sheet = .delete($0) })
                case .delete(let item):
                    CalDeleteSheet(store: store, item: item) { chrome.say($0) }
                default:
                    EmptyView()
                }
            }
            .environment(router)
            .environment(chrome)
        }
    }

    private func complete(_ item: CalOccurrence) {
        guard store.isSample else {
            store.completeLive(item) { chrome.say($0) }
            return
        }
        withAnimation(Motion.snappy) { store.complete(item.event.id) }
        chrome.say("Done. It is in the Archive now.")
    }
}
