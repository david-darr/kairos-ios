import CryptoKit
import Foundation

/// Checks for the desktop's address list (Cloudflare plan unit U8): moving an old pairing to the list, what is kept from
/// what the desktop announces, the order the addresses are tried in, and the identity check an unfamiliar address must pass
/// before the token goes there. This project has no test target: `all` runs with the decoders on the checks page
/// (`DecodeChecksView`). Every address here is made up (`example` names); no real host, id or key belongs in this file.
nonisolated enum AddressChecks {
    private static func must(_ holds: Bool, _ what: String) throws {
        if !holds { throw SampleMismatch(what) }
    }

    private static let cf = "https://example.kairos-agents.com"
    private static let cf2 = "https://second.kairos-agents.com"
    private static let ts = "https://pc.example.ts.net:8422"

    private static func address(_ kind: String, _ url: String) -> DesktopAddress { DesktopAddress(kind: kind, url: url) }
    private static func announced(_ kind: String, _ url: String) -> AnnouncedAddress { AnnouncedAddress(kind: kind, url: url, fingerprint: nil) }
    private static func urls(_ list: [DesktopAddress]) -> [String] { list.map(\.url) }

    /// A pairing as an app before the list saved it.
    private static let oldPairing = """
    {"address": "https://pc.example.ts.net:8422", "username": "alex", "isAdmin": true, "color": "teal",
     "serverName": "Kairos", "serverVersion": "2.3.0", "deviceId": "d_sample"}
    """

    private static func identityProof(_ key: Curve25519.Signing.PrivateKey, nonce: String, install: String? = nil) -> PhoneIdentityDTO {
        let raw = key.publicKey.rawRepresentation
        let signature = (try? key.signature(for: Data((DesktopIdentity.prefix + nonce).utf8))) ?? Data()
        func text(_ data: Data) -> String {
            data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        }
        return PhoneIdentityDTO(install: install ?? DesktopIdentity.hex(raw), publicKey: text(raw), signature: text(signature))
    }

    static let all: [DecodeCheck] = [
        DecodeCheck("addresses.migrate") {
            let old = try JSONDecoder().decode(PairedDesktop.self, from: Data(oldPairing.utf8))
            try must(old.address == ts && old.username == "alex" && old.deviceId == "d_sample", "the old fields were lost")
            try must(old.addresses == [address(DesktopAddress.Kind.tailscale, ts)], "an old pairing did not get its one address as a list")
            try must(old.identity == nil, "an old pairing has no identity yet")
            let cloudflare = try JSONDecoder().decode(PairedDesktop.self, from: Data(oldPairing.replacingOccurrences(of: ts, with: cf).utf8))
            try must(cloudflare.addresses == [address(DesktopAddress.Kind.cloudflare, cf)], "a Kairos name was not Cloudflare")
            // the new shape survives being saved and read again
            var saved = old
            saved.addresses = [address(DesktopAddress.Kind.cloudflare, cf), address(DesktopAddress.Kind.tailscale, ts)]
            saved.identity = String(repeating: "ab", count: 32)
            let again = try JSONDecoder().decode(PairedDesktop.self, from: try JSONEncoder().encode(saved))
            try must(again == saved, "the list or identity did not round-trip")
            try must(again.address == ts, "the pairing's own address changed")
            // an empty list in the saved data falls back to the one address; an unusable one leaves none (but is still tried)
            let empty = oldPairing.replacingOccurrences(of: "\"deviceId\": \"d_sample\"", with: "\"deviceId\": \"d_sample\", \"addresses\": []")
            try must(try JSONDecoder().decode(PairedDesktop.self, from: Data(empty.utf8)).addresses.count == 1, "an empty list was kept")
            let plain = PairedDesktop(address: "http://pc.example.ts.net:8422", username: "a", isAdmin: false, color: "", serverName: "", serverVersion: "", deviceId: "")
            try must(plain.addresses.isEmpty, "an http address went into the list")
            try must(AddressBook.candidates(plain.addresses, paired: plain.address, pinned: false).map(\.url) == ["http://pc.example.ts.net:8422"],
                     "the pairing's own address is no longer tried")
            return "old pairing -> list, round trip, http address still tried"
        },
        DecodeCheck("addresses.filter") {
            let list = [
                AnnouncedAddress(kind: "home", url: "https://192.168.1.5:8424", fingerprint: String(repeating: "cd", count: 32)),
                announced("cloudflare", cf),
                announced("cloudflare", "https://evil.example"),
                announced("cloudflare", "http://example.kairos-agents.com"),
                announced("cloudflare", "https://example.kairos-agents.com:8443"),
                announced("cloudflare", "https://kairos-agents.com"),
                announced("cloudflare", "https://evilkairos-agents.com"),
                announced("cloudflare", "https://example.kairos-agents.com.evil.example"),
                announced("cloudflare", cf + "/path"),
                announced("cloudflare", cf2 + "/"),
                announced("tailscale", ts),
                announced("tailscale", "https://stranger.example.ts.net:8422"),
                announced("carrier-pigeon", "https://pigeon.kairos-agents.com"),
                announced("cloudflare", cf.uppercased()),
                AnnouncedAddress(kind: nil, url: cf, fingerprint: nil),
                AnnouncedAddress(kind: "cloudflare", url: nil, fingerprint: nil),
            ]
            let held = [address(DesktopAddress.Kind.tailscale, ts)]
            // From a signed-in session: a Tailscale entry is kept too.
            let fromSession = AddressBook.accept(list, known: held, fromSession: true)
            try must(urls(fromSession) == [cf, cf2, ts, "https://stranger.example.ts.net:8422"], "session list was \(urls(fromSession))")
            // From the unsigned pairing answer: a Tailscale entry only if the phone holds it or claimed at it.
            let fromClaim = AddressBook.accept(list, known: held, fromSession: false)
            try must(urls(fromClaim) == [cf, cf2, ts], "claim list was \(urls(fromClaim))")
            let unknown = AddressBook.accept(list, known: [], fromSession: false, claimedAt: ts)
            try must(urls(unknown) == [cf, cf2, ts], "a claimed-at address was refused: \(urls(unknown))")
            let stranger = AddressBook.accept(list, known: [], fromSession: false)
            try must(urls(stranger) == [cf, cf2], "an unknown Tailscale entry came through an unsigned answer: \(urls(stranger))")
            try must(!fromSession.contains(where: { $0.kind == "home" || $0.kind == "carrier-pigeon" }), "home or an unknown kind was kept before it is built")
            try must(AddressBook.isCloudflareAddress(cf) && !AddressBook.isCloudflareAddress(ts) && !AddressBook.isCloudflareAddress("http://example.kairos-agents.com"),
                     "isCloudflareAddress")
            return "https only; Cloudflare for *.kairos-agents.com only; Tailscale held, claimed or from a session"
        },
        DecodeCheck("addresses.order") {
            // best first whatever order the list came in; the pairing's own address is never lost
            let mixed = [address("tailscale", ts), address("cloudflare", cf), address("home", "https://192.168.1.5:8424"), address("cloudflare", cf)]
            let pinned = AddressBook.candidates(mixed, paired: ts, pinned: true)
            try must(urls(pinned) == [cf, ts], "pinned order was \(urls(pinned))")
            let missing = AddressBook.candidates([address("cloudflare", cf)], paired: ts, pinned: true)
            try must(urls(missing) == [cf, ts] && missing.last?.kind == "tailscale", "the paired address was not added at the end: \(urls(missing))")
            let two = AddressBook.candidates([address("cloudflare", cf2), address("cloudflare", cf), address("tailscale", ts)], paired: ts, pinned: true)
            try must(urls(two) == [cf2, cf, ts], "the desktop's order inside one kind changed: \(urls(two))")
            // no identity learned yet: only the address the token already lives at
            let unpinned = AddressBook.candidates(mixed, paired: ts, pinned: false)
            try must(urls(unpinned) == [ts], "an unpinned phone would try \(urls(unpinned))")
            try must(AddressBook.candidates([address("cloudflare", "https://evil.example")], paired: ts, pinned: true).map(\.url) == [ts], "a foreign host kept the Cloudflare kind")
            try must(AddressBook.candidates([], paired: "desk.example.com", pinned: false).map(\.url) == ["https://desk.example.com"], "a bare pairing address")
            // merge: what the desktop announced first, the rest after it, never more than six
            let merged = AddressBook.merge(accepted: [address("cloudflare", cf)], saved: [address("tailscale", ts), address("cloudflare", cf)])
            try must(urls(merged) == [cf, ts], "merge was \(urls(merged))")
            let many = (0..<9).map { address("cloudflare", "https://n\($0).kairos-agents.com") }
            try must(AddressBook.merge(accepted: many, saved: []).count == AddressBook.limit, "the list is not capped")
            try must(AddressBook.sameOrigin("https://Example.kairos-agents.com/", cf) && AddressBook.sameOrigin("https://example.kairos-agents.com:443", cf), "one address, two spellings")
            return "best kind first; paired address kept; unpinned tries only the paired one; merge capped at 6"
        },
        DecodeCheck("addresses.failover") {
            let list = AddressBook.candidates([address("tailscale", ts), address("cloudflare", cf)], paired: ts, pinned: true)
            // Cloudflare answers: the walk ends there and Tailscale is never asked.
            var tried: [String] = []
            var walker = AddressWalker(list)
            while let next = walker.next() { tried.append(next.url); break }
            try must(tried == [cf] && walker.skipped.isEmpty, "the first address was not tried first")
            // Cloudflare does not answer: Tailscale is next, and the skip is recorded with its reason.
            tried = []
            walker = AddressWalker(list)
            var used: String?
            while let next = walker.next() {
                tried.append(next.url)
                if next.kind == "cloudflare" { walker.skip("did not answer"); continue }
                used = next.url
                break
            }
            try must(tried == [cf, ts] && used == ts, "failover order was \(tried)")
            try must(walker.skipped.map(\.reason) == ["did not answer"] && walker.skipped.first?.address.url == cf, "the skip was not recorded")
            // Nothing answers: the list is used up.
            walker = AddressWalker(list)
            while walker.next() != nil { walker.skip("x") }
            try must(walker.skipped.count == 2 && walker.next() == nil && walker.current == nil, "an unanswered list did not end")
            return "Cloudflare first, Tailscale next, ends when used up"
        },
        DecodeCheck("addresses.identity") {
            let key = Curve25519.Signing.PrivateKey()
            let install = DesktopIdentity.hex(key.publicKey.rawRepresentation)
            let nonce = DesktopIdentity.nonce()
            try must(nonce.count == 32 && nonce.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }, "nonce shape \(nonce)")
            try must(nonce != DesktopIdentity.nonce(), "the nonce repeats")
            try must(DesktopIdentity.isFingerprint(install), "fingerprint shape")
            let proof = identityProof(key, nonce: nonce)
            try must(DesktopIdentity.verify(proof, nonce: nonce, pinned: install), "a good proof was refused")
            try must(!DesktopIdentity.verify(proof, nonce: DesktopIdentity.nonce(), pinned: install), "a replayed answer (another nonce) was accepted")
            let other = Curve25519.Signing.PrivateKey()
            try must(!DesktopIdentity.verify(proof, nonce: nonce, pinned: DesktopIdentity.hex(other.publicKey.rawRepresentation)), "another install's fingerprint was accepted")
            // another install's key, but claiming this install's fingerprint: the key does not hash to it
            let forged = identityProof(other, nonce: nonce, install: install)
            try must(!DesktopIdentity.verify(forged, nonce: nonce, pinned: install), "a key that does not hash to the pin was accepted")
            // this install's key with a signature by another key
            var wrongSignature = proof
            wrongSignature.signature = identityProof(other, nonce: nonce).signature
            try must(!DesktopIdentity.verify(wrongSignature, nonce: nonce, pinned: install), "a signature by another key was accepted")
            for broken in [PhoneIdentityDTO(), PhoneIdentityDTO(install: install, publicKey: "AAAA", signature: "AAAA"),
                           PhoneIdentityDTO(install: install, publicKey: proof.publicKey, signature: nil)] {
                try must(!DesktopIdentity.verify(broken, nonce: nonce, pinned: install), "an incomplete proof was accepted")
            }
            try must(!DesktopIdentity.verify(proof, nonce: nonce, pinned: "not a fingerprint"), "a bad pin was accepted")
            try must(DesktopIdentity.base64url("-_-_") != nil && DesktopIdentity.base64url("a b") == nil && DesktopIdentity.base64url("") == nil, "base64url")
            return "good proof; replay, wrong key, forged fingerprint, wrong signature refused"
        },
        DecodeCheck("addresses.decode") {
            let session = try KJSON.decode(PhoneSessionDTO.self, from: """
            {"account": {"username": "alex"}, "device_id": "d_sample", "server": {"name": "Kairos"},
             "addresses": [{"kind": "cloudflare", "url": "\(cf)"}, {"kind": "tailscale", "url": "\(ts)"}, {"kind": "home", "url": "https://192.168.1.5:8424", "fingerprint": "ab"}, {"url": "no kind"}],
             "identity": {"install": "\(String(repeating: "ab", count: 32))", "public_key": "AAAA"}}
            """)
            try must(session.addresses?.count == 4, "an odd entry failed the whole list")
            try must(session.addresses?.first?.kind == "cloudflare" && session.addresses?[2].fingerprint == "ab", "entry fields")
            try must(session.identity?.install?.count == 64 && session.identity?.publicKey == "AAAA", "identity fields")
            let older = try KJSON.decode(PhoneSessionDTO.self, from: ChatSamples.phoneSession)
            try must(older.addresses == nil && older.identity == nil, "an older desktop has neither")
            let claim = try KJSON.decode(PhonePairClaimDTO.self, from: ChatSamples.pairClaim)
            try must(claim.addresses == nil && claim.identity == nil, "an older pairing answer has neither")
            return "list and identity decode; older answers have none"
        },
    ]
}
