import SwiftUI
import ImageIO

// The drawing behind a new chat's words in the Ink look (Designs/Colours, pictures 22 and 25): the desktop's own nine tall pictures, grey
// on black or on white. Only the lines are kept, as one tone with a strength, so the calm part is the page's own ground. It is made once,
// away from the main thread, stands still, and is let go when the chat begins.

enum InkScene: String, CaseIterable, Identifiable {
    case nightWatch = "night-watch", sanctuary, citadel, crossing, ascent

    nonisolated var id: String { rawValue }

    var title: String {
        switch self {
        case .nightWatch: "Night Watch"
        case .sanctuary: "Sanctuary"
        case .citadel: "Citadel"
        case .crossing: "Crossing"
        case .ascent: "Ascent"
        }
    }

    static let key = "inkScene"

    /// Ascent has a light picture only.
    static func offered(light: Bool) -> [InkScene] { allCases.filter { light || $0 != .ascent } }

    /// What shows: the person's choice, and until there is one Night Watch in the dark and Sanctuary in the light, as on the desktop.
    static func shown(_ choice: String?, light: Bool) -> InkScene {
        if let one = choice.flatMap(InkScene.init(rawValue:)), offered(light: light).contains(one) { return one }
        return light ? .sanctuary : .nightWatch
    }

    func file(light: Bool) -> URL? { Bundle.main.url(forResource: "scene-" + rawValue + (light ? "-light" : ""), withExtension: "webp") }

    /// The strongest line stops at 70 percent of black or white, as on the desktop (homeScenes.js, INK_SOFTEN): words stay readable.
    nonisolated static let strongest = 0.7

    /// The dark Night Watch file cuts its moon straight off 16 percent down, where the desktop's page has a bar over it. Here nothing
    /// covers that place, so the moon comes up out of the dark instead.
    static func rises(_ scene: InkScene, light: Bool) -> ClosedRange<Double>? { scene == .nightWatch && !light ? 0.155...0.255 : nil }

    /// Only the lines of a grey picture: its ground becomes clear.
    nonisolated static func lines(_ url: URL, light: Bool, rises: ClosedRange<Double>? = nil) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let grey = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let width = grey.width, height = grey.height, count = width * height
        var values = [UInt8](repeating: light ? 255 : 0, count: count)
        let drawn = values.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(grey, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        // The last few steps beside the ground are the file's own noise, not lines.
        let strength = (0...255).map { value in UInt8((Double(max(0, (light ? 255 - value : value) - 3)) * 255 / 252 * strongest).rounded()) }
        let lastRow = Int((rises?.upperBound ?? 0) * Double(height))
        var pixels = [UInt8](repeating: 0, count: count * 4)
        values.withUnsafeBufferPointer { from in
            pixels.withUnsafeMutableBufferPointer { to in
                strength.withUnsafeBufferPointer { strength in
                    for at in 0..<count {
                        var alpha = strength[Int(from[at])]
                        if alpha == 0 { continue }
                        if let rises, at / width <= lastRow {
                            let part = min(1, max(0, (Double(at / width) / Double(height) - rises.lowerBound) / (rises.upperBound - rises.lowerBound)))
                            alpha = UInt8(Double(alpha) * part * part * (3 - 2 * part))
                        }
                        // White lines carry their strength in the colour too (premultiplied); black ones only in the alpha.
                        if !light { to[at * 4] = alpha; to[at * 4 + 1] = alpha; to[at * 4 + 2] = alpha }
                        to[at * 4 + 3] = alpha
                    }
                }
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil,
                       shouldInterpolate: true, intent: .defaultIntent)
    }

    /// Whether drawings show at all: in the Ink look, on a phone, and once the desktop has them switched on.
    static func shows(ink: Bool) -> Bool {
        #if DEBUG
        if ink, UserDefaults.standard.string(forKey: "kInkScene") != nil { return true }
        #endif
        return ink && !Device.isPad && DeskFeatures.shared.has(.inkScenes)
    }

    static var forced: String? {
        #if DEBUG
        return UserDefaults.standard.string(forKey: "kInkScene")
        #else
        return nil
        #endif
    }
}

extension InkScene {
    /// The dots' own strength over the page: the desktop's .42 in the light; in the dark more, where .42 was hardly seen on a phone.
    nonisolated static func dotsStrength(light: Bool) -> Double { light ? 0.42 : 0.6 }
    /// What is left of the middle wash where the greeting ends.
    nonisolated static let washEdge = 0.2
    /// The soft wash of the ground behind the words, and over the whole picture.
    nonisolated static let washMiddle = 0.6, washAll = 0.16
    nonisolated private static let bayer: [Double] = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5].map { Double($0) / 16 + 1.0 / 32 }

    /// The drawing as round dots, the desktop's rule (dither.js, homeScenes.js inkDots): a 4 point cell, a 4x4 ordered dither, ten tones
    /// of the look's line tone over the ground, and the drawing's empty part left empty. `lines` is what `lines(_:light:rises:)` made;
    /// it covers a page of `page` points as before, the helmet 27 percent down.
    nonisolated static func dots(_ lines: CGImage, light: Bool, page: CGSize, scale: CGFloat) -> CGImage? {
        let cell = max(2, Int((4 * scale).rounded()))
        let wide = Int((page.width * scale / CGFloat(cell)).rounded(.up)), tall = Int((page.height * scale / CGFloat(cell)).rounded(.up))
        guard wide > 0, tall > 0, let small = CGContext(data: nil, width: wide, height: tall, bitsPerComponent: 8, bytesPerRow: wide * 4,
                                                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let cover = max(CGFloat(wide) / CGFloat(lines.width), CGFloat(tall) / CGFloat(lines.height))
        let size = CGSize(width: CGFloat(lines.width) * cover, height: CGFloat(lines.height) * cover)
        small.interpolationQuality = .high
        // A bitmap counts from the bottom.
        small.draw(lines, in: CGRect(x: (CGFloat(wide) - size.width) / 2, y: CGFloat(tall) - (CGFloat(tall) - size.height) * 0.27 - size.height,
                                     width: size.width, height: size.height))
        guard let data = small.data, let out = CGContext(data: nil, width: wide * cell, height: tall * cell, bitsPerComponent: 8, bytesPerRow: 0,
                                                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let pixels = data.bindMemory(to: UInt8.self, capacity: wide * tall * 4)
        let tone: CGFloat = light ? 20.0 / 255 : 1, side = CGFloat(cell), radius = 0.4 * side
        for y in 0..<tall {
            for x in 0..<wide {
                let strength = min(1, Double(pixels[(y * wide + x) * 4 + 3]) / 255 / strongest)
                let off = max(0, strength - 0.06) / 0.94   // the share of grey a drawing's grain has on its empty part
                let t = bayer[(y % 4) * 4 + (x % 4)]
                // In the light look the calm end is white, so the same threshold counts from the other side.
                let shown = light ? 1 - (((1 - off) * 9 + t).rounded(.down) / 9) : (off * 9 + t).rounded(.down) / 9
                if shown <= 0 { continue }
                let at = CGRect(x: CGFloat(x * cell), y: CGFloat((tall - 1 - y) * cell), width: side, height: side)
                let gap = light ? shown + (1 - shown) * 0.12 : shown * 0.88
                out.setFillColor(red: tone, green: tone, blue: tone, alpha: CGFloat(gap))
                out.setBlendMode(.copy)
                out.fill(at)
                out.setFillColor(red: tone, green: tone, blue: tone, alpha: CGFloat(shown))
                out.fillEllipse(in: at.insetBy(dx: side / 2 - radius, dy: side / 2 - radius))
            }
        }
        return out.makeImage()
    }
}

/// The drawing under a new chat. It reads the chat by itself, so the chat's own page is not drawn again for it.
struct NewChatDrawing: View {
    let chat: ModelChatState
    @Environment(\.inkLook) private var ink
    @Environment(\.colorScheme) private var scheme
    @AppStorage(InkScene.key) private var choice = ""

    var body: some View {
        ZStack {
            if chat.id == nil, chat.showsEmptyState, InkScene.shows(ink: ink) {
                InkDrawing(scene: InkScene.shown(InkScene.forced ?? choice, light: scheme == .light), light: scheme == .light)
                    .transition(.opacity)
            }
        }
        .animation(Motion.gentle, value: chat.showsEmptyState)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct InkDrawing: View {
    let scene: InkScene
    let light: Bool
    @Environment(\.displayScale) private var scale
    @State private var picture: CGImage?

    private struct Ask: Equatable { let scene: InkScene; let light: Bool; let size: CGSize; let scale: CGFloat }

    var body: some View {
        GeometryReader { page in
            ZStack(alignment: .topLeading) {
                Color.clear
                if let picture {
                    // Drawn at the screen's own pixels and never resized: a resized dot grid shimmers.
                    Image(decorative: picture, scale: scale)
                        .opacity(InkScene.dotsStrength(light: light))
                        .transition(.opacity)
                    Palette.ground.opacity(InkScene.washAll)
                    EllipticalGradient(stops: [.init(color: Palette.ground.opacity(InkScene.washMiddle), location: 0),
                                               .init(color: Palette.ground.opacity(0.35), location: 0.6), .init(color: Palette.ground.opacity(0), location: 1)],
                                       center: UnitPoint(x: 0.5, y: 0.38), endRadiusFraction: 0.5)
                }
            }
            .frame(width: page.size.width, height: page.size.height, alignment: .topLeading)
            .task(id: Ask(scene: scene, light: light, size: page.size, scale: scale)) {
                guard let url = scene.file(light: light) else { picture = nil; return }
                let light = light, rises = InkScene.rises(scene, light: light), size = page.size, scale = scale
                let made = await Task.detached(priority: .userInitiated) {
                    InkScene.lines(url, light: light, rises: rises).flatMap { InkScene.dots($0, light: light, page: size, scale: scale) }
                }.value
                guard !Task.isCancelled else { return }
                withAnimation(Motion.gentle) { picture = made }
            }
        }
        .clipped()
        .ignoresSafeArea()
    }
}

nonisolated enum InkSceneChecks {
    private static func expect(_ holds: Bool, _ what: String) throws { if !holds { throw SampleMismatch(what) } }

    /// How far two colours stand apart (1 to 21), the first laid over the second at its own strength.
    private static func contrast(_ front: Color, on back: Color) -> Double {
        func parts(_ color: Color) -> [Double] {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
            return [r, g, b, a].map { Double($0) }
        }
        func light(_ rgb: [Double]) -> Double {
            let line = rgb.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * line[0] + 0.7152 * line[1] + 0.0722 * line[2]
        }
        let top = parts(front), under = parts(back)
        let laid = (0..<3).map { top[$0] * top[3] + under[$0] * (1 - top[3]) }
        let one = light(laid), two = light(Array(under.prefix(3)))
        return (max(one, two) + 0.05) / (min(one, two) + 0.05)
    }

    static let all: [DecodeCheck] = [
        DecodeCheck("look.island") {
            let before = NativeSettings.inkLook
            defer { NativeSettings.inkLook = before }
            NativeSettings.inkLook = false
            let warm = [IslandInk.gold, IslandInk.card, IslandInk.cream]
            try expect(warm == [Color(hex: 0xE2B154), Color(hex: 0x1F1813), Color(hex: 0xF2E8D8)], "the warm looks changed")
            NativeSettings.inkLook = true
            try expect(IslandInk.gold == Color(hex: 0xEFE9DB) && IslandInk.card == Color(hex: 0x0B0D11), "Ink does not reach the island")
            try expect(IslandInk.needs == Color(hex: 0xE2B154), "what waits for the person is not amber")
            for (name, color) in [("words", IslandInk.cream), ("dim words", IslandInk.dim), ("faint words", IslandInk.faint), ("ivory", IslandInk.gold), ("amber", IslandInk.needs)] {
                let far = contrast(color, on: IslandInk.card)
                try expect(far >= 4.5, "\(name) on the card: only \(far)")
            }
            return "ivory works, amber waits, every word reads"
        },
        DecodeCheck("look.scenes") { try MainActor.assumeIsolated {
            for light in [false, true] {
                for scene in InkScene.offered(light: light) {
                    guard let url = scene.file(light: light), let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                          let has = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { throw SampleMismatch("\(scene.title) is missing") }
                    try expect(has[kCGImagePropertyPixelWidth] as? Int == 900 && has[kCGImagePropertyPixelHeight] as? Int == 1950, "\(scene.title) has another size")
                }
                guard let url = InkScene.shown(nil, light: light).file(light: light), let lines = InkScene.lines(url, light: light),
                      let data = lines.dataProvider?.data as Data? else { throw SampleMismatch("the lines could not be made") }
                let strengths = stride(from: 3, to: data.count, by: 4 * 97).map { data[$0] }
                try expect(data[3] == 0, "the calm part is not clear")
                try expect((strengths.max() ?? 0) <= 179 && (strengths.max() ?? 0) > 60, "the strongest line is \(strengths.max() ?? 0) of 255")
            }
            // The moon's first rows (16 percent down) are hardly there, and it is whole by the helmet.
            guard let url = InkScene.nightWatch.file(light: false),
                  let whole = InkScene.lines(url, light: false)?.dataProvider?.data as Data?,
                  let risen = InkScene.lines(url, light: false, rises: InkScene.rises(.nightWatch, light: false))?.dataProvider?.data as Data? else { throw SampleMismatch("Night Watch") }
            func moon(_ data: Data, _ down: Double) -> Int {
                let row = Int(down * 1950) * 900
                return stride(from: 250, to: 360, by: 5).reduce(0) { $0 + Int(data[(row + $1) * 4 + 3]) } / 22
            }
            try expect(moon(whole, 0.18) > 30 && moon(risen, 0.18) < moon(whole, 0.18) / 3, "the moon is cut off: \(moon(risen, 0.18)) of \(moon(whole, 0.18))")
            try expect(moon(risen, 0.26) == moon(whole, 0.26), "the drawing itself is weaker")
            return "nine drawings, only their lines, none stronger than 70 percent"
        } },
        DecodeCheck("look.dots") { try MainActor.assumeIsolated {
            for light in [false, true] {
                guard let url = InkScene.shown(nil, light: light).file(light: light), let lines = InkScene.lines(url, light: light),
                      let dots = InkScene.dots(lines, light: light, page: CGSize(width: 390, height: 844), scale: 3),
                      let data = dots.dataProvider?.data as Data? else { throw SampleMismatch("the dots could not be made") }
                try expect(dots.width == 1176 && dots.height == 2532, "cells of \(dots.width) by \(dots.height) pixels")
                let alphas = stride(from: 3, to: data.count, by: 4 * 101).map { data[$0] }
                try expect(data[3] == 0 && alphas.contains(0), "the calm part is not left empty")
                try expect((alphas.max() ?? 0) > 100, "no dot is strong")
                // The greeting reads even where a full dot lies behind its ends, where the wash is thinnest.
                let style = UITraitCollection(userInterfaceStyle: light ? .light : .dark).modifyingTraits { $0[InkTrait.self] = true }
                func rgb(_ color: Color) -> [Double] {
                    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                    UIColor(color).resolvedColor(with: style).getRed(&r, green: &g, blue: &b, alpha: &a)
                    return [r, g, b].map { Double($0) }
                }
                let ground = rgb(Palette.ground), line = light ? 20.0 / 255 : 1
                let over = InkScene.dotsStrength(light: light) * (1 - InkScene.washAll) * (1 - InkScene.washEdge)
                let behind = ground.map { $0 + (line - $0) * over }
                func lightness(_ c: [Double]) -> Double {
                    let v = c.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
                    return 0.2126 * v[0] + 0.7152 * v[1] + 0.0722 * v[2]
                }
                let words = lightness(rgb(Palette.ink)), under = lightness(behind)
                let apart = (max(words, under) + 0.05) / (min(words, under) + 0.05)
                try expect(apart >= 4.5, "the greeting over a dot: only \(apart)")
            }
            return "4 point dots, the calm part empty, the greeting reads"
        } },
        DecodeCheck("look.scene-choice") { try MainActor.assumeIsolated {
            try expect(InkScene.shown(nil, light: false) == .nightWatch && InkScene.shown("", light: true) == .sanctuary, "the first drawing is another")
            try expect(InkScene.shown("ascent", light: true) == .ascent && InkScene.shown("ascent", light: false) == .nightWatch, "Ascent has no dark picture")
            try expect(InkScene.shown("later", light: false) == .nightWatch, "an unknown choice")
            try expect(!InkScene.shows(ink: false) && AppLook.offered(now: .night, ink: false) == [.night, .light, .black, .system], "Ink shows before the desktop has it")
            try expect(AppLook.offered(now: .night, ink: true).contains(.ink) && AppLook.offered(now: .ink, ink: false).contains(.ink), "Ink is not offered")
            return "Night Watch, Sanctuary, and the person's own choice"
        } },
        DecodeCheck("look.ink-as-standard") { try MainActor.assumeIsolated {
            try expect(AppLook.standsInk(saved: .night, picked: false, desk: true), "nothing picked is not Ink")
            try expect(!AppLook.standsInk(saved: .night, picked: true, desk: true) && !AppLook.standsInk(saved: .light, picked: false, desk: true)
                       && !AppLook.standsInk(saved: .black, picked: false, desk: true) && !AppLook.standsInk(saved: .night, picked: false, desk: false), "a picked or saved look is replaced")
            let account = "check-look"
            DeskFeatures.shared.keepLook(["ink_look", "call_quick_turns"], account: account)
            try expect(DeskFeatures.kept(account) == ["ink_look"], "the answer is not kept")
            DeskFeatures.shared.keepLook([], account: account)
            try expect(DeskFeatures.kept(account).isEmpty, "a desktop without it does not turn it off")
            DeskFeatures.shared.keepLook(Array(DeskFeatures.kept(SearchLiveModel.accountKey)), account: SearchLiveModel.accountKey)   // as it was
            return "Ink stands in only for a look nobody picked, and the desktop's last answer is kept"
        } },
    ]
}
