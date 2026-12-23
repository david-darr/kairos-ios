import SwiftUI
import UIKit

// Maths in a reply, part 4: on the screen. A formula in a line of text is a small picture inside the same `Text`, so the
// paragraph keeps its wrapping, links and selection; it takes the text's colour, so it follows every look. A formula on
// its own is drawn as outlines and scrolls sideways when it is wide.

/// Read and set formulas, kept by their source and size: each is made once.
@MainActor
enum MathCache {
    private final class Read { let node: MathNode?; let spoken: String; init(_ node: MathNode?, _ spoken: String) { self.node = node; self.spoken = spoken } }
    final class Inline {
        struct Piece { let image: UIImage; let width: CGFloat; let descent: CGFloat; let height: CGFloat }
        let pieces: [Piece]
        let spoken: String
        init(_ pieces: [Piece], _ spoken: String) { self.pieces = pieces; self.spoken = spoken }
        var width: CGFloat { pieces.reduce(0) { $0 + $1.width } }
        var widest: CGFloat { pieces.map(\.width).max() ?? 0 }
        var height: CGFloat { pieces.map(\.height).max() ?? 0 }
    }
    final class Block {
        let letters: Path
        let rules: Path
        let size: CGSize
        let spoken: String
        init(_ letters: Path, _ rules: Path, _ size: CGSize, _ spoken: String) { (self.letters, self.rules, self.size, self.spoken) = (letters, rules, size, spoken) }
    }

    private static let read: NSCache<NSString, Read> = { let cache = NSCache<NSString, Read>(); cache.countLimit = 2000; return cache }()
    /// Pictures are given back past 24 MB, and all of them when memory is short.
    private static let inlines: NSCache<NSString, Inline> = { let cache = NSCache<NSString, Inline>(); cache.totalCostLimit = 24_000_000; return cache }()
    private static let blocks: NSCache<NSString, Block> = { let cache = NSCache<NSString, Block>(); cache.countLimit = 600; return cache }()
    /// How many formulas were set, not found ready: for the check page.
    private(set) static var made = 0

    private static func node(_ tex: String) -> Read {
        if let hit = read.object(forKey: tex as NSString) { return hit }
        let node = try? MathParser.parse(tex)
        let made = Read(node, node.map(MathSpeech.words) ?? tex)
        read.setObject(made, forKey: tex as NSString)
        return made
    }

    static func spoken(_ tex: String) -> String { node(tex).spoken }

    /// A formula for a line of text, or nil when it cannot be read.
    static func inline(_ tex: String, block: Bool, size: CGFloat, scale: CGFloat) -> Inline? {
        let key = "\(block)|\(size)|\(scale)|\(tex)" as NSString
        if let hit = inlines.object(forKey: key) { return hit }
        let read = node(tex)
        guard let node = read.node, let pictures = try? MathLayout(size: size).inline(node, block: block),
              pictures.contains(where: { !$0.isEmpty }), pictures.allSatisfy({ $0.width < 4000 && $0.ascent + $0.descent < 1500 }) else { return nil }
        made += 1
        let pieces = pictures.map { picture(of: $0, scale: scale) }
        let out = Inline(pieces, read.spoken)
        inlines.setObject(out, forKey: key, cost: pieces.reduce(0) { $0 + Int($1.width * $1.height * scale * scale * 4) })
        return out
    }

    /// Whether a line of text puts a picture's own baseline on its baseline. If not, the picture is lowered instead, and the
    /// line then keeps room for all of it above the baseline. Measured once: half of a tall picture hangs below a letter.
    static let standsLow: Bool = {
        let tall = UIGraphicsImageRenderer(size: CGSize(width: 10, height: 100)).image { _ in }
            .withRenderingMode(.alwaysTemplate).withBaselineOffset(fromBottom: 50)
        guard tall.baselineOffsetFromBottom == 50, tall.renderingMode == .alwaysTemplate else { return false }
        let line = Text("\(Text(Image(uiImage: tall)).font(.system(size: 1)))\(Text(verbatim: "x").font(.system(size: 50)))")
        let height = ImageRenderer(content: line).uiImage?.size.height ?? 0
        return height > 90 && height < 106
    }()

    /// The outlines filled once into a picture that is tinted like text. Its baseline is on a whole pixel.
    private static func picture(of formula: MathPicture, scale: CGFloat) -> Inline.Piece {
        func whole(_ value: CGFloat) -> CGFloat { (value * scale).rounded(.up) / scale }
        let pixel = 1 / scale
        let up = whole(formula.ascent) + pixel, down = whole(formula.descent) + pixel
        let size = CGSize(width: max(pixel, whole(formula.width) + pixel), height: up + down)
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(size: size, format: format).image { drawing in
            let context = drawing.cgContext
            context.translateBy(x: formula.left + pixel / 2, y: up)
            context.scaleBy(x: 1, y: -1)
            context.setFillColor(UIColor.black.cgColor)
            context.addPath(formula.letters)
            context.fillPath()
            context.addPath(formula.rules)
            context.fillPath()
        }
        let tinted = image.withRenderingMode(.alwaysTemplate)
        return Inline.Piece(image: standsLow ? tinted.withBaselineOffset(fromBottom: down) : tinted, width: size.width, descent: down, height: size.height)
    }

    /// A formula on its own, or nil when it cannot be read.
    static func block(_ tex: String, size: CGFloat) -> Block? {
        let key = "\(size)|\(tex)" as NSString
        if let hit = blocks.object(forKey: key) { return hit }
        let read = node(tex)
        guard let node = read.node, let formula = try? MathLayout(size: size).block(node), !formula.isEmpty,
              formula.width < 40_000, formula.ascent + formula.descent < 12_000 else { return nil }
        made += 1
        let edge: CGFloat = 1
        let place = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: formula.left + edge, ty: formula.ascent + edge)
        let out = Block(Path(formula.letters).applying(place), Path(formula.rules).applying(place),
                        CGSize(width: formula.width + 2 * edge, height: formula.ascent + formula.descent + 2 * edge), read.spoken)
        blocks.setObject(out, forKey: key)
        return out
    }
}

/// A text size as the phone's text size setting makes it, the same way `KFont` does.
enum MathSize {
    static func scaled(_ size: CGFloat, _ style: Font.TextStyle, _ type: DynamicTypeSize) -> CGFloat {
        let styles: [Font.TextStyle: UIFont.TextStyle] = [.headline: .headline, .footnote: .footnote, .subheadline: .subheadline, .caption: .caption1]
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(type))
        let value = UIFontMetrics(forTextStyle: styles[style] ?? .body).scaledValue(for: size, compatibleWith: traits)
        return (value * 4).rounded() / 4
    }
}

// MARK: - Text that may hold formulas

/// A piece of a reply's text with its formulas drawn in the line. Text without one is exactly the `Text` it always was.
struct MathText: View {
    let text: String
    var size: CGFloat = 16.5
    var weight: KFont.Weight = .regular
    var style: Font.TextStyle = .body
    /// This text is still arriving: a formula shows once it is whole, never its source.
    var arriving = false
    var cursor = false
    /// In a table every formula stays on its cell's one line.
    var oneLine = false
    /// Holding the text offers Copy and Share.
    var copies = false

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.displayScale) private var scale
    @Environment(\.windowSize) private var window

    private enum Segment {
        case words(AttributedString)
        /// `source`: with its marks, as it was written. `heard`: its words for VoiceOver. `link`: it is part of a link.
        case formula(MathCache.Inline, source: String, heard: String, link: URL?)
    }

    var body: some View {
        let shown = (arriving ? MathScan.holdBack(text) : text) + (cursor ? " ▍" : "")
        let font = KFont.ui(size, weight, relativeTo: style)
        if let segments = segments(of: shown) {
            // A formula with no place to break that is wider than the screen gets its own line and scrolls.
            let room = max(160, window.width - 110)
            if !oneLine, segments.contains(where: { if case .formula(let f, _, _, _) = $0 { return f.widest > room } else { return false } }) {
                copying(segments, VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(split(segments, room: room).enumerated()), id: \.offset) { _, part in
                        if part.wide {
                            ScrollView(.horizontal) { joined(part.segments).font(font).fixedSize() }.scrollIndicators(.hidden)
                        } else {
                            joined(part.segments).font(font)
                        }
                    }
                })
            } else {
                copying(segments, joined(segments).font(font))
            }
        } else {
            Text(words(of: shown)).font(font)
        }
    }

    /// The text with its Markdown. Each weight of the app's font is a family of its own, so the system finds no bold or
    /// italic to go with it and draws both plain: they are named here, for every kind of line a reply has.
    private func words(of text: String) -> AttributedString {
        var out = MarkdownText.inline(text)
        for run in out.runs {
            guard let intent = run.inlinePresentationIntent, !intent.contains(.code) else { continue }
            let strong = intent.contains(.stronglyEmphasized), leaning = intent.contains(.emphasized)
            guard strong || leaning else { continue }
            let heavy = strong ? KFont.Weight.semibold : weight
            if leaning {
                out[run.range].font = KFont.slanted(MathSize.scaled(size, style, typeSize), heavy)
            } else {
                let font = KFont.ui(size, heavy, relativeTo: style)
                // A table's numbers keep their even width.
                out[run.range].font = oneLine ? font.monospacedDigit() : font
            }
            out[run.range].inlinePresentationIntent = intent.subtracting([.stronglyEmphasized, .emphasized])
        }
        return out
    }

    /// The system's own Copy and Share for text give nothing at all once a picture is in it, so these stand in for them:
    /// the whole paragraph, as they do, with each formula as it was written.
    @ViewBuilder
    private func copying(_ segments: [Segment], _ line: some View) -> some View {
        if copies {
            let whole = written(segments)
            line.textSelection(.disabled)
                .contextMenu {
                    Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = whole }
                    ShareLink("Share…", item: whole)
                }
        } else {
            line
        }
    }

    private func written(_ segments: [Segment]) -> String {
        let all = segments.map { segment in
            switch segment {
            case .words(let words): String(words.characters).replacingOccurrences(of: "\u{2060}", with: "")
            case .formula(_, let source, _, _): source
            }
        }.joined()
        return cursor ? all.replacingOccurrences(of: " ▍", with: "") : all
    }

    private func split(_ segments: [Segment], room: CGFloat) -> [(segments: [Segment], wide: Bool)] {
        var out: [(segments: [Segment], wide: Bool)] = []
        for segment in segments {
            if case .formula(let formula, _, _, _) = segment, formula.widest > room {
                out.append(([segment], true))
            } else if let last = out.last, !last.wide {
                out[out.count - 1].segments.append(segment)
            } else {
                out.append(([segment], false))
            }
        }
        return out
    }

    /// One `Text`: words, and pictures standing on the same baseline.
    private func joined(_ segments: [Segment]) -> Text {
        var line = LocalizedStringKey.StringInterpolation(literalCapacity: 0, interpolationCount: segments.count)
        for segment in segments {
            switch segment {
            case .words(let words): line.appendInterpolation(Text(words))
            case .formula(let formula, _, let heard, let link):
                // VoiceOver passes over a picture in a `Text`. The formula's words stand before it, too small to see, in
                // the text itself: a separate text for VoiceOver would leave the links without a place on the screen.
                var words = AttributedString(heard)
                words.font = .system(size: 0.01)
                words.foregroundColor = Color.clear
                words.link = link
                line.appendInterpolation(Text(words))
                for piece in formula.pieces {
                    // A tiny font: the text font's own depth would be added below the picture and push the lines apart. A
                    // table's cell has one line and keeps its font, so a formula alone in it stands level with its row.
                    let picture = Text(Image(uiImage: piece.image)).font(oneLine ? nil : Font.system(size: 1))
                        .baselineOffset(MathCache.standsLow ? 0 : -piece.descent)
                    line.appendInterpolation(link == nil ? picture : picture.foregroundStyle(Palette.goldText))
                }
            }
        }
        return Text(LocalizedStringKey(stringInterpolation: line))
    }

    /// Nil when there is no formula. The formulas are taken out before Markdown reads the text (its rules would eat
    /// `\(`, `_` and `*`), and put back where their marks end up.
    private func segments(of text: String) -> [Segment]? {
        guard MathScan.mayHold(text) else { return nil }
        let c = Array(text)
        let spans = MathScan.scan(c).spans
        guard !spans.isEmpty else { return nil }
        let mark: Character = "\u{E000}"
        var source = ""
        var at = 0
        for span in spans {
            source += String(c[at..<span.start]).replacingOccurrences(of: String(mark), with: "")
            source.append(mark)
            at = span.end
        }
        source += String(c[at...]).replacingOccurrences(of: String(mark), with: "")

        let points = MathSize.scaled(size, style, typeSize)
        let words = self.words(of: source)
        var out: [Segment] = []
        var start = words.startIndex
        var next = 0
        var index = words.startIndex
        func add(_ range: Range<AttributedString.Index>, before: Bool) {
            guard range.lowerBound < range.upperBound else { return }
            var piece = AttributedString(words[range])
            // A bracket, comma or hyphen touching a formula stays on its line.
            let glue = AttributedString("\u{2060}")
            if !out.isEmpty, let first = piece.characters.first, !first.isWhitespace { piece = glue + piece }
            if before, let last = piece.characters.last, !last.isWhitespace { piece += glue }
            out.append(.words(piece))
        }
        while index < words.endIndex {
            let after = words.characters.index(after: index)
            if words.characters[index] == mark, next < spans.count {
                add(start..<index, before: true)
                let span = spans[next]
                if let formula = MathCache.inline(span.tex, block: span.display, size: points, scale: scale) {
                    // Where the formula touches a word or a mark, its hidden words must not be a place to break the line.
                    let touches = (index > words.startIndex && !words.characters[words.characters.index(before: index)].isWhitespace)
                        || (after < words.endIndex && !words.characters[after].isWhitespace)
                    let heard = touches ? formula.spoken.replacingOccurrences(of: " ", with: "\u{A0}") + "\u{2060}" : formula.spoken
                    out.append(.formula(formula, source: String(c[span.start..<span.end]), heard: heard, link: words[index..<after].link))
                } else {
                    out.append(.words(MathText.source(span.tex)))
                }
                next += 1
                start = after
            }
            index = after
        }
        add(start..<words.endIndex, before: false)
        return out
    }

    /// A formula that cannot be read, as inline code looks.
    static func source(_ tex: String) -> AttributedString {
        var out = AttributedString(tex)
        out.font = .system(size: 14, design: .monospaced)
        out.foregroundColor = Palette.goldText
        out.backgroundColor = Palette.surface2
        return out
    }

    /// The size of the formulas in one line of text, for a table's rows and columns.
    static func measure(_ text: String, size: CGFloat, style: Font.TextStyle, typeSize: DynamicTypeSize, scale: CGFloat) -> CGSize {
        guard MathScan.mayHold(text) else { return .zero }
        let points = MathSize.scaled(size, style, typeSize)
        var out = CGSize.zero
        for span in MathScan.scan(Array(text)).spans {
            guard let formula = MathCache.inline(span.tex, block: span.display, size: points, scale: scale) else { continue }
            out.width += formula.width
            out.height = max(out.height, formula.height)
        }
        return out
    }
}

// MARK: - A formula on its own

/// One or more formulas on their own lines, centred; wider than the reply they scroll sideways. What cannot be read is
/// shown as its source, in the reply's code block.
struct MathBlock: View {
    let source: String
    var size: CGFloat = 16.5

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let points = MathSize.scaled(size * 1.06, .body, typeSize)
        let made = MathScan.formulas(source).map { MathCache.block($0, size: points) }
        let formulas = made.compactMap { $0 }
        if !formulas.isEmpty, formulas.count == made.count {
            VStack(spacing: 12) {
                ForEach(Array(formulas.enumerated()), id: \.offset) { _, formula in
                    ViewThatFits(in: .horizontal) {
                        MathDrawing(formula: formula).frame(maxWidth: .infinity)
                        ScrollView(.horizontal) { MathDrawing(formula: formula) }.scrollIndicators(.hidden)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(formula.spoken)
                    .accessibilityAddTraits(.isStaticText)
                }
            }
            .padding(.vertical, 5)
            .contentShape(Rectangle())
            .contextMenu { Button("Copy formula", systemImage: "doc.on.doc") { UIPasteboard.general.string = source } }
            .accessibilityAction(named: "Copy formula") { UIPasteboard.general.string = source }
        } else {
            SyntaxCodeBlock(language: "latex", text: source)
        }
    }
}

/// The outlines, filled with the text colour. A very wide one is drawn in strips, each within what the screen can hold.
private struct MathDrawing: View {
    let formula: MathCache.Block
    private static let strip: CGFloat = 1000

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<max(1, Int((formula.size.width / Self.strip).rounded(.up))), id: \.self) { index in
                Canvas { context, _ in
                    context.translateBy(x: -CGFloat(index) * Self.strip, y: 0)
                    context.fill(formula.letters, with: .color(Palette.ink))
                    context.fill(formula.rules, with: .color(Palette.ink))
                }
                .frame(width: min(Self.strip, formula.size.width - CGFloat(index) * Self.strip), height: formula.size.height)
            }
        }
    }
}
