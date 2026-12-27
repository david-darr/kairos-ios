import SwiftUI
import UIKit

// What a connected app made, in the reply that asked for it (Designs/Chats/Connected apps, the P boards): the app line with
// its state or what it cost, what there is to know, then the pictures, videos, sounds and files. This part is for looking
// and saving: the buttons that send the chat something (Make another, Check, Try again) are not here yet.

enum AppResultLook {
    static let corner: CGFloat = 12
}

extension AppResult {
    /// What a reply shows of its records: nothing while the desktop has this off.
    static func seen(_ records: [AppResult]) -> [AppResult] {
        records.isEmpty || !DeskFeatures.shared.has(.appResults) ? [] : shown(records)
    }

    /// The files among them, for the chat's viewer and its list of files.
    static func files(_ records: [AppResult]) -> [ChatFile] { seen(records).flatMap { $0.readyMedia.map(\.file) } }
}

/// Every result of one reply, in the order of its calls.
struct AppResultList: View {
    let results: [AppResult]
    /// The reply is still being written here: its clock runs, and what changes is said aloud.
    let live: Bool
    let thumbChat: String?
    let open: (ChatFile) -> Void
    @State private var files: AppResultFiles

    init(results: [AppResult], live: Bool, thumbChat: String?, fetch: @escaping (ChatFile) async throws -> URL, open: @escaping (ChatFile) -> Void) {
        self.results = results
        self.live = live
        self.thumbChat = thumbChat
        self.open = open
        _files = State(initialValue: AppResultFiles(fetch: fetch))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if AppResultTrial.no == "cards" {
                ForEach(results) { _ in Palette.surfaceRaised.frame(height: 480) }
            } else {
                ForEach(results) { AppResultView(result: $0, live: live, files: files, thumbChat: thumbChat, open: open) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onDisappear { files.end() }
    }
}

struct AppResultView: View {
    let result: AppResult
    let live: Bool
    let files: AppResultFiles
    let thumbChat: String?
    let open: (ChatFile) -> Void

    @State private var chosen: String?
    /// Within a screen of what is seen. Further away its pictures, videos, sounds and buttons are empty places of the same
    /// size: nothing is read, no picture or player is held, and a long chat has little to work out while it scrolls.
    @State private var here = false
    /// For checks: near or far, whatever the screen says.
    private let fixed: Bool?
    /// The shapes of pictures whose size the app did not give, once they are here.
    @State private var shapes: [String: Double] = [:]
    @State private var sharing: AppResultShare?
    @State private var saving = false
    @State private var notice: String?
    /// How often it was asked to open the app's page. The question is only there once it was: SwiftUI works a dialog out
    /// again for every frame of a scroll, for each result of the chat.
    @State private var asked = 0

    private var near: Bool { ["near", "geometry"].contains(AppResultTrial.no) ? false : fixed ?? here }
    private var plays: Bool { near && AppResultTrial.no != "media" }

    init(result: AppResult, live: Bool, files: AppResultFiles, thumbChat: String?, open: @escaping (ChatFile) -> Void, fixed: Bool? = nil) {
        self.result = result
        self.live = live
        self.files = files
        self.thumbChat = thumbChat
        self.open = open
        self.fixed = fixed
    }

    var body: some View {
        let layout = result.layout
        let pictures = layout.seen.filter { $0.kind == .image }, videos = layout.seen.filter { $0.kind == .video }
        VStack(alignment: .leading, spacing: 10) {
            head
            if !pictures.isEmpty { seen(pictures) }
            ForEach(videos) { item in
                let shape = self.shape(item) ?? 16.0 / 9
                if item.empty {
                    AppResultFrame(shape: shape) { AppResultEmpty() }
                } else if plays {
                    AppResultVideo(item: item, shape: shape, files: files, thumbChat: thumbChat, open: open, learned: { learn(item, $0) }) { chosen = item.key }
                } else {
                    AppResultFrame(shape: shape, under: AppResultVideo.controls) { place(Palette.surfaceRaised) }
                }
            }
            if let bar = result.counted { AppResultBar(part: bar.part) }
            ForEach(layout.sounds) { item in
                if plays {
                    AppResultSound(item: item, files: files) { chosen = item.key }
                } else {
                    place(Palette.surface).frame(height: AppResultSound.height)
                }
            }
            ForEach(layout.rows) { row($0) }
            if let notice {
                Text(notice)
                    .font(KFont.ui(13, relativeTo: .footnote))
                    .foregroundStyle(Palette.inkFaint)
            }
            if result.state != .running, let picked {
                if near { foot(picked) } else { Color.clear.frame(height: Self.footHeight) }
            }
        }
        .frame(maxWidth: AppResultSizes.widest, alignment: .leading)
        .accessibilityElement(children: .contain)
        .appResultNear($here)
        .onChange(of: result.line) { before, _ in
            if live, let words = result.announcement(after: before) { AccessibilityNotification.Announcement(words).post() }
        }
        .sheet(item: $sharing) { FilesShareSheet(urls: [$0.url]).presentationDetents([.medium, .large]) }
        .background {
            if asked > 0 { AppResultAsk(asked: asked, host: result.link?.host() ?? "", app: result.appName) { leave() } }
        }
    }

    private static let footHeight: CGFloat = 44

    private func place(_ color: Color) -> some View { RoundedRectangle(cornerRadius: AppResultLook.corner, style: .continuous).fill(color).accessibilityHidden(true) }

    /// What the buttons are for: the one chosen, else the first picture, else the first that is not a file.
    private var picked: AppResult.Media? {
        let ready = result.readyMedia
        return ready.first { $0.key == chosen } ?? ready.first { $0.kind == .image } ?? ready.first { $0.kind != .file }
    }

    // MARK: The app line

    @ViewBuilder
    private var head: some View {
        if let text = result.cardText {
            VStack(alignment: .leading, spacing: 8) {
                line
                Text(verbatim: text)
                    .font(KFont.ui(16, relativeTo: .body))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(12)
                    .textSelection(.enabled)
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .kCard(radius: 14)
        } else {
            line
        }
    }

    private var line: some View {
        HStack(spacing: 9) {
            AppResultMark(app: result.app, name: result.appName)
            Text(verbatim: result.appName)
                .font(KFont.ui(16, .semibold, relativeTo: .body))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .layoutPriority(1)
            if !result.app.account.isEmpty {
                Text(verbatim: result.app.account)
                    .font(KFont.ui(14, relativeTo: .footnote))
                    .foregroundStyle(Palette.inkDim)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            state
        }
        .frame(minHeight: 30)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(result.lineLabel)
    }

    private var state: some View {
        HStack(spacing: 7) {
            if result.line == .working, result.counted?.words.isEmpty != false {
                AppResultRing(turning: live && near).frame(width: 14, height: 14)
            }
            if result.line == .working, live, let at = result.at {
                // Its words only when the app counts: "2 of 3 · 20 s", else the ring and the time.
                let counts = result.counted.map { $0.words.isEmpty ? "" : $0.words + " · " } ?? ""
                if near {
                    TimelineView(.periodic(from: Date(timeIntervalSince1970: at), by: 1)) { context in
                        Text(verbatim: counts + AppResult.elapsedWords(context.date.timeIntervalSince1970 - at))
                    }
                }
            } else if !result.lineWords.isEmpty {
                Text(verbatim: result.lineWords)
            }
        }
        .font(KFont.ui(14, relativeTo: .footnote).monospacedDigit())
        .foregroundStyle(result.tone == .gold ? Palette.goldText : result.tone == .bad ? Palette.danger : Palette.inkDim)
        .lineLimit(1)
        .fixedSize()
    }

    // MARK: Pictures

    private func shape(_ item: AppResult.Media) -> Double? { result.shape(item) ?? AppResultPicture.shapes[item.url] ?? shapes[item.url] }

    /// The shape of something whose size the app did not give, kept so that its place is right the next time too.
    private func learn(_ item: AppResult.Media, _ shape: Double) {
        guard result.shape(item) == nil, (0.2...5).contains(shape), self.shape(item) != shape else { return }
        if AppResultPicture.shapes.count > 500 { AppResultPicture.shapes = [:] }
        AppResultPicture.shapes[item.url] = shape
        shapes[item.url] = shape
    }

    /// One large, and the others small beside it. A small one is chosen by a tap, the large one opens the chat's viewer.
    @ViewBuilder
    private func seen(_ pictures: [AppResult.Media]) -> some View {
        let now = pictures.first { !$0.empty && $0.key == chosen } ?? pictures.first { !$0.empty } ?? pictures[0]
        if near {
            shown(pictures, now)
        } else {
            let small = pictures.count > 1 ? pictures.count : 0
            AppResultSeen(shape: shape(now), empty: small) { AppResultPlaces(shape: shape(now), small: small).fill(Palette.surfaceRaised) }
                .accessibilityHidden(true)
        }
    }

    private func shown(_ pictures: [AppResult.Media], _ now: AppResult.Media) -> some View {
        AppResultSeen(shape: shape(now)) {
            if now.empty {
                AppResultEmpty()
            } else {
                Button { open(now.file) } label: {
                    AppResultPicture(item: now, side: AppResultSizes.tallest, files: files) { learn(now, $0) }
                }
                .buttonStyle(PressStyle(scale: 0.985))
                .accessibilityLabel(now.name.isEmpty ? "Picture" : now.name)
                .accessibilityHint("Opens it larger")
            }
            if pictures.count > 1 {
                ForEach(Array(pictures.enumerated()), id: \.element.key) { index, item in
                    if item.empty {
                        AppResultEmpty()
                    } else {
                        Button {
                            Haptics.select()
                            chosen = item.key
                        } label: {
                            AppResultPicture(item: item, side: 100, files: files, ring: item.key == now.key) { _ in }
                        }
                        .buttonStyle(PressStyle())
                        .accessibilityLabel("Picture \(index + 1)\(item.name.isEmpty ? "" : ": \(item.name)")")
                        .accessibilityAddTraits(item.key == now.key ? .isSelected : [])
                    }
                }
            }
        }
    }

    // MARK: Files

    private func row(_ item: AppResult.Media) -> some View {
        HStack(spacing: 11) {
            Image(systemName: item.refused ? "exclamationmark.circle" : "doc")
                .font(.system(size: 17))
                .foregroundStyle(item.refused ? Palette.goldText : Palette.inkDim)
                .frame(width: 20)
                .accessibilityHidden(true)
            if item.ready {
                Button { open(item.file) } label: { words(item) }
                    .buttonStyle(PressStyle(scale: 0.985))
                    .accessibilityLabel("Open \(item.name), \(item.facts)")
                Button { save(item) } label: {
                    Image(systemName: "arrow.down.to.line")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Palette.inkDim)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .disabled(saving)
                .accessibilityLabel("Save \(item.name)")
            } else {
                words(item).accessibilityElement(children: .combine)
                if item.refused, result.link != nil {
                    Button { asked += 1 } label: {
                        Text(verbatim: "Open in \(result.appName)")
                            .font(KFont.ui(14, .medium, relativeTo: .footnote))
                            .foregroundStyle(Palette.ink)
                            .lineLimit(1)
                            .padding(.horizontal, 13)
                            .frame(height: 34)
                            .overlay(Capsule().strokeBorder(Palette.lineStrong, lineWidth: 1))
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    .padding(.trailing, 6)
                }
            }
        }
        .padding(.leading, 13)
        .padding(.trailing, 4)
        .padding(.vertical, 6)
        .frame(minHeight: 56)
        .kCard(radius: AppResultLook.corner)
    }

    private func words(_ item: AppResult.Media) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: item.name.isEmpty ? "File" : item.name)
                .font(KFont.ui(15.5, .medium, relativeTo: .subheadline))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .truncationMode(.middle)
            Text(verbatim: item.facts)
                .font(KFont.ui(14, relativeTo: .footnote))
                .foregroundStyle(Palette.inkDim)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    // MARK: Save, and the app itself

    private func foot(_ item: AppResult.Media) -> some View {
        HStack {
            Spacer()
            Menu {
                Button("Save", systemImage: "arrow.down.to.line") { save(item) }
                if let host = result.link?.host() {
                    Button { leave() } label: {
                        Text(verbatim: "Open in \(result.appName)")
                        Text(verbatim: host)
                        Image(systemName: "arrow.up.right.square")
                    }
                }
            } label: {
                ZStack {
                    Circle().fill(Palette.surface)
                    Circle().strokeBorder(Palette.line, lineWidth: 1)
                    if saving {
                        AppResultRing(turning: true).frame(width: 16, height: 16)
                    } else {
                        Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.ink)
                    }
                }
                .frame(width: 40, height: 40)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
            }
            .disabled(saving)
            .accessibilityLabel("Save, or open in \(result.appName)")
        }
        .frame(height: Self.footHeight)
    }

    private func save(_ item: AppResult.Media) {
        guard !saving else { return }
        saving = true
        notice = nil
        Task {
            do {
                sharing = AppResultShare(url: try await files.url(item.file))
            } catch is CancellationError {
            } catch {
                notice = error.plainWords
            }
            saving = false
        }
    }

    private func leave() {
        if let link = result.link { UIApplication.shared.open(link) }
    }
}

/// "Open pixel.example?", each time it is asked.
private struct AppResultAsk: View {
    let asked: Int
    let host: String
    let app: String
    let leave: () -> Void
    @State private var shown = false

    var body: some View {
        Color.clear
            .confirmationDialog("Open \(host)?", isPresented: $shown, titleVisibility: .visible) {
                Button("Open in \(app)") { leave() }
            }
            .onChange(of: asked, initial: true) { shown = true }
    }
}

private struct AppResultShare: Identifiable {
    let url: URL
    var id: String { url.path }
}

// MARK: - Parts

/// A picture of the result, decoded at the size it is shown and let go of when it is far from the screen.
struct AppResultPicture: View {
    let item: AppResult.Media
    /// The longest side it is shown at, in points.
    let side: CGFloat
    let files: AppResultFiles
    /// Gold for the chosen small one, a quiet line for the others.
    var ring = false
    let learned: (Double) -> Void

    /// Shapes learned earlier, so a chat that is opened again does not move.
    static var shapes: [String: Double] = [:]
    #if DEBUG
    /// The pictures held now, for the checks.
    static var held = 0
    #endif

    @State private var image: UIImage?
    @State private var shown = ""
    @State private var failed = false
    @Environment(\.chatOpening) private var opening
    @Environment(\.displayScale) private var scale

    var body: some View {
        Palette.surfaceRaised
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else if failed {
                    Image(systemName: "photo").font(.system(size: 20)).foregroundStyle(Palette.inkFaint)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: AppResultLook.corner, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: AppResultLook.corner, style: .continuous).strokeBorder(ring ? Palette.gold : Palette.line, lineWidth: ring ? 2 : 1))
            .contentShape(RoundedRectangle(cornerRadius: AppResultLook.corner, style: .continuous))
            .task(id: "\(item.url) \(opening?.plain == true)") { await read() }
            .onDisappear { hold(nil) }
    }

    private func read() async {
        guard AppResultTrial.no != "pictures", opening?.plain != true, image == nil || shown != item.url else { return }
        let reading = item.url, pixels = Int(side * scale)
        do {
            let url = try await files.url(item.file)
            guard !Task.isCancelled else { return }
            let made = await Task.detached(priority: .userInitiated) { ImageShrink.image(at: url, maxPixels: pixels) }.value
            guard !Task.isCancelled, reading == item.url else { return }
            hold(made)
            failed = made == nil
            shown = reading
            guard let size = made?.size, size.width > 0, size.height > 0, item.width == nil else { return }
            learned(Double(size.width / size.height))
        } catch {
            guard !Task.isCancelled, reading == item.url else { return }
            hold(nil)
            failed = true
        }
    }

    private func hold(_ next: UIImage?) {
        #if DEBUG
        Self.held += (next == nil ? 0 : 1) - (image == nil ? 0 : 1)
        #endif
        if next != nil { AppResultTrial.note("picture") }
        image = next
    }
}

/// The place of something still on its way.
struct AppResultEmpty: View {
    var body: some View {
        RoundedRectangle(cornerRadius: AppResultLook.corner, style: .continuous).fill(Palette.surface)
            .overlay(RoundedRectangle(cornerRadius: AppResultLook.corner, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
            .accessibilityHidden(true)
    }
}

/// How far the app says it is.
private struct AppResultBar: View {
    let part: Double

    var body: some View {
        GeometryReader { proxy in
            Capsule().fill(Palette.ink.opacity(0.14))
                .overlay(alignment: .leading) { Capsule().fill(Palette.gold).frame(width: proxy.size.width * part) }
        }
        .frame(height: 4)
        .accessibilityElement()
        .accessibilityLabel("How far it is")
        .accessibilityValue("\(Int((part * 100).rounded())) percent")
    }
}

/// The app's logo on a white tile, or its first letter on its own colour.
struct AppResultMark: View {
    let app: AppResult.App
    let name: String

    var body: some View {
        let logo = BrandLogo.of(app.mark, app.product, name)
        let back = app.color.flatMap(ConnectorMark.hex) ?? 0x26262B
        RoundedRectangle(cornerRadius: 7, style: .continuous).fill(logo == nil ? Color(hex: back) : Color.white)
            .overlay {
                if let logo {
                    Image(logo.asset).renderingMode(.template).resizable().scaledToFit().foregroundStyle(Color(hex: logo.color)).padding(5)
                } else {
                    Text(verbatim: String(name.prefix(1)).uppercased())
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Self.light(back) ? Color.black : Color.white)
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
            .frame(width: 25, height: 25)
            .accessibilityHidden(true)
    }

    nonisolated static func light(_ hex: UInt32) -> Bool {
        let red = Double(hex >> 16 & 255), green = Double(hex >> 8 & 255), blue = Double(hex & 255)
        return red * 0.299 + green * 0.587 + blue * 0.114 > 160
    }
}

/// The ring of work going on. The system turns it, not the app, and with Reduce Motion it stands still.
struct AppResultRing: UIViewRepresentable {
    let turning: Bool
    /// On gold.
    var dark = false
    @Environment(\.accessibilityReduceMotion) private var still

    final class Ring: UIView {
        private let track = CAShapeLayer(), arc = CAShapeLayer()
        var turning = false { didSet { if turning != oldValue { turn() } } }

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            isAccessibilityElement = false
            for one in [track, arc] {
                one.fillColor = nil
                one.lineCap = .round
                layer.addSublayer(one)
            }
            arc.strokeEnd = 0.25
        }

        required init?(coder: NSCoder) { fatalError("Not made from a file") }

        func paint(dark: Bool) {
            let ink = dark ? UIColor(Palette.onGold) : UIColor(Palette.gold)
            arc.strokeColor = ink.resolvedColor(with: traitCollection).cgColor
            track.strokeColor = (dark ? UIColor(Palette.onGold) : UIColor(Palette.ink)).withAlphaComponent(0.2).resolvedColor(with: traitCollection).cgColor
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            let line = max(1.5, bounds.width / 8)
            let path = UIBezierPath(arcCenter: CGPoint(x: bounds.midX, y: bounds.midY), radius: max(1, (bounds.width - line) / 2),
                                    startAngle: -.pi / 2, endAngle: .pi * 1.5, clockwise: true).cgPath
            for one in [track, arc] {
                one.frame = bounds
                one.path = path
                one.lineWidth = line
            }
        }

        /// A layer's animation is dropped when its window or the app goes away: put on again when it is back.
        override func didMoveToWindow() {
            super.didMoveToWindow()
            turn()
        }

        private func turn() {
            arc.removeAnimation(forKey: "turn")
            guard turning, window != nil else { return }
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            turn.fromValue = 0
            turn.toValue = Double.pi * 2
            turn.duration = 1
            turn.repeatCount = .infinity
            turn.isRemovedOnCompletion = false
            arc.add(turn, forKey: "turn")
        }
    }

    func makeUIView(context: Context) -> Ring { Ring() }

    func updateUIView(_ ring: Ring, context: Context) {
        ring.paint(dark: dark)
        ring.turning = turning && !still
    }
}

// MARK: - Placing

/// The large picture first, then the small ones: beside it while they fit its height, else in rows under it.
struct AppResultSeen: Layout {
    var shape: Double?
    /// How many small ones there are, when a single view stands for all of them.
    var empty: Int?

    private func places(_ width: CGFloat?, _ subviews: Subviews) -> (size: CGSize, rects: [CGRect]) {
        let small = empty ?? subviews.count - 1
        return AppResultSizes(shape: shape, count: max(1, small), room: width.map { $0.isFinite ? $0 : AppResultSizes.widest } ?? 358).places(small)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { places(proposal.width, subviews).size }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let places = places(proposal.width, subviews)
        for (view, rect) in zip(subviews, empty == nil ? places.rects : [CGRect(origin: .zero, size: places.size)]) {
            view.place(at: CGPoint(x: bounds.minX + rect.minX, y: bounds.minY + rect.minY), proposal: ProposedViewSize(rect.size))
        }
    }
}

/// The places of pictures far from the screen, as one drawing: exactly where the pictures stand once they are near.
nonisolated private struct AppResultPlaces: Shape {
    let shape: Double?
    let small: Int

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for place in AppResultSizes(shape: shape, count: max(1, small), room: rect.width).places(small).rects {
            path.addRoundedRect(in: place, cornerSize: CGSize(width: 12, height: 12), style: .continuous)
        }
        return path
    }
}

/// As wide as there is room, and as tall as its shape makes it, up to the tallest a result stands.
struct AppResultFrame: Layout {
    var shape: Double
    /// What stands under it, in the same box: a video's controls.
    var under: CGFloat = 0

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let wide = min(AppResultSizes.widest, proposal.width.map { $0.isFinite ? $0 : AppResultSizes.widest } ?? 358)
        return CGSize(width: wide, height: min(AppResultSizes.tallest, wide / max(0.2, shape)).rounded() + under)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for view in subviews { view.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size)) }
    }
}

extension View {
    /// Whether this is within a screen's height of what the chat shows, while the chat itself is shown. Told only when that
    /// changes, and only once it stayed there a moment: what flies past in a fast scroll is neither fetched nor decoded.
    @ViewBuilder
    func appResultNear(_ near: Binding<Bool>) -> some View {
        if AppResultTrial.no == "geometry" { self } else { modifier(AppResultNear(near: near)) }
    }
}

private struct AppResultNear: ViewModifier {
    @Binding var near: Bool
    @State private var close = false
    @State private var here = false

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: Bool.self) { proxy in
                guard let seen = proxy.bounds(of: .scrollView(axis: .vertical)) else { return true }
                return proxy.size.height >= seen.minY - seen.height && 0 <= seen.maxY + seen.height
            } action: { close = $0 }
            .onAppear { here = true }
            .onDisappear { here = false }
            .onChange(of: close && here) { _, now in
                if !now {
                    if near { AppResultTrial.note("out") }
                    near = false
                }
            }
            .task(id: close && here) {
                guard close, here, !near else { return }
                try? await Task.sleep(for: .milliseconds(100))
                if AppResultTrial.no == "rush" { await AppResultTurn.next() }
                if !Task.isCancelled {
                    AppResultTrial.note("in")
                    near = true
                }
            }
    }
}

/// Trial only, never merged: one part switched off (`-kNo near|pictures|media`, or `rush` for the repair), and what happened between two frames.
@MainActor
enum AppResultTrial {
    static let no = UserDefaults.standard.string(forKey: "kNo") ?? ""
    static var now: [String: Int] = [:]
    static func note(_ what: String) { now[what, default: 0] += 1 }
}

/// How fast the chat moves, in points a second.
@MainActor
enum ChatPace {
    private static var place = 0.0, at = 0.0, pace = 0.0

    static func moved(to next: Double) {
        let now = CACurrentMediaTime(), gone = now - at
        if gone > 0.001 {
            pace = gone < 0.25 ? abs(next - place) / gone : 0
            (place, at) = (next, now)
        }
    }

    static var slow: Bool { CACurrentMediaTime() - at > 0.12 || pace < 900 }
}

/// One card after the other, and none while the chat flies past.
@MainActor
enum AppResultTurn {
    private static var last = 0.0

    static func next() async {
        while !Task.isCancelled {
            let now = CACurrentMediaTime()
            if ChatPace.slow, now - last >= 0.05 { last = now; return }
            try? await Task.sleep(for: .milliseconds(30))
        }
    }
}
