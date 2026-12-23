import SwiftUI

/// Debug views for the Make area, so the build can take a picture of any screen in it.
/// Launch with `-kDebugView make.<name>` (see docs/DEV-GUIDE.md).
enum MakeDebug {
    static func view(_ name: String) -> AnyView? {
        switch name {
        case "root": return AnyView(MakeView())
        case "typed": return AnyView(MakeView(debugState: "typed"))
        case "model": return AnyView(MakeView(debugState: "model"))
        case "making": return AnyView(MakeView(debugState: "making"))
        case "result": return AnyView(MakeView(debugState: "result"))
        case "videos": return host(MadeListScreen(kind: .video))
        case "documents": return host(MadeListScreen(kind: .document))
        case "gallery": return host(MakeGalleryScreen())
        case "new": return AnyView(Color.clear.kScreen().sheet(isPresented: .constant(true)) { MakeCreateSheet(canDescribe: true) { _ in } })
        case "viewer": return host(DesignScreen(designID: "3f2a9c1b7d04"))
        case "trash": return host(MakeTrashScreen())
        case "trash-forever": return host(MakeTrashScreen(confirmFirst: true))
        case "create": return host(StudioCreateScreen(sample: true))
        case "create-empty": return host(StudioCreateScreen(sample: true, sampleCase: .empty))
        case "create-sending": return host(StudioCreateScreen(sample: true, sampleCase: .sending))
        case "create-error": return host(StudioCreateScreen(sample: true, sampleCase: .error))
        case "create-lost": return host(StudioCreateScreen(sample: true, sampleCase: .lost))
        case "create-offline": return host(StudioCreateScreen(sample: true, sampleCase: .offline))
        case "create-reading": return host(StudioCreateScreen(sample: true, sampleCase: .reading))
        case "create-refs": return host(StudioCreateScreen(sample: true, sampleCase: .refs))
        case "create-style": return host(StudioCreateScreen(sample: true, sampleCase: .style))
        case "create-changed": return host(StudioCreateScreen(sample: true, sampleCase: .changed))
        case "ref-empty": return host(StudioCreateScreen(sample: true, sampleCase: .refEmpty))
        case "ref-reading": return host(StudioCreateScreen(sample: true, sampleCase: .refReading))
        case "ref-ready": return host(StudioCreateScreen(sample: true, sampleCase: .refReady))
        case "ref-long": return host(StudioCreateScreen(sample: true, sampleCase: .refLong))
        case "ref-traits": return host(StudioCreateScreen(sample: true, sampleCase: .refTraits))
        case "ref-trouble": return host(StudioCreateScreen(sample: true, sampleCase: .refTrouble))
        #if DEBUG
        case "send-checks": return AnyView(ChecksPage(title: "What Send carries", run: StudioSendChecks.run))
        case "jobs-checks": return AnyView(ChecksPage(title: "Trying a video again", run: StudioJobsChecks.run))
        case "trash-checks": return AnyView(ChecksPage(title: "Recently deleted makes", run: MakeTrashChecks.run))
        #endif
        case "confirm":
            return AnyView(Color.clear.kScreen().sheet(isPresented: .constant(true)) {
                MakeSwipeUpConfirm(title: "Approve this post?", detail: "Clean your chain in 60 seconds, for @trailtips.", points: ["It moves to Publishing, ready to prepare.", "Nothing is posted until you press Post."], confirmLabel: "Swipe up to approve") {}
            })
        default:
            break
        }
        if let view = StudioLastDebug.view(name) { return view }
        if name.hasPrefix("studio") {
            return AnyView(MakeDebugHost(setup: { $0.studio.debugOpen(name) }) { StudioScreen() })
        }
        if let view = VideoEditorDebug.view(name) { return host(view) }
        if let view = DesignsDebug.view(name) { return host(view) }
        return nil
    }

    private static func host<V: View>(_ view: V) -> AnyView {
        AnyView(MakeDebugHost { view })
    }
}
