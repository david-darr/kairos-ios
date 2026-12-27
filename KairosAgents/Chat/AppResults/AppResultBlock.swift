import SwiftUI
import UIKit

// One result is one view to its chat. SwiftUI works every part of a chat out again for each frame of a scroll, and each time
// a part comes or goes: with the pictures, players and buttons of forty results as parts of the chat itself, a scroll was
// late sixty times where words alone are late twice. In here they come and go without the chat being asked.

/// The line, pictures, videos, sounds and the menu of one result, or some of them.
struct AppResultBlock: UIViewRepresentable {
    let result: AppResult
    let parts: Set<AppResultPlan.Part>
    let live: Bool
    let chosen: String?
    let saving: Bool
    let files: AppResultFiles
    let thumbChat: String?
    /// For checks: near or far, whatever the screen says.
    let fixed: Bool?
    let act: (AppResultAct) -> Void

    private func content(_ context: Context) -> AppResultContent {
        let key = AppResultContent.Key(result: result, parts: parts, live: live, chosen: chosen, saving: saving,
                                       plain: context.environment.chatOpening?.plain == true || UserDefaults.standard.string(forKey: "kNo") == "pictures", thumbChat: thumbChat, fixed: UserDefaults.standard.string(forKey: "kNo") == "near" ? false : fixed,
                                       type: UIContentSizeCategory(context.environment.dynamicTypeSize))
        return AppResultContent(key: key, files: files, act: act)
    }

    func makeUIView(context: Context) -> AppResultBlockView { AppResultSpent.on("make") { AppResultBlockView(content(context)) } }

    func updateUIView(_ view: AppResultBlockView, context: Context) { AppResultSpent.on("update") { view.show(content(context)) } }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: AppResultBlockView, context: Context) -> CGSize? {
        let room = proposal.width.map { $0.isFinite ? $0 : AppResultSizes.widest } ?? 358
        let wide = max(120, min(room, AppResultSizes.widest))
        return AppResultSpent.on("size") { CGSize(width: wide, height: uiView.plan(content(context).key, wide).height) }
    }

    static func dismantleUIView(_ view: AppResultBlockView, coordinator: ()) { view.end() }
}

/// What a press in a result asks for.
enum AppResultAct {
    case choose(String), open(ChatFile), save(AppResult.Media), leave
}

struct AppResultContent {
    struct Key: Equatable {
        var result: AppResult
        var parts: Set<AppResultPlan.Part>
        var live: Bool
        var chosen: String?
        var saving: Bool
        /// The chat draws only words: it closed the app the last time it was opened.
        var plain: Bool
        var thumbChat: String?
        var fixed: Bool?
        var type: UIContentSizeCategory
    }

    var key: Key
    var files: AppResultFiles
    var act: (AppResultAct) -> Void
}

// MARK: - Where everything stands

/// The places of a result's parts. They are worked out from the record alone, so nothing moves when a picture comes.
struct AppResultPlan {
    enum Part: Hashable { case line, seen, bar, sounds, foot }

    enum Kind { case line, large, small(Int), video, empty, bar, sound, foot }

    struct Place {
        var id: String
        var kind: Kind
        var rect: CGRect
        var item: AppResult.Media?
    }

    static let gap: CGFloat = 10, foot: CGFloat = 44

    private(set) var places: [Place] = []
    private(set) var height: CGFloat = 0
    /// The large picture now, and all of them.
    private(set) var now: AppResult.Media?
    private(set) var pictures: [AppResult.Media] = []

    init(_ key: AppResultContent.Key, _ width: CGFloat) {
        let result = key.result, layout = result.layout
        var top: CGFloat = 0
        func row(_ tall: CGFloat) -> CGFloat {
            let y = height == 0 ? 0 : height + Self.gap
            height = y + tall
            return y
        }
        if key.parts.contains(.line) {
            let tall = AppResultLine.height(key.type)
            top = row(tall)
            places.append(Place(id: "line", kind: .line, rect: CGRect(x: 0, y: top, width: width, height: tall)))
        }
        if key.parts.contains(.seen) {
            pictures = layout.seen.filter { $0.kind == .image }
            if let now = pictures.first(where: { !$0.empty && $0.key == key.chosen }) ?? pictures.first(where: { !$0.empty }) ?? pictures.first {
                self.now = now
                let small = pictures.count > 1 ? pictures.count : 0
                let (size, rects) = AppResultSizes(shape: Self.shape(result, now), count: max(1, small), room: width).places(small)
                top = row(size.height)
                places.append(Place(id: "large", kind: now.empty ? .empty : .large, rect: rects[0].offsetBy(dx: 0, dy: top), item: now))
                for (index, item) in pictures.prefix(small).enumerated() {
                    places.append(Place(id: "small \(item.key)", kind: item.empty ? .empty : .small(index), rect: rects[index + 1].offsetBy(dx: 0, dy: top), item: item))
                }
            }
            for item in layout.seen where item.kind == .video {
                let tall = min(AppResultSizes.tallest, width / max(0.2, Self.shape(result, item) ?? 16.0 / 9)).rounded() + (item.empty ? 0 : AppResultVideo.controls)
                top = row(tall)
                places.append(Place(id: "video \(item.key)", kind: item.empty ? .empty : .video, rect: CGRect(x: 0, y: top, width: width, height: tall), item: item))
            }
        }
        if key.parts.contains(.bar), result.counted != nil {
            top = row(4)
            places.append(Place(id: "bar", kind: .bar, rect: CGRect(x: 0, y: top, width: width, height: 4)))
        }
        if key.parts.contains(.sounds) {
            for item in layout.sounds {
                top = row(AppResultSound.height)
                places.append(Place(id: "sound \(item.key)", kind: .sound, rect: CGRect(x: 0, y: top, width: width, height: AppResultSound.height), item: item))
            }
        }
        if key.parts.contains(.foot), let item = result.picked(key.chosen) {
            top = row(Self.foot)
            places.append(Place(id: "foot", kind: .foot, rect: CGRect(x: width - 44, y: top, width: 44, height: Self.foot), item: item))
        }
    }

    static func shape(_ result: AppResult, _ item: AppResult.Media) -> Double? { result.shape(item) ?? AppResultPicture.shapes[item.url] }
}

extension AppResult {
    /// What the menu is for: the one chosen, else the first picture, else the first that is not a file. Nothing while it runs.
    func picked(_ chosen: String?) -> Media? {
        guard state != .running else { return nil }
        let ready = readyMedia
        return ready.first { $0.key == chosen } ?? ready.first { $0.kind == .image } ?? ready.first { $0.kind != .file }
    }
}

// MARK: - The view

/// Something in a result that has to let go of what it holds when it goes.
@MainActor
protocol AppResultHolder: AnyObject {
    func leave()
}

final class AppResultBlockView: UIView {
    private var content: AppResultContent
    /// Within a screen of what is seen. Further away its pictures, videos, sounds and buttons are empty places: nothing is
    /// read, and no picture or player is held.
    private var near = false
    private var close = false
    private var wait: Task<Void, Never>?
    private var watch: AppResultWatch?
    private var kept: (width: CGFloat, plan: AppResultPlan)?
    private var views: [String: UIView] = [:]
    private let raised = CAShapeLayer(), low = CAShapeLayer()

    init(_ content: AppResultContent) {
        self.content = content
        super.init(frame: .zero)
        layer.addSublayer(raised)
        layer.addSublayer(low)
        registerForTraitChanges([UITraitUserInterfaceStyle.self, NeutralNightTrait.self]) { (view: AppResultBlockView, _: UITraitCollection) in view.repaint() }
        if content.key.fixed == true { near = true }
    }

    required init?(coder: NSCoder) { fatalError("Not made from a file") }

    func plan(_ key: AppResultContent.Key, _ width: CGFloat) -> AppResultPlan {
        if key == content.key, let kept, kept.width == width { return kept.plan }
        let plan = AppResultPlan(key, width)
        if key == content.key { kept = (width, plan) }
        return plan
    }

    func show(_ next: AppResultContent) {
        let changed = next.key != content.key
        content = next
        guard changed else { return }
        kept = nil
        setNeedsLayout()
    }

    // MARK: Near and far

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard content.key.fixed == nil else { return }
        guard window != nil else {
            watch?.remove(self)
            watch = nil
            return stands(false)
        }
        repaint()
        var above = superview
        while let one = above, !(one is UIScrollView) { above = one.superview }
        guard let list = above as? UIScrollView else { return stands(true) }
        watch = AppResultWatch.of(list)
        watch?.add(self)
    }

    /// Whether it stands within a screen of what is seen. Filled only once it stayed there a moment: what flies past in a fast
    /// scroll is neither fetched nor decoded.
    func stands(_ now: Bool) {
        guard now != close else { return }
        close = now
        wait?.cancel()
        wait = nil
        guard now else { return fill(false) }
        wait = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }
            self?.fill(true)
        }
    }

    private func fill(_ now: Bool) {
        guard near != now else { return }
        near = now
        if !now { AppResultSpent.on("drop") { drop { !["line", "bar"].contains($0) } } }
        arrange()
    }

    /// Its chat is gone.
    func end() {
        wait?.cancel()
        watch?.remove(self)
        watch = nil
        near = false
        drop { _ in true }
    }

    private func drop(_ gone: (String) -> Bool) {
        for (id, view) in views where gone(id) {
            (view as? AppResultHolder)?.leave()
            view.removeFromSuperview()
            views[id] = nil
        }
    }

    // MARK: Placing

    override func layoutSubviews() {
        super.layoutSubviews()
        arrange()
        watch?.look(self)
    }

    private func arrange() { AppResultSpent.on(near ? "arrange-near" : "arrange-far") { arranged() } }

    private func arranged() {
        guard bounds.width > 0 else { return }
        let plan = plan(content.key, bounds.width)
        let above = UIBezierPath(), under = UIBezierPath()
        var seen: Set<String> = []
        for place in plan.places {
            switch place.kind {
            case .line, .bar: break
            case .foot where !near: continue
            case .sound where !near:
                under.append(UIBezierPath(roundedRect: place.rect, cornerRadius: AppResultLook.corner))
                continue
            case _ where !near:
                above.append(UIBezierPath(roundedRect: place.rect, cornerRadius: AppResultLook.corner))
                continue
            default: break
            }
            // A place that was empty and is filled now is another view.
            var id = place.id
            if case .empty = place.kind { id += " empty" }
            seen.insert(id)
            let view = views[id] ?? made(place, id)
            view.frame = place.rect
            set(view, place, plan)
        }
        drop { !seen.contains($0) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        raised.path = above.cgPath
        low.path = under.cgPath
        CATransaction.commit()
    }

    private func made(_ place: AppResultPlan.Place, _ id: String) -> UIView {
        let view: UIView = switch place.kind {
        case .line: AppResultLine()
        case .bar: AppResultBar()
        case .large: AppResultPicture(side: AppResultSizes.tallest)
        case .small: AppResultPicture(side: 100)
        case .video: AppResultVideo(files: content.files)
        case .sound: AppResultSound(files: content.files)
        case .foot: AppResultFoot()
        case .empty: AppResultEmpty()
        }
        views[id] = view
        addSubview(view)
        return view
    }

    private func set(_ view: UIView, _ place: AppResultPlan.Place, _ plan: AppResultPlan) { AppResultSpent.on("set-" + String("\(place.kind)".prefix(5))) { setted(view, place, plan) } }

    private func setted(_ view: UIView, _ place: AppResultPlan.Place, _ plan: AppResultPlan) {
        let key = content.key, result = key.result
        switch (view, place.item) {
        case let (line as AppResultLine, _): line.show(result, live: key.live, near: near, type: key.type)
        case let (bar as AppResultBar, _): bar.part = result.counted?.part ?? 0
        case let (picture as AppResultPicture, item?):
            if case .small(let index) = place.kind {
                picture.accessibilityLabel = "Picture \(index + 1)\(item.name.isEmpty ? "" : ": \(item.name)")"
                picture.accessibilityTraits = item.key == plan.now?.key ? [.button, .selected] : .button
                picture.ring = item.key == plan.now?.key
                picture.act = { [weak self] in
                    Haptics.select()
                    self?.content.act(.choose(item.key))
                }
            } else {
                picture.accessibilityLabel = item.name.isEmpty ? "Picture" : item.name
                picture.accessibilityHint = "Opens it larger"
                picture.press = 0.985
                picture.act = { [weak self] in self?.content.act(.open(item.file)) }
                picture.learned = { [weak self] in self?.learn(item, $0) }
            }
            // The large one's file is read once for both.
            let twin = item.key == plan.now?.key && picture !== views["large"] ? views["large"] as? AppResultPicture : nil
            if !key.plain { picture.show(item, content.files, from: twin) }
        case let (video as AppResultVideo, item?):
            video.used = { [weak self] in self?.content.act(.choose(item.key)) }
            video.open = { [weak self] in self?.content.act(.open(item.file)) }
            video.learned = { [weak self] in self?.learn(item, $0) }
            video.show(item, type: key.type, chat: key.plain ? nil : key.thumbChat)
        case let (sound as AppResultSound, item?):
            sound.used = { [weak self] in self?.content.act(.choose(item.key)) }
            sound.show(item, type: key.type, plain: key.plain)
        case let (foot as AppResultFoot, item?):
            foot.show(result, saving: key.saving, save: { [weak self] in self?.content.act(.save(item)) }, leave: { [weak self] in self?.content.act(.leave) })
        default: break
        }
    }

    /// The shape of something whose size the app did not give, kept so that its place is right the next time too.
    private func learn(_ item: AppResult.Media, _ shape: Double) {
        guard content.key.result.shape(item) == nil, (0.2...5).contains(shape), AppResultPicture.shapes[item.url] != shape else { return }
        if AppResultPicture.shapes.count > 500 { AppResultPicture.shapes = [:] }
        AppResultPicture.shapes[item.url] = shape
        kept = nil
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    private func repaint() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        raised.fillColor = shade(Palette.surfaceRaised)
        low.fillColor = shade(Palette.surface)
        CATransaction.commit()
        for view in views.values { (view as? AppResultPart)?.paint() }
    }
}

/// Watches where the results of one chat stand. One for the whole chat, and it looks only when the chat has moved some way.
final class AppResultWatch {
    private static let all = NSMapTable<UIScrollView, AppResultWatch>.weakToStrongObjects()

    static func of(_ list: UIScrollView) -> AppResultWatch {
        if let known = all.object(forKey: list) { return known }
        let made = AppResultWatch(list)
        all.setObject(made, forKey: list)
        return made
    }

    private weak var list: UIScrollView?
    private let blocks = NSHashTable<AppResultBlockView>.weakObjects()
    private var watches: [NSKeyValueObservation] = []
    private var last = CGFloat.infinity
    private var asked = false

    private init(_ list: UIScrollView) {
        self.list = list
        watches = [
            list.observe(\.contentOffset) { @Sendable [weak self] _, _ in MainActor.assumeIsolated { self?.moved() } },
            list.observe(\.contentSize) { @Sendable [weak self] _, _ in MainActor.assumeIsolated { self?.soon() } },
        ]
    }

    func add(_ block: AppResultBlockView) {
        blocks.add(block)
        soon()
    }

    func remove(_ block: AppResultBlockView) {
        blocks.remove(block)
        guard blocks.allObjects.isEmpty else { return }
        watches = []
        if let list { Self.all.removeObject(forKey: list) }
    }

    private func moved() {
        guard let list, abs(list.contentOffset.y - last) > list.bounds.height / 8 else { return }
        look()
    }

    /// Once everything has its new place.
    private func soon() {
        guard !asked else { return }
        asked = true
        Task { [weak self] in
            self?.asked = false
            self?.look()
        }
    }

    private func look() {
        guard let list else { return }
        last = list.contentOffset.y
        AppResultSpent.on("look") { for block in blocks.allObjects { look(block) } }
    }

    func look(_ block: AppResultBlockView) {
        guard let list, block.window != nil, block.bounds.height > 0 else { return }
        let seen = list.bounds, place = block.convert(block.bounds, to: list)
        block.stands(place.maxY >= seen.minY - seen.height && place.minY <= seen.maxY + seen.height)
    }
}

// MARK: - Parts

extension UIView {
    /// A colour as it is now, for a layer.
    func shade(_ color: Color) -> CGColor { UIColor(color).resolvedColor(with: traitCollection).cgColor }
}

extension KFont {
    /// The same letters for a view that is not SwiftUI's, at the phone's text size.
    static func plain(_ size: CGFloat, _ weight: Weight = .regular, _ style: UIFont.TextStyle, _ type: UIContentSizeCategory, digits: Bool = false) -> UIFont {
        let name = switch weight {
        case .regular: "Jost-Regular"
        case .medium: "Jost-Medium"
        case .semibold: "Jost-SemiBold"
        }
        var font = UIFont(name: name, size: size) ?? .systemFont(ofSize: size)
        if digits {
            let even: [UIFontDescriptor.FeatureKey: Int] = [.type: kNumberSpacingType, .selector: kMonospacedNumbersSelector]
            font = UIFont(descriptor: font.fontDescriptor.addingAttributes([.featureSettings: [even]]), size: size)
        }
        return UIFontMetrics(forTextStyle: style).scaledFont(for: font, compatibleWith: UITraitCollection(preferredContentSizeCategory: type))
    }
}

/// A part with colours of its own in its layers.
class AppResultPart: UIView {
    func paint() {}

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { paint() }
    }

    func edge(_ corner: CGFloat, _ color: Color = Palette.line, _ wide: CGFloat = 1) {
        layer.cornerRadius = corner
        layer.cornerCurve = .continuous
        layer.borderWidth = wide
        layer.borderColor = shade(color)
    }
}

/// Something that can be pressed. Not a control: a scroll can begin on it.
class AppResultPress: AppResultPart {
    var act: (() -> Void)?
    var press: CGFloat = 0.95

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = .button
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
    }

    required init?(coder: NSCoder) { fatalError("Not made from a file") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // A pointer lifts what can be pressed; touch screens never show it.
        if window != nil, hoverStyle == nil, traitCollection.userInterfaceIdiom != .phone { hoverStyle = UIHoverStyle(effect: .highlight, shape: .rect(cornerRadius: AppResultLook.corner)) }
    }

    @objc private func tapped() { act?() }

    override func accessibilityActivate() -> Bool {
        act?()
        return act != nil
    }

    private func pressed(_ now: Bool) {
        UIView.animate(springDuration: 0.32, bounce: 0.18, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.transform = now ? CGAffineTransform(scaleX: self.press, y: self.press) : .identity
            self.alpha = now ? 0.85 : 1
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        pressed(true)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        pressed(false)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        pressed(false)
    }
}

/// A picture that can be pressed, in a box of 44 points.
final class AppResultSymbol: AppResultPress {
    private let picture = UIImageView()
    private var name = ""
    private let size: CGFloat

    init(size: CGFloat, color: Color = Palette.ink) {
        self.size = size
        super.init(frame: .zero)
        picture.contentMode = .center
        picture.tintColor = UIColor(color)
        addSubview(picture)
    }

    required init?(coder: NSCoder) { fatalError("Not made from a file") }

    func show(_ next: String) {
        guard next != name else { return }
        name = next
        picture.image = next.isEmpty ? nil : UIImage(systemName: next, withConfiguration: UIImage.SymbolConfiguration(pointSize: size, weight: .medium))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        picture.frame = bounds
    }
}

/// A picture of the result, decoded at the size it is shown and let go of when it is far from the screen.
final class AppResultPicture: AppResultPress, AppResultHolder {
    /// Shapes learned earlier, so a chat that is opened again does not move.
    static var shapes: [String: Double] = [:]
    #if DEBUG
    /// The pictures held now, for the checks.
    static var held = 0
    #endif

    /// Gold for the chosen small one, a quiet line for the others.
    var ring = false { didSet { if ring != oldValue { paint() } } }
    var learned: ((Double) -> Void)?

    /// The longest side it is shown at, in points.
    private let side: CGFloat
    private let picture = UIImageView()
    private var image: UIImage?
    private var asked = ""
    private var reading: Task<Void, Never>?

    init(side: CGFloat) {
        self.side = side
        super.init(frame: .zero)
        clipsToBounds = true
        backgroundColor = UIColor(Palette.surfaceRaised)
        picture.tintColor = UIColor(Palette.inkFaint)
        addSubview(picture)
    }

    required init?(coder: NSCoder) { fatalError("Not made from a file") }

    override func paint() { edge(AppResultLook.corner, ring ? Palette.gold : Palette.line, ring ? 2 : 1) }

    override func layoutSubviews() {
        super.layoutSubviews()
        picture.frame = bounds
    }

    /// `from`: the large picture of the same file, which this one is made from.
    func show(_ item: AppResult.Media, _ files: AppResultFiles, from twin: AppResultPicture? = nil) {
        guard asked != item.url else { return }
        asked = item.url
        reading?.cancel()
        let pixels = Int(side * (window?.traitCollection.displayScale ?? traitCollection.displayScale))
        reading = Task { [weak self] in
            do {
                var made: UIImage?
                if let twin, twin.asked == item.url {
                    await twin.reading?.value
                    if let large = twin.asked == item.url ? twin.image : nil {
                        made = await Task.detached(priority: .userInitiated) { AppResultSpent.on("copy") { ImageShrink.smaller(large, maxPixels: pixels) } }.value
                    }
                }
                if made == nil {
                    let url = try await files.url(item.file)
                    guard !Task.isCancelled else { return }
                    made = await Task.detached(priority: .userInitiated) { AppResultSpent.on("read") { ImageShrink.image(at: url, maxPixels: pixels) } }.value
                }
                guard !Task.isCancelled, let self else { return }
                AppResultSpent.on("hold") { self.hold(made) }
                if let size = made?.size, size.width > 0, size.height > 0, item.width == nil { self.learned?(Double(size.width / size.height)) }
            } catch {
                guard !Task.isCancelled else { return }
                self?.hold(nil)
            }
        }
    }

    func leave() {
        reading?.cancel()
        reading = nil
        asked = ""
        #if DEBUG
        if image != nil { Self.held -= 1 }
        #endif
        image = nil
        picture.image = nil
    }

    /// The picture, or the sign that it could not be read.
    private func hold(_ next: UIImage?) {
        #if DEBUG
        Self.held += (next == nil ? 0 : 1) - (image == nil ? 0 : 1)
        #endif
        image = next
        picture.contentMode = next == nil ? .center : .scaleAspectFill
        picture.image = next ?? UIImage(systemName: "photo", withConfiguration: UIImage.SymbolConfiguration(pointSize: 20))
    }
}

/// The place of something still on its way.
final class AppResultEmpty: AppResultPart {
    override func paint() {
        backgroundColor = UIColor(Palette.surface)
        edge(AppResultLook.corner)
    }
}

/// How far the app says it is.
final class AppResultBar: AppResultPart {
    private let gold = UIView()
    var part = 0.0 { didSet { if part != oldValue { setNeedsLayout() } } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(Palette.ink).withAlphaComponent(0.14)
        gold.backgroundColor = UIColor(Palette.gold)
        layer.cornerRadius = 2
        gold.layer.cornerRadius = 2
        addSubview(gold)
        isAccessibilityElement = true
        accessibilityLabel = "How far it is"
    }

    required init?(coder: NSCoder) { fatalError("Not made from a file") }

    override func layoutSubviews() {
        super.layoutSubviews()
        gold.frame = CGRect(x: 0, y: 0, width: bounds.width * part, height: bounds.height)
        accessibilityValue = "\(Int((part * 100).rounded())) percent"
    }
}

// MARK: The app line

/// The app's mark and name, the account, and on the right its state or what it cost.
final class AppResultLine: AppResultPart, AppResultHolder {
    static func height(_ type: UIContentSizeCategory) -> CGFloat { max(30, KFont.plain(16, .semibold, .body, type).lineHeight.rounded(.up)) }

    private let mark = AppResultMark(), name = UILabel(), account = UILabel(), words = UILabel()
    private var ring: AppResultRing?
    private var clock: Task<Void, Never>?
    private var counts: (from: Double, before: String)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = .staticText
        name.textColor = UIColor(Palette.ink)
        account.textColor = UIColor(Palette.inkDim)
        for view in [mark, name, account, words] { addSubview(view) }
    }

    required init?(coder: NSCoder) { fatalError("Not made from a file") }

    func show(_ result: AppResult, live: Bool, near: Bool, type: UIContentSizeCategory) {
        accessibilityLabel = result.lineLabel
        mark.show(result.app, result.appName)
        name.font = KFont.plain(16, .semibold, .body, type)
        name.text = result.appName
        account.font = KFont.plain(14, .regular, .footnote, type)
        account.text = result.app.account
        words.font = KFont.plain(14, .regular, .footnote, type, digits: true)
        words.textColor = UIColor(result.tone == .gold ? Palette.goldText : result.tone == .bad ? Palette.danger : Palette.inkDim)
        let working = result.line == .working, turns = working && result.counted?.words.isEmpty != false
        if turns, ring == nil {
            let made = AppResultRing()
            ring = made
            addSubview(made)
        } else if !turns {
            ring?.removeFromSuperview()
            ring = nil
        }
        ring?.turning = live && near
        clock?.cancel()
        clock = nil
        if working, live, let at = result.at {
            // Its words only when the app counts: "2 of 3 · 20 s", else the ring and the time.
            let before = result.counted.map { $0.words.isEmpty ? "" : $0.words + " · " } ?? ""
            tell(at, before)
            if near {
                clock = Task { [weak self] in
                    while !Task.isCancelled {
                        let past = Date().timeIntervalSince1970 - at
                        try? await Task.sleep(for: .seconds(max(0.05, past.rounded(.down) + 1 - past)))
                        guard !Task.isCancelled, let self else { return }
                        self.tell(at, before)
                    }
                }
            }
        } else {
            words.text = result.lineWords
        }
        setNeedsLayout()
    }

    private func tell(_ at: Double, _ before: String) {
        words.text = before + AppResult.elapsedWords(Date().timeIntervalSince1970 - at)
        setNeedsLayout()
    }

    func leave() {
        clock?.cancel()
        clock = nil
    }

    override func paint() {
        mark.paint()
        ring?.paint()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        AppResultSpent.on("line-layout") { placed() }
    }

    private func placed() {
        let tall = bounds.height, room = CGSize(width: 10_000, height: tall)
        func put(_ view: UIView, _ x: CGFloat, _ size: CGSize) {
            view.frame = CGRect(x: x, y: ((tall - size.height) / 2).rounded(), width: size.width, height: size.height)
        }
        func fit(_ label: UILabel) -> CGSize {
            guard label.text?.isEmpty == false else { return .zero }
            let size = label.sizeThatFits(room)
            return CGSize(width: size.width.rounded(.up), height: size.height.rounded(.up))
        }
        put(mark, 0, CGSize(width: 25, height: 25))
        var right = bounds.width
        let said = fit(words)
        right -= said.width
        put(words, right, said)
        if let ring {
            right -= 14 + (said.width > 0 ? 7 : 0)
            put(ring, right, CGSize(width: 14, height: 14))
        }
        right -= 17
        var size = fit(name)
        size.width = max(0, min(size.width, right - 34))
        put(name, 34, size)
        let next = 34 + size.width + 9
        size = fit(account)
        size.width = max(0, min(size.width, right - next))
        put(account, next, size)
    }
}

/// The app's logo on a white tile, or its first letter on its own colour.
final class AppResultMark: AppResultPart {
    private let logo = UIImageView(), letter = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        logo.contentMode = .scaleAspectFit
        letter.font = .systemFont(ofSize: 14, weight: .bold)
        letter.textAlignment = .center
        addSubview(logo)
        addSubview(letter)
    }

    required init?(coder: NSCoder) { fatalError("Not made from a file") }

    func show(_ app: AppResult.App, _ name: String) {
        let brand = BrandLogo.of(app.mark, app.product, name), back = app.color.flatMap(ConnectorMark.hex) ?? 0x26262B
        backgroundColor = brand == nil ? UIColor(hex: back) : .white
        logo.image = brand.flatMap { UIImage(named: $0.asset)?.withRenderingMode(.alwaysTemplate) }
        logo.tintColor = brand.map { UIColor(hex: $0.color) }
        letter.text = brand == nil ? String(name.prefix(1)).uppercased() : ""
        letter.textColor = Self.light(back) ? .black : .white
    }

    override func paint() { edge(7) }

    override func layoutSubviews() {
        super.layoutSubviews()
        logo.frame = bounds.insetBy(dx: 5, dy: 5)
        letter.frame = bounds
    }

    nonisolated static func light(_ hex: UInt32) -> Bool {
        let red = Double(hex >> 16 & 255), green = Double(hex >> 8 & 255), blue = Double(hex & 255)
        return red * 0.299 + green * 0.587 + blue * 0.114 > 160
    }
}

/// The ring of work going on. The system turns it, not the app, and with Reduce Motion it stands still.
final class AppResultRing: AppResultPart {
    private let track = CAShapeLayer(), arc = CAShapeLayer()
    /// On gold.
    private let dark: Bool
    var turning = false { didSet { if turning != oldValue { turn() } } }

    init(dark: Bool = false) {
        self.dark = dark
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        for one in [track, arc] {
            one.fillColor = nil
            one.lineCap = .round
            layer.addSublayer(one)
        }
        arc.strokeEnd = 0.25
        NotificationCenter.default.addObserver(self, selector: #selector(still), name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("Not made from a file") }

    override func paint() {
        arc.strokeColor = shade(dark ? Palette.onGold : Palette.gold)
        track.strokeColor = shade((dark ? Palette.onGold : Palette.ink).opacity(0.2))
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

    @objc private func still() { turn() }

    private func turn() {
        arc.removeAnimation(forKey: "turn")
        guard turning, window != nil, !UIAccessibility.isReduceMotionEnabled else { return }
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        turn.fromValue = 0
        turn.toValue = Double.pi * 2
        turn.duration = 1
        turn.repeatCount = .infinity
        turn.isRemovedOnCompletion = false
        arc.add(turn, forKey: "turn")
    }
}

// MARK: The menu

/// The round button under a result: Save, and the app's own page.
final class AppResultFoot: AppResultPart {
    private let button = UIButton(type: .system), round = UIView()
    private var ring: AppResultRing?

    override init(frame: CGRect) {
        super.init(frame: frame)
        round.isUserInteractionEnabled = false
        round.backgroundColor = UIColor(Palette.surface)
        round.layer.cornerRadius = 20
        round.layer.borderWidth = 1
        button.tintColor = UIColor(Palette.ink)
        button.showsMenuAsPrimaryAction = true
        addSubview(round)
        addSubview(button)
    }

    required init?(coder: NSCoder) { fatalError("Not made from a file") }

    override func paint() { round.layer.borderColor = shade(Palette.line) }

    func show(_ result: AppResult, saving: Bool, save: @escaping () -> Void, leave: @escaping () -> Void) {
        var rows = [UIAction(title: "Save", image: UIImage(systemName: "arrow.down.to.line")) { _ in save() }]
        if let host = result.link?.host() {
            rows.append(UIAction(title: "Open in \(result.appName)", subtitle: host, image: UIImage(systemName: "arrow.up.right.square")) { _ in leave() })
        }
        button.menu = UIMenu(children: rows)
        button.accessibilityLabel = "Save, or open in \(result.appName)"
        button.isEnabled = !saving
        button.setImage(saving ? nil : UIImage(systemName: "ellipsis", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold, scale: .medium)), for: .normal)
        if saving, ring == nil {
            let made = AppResultRing()
            made.turning = true
            ring = made
            addSubview(made)
            setNeedsLayout()
        } else if !saving {
            ring?.removeFromSuperview()
            ring = nil
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        button.frame = bounds
        round.frame = bounds.insetBy(dx: 2, dy: 2)
        ring?.frame = bounds.insetBy(dx: 14, dy: 14)
    }
}

/// What reading a result's pictures costs, for the measurements. Nothing outside a test build.
nonisolated enum AppResultSpent {
    #if DEBUG
    nonisolated(unsafe) private static var spent: [String: (times: Int, seconds: Double)] = [:]
    private static let lock = NSLock()

    static func on<T>(_ what: String, _ work: () -> T) -> T {
        let before = thread, made = work(), used = thread - before
        lock.withLock { spent[what, default: (0, 0)] = ((spent[what]?.times ?? 0) + 1, (spent[what]?.seconds ?? 0) + used) }
        return made
    }

    /// The processor time of the thread this is asked on.
    static var thread: Double {
        var now = timespec()
        clock_gettime(CLOCK_THREAD_CPUTIME_ID, &now)
        return Double(now.tv_sec) + Double(now.tv_nsec) / 1e9
    }

    /// "read 180:3.21,copy 60:0.12" since it was last asked.
    static func turn() -> String {
        lock.withLock {
            defer { spent = [:] }
            return spent.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.times):\(String(format: "%.2f", $0.value.seconds))" }.joined(separator: ",")
        }
    }
    #else
    @inline(__always) static func on<T>(_ what: String, _ work: () -> T) -> T { work() }
    #endif
}
