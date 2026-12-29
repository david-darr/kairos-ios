import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

extension Color {
    /// A "#RRGGBB" from the desktop; nil for anything else.
    static func studioHex(_ text: String?) -> Color? {
        guard var text else { return nil }
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        return Color(.sRGB, red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255,
                     blue: Double(value & 0xFF) / 255)
    }
}

/// The "References" drawer: up to three, each a video read for its look or a link kept as context.
struct StudioReferencesSheet: View {
    let refs: StudioReferences
    /// What the person chose for this video, shown as theirs in "What to take".
    let format: String
    /// The desktop offers a switch for each trait (studio_style_traits).
    let traitsOn: Bool
    var openTraits: String?
    @Environment(\.dismiss) private var dismiss
    @State private var picked: PhotosPickerItem?
    @State private var choosingPhoto = false
    @State private var choosingFile = false
    @State private var link = ""
    @State private var taking: String?

    var body: some View {
        StudioDrawer(title: "References", detail: "Kairos borrows the look of a video.") {
            if !refs.items.isEmpty { list }
            if refs.room > 0 {
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        source("Photos", "play.rectangle") { choosingPhoto = true }
                        source("Files", "folder") { choosingFile = true }
                    }
                    linkField
                }
            } else {
                Text("Three references is the most. Remove one to add another.")
                    .font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.inkDim)
                    .padding(.horizontal, 4)
            }
            if let refusal = refs.refusal {
                HintLine(text: refusal, symbol: "exclamationmark.circle", color: Palette.needsText)
                    .padding(.horizontal, 4)
            }
        } footer: {
            PillButton(title: "Done", look: .main, wide: true) { dismiss() }
        }
        .photosPicker(isPresented: $choosingPhoto, selection: $picked, matching: .videos, preferredItemEncoding: .current)
        .onChange(of: picked) {
            guard let item = picked else { return }
            picked = nil
            Task { await load(item) }
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.movie, .audiovisualContent]) { result in
            guard case .success(let url) = result else { return }
            Task {
                let opened = url.startAccessingSecurityScopedResource()
                let pick = await MediaPrep.file(at: url)
                if opened { url.stopAccessingSecurityScopedResource() }
                refs.add(pick)
            }
        }
        .sheet(item: Binding(get: { taking.map(Taking.init) }, set: { taking = $0?.id })) { which in
            StudioTraitsSheet(refs: refs, id: which.id, format: format)
        }
        .onAppear { if let openTraits { taking = openTraits } }
    }

    private struct Taking: Identifiable { let id: String }

    private func load(_ item: PhotosPickerItem) async {
        guard let movie = try? await item.loadTransferable(type: PickedMovie.self) else {
            refs.refusal = "A video could not be read. If it is in iCloud, open it in Photos first."
            return
        }
        guard let url = movie.url else {
            refs.refusal = AttachmentRules.videoTooLarge("This video", size: movie.size)
            return
        }
        refs.add(await MediaPrep.movie(at: url, name: MediaNames.fresh("Video"), called: "This video"))
        try? FileManager.default.removeItem(at: url)
    }

    private var list: some View {
        VStack(spacing: 0) {
            ForEach(Array(refs.items.enumerated()), id: \.element.id) { index, item in
                if index > 0 { Palette.line.frame(height: 1) }
                row(item)
            }
        }
        .kCard(radius: 22)
    }

    private func row(_ item: StudioRef) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: item.isLink ? "arrow.up.right" : "play.rectangle")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Palette.goldText)
                    .frame(width: 40, height: 40)
                    .background(Palette.ink.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).font(KFont.ui(15.5, .medium)).foregroundStyle(Palette.ink)
                        .lineLimit(1).truncationMode(.middle)
                    state(item)
                }
                Spacer(minLength: 6)
                if item.phase.isLive {
                    PillButton(title: "Cancel") { refs.cancel(item.id) }
                } else {
                    Button {
                        Haptics.tap()
                        refs.remove(item.id)
                    } label: {
                        Image(systemName: "xmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.inkDim)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel("Remove \(item.title)")
                }
            }
            if item.phase.isLive {
                StudioBar(value: progress(item))
            }
            if item.isLink {
                note("A link is never opened or read. Add the video itself to use its style.")
            } else {
                if case .failed = item.phase { PillButton(title: "Try again") { refs.again(item.id) } }
                if item.phase == .cancelled { PillButton(title: "Read again") { refs.again(item.id) } }
                if item.phase == .ready, let range = item.rangeLine { note(range) }
                if item.phase == .ready, traitsOn, item.record?.reportId != nil {
                    PillButton(title: "What to take") { taking = item.id }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func progress(_ item: StudioRef) -> Double {
        if case .reading(let value) = item.phase { return value }
        return 0
    }

    @ViewBuilder private func state(_ item: StudioRef) -> some View {
        switch item.phase {
        case .waiting:
            if let sending = item.sending, sending > 0, sending < 1 {
                words("Adding \(Int((sending * 100).rounded()))%", Palette.inkDim)
            } else {
                words("Waiting to start", Palette.inkDim)
            }
        case .reading:
            words(item.readingLine, Palette.goldText)
        case .ready:
            if item.isLink {
                words("Context only", Palette.inkDim)
            } else if item.kept {
                words("Added on your desktop", Palette.inkDim)
            } else {
                marked("checkmark", item.record?.reused == true ? "Read before, kept" : "Read", Palette.success)
            }
        case .cancelled:
            words("Cancelled", Palette.inkDim)
        case .failed(let why):
            marked("exclamationmark.circle", why.isEmpty ? "Could not read this video" : why, Palette.danger)
        }
    }

    private func words(_ text: String, _ color: Color) -> some View {
        Text(text).font(KFont.ui(13.5, .medium, relativeTo: .footnote)).foregroundStyle(color).monospacedDigit()
    }

    private func marked(_ symbol: String, _ text: String, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
            Text(text).font(KFont.ui(13.5, .medium, relativeTo: .footnote)).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(color)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(KFont.ui(13.5, relativeTo: .footnote)).foregroundStyle(Palette.inkDim)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func source(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 14, weight: .medium))
                Text(title).font(KFont.ui(16, .medium))
            }
            .foregroundStyle(Palette.ink)
            .frame(maxWidth: .infinity, minHeight: 48)
            .kCard(radius: 24)
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle(scale: 0.97))
    }

    private var linkField: some View {
        HStack(spacing: 8) {
            TextField("Paste a link", text: $link)
                .font(KFont.ui(16))
                .foregroundStyle(Palette.ink)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .onSubmit { addLink() }
            PillButton(title: "Add") { addLink() }
        }
        .padding(.leading, 16)
        .padding(.trailing, 4)
        .padding(.vertical, 2)
        .kCard(radius: 24)
    }

    private func addLink() {
        if refs.addLink(link) { link = "" }
    }
}

/// A thin gold bar.
struct StudioBar: View {
    var value: Double

    var body: some View {
        GeometryReader { space in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.ink.opacity(0.14))
                Capsule().fill(Palette.gold).frame(width: space.size.width * min(max(value, 0), 1))
            }
        }
        .frame(height: 6)
        .animation(Motion.snappy, value: value)
        .accessibilityElement()
        .accessibilityValue("\(Int((value * 100).rounded())) percent")
    }
}

/// "What to take": each trait of a read video, with what it rests on, on or off.
struct StudioTraitsSheet: View {
    let refs: StudioReferences
    let id: String
    let format: String
    @Environment(\.dismiss) private var dismiss

    private static let names = [("colour", "Colour"), ("pacing", "Pacing"), ("camera", "Camera"),
                                ("transitions", "Transitions"), ("captions", "Captions"), ("sound", "Sound")]

    private var item: StudioRef? { refs.items.first { $0.id == id } }
    private var report: String? { item?.record?.reportId }

    var body: some View {
        StudioDrawer(title: "What to take", detail: "From \(item?.name ?? "this video"). Your own choices always win.") {
            StudioHeading(text: "Yours")
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(yours.enumerated()), id: \.offset) { index, line in
                    if index > 0 { Palette.line.frame(height: 1) }
                    HStack(spacing: 10) {
                        Image(systemName: "lock").font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.goldText)
                        Text(line).font(KFont.ui(15.5)).foregroundStyle(Palette.ink)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 48)
                }
            }
            .kCard(radius: 22)
            StudioHeading(text: "From this video")
            if let report, let traits = refs.traits[report] {
                VStack(spacing: 0) {
                    ForEach(Array(Self.names.enumerated()), id: \.element.0) { index, pair in
                        if index > 0 { Palette.line.frame(height: 1) }
                        row(pair.0, pair.1, traits[pair.0])
                    }
                }
                .kCard(radius: 22)
                if let cannot = refs.choices[report]?.cannotMatch, !cannot.isEmpty {
                    Text(cannot.joined(separator: " "))
                        .font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.inkDim)
                        .padding(.horizontal, 4)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if let refusal = refs.refusal {
                HintLine(text: refusal, symbol: "exclamationmark.circle", color: Palette.needsText)
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 120)
            }
        } footer: {
            PillButton(title: "Done", look: .main, wide: true) { dismiss() }
        }
        .task { if let report { await refs.loadTraits(report) } }
    }

    private var yours: [String] {
        let locked = report.flatMap { refs.choices[$0]?.locked } ?? []
        return [format] + locked.map { $0.capitalized }
    }

    private func row(_ key: String, _ name: String, _ trait: StudioTraitDTO?) -> some View {
        let unknown = trait == nil || trait?.basis == "unknown"
        let estimated = trait?.basis == "estimated"
        let on = !unknown && item?.traitsOn[key] != false
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(name).font(KFont.ui(15.5, .medium)).foregroundStyle(unknown ? Palette.inkFaint : Palette.ink)
                    Text("· \(unknown ? "Unknown" : estimated ? "Estimated" : "Measured")")
                        .font(KFont.ui(13, relativeTo: .footnote))
                        .foregroundStyle(estimated ? Palette.goldText : Palette.inkFaint)
                }
                line(key, unknown ? nil : trait?.summary)
            }
            Spacer(minLength: 6)
            Toggle(name, isOn: Binding(get: { on }, set: { refs.choose(id, trait: key, on: $0) }))
                .labelsHidden()
                .tint(Palette.gold)
                .disabled(unknown)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    /// One short line of numbers and labels about what would be carried over.
    @ViewBuilder private func line(_ key: String, _ summary: StudioTraitDTO.Summary?) -> some View {
        if let summary, key == "colour", let colours = summary.colours?.compactMap({ Color.studioHex($0) }), !colours.isEmpty {
            HStack(spacing: 5) {
                ForEach(Array(colours.enumerated()), id: \.offset) { _, colour in
                    Circle().fill(colour).frame(width: 14, height: 14)
                        .overlay(Circle().strokeBorder(Palette.lineStrong, lineWidth: 1))
                }
            }
            .accessibilityLabel("\(colours.count) main colours")
        } else {
            Text(Self.words(key, summary)).font(KFont.ui(13, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    static func words(_ key: String, _ summary: StudioTraitDTO.Summary?) -> String {
        guard let summary else { return "Nothing to read from this video" }
        func top(_ counts: [String: Double]?) -> String? {
            let names = (counts ?? [:]).sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(2)
                .map { $0.key.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ") }
            let joined = names.joined(separator: ", ")
            return joined.isEmpty ? nil : joined.prefix(1).uppercased() + joined.dropFirst()
        }
        switch key {
        case "pacing":
            if let seconds = summary.medianShotSeconds { return "A cut about every \(seconds.formatted(.number.precision(.fractionLength(0...1)))) seconds" }
            if let cuts = summary.shotsPerMinute { return "About \(Int(cuts.rounded())) shots a minute" }
            return "Its rhythm"
        case "camera": return top(summary.moves) ?? "Its camera moves"
        case "transitions": return top(summary.kinds) ?? "Its cuts and fades"
        case "captions":
            return summary.placement.map { "Near the \($0.replacingOccurrences(of: "_", with: " "))" } ?? "Where its captions sit"
        case "sound": return summary.loudnessDbfs.map { "Measured at \(Int($0.rounded())) dBFS" } ?? "Its loudness"
        default: return "Its main colours"
        }
    }
}

/// The "Style" drawer: Kairos chooses, the read video, your saved styles and the built-in ones.
struct StudioStyleSheet: View {
    @Binding var style: StudioStyle
    let packs: StudioPacksDTO?
    /// The read video a style can be taken from, when there is one.
    let reference: StudioRef?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        StudioDrawer(title: "Style") {
            VStack(spacing: 0) {
                choice("Kairos chooses", "A look that fits the idea", .auto)
                if let reference, let report = reference.record?.reportId {
                    Palette.line.frame(height: 1)
                    choice("From \(reference.name)", "Colour, pacing and captions", .reference(report: report, name: reference.name))
                }
            }
            .kCard(radius: 22)
            // A saved style can be used once its sample is approved.
            let saved = (packs?.packs ?? []).filter { $0.approvedVersion != nil }
            if !saved.isEmpty {
                StudioHeading(text: "Yours")
                grid(saved) { .saved(id: $0.id, version: $0.approvedVersion ?? 1, name: $0.name ?? "Saved style") }
            }
            if let builtIn = packs?.builtIn, !builtIn.isEmpty {
                StudioHeading(text: "Built in")
                grid(builtIn) { .builtIn(id: $0.id, name: $0.name ?? $0.id) }
            }
            Text("Make a new style on your desktop.")
                .font(KFont.ui(13.5, relativeTo: .footnote)).foregroundStyle(Palette.inkDim)
                .padding(.horizontal, 4)
        }
    }

    private func pick(_ value: StudioStyle) {
        Haptics.select()
        style = value
        dismiss()
    }

    private func choice(_ title: String, _ detail: String, _ value: StudioStyle) -> some View {
        Button { pick(value) } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(KFont.ui(15.5, .medium)).foregroundStyle(Palette.ink).lineLimit(1).truncationMode(.middle)
                    Text(detail).font(KFont.ui(13, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint)
                }
                Spacer(minLength: 0)
                if style == value {
                    Image(systemName: "checkmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.goldText)
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityAddTraits(style == value ? .isSelected : [])
    }

    private func grid(_ list: [StudioPacksDTO.Pack], value: @escaping (StudioPacksDTO.Pack) -> StudioStyle) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: 3), spacing: 14) {
            ForEach(list) { pack in
                let chosen = style == value(pack)
                Button { pick(value(pack)) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        swatch(pack.swatch)
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(chosen ? Palette.gold : Palette.line, lineWidth: chosen ? 2.5 : 1))
                        Text(pack.name ?? pack.id)
                            .font(KFont.ui(13.5, chosen ? .medium : .regular, relativeTo: .footnote))
                            .foregroundStyle(chosen ? Palette.ink : Palette.inkDim)
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle(scale: 0.96))
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
    }

    /// The style's two colours, split corner to corner.
    private func swatch(_ colours: [String]?) -> some View {
        let first = Color.studioHex(colours?.first) ?? Palette.surface2
        let second = Color.studioHex(colours?.last) ?? Palette.lineStrong
        return LinearGradient(stops: [.init(color: first, location: 0.5), .init(color: second, location: 0.5)],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
            .frame(height: 58)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
