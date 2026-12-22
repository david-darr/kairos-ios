import SwiftUI

/// Pictures of every Know-how state: `-kDebugView you.knowhow-<state>`.
enum KnowHowDebug {
    static func view(_ name: String) -> AnyView? {
        #if DEBUG
        guard name.hasPrefix("knowhow") else { return nil }
        var mode = SampleKnowHow.Mode.normal
        var open: KnowHowOpen?
        var filter = KnowHowFilter.all
        var query = ""
        switch name {
        case "knowhow": break
        case "knowhow-card": open = .card("k-news")
        case "knowhow-waiting": open = .card("k-room")
        case "knowhow-private": open = .card("k-stock")
        case "knowhow-failed": open = .card("k-prices")
        case "knowhow-corrected": open = .card("k-receipts")
        case "knowhow-retired": filter = .retired
        case "knowhow-retired-card": filter = .retired; open = .card("k-old")
        case "knowhow-search": query = "the"
        case "knowhow-none": query = "giraffe"
        case "knowhow-edit": open = .edit("k-news")
        case "knowhow-conflict": mode = .conflict; open = .conflict("k-news")
        case "knowhow-write": open = .write
        case "knowhow-forget": open = .forget("k-news")
        case "knowhow-forget-all": open = .forgetAll
        case "knowhow-more": open = .more
        case "knowhow-off": mode = .off
        case "knowhow-empty": mode = .empty
        case "knowhow-load-failed": mode = .failed
        case "knowhow-no-helper": mode = .noHelper
        case "knowhow-checks": return AnyView(KnowHowChecksPage())
        case "knowhow-settings": return AnyView(KnowHowSettingsPicture())
        default: return nil
        }
        return AnyView(KnowHowPicture(mode: mode, open: open, filter: filter, query: query))
        #else
        return nil
        #endif
    }
}

#if DEBUG
private struct KnowHowPicture: View {
    let mode: SampleKnowHow.Mode
    let open: KnowHowOpen?
    let filter: KnowHowFilter
    let query: String
    @State private var ready = false

    var body: some View {
        ZStack {
            if ready { KnowHowScreen(open: open) }
        }
        .onAppear {
            KnowHowStore.shared.use(SampleKnowHow(mode))
            KnowHowStore.shared.filter = filter
            KnowHowStore.shared.query = query
            ready = true
        }
    }
}

/// The Settings list with the row and its gold count.
private struct KnowHowSettingsPicture: View {
    var body: some View {
        YouHome(startQuery: "learned")
            .onAppear { KnowHowStore.shared.use(SampleKnowHow()) }
    }
}
#endif
