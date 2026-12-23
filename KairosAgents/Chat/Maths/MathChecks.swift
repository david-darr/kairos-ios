#if DEBUG
import SwiftUI
import UIKit

// Debug only: the checks for formulas in replies, and pages of them for pictures (`-kDebugView chat.maths…`).

enum MathChecks {
    private static func spans(_ text: String) -> [MathScan.Span] { MathScan.scan(Array(text)).spans }
    private static func picture(_ tex: String, size: CGFloat = 16) throws -> MathPicture { try MathLayout(size: size).block(try MathParser.parse(tex)) }
    private static func box(_ tex: String, level: Int = 0) throws -> MathBox { try MathLayout(size: 16).box(try MathParser.parse(tex), MathStyle(level: level)) }

    /// A table cell's text as it is drawn.
    @MainActor
    private static func cellHeight(_ text: String) throws -> CGFloat {
        let cell = MathText(text: text, size: 14.5, style: .footnote, oneLine: true)
        guard let image = ImageRenderer(content: cell).uiImage else { throw CheckFailed("\(text) not drawn") }
        return image.size.height
    }

    /// How dark the last column of pixels is, 0 to 255.
    @MainActor
    private static func inkAtEnd(_ view: some View) throws -> Int {
        guard let image = try drawn(view).cgImage else { throw CheckFailed("not drawn") }
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        try pixels.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw CheckFailed("no picture") }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return (0..<image.height).map { Int(pixels[($0 * image.width + image.width - 1) * 4 + 3]) }.max() ?? 0
    }

    @MainActor
    private static func drawn(_ view: some View) throws -> UIImage {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 3
        guard let image = renderer.uiImage else { throw CheckFailed("not drawn") }
        return image
    }

    /// Bold is as wide as the heavier cut, italic is about as wide as plain, drawn otherwise and not cut off: in every size and kind of line.
    @MainActor
    private static func emphasis() throws -> String {
        let link = "](https://example.com)"
        let kinds: [(String, CGFloat, Font.TextStyle, Bool)] = [("paragraph", 16.5, .body, false), ("quote", 16, .body, false), ("table", 14.5, .footnote, true)]
        for (kind, size, style, oneLine) in kinds {
            @MainActor func width(_ text: String) throws -> CGFloat { try drawn(MathText(text: text, size: size, style: style, oneLine: oneLine)).size.width }
            func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 0.7 }
            let plain = try width("Bold words"), heavy = try drawn(Text(verbatim: "Bold words").font(KFont.ui(size, .semibold, relativeTo: style))).size.width
            try expect(heavy > plain + 1.5, "\(kind): the two cuts are as wide, \(plain)")
            let bold = try width("**Bold words**"), linked = try width("[**Bold words**" + link), both = try width("***Bold words***"), italic = try width("*Bold words*")
            let beside = try width("**Bold words** $x$"), plainBeside = try width("Bold words $x$")
            try expect(near(bold, heavy), "\(kind): bold is \(bold) wide, not \(heavy)")
            try expect(near(linked, heavy), "\(kind): bold is lost in a link")
            try expect(both > heavy - 0.7 && both < heavy + size * 0.2, "\(kind): bold is lost with italic")
            try expect(near(beside - plainBeside, heavy - plain), "\(kind): bold is lost beside a formula")
            @MainActor func picture(_ text: String) throws -> Data? { try drawn(MathText(text: text, size: size, style: style, oneLine: oneLine)).pngData() }
            let drawnPlain = try picture("Bold words"), drawnItalic = try picture("*Bold words*"), drawnBold = try picture("**Bold words**"), drawnBoth = try picture("***Bold words***")
            try expect(italic > plain - 0.7 && italic < plain + size * 0.2 && drawnItalic != drawnPlain, "\(kind): italic is lost")
            try expect(drawnBoth != drawnBold, "\(kind): italic is lost with bold")
            let end = try inkAtEnd(MathText(text: "*second*", size: size, style: style, oneLine: oneLine))
            try expect(end == 0, "\(kind): the last leaning letter is cut off, ink \(end)")
        }
        // What the system makes of them alone, as it was before.
        @MainActor func alone(_ text: String) throws -> Data? { try drawn(Text(MarkdownText.inline(text)).font(KFont.ui(16.5))).pngData() }
        let plain = try alone("Bold words"), bold = try alone("**Bold words**"), italic = try alone("*Bold words*")
        return "3 kinds of line; the system alone \(bold == plain ? "loses" : "keeps") bold, \(italic == plain ? "loses" : "keeps") italic; a leaning end without room has ink \(try inkAtEnd(Text(verbatim: "second").font(KFont.slanted(16.5))))"
    }

    /// Every one is read and drawn with ink.
    private static func draws(_ list: [String]) throws -> String {
        for tex in list {
            do {
                let made = try picture(tex)
                try expect(!made.isEmpty && made.width > 0 && made.ascent + made.descent > 1, "nothing drawn for \(tex)")
            } catch { throw CheckFailed("\(tex): \(error)") }
        }
        return "\(list.count) formulas drawn"
    }

    private static func isMaths(_ list: [String], _ wanted: Bool) throws -> String {
        for text in list {
            let found = spans(text)
            try expect(found.isEmpty != wanted, "\(text) → \(found.map(\.tex))")
        }
        return "\(list.count) lines"
    }

    private static func says(_ list: [(String, String)]) throws -> String {
        for (tex, words) in list {
            let said = MathCache.spoken(tex)
            try expect(said == words, "\(tex) said “\(said)”, not “\(words)”")
        }
        return list.first.map { "\($0.0) → \($0.1)" } ?? ""
    }

    private static func count(_ blocks: [MarkdownText.Block]) -> Int { blocks.filter { if case .math = $0 { return true } else { return false } }.count }

    static func run() async -> [CheckOutcome] {
        await runChecks([
            ("The maths font and its table are on this iPhone", {
                let face = MathFace.shared
                try expect(face.name.hasPrefix("STIXTwoMath") && face.hasTable, "font \(face.name), table \(face.hasTable)")
                try expect(face.constant(.axis) > 0.2 && face.constant(.axis) < 0.35, "axis \(face.constant(.axis))")
                return "\(face.name), axis \(face.constant(.axis)), powers at \(face.scriptScale)"
            }),
            ("Money is never maths", {
                // The desktop's own list (scripts/test_chat_math.cjs) and a few more.
                try isMaths(["$5 and $10", "$5-$10", "costs $5, or $6 with tax", "$1.50/$2.00", "US$5 = C$7", "from $20k to $30k", "between $5 and 10$ more",
                             "$5, $10, $15", "**$5**-**$10**", "a $5 or 10$ note", "$ 5 $", "about $5", "US$5 or US$10", "$1,000 and $2,000.50", "a $100k plan, or $2M",
                             "I paid 5$ and 6$", "$5/month + tax, or 10$", "It was $30 (now $20)", "Budget: $4-5k; spend: $3k", "\\$5 and \\$6", "earn $$$ fast, $$$ now",
                             "- $5\n- $10", "$5\n\n$10", "Pay $5=five or $6", "it costs $$ a lot"], false)
            }),
            ("Shell and code names, links and escaped brackets are never maths", {
                try isMaths(["$HOME", "$HOME/bin:$PATH", "echo $HOME and $USER", "$AAPL,$MSFT", "$HOME/$USER/bin", "`$x^2$`", "``a $x$ b``", "`\\(x\\)`", "```sh\necho $A $B\n```",
                             "[$5](https://x.example/?a=$b$)", "https://x.example/$a$/b", "\\$x\\$", "see \\[1\\] and \\[note\\]", "\\(optional\\)", "\\[sic\\]"], false)
            }),
            ("Prices in a table stay, a bar inside a formula too", {
                let blocks = MarkdownText.parse("| Item | Price |\n|---|---|\n| Tea | $5 |\n| Cake | $10 |\n| $|x|$ | $6 |\n| $P(A \\| B)$ | 2 |\n|$5|$6|")
                guard case .table(let header, let rows)? = blocks.first, blocks.count == 1 else { throw CheckFailed("not one table: \(blocks)") }
                try expect(header == ["Item", "Price"] && rows == [["Tea", "$5"], ["Cake", "$10"], ["$|x|$", "$6"], ["$P(A | B)$", "2"], ["$5", "$6"]], "\(rows)")
                try expect(spans("$5").isEmpty && spans("$|x|$").count == 1 && spans("$P(A | B)$").count == 1, "a cell is read wrong")
                return "5 rows of 2 cells"
            }),
            ("Every way to write a formula in a line", {
                try isMaths(["\\(x^2\\)", "so $x$ is", "$x^2 + 1$.", "($n$)", "$ABC$", "$f(x)$", "$\\alpha$", "$3 \\times 4$", "$x_1, x_2$", "$n$-th", "$$a+b$$", "\\[a+b\\]", "Let $x$ and $5$ of them", "$10x + 5$", "$3 \\text{ apples}$",
                             "$|x|$", "$P(A|B)$", "$a = b$", "$10^{-3}$", "当$x$时", "$x'$", "$\\text{cost} = \\$5$"], true)
            }),
            ("A lone dollar needs all three rules", {
                try isMaths(["$ x$", "$x $", "$x$5", "$x$th", "a$x$", "$see the notes$", "$a and b$", "$5 of them$", "$x\n\ny$"], false)
            }),
            ("Blocks: every fence and pair of marks", {
                let sources = ["$$x^2$$", "\\[x^2\\]", "$$\nx^2\n$$", "\\[\nx^2\n\\]", "```math\nx^2\n```", "```latex\nx^2\n```", "```latex\n\\[x^2\\]\n```"]
                for source in sources {
                    let blocks = MarkdownText.parse(source)
                    guard blocks.count == 1, case .math(let tex)? = blocks.first else { throw CheckFailed("\(source) → \(blocks)") }
                    try expect(MathScan.formulas(tex) == ["x^2"], "\(source) gave \(tex)")
                }
                return "\(sources.count) ways, all x²"
            }),
            ("A formula over many lines is one block", {
                let text = "Then\n$$\n\\begin{aligned}\na &= b \\\\\n+ c &= d % a remark\n\\end{aligned}\n$$\nand so on.\n- one\n- \\[\n  y = 1\n  \\]\n> \\[ a\n> + b \\]"
                let blocks = MarkdownText.parse(text)
                try expect(blocks.count == 6 && count(blocks) == 1, "\(blocks)")
                guard case .math(let tex) = blocks[1] else { throw CheckFailed("second is \(blocks[1])") }
                try expect(!tex.contains("remark") && tex.contains("+ c"), tex)
                guard case .bullet(let item, _, _) = blocks[4], case .quote(let quote) = blocks[5] else { throw CheckFailed("\(blocks.suffix(2))") }
                try expect(spans(item).first?.tex == "y = 1" && spans(quote).first?.tex == "a + b", "\(item) / \(quote)")
                return "paragraph, formula, paragraph, 2 items, quote"
            }),
            ("Text without formulas is read as before", {
                let text = "# Plan\nIt costs $5, or $6 with tax.\nSee `$HOME`.\n\n- [x] a\n1. b\n> [!NOTE] c\n```sh\necho $HOME $$ \\[\n```\n---\nit costs $$ a lot\n\nand \\[ more"
                let blocks = MarkdownText.parse(text)
                try expect(blocks == [.heading(level: 1, text: "Plan"), .paragraph("It costs $5, or $6 with tax.\nSee `$HOME`."), .bullet(text: "a", depth: 0, checked: true),
                                      .numbered(mark: "1.", text: "b"), .note("c"), .code(language: "sh", text: "echo $HOME $$ \\["), .rule,
                                      .paragraph("it costs $$ a lot"), .paragraph("and \\[ more")], "\(blocks)")
                return "\(blocks.count) blocks, none maths"
            }),
            ("Fractions, powers and roots", {
                try draws(["\\frac{a}{b}", "\\frac12", "\\dfrac{1}{1+\\frac{1}{x}}", "\\tfrac{1}{2}", "\\cfrac{1}{2}", "{a \\over b}", "\\binom{n}{k}", "{n \\choose k}", "x^2", "x_i",
                           "x_i^2", "x^{y^{z}}", "x''", "x'^2", "{}_a^b X", "e^{-x^2/2}", "\\sqrt{x}", "\\sqrt[3]{x}", "\\sqrt{\\frac{a}{\\sqrt{b}}}", "a^\\frac{1}{2}"])
            }),
            ("Sums, products, integrals and limits", {
                try draws(["\\sum_{i=1}^n i", "\\prod_{k}", "\\int_0^1 f(x)\\,dx", "\\iint_D", "\\iiint", "\\oint_C", "\\lim_{x \\to 0} f(x)", "\\max_{a \\in A}", "\\bigcup_i A_i", "\\bigoplus",
                           "\\sum\\nolimits_i", "\\int\\limits_a^b", "\\operatorname*{arg\\,max}_x", "\\sum_{\\substack{i<n \\\\ i \\ne j}} x", "\\coprod", "\\bigwedge"])
            }),
            ("Greek letters and alphabets", {
                let small = "alpha beta gamma delta epsilon varepsilon zeta eta theta vartheta iota kappa lambda mu nu xi pi varpi rho varrho sigma varsigma tau upsilon phi varphi chi psi omega Gamma Delta Theta Lambda Xi Pi Sigma Upsilon Phi Psi Omega"
                var list = small.split(separator: " ").map { "\\" + $0 }
                for style in ["mathbf", "mathbb", "mathcal", "mathfrak", "mathrm", "mathit", "mathsf", "mathtt", "boldsymbol"] { list.append("\\\(style){ABCHILMRZ abeghowz 12}") }
                return try draws(list + ["\\mathbf{\\Gamma}", "\\boldsymbol{\\alpha}", "\\ell", "\\hbar", "\\Re", "\\aleph"])
            }),
            ("Every known sign has a shape", {
                var bad: [String] = []
                for (name, symbol) in MathSymbols.commands { if (try? picture("\\" + name))?.isEmpty != false { bad.append(name + symbol.text) } }
                for name in MathSymbols.operators.keys where (try? picture("\\" + name))?.isEmpty != false { bad.append(name) }
                for name in MathSymbols.negated.keys where (try? picture("\\not" + (name.first!.isLetter ? "\\" : "") + name))?.isEmpty != false { bad.append("not " + name) }
                try expect(bad.isEmpty, bad.sorted().joined(separator: " "))
                return "\(MathSymbols.commands.count + MathSymbols.operators.count) names"
            }),
            ("Brackets that grow, matrices and cases", {
                try draws(["\\left( \\frac{a}{b} \\right)", "\\left[ x \\right)", "\\left. \\frac{df}{dx} \\right|_{x=0}", "\\left\\{ x \\middle| x > 0 \\right\\}", "\\left\\| x \\right\\|", "\\bigl( x \\Bigr)",
                           "\\left\\lfloor x \\right\\rfloor", "\\begin{pmatrix} a & b \\\\ c & d \\end{pmatrix}", "\\begin{bmatrix} 1 \\\\ 2 \\\\ 3 \\\\ 4 \\\\ 5 \\\\ 6 \\\\ 7 \\end{bmatrix}", "\\begin{vmatrix} a & b \\\\ c & d \\end{vmatrix}",
                           "\\begin{cases} x & x > 0 \\\\ -x & \\text{otherwise} \\end{cases}", "\\begin{array}{c|c} a & b \\\\ \\hline c & d \\end{array}", "\\begin{smallmatrix} a & b \\end{smallmatrix}"])
            }),
            ("Aligned lines, accents, words and spaces", {
                try draws(["\\begin{aligned} a &= b \\\\ &= c \\end{aligned}", "\\begin{align*} a &= b & c &= d \\\\[4pt] e &= f \\end{align*}", "\\begin{gathered} a \\\\ b \\end{gathered}", "a \\\\ b", "a &= b \\\\ c &= d",
                           "\\hat{x}", "\\bar x", "\\vec{v}", "\\dot x", "\\ddot{x}", "\\tilde n", "\\widehat{abc}", "\\overline{AB}", "\\underline{x}", "\\overrightarrow{AB}", "\\overbrace{a+b}^{n}", "\\underbrace{a+b}_{2}",
                           "\\text{if } x > 0", "\\text{for $n$ even}", "a\\,b\\:c\\;d\\!e\\quad f\\qquad g\\ h", "\\boxed{x}", "\\cancel{x}", "\\xrightarrow[b]{a}", "\\overset{!}{=}", "\\underset{x}{y}", "a \\equiv b \\pmod{n}", "x \\tag{1}", "\\color{red} x", "{\\bf v}"])
            }),
            ("What cannot be read shows its source, never a crash", {
                let broken = ["\\frac{a}", "\\frac", "{x", "x}", "\\foo{x}", "\\left( x", "x \\right)", "\\begin{matrix} a", "\\begin{pmatrix} a \\end{bmatrix}", "x^", "x_", "x^2^3", "\\sqrt[3", "&", "\\begin{foo} \\end{foo}",
                              "\\", "\\text{a", "\\end{x}", "\\left", "^", "_{}_{}", "\\documentclass{article}", "\\hspace{banana}", "\\not", "\\begin", "\\text{😀}", "\u{0}\\"]
                for tex in broken {
                    try expect(MathCache.inline(tex, block: false, size: 16, scale: 3) == nil && MathCache.block(tex, size: 16) == nil, "\(tex) was drawn")
                    try expect(String(MathText.source(tex).characters) == tex, "the source is changed")
                }
                return "\(broken.count) broken formulas"
            }),
            ("An unfinished block waits while it arrives, then is text", {
                let text = "So\n\n$$\nx^2 + 1"
                try expect(MarkdownText.parse(text, arriving: true) == [.paragraph("So"), .mathOpen("x^2 + 1")], "arriving: \(MarkdownText.parse(text, arriving: true))")
                try expect(MarkdownText.parse(text) == [.paragraph("So"), .paragraph("$$\nx^2 + 1")], "\(MarkdownText.parse(text))")
                try expect(MarkdownText.parse("```math\nx") == [.math("x")] && MarkdownText.parse("```math\nx", arriving: true) == [.mathOpen("x")], "an open fence")
                return "$$ with no end"
            }),
            ("Very deep and very long", {
                func deep(_ n: Int) -> String { String(repeating: "\\sqrt{", count: n) + "x" + String(repeating: "}", count: n) }
                _ = try picture(deep(12))
                try expect(MathCache.block(deep(3000), size: 16) == nil && MathCache.block(String(repeating: "{", count: 9000), size: 16) == nil, "3000 deep was drawn")
                let long = (1...300).map { "x_{\($0)}" }.joined(separator: " + ")
                let block = try picture(long)
                try expect(block.width > 6000, "only \(block.width) wide")
                guard let line = MathCache.inline(long, block: false, size: 16, scale: 3) else { throw CheckFailed("the long one is not drawn") }
                try expect(line.pieces.count > 100 && line.widest < 120, "\(line.pieces.count) pieces, widest \(line.widest)")
                return "12 roots; 300 terms, \(Int(block.width)) pt, \(line.pieces.count) places to wrap"
            }),
            ("Fractions and powers stand where they should", {
                let fraction = try box("\\frac{a}{b}"), letter = try box("x")
                try expect(fraction.ascent > letter.ascent * 1.8 && fraction.descent > 6, "fraction \(fraction.ascent)/\(fraction.descent)")
                let power = try box("x^2"), index = try box("x_2"), both = try box("x_2^2")
                try expect(power.ascent > letter.ascent + 2 && power.descent < 1, "power \(power.ascent)/\(power.descent)")
                try expect(index.descent > 1.5 && abs(index.ascent - letter.ascent) < 1, "index \(index.descent)")
                try expect(both.height > power.height && both.width < power.width + index.width, "both \(both.height)")
                return "x² rises \(Int((power.ascent - letter.ascent) * 10)) tenths of a point"
            }),
            ("Limits go above and below in a block, beside in a line", {
                for tex in ["\\sum_{i=1}^{n}", "\\lim_{x \\to 0}"] {
                    let block = try box(tex), line = try box(tex, level: 1)
                    try expect(block.height > line.height && block.width < line.width, "\(tex): \(block.width)×\(block.height) and \(line.width)×\(line.height)")
                }
                let block = try box("\\int_0^1"), plain = try box("\\int")
                try expect(block.width > plain.width + 3, "the integral's limits are not beside it")
                return "sum and lim move, the integral does not"
            }),
            ("Brackets and roots are as tall as what they hold", {
                for inside in ["x", "\\frac{a}{b}", "\\frac{\\frac{a}{b}}{\\frac{c}{d}}", "\\begin{matrix} 1\\\\2\\\\3\\\\4\\\\5\\\\6\\\\7\\\\8\\\\9 \\end{matrix}"] {
                    let inner = try box(inside), fenced = try box("\\left( \(inside) \\right)"), root = try box("\\sqrt{\(inside)}")
                    try expect(fenced.height >= inner.height * 0.9 && fenced.height < inner.height * 1.35 + 14, "\(inside): \(inner.height) in \(fenced.height)")
                    try expect(root.ascent > inner.ascent + 0.8 && root.height < inner.height * 1.3 + 16, "root of \(inside): \(inner.height) in \(root.height)")
                }
                return "1 to 9 rows"
            }),
            ("Nothing is cut off, and simple formulas keep the line's height", {
                for tex in ["f", "\\hat{A}", "\\int", "y^2", "\\sqrt{f}", "\\vec{F}", "j", "\\overline{A}"] {
                    let made = try picture(tex)
                    let ink = made.letters.boundingBoxOfPath.union(made.rules.isEmpty ? .null : made.rules.boundingBoxOfPath)
                    try expect(ink.maxY <= made.ascent + 0.01 && -ink.minY <= made.descent + 0.01 && ink.maxX <= made.width - made.left + 0.01 && -ink.minX <= made.left + 0.01, tex)
                }
                let font = try expectFont("Jost-Regular", 16.5)
                for tex in ["x", "x^2", "x_i", "a+b", "\\alpha", "f(x)", "x_i^2", "\\sqrt{x}", "\\sum_i x_i", "f'(x)", "x_j",
                            "\\sum_{i=1}^{n} x_i", "\\sum_j x", "\\prod_{k} k", "\\int_0^1 f", "\\log_2 n"] {
                    guard let made = MathCache.inline(tex, block: false, size: 16.5, scale: 3) else { throw CheckFailed("\(tex) not drawn") }
                    let up = made.pieces.map { $0.height - $0.descent }.max() ?? 0, down = made.pieces.map(\.descent).max() ?? 0
                    try expect(up <= font.ascender + 0.5 && down <= -font.descender + 0.5, "\(tex): \(up) up, \(down) down; the line has \(font.ascender), \(-font.descender)")
                }
                return "the line is \(Int(font.lineHeight)) pt"
            }),
            ("A formula alone in a table's cell has the height of its row's words", {
                let words = try cellHeight("x"), formula = try cellHeight("$x$")
                try expect(abs(words - formula) <= 1, "words \(words), formula \(formula)")
                return "\(Int(words)) and \(Int(formula)) pt"
            }),
            ("Bold and italic are drawn, in every kind of line", { try emphasis() }),
            ("Bold and italic in a link's words, and only there", {
                let kinds = [("[**a b**](https://example.com)", "a b"), ("see [the *a* one](https://example.com) x", "see the a one x"),
                             ("[__a__ and ***b***](https://example.com)", "a and b"), ("[snake_case_name](https://example.com)", "snake_case_name"),
                             ("[2 * 3 * 4](https://example.com)", "2 * 3 * 4"), ("`[**a**](b)` c", "[**a**](b) c"), ("\\[*a*\\](b)", "[a](b)")]
                for (text, plain) in kinds {
                    let got = LinkMarks.inline(text)
                    try expect(String(got.characters) == plain, "\(text) became \(String(got.characters))")
                }
                func has(_ text: String, _ word: String, _ intent: InlinePresentationIntent) -> Bool {
                    let got = LinkMarks.inline(text)
                    guard let range = got.range(of: word) else { return false }
                    return got[range].inlinePresentationIntent == intent && got[range].link != nil
                }
                try expect(has(kinds[0].0, "a b", .stronglyEmphasized), "bold is lost")
                try expect(has(kinds[1].0, "a", .emphasized), "italic is lost")
                try expect(has(kinds[2].0, "b", [.emphasized, .stronglyEmphasized]), "both are lost")
                let system = MarkdownText.inline(kinds[0].0).runs.contains { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true }
                return "\(kinds.count) lines; the system alone \(system ? "keeps" : "drops") it"
            }),
            ("Formulas in words", {
                try says([("x^2 + \\frac{1}{2}", "x squared plus 1 over 2"), ("\\frac{x^2+1}{2}", "x squared plus 1, all over 2"), ("a^2 + b^2 = c^2", "a squared plus b squared equals c squared"),
                          ("\\sqrt{x}", "the square root of x"), ("\\sum_{i=1}^{n} i", "the sum from i equals 1 to n of i"), ("\\int_0^1 f(x)\\,dx", "the integral from 0 to 1 of f of x d x"),
                          ("\\lim_{x \\to 0} f(x)", "the limit as x approaches 0 of f of x"), ("x_i^n", "x sub i to the n"), ("\\alpha \\leq \\beta", "alpha is less than or equal to beta"),
                          ("e^{-x}", "e to the minus x"), ("\\sin\\theta", "sine theta"), ("\\log_2 8", "log base 2 8"), ("\\left| x \\right|", "the absolute value of x, end absolute value"),
                          ("\\vec{v}", "vector v"), ("\\hat{y}", "y hat"), ("\\mathbf{A}^T", "bold A transpose"), ("\\binom{n}{k}", "n choose k"), ("x \\in \\mathbb{R}", "x in R"),
                          ("\\frac{1}{x+1}", "1 over, x plus 1, end fraction"), ("\\begin{pmatrix} 1 & 2 \\\\ 3 & 4 \\end{pmatrix}", "2 by 2 matrix, row 1: 1, 2; row 2: 3, 4; end matrix")])
            }),
            ("Read aloud says formulas in words and leaves code", {
                let said = MathSpeech.plain("If $x^2$ is \\(\\frac{1}{2}\\), pay $5 or $6.\n```math\n\\pi\n```\nrun `$HOME`")
                try expect(said == "If x squared is 1 over 2, pay $5 or $6.\npi\nrun `$HOME`", said)
                return said.replacingOccurrences(of: "\n", with: " / ")
            }),
            ("A streaming reply never shows a formula's source", {
                let text = "The area is $A = \\pi r^2$ here, so \\(x_1 + 2\\) and\n\n$$\n\\sum_{i=1}^n \\frac{1}{i}\n- 1\n$$\n\nThen \\[ e^{i\\pi} = -1 \\] and it costs $5, or $6 with tax.\n\n```math\n\\int x\n```\nDone."
                var most = 0
                for end in text.indices {
                    let blocks = MarkdownText.parse(String(text[..<end]), arriving: true)
                    most = max(most, blocks.count)
                    for (index, block) in blocks.enumerated() {
                        let last = index == blocks.count - 1
                        switch block {
                        case .paragraph(let words), .bullet(let words, _, _):
                            let shown = last ? MathScan.holdBack(words) : words
                            let c = Array(shown)
                            var left = ""
                            var at = 0
                            for span in MathScan.scan(c).spans { left += String(c[at..<span.start]); at = span.end }
                            left += String(c[at...])
                            try expect(!left.contains("\\") && !left.contains("^") && !left.contains("$A") && !left.contains("$$"), "“\(left)” after \(end.utf16Offset(in: text)) letters")
                        case .mathOpen: try expect(last, "an unfinished formula is not last")
                        case .math: break
                        default: throw CheckFailed("\(block)")
                        }
                    }
                }
                return "\(text.count) steps, at most \(most) blocks"
            }),
            ("A price in a streaming reply is not held back", {
                for text in ["It costs $5", "It costs $5 and", "set $HOME", "$20 bills are", "costs $5, or"] { try expect(MathScan.holdBack(text) == text, "held: \(text) → \(MathScan.holdBack(text))") }
                for (text, shown) in [("so $x", "so"), ("so \\(x^2 + ", "so"), ("so \\", "so"), ("so $\\frac{1}{", "so"), ("so $", "so")] { try expect(MathScan.holdBack(text) == shown, "\(text) → \(MathScan.holdBack(text))") }
                return "5 shown, 5 held"
            }),
            ("Each formula is made once, and 100 are quick", {
                let list = (1...100).map { "\\frac{x_{\($0)}^2 + \\sqrt{y}}{\($0)} = \\sum_{i=1}^{\($0)} a_i" }
                let clock = ContinuousClock()
                let first = clock.measure { for tex in list { _ = MathCache.inline(tex, block: false, size: 16.5, scale: 3) } }
                let before = MathCache.made
                let again = clock.measure { for tex in list { _ = MathCache.inline(tex, block: false, size: 16.5, scale: 3) } }
                try expect(MathCache.made == before, "\(MathCache.made - before) were made again")
                try expect(first < .milliseconds(1500) && again < .milliseconds(20), "\(first) then \(again)")
                return "100 in \(first.formatted(.units(allowed: [.milliseconds]))), again in \(again.formatted(.units(allowed: [.microseconds])))"
            }),
            ("Formulas grow with the text size and take the text's colour", {
                let usual = MathSize.scaled(16.5, .body, .large), large = MathSize.scaled(16.5, .body, .accessibility3)
                try expect(abs(usual - 16.5) < 0.3 && large > 30, "\(usual), \(large)")
                guard let made = MathCache.inline("x^2", block: false, size: usual, scale: 3), let big = MathCache.inline("x^2", block: false, size: large, scale: 3) else { throw CheckFailed("not drawn") }
                try expect(big.height > made.height * 1.7, "\(made.height) and \(big.height)")
                try expect(made.pieces.allSatisfy { $0.image.renderingMode == .alwaysTemplate }, "the picture keeps its own colour")
                return "16.5 pt becomes \(large)"
            }),
        ])
    }

    private static func expectFont(_ name: String, _ size: CGFloat) throws -> UIFont {
        guard let font = UIFont(name: name, size: size) else { throw CheckFailed("no \(name)") }
        return font
    }
}

/// Pictures: made-up replies with formulas, drawn as the chat draws them.
struct MathPage: View {
    let name: String

    var body: some View {
        ScrollView {
            MarkdownText(text: MathPage.replies[name] ?? "No page \(name)")
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
        }
        .scrollIndicators(.hidden)
        .kScreen()
    }

    static let replies: [String: String] = [
        "5": """
        ## A **bold** and *italic* heading

        Plain words, **bold words**, *italic words*, ***both at once***, ~~struck out~~ and `code`.

        A [**bold link**](https://example.com/a), a [plain link](https://example.com/b), an [*italic link*](https://example.com/c) and **`bold code`**.

        **Bold beside** $x^2$, *italic beside* $y_1$, at $\\frac{1}{2}$ **of it**, and **with $E$ inside**.

        - **A bold start:** then plain words, *leaning ones* and plain again, long enough for a second line.
        - Plain, then **bold at the end**

        1. **First** and *second*

        > A quote with **bold** and *italic* words.

        > [!NOTE]
        > A note with **bold** and *italic* words.

        | Item | **Bold** head | Price |
        |---|---|---|
        | **Total** | *leaning* | **$12.50** |
        | Tea | plain | $11.10 |
        """,
        "1": """
        ## The quadratic formula

        For $ax^2 + bx + c = 0$ with $a \\ne 0$, the roots are:

        $$x = \\frac{-b \\pm \\sqrt{b^2 - 4ac}}{2a}$$

        The part under the root, \\(\\Delta = b^2 - 4ac\\), tells you how many real roots there are. If \\(\\Delta > 0\\) there are two, and if $\\Delta = 0$ just one, at $x = -\\frac{b}{2a}$. This is a plain line of text so the spacing can be compared.

        - A ticket costs $5, or $6 with tax.
        - The mean is $\\bar{x} = \\frac{1}{n}\\sum_{i=1}^{n} x_i$ and the spread is $\\sigma$.
        - Two points are $\\sqrt{(x_2 - x_1)^2 + (y_2 - y_1)^2}$ apart.

        \\[
        \\int_{-\\infty}^{\\infty} e^{-x^2}\\,dx = \\sqrt{\\pi}
        \\]

        **Bold words** beside $x$, and **bold words** in

        a **bold words** line with no formula. Shell names like `$HOME` and prices from $5-$10 stay as they are.
        """,
        "2": """
        $$\\sum_{k=0}^{n} \\binom{n}{k} x^k = (1+x)^n, \\qquad \\prod_{p} \\frac{1}{1-p^{-s}} = \\zeta(s)$$

        $$\\lim_{h \\to 0} \\frac{f(x+h)-f(x)}{h} = f'(x)$$

        $$A = \\begin{pmatrix} 1 & 2 & 3 \\\\ 4 & 5 & 6 \\\\ 7 & 8 & 9 \\end{pmatrix}, \\quad \\det \\begin{vmatrix} a & b \\\\ c & d \\end{vmatrix} = ad - bc$$

        $$|x| = \\begin{cases} x & \\text{if } x \\ge 0 \\\\ -x & \\text{otherwise} \\end{cases}$$

        $$\\begin{aligned} (a+b)^2 &= (a+b)(a+b) \\\\ &= a^2 + 2ab + b^2 \\end{aligned}$$

        $$\\left( \\sum_{i=1}^{n} \\frac{x_i}{\\sqrt[3]{y_i}} \\right)^2 \\le \\left[ \\frac{1}{1 + \\frac{1}{1 + \\frac{1}{x}}} \\right]$$
        """,
        "3": """
        Accents $\\hat{x}, \\bar{y}, \\vec{v}, \\dot{q}, \\ddot{q}, \\tilde{n}, \\widehat{abc}, \\overline{AB}$ and letters $\\mathbf{v}, \\mathbb{R}, \\mathcal{L}, \\mathfrak{g}, \\alpha, \\beta, \\Gamma, \\Omega$.

        $$\\nabla \\times \\vec{E} = -\\frac{\\partial \\vec{B}}{\\partial t}, \\quad \\oint_C \\vec{B} \\cdot d\\vec{l} = \\mu_0 I$$

        $$\\underbrace{1 + 1 + \\dots + 1}_{n \\text{ times}} = n, \\quad \\overrightarrow{AB} \\xrightarrow{\\;f\\;} \\boxed{\\frac{a}{b}}$$

        $$f(x) = a_0 + a_1 x + a_2 x^2 + a_3 x^3 + a_4 x^4 + a_5 x^5 + a_6 x^6 + a_7 x^7 + \\cdots + a_n x^n$$

        A long one in a line wraps at its signs: $y = b_0 + b_1 x_1 + b_2 x_2 + b_3 x_3 + b_4 x_4 + b_5 x_5 + \\varepsilon$, then goes on.

        Broken: $\\foo{x} + 1$ and \\(\\frac{a}\\).

        $$\\begin{pmatrix} a & b$$

        ```math
        P(A \\mid B) = \\frac{P(B \\mid A)\\,P(A)}{P(B)}
        ```
        """,
        "4": """
        ### Where $E = mc^2$ comes from

        | Shape | Area | Price |
        |---|---|---|
        | Circle | $\\pi r^2$ | $5 |
        | Triangle | $\\frac{1}{2}bh$ | $10 |
        | Sector | $\\frac{\\theta}{360} \\pi r^2$ | $12.50 |

        1. Start from $F = ma$.
        2. Then \\(W = \\int F\\,dx\\), see [the notes for $W$](https://example.com).
        3. **Done** when $\\epsilon < 10^{-3}$.

        > The limit $\\lim_{n \\to \\infty} \\frac{1}{n} = 0$ is used twice.

        > [!NOTE] Here $\\log_2 n$ is the number of steps.

        \\[
        \\sigma = \\sqrt{\\frac{1}{N} \\sum_{i=1}^{N} (x_i - \\mu)^2}
        \\]

        Left: $\\left. \\frac{df}{dx} \\right|_{x=0}$, sets $\\{ x \\mid x > 0 \\}$, floor $\\lfloor x \\rfloor$, $A \\cap B \\subseteq C \\implies a \\equiv b \\pmod{n}$.

        ```sh
        echo $HOME $$ costs $x$
        ```
        """,
    ]
}

/// Real taps: a link beside a formula, and what copying the paragraph gives.
struct MathTapPage: View {
    @State private var opened = "nothing opened"
    @State private var copied = "nothing copied"

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            MarkdownText(text: "The area is $x^2 + \\frac{1}{2}$ as [shown here](https://example.com/area) in full.")
            MarkdownText(text: "[Here is $y^2$ worked out in full, with every step written down so that this link covers all of its lines](https://example.com/steps)")
            MarkdownText(text: "$$\\sqrt{x}$$")
            Text(opened).accessibilityIdentifier("opened")
            Button("Show what was copied") { copied = UIPasteboard.general.string ?? "no text" }
            Text(copied).accessibilityIdentifier("copied")
        }
        .foregroundStyle(Palette.ink)
        .padding(20)
        .frame(maxHeight: .infinity, alignment: .top)
        .kScreen()
        .environment(\.openURL, OpenURLAction { url in
            opened = "opened \(url.absoluteString)"
            return .handled
        })
    }
}

/// A reply arriving a few letters at a time, over and over, to see that formulas do not flash or jump.
struct MathArrivingPage: View {
    @State private var count = 0

    var body: some View {
        let text = MathPage.replies["1"] ?? ""
        ScrollView {
            MarkdownText(text: String(text.prefix(count)), streaming: count < text.count)
                .padding(16)
        }
        .kScreen()
        .task {
            while count < text.count {
                try? await Task.sleep(for: .milliseconds(30))
                count += 4
            }
        }
    }
}

/// A reply with 100 formulas that scrolls by itself, counting the frames that came late.
struct MathLongPage: View {
    @State private var frames = MathFrames()
    @State private var position = ScrollPosition(edge: .top)
    private let text = (1...50).map { "\($0). The value \\(x_{\($0)} = \\frac{\($0)}{n^2 + 1}\\) is under $\\sqrt{\($0)}$ for every step of the plan." }.joined(separator: "\n")

    var body: some View {
        ScrollView {
            MarkdownText(text: text).padding(16)
        }
        .scrollPosition($position)
        .overlay(alignment: .bottom) {
            Text(frames.words).font(KFont.ui(15, .semibold)).foregroundStyle(Palette.onGold).padding(10).background(Palette.gold, in: Capsule()).padding(20)
        }
        .kScreen()
        .task {
            try? await Task.sleep(for: .seconds(1.5))
            frames.start { position.scrollTo(y: $0) }
        }
    }
}

@Observable
final class MathFrames: NSObject {
    private(set) var words = "waiting"
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var move: ((CGFloat) -> Void)?
    @ObservationIgnored private var last: CFTimeInterval = 0
    @ObservationIgnored private var seen = 0
    @ObservationIgnored private var late = 0
    @ObservationIgnored private var worst: CFTimeInterval = 0

    func start(_ move: @escaping (CGFloat) -> Void) {
        self.move = move
        link = CADisplayLink(target: self, selector: #selector(tick))
        link?.add(to: .main, forMode: .common)
    }

    @objc private func tick(_ link: CADisplayLink) {
        if last > 0 {
            let gap = link.timestamp - last
            seen += 1
            worst = max(worst, gap)
            if gap > link.duration * 1.5 { late += 1 }
        }
        last = link.timestamp
        move?(CGFloat(seen) * 8)
        if seen >= 150 {
            link.invalidate()
            words = "\(seen) frames, \(late) late, longest \(Int(worst * 1000)) ms"
        }
    }
}
#endif
