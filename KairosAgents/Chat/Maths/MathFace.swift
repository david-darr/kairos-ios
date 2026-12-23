import CoreText
import Foundation
import UIKit

// Maths in a reply: the font. STIX Two Math comes with iOS and carries an OpenType MATH table: how far to raise a power,
// how thick a fraction bar is, and the taller shapes of brackets, roots and sums. This reads the parts that are used.

nonisolated final class MathFace: @unchecked Sendable {
    static let shared = MathFace()

    /// The MATH table's distances, by their place in it. All in ems.
    nonisolated enum Constant: Int {
        case axis = 1, accentBase = 2, subDown = 4, subTopMax = 5, subDropMin = 6, supUp = 7, supUpCramped = 8, supBottomMin = 9
        case supDropMax = 10, subSupGap = 11, supBottomMaxWithSub = 12, afterScript = 13
        case upperGap = 14, upperRise = 15, lowerGap = 16, lowerDrop = 17
        case stackUp = 18, stackUpDisplay = 19, stackDown = 20, stackDownDisplay = 21, stackGap = 22, stackGapDisplay = 23
        case fracUp = 28, fracUpDisplay = 29, fracDown = 30, fracDownDisplay = 31, fracTopGap = 32, fracTopGapDisplay = 33, fracRule = 34
        case fracBottomGap = 35, fracBottomGapDisplay = 36
        case overGap = 39, overRule = 40, underGap = 42, underRule = 43
        case rootGap = 45, rootGapDisplay = 46, rootRule = 47, rootAbove = 48, degreeBefore = 49, degreeAfter = 50
    }

    nonisolated struct Part: Sendable {
        var glyph: CGGlyph
        var start: CGFloat
        var end: CGFloat
        var length: CGFloat
        var repeats: Bool
    }

    let name: String
    /// The font has a MATH table. Without one (never seen on iOS) usual TeX distances are used and brackets are stretched.
    let hasTable: Bool
    let scriptScale: CGFloat
    let scriptScriptScale: CGFloat
    /// How tall a sum or an integral is in a block, in ems.
    let displayOperator: CGFloat
    let overlap: CGFloat

    private let constants: [CGFloat]
    private let degreeRaise: CGFloat
    private let upright: [CGGlyph: (variants: [(CGGlyph, CGFloat)], parts: [Part])]
    private let level: [CGGlyph: (variants: [(CGGlyph, CGFloat)], parts: [Part])]
    private let italics: [CGGlyph: CGFloat]
    private let attachments: [CGGlyph: CGFloat]

    private init() {
        let names = ["STIXTwoMath-Regular", "STIXTwoMath", "STIXTwoText", "TimesNewRomanPSMT"]
        name = names.first { UIFont(name: $0, size: 16) != nil } ?? "TimesNewRomanPSMT"
        let font = CTFontCreateWithName(name as CFString, 1000, nil)
        let em = CGFloat(max(1, CTFontGetUnitsPerEm(font)))
        let raw = CTFontCopyTable(font, CTFontTableTag(0x4D41_5448), CTFontTableOptions(rawValue: 0)) as Data?
        let table = Table(bytes: [UInt8](raw ?? Data()), em: em)

        // TeX's usual distances, in ems, for a font without the table.
        var values: [CGFloat] = [
            0.15, 0.25, 0.45, 0.65, 0.21, 0.36, 0.16, 0.36, 0.29, 0.12, 0.23, 0.15, 0.36, 0.05, 0.11, 0.2, 0.17, 0.6,
            0.45, 0.68, 0.35, 0.69, 0.15, 0.35, 0.3, 0.6, 0.15, 0.2, 0.4, 0.68, 0.35, 0.69, 0.05, 0.15, 0.05, 0.05, 0.15,
            0.35, 0.1, 0.15, 0.05, 0.05, 0.15, 0.05, 0.05, 0.08, 0.15, 0.05, 0.05, 0.28, -0.4,
        ]
        let start = table.u16(4)
        hasTable = table.bytes.count > 220 && start > 0
        if hasTable {
            for index in values.indices { values[index] = table.length(start + 8 + index * 4) }
            scriptScale = CGFloat(table.i16(start)) / 100
            scriptScriptScale = CGFloat(table.i16(start + 2)) / 100
            displayOperator = CGFloat(table.u16(start + 6)) / em
            degreeRaise = CGFloat(table.i16(start + 8 + 51 * 4)) / 100
        } else {
            scriptScale = 0.7
            scriptScriptScale = 0.55
            displayOperator = 1.4
            degreeRaise = 0.6
        }
        constants = values

        var italics: [CGGlyph: CGFloat] = [:]
        var attachments: [CGGlyph: CGFloat] = [:]
        var upright: [CGGlyph: (variants: [(CGGlyph, CGFloat)], parts: [Part])] = [:]
        var level = upright
        var overlap: CGFloat = 0.02
        if hasTable {
            let info = table.u16(6)
            if info > 0 {
                italics = table.values(at: info, table.u16(info))
                attachments = table.values(at: info, table.u16(info + 2))
            }
            let shapes = table.u16(8)
            if shapes > 0 {
                overlap = CGFloat(table.u16(shapes)) / em
                let up = table.coverage(shapes + table.u16(shapes + 2)), across = table.coverage(shapes + table.u16(shapes + 4))
                for (index, glyph) in up.enumerated() where index < table.u16(shapes + 6) {
                    upright[glyph] = table.construction(shapes + table.u16(shapes + 10 + index * 2))
                }
                for (index, glyph) in across.enumerated() where index < table.u16(shapes + 8) {
                    level[glyph] = table.construction(shapes + table.u16(shapes + 10 + (table.u16(shapes + 6) + index) * 2))
                }
            }
        }
        self.italics = italics
        self.attachments = attachments
        self.upright = upright
        self.level = level
        self.overlap = overlap
    }

    func constant(_ key: Constant) -> CGFloat { constants[key.rawValue] }
    /// How far up its root sign the degree of a root stands, as a part of the sign's height.
    var degree: CGFloat { degreeRaise }
    /// How far a slanted glyph leans past its width, in ems.
    func italic(_ glyph: CGGlyph) -> CGFloat { italics[glyph] ?? 0 }
    /// Where an accent sits over a glyph, in ems from its left.
    func attachment(_ glyph: CGGlyph) -> CGFloat? { attachments[glyph] }
    func taller(_ glyph: CGGlyph) -> (variants: [(CGGlyph, CGFloat)], parts: [Part])? { upright[glyph] }
    func wider(_ glyph: CGGlyph) -> (variants: [(CGGlyph, CGFloat)], parts: [Part])? { level[glyph] }

    /// Big-endian reads that answer zero past the end, so a broken table cannot crash.
    private nonisolated struct Table {
        let bytes: [UInt8]
        let em: CGFloat

        func u16(_ at: Int) -> Int {
            guard at >= 0, at + 1 < bytes.count else { return 0 }
            return Int(bytes[at]) << 8 | Int(bytes[at + 1])
        }

        func i16(_ at: Int) -> Int {
            let value = u16(at)
            return value > 32767 ? value - 65536 : value
        }

        func length(_ at: Int) -> CGFloat { CGFloat(i16(at)) / em }

        func coverage(_ at: Int) -> [CGGlyph] {
            var out: [CGGlyph] = []
            let count = u16(at + 2)
            if u16(at) == 1 {
                for index in 0..<count { out.append(CGGlyph(u16(at + 4 + index * 2))) }
            } else if u16(at) == 2 {
                for index in 0..<count {
                    let first = u16(at + 4 + index * 6), last = u16(at + 6 + index * 6)
                    if first <= last { out.append(contentsOf: (first...last).map { CGGlyph($0) }) }
                }
            }
            return out
        }

        /// A coverage list with one distance for each glyph.
        func values(at base: Int, _ offset: Int) -> [CGGlyph: CGFloat] {
            guard offset > 0 else { return [:] }
            let at = base + offset
            var out: [CGGlyph: CGFloat] = [:]
            for (index, glyph) in coverage(at + u16(at)).enumerated() where index < u16(at + 2) { out[glyph] = length(at + 4 + index * 4) }
            return out
        }

        func construction(_ at: Int) -> (variants: [(CGGlyph, CGFloat)], parts: [Part]) {
            var variants: [(CGGlyph, CGFloat)] = []
            for index in 0..<u16(at + 2) { variants.append((CGGlyph(u16(at + 4 + index * 4)), CGFloat(u16(at + 6 + index * 4)) / em)) }
            var parts: [Part] = []
            if u16(at) > 0 {
                let assembly = at + u16(at)
                for index in 0..<u16(assembly + 4) {
                    let part = assembly + 6 + index * 10
                    parts.append(Part(glyph: CGGlyph(u16(part)), start: CGFloat(u16(part + 2)) / em, end: CGFloat(u16(part + 4)) / em,
                                      length: CGFloat(u16(part + 6)) / em, repeats: u16(part + 8) & 1 == 1))
                }
            }
            return (variants, parts)
        }
    }
}
