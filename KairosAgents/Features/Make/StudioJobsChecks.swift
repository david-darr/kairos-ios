#if DEBUG
import SwiftUI

// Debug only: a made-up desktop for the Jobs drawer, and the checks of a creation's Retry (this project has no test
// target). `make.jobs-checks` runs the checks; `make.jobs-retry` is the drawer the tap test presses.

/// Answers the drawer the way the desktop does, and counts what it was asked to start.
@MainActor final class StudioJobsStandIn {
    enum Case { case works, refused, slow, lost, lostButStarted }
    var version = "2.4.0-beta.2"
    var jobs: [StudioJobDTO]
    var answer: Case
    var asked = 0

    init(_ answer: Case = .works, jobs: [StudioJobDTO]? = nil) {
        self.answer = answer
        self.jobs = jobs ?? [Self.failed()]
    }

    static func failed(_ state: String = "failed", verified: String? = "preparing", kind: String = "create") -> StudioJobDTO {
        StudioJobDTO(id: "old", kind: kind, projectId: "hours", mode: "", aspect: "9:16", state: state, lastVerified: verified,
                     error: state == "failed" ? .init(kind: "provider", detail: "The model stopped answering while it was planning.") : nil,
                     updatedAt: 1_796_126_400)
    }

    private func start(_ id: String) -> StudioJobDTO {
        // Pressed twice, the desktop answers with the job that is already doing it again.
        if let running = jobs.first(where: { $0.repeats == id && !$0.ended }) { return running }
        let fresh = StudioJobDTO(id: "again-\(asked)", kind: "create", projectId: "hours", mode: "", aspect: "9:16",
                                 state: "planning", lastVerified: "preparing", elapsed: 1, repeats: id)
        jobs.insert(fresh, at: 0)
        return fresh
    }

    var desk: StudioJobsDesk {
        StudioJobsDesk(version: { self.version }, list: { self.jobs }, again: { id in
            self.asked += 1
            switch self.answer {
            case .works: return self.start(id)
            case .slow:
                try await Task.sleep(for: .milliseconds(400))
                return self.start(id)
            case .refused: throw APIError.server(status: 409, detail: "This video was never made. Send it from Create again.")
            case .lost: throw APIError.offline("Your desktop did not answer.")
            case .lostButStarted:
                _ = self.start(id)
                throw APIError.offline("Your desktop did not answer.")
            }
        })
    }

    static let allParts = StudioPartsDTO(studioDrafts: true, studioStoryboard: true, studioJobs: true, studioCancel: true, studioSync: true)

    func drawer() async -> StudioJobs {
        let drawer = StudioJobs()
        drawer.parts = Self.allParts
        drawer.drafts = ["hours": ("Winter opening hours", "hours")]
        drawer.standIn = desk
        await drawer.refresh()
        return drawer
    }
}

enum StudioJobsChecks {
    static func run() async -> [CheckOutcome] {
        await runChecks([
            ("retry.version", {
                for new in ["2.4.0-beta.2", "2.4.0-beta.10", "2.4.0-rc.1", "2.4.0", "2.4.1-beta.1", "2.5.0", "3.0.0", "2.4.0+build.7"] {
                    try expect(StudioJobsDesk.plansAgain(new), "\(new) counted as older")
                }
                for old in ["2.4.0-beta.1", "2.4.0-alpha.9", "2.3.9", "2.0.0", "1.9.0", "", "unknown", "2.4", "2.4.x.0"] {
                    try expect(!StudioJobsDesk.plansAgain(old), "\"\(old)\" counted as new enough")
                }
                return "beta.2 and later plan again; older and unknown do not"
            }),
            ("retry.read", {
                let answer = Data("""
                {"id":"j2","kind":"create","project_id":"d1","mode":"","aspect":"9:16","state":"planning","step":"planning",
                 "last_verified":"preparing","repeats":"j1","error":null,"costs_provider_call":true,"resume_from":"preparing",
                 "draft_id":"d1","plan_request_id":"retry-j2","created_at":1796126400.0,"updated_at":1796126401.0}
                """.utf8)
                let job = try KJSON.decode(StudioJobDTO.self, from: answer)
                try expect(job.id == "j2" && job.repeats == "j1" && job.going, "read \(job)")
                return "the desktop's answer read, with the job it repeats"
            }),
            ("retry.offered", {
                let desk = StudioJobsStandIn(), drawer = await desk.drawer()
                for state in ["failed", "cancelled", "interrupted"] {
                    try expect(drawer.canRetry(StudioJobsStandIn.failed(state)), "not offered when \(state)")
                }
                for state in ["ready", "planning", "proposed", "queued"] {
                    try expect(!drawer.canRetry(StudioJobsStandIn.failed(state)), "offered when \(state)")
                }
                return "failed, cancelled and stopped creations"
            }),
            ("retry.old-desktop", {
                let desk = StudioJobsStandIn(), drawer = await desk.drawer()
                desk.version = "2.4.0-beta.1"
                try expect(!drawer.canRetry(drawer.jobs[0]) && drawer.retryLine(drawer.jobs[0]) == nil, "offered on beta.1")
                await drawer.retry(drawer.jobs[0])
                try expect(desk.asked == 0, "an older desktop was asked")
                try expect(drawer.canRetry(StudioJobsStandIn.failed(kind: "render")), "a render lost its Retry")
                desk.version = "2.4.0-beta.2"
                drawer.parts.studioStoryboard = nil
                try expect(!drawer.canRetry(drawer.jobs[0]), "offered without shot planning")
                return "hidden and not sent; renders keep theirs"
            }),
            ("retry.words", {
                let drawer = await StudioJobsStandIn().drawer()
                let create = drawer.retryLine(StudioJobsStandIn.failed()) ?? ""
                try expect(create.contains("asks the model again") && create.contains("once more"), create)
                // The desktop plans again from the start here too, so the words stay the same.
                try expect(drawer.retryLine(StudioJobsStandIn.failed(verified: "proposed")) == create, "other words after a plan")
                try expect(drawer.retryLine(StudioJobsStandIn.failed(kind: "render"))?.contains("No model") == true, "a render's words")
                return create
            }),
            ("retry.starts", {
                let desk = StudioJobsStandIn(), drawer = await desk.drawer()
                await drawer.retry(drawer.jobs[0])
                try expect(desk.asked == 1 && drawer.going.count == 1, "asked \(desk.asked), going \(drawer.going.count)")
                try expect(drawer.notes[drawer.going[0].id]?.contains("model connection once more") == true, "no note")
                try expect(drawer.problem == nil && drawer.busy.isEmpty, "left busy or with a problem")
                let old = drawer.jobs.first { $0.id == "old" }
                try expect(old.map { !drawer.canRetry($0) } == true, "Retry is still offered while it is being done again")
                return "one new job under Going, with its note"
            }),
            ("retry.double-tap", {
                let desk = StudioJobsStandIn(.slow), drawer = await desk.drawer()
                let job = drawer.jobs[0]
                async let first: Void = drawer.retry(job)
                async let second: Void = drawer.retry(job)
                try await Task.sleep(for: .milliseconds(150))
                try expect(drawer.busy == ["old"], "not busy while it starts")
                _ = await (first, second)
                await drawer.retry(job)
                try expect(desk.asked == 1, "asked \(desk.asked) times")
                return "two taps and a late third: asked once"
            }),
            ("retry.refused", {
                let desk = StudioJobsStandIn(.refused), drawer = await desk.drawer()
                await drawer.retry(drawer.jobs[0])
                try expect(drawer.problem == "This video was never made. Send it from Create again.", drawer.problem ?? "no words")
                try expect(drawer.busy.isEmpty && drawer.canRetry(drawer.jobs[0]), "stuck after a no")
                return "the desktop's own words"
            }),
            ("retry.lost", {
                let lost = StudioJobsStandIn(.lost), drawer = await lost.drawer()
                await drawer.retry(drawer.jobs[0])
                try expect(drawer.problem != nil && drawer.canRetry(drawer.jobs[0]), "a lost answer said nothing")
                let started = StudioJobsStandIn(.lostButStarted), other = await started.drawer()
                await other.retry(other.jobs[0])
                try expect(other.problem == nil && other.going.count == 1, "it started, yet it says \(other.problem ?? "nothing")")
                try expect(!other.canRetry(StudioJobsStandIn.failed()), "offers a second start")
                return "lost says so; lost but started shows the job"
            }),
        ])
    }
}
#endif
