import SwiftUI

/// Pictures of Studio's jobs, sync line, status labels and model switch, with made-up data (`-kDebugView make.<name>`).
enum StudioLastDebug {
    static func view(_ name: String) -> AnyView? {
        let parts = name.split(separator: "-", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        let state = parts[1]
        switch parts[0] {
        case "jobs":
            fillJobs(state)
            if state == "make" || state == "make-needs" { return host(MakeView()) }
            return host(MakeView().sheet(isPresented: .constant(true)) { StudioJobsSheet { _ in } })
        case "sync", "label":
            return host(StudioPagePicture(kind: parts[0], state: state))
        case "switch":
            return host(StudioPagePicture(kind: parts[0], state: state))
        default:
            return nil
        }
    }

    private static func host(_ view: some View) -> AnyView {
        AnyView(MakeDebugHost { view })
    }

    private static func fillJobs(_ state: String) {
        let jobs = StudioJobs.shared
        jobs.sample = true
        jobs.parts = StudioPartsDTO(studioDrafts: true, studioStoryboard: true, studioJobs: true, studioCancel: true, studioSync: true)
        jobs.host = "Studio PC"
        jobs.read = true
        jobs.seen = Calendar.current.date(bySettingHour: 9, minute: 41, second: 0, of: Date())
        jobs.drafts = ["chain": ("Chain care", "chain"), "tour": ("Shop tour", "tour"), "hours": ("Winter opening hours", "hours"),
                       "tyres": ("Tyre sizes explained", "tyres")]
        func at(_ hour: Int, _ minute: Int) -> Double {
            Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date())?.timeIntervalSince1970 ?? 0
        }
        func job(_ project: String, _ kind: String, _ mode: String, _ aspect: String, _ state: String, elapsed: Double = 0,
                 eta: StudioJobDTO.Range? = nil, error: StudioJobDTO.Problem? = nil, updated: Double = 0) -> StudioJobDTO {
            StudioJobDTO(id: "\(project)-\(state)", kind: kind, projectId: project, mode: mode, aspect: aspect, state: state,
                         error: error, elapsed: elapsed, eta: eta, updatedAt: updated)
        }
        let checking = job("chain", "render", "master", "16:9", "checking", elapsed: 72, eta: .init(low: 120, high: 180))
        let waiting = job("tour", "render", "workprint", "9:16", "queued")
        let done = job("tyres", "render", "master", "16:9", "ready", elapsed: 160, updated: at(9, 12))
        let plan = job("hours", "create", "", "9:16", "proposed")
        switch state {
        case "make": jobs.jobs = [checking, waiting, done]
        case "make-needs", "list": jobs.jobs = [plan, checking, waiting, done]
        case "ended":
            jobs.jobs = [job("hours", "create", "", "9:16", "failed", error: .init(kind: "provider", detail: "The model stopped answering while it was planning."), updated: at(9, 20)),
                         job("tour", "render", "workprint", "9:16", "interrupted", updated: at(8, 55)),
                         job("chain", "render", "master", "16:9", "cancelled", updated: at(8, 40)), done]
        case "retried":
            let again = job("hours", "render", "master", "9:16", "workprint", elapsed: 6)
            jobs.jobs = [again, checking, done]
            jobs.notes = [again.id: "Started again. No model was asked."]
        #if DEBUG
        case "retry", "retry-refused", "retry-old":
            // A desktop that answers, so Retry can be pressed.
            let desk = StudioJobsStandIn(state == "retry-refused" ? .refused : .slow, jobs: [StudioJobsStandIn.failed(), done])
            if state == "retry-old" { desk.version = "2.4.0-beta.1" }
            jobs.standIn = desk.desk
            jobs.jobs = desk.jobs
        case "replanned":
            let again = StudioJobDTO(id: "again", kind: "create", projectId: "hours", mode: "", aspect: "9:16", state: "planning",
                                     elapsed: 6, repeats: "old")
            jobs.jobs = [again, StudioJobsStandIn.failed(), done]
            jobs.notes = [again.id: "Started again. This used your model connection once more."]
        #endif
        case "offline":
            jobs.jobs = [checking, waiting]
            jobs.offline = true
        default: jobs.jobs = []
        }
    }
}

/// The video page's newer parts around the finished renders, with a drawn still in place of the picture.
private struct StudioPagePicture: View {
    let kind: String
    let state: String
    @State private var model = EditorModel(projectID: "sample")
    @State private var shown = false

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if let live = model.live {
                    StudioSyncLine(studio: live.studio, shown: 4, unsaved: state == "unsaved", seeJobs: {}, retry: {}, get: {})
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(LinearGradient(colors: [Color(hex: 0x3D5A6C), Color(hex: 0x20303A)], startPoint: .top, endPoint: .bottom))
                        .aspectRatio(16 / 9, contentMode: .fit)
                    HStack(spacing: 10) {
                        MakePillButton(title: "Ask Kairos", symbol: "sparkles", expand: true) {}
                            .editorEnabled(!live.studio.offline)
                        MakePillButton(title: live.studio.rendering ? "Rendering" : "Render", symbol: "film",
                                       filled: !live.studio.rendering && !live.studio.offline, expand: true) {}
                            .editorEnabled(!live.studio.offline && !live.studio.rendering)
                    }
                    EditorLiveRenderCard(model: model)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
        }
        .safeAreaInset(edge: .top) {
            MakeHeader(title: "Chain care", subtitle: "Cut 4 · 0:28 · 16:9", back: {}) { EmptyView() }
        }
        .kScreen()
        .onAppear(perform: fill)
        .sheet(isPresented: $shown) { drawer }
    }

    private func fill() {
        let live = MakeVideoLive(videoID: "sample")
        live.phase = .ready
        live.doc = try? MakeVideoDoc(raw: ["id": "0123456789ab", "version": kind == "label" && state == "none" ? 4 : 4, "beats": [Any]()])
        let cut = kind == "label" && state == "none" ? 2 : 4
        let files = kind == "label" && state == "none" ? ["16-9-v1.mp4", "16-9-w1.mp4"] : ["16-9-v1.mp4", "16-9-w1.mp4", "9-16-v1.mp4"]
        live.renders = files.compactMap {
            MakeVideoRenderFile(file: $0, version: cut, bytes: $0.hasPrefix("9-16") ? 51_000_000 : 48_000_000)
        }
        live.studio.parts = StudioPartsDTO(studioJobs: true, studioSwitch: true, studioSync: true, studioDeliveryStatus: true)
        if !(kind == "label" && state == "none") {
            live.studio.labels = ["16-9-v1.mp4": StudioDeliveryDTO(statusLabel: "Master checked"),
                                  "16-9-w1.mp4": StudioDeliveryDTO(statusLabel: "Ready to preview"),
                                  "9-16-v1.mp4": StudioDeliveryDTO(statusLabel: "Posting blocked")]
        }
        let behind = ["behind", "unsaved", "both"].contains(state)
        let rendering = ["rendering", "both"].contains(state)
        live.studio.sync = StudioSyncDTO(version: behind ? 6 : 4, updated: Date().timeIntervalSince1970 - 130,
                                         host: .init(name: "Studio PC"),
                                         rendering: rendering ? [.init(id: "r1")] : [])
        live.studio.offline = state == "offline"
        model.live = live
        shown = (kind == "label" && state != "none") || kind == "switch"
    }

    private static let reasons = ["The picture is black from 0:12 to 0:14.", "The last caption runs past the end."]

    @ViewBuilder private var drawer: some View {
        if kind == "switch" {
            StudioSwitchSheet(video: "sample", endpointID: nil, newName: "Sonnet 5.6", oldName: "Opus 5.6", switchIt: {},
                              held: held)
        } else {
            let label: StudioLabel = state == "preview" ? .preview : state == "checked" ? .checked
                : state == "incomplete" ? .incomplete : .blocked
            StudioLabelSheet(label: label,
                             file: state == "checked" ? "Master 16:9 · cut 4" : state == "blocked" ? "Master 9:16 · cut 4" : "Workprint 16:9 · cut 4",
                             reasons: state == "blocked" ? Self.reasons
                                : state == "incomplete" ? ["No model that can look at pictures was available, so only the mechanical checks ran."] : [],
                             watch: {})
        }
    }

    private var held: StudioSwitchSheet.Held {
        if state == "loading" { return .loading }
        if state == "gone" { return .gone }
        return .answer(StudioSwitchDTO(
            sends: ["A short summary of this video: its shots, look and settings.", "The last plan you approved, if there is one.",
                    "The rules that stay fixed: locked tracks, the cast and the style pack.",
                    "What you changed since Kairos’s last turn, in plain sentences.", "Your request, and the shot or stretch you selected."],
            neverSends: ["Earlier chats with another model: their transcripts stay where they are.",
                         "Your source footage and uploaded files, unless you attach one.", "Sign-in details, keys and tokens."],
            resume: .init(dropped: state == "fresh" ? ["Codex thread"] : [])))
    }
}
