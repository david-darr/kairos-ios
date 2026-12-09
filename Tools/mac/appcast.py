#!/usr/bin/env python3
"""The Mac app's Sparkle update feed: EdDSA (ed25519) signatures for a DMG and for the feed itself.

Sparkle checks both with the public key in the app's Info.plist (`SUPublicEDKey`): the feed must carry a valid
signature block (`SURequireSignedFeed`), and the DMG must match its item's `sparkle:edSignature` before it is opened
(`SUVerifyUpdateBeforeExtraction`). The private key is the base64 32-byte seed Sparkle's `generate_keys -x` writes. It
is read from a file or an environment variable, never from the command line, and never printed.

    appcast.py keygen PRIVATE_OUT                 a throwaway key pair for tests; prints the public key
    appcast.py public --key-env NAME              prints the public key of a private key
    appcast.py make --key-env NAME --dmg F --url URL --version V --build N --channel stable|beta
                    --link URL [--old FEED] --out FEED
                                                  the feed with this build as its channel's item, signed
    appcast.py verify --public-key B64 FEED [--dmg F]
                                                  checks the feed's signature, and that F matches its item

One feed (`appcast.xml`) holds the newest stable item and, when it is newer, the newest beta item
(`<sparkle:channel>beta</sparkle:channel>`). The app turns the beta channel on with its "Beta updates" switch.
Needs the `cryptography` package.
"""

import argparse
import base64
import email.utils
import os
import re
import sys
import time
import xml.etree.ElementTree as ET
from xml.sax.saxutils import escape, quoteattr

from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey, Ed25519PublicKey

SPARKLE_NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"
SIG_PREFIX = b"<!-- sparkle-signatures:\n"
SIG_SUFFIX = b"-->"
MIN_OS = "26.0"


def fail(message):
    print(f"appcast: {message}", file=sys.stderr)
    sys.exit(1)


def load_private(args):
    if args.key_env:
        text = os.environ.get(args.key_env, "")
    elif args.key_file:
        with open(args.key_file, encoding="utf-8") as f:
            text = f.read()
    else:
        fail("give --key-env or --key-file")
    try:
        seed = base64.b64decode(text.strip(), validate=True)
    except ValueError:
        fail("the private key is not base64")
    if len(seed) != 32:
        fail("the private key must be a 32-byte ed25519 seed (Sparkle's generate_keys -x format)")
    return Ed25519PrivateKey.from_private_bytes(seed)


def public_b64(private):
    raw = private.public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw)
    return base64.b64encode(raw).decode()


def sign(private, data):
    return base64.b64encode(private.sign(data)).decode()


def split_feed(data):
    """The feed's signed content and its signature block (edSignature, length), as Sparkle reads them."""
    at = data.rfind(SIG_PREFIX)
    if at < 0:
        return data, None, None
    end = data.find(SIG_SUFFIX, at + len(SIG_PREFIX))
    if end < 0:
        return data, None, None
    block = data[at + len(SIG_PREFIX):end].decode("utf-8")
    signature = length = None
    for line in block.splitlines():
        if line.startswith("edSignature:"):
            signature = line[len("edSignature:"):].strip()
        elif line.startswith("length:"):
            length = int(line[len("length:"):].strip())
    return data[:at], signature, length


def read_items(path):
    """The items of an existing feed, as dicts. A missing file is an empty feed."""
    if not path or not os.path.exists(path):
        return []
    with open(path, "rb") as f:
        content, _, _ = split_feed(f.read())
    root = ET.fromstring(content)
    items = []
    for item in root.iter("item"):
        enclosure = item.find("enclosure")
        if enclosure is None:
            continue
        items.append({
            "title": item.findtext("title", ""),
            "pubDate": item.findtext("pubDate", ""),
            "version": item.findtext(f"{{{SPARKLE_NS}}}version", ""),
            "short": item.findtext(f"{{{SPARKLE_NS}}}shortVersionString", ""),
            "minimumSystemVersion": item.findtext(f"{{{SPARKLE_NS}}}minimumSystemVersion", MIN_OS),
            "channel": item.findtext(f"{{{SPARKLE_NS}}}channel", "") or "stable",
            "link": item.findtext("link", ""),
            "url": enclosure.get("url", ""),
            "length": enclosure.get("length", "0"),
            "signature": enclosure.get(f"{{{SPARKLE_NS}}}edSignature", ""),
        })
    return items


def build_number(item):
    try:
        return int(item["version"])
    except ValueError:
        return -1


def render(items):
    lines = [
        '<?xml version="1.0" encoding="utf-8"?>',
        f'<rss version="2.0" xmlns:sparkle="{SPARKLE_NS}">',
        "  <channel>",
        "    <title>Kairos for Mac</title>",
    ]
    for item in items:
        lines += [
            "    <item>",
            f"      <title>{escape(item['title'])}</title>",
            f"      <pubDate>{escape(item['pubDate'])}</pubDate>",
            f"      <sparkle:version>{escape(item['version'])}</sparkle:version>",
            f"      <sparkle:shortVersionString>{escape(item['short'])}</sparkle:shortVersionString>",
            f"      <sparkle:minimumSystemVersion>{escape(item['minimumSystemVersion'])}</sparkle:minimumSystemVersion>",
        ]
        if item["channel"] != "stable":
            lines.append(f"      <sparkle:channel>{escape(item['channel'])}</sparkle:channel>")
        lines += [
            f"      <link>{escape(item['link'])}</link>",
            f"      <enclosure url={quoteattr(item['url'])} length={quoteattr(str(item['length']))}"
            f" type=\"application/octet-stream\" sparkle:edSignature={quoteattr(item['signature'])}/>",
            "    </item>",
        ]
    lines += ["  </channel>", "</rss>", ""]
    return "\n".join(lines).encode("utf-8")


def signed_feed(private, content):
    block = f"edSignature: {sign(private, content)}\nlength: {len(content)}\n".encode()
    return content + SIG_PREFIX + block + SIG_SUFFIX + b"\n"


def cmd_keygen(args):
    private = Ed25519PrivateKey.generate()
    seed = private.private_bytes(serialization.Encoding.Raw, serialization.PrivateFormat.Raw,
                                 serialization.NoEncryption())
    fd = os.open(args.private_out, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        f.write(base64.b64encode(seed).decode() + "\n")
    print(public_b64(private))


def cmd_public(args):
    print(public_b64(load_private(args)))


def cmd_make(args):
    private = load_private(args)
    if args.channel not in ("stable", "beta"):
        fail("channel must be stable or beta")
    if not re.fullmatch(r"[0-9]+", args.build):
        fail("build must be a number (CFBundleVersion)")
    with open(args.dmg, "rb") as f:
        dmg = f.read()
    new = {
        "title": f"Kairos {args.version} ({args.build})",
        "pubDate": email.utils.formatdate(time.time(), usegmt=True),
        "version": args.build,
        "short": args.version,
        "minimumSystemVersion": MIN_OS,
        "channel": args.channel,
        "link": args.link,
        "url": args.url,
        "length": str(len(dmg)),
        "signature": sign(private, dmg),
    }
    old = read_items(args.old)
    stable = [i for i in old if i["channel"] == "stable"]
    beta = [i for i in old if i["channel"] == "beta"]
    if args.channel == "stable":
        stable = [new]
    else:
        beta = [new]
    stable = sorted(stable, key=build_number)[-1:]
    beta = sorted(beta, key=build_number)[-1:]
    # A beta older than the newest stable is dropped: beta testers get the stable build.
    if stable and beta and build_number(beta[0]) <= build_number(stable[0]):
        beta = []
    content = render(stable + beta)
    with open(args.out, "wb") as f:
        f.write(signed_feed(private, content))
    print(f"Feed: stable {stable[0]['short'] + ' (' + stable[0]['version'] + ')' if stable else 'none'}, "
          f"beta {beta[0]['short'] + ' (' + beta[0]['version'] + ')' if beta else 'none'}")


def cmd_verify(args):
    try:
        public = Ed25519PublicKey.from_public_bytes(base64.b64decode(args.public_key, validate=True))
    except ValueError:
        fail("the public key is not a base64 32-byte ed25519 key")
    with open(args.feed, "rb") as f:
        content, signature, length = split_feed(f.read())
    if not signature:
        fail("the feed has no signature block")
    if length != len(content):
        fail(f"the feed's signed length ({length}) is not its length ({len(content)})")
    try:
        public.verify(base64.b64decode(signature), content)
    except (InvalidSignature, ValueError):
        fail("the feed's signature does not match the public key")
    print("Feed signature: valid")
    items = read_items(args.feed)
    if not items:
        fail("the feed has no items")
    if args.dmg:
        with open(args.dmg, "rb") as f:
            dmg = f.read()
        name = os.path.basename(args.dmg)
        matches = [i for i in items if i["url"].endswith("/" + name)]
        if not matches:
            fail(f"no item in the feed is {name}")
        item = matches[0]
        if int(item["length"]) != len(dmg):
            fail("the item's length is not the DMG's length")
        try:
            public.verify(base64.b64decode(item["signature"]), dmg)
        except (InvalidSignature, ValueError):
            fail("the DMG's signature in the feed does not match the public key")
        print(f"DMG signature: valid ({item['channel']} item {item['short']} ({item['version']}), {len(dmg)} bytes)")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)

    p = sub.add_parser("keygen")
    p.add_argument("private_out")
    p.set_defaults(run=cmd_keygen)

    for name, run in (("public", cmd_public), ("make", cmd_make)):
        p = sub.add_parser(name)
        p.add_argument("--key-env")
        p.add_argument("--key-file")
        p.set_defaults(run=run)
        if name == "make":
            for flag in ("--dmg", "--url", "--version", "--build", "--channel", "--link", "--out"):
                p.add_argument(flag, required=True)
            p.add_argument("--old")

    p = sub.add_parser("verify")
    p.add_argument("--public-key", required=True)
    p.add_argument("--dmg")
    p.add_argument("feed")
    p.set_defaults(run=cmd_verify)

    args = parser.parse_args()
    args.run(args)


if __name__ == "__main__":
    main()
