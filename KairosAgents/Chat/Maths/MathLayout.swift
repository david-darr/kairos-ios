import CoreText
import Foundation
import UIKit

// Maths in a reply, part 3: setting it. Each piece becomes a box with a width and heights above and below the line; the
// rules are TeX's, with the distances the font gives.

nonisolated struct MathBox {
    nonisolated enum Mark { case glyph(CTFont, CGGlyph, stretch: CGFloat), shape(CGPath), rule(CGSize), slash(CGSize) }
    nonisolated struct Item { var mark: Mark; var at: CGPoint }

    var width: CGFloat = 0
    /// Above and below the line; both count outwards.
    var ascent: CGFloat = 0
    var descent: CGFloat = 0
    /// How far the last glyph leans past the width: a power moves by it, an index does not.
    var italic: CGFloat = 0
    /// Where an accent goes, from the left.
    var accent: CGFloat?
    /// One plain glyph: its powers use the font's usual height.
    var single = false
    var items: [Item] = []

    var height: CGFloat { ascent + descent }

    /// Puts another box in at a place, y up. The width is the caller's to set.
    mutating func add(_ other: MathBox, x: CGFloat, y: CGFloat = 0) {
        items.append(contentsOf: other.items.map { Item(mark: $0.mark, at: CGPoint(x: $0.at.x + x, y: $0.at.y + y)) })
        ascent = max(ascent, other.ascent + y)
        descent = max(descent, other.descent - y)
    }

    mutating func rule(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) {
        items.append(Item(mark: .rule(CGSize(width: width, height: height)), at: CGPoint(x: x, y: y)))
        ascent = max(ascent, y + height)
        descent = max(descent, -y)
    }
}

/// 0 a block, 1 inside a line, 2 powers and indices, 3 their powers and indices. Cramped keeps powers lower.
nonisolated struct MathStyle {
    var level: Int
    var cramped = false
    var up: MathStyle { MathStyle(level: level < 2 ? 2 : 3, cramped: cramped) }
    var down: MathStyle { MathStyle(level: level < 2 ? 2 : 3, cramped: true) }
    var top: MathStyle { MathStyle(level: min(3, level + 1), cramped: cramped) }
    var bottom: MathStyle { MathStyle(level: min(3, level + 1), cramped: true) }
    var tight: MathStyle { MathStyle(level: level, cramped: true) }
}

nonisolated struct MathLayout {
    /// How far the app's text font reaches below its baseline, as a part of its size.
    static let lineDepth: CGFloat = 0.375

    let size: CGFloat
    private let face = MathFace.shared
    private let fonts: [CTFont]

    init(size: CGFloat) {
        self.size = size
        let scales = [1, MathFace.shared.scriptScale, MathFace.shared.scriptScriptScale]
        fonts = scales.map { CTFontCreateWithName(MathFace.shared.name as CFString, size * $0, nil) }
    }

    private func font(_ style: MathStyle) -> CTFont { fonts[max(0, style.level - 1)] }
    private func em(_ style: MathStyle) -> CGFloat { CTFontGetSize(font(style)) }
    private func distance(_ key: MathFace.Constant, _ style: MathStyle) -> CGFloat { face.constant(key) * em(style) }

    // MARK: Rows

    nonisolated struct Placed {
        var box: MathBox
        var gap: CGFloat
        /// A line of text may break after this one.
        var breaks: Bool
    }

    func box(_ node: MathNode, _ style: MathStyle) throws -> MathBox {
        switch node {
        case .glyph(let text, _, _): return try letters(text, style)
        case .number(let text): return try letters(text, style)
        case .text(let text): return try words(text, style)
        case .op(let op): return try sign(op, style)
        case .row(let nodes): return try row(nodes, style)
        case .styled(let level, let nodes): return try row(nodes, MathStyle(level: level, cramped: style.cramped))
        case .space(let ems):
            var out = MathBox()
            out.width = ems * em(style)
            return out
        case .frac(let top, let bottom, let line, let level, let left, let right):
            return try fraction(top, bottom, line: line, left: left, right: right, level.map { MathStyle(level: max($0, style.level > 1 ? style.level : 0), cramped: style.cramped) } ?? style)
        case .scripts(let base, let sub, let sup): return try scripts(base, sub, sup, style)
        case .root(let inside, let degree): return try root(inside, degree, style)
        case .fence(let left, let parts, let middles, let right): return try fence(left, parts, middles, right, style)
        case .bigDelimiter(let mark, let ems, _):
            guard !mark.isEmpty else { return MathBox() }
            return try centered(stretched(mark, to: ems * em(style), style), style)
        case .accent(let accent, let inside): return try accented(accent, inside, style)
        case .brace(let over, let inside): return try braced(over, inside, note: nil, style)
        case .stack(let base, let over, let under): return try stack(try box(base, style), over, under, style)
        case .arrow(let mark, let over, let under, _):
            let marks = try [over, under].compactMap { $0 }.map { try box($0, style.up).width }
            let line = try across(mark, to: max(em(style) * 1.4, (marks.max() ?? 0) + em(style) * 0.9), style)
            return try stack(line, over, under, style)
        case .grid(let grid): return try table(grid, style)
        case .classed(let kind, let inside):
            var out = try box(inside, style)
            if kind == .op { out.single = false }
            return out
        case .boxed(let inside):
            let inner = try box(inside, style)
            let pad = em(style) * 0.3, line = max(0.8, distance(.fracRule, style))
            var out = MathBox()
            out.add(inner, x: pad + line)
            out.width = inner.width + 2 * (pad + line)
            let bottom = -(inner.descent + pad + line), top = inner.ascent + pad
            out.rule(x: 0, y: bottom, width: out.width, height: line)
            out.rule(x: 0, y: top, width: out.width, height: line)
            out.rule(x: 0, y: bottom, width: line, height: top - bottom)
            out.rule(x: out.width - line, y: bottom, width: line, height: top - bottom)
            return out
        case .cancel(let inside):
            var out = try box(inside, style)
            out.items.append(MathBox.Item(mark: .slash(CGSize(width: out.width, height: out.height)), at: CGPoint(x: 0, y: -out.descent)))
            return out
        case .phantom(let inside, let width, let height):
            let inner = try box(inside, style)
            var out = MathBox()
            if width { out.width = inner.width }
            if height { (out.ascent, out.descent) = (inner.ascent, inner.descent) }
            return out
        }
    }

    private func kind(_ node: MathNode) -> MathClass {
        switch node {
        case .glyph(_, let kind, _), .bigDelimiter(_, _, let kind), .classed(let kind, _): return kind
        case .op: return .op
        case .scripts(let base, _, _): return base.map(kind) ?? .ord
        case .fence: return .inner
        case .stack(let base, _, _):
            let inner = kind(base)
            return inner == .rel || inner == .bin || inner == .op ? inner : .ord
        case .arrow: return .rel
        case .brace: return .op
        case .phantom(let inside, _, _), .cancel(let inside): return kind(inside)
        case .row(let nodes) where nodes.count == 1: return kind(nodes[0]) == .op ? .op : .ord
        default: return .ord
        }
    }

    /// TeX's space between two neighbours, in eighteenths of an em. Negative: only outside powers and indices.
    private static let spaces: [[CGFloat]] = [
        // ord op bin rel open close punct inner
        [0, 3, -4, -5, 0, 0, 0, -3],
        [3, 3, 0, -5, 0, 0, 0, -3],
        [-4, -4, 0, 0, -4, 0, 0, -4],
        [-5, -5, 0, 0, -5, 0, 0, -5],
        [0, 0, 0, 0, 0, 0, 0, 0],
        [0, 3, -4, -5, 0, 0, 0, -3],
        [-3, -3, 0, -3, -3, -3, -3, -3],
        [-3, 3, -4, -5, -3, 0, -3, -3],
    ]

    /// The boxes of a row, each with the space before it.
    func placed(_ nodes: [MathNode], _ style: MathStyle) throws -> [Placed] {
        // `\displaystyle` changes the rest of its own row.
        var flat: [(MathNode, MathStyle)] = []
        func spread(_ nodes: [MathNode], _ style: MathStyle) {
            for node in nodes {
                if case .styled(let level, let rest) = node {
                    spread(rest, MathStyle(level: level, cramped: style.cramped))
                } else {
                    flat.append((node, style))
                }
            }
        }
        spread(nodes, style)

        // A plus or minus with nothing on one side is a sign, not an operator.
        var kinds: [MathClass?] = flat.map { node, _ in
            if case .space = node { return nil }
            return kind(node)
        }
        var before: Int?
        for index in kinds.indices {
            guard let now = kinds[index] else { continue }
            let last = before.flatMap { kinds[$0] }
            if now == .bin, last == nil || [.bin, .op, .rel, .open, .punct].contains(last!) { kinds[index] = .ord }
            if [.rel, .close, .punct].contains(now), last == .bin, let before { kinds[before] = .ord }
            before = index
        }
        if let before, kinds[before] == .bin { kinds[before] = .ord }

        var out: [Placed] = []
        var last: MathClass?
        for (index, (node, own)) in flat.enumerated() {
            var gap: CGFloat = 0
            if let now = kinds[index] {
                if let last {
                    let steps = MathLayout.spaces[last.rawValue][now.rawValue]
                    if steps > 0 || own.level < 2 { gap = abs(steps) / 18 * em(own) }
                }
                last = now
            }
            let made = try box(node, own)
            out.append(Placed(box: made, gap: gap, breaks: kinds[index] == .rel || kinds[index] == .bin || kinds[index] == .punct))
        }
        return out
    }

    func join(_ placed: ArraySlice<Placed>, after: CGFloat = 0) -> MathBox {
        var out = MathBox()
        var x: CGFloat = 0
        for (offset, item) in placed.enumerated() {
            if offset > 0 { x += item.gap }
            out.add(item.box, x: x)
            x += item.box.width + item.box.italic
        }
        out.width = x + after
        if placed.count == 1, after == 0, let only = placed.first?.box {
            out.width = only.width
            (out.italic, out.accent, out.single) = (only.italic, only.accent, only.single)
        }
        return out
    }

    private func row(_ nodes: [MathNode], _ style: MathStyle) throws -> MathBox {
        let all = try placed(nodes, style)
        return join(all[...])
    }

    // MARK: Glyphs

    private func bounds(_ glyph: CGGlyph, _ font: CTFont) -> CGRect {
        var glyph = glyph
        return CTFontGetBoundingRectsForGlyphs(font, .horizontal, &glyph, nil, 1)
    }

    private func advance(_ glyph: CGGlyph, _ font: CTFont) -> CGFloat {
        var glyph = glyph
        return CGFloat(CTFontGetAdvancesForGlyphs(font, .horizontal, &glyph, nil, 1))
    }

    private func glyph(_ text: String, _ font: CTFont) -> CGGlyph? {
        let units = Array(text.utf16)
        var glyphs = [CGGlyph](repeating: 0, count: units.count)
        guard !units.isEmpty, text.unicodeScalars.count == 1 else { return nil }
        CTFontGetGlyphsForCharacters(font, units, &glyphs, units.count)
        return glyphs[0] == 0 ? nil : glyphs[0]
    }

    private func glyphBox(_ glyph: CGGlyph, _ font: CTFont, stretch: CGFloat = 1) -> MathBox {
        let rect = bounds(glyph, font)
        let em = CTFontGetSize(font)
        var out = MathBox()
        out.width = advance(glyph, font)
        out.ascent = rect.maxY * stretch
        out.descent = -rect.minY * stretch
        out.italic = face.italic(glyph) * em
        out.accent = face.attachment(glyph).map { $0 * em }
        out.items = [MathBox.Item(mark: .glyph(font, glyph, stretch: stretch), at: .zero)]
        return out
    }

    /// One sign, or a run of digits.
    private func letters(_ text: String, _ style: MathStyle) throws -> MathBox {
        let font = font(style)
        if text.unicodeScalars.count == 1, let glyph = glyph(text, font) {
            var out = glyphBox(glyph, font)
            out.single = true
            return out
        }
        var out = try words(text, style)
        out.single = text.count == 1
        return out
    }

    /// A line of text as it is written; a letter the maths font does not have comes from another font on the phone.
    private func words(_ text: String, _ style: MathStyle) throws -> MathBox {
        let string = NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font(style)])
        let line = CTLineCreateWithAttributedString(string)
        var out = MathBox()
        for run in (CTLineGetGlyphRuns(line) as? [CTRun]) ?? [] {
            let count = CTRunGetGlyphCount(run)
            let attributes = CTRunGetAttributes(run) as NSDictionary
            guard count > 0, let used = attributes[kCTFontAttributeName as String] else { continue }
            let font = used as! CTFont
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var places = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: 0), &places)
            let own = CTFontCopyPostScriptName(font) as String == face.name
            for (glyph, place) in zip(glyphs, places) {
                let rect = bounds(glyph, font)
                // A picture (an emoji) or a missing sign has no outline to draw: the source is shown instead.
                if !own, !rect.isEmpty, CTFontCreatePathForGlyph(font, glyph, nil) == nil || (CTFontCopyPostScriptName(font) as String) == "LastResort" {
                    throw MathUnreadable("a sign cannot be drawn")
                }
                out.items.append(MathBox.Item(mark: .glyph(font, glyph, stretch: 1), at: place))
                out.ascent = max(out.ascent, rect.isEmpty ? 0 : rect.maxY + place.y)
                out.descent = max(out.descent, rect.isEmpty ? 0 : -(rect.minY + place.y))
            }
        }
        out.width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        return out
    }

    /// A bracket, root sign or bar at least this tall, standing on the line: the font's own taller shapes first, then one
    /// built from parts.
    private func stretched(_ mark: String, to target: CGFloat, _ style: MathStyle) throws -> MathBox {
        let font = font(style), em = em(style)
        guard let glyph = glyph(mark, font) else { throw MathUnreadable("no shape for \(mark)") }
        func standing(_ box: MathBox) -> MathBox {
            var out = MathBox()
            out.add(box, x: 0, y: box.descent)
            out.width = box.width
            out.descent = 0
            out.ascent = box.height
            return out
        }
        let plain = standing(glyphBox(glyph, font))
        if plain.height >= target { return plain }
        let shapes = face.taller(glyph)
        for (variant, height) in shapes?.variants ?? [] where height * em >= target { return standing(glyphBox(variant, font)) }
        if let parts = shapes?.parts, !parts.isEmpty { return assembled(parts, to: target, font, upright: true) }
        let largest = shapes?.variants.last?.0 ?? glyph
        let natural = glyphBox(largest, font).height
        return standing(glyphBox(largest, font, stretch: min(40, target / max(1, natural))))
    }

    /// The same sideways: arrows, braces and wide hats. Its height is left as the font has it.
    private func across(_ mark: String, to target: CGFloat, _ style: MathStyle, longest: Bool = false) throws -> MathBox {
        let font = font(style), em = em(style)
        guard let glyph = glyph(mark, font) else { throw MathUnreadable("no shape for \(mark)") }
        let shapes = face.wider(glyph)
        let variants = shapes?.variants ?? []
        if longest {
            // The widest that still fits, for a hat.
            let fitting = variants.last { $0.1 * em <= target }?.0 ?? glyph
            return glyphBox(fitting, font)
        }
        if bounds(glyph, font).width >= target { return glyphBox(glyph, font) }
        for (variant, width) in variants where width * em >= target { return glyphBox(variant, font) }
        if let parts = shapes?.parts, !parts.isEmpty { return assembled(parts, to: target, font, upright: false) }
        return glyphBox(variants.last?.0 ?? glyph, font)
    }

    private func assembled(_ parts: [MathFace.Part], to target: CGFloat, _ font: CTFont, upright: Bool) -> MathBox {
        let em = CTFontGetSize(font), least = face.overlap * em
        var list: [MathFace.Part] = []
        for count in 0..<600 {
            list = parts.flatMap { $0.repeats ? Array(repeating: $0, count: count) : [$0] }
            let length = list.reduce(0) { $0 + $1.length * em } - CGFloat(max(0, list.count - 1)) * least
            if length >= target, !list.isEmpty { break }
        }
        // The parts overlap by as much as brings the whole to the size asked for.
        let length = list.reduce(0) { $0 + $1.length * em } - CGFloat(max(0, list.count - 1)) * least
        let extra = list.count > 1 ? max(0, length - target) / CGFloat(list.count - 1) : 0
        var out = MathBox()
        let whole = CGMutablePath()
        var at: CGFloat = 0
        var low = CGFloat.infinity, high = -CGFloat.infinity
        for (index, part) in list.enumerated() {
            if index > 0 {
                let most = max(least, min(list[index - 1].end, part.start) * em)
                at -= min(most, least + extra)
            }
            let rect = bounds(part.glyph, font)
            var move = upright ? CGAffineTransform(translationX: 0, y: at - rect.minY) : CGAffineTransform(translationX: at - rect.minX, y: 0)
            if let path = CTFontCreatePathForGlyph(font, part.glyph, &move) { whole.addPath(path) }
            at += part.length * em
            if upright {
                out.width = max(out.width, advance(part.glyph, font))
            } else {
                (low, high) = (min(low, rect.minY), max(high, rect.maxY))
            }
        }
        // One outline, so no seam shows where the parts overlap.
        out.items = [MathBox.Item(mark: .shape(whole.normalized(using: .winding)), at: .zero)]
        if upright {
            out.ascent = at
        } else {
            (out.width, out.ascent, out.descent) = (at, high, -low)
        }
        return out
    }

    /// A standing shape moved so its middle is on the axis, where a fraction's bar is.
    private func centered(_ box: MathBox, _ style: MathStyle) -> MathBox {
        var out = MathBox()
        let down = box.height / 2 - distance(.axis, style)
        out.add(box, x: 0, y: -down)
        out.width = box.width
        out.italic = box.italic
        out.ascent = box.height - down
        out.descent = down
        return out
    }

    // MARK: Operators, powers and indices

    private func sign(_ op: MathOperator, _ style: MathStyle) throws -> MathBox {
        guard op.symbol else {
            var out = try words(op.text, style)
            out.single = false
            return out
        }
        let font = font(style)
        guard let glyph = glyph(op.text, font) else { return try words(op.text, style) }
        var chosen = glyph
        if style.level == 0, let shapes = face.taller(glyph) {
            chosen = shapes.variants.first { $0.1 >= face.displayOperator * 0.98 }?.0 ?? shapes.variants.last?.0 ?? glyph
        }
        let made = glyphBox(chosen, font)
        var out = MathBox()
        let up = distance(.axis, style) - (made.ascent - made.descent) / 2
        out.add(made, x: 0, y: up)
        out.ascent = made.ascent + up
        out.descent = made.descent - up
        // An integral's width takes in its lean: the lower limit tucks in under it, the upper one stands past it.
        out.width = made.width - made.italic
        out.italic = made.italic
        return out
    }

    private static func isPrime(_ node: MathNode) -> Bool {
        if case .glyph("′", _, _) = node { return true }
        return false
    }

    private func scripts(_ base: MathNode?, _ sub: MathNode?, _ sup: MathNode?, _ style: MathStyle) throws -> MathBox {
        if case .op(let op)? = base, op.always || (op.limits && style.level == 0) {
            return try limits(try sign(op, style), over: sup, under: sub, style)
        }
        if case .classed(.op, let inside)? = base, style.level == 0 { return try limits(try box(inside, style), over: sup, under: sub, style) }
        if case .brace(let over, let inside)? = base { return try braced(over, inside, note: over ? sup : sub, other: over ? sub : sup, style) }
        // The font's prime is already raised: it is set beside the letter at full size, and any power follows it.
        var sup = sup
        var primes = 0
        if let one = sup, MathLayout.isPrime(one) { (primes, sup) = (1, nil) }
        if case .row(let nodes)? = sup {
            primes = nodes.prefix(while: MathLayout.isPrime).count
            if primes > 0 { sup = primes == nodes.count ? nil : .row(Array(nodes.dropFirst(primes))) }
        }
        let core = try base.map { try box($0, style) } ?? MathBox()
        let mark = primes > 0 ? try letters("′", style) : MathBox()
        let above = try sup.map { try box($0, style.up) }, below = try sub.map { try box($0, style.down) }

        var up: CGFloat = 0, down: CGFloat = 0
        if let above {
            up = max(distance(style.cramped ? .supUpCramped : .supUp, style), above.descent + distance(.supBottomMin, style))
            if !core.single { up = max(up, core.ascent - distance(.supDropMax, style)) }
        }
        if let below {
            down = max(distance(.subDown, style), below.ascent - distance(.subTopMax, style))
            if !core.single { down = max(down, core.descent + distance(.subDropMin, style)) }
        }
        if let above, let below {
            let gap = (up - above.descent) - (below.ascent - down)
            let least = distance(.subSupGap, style)
            if gap < least {
                down += least - gap
                let lift = distance(.supBottomMaxWithSub, style) - (up - above.descent)
                if lift > 0 {
                    up += lift
                    down -= lift
                }
            }
        }
        // In a line of text a sum's lower limit stays within the depth the words have, or it would push the next line away.
        if style.level > 0, let below, case .op(_)? = base {
            let clear = above.map { distance(.subSupGap, style) + below.ascent - (up - $0.descent) } ?? 0
            down = min(down, max(distance(.subDown, style), clear, size * MathLayout.lineDepth - below.descent))
        }
        var out = core
        (out.italic, out.single, out.accent) = (0, false, nil)
        var width = core.width
        for index in 0..<primes {
            let x = core.width + core.italic + mark.width * CGFloat(index)
            out.add(mark, x: x)
            width = max(width, x + mark.width)
        }
        if let above {
            let x = core.width + core.italic + mark.width * CGFloat(primes)
            out.add(above, x: x, y: up)
            width = max(width, x + above.width + above.italic)
        }
        if let below {
            out.add(below, x: core.width, y: -down)
            width = max(width, core.width + below.width + below.italic)
        }
        out.width = width + distance(.afterScript, style)
        return out
    }

    /// Limits above and below, each centred.
    private func limits(_ core: MathBox, over: MathNode?, under: MathNode?, _ style: MathStyle) throws -> MathBox {
        let above = try over.map { try box($0, style.up) }, below = try under.map { try box($0, style.down) }
        let width = max(core.width, above?.width ?? 0, below?.width ?? 0)
        var out = MathBox()
        out.add(core, x: (width - core.width) / 2)
        if let above {
            let y = core.ascent + max(distance(.upperGap, style) + above.descent, distance(.upperRise, style))
            out.add(above, x: (width - above.width) / 2 + core.italic / 2, y: y)
        }
        if let below {
            let y = core.descent + max(distance(.lowerGap, style) + below.ascent, distance(.lowerDrop, style))
            out.add(below, x: (width - below.width) / 2 - core.italic / 2, y: -y)
        }
        out.width = width
        return out
    }

    // MARK: Fractions, roots, brackets

    private func fraction(_ top: MathNode, _ bottom: MathNode, line: Bool, left: String?, right: String?, _ style: MathStyle) throws -> MathBox {
        let above = try box(top, style.top), below = try box(bottom, style.bottom)
        let block = style.level == 0
        let axis = distance(.axis, style), pad = em(style) * 0.1
        let width = max(above.width + above.italic, below.width + below.italic) + em(style) * 0.1
        var up: CGFloat, down: CGFloat
        var out = MathBox()
        if line {
            let rule = max(0.7, distance(.fracRule, style))
            up = max(distance(block ? .fracUpDisplay : .fracUp, style), axis + rule / 2 + distance(block ? .fracTopGapDisplay : .fracTopGap, style) + above.descent)
            down = max(distance(block ? .fracDownDisplay : .fracDown, style), rule / 2 - axis + distance(block ? .fracBottomGapDisplay : .fracBottomGap, style) + below.ascent)
            out.rule(x: pad, y: axis - rule / 2, width: width, height: rule)
        } else {
            up = distance(block ? .stackUpDisplay : .stackUp, style)
            down = distance(block ? .stackDownDisplay : .stackDown, style)
            let short = distance(block ? .stackGapDisplay : .stackGap, style) - ((up - above.descent) - (below.ascent - down))
            if short > 0 {
                up += short / 2
                down += short / 2
            }
        }
        out.add(above, x: pad + (width - above.width) / 2, y: up)
        out.add(below, x: pad + (width - below.width) / 2, y: -down)
        out.width = width + 2 * pad
        guard left != nil || right != nil else { return out }
        return try around(left ?? "", [out], [], right ?? "", style)
    }

    private func root(_ inside: MathNode, _ degree: MathNode?, _ style: MathStyle) throws -> MathBox {
        let inner = try box(inside, style.tight)
        let rule = max(0.7, distance(.rootRule, style))
        var gap = distance(style.level == 0 ? .rootGapDisplay : .rootGap, style)
        // The sign covers at least a letter's height, so √a and √b match.
        let low = max(inner.descent, 0), high = max(inner.ascent, em(style) * 0.45)
        let sign = try stretched("√", to: high + low + gap + rule, style)
        let spare = sign.height - (high + low + gap + rule)
        if spare > 0 { gap += spare / 2 }
        let top = high + gap + rule
        var out = MathBox()
        var x: CGFloat = 0
        if let degree {
            let small = try box(degree, MathStyle(level: 3, cramped: true))
            let bottom = top - sign.height
            x = max(0, distance(.degreeBefore, style) + small.width + distance(.degreeAfter, style))
            let start = max(0, distance(.degreeBefore, style) + (x == 0 ? -distance(.degreeBefore, style) : 0))
            out.add(small, x: start, y: bottom + face.degree * sign.height + small.descent + em(style) * 0.08)
        }
        out.add(sign, x: x, y: top - sign.height)
        x += sign.width
        // The bar starts just inside the sign so no seam shows.
        out.rule(x: x - rule * 0.5, y: top - rule, width: inner.width + inner.italic + em(style) * 0.08 + rule * 0.5, height: rule)
        out.add(inner, x: x)
        out.ascent = max(out.ascent, top + distance(.rootAbove, style))
        out.width = x + inner.width + inner.italic + em(style) * 0.12
        return out
    }

    private func fence(_ left: String, _ parts: [MathNode], _ middles: [String], _ right: String, _ style: MathStyle) throws -> MathBox {
        try around(left, try parts.map { try box($0, style) }, middles, right, style)
    }

    /// Brackets as tall as what they hold, centred on the axis.
    private func around(_ left: String, _ parts: [MathBox], _ middles: [String], _ right: String, _ style: MathStyle) throws -> MathBox {
        let axis = distance(.axis, style)
        let reach = parts.map { max($0.ascent - axis, $0.descent + axis) }.max() ?? 0
        let target = max(reach * 2 * 0.95, reach * 2 - em(style) * 0.25)
        func mark(_ text: String) throws -> MathBox {
            if text.isEmpty {
                var out = MathBox()
                out.width = em(style) * 0.1
                return out
            }
            return centered(try stretched(text, to: target, style), style)
        }
        var out = MathBox()
        var x: CGFloat = 0
        func put(_ box: MathBox) {
            out.add(box, x: x)
            x += box.width + box.italic
        }
        put(try mark(left))
        for (index, part) in parts.enumerated() {
            if index > 0 {
                x += em(style) * 0.14
                put(try mark(middles[index - 1]))
                x += em(style) * 0.14
            }
            put(part)
        }
        put(try mark(right))
        out.width = x
        return out
    }

    // MARK: Accents, bars and braces

    private func accented(_ accent: MathAccent, _ inside: MathNode, _ style: MathStyle) throws -> MathBox {
        let inner = try box(inside, style.tight)
        let full = inner.width + inner.italic
        var out = inner
        switch accent {
        case .overline, .underline:
            let over = accent == .overline
            let rule = max(0.7, distance(over ? .overRule : .underRule, style)), gap = distance(over ? .overGap : .underGap, style)
            out.rule(x: 0, y: over ? inner.ascent + gap : -(inner.descent + gap + rule), width: full, height: rule)
            (out.width, out.italic, out.single) = (full, 0, false)
            return out
        case .overrightarrow, .overleftarrow:
            let line = try across(accent == .overrightarrow ? "→" : "←", to: max(full, em(style) * 0.8), style.up)
            let width = max(full, line.width)
            out = MathBox()
            out.add(inner, x: (width - full) / 2)
            out.add(line, x: (width - line.width) / 2, y: inner.ascent + line.descent + em(style) * 0.08)
            out.width = width
            return out
        default: break
        }
        let marks: [MathAccent: String] = [
            .hat: "\u{302}", .widehat: "\u{302}", .bar: "\u{304}", .vec: "\u{20D7}", .dot: "\u{307}", .ddot: "\u{308}", .dddot: "\u{20DB}",
            .tilde: "\u{303}", .widetilde: "\u{303}", .check: "\u{30C}", .breve: "\u{306}", .acute: "\u{301}", .grave: "\u{300}", .ring: "\u{30A}",
        ]
        guard let mark = marks[accent] else { return inner }
        let wide = accent == .widehat || accent == .widetilde
        let top = try wide ? across(mark, to: full, style, longest: true) : across(mark, to: 0, style)
        guard case .glyph(let font, let glyph, _)? = top.items.first?.mark else { return inner }
        let rect = bounds(glyph, font)
        // The accent's own middle goes over the letter's (a slanted letter's is right of its centre).
        let own = top.accent ?? rect.midX
        let target = inner.accent ?? (inner.single ? inner.width / 2 + inner.italic / 2 : full / 2)
        let lift = inner.ascent - min(inner.ascent, distance(.accentBase, style))
        out.items.append(contentsOf: top.items.map { MathBox.Item(mark: $0.mark, at: CGPoint(x: $0.at.x + target - own, y: $0.at.y + lift)) })
        out.ascent = max(inner.ascent, rect.maxY + lift)
        out.single = inner.single
        return out
    }

    private func braced(_ over: Bool, _ inside: MathNode, note: MathNode?, other: MathNode? = nil, _ style: MathStyle) throws -> MathBox {
        let inner = try box(inside, style)
        let full = inner.width + inner.italic
        let brace = try across(over ? "⏞" : "⏟", to: full, style)
        let gap = em(style) * 0.1
        let width = max(full, brace.width)
        var out = MathBox()
        out.add(inner, x: (width - full) / 2)
        out.add(brace, x: (width - brace.width) / 2, y: over ? inner.ascent + brace.descent + gap : -(inner.descent + brace.ascent + gap))
        out.width = width
        guard note != nil || other != nil else { return out }
        return try stack(out, over ? note : other, over ? other : note, style)
    }

    private func stack(_ core: MathBox, _ over: MathNode?, _ under: MathNode?, _ style: MathStyle) throws -> MathBox {
        let above = try over.map { try box($0, style.up) }, below = try under.map { try box($0, style.down) }
        let width = max(core.width, above?.width ?? 0, below?.width ?? 0), gap = em(style) * 0.14
        var out = MathBox()
        out.add(core, x: (width - core.width) / 2)
        if let above { out.add(above, x: (width - above.width) / 2, y: core.ascent + gap + max(0, above.descent)) }
        if let below { out.add(below, x: (width - below.width) / 2, y: -(core.descent + gap + below.ascent)) }
        out.width = width
        return out
    }

    // MARK: Tables

    private func table(_ grid: MathGrid, _ style: MathStyle) throws -> MathBox {
        let kind = grid.kind
        let inside: MathStyle = switch kind {
        case .small, .stack: MathStyle(level: max(2, style.level), cramped: style.cramped)
        case .aligned, .gathered: MathStyle(level: style.level <= 1 ? 0 : style.level, cramped: style.cramped)
        default: MathStyle(level: max(1, style.level), cramped: style.cramped)
        }
        let em = em(inside), axis = distance(.axis, style)
        let columns = grid.rows.map(\.count).max() ?? 0
        guard columns > 0 else { return MathBox() }

        func align(_ column: Int) -> MathAlign {
            switch kind {
            case .cases: return .left
            case .aligned: return column % 2 == 0 ? .right : .left
            default: return column < grid.align.count ? grid.align[column] : .center
            }
        }
        /// The space before a column.
        func gap(_ column: Int) -> CGFloat {
            switch kind {
            case .aligned: return column % 2 == 1 ? 0 : em * 1.6
            case .small, .stack: return em * 0.55
            default: return em
            }
        }

        var cells: [[MathBox]] = []
        for row in grid.rows {
            cells.append(try row.enumerated().map { index, node in
                // After an `&`, "= x" keeps the space an equals sign has inside a line.
                guard kind == .aligned, index % 2 == 1 else { return try box(node, inside) }
                if case .row(let nodes) = node { return try box(.row([.empty] + nodes), inside) }
                return try box(.row([.empty, node]), inside)
            })
        }
        var widths = [CGFloat](repeating: 0, count: columns)
        for row in cells { for (index, cell) in row.enumerated() { widths[index] = max(widths[index], cell.width + cell.italic) } }

        // Rows are as tall as text, or as their tallest cell with a little air.
        let tight = kind == .small || kind == .stack
        let strut: (up: CGFloat, down: CGFloat) = tight ? (em * 0.72, em * 0.22) : (em * 0.86, em * 0.38)
        let air = tight ? em * 0.12 : kind == .aligned || kind == .gathered ? em * 0.42 : em * 0.18
        var tops: [CGFloat] = [], bottoms: [CGFloat] = []
        var y: CGFloat = 0
        for (index, row) in cells.enumerated() {
            let up = max(strut.up, row.map(\.ascent).max() ?? 0), down = max(strut.down, row.map(\.descent).max() ?? 0)
            if index > 0 { y += air }
            tops.append(y)
            y += up + down
            bottoms.append(y - down)
        }
        let total = y
        let shift = total / 2 + axis

        var out = MathBox()
        let edge = kind == .array || !grid.bars.isEmpty ? em * 0.4 : 0
        var x = edge
        var starts: [CGFloat] = []
        for column in 0..<columns {
            if column > 0 { x += gap(column) }
            starts.append(x)
            x += widths[column]
        }
        x += edge
        for (index, row) in cells.enumerated() {
            for (column, cell) in row.enumerated() {
                let spare = widths[column] - cell.width - cell.italic
                let lead: CGFloat = switch align(column) { case .left: 0; case .center: spare / 2; case .right: spare }
                out.add(cell, x: starts[column] + lead, y: shift - bottoms[index])
            }
        }
        let rule = max(0.7, distance(.fracRule, style))
        for bar in grid.bars where bar <= columns {
            let at = bar == 0 ? 0 : bar == columns ? x - rule : starts[bar] - gap(bar) / 2
            out.rule(x: at, y: shift - total, width: rule, height: total)
        }
        for line in grid.lines where line <= cells.count {
            let at = line < tops.count ? (line == 0 ? 0 : tops[line] - air / 2) : total
            out.rule(x: 0, y: shift - at - rule / 2, width: x, height: rule)
        }
        out.ascent = max(out.ascent, shift)
        out.descent = max(out.descent, total - shift)
        out.width = x
        guard grid.left != nil || grid.right != nil else { return out }
        // A little room between the brackets and what they hold.
        var roomy = MathBox()
        let side = em * (kind == .small ? 0.08 : 0.16)
        roomy.add(out, x: side)
        roomy.width = out.width + 2 * side
        return try around(grid.left ?? "", [roomy], [], grid.right ?? "", style)
    }
}

/// A finished formula: outlines ready to fill, and its place around the line of text.
nonisolated struct MathPicture: @unchecked Sendable {
    /// Letters and lines apart, so a bar crossing a root sign never cuts a hole in it.
    var letters: CGPath
    var rules: CGPath
    var width: CGFloat
    /// Of the ink, so nothing is cut off.
    var ascent: CGFloat
    var descent: CGFloat
    /// Ink that hangs out past the left edge.
    var left: CGFloat

    init(_ box: MathBox) {
        let letters = CGMutablePath(), rules = CGMutablePath()
        for item in box.items {
            switch item.mark {
            case .glyph(let font, let glyph, let stretch):
                var move = CGAffineTransform(a: 1, b: 0, c: 0, d: stretch, tx: item.at.x, ty: item.at.y)
                if let path = CTFontCreatePathForGlyph(font, glyph, &move) { letters.addPath(path) }
            case .shape(let path):
                letters.addPath(path, transform: CGAffineTransform(translationX: item.at.x, y: item.at.y))
            case .rule(let size):
                rules.addRect(CGRect(origin: item.at, size: size))
            case .slash(let size):
                let half: CGFloat = 0.5
                rules.move(to: CGPoint(x: item.at.x - half, y: item.at.y + half))
                rules.addLine(to: CGPoint(x: item.at.x + half, y: item.at.y - half))
                rules.addLine(to: CGPoint(x: item.at.x + size.width + half, y: item.at.y + size.height - half))
                rules.addLine(to: CGPoint(x: item.at.x + size.width - half, y: item.at.y + size.height + half))
                rules.closeSubpath()
            }
        }
        var ink = letters.isEmpty ? CGRect.null : letters.boundingBoxOfPath
        if !rules.isEmpty { ink = ink.union(rules.boundingBoxOfPath) }
        self.letters = letters
        self.rules = rules
        if ink.isNull { ink = .zero }
        left = max(0, -ink.minX)
        width = max(box.width + box.italic, ink.maxX) + left
        ascent = max(0, ink.maxY)
        descent = max(0, -ink.minY)
    }

    var isEmpty: Bool { letters.isEmpty && rules.isEmpty }
}

nonisolated extension MathLayout {
    /// A formula that stands on its own.
    func block(_ node: MathNode) throws -> MathPicture { MathPicture(try box(node, MathStyle(level: 0))) }

    /// A formula in a line of text, cut after its signs when it is long so the line can wrap there, as TeX does.
    func inline(_ node: MathNode, block: Bool) throws -> [MathPicture] {
        let style = MathStyle(level: block ? 0 : 1)
        let nodes: [MathNode] = if case .row(let inner) = node { inner } else { [node] }
        let all = try placed(nodes, style)
        let whole = join(all[...])
        guard whole.width > size * 8, all.count > 2 else { return [MathPicture(whole)] }
        var out: [MathPicture] = []
        var start = 0
        var width: CGFloat = 0
        for index in all.indices {
            width += all[index].gap + all[index].box.width
            let last = index == all.count - 1
            guard last || (all[index].breaks && width > size * 2.5) else { continue }
            let made = MathPicture(join(all[start...index], after: last ? 0 : all[index + 1].gap))
            if !made.isEmpty || !last { out.append(made) }
            start = index + 1
            width = 0
        }
        return out
    }
}
