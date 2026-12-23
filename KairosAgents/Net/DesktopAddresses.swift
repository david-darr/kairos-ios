import CryptoKit
import Foundation

// The desktop's address list (Cloudflare plan unit U8). A desktop can be reached more than one way: its Kairos address
// (`<name>.kairos-agents.com`, through Cloudflare), the same-network shortcut (unit U9, not built yet) and Tailscale. The
// desktop announces the ones that are up, best first, in `addresses` on `GET /api/phone/session` and in the pairing
// answer. This file holds the rules for what the phone keeps from that list, the order it tries it in, and how it checks
// an address it has not used before is still the desktop it paired with. Plain functions, so `AddressChecks` can test them
// without a network.

/// One way to reach the desktop, as the phone keeps it.
nonisolated struct DesktopAddress: Codable, Hashable, Sendable {
    nonisolated enum Kind {
        /// The same-network shortcut (unit U9). It also carries a certificate fingerprint. Ignored until U9 is built.
        static let home = "home"
        static let cloudflare = "cloudflare"
        static let tailscale = "tailscale"
    }

    var kind: String
    /// An https origin with no path, such as `https://example.kairos-agents.com`.
    var url: String
    /// A `home` entry's certificate fingerprint (SHA-256, hex). Unused until U9.
    var fingerprint: String?

    init(kind: String, url: String, fingerprint: String? = nil) {
        self.kind = kind
        self.url = url
        self.fingerprint = fingerprint
    }
}

/// One entry of the list as the desktop sent it. Every field is optional so one odd entry never fails the whole answer.
nonisolated struct AnnouncedAddress: Decodable, Hashable, Sendable {
    var kind: String?
    var url: String?
    var fingerprint: String?
}

/// The desktop's install key as the desktop reports it at pairing and in `session`, and as `GET /api/phone/identity`
/// proves it (then with a `signature` over the phone's nonce).
nonisolated struct PhoneIdentityDTO: Decodable, Hashable, Sendable {
    var install: String?
    var publicKey: String?
    var signature: String?
}

nonisolated struct AddressSkip: Hashable, Sendable {
    var address: DesktopAddress
    var reason: String
}

/// Walks a list of addresses in order, one at a time. The caller tries `next()`, and says why when it gives one up
/// (`skip`); the walk ends at the first address the caller keeps. Kept as a plain value so the order is easy to test.
nonisolated struct AddressWalker {
    private var remaining: [DesktopAddress]
    private(set) var current: DesktopAddress?
    private(set) var skipped: [AddressSkip] = []

    init(_ list: [DesktopAddress]) { remaining = list }

    /// The next address to try, or nil when the list is used up.
    mutating func next() -> DesktopAddress? {
        guard !remaining.isEmpty else { current = nil; return nil }
        current = remaining.removeFirst()
        return current
    }

    /// The address just tried is not used, for this reason.
    mutating func skip(_ reason: String) {
        if let current { skipped.append(AddressSkip(address: current, reason: reason)) }
    }
}

nonisolated enum AddressBook {
    static let kairosDomain = "kairos-agents.com"
    /// The most addresses kept for one desktop.
    static let limit = 6
    /// The kinds this app uses today, most preferred first. `home` joins in front when unit U9 is built.
    static let preference = [DesktopAddress.Kind.cloudflare, DesktopAddress.Kind.tailscale]

    // MARK: Addresses

    /// An https origin written one way: lower case, no path, query or login, `:443` dropped. nil for anything else
    /// (http, a path, an IPv6 literal, odd characters).
    static func origin(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 300, !trimmed.contains(" "),
              let parts = URLComponents(string: trimmed), parts.scheme?.lowercased() == "https",
              let host = parts.host?.lowercased(), !host.isEmpty,
              host.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == ".") }),
              !host.hasPrefix("."), !host.hasSuffix("."), !host.contains(".."),
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.path.isEmpty || parts.path == "/" else { return nil }
        if let port = parts.port, port != 443 { return "https://\(host):\(port)" }
        return "https://\(host)"
    }

    /// Two ways of writing one address.
    static func key(_ text: String) -> String {
        if let canonical = origin(text) { return canonical }
        var plain = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while plain.hasSuffix("/") { plain.removeLast() }
        return plain
    }

    static func sameOrigin(_ a: String, _ b: String) -> Bool { key(a) == key(b) }

    /// A Kairos-run name: `<label>.kairos-agents.com` with nothing before the dot that is empty.
    static func isKairosHost(_ host: String) -> Bool {
        let suffix = "." + kairosDomain
        let lower = host.lowercased()
        return lower.hasSuffix(suffix) && lower.count > suffix.count && !lower.hasPrefix(".") && !lower.contains("..")
    }

    /// Whether this origin may be kept as a `cloudflare` address: a Kairos-run name on https's own port.
    static func isCloudflareAddress(_ text: String) -> Bool {
        guard let canonical = origin(text), let parts = URLComponents(string: canonical), let host = parts.host else { return false }
        return parts.port == nil && isKairosHost(host)
    }

    /// The kind of an address the person typed or an old pairing stored, before there was a list: a Kairos-run name was
    /// Cloudflare, anything else could only be Tailscale.
    static func kind(of text: String) -> String {
        isCloudflareAddress(text) ? DesktopAddress.Kind.cloudflare : DesktopAddress.Kind.tailscale
    }

    /// An old pairing's one address as a list. Nothing for an address the list cannot hold (http); the pairing's own
    /// address is always tried anyway (`candidates`).
    static func migrated(from address: String) -> [DesktopAddress] {
        guard let canonical = origin(address) else { return [] }
        return [DesktopAddress(kind: kind(of: canonical), url: canonical)]
    }

    // MARK: What is kept

    /// What the phone keeps from a list the desktop announced. Only https. A `cloudflare` entry only for a Kairos-run
    /// name (`*.kairos-agents.com`, no port). A `tailscale` entry only if the phone already holds that address, or the
    /// list came through its own signed-in session (`fromSession`), or it is the address the pairing was claimed at
    /// (`claimedAt`: the unsigned pairing answer must not add addresses of its own). `home` and unknown kinds are left out
    /// until unit U9. Duplicates drop. Order is the desktop's.
    static func accept(_ announced: [AnnouncedAddress], known: [DesktopAddress], fromSession: Bool, claimedAt: String? = nil) -> [DesktopAddress] {
        var out: [DesktopAddress] = []
        for entry in announced {
            guard let kind = entry.kind, let url = entry.url, let canonical = origin(url),
                  !out.contains(where: { $0.url == canonical }) else { continue }
            switch kind {
            case DesktopAddress.Kind.cloudflare:
                guard isCloudflareAddress(canonical) else { continue }
            case DesktopAddress.Kind.tailscale:
                let held = known.contains(where: { sameOrigin($0.url, canonical) })
                let claimed = claimedAt.map { sameOrigin($0, canonical) } ?? false
                guard fromSession || held || claimed else { continue }
            default:
                continue
            }
            out.append(DesktopAddress(kind: kind, url: canonical))
        }
        return out
    }

    /// The saved list after an answer: what the desktop announced first, in its order, then what it did not mention (an
    /// address that is down this minute is not gone), at most `limit`.
    static func merge(accepted: [DesktopAddress], saved: [DesktopAddress]) -> [DesktopAddress] {
        var out: [DesktopAddress] = []
        for item in accepted + saved where !out.contains(where: { sameOrigin($0.url, item.url) }) {
            out.append(item)
        }
        return Array(out.prefix(limit))
    }

    // MARK: Order

    /// The addresses to try, in order, for one desktop. `paired` is the address the phone was paired at: the device token
    /// already lives there, so it is always on the list (last when nothing says otherwise). Only https entries of a kind
    /// this app uses stay, a `cloudflare` entry only for a Kairos-run name, sorted by kind (best first) and then in the
    /// order given. A phone that has not learned the desktop's identity (`pinned` false: it was paired before the list)
    /// tries only the paired address; it cannot check that any other address is the same desktop. Once it has read the
    /// identity from that address's signed-in `session`, the rest of the list opens.
    static func candidates(_ list: [DesktopAddress], paired: String, pinned: Bool) -> [DesktopAddress] {
        var seen = Set<String>()
        var ranked: [(rank: Int, index: Int, address: DesktopAddress)] = []
        for (index, item) in list.enumerated() {
            guard let rank = preference.firstIndex(of: item.kind), let canonical = origin(item.url) else { continue }
            if item.kind == DesktopAddress.Kind.cloudflare, !isCloudflareAddress(canonical) { continue }
            guard seen.insert(canonical).inserted else { continue }
            ranked.append((rank, index, DesktopAddress(kind: item.kind, url: canonical)))
        }
        ranked.sort { ($0.rank, $0.index) < ($1.rank, $1.index) }
        var out = ranked.map(\.address)
        // A pairing typed as "desk.example.com" is that desktop over https.
        let base = APIClient.baseURL(from: paired)
        let pairedKey = key(base?.absoluteString ?? paired)
        if !out.contains(where: { key($0.url) == pairedKey }), let base {
            out.append(DesktopAddress(kind: kind(of: base.absoluteString), url: base.absoluteString))
        }
        return pinned ? out : out.filter { key($0.url) == pairedKey }
    }
}

/// Checking that an address is still the desktop this phone paired with, before the device token is sent there.
nonisolated enum DesktopIdentity {
    static let prefix = "kairos-identity-v1:"

    /// 64 lower-case hex digits: the SHA-256 of the desktop's Ed25519 public key.
    static func isFingerprint(_ text: String) -> Bool {
        text.count == 64 && text.allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }

    /// A fresh question for `GET /api/phone/identity?nonce=`: 24 random bytes, URL-safe text (32 characters).
    static func nonce() -> String {
        var bytes = [UInt8](repeating: 0, count: 24)
        for index in bytes.indices { bytes[index] = UInt8.random(in: 0...255) }
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    static func base64url(_ text: String) -> Data? {
        var plain = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        guard !plain.isEmpty, plain.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "+" || $0 == "/") }) else { return nil }
        while plain.count % 4 != 0 { plain += "=" }
        return Data(base64Encoded: plain)
    }

    static func hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Whether an answer from `/api/phone/identity` proves the pinned desktop: the key hashes to the pinned fingerprint,
    /// and its signature is over this very nonce (a replayed answer carries another nonce).
    static func verify(_ proof: PhoneIdentityDTO, nonce: String, pinned: String) -> Bool {
        let wanted = pinned.lowercased()
        guard isFingerprint(wanted), proof.install?.lowercased() == wanted,
              let keyText = proof.publicKey, let signatureText = proof.signature,
              let raw = base64url(keyText), raw.count == 32, hex(raw) == wanted,
              let signature = base64url(signatureText), signature.count == 64,
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw) else { return false }
        return key.isValidSignature(signature, for: Data((prefix + nonce).utf8))
    }
}

/// Asking an address who it is, before any token goes to it.
nonisolated enum AddressProbe {
    nonisolated enum Verdict: Equatable, Sendable {
        /// It proved the pinned identity.
        case same
        /// It answered, but not as the desktop this phone paired with (another install, an old Kairos, some other program).
        case different
        /// It did not answer, or Cloudflare answered for it.
        case unreachable
    }

    /// `GET /api/phone/identity` with no token at all, judged against the pinned fingerprint.
    static func identity(of base: URL, pinned: String) async -> Verdict {
        let nonce = DesktopIdentity.nonce()
        do {
            let proof = try await APIClient(base: base, token: nil).phoneIdentity(nonce: nonce)
            return DesktopIdentity.verify(proof, nonce: nonce, pinned: pinned) ? .same : .different
        } catch let error as APIError {
            switch error {
            case .offline: return .unreachable
            case .server(let status, _) where status >= 500 || status == 429: return .unreachable
            default: return .different
            }
        } catch {
            return .unreachable
        }
    }
}
