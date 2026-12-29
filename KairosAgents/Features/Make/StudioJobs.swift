import SwiftUI

// The Jobs drawer and the pill on Make (Last screens section 3, ios-studio-handover.md). A job is what the desktop
// records for a video being made or rendered (GET /api/studio/jobs, host feature studio_jobs). Cancel and Retry only
// offer what really stops or starts the work: a render through the render's own routes, a creation through the job's.
// A creation's Retry plans its shots again (POST /api/studio/jobs/{id}/retry), so it always asks the model again.

nonisolated struct StudioJobDTO: Decodable, Sendable, Identifiable, Hashable {
    nonisolated struct Problem: Decodable, Sendable, Hashable {
        var kind: String?
        var detail: String?
        private enum CodingKeys: String, CodingKey { case kind = "class", detail }
    }
    nonisolated struct Range: Decodable, Sendable, Hashable { var low: Double?; var high: Double? }

    var id: String
    var kind: String
    /// The video's id for a render; the draft's id for a creation.
    var projectId: String
    var mode: String?
    var aspect: String?
    var state: String
    var lastVerified: String?
    var error: Problem?
    var elapsed: Double?
    var eta: Range?
    var createdAt: Double?
    var updatedAt: Double?
    /// The ended job this one does again.
    var repeats: String?

    var isRender: Bool { kind == "render" }
    var needsYou: Bool { state == "needs_input" || state == "proposed" }
    var ended: Bool { ["ready", "failed", "cancelled", "interrupted"].contains(state) }
    var going: Bool { !ended && !needsYou }

    var kindWords: String {
        let name = !isRender ? "Create" : mode == "workprint" ? "Workprint" : "Master"
        guard let aspect, !aspect.isEmpty else { return name }
        return "\(name) · \(aspect)"
    }

    var stateWords: String {
        switch state {
        case "queued": "Waiting"
        case "preparing": "Getting ready"
        case "planning": "Planning"
        case "needs_input", "proposed": "Needs you"
        case "applying": "Applying"
        case "workprint": "Making the workprint"
        case "checking": "Checking"
        case "ready": "Done"
        case "failed": "Failed"
        case "cancelled": "Cancelled"
        case "interrupted": "Stopped"
        default: state
        }
    }

    /// Where it is among its steps. Steps are counted, never turned into a percentage.
    var steps: (at: Int, of: Int) {
        let flow = isRender ? ["queued", "workprint", "checking", "ready"] : ["queued", "preparing", "planning", "applying", "ready"]
        let name = needsYou ? "planning" : state
        return (flow.firstIndex(of: name) ?? 0, flow.count)
    }

    static func took(_ seconds: Double) -> String {
        let whole = max(0, Int(seconds.rounded()))
        if whole < 60 { return "\(whole) s" }
        return whole % 60 == 0 ? "\(whole / 60) min" : "\(whole / 60) min \(whole % 60) s"
    }

    /// The measured range of earlier jobs like this one, when the desktop has enough of them.
    var usual: String? {
        guard let low = eta?.low, let high = eta?.high else { return nil }
        if high < 90 { return "usually \(Int(low.rounded())) to \(Int(high.rounded())) s" }
        let first = max(1, Int((low / 60).rounded())), last = max(1, Int((high / 60).rounded()))
        return first == last ? "usually about \(first) min" : "usually \(first) to \(last) min"
    }

    func timeWords(clock: (Double) -> String) -> String {
        if needsYou { return state == "proposed" ? "The plan is ready to look at" : "It has a question for you" }
        if state == "ready" {
            return [elapsed.map { "Took \(Self.took($0))" }, updatedAt.map(clock)].compactMap { $0 }.joined(separator: " · ")
        }
        if ended { return updatedAt.map(clock) ?? "" }
        if state == "queued" { return usual.map { "Waiting · \($0)" } ?? "No estimate yet" }
        return [elapsed.map { "\(Self.took($0)) so far" }, usual].compactMap { $0 }.joined(separator: " · ")
    }

    /// Why it ended without finishing.
    func problemWords(host: String) -> String? {
        switch state {
        case "interrupted": return "\(host) closed before it finished."
        case "failed":
            let detail = error?.detail ?? ""
            if !detail.isEmpty { return detail }
            return error?.kind == "provider" ? "The model stopped answering." : "It did not finish."
        default: return nil
        }
    }

    /// The pill's words for this job.
    func pillWords(_ name: String) -> String {
        if needsYou { return "\(name) needs you" }
        switch state {
        case "queued": return "\(name) is waiting"
        case "preparing": return "\(name) is getting ready"
        case "planning": return "\(name) is being planned"
        case "applying": return "\(name) is being applied"
        case "checking": return "\(name) is being checked"
        default: return "\(name) is being rendered"
        }
    }
}

nonisolated struct StudioJobListDTO: Decodable, Sendable { var jobs: [StudioJobDTO] }

/// What the drawer asks the desktop, so the checks and the tap tests can answer for it.
struct StudioJobsDesk {
    /// The desktop's Kairos version ("2.4.0-beta.2"), or "" when it is not known.
    var version: () -> String
    var list: () async throws -> [StudioJobDTO]
    /// Do a creation again: the job that does it.
    var again: (String) async throws -> StudioJobDTO

    static func live(_ client: APIClient) -> StudioJobsDesk {
        StudioJobsDesk(version: { Connection.shared.desktop?.serverVersion ?? "" },
                       list: { try await client.studioJobs() }, again: { try await client.studioRetryJob($0) })
    }

    /// An older desktop takes a creation's retry too, but records a job that nothing runs, and says nothing that tells
    /// the two apart. The first version that does the work is 2.4.0-beta.2; an unknown version counts as older.
    nonisolated static func plansAgain(_ version: String) -> Bool {
        let whole = version.split(separator: "+", maxSplits: 1).first.map(String.init) ?? ""
        let halves = whole.split(separator: "-", maxSplits: 1).map(String.init)
        guard let first = halves.first else { return false }
        let raw = first.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = raw.compactMap { Int($0) }
        guard numbers.count == 3, raw.count == 3 else { return false }
        if numbers != [2, 4, 0] { return [2, 4, 0].lexicographicallyPrecedes(numbers) }
        guard halves.count == 2 else { return true }
        let pre = halves[1].split(separator: ".").map(String.init)
        if pre.first == "rc" { return true }
        guard pre.count == 2, pre[0] == "beta", let number = Int(pre[1]) else { return false }
        return number >= 2
    }
}
nonisolated struct StudioHostDTO: Decodable, Sendable { var name: String? }

/// GET /api/videos/{id}/sync: the desktop's revision, what is rendering there, and its name.
nonisolated struct StudioSyncDTO: Decodable, Sendable, Equatable {
    nonisolated struct Render: Decodable, Sendable, Equatable {
        var id: String
        var mode: String?
        var aspect: String?
    }
    nonisolated struct Host: Decodable, Sendable, Equatable { var name: String? }
    var version: Int
    var updated: Double?
    var host: Host?
    var rendering: [Render]?
}

extension APIClient {
    func studioJobs() async throws -> [StudioJobDTO] {
        let answer: StudioJobListDTO = try await get("/api/studio/jobs")
        return answer.jobs
    }

    func studioCancelJob(_ id: String) async throws {
        try await call("POST", "/api/studio/jobs/\(try MakeVideoWire.pathPart(id))/cancel", json: [:])
    }

    func studioRetryJob(_ id: String) async throws -> StudioJobDTO {
        try await post("/api/studio/jobs/\(try MakeVideoWire.pathPart(id))/retry")
    }

    func studioSync(video: String, seen: Int? = nil) async throws -> StudioSyncDTO {
        try await get("/api/videos/\(try MakeVideoWire.pathID(video))/sync", query: ["seen": seen.map(String.init)])
    }
}

@Observable final class StudioJobs {
    static let shared = StudioJobs()

    var parts = StudioPartsDTO()
    var jobs: [StudioJobDTO] = []
    var read = false
    /// The desktop did not answer the last read: what is held is how it looked at `seen`.
    var offline = false
    var seen: Date?
    var host = "your desktop"
    /// A creation's name and its video, from its draft.
    var drafts: [String: (name: String, video: String?)] = [:]
    var notes: [String: String] = [:]
    var busy: Set<String> = []
    var problem: String?
    @ObservationIgnored var account = ""
    /// The screenshots: nothing is asked and nothing is sent.
    @ObservationIgnored var sample = false
    /// A made-up desktop, for the checks and the tap tests.
    @ObservationIgnored var standIn: StudioJobsDesk?

    private var desk: StudioJobsDesk? {
        standIn ?? (sample ? nil : Connection.shared.client.map(StudioJobsDesk.live))
    }

    var on: Bool { parts.studioJobs == true }
    var waiting: [StudioJobDTO] { jobs.filter(\.needsYou) }
    var going: [StudioJobDTO] { jobs.filter(\.going) }
    var finished: [StudioJobDTO] { jobs.filter(\.ended) }
    /// What the pill is about: the person's turn first, then what is going.
    var pill: (job: StudioJobDTO, more: Int)? {
        let live = waiting + going
        guard on, !offline, let first = live.first else { return nil }
        return (first, live.count - 1)
    }

    var hostTitle: String { host.prefix(1).uppercased() + host.dropFirst() }

    func name(_ job: StudioJobDTO) -> String {
        if job.isRender {
            return MakeHomeLive.shared.items.first { $0.id == "video:" + job.projectId }?.title ?? drafts[job.projectId]?.name ?? "Video"
        }
        return drafts[job.projectId]?.name ?? "New video"
    }

    func video(_ job: StudioJobDTO) -> String? {
        job.isRender ? job.projectId : drafts[job.projectId]?.video
    }

    func retryLine(_ job: StudioJobDTO) -> String? {
        guard canRetry(job) else { return nil }
        return job.isRender ? "Retry renders it again. No model is asked."
            : "Retry asks the model again, so it uses your model connection once more."
    }

    /// A render that can be started again, or a creation on a desktop that really plans it again. Not one that is already
    /// being done again.
    func canRetry(_ job: StudioJobDTO) -> Bool {
        guard ["failed", "cancelled", "interrupted"].contains(job.state) else { return false }
        if job.isRender { return ["16:9", "9:16", "1:1"].contains(job.aspect ?? "") }
        return job.kind == "create" && plansAgain && !jobs.contains { $0.repeats == job.id && !$0.ended }
    }

    /// The parts a creation's retry needs, on a desktop new enough to do it.
    private var plansAgain: Bool {
        parts.studioJobs == true && parts.studioDrafts == true && parts.studioStoryboard == true
            && StudioJobsDesk.plansAgain(desk?.version() ?? "")
    }

    /// A render is stopped by its own stop route, found by the sync read; without that, no Cancel is offered.
    func canCancel(_ job: StudioJobDTO) -> Bool {
        guard !job.ended else { return false }
        return job.isRender ? parts.studioSync == true : parts.studioCancel == true
    }

    private func follow() {
        let now = MakeVideoLive.accountKey
        guard now != account else { return }
        account = now
        parts = StudioPartsDTO()
        jobs = []
        read = false
        offline = false
        seen = nil
        host = "your desktop"
        drafts = [:]
        notes = [:]
        problem = nil
    }

    func refresh() async {
        if let standIn {
            if let list = try? await standIn.list() { jobs = list }
            return
        }
        if sample { return }
        follow()
        guard !Connection.shared.usesSampleData, let client = Connection.shared.client else {
            parts = StudioPartsDTO()
            return
        }
        let asked = account
        if !on { parts = await client.studioParts() }
        guard on, asked == account else { return }
        do {
            let list = try await client.studioJobs()
            guard asked == account else { return }
            jobs = list
            read = true
            offline = false
            seen = Date()
            await names(client)
        } catch APIError.server(404, _) {
            parts = StudioPartsDTO()
        } catch {
            Connection.shared.note(error)
            if asked == account { offline = true }
        }
    }

    /// The desktop's name, and the name of each creation, asked once.
    private func names(_ client: APIClient) async {
        if host == "your desktop", parts.studioSync == true, let video = jobs.first(where: \.isRender)?.projectId,
           let name = try? await client.studioSync(video: video).host?.name, !name.isEmpty {
            host = name
        }
        for job in jobs.prefix(12) where !job.isRender && drafts[job.projectId] == nil {
            if let draft = try? await client.studioDraft(id: job.projectId) {
                let idea = draft.idea ?? ""
                drafts[job.projectId] = (idea.isEmpty ? "New video" : String(idea.prefix(60)), draft.videoId)
            }
        }
    }

    func cancel(_ job: StudioJobDTO) async {
        guard !sample, !busy.contains(job.id), let client = Connection.shared.client else { return }
        busy.insert(job.id)
        defer { busy.remove(job.id) }
        problem = nil
        do {
            if job.isRender {
                let sync = try await client.studioSync(video: job.projectId)
                let matching = (sync.rendering ?? []).filter { $0.aspect == job.aspect && ($0.mode ?? "") == (job.mode ?? "") }
                guard let render = matching.first ?? (sync.rendering ?? []).first(where: { $0.aspect == job.aspect }) else {
                    problem = "That render has already ended."
                    await refresh()
                    return
                }
                _ = try await client.makeVideoJobCancel(render.id)
            } else {
                try await client.studioCancelJob(job.id)
            }
        } catch {
            problem = APIError.plain(error)
        }
        await refresh()
    }

    func retry(_ job: StudioJobDTO) async {
        if job.isRender { await renderAgain(job) } else { await planAgain(job) }
    }

    /// The new job is already running when the desktop answers, and a second press answers with that same one.
    private func planAgain(_ job: StudioJobDTO) async {
        guard canRetry(job), !busy.contains(job.id), let desk else { return }
        busy.insert(job.id)
        defer { busy.remove(job.id) }
        problem = nil
        let asked = account
        do {
            let fresh = try await desk.again(job.id)
            guard asked == account else { return }
            notes[fresh.id] = "Started again. This used your model connection once more."
            // Shown at once, so Retry is gone before the next read of the list.
            if !jobs.contains(where: { $0.id == fresh.id }) { jobs.insert(fresh, at: 0) }
        } catch {
            guard asked == account else { return }
            problem = APIError.plain(error)
        }
        await refresh()
        // The answer was lost but the desktop did start it.
        if problem != nil, let fresh = jobs.first(where: { $0.repeats == job.id && !$0.ended }) {
            problem = nil
            notes[fresh.id] = "Started again. This used your model connection once more."
        }
    }

    private func renderAgain(_ job: StudioJobDTO) async {
        guard !sample, canRetry(job), !busy.contains(job.id), let client = Connection.shared.client, let aspect = job.aspect else { return }
        busy.insert(job.id)
        defer { busy.remove(job.id) }
        problem = nil
        do {
            _ = try await client.makeVideoRenderStart(job.projectId, aspect: aspect, workprint: job.mode == "workprint")
            // The new job takes a moment to appear; the note goes on whichever is newest for this video.
            try? await Task.sleep(for: .seconds(1))
            await refresh()
            if let fresh = jobs.first(where: { $0.projectId == job.projectId && $0.id != job.id && !$0.ended }) {
                notes[fresh.id] = "Started again. No model was asked."
            }
        } catch {
            problem = APIError.plain(error)
            await refresh()
        }
    }
}

/// The glass pill above the tab bar on Make, while something is going or needs the person.
struct StudioJobsPill: View {
    let jobs: StudioJobs
    let open: () -> Void

    var body: some View {
        if let pill = jobs.pill {
            Button {
                Haptics.tap()
                open()
            } label: {
                HStack(spacing: 9) {
                    if pill.job.needsYou {
                        Circle().fill(Palette.gold).frame(width: 7, height: 7)
                    } else {
                        ProgressView().controlSize(.small).tint(Palette.gold)
                    }
                    Text(pill.job.pillWords(jobs.name(pill.job))).font(KFont.ui(14.5, .medium, relativeTo: .subheadline))
                        .foregroundStyle(Palette.ink).lineLimit(1)
                    if pill.more > 0 {
                        Text("+\(pill.more)").font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.inkDim)
                    }
                }
                .padding(.horizontal, 16)
                .frame(height: 42)
                .kGlass(Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(PressStyle(scale: 0.97))
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

struct StudioJobsSheet: View {
    var jobs = StudioJobs.shared
    /// Open a video: what Open and Watch do.
    let open: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        StudioDrawer(title: "Jobs", detail: detail) {
            if jobs.offline { offlineCard }
            if let problem = jobs.problem {
                HintLine(text: problem, symbol: "exclamationmark.circle", color: Palette.needsText)
            }
            if jobs.jobs.isEmpty {
                if jobs.read { empty } else if !jobs.offline { ProgressView().frame(maxWidth: .infinity, minHeight: 120) }
            } else {
                section("Needs you", jobs.waiting, gold: true)
                section("Going", jobs.going)
                section("Finished", jobs.finished)
            }
        } footer: {
            if jobs.offline {
                PillButton(title: "Try again", look: .main, wide: true) { Task { await jobs.refresh() } }
            }
        }
        .task {
            while !Task.isCancelled {
                await jobs.refresh()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private var detail: String {
        if jobs.offline { return jobs.seen.map { "Last seen \(clock($0))" } ?? "Not read yet" }
        return "On \(jobs.host)"
    }

    private func clock(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    private var offlineCard: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "wifi.slash").font(.system(size: 14)).foregroundStyle(Palette.danger)
            VStack(alignment: .leading, spacing: 3) {
                Text("\(jobs.hostTitle) is not answering").font(KFont.ui(15, .semibold)).foregroundStyle(Palette.ink)
                Text(jobs.seen.map { "This is how it looked at \(clock($0)). If it is still on, the work goes on." }
                     ?? "If it is still on, the work goes on.")
                    .font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.inkDim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .kCard(radius: 22)
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Palette.danger, lineWidth: 1))
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Image(systemName: "play.rectangle").font(.system(size: 22)).foregroundStyle(Palette.goldText)
            Text("No jobs yet.").font(KFont.ui(16, .medium)).foregroundStyle(Palette.ink)
            Text("Videos being made or rendered show here.")
                .font(KFont.ui(14.5, relativeTo: .subheadline)).foregroundStyle(Palette.inkDim)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 220)
    }

    @ViewBuilder private func section(_ title: String, _ list: [StudioJobDTO], gold: Bool = false) -> some View {
        if !list.isEmpty {
            StudioHeading(text: title)
            VStack(spacing: 0) {
                ForEach(Array(list.enumerated()), id: \.element.id) { index, job in
                    if index > 0 { Palette.line.frame(height: 1) }
                    row(job)
                }
            }
            .kCard(radius: 22)
            .overlay {
                if gold {
                    RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Palette.gold.opacity(0.7), lineWidth: 1)
                }
            }
        }
    }

    private func row(_ job: StudioJobDTO) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                thumb(job)
                VStack(alignment: .leading, spacing: 2) {
                    Text(jobs.name(job)).font(KFont.ui(15.5, .medium)).foregroundStyle(Palette.ink).lineLimit(1)
                    Text(job.kindWords).font(KFont.ui(13, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint)
                }
                Spacer(minLength: 6)
                if !jobs.offline { button(job) }
            }
            if job.going, !jobs.offline {
                HStack(spacing: 4) {
                    let steps = job.steps
                    ForEach(0..<(steps.of - 1), id: \.self) { index in
                        Capsule()
                            .fill(index == steps.at ? Palette.gold : index < steps.at ? Palette.gold.opacity(0.55) : Palette.ink.opacity(0.14))
                            .frame(height: 4)
                    }
                }
                .accessibilityLabel("Step \(job.steps.at + 1) of \(job.steps.of - 1)")
            }
            HStack(alignment: .firstTextBaseline) {
                stateLabel(job)
                Spacer(minLength: 8)
                Text(jobs.offline ? jobs.seen.map { "at \(clock($0))" } ?? "" : job.timeWords { clock(Date(timeIntervalSince1970: $0)) })
                    .font(KFont.ui(13, relativeTo: .footnote)).foregroundStyle(Palette.inkDim)
                    .monospacedDigit().multilineTextAlignment(.trailing)
            }
            if !jobs.offline {
                if let words = job.problemWords(host: jobs.hostTitle) { line(words, Palette.ink) }
                if let words = jobs.retryLine(job) { line(words, Palette.inkDim) }
                if let words = jobs.notes[job.id] { line(words, Palette.inkDim) }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private func line(_ text: String, _ color: Color) -> some View {
        Text(text).font(KFont.ui(13.5, relativeTo: .footnote)).foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func stateLabel(_ job: StudioJobDTO) -> some View {
        let color: Color = job.needsYou || job.going || job.state == "interrupted" ? Palette.needsText
            : job.state == "failed" ? Palette.danger : job.state == "ready" ? Palette.success : Palette.inkDim
        return HStack(spacing: 6) {
            if job.state == "failed" { Image(systemName: "exclamationmark.circle").font(.system(size: 12, weight: .semibold)) }
            if job.state == "ready" { Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold)) }
            Text(job.stateWords).font(KFont.ui(13.5, .semibold, relativeTo: .footnote))
        }
        .foregroundStyle(jobs.offline ? Palette.inkDim : color)
    }

    @ViewBuilder private func button(_ job: StudioJobDTO) -> some View {
        if job.needsYou, let video = jobs.video(job) {
            PillButton(title: "Open", look: .filled) { go(video) }
        } else if job.going, jobs.canCancel(job) {
            PillButton(title: "Cancel") { Task { await jobs.cancel(job) } }
                .disabled(jobs.busy.contains(job.id))
        } else if job.state == "ready", let video = jobs.video(job) {
            PillButton(title: "Watch") { go(video) }
        } else if jobs.canRetry(job) {
            let busy = jobs.busy.contains(job.id)
            PillButton(title: busy ? "Starting" : "Retry") { Task { await jobs.retry(job) } }
                .disabled(busy)
        }
    }

    private func go(_ video: String) {
        dismiss()
        open(video)
    }

    private func thumb(_ job: StudioJobDTO) -> some View {
        Group {
            if let video = jobs.video(job), let item = MakeHomeLive.shared.items.first(where: { $0.id == "video:" + video }) {
                MakeThumbArt(item: item, compact: true)
            } else {
                ZStack {
                    Palette.surface2
                    Image(systemName: "film").font(.system(size: 14)).foregroundStyle(Palette.inkDim)
                }
            }
        }
        .frame(width: 60, height: 36)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .accessibilityHidden(true)
    }
}
