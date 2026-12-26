import Foundation

// What a connected app returned in a chat (host feature `chat_app_results`; the desktop's specs/connector-results.md), and
// what the phone says of it. The rules and words are the desktop's (static/js/chatAppResultModel.js): change them in both.
//
// Every text in a record is the app's own: it is shown as plain text, never read as Markdown or followed as a link by
// itself. Nothing here guesses: a price, a number or a shape the app did not give is left out. A call that got no answer
// (`uncertain`) may have been made and paid for, so nothing here ever offers to send it again.

/// One call of a connected app, as the desktop keeps it with the reply.
nonisolated struct AppResult: Identifiable, Hashable, Sendable {
    nonisolated struct App: Hashable, Sendable {
        var product = ""
        var name = ""
        var mark: String?
        var color: String?
        var account = ""
    }

    nonisolated struct Media: Identifiable, Hashable, Sendable {
        nonisolated enum Kind: String, Sendable { case image, video, audio, file }
        nonisolated enum State: String, Sendable { case fetching, ready, refused, failed }

        var key: String
        var kind = Kind.file
        var name = ""
        var size: Int?
        var state = State.fetching
        var reason = ""
        /// The chat's own copy, "/chat-files/<id>". Only a file that is ready has one.
        var url = ""
        var width: Double?
        var height: Double?
        /// A place for something still on its way.
        var empty = false

        var id: String { key }
        var refused: Bool { state == .refused || state == .failed }
        var ready: Bool { state == .ready && !url.isEmpty }

        /// The same file as the chat's viewer, its share sheet and its thumbnails know it.
        var file: ChatFile {
            let named = ChatFile.kind(forName: name)
            let shown: ChatFile.Kind = switch kind {
            case .image: .image
            case .video: .video
            case .audio: .audio
            case .file: named
            }
            return ChatFile(id: url, name: name.isEmpty ? "File" : name, kind: shown, size: size)
        }
    }

    nonisolated enum State: String, Sendable { case running, done, failed, stopped, uncertain }

    var id: String
    var at: Double?
    var app = App()
    var state = State.done
    var text = ""
    var media: [Media] = []
    var links: [String] = []
    var progress: (value: Double, total: Double)? {
        get { counts.map { ($0[0], $0[1]) } }
        set { counts = newValue.map { [$0.value, $0.total] } }
    }
    private var counts: [Double]?
    /// The job the app still works on after it answered: "pending", "failed". nil without a job.
    var job: String?
    var cost: Cost?
    var makes = false
    var expects: Expects?
    /// The earlier call this one only asked after.
    var about: String?
    var leftOut = 0
    /// "sign_in" or "connect".
    var need: String?
    var dropped = false

    nonisolated struct Cost: Hashable, Sendable {
        var amount: Double?
        var unit = ""
    }

    nonisolated struct Expects: Hashable, Sendable {
        var count = 0
        var kind = ""
        var ratio = ""
    }

    init(id: String) { self.id = id }
}

// MARK: - Read from the desktop

nonisolated extension AppResult {
    /// A record as the desktop sends it. Fields and values this app does not know are no error; without an id it is none.
    init?(_ json: JSONValue?) {
        guard let json, let id = json["id"]?.string, !id.isEmpty else { return nil }
        self.init(id: id)
        at = json["at"]?.double
        app = App(product: AppResult.words(json["app"]?["product"]), name: AppResult.words(json["app"]?["name"]), mark: json["app"]?["mark"]?.string,
                  color: json["app"]?["color"]?.string, account: AppResult.words(json["app"]?["account"]))
        state = State(rawValue: json["state"]?.string ?? "") ?? .done
        text = json["text"]?.string ?? ""
        media = (json["media"]?.array ?? []).prefix(60).enumerated().map { index, one in Media(one, at: index) }
        links = (json["links"]?.array ?? []).compactMap { $0["url"]?.string }
        if let value = json["progress"]?["value"]?.double, let total = json["progress"]?["total"]?.double { counts = [value, total] }
        if let job = json["job"], !job.isNull { self.job = job["state"]?.string ?? "" }
        if let cost = json["cost"], !cost.isNull { self.cost = Cost(amount: cost["amount"]?.double, unit: AppResult.words(cost["unit"])) }
        makes = json["makes"]?.bool ?? false
        if let expects = json["expects"], !expects.isNull {
            let count = expects["count"]?.double ?? 0
            self.expects = Expects(count: count == count.rounded() && count > 0 && count <= 60 ? Int(count) : 0,
                                   kind: expects["kind"]?.string ?? "", ratio: expects["ratio"]?.string ?? "")
        }
        about = json["about"]?.string
        leftOut = max(0, AppResult.whole(json["left_out"]) ?? 0)
        need = json["need"]?.string
        dropped = json["dropped"]?.bool ?? false
    }

    /// The records of a reply. nil, or something else in their place, is none.
    static func list(_ json: JSONValue?) -> [AppResult] { (json?.array ?? []).compactMap { AppResult($0) } }

    /// A name in one line.
    fileprivate static func words(_ json: JSONValue?) -> String { ChatFormat.oneLine(json?.string ?? "") }

    fileprivate static func whole(_ json: JSONValue?) -> Int? {
        guard let number = json?.double, number.isFinite, abs(number) < 1e15 else { return nil }
        return Int(number)
    }
}

nonisolated extension AppResult.Media {
    fileprivate init(_ json: JSONValue, at index: Int) {
        key = json["key"]?.string ?? "file-\(index)"
        kind = Kind(rawValue: json["kind"]?.string ?? "") ?? .file
        name = AppResult.words(json["name"])
        size = AppResult.whole(json["size"])
        state = State(rawValue: json["state"]?.string ?? "") ?? .fetching
        reason = json["reason"]?.string ?? ""
        // Only the chat's own files are ever opened: an address of the app's is not.
        let address = json["url"]?.string ?? ""
        url = address.hasPrefix("/chat-files/") ? address : ""
        if state == .ready, url.isEmpty { state = .failed }
        width = json["width"]?.double
        height = json["height"]?.double
    }
}

// MARK: - What is shown

nonisolated extension AppResult {
    var appName: String { [app.name, app.product].first { !$0.isEmpty } ?? "The app" }

    /// Whether this call gets a line and a result of its own. A look-up stays in the work strip.
    var shows: Bool {
        !dropped && (makes || !media.isEmpty || need != nil || job != nil || expects != nil || cost != nil || state == .uncertain)
    }

    var readyMedia: [Media] { media.filter(\.ready) }

    /// Started, answered, and not finished: the app is still at it.
    var waits: Bool { state == .done && job == "pending" && readyMedia.isEmpty }

    /// `list` with `record` in the place of the one it replaces, else at the end.
    static func with(_ record: AppResult, in list: [AppResult]) -> [AppResult] {
        var out = list
        if let place = out.firstIndex(where: { $0.id == record.id }) { out[place] = record } else { out.append(record) }
        return out
    }

    /// What a reply shows. One thing the app makes is one result: a call that only asked after an earlier one's work is not
    /// shown by itself, and what it brought stands in the earlier one. One that failed on the way back leaves it as it was.
    static func shown(_ records: [AppResult]) -> [AppResult] {
        guard !records.isEmpty else { return [] }
        var out: [AppResult] = []
        var place: [String: Int] = [:]
        for record in records {
            guard let about = record.about, let at = place[about] else {
                place[record.id] = out.count
                out.append(record)
                continue
            }
            place[record.id] = at
            if record.dropped { continue }
            let have = Set(out[at].media.map(\.url).filter { !$0.isEmpty })
            out[at].media += record.media.filter { $0.url.isEmpty || !have.contains($0.url) }.map { one in
                var moved = one
                moved.key = "\(record.id) \(one.key)"
                return moved
            }
            out[at].links += record.links
            out[at].cost = out[at].cost ?? record.cost
            out[at].leftOut += record.leftOut
            if record.state == .running {
                out[at].state = .running
                out[at].progress = record.progress ?? out[at].progress
            } else if let need = record.need {
                out[at].need = need
            }
            // A job that ended without anything: why is the app's own words, wherever they came.
            if out[at].job == "failed", out[at].readyMedia.isEmpty, record.state != .running {
                out[at].state = .failed
                if out[at].text.isEmpty { out[at].text = record.text }
            }
        }
        return out.filter(\.shows)
    }

    /// What the app counts itself. "2 of 3" only for a few whole things, else how far it is alone.
    var counted: (part: Double, words: String)? {
        guard state == .running, let progress, progress.value.isFinite, progress.total.isFinite, progress.total > 0 else { return nil }
        let (value, total) = progress
        let things = value == value.rounded() && total == total.rounded() && total > 1 && total <= 20 && value >= 0 && value <= total
        return (min(1, max(0, value / total)), things ? "\(Int(value)) of \(Int(total))" : "")
    }

    nonisolated enum Tone: Sendable { case quiet, gold, bad }

    nonisolated enum Line: String, Sendable {
        case signedOut, notConnected, working, failed, uncertain, stopped, done
    }

    /// The right side of the app line.
    var line: Line {
        if need == "sign_in" { return .signedOut }
        if need == "connect" { return .notConnected }
        if state == .running || waits { return .working }
        switch state {
        case .failed: return .failed
        case .uncertain: return .uncertain
        case .stopped: return .stopped
        default: return .done
        }
    }

    /// Its words. A finished one says what it cost, and only when the app did.
    var lineWords: String {
        switch line {
        case .signedOut: "Signed out"
        case .notConnected: "Not connected"
        case .working: counted.flatMap { $0.words.isEmpty ? nil : $0.words } ?? "Working"
        case .failed: "Not made"
        case .uncertain: "No answer"
        case .stopped: "Stopped"
        case .done: AppResult.amountWords(cost)
        }
    }

    var tone: Tone {
        switch line {
        case .signedOut, .uncertain: .gold
        case .failed: .bad
        default: .quiet
        }
    }

    /// What stands under the line when there is something to know. nil while it works and when it is done.
    var cardText: String? {
        switch line {
        case .working, .done: return nil
        case .notConnected: return "Connect \(appName) to make this here."
        case .signedOut: return "Sign in and it carries on from here."
        case .failed:
            let why = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return why.isEmpty ? "\(appName) didn’t say why." : why
        case .uncertain: return "It may still be made, and paid for."
        case .stopped:
            let all = expects?.count ?? 0, kept = readyMedia.count
            let one = kept == 1
            let first = all > 0 && kept > 0 && kept < all ? "\(kept) of \(all) \(one ? "was" : "were") ready and \(one ? "is" : "are") kept."
                : kept > 0 ? "What was ready is kept." : ""
            let paid = job == nil ? "" : "\(appName) may still charge for \(all > 1 ? "all \(all)" : "it")."
            let words = [first, paid].filter { !$0.isEmpty }.joined(separator: " ")
            return words.isEmpty ? "Nothing was ready yet." : words
        }
    }

    /// What the result shows, in order: pictures and videos, sounds, then rows (files, and what could not be kept). An empty
    /// place stands for a file on its way, and for each thing the request said would come while it runs.
    var layout: (seen: [Media], sounds: [Media], rows: [Media]) {
        var seen: [Media] = [], sounds: [Media] = [], rows: [Media] = []
        for item in media {
            if item.refused || item.kind == .file {
                rows.append(item)
            } else if item.kind == .audio {
                if item.state == .ready { sounds.append(item) } else { rows.append(item) }
            } else {
                var one = item
                one.empty = item.state != .ready
                seen.append(one)
            }
        }
        if leftOut > 0 {
            rows.append(Media(key: "left-out", name: "\(leftOut) more \(leftOut == 1 ? "file" : "files")", state: .refused, reason: "too_many"))
        }
        if let expects, state == .running || waits, let kind = AppResult.kind(expects.kind), kind == .image || kind == .video, AppResult.ratio(expects.ratio) != nil {
            let have = seen.filter { $0.kind == kind }.count + rows.filter { $0.kind == kind }.count
            for place in have..<max(have, expects.count) { seen.append(Media(key: "place-\(place + 1)", kind: kind, empty: true)) }
        }
        return (seen, sounds, rows)
    }

    /// Where "Open in the app" goes: only an https link the app itself gave.
    var link: URL? {
        links.lazy.compactMap { URL(string: $0) }.first { $0.scheme?.lowercased() == "https" && $0.host()?.isEmpty == false }
    }
}

// MARK: - Words and shapes

nonisolated extension AppResult {
    /// What a request says it will make is in the app's words, a file's kind in Kairos's.
    static func kind(_ word: String) -> Media.Kind? {
        switch word {
        case "picture", "image": .image
        case "video": .video
        case "sound", "audio": .audio
        case "3d", "file": .file
        default: nil
        }
    }

    /// "4:5", "16/9", "1080x1350" as a shape, or nil.
    static func ratio(_ text: String) -> Double? {
        let parts = text.split(whereSeparator: { ":/x×X".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, let wide = plain(parts[0]), let high = plain(parts[1]), high > 0 else { return nil }
        let shape = wide / high
        return shape >= 0.2 && shape <= 5 ? shape : nil
    }

    private static func plain(_ text: String) -> Double? {
        guard !text.isEmpty, text.allSatisfy({ ("0"..."9").contains($0) || $0 == "." }) else { return nil }
        return Double(text)
    }

    /// The shape of one file: its own size, else what the request asked for. nil while it is not known.
    func shape(_ item: Media) -> Double? {
        if let width = item.width, let height = item.height, width > 0, height > 0, (0.2...5).contains(width / height) { return width / height }
        return AppResult.ratio(expects?.ratio ?? "")
    }

    static func amountWords(_ cost: Cost?) -> String {
        guard let cost, let amount = cost.amount, amount.isFinite else { return "" }
        let unit = amount == 1 && cost.unit.hasSuffix("s") ? String(cost.unit.dropLast()) : cost.unit
        return [numberWords(amount), unit].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// A number as it is: a small price never reads 0.
    static func numberWords(_ value: Double) -> String {
        let locale = Locale(identifier: "en_US")
        let words = value.formatted(.number.precision(.fractionLength(0...6)).locale(locale))
        if value == 0 || words.contains(where: { ("1"..."9").contains($0) }) { return words }
        return value.formatted(.number.precision(.significantDigits(1...3)).locale(locale))
    }

    static func elapsedWords(_ seconds: Double) -> String {
        let all = Int(max(0, min(seconds, 1e9)))
        if all < 60 { return "\(all) s" }
        if all < 3600 { return "\(all / 60) min \(all % 60) s" }
        return "\(all / 3600) h \(all % 3600 / 60) min"
    }

    static func reasonWords(_ reason: String) -> String {
        switch reason {
        case "too_many": "Too many to keep here"
        case "too_large": "Too large to keep here"
        case "wrong_type": "Kairos can’t open this kind"
        case "private_address": "Its address isn’t public"
        case "unreachable": "Couldn’t be reached"
        case "expired": "The link has run out"
        default: "Couldn’t be kept here"
        }
    }

    static func things(_ count: Int, _ kind: Media.Kind) -> String {
        let word = switch kind {
        case .image: "picture"
        case .video: "video"
        case .audio: "sound"
        case .file: "file"
        }
        return "\(count) \(word)\(count == 1 ? "" : "s")"
    }

    private var made: String {
        [Media.Kind.image, .video, .audio, .file].compactMap { kind in
            let count = readyMedia.filter { $0.kind == kind }.count
            return count == 0 ? nil : AppResult.things(count, kind)
        }.joined(separator: ", ")
    }

    /// The line's name for VoiceOver: "Higgsfield, Studio North, making 3 pictures, 2 ready".
    var lineLabel: String {
        let wanted = expects?.count ?? 0, ready = readyMedia.count
        let doing = switch line {
        case .working: wanted > 0 ? "making \(AppResult.things(wanted, AppResult.kind(expects?.kind ?? "") ?? .file))" : "working"
        case .done: made.isEmpty ? "done" : made
        default: lineWords.lowercased()
        }
        return [appName, app.account, doing, line == .working && ready > 0 ? "\(ready) ready" : "", line == .done ? lineWords : ""]
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// What is said aloud when a call that runs here moves on: once each, never the seconds.
    func announcement(after before: Line?) -> String? {
        guard before != line else { return nil }
        switch line {
        case .working: return "\(lineLabel)."
        case .done: return "\(appName) is done\(made.isEmpty ? "" : ": \(made)")."
        default: return "\(appName): \(lineWords). \(cardText ?? "")".trimmingCharacters(in: .whitespaces)
        }
    }
}

nonisolated extension AppResult.Media {
    /// Under a row's name: its kind and size, or why it is not here.
    var facts: String {
        let weight = size.flatMap { $0 > 0 ? AppResult.Media.sizeWords($0) : nil } ?? ""
        if refused { return [AppResult.reasonWords(reason), reason == "too_large" ? weight : ""].filter { !$0.isEmpty }.joined(separator: ", ") }
        if state != .ready { return "Arriving" }
        let ext = file.ext
        let type = ext.isEmpty || ext.count > 5 ? "File" : ext
        return [type, weight].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// As the desktop counts them: 1,048,576 bytes are 1 MB.
    static func sizeWords(_ bytes: Int) -> String {
        let units = ["KB", "MB", "GB"]
        guard bytes >= 1024 else { return "\(bytes) B" }
        var value = Double(bytes) / 1024, unit = 0
        while value >= 1024, unit < units.count - 1 {
            value /= 1024
            unit += 1
        }
        let words = value >= 10 || value == value.rounded() ? String(format: "%.0f", value) : String(format: "%.1f", value)
        return "\(words) \(units[unit])"
    }
}

// MARK: - Sizes

/// How large a result stands in a chat of this width.
nonisolated struct AppResultSizes: Equatable, Sendable {
    /// The tallest a picture stands, the widest a result is, a small picture's width, and the space between them.
    static let tallest: CGFloat = 420, widest: CGFloat = 640, small: CGFloat = 68, gap: CGFloat = 8

    var large: CGSize
    var small: CGSize
    /// The small ones stand beside the large one while they fit its height, else in a row under it.
    var beside: Bool
    /// The whole block.
    var width: CGFloat

    init(shape: Double?, count: Int, room: CGFloat) {
        let shape = CGFloat(shape ?? 4.0 / 3), room = max(120, min(room, Self.widest))
        small = CGSize(width: Self.small, height: (Self.small / shape).rounded())
        func fit(_ wide: CGFloat) -> CGSize {
            let width = min(wide, Self.tallest * shape).rounded()
            return CGSize(width: width, height: (width / shape).rounded())
        }
        guard count > 1 else {
            large = fit(room)
            beside = false
            width = large.width
            return
        }
        let narrow = fit(room - Self.small - Self.gap)
        beside = CGFloat(count) * small.height + CGFloat(count - 1) * Self.gap <= narrow.height + 1
        large = beside ? narrow : fit(room)
        width = beside ? narrow.width + Self.gap + Self.small : large.width
    }

    /// The size of the whole block and where everything in it stands: the large one first, then the `small` small ones.
    func places(_ small: Int) -> (size: CGSize, rects: [CGRect]) {
        let first = CGRect(origin: .zero, size: large)
        guard small > 0 else { return (CGSize(width: width, height: large.height), [first]) }
        let columns = max(1, Int((width + Self.gap) / (Self.small + Self.gap))), rows = (small + columns - 1) / columns
        let rects = (0..<small).map { index in
            beside ? CGRect(origin: CGPoint(x: large.width + Self.gap, y: CGFloat(index) * (self.small.height + Self.gap)), size: self.small)
                : CGRect(origin: CGPoint(x: CGFloat(index % columns) * (Self.small + Self.gap),
                                         y: large.height + Self.gap + CGFloat(index / columns) * (self.small.height + Self.gap)), size: self.small)
        }
        let under = beside ? 0 : CGFloat(rows) * (self.small.height + Self.gap)
        return (CGSize(width: width, height: large.height + under), [first] + rects)
    }
}
