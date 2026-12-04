import SwiftUI

struct PhoneTabIcon: View {
    let tab: PhoneTabLabel
    var size: CGFloat = 22

    var body: some View {
        Group {
            if let svg = tab.iconSVG, let icon = PhoneTabDrawing(svg) {
                Canvas { context, bounds in
                    let scale = min(bounds.width / icon.box.width, bounds.height / icon.box.height)
                    let offset = CGPoint(x: (bounds.width - icon.box.width * scale) / 2 - icon.box.minX * scale,
                                         y: (bounds.height - icon.box.height * scale) / 2 - icon.box.minY * scale)
                    let transform = CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: offset.x, ty: offset.y)
                    context.stroke(icon.path.applying(transform), with: .foreground,
                                   style: StrokeStyle(lineWidth: icon.width * scale, lineCap: .round, lineJoin: .round))
                }
            } else {
                Text(tab.name.first.map { String($0).uppercased() } ?? "?")
                    .font(.system(size: size * 0.62, weight: .semibold))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Palette.ink.opacity(0.08), in: RoundedRectangle(cornerRadius: 5))
            }
        }
        .frame(width: size, height: size)
        .foregroundStyle(Palette.goldText)
        .accessibilityHidden(true)
    }
}

/// The desktop's small, stroke-only icons. Unsupported SVG draws as a letter tile.
nonisolated struct PhoneTabDrawing {
    let box: CGRect
    let width: CGFloat
    let path: Path

    init?(_ svg: String) {
        guard svg.utf8.count <= 16_384, !svg.contains("<!"), !svg.contains("<?") else { return nil }
        let delegate = IconXML()
        let parser = XMLParser(data: Data(svg.utf8))
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse(), let box = delegate.box, !delegate.path.isEmpty else { return nil }
        self.box = box
        width = delegate.width
        path = delegate.path
    }
}

nonisolated private final class IconXML: NSObject, XMLParserDelegate {
    var box: CGRect?
    var width: CGFloat = 1.6
    var path = Path()
    private var depth = 0

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String]) {
        depth += 1
        if !add(name, attributes) { parser.abortParsing() }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        depth -= 1
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if string.contains(where: { !$0.isWhitespace }) { parser.abortParsing() }
    }

    private func add(_ name: String, _ attributes: [String: String]) -> Bool {
        guard attributes["transform"] == nil, attributes["style"] == nil,
              attributes["fill"].map({ $0 == "none" }) ?? true,
              attributes["stroke"] != "none" else { return false }

        func number(_ key: String, default fallback: CGFloat? = nil) -> CGFloat? {
            guard let string = attributes[key] else { return fallback }
            return Self.number(string)
        }

        switch (depth, name) {
        case (1, "svg"):
            let source = attributes["viewBox"] ?? "0 0 24 24"
            guard let values = Self.numbers(source), values.count == 4, values[2] > 0, values[3] > 0,
                  let stroke = number("stroke-width", default: 1.6), stroke > 0 else { return false }
            box = CGRect(x: values[0], y: values[1], width: values[2], height: values[3])
            width = stroke
        case (2, "path"):
            guard let data = attributes["d"], var reader = IconPath(data), let drawn = reader.draw() else { return false }
            path.addPath(drawn)
        case (2, "circle"):
            guard let x = number("cx", default: 0), let y = number("cy", default: 0), let r = number("r"), r > 0 else { return false }
            path.addEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
        case (2, "rect"):
            guard let x = number("x", default: 0), let y = number("y", default: 0),
                  let w = number("width"), let h = number("height"), w > 0, h > 0 else { return false }
            let rect = CGRect(x: x, y: y, width: w, height: h)
            let rx = number("rx") ?? number("ry") ?? 0
            let ry = number("ry") ?? rx
            guard rx >= 0, ry >= 0 else { return false }
            path.addRoundedRect(in: rect, cornerSize: CGSize(width: min(rx, w / 2), height: min(ry, h / 2)))
        case (2, "line"):
            guard let x1 = number("x1", default: 0), let y1 = number("y1", default: 0),
                  let x2 = number("x2", default: 0), let y2 = number("y2", default: 0) else { return false }
            path.move(to: CGPoint(x: x1, y: y1))
            path.addLine(to: CGPoint(x: x2, y: y2))
        case (2, "polyline"):
            guard let source = attributes["points"], let values = Self.numbers(source),
                  values.count >= 4, values.count.isMultiple(of: 2) else { return false }
            path.move(to: CGPoint(x: values[0], y: values[1]))
            for index in stride(from: 2, to: values.count, by: 2) {
                path.addLine(to: CGPoint(x: values[index], y: values[index + 1]))
            }
        default: return false
        }
        return true
    }

    static func number(_ string: String) -> CGFloat? {
        guard let value = Double(string), value.isFinite, abs(value) <= 100_000 else { return nil }
        return CGFloat(value)
    }

    static func numbers(_ string: String) -> [CGFloat]? {
        let fields = string.split(whereSeparator: { $0 == "," || $0.isWhitespace })
        let numbers = fields.compactMap { number(String($0)) }
        return numbers.count == fields.count ? numbers : nil
    }
}

nonisolated private struct IconPath {
    private static let token = try? NSRegularExpression(pattern: #"[A-Za-z]|[-+]?(?:\d*\.\d+|\d+\.?\d*)(?:[eE][-+]?\d+)?"#)
    private var tokens: [String]
    private var index = 0
    private var cursor = CGPoint.zero
    private var start = CGPoint.zero
    private var cubic: CGPoint?
    private var quadratic: CGPoint?
    private var path = Path()

    init?(_ source: String) {
        guard let token = Self.token else { return nil }
        let text = source as NSString
        let matches = token.matches(in: source, range: NSRange(location: 0, length: text.length))
        var end = 0
        var values: [String] = []
        for match in matches {
            let gap = text.substring(with: NSRange(location: end, length: match.range.location - end))
            guard gap.allSatisfy({ $0.isWhitespace || $0 == "," }) else { return nil }
            values.append(text.substring(with: match.range))
            end = NSMaxRange(match.range)
        }
        guard text.substring(from: end).allSatisfy({ $0.isWhitespace }),
              values.first?.uppercased() == "M", values.count <= 8192 else { return nil }
        tokens = values
    }

    mutating func draw() -> Path? {
        var command = ""
        while index < tokens.count {
            if tokens[index].count == 1, tokens[index].first?.isLetter == true {
                command = tokens[index]
                index += 1
            }
            let relative = command == command.lowercased()
            let kind = command.uppercased()
            let origin = relative ? cursor : .zero
            let lastCubic = cubic
            let lastQuadratic = quadratic
            cubic = nil
            quadratic = nil
            switch kind {
            case "M", "L":
                guard let point = point(from: origin) else { return nil }
                if kind == "M" {
                    path.move(to: point)
                    start = point
                    command = relative ? "l" : "L"
                } else {
                    path.addLine(to: point)
                }
                cursor = point
            case "H", "V":
                guard let coordinate = value() else { return nil }
                if kind == "H" { cursor.x = origin.x + coordinate }
                else { cursor.y = origin.y + coordinate }
                path.addLine(to: cursor)
            case "C", "S":
                let first = kind == "C" ? point(from: origin) : reflected(lastCubic)
                guard let first, let second = point(from: origin), let end = point(from: origin) else { return nil }
                path.addCurve(to: end, control1: first, control2: second)
                cursor = end
                cubic = second
            case "Q", "T":
                let control = kind == "Q" ? point(from: origin) : reflected(lastQuadratic)
                guard let control, let end = point(from: origin) else { return nil }
                path.addQuadCurve(to: end, control: control)
                cursor = end
                quadratic = control
            case "A":
                guard let rx = value(), let ry = value(), let angle = value(),
                      let large = flag(), let sweep = flag(), let end = point(from: origin) else { return nil }
                arc(to: end, rx: abs(rx), ry: abs(ry), angle: angle, large: large, sweep: sweep)
                cursor = end
            case "Z":
                path.closeSubpath()
                cursor = start
                command = ""
            default: return nil
            }
        }
        return path
    }

    private mutating func value() -> CGFloat? {
        guard index < tokens.count, let number = IconXML.number(tokens[index]) else { return nil }
        index += 1
        return number
    }

    private mutating func flag() -> Bool? {
        guard index < tokens.count, let first = tokens[index].first, first == "0" || first == "1" else { return nil }
        if tokens[index].count == 1 { index += 1 }
        else { tokens[index].removeFirst() }
        return first == "1"
    }

    private mutating func point(from origin: CGPoint) -> CGPoint? {
        guard let x = value(), let y = value() else { return nil }
        return CGPoint(x: origin.x + x, y: origin.y + y)
    }

    private func reflected(_ control: CGPoint?) -> CGPoint {
        guard let control else { return cursor }
        return CGPoint(x: 2 * cursor.x - control.x, y: 2 * cursor.y - control.y)
    }

    /// SVG endpoint arc converted to a unit circle and drawn with an ellipse transform.
    private mutating func arc(to end: CGPoint, rx: CGFloat, ry: CGFloat, angle: CGFloat, large: Bool, sweep: Bool) {
        guard end != cursor else { return }
        guard rx > 0, ry > 0 else { path.addLine(to: end); return }
        let radians = angle * .pi / 180
        let cosine = cos(radians)
        let sine = sin(radians)
        let dx = (cursor.x - end.x) / 2
        let dy = (cursor.y - end.y) / 2
        let x = cosine * dx + sine * dy
        let y = -sine * dx + cosine * dy
        let distance = hypot(x / rx, y / ry)
        let scale = max(1, distance)
        let a = rx * scale
        let b = ry * scale
        let u = x / a
        let v = y / b
        let length = hypot(u, v)
        guard a.isFinite, b.isFinite, length > 0 else { path.addLine(to: end); return }
        let shift = (large == sweep ? -1.0 : 1.0) * sqrt(max(0, 1 - length * length))
        let cx = shift * v / length
        let cy = -shift * u / length
        let centerX = (cursor.x + end.x) / 2 + cosine * a * cx - sine * b * cy
        let centerY = (cursor.y + end.y) / 2 + sine * a * cx + cosine * b * cy
        let transform = CGAffineTransform(a: cosine * a, b: sine * a, c: -sine * b, d: cosine * b,
                                          tx: centerX, ty: centerY)
        path.addArc(center: .zero, radius: 1,
                    startAngle: .radians(Double(atan2(v - cy, u - cx))),
                    endAngle: .radians(Double(atan2(-v - cy, -u - cx))),
                    clockwise: !sweep, transform: transform)
    }
}
