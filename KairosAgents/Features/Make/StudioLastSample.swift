import Foundation

/// Made-up data for the screenshots of Studio's drawers.
nonisolated enum StudioLastSample {
    static let report = "sample-report"

    static var packs: StudioPacksDTO {
        func pack(_ id: String, _ name: String, _ first: String, _ second: String) -> StudioPacksDTO.Pack {
            .init(id: id, name: name, approvedVersion: 1, swatch: [first, second])
        }
        return StudioPacksDTO(
            packs: [pack("workshop", "Workshop", "#b8893b", "#3a2a20"), pack("rainy", "Rainy day", "#3d5a6c", "#e8e1d0")],
            builtIn: [pack("crayon-explainers", "Crayon Explainers", "#efe6d2", "#5a5248"),
                      pack("illustrated-stories", "Illustrated Stories", "#f2c7a5", "#6a4a6e"),
                      pack("motion-type", "Motion type", "#f4f1ea", "#1f1d1a"),
                      pack("flat-2d", "Flat 2D explainer", "#9fd6c6", "#2f6a63"),
                      pack("glossy-3d", "Glossy 3D mascot", "#b9d2e3", "#3d5a80"),
                      pack("voxel-3d", "Blocky voxel 3D", "#b5c7a5", "#5b7a3a"),
                      pack("cinematic-film", "Cinematic film", "#d9b260", "#2a2347"),
                      pack("block-classic", "Classic block", "#d99a92", "#7d3c35"),
                      pack("world-25d", "2.5D World", "#cdbfd9", "#4b3f6b")])
    }

    static var traits: [String: StudioTraitDTO] {
        func trait(_ basis: String, _ summary: StudioTraitDTO.Summary) -> StudioTraitDTO { .init(basis: basis, summary: summary) }
        return ["colour": trait("measured", .init(colours: ["#3d5a6c", "#e2b154", "#efe6d2"])),
                "pacing": trait("measured", .init(medianShotSeconds: 2.4)),
                "camera": trait("estimated", .init(moves: ["still": 9, "close": 4])),
                "transitions": trait("measured", .init(kinds: ["hard_cuts": 11])),
                "captions": trait("estimated", .init(placement: "bottom")),
                "sound": trait("unknown", .init())]
    }

    static func fill(_ refs: StudioReferences, for held: StudioCreateScreen.SampleCase) {
        func video(_ name: String, _ status: String, progress: Double? = nil, done: Double? = nil, total: Double? = nil,
                   long: Bool = false, reused: Bool = false) -> StudioRef {
            StudioRef(name: name, attachmentID: "0123456789ab", record: StudioReferenceDTO(
                referenceId: "r-" + name, status: status, progress: progress, analyzedSeconds: done, duration: total,
                analyzedRange: long ? .init(start: 0, end: 300) : nil, exceedsLimit: long, reportId: status == "ready" ? report : nil,
                reused: reused))
        }
        let link = StudioRef(link: "https://youtube.com/ride-lab")
        refs.traits = [report: traits]
        refs.choices = [report: StudioTraitChoiceDTO(cannotMatch: ["Kairos cannot match the handwriting in this video."])]
        switch held {
        case .reading:
            refs.items = [video("ride-lab.mp4", "analyzing", progress: 0.42, done: 53, total: 126)]
        case .refReading:
            refs.items = [video("ride-lab.mp4", "analyzing", progress: 0.42, done: 53, total: 126), video("wash-stand.mov", "queued")]
        case .refs, .style, .refReady:
            refs.items = [video("ride-lab.mp4", "ready"), link]
        case .refTraits:
            var item = video("ride-lab.mp4", "ready")
            item.traitsOn = ["camera": false]
            refs.items = [item]
        case .refLong:
            refs.items = [video("full-service.mp4", "ready", total: 750, long: true), video("ride-lab.mp4", "ready", reused: true), link]
        case .refTrouble:
            refs.items = [video("wash-stand.mov", "failed"), video("ride-lab.mp4", "cancelled")]
        default:
            break
        }
    }
}
