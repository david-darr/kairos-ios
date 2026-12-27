"""Build the app's static fonts from the variable web fonts in Fonts/source.

The Kairos desktop app ships Jost and Cormorant Garamond Italic as variable
WOFF2 files (both under the SIL Open Font License, texts beside them). iOS
wants plain TTF files with one weight each, so this script cuts the weights
the app uses and writes them to KairosAgents/Resources/Fonts.

It also draws the fonts with which the Live Activity's figure moves once a second (see `figures`): KairosFace-<shape>.ttf
and KairosBody-<shape>.ttf for each of its shapes.

Needs: fonttools and brotli (the workflow installs pinned versions).
"""
import math
from pathlib import Path

from fontTools.feaLib.builder import addOpenTypeFeaturesFromString
from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import instantiateVariableFont

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "Fonts" / "source"
OUT = ROOT / "KairosAgents" / "Resources" / "Fonts"

# (source file, family, style name, PostScript name, weight)
CUTS = [
    ("Jost-Variable.woff2", "Jost", "Regular", "Jost-Regular", 400),
    ("Jost-Variable.woff2", "Jost", "Medium", "Jost-Medium", 500),
    ("Jost-Variable.woff2", "Jost", "SemiBold", "Jost-SemiBold", 600),
    ("CormorantGaramond-Italic-Variable.woff2", "Cormorant Garamond", "Medium Italic",
     "CormorantGaramond-MediumItalic", 500),
    ("CormorantGaramond-Italic-Variable.woff2", "Cormorant Garamond", "SemiBold Italic",
     "CormorantGaramond-SemiBoldItalic", 600),
]


def set_name(font, name_id, value):
    table = font["name"]
    table.setName(value, name_id, 3, 1, 0x409)  # Windows, Unicode, US English
    table.setName(value, name_id, 1, 0, 0)      # Mac, Roman, English


def cut(source, family, style, ps_name, weight):
    font = TTFont(SOURCE / source)
    font.flavor = None
    if "fvar" in font:
        axes = {axis.axisTag: axis for axis in font["fvar"].axes}
        pins = {}
        for tag, axis in axes.items():
            if tag == "wght":
                pins[tag] = max(axis.minValue, min(axis.maxValue, weight))
            else:
                pins[tag] = axis.defaultValue
        font = instantiateVariableFont(font, pins, inplace=False)
    # One family name per file keeps each cut addressable by its PostScript name.
    full = f"{family} {style}"
    for name_id in (16, 17, 21, 22, 25):
        font["name"].removeNames(nameID=name_id)
    set_name(font, 1, full)
    set_name(font, 2, "Italic" if "Italic" in style else "Regular")
    set_name(font, 3, f"{ps_name};Kairos")
    set_name(font, 4, full)
    set_name(font, 6, ps_name)
    font["OS/2"].usWeightClass = weight
    target = OUT / f"{ps_name}.ttf"
    font.save(target)
    print(f"{target.name}: {target.stat().st_size} bytes")


# --- The figure that works --------------------------------------------------------------------------------------
#
# A Live Activity cannot run a loop, but iOS itself moves a timer text on once a second. In these fonts a digit is not a
# number but a pose, and only the last digit of the time is drawn, so the figure takes the next of ten poses every second.
# It does what it does on the desktop while it thinks (mascot.js, `aj-orbit` and `aj-follow`): the gold dot goes around
# the head, the eyes follow it, and every other second the head goes down to its feet and comes up again.
# A digit of KairosFace-<shape> is the whole figure in its own colours: the body in the colour of the text, on it the
# light, the eyes and the dot. One text costs iOS clearly less every second than a body, eyes and a dot of their own.
# Only the shadow a bot's own colour gives lies under it, the same digit of KairosBody-<shape>. Kip is flat and has none.
# A new shape needs its outline in SHAPES and the place of its light in LIGHT, nothing else.

FIGURE_BOX = (8, 12, 124, 128)          # left, top, width, height: the text's box in the drawing
FEET, PRESSED = 122, 0.92               # what it is pressed to, and how tall it is then
DUCKS = [0, 1, 0, 1, 0, 1, 0, 1, 0, 1]  # for the last digit 0 to 9
LAP = [36 * digit for digit in range(10)]   # degrees the dot has gone from its place in the bite; 0 follows 9 in step
BLINK = 5
RESTS = 40                              # where it stands on a dimmed display, as in the desktop's thinking pose
AROUND = (70, 76)                       # the middle of the lap
DOT, GAP = 7.75, 10.25                  # the dot as it is seen, and with the gap around it
FOLLOW = 4                              # how far the eyes go after the dot
BITE = (100, 36, 20)
EYES, EYE_TOP, EYE_HEIGHT, EYE_ROUND = [(49, 12), (73, 12)], 62, 26, 6


def oval(cx, cy, r):
    return [(cx + r * math.cos(math.radians(a)), cy + r * math.sin(math.radians(a))) for a in range(0, 360, 3)]


def rounded(left, top, width, height, *radii):
    """A box with the radii of its corners: top left, top right, bottom right, bottom left, or one for all."""
    a, b, c, d = radii * 4 if len(radii) == 1 else radii
    points = []
    for cx, cy, r, begin in ((left + a, top + a, a, 180), (left + width - b, top + b, b, 270),
                             (left + width - c, top + height - c, c, 0), (left + d, top + height - d, d, 90)):
        points += [(cx + r * math.cos(math.radians(begin + t)), cy + r * math.sin(math.radians(begin + t))) for t in range(0, 91, 3)]
    return points


def hexagon():
    corners, points = [(70, 28), (111.6, 52), (111.6, 100), (70, 124), (28.4, 100), (28.4, 52)], []
    for index, (x, y) in enumerate(corners):
        ends = []
        for ox, oy in (corners[index - 1], corners[(index + 1) % 6]):
            far = math.hypot(ox - x, oy - y)
            ends.append((x + (ox - x) / far * 5.7735, y + (oy - y) / far * 5.7735))   # radius 10 at 120 degrees
        middle = math.hypot(x - 70, y - 76)
        cx, cy = x + (70 - x) / middle * 11.547, y + (76 - y) / middle * 11.547
        begin = math.atan2(ends[0][1] - cy, ends[0][0] - cx)
        points += [(cx + 10 * math.cos(begin + math.radians(t)), cy + 10 * math.sin(begin + math.radians(t))) for t in range(0, 61, 3)]
    return points


def hem():
    points = [(28, 74), (112, 74), (112, 110)]
    for x0, cx, cy, x1 in ((112, 98, 128, 84), (84, 70, 128, 56), (56, 42, 128, 28)):
        for step in range(1, 13):
            t = step / 12
            points.append(((1 - t) ** 2 * x0 + 2 * t * (1 - t) * cx + t * t * x1, (1 - t * t - (1 - t) ** 2) * cy + (t * t + (1 - t) ** 2) * 110))
    return points


# The outlines of MascotShape (KairosAgents/Design/Mascot.swift, shapePath), each a union.
SHAPES = {
    "round": [oval(70, 76, 44)],
    "squircle": [rounded(27, 33, 86, 86, 30)],
    "tall": [rounded(33, 28, 74, 96, 37)],
    "dome": [oval(70, 74, 42), rounded(28, 74, 84, 46, 0, 0, 14, 14)],
    "wide": [rounded(16, 44, 108, 76, 38)],
    "hex": [hexagon()],
    "scallop": [oval(70, 76, 34)] + [oval(70 + 32 * math.cos(a), 76 + 32 * math.sin(a), 15) for a in (math.radians(22.5 + 45 * n) for n in range(8))],
    "ghost": [oval(70, 74, 42), hem()],
}


# Where the light lies on each (Mascot.swift, highlight), and the colours: eyes, dot, and a bot's light, dot and its light.
LIGHT = {"round": (53, 52), "squircle": (51, 50), "tall": (52, 46), "dome": (53, 50), "wide": (43, 60), "hex": (52, 52), "scallop": (52, 51), "ghost": (53, 50)}
KIP = [(0x1B, 0x16, 0x12), (0xE2, 0xB1, 0x54)]
BOT = [(0x3A, 0x2A, 0x20), (0xFF, 0xFF, 0xFF, 0.55), (0xB8, 0x84, 0x2F), (0xEB, 0xC0, 0x6A)]
TEXT = 0xFFFF                           # a font's word for the colour of the text


def spans(shapes, x):
    """What the shapes together cover of the upright line at x."""
    found = []
    for shape in shapes:
        cuts = sorted(y0 + (x - x0) / (x1 - x0) * (y1 - y0) for (x0, y0), (x1, y1) in zip(shape, shape[1:] + shape[:1]) if (x0 <= x) != (x1 <= x))
        found += zip(cuts[::2], cuts[1::2])
    joined = []
    for low, high in sorted(found):
        if joined and low <= joined[-1][1]:
            joined[-1] = (joined[-1][0], max(high, joined[-1][1]))
        else:
            joined.append((low, high))
    return joined


def without(kept, gone):
    for low, high in gone:
        kept = [part for a, b in kept for part in ((a, min(b, low)), (max(a, high), b)) if part[1] - part[0] > 0.01]
    return kept


def simpler(points, most=0.03):
    """The same line with fewer points."""
    if len(points) < 3:
        return points
    (x0, y0), (x1, y1) = points[0], points[-1]
    long = math.hypot(x1 - x0, y1 - y0) or 1
    off, at = max((abs((x - x0) * (y1 - y0) - (y - y0) * (x1 - x0)) / long, n) for n, (x, y) in enumerate(points[1:-1], 1))
    return [points[0], points[-1]] if off <= most else simpler(points[:at + 1], most)[:-1] + simpler(points[at:], most)


def outline(kept, gone=()):
    """The shapes `kept` without `gone`, as outlines. Cut into upright strips where parts begin or end; the strips lie a
    hair over each other, or a line would be seen between them."""
    xs = [x for shape in kept for x, _ in shape]
    step, left = 0.1, min(xs) + 0.02
    done, open_ = [], []
    for n in range(int((max(xs) - left) / step) + 1):
        x = left + n * step
        now = without(spans(kept, x), spans(gone, x))
        if len(now) != len(open_) or any(a[-1][1] >= high or a[-1][2] <= low for a, (low, high) in zip(open_, now)):
            for strip in open_:
                strip.append((x, *strip[-1][1:]))
            done += open_
            open_ = [[(x - step, low, high)] for low, high in now]
        for strip, (low, high) in zip(open_, now):
            strip.append((x, low, high))
    return [(simpler([(x, low) for x, low, _ in strip]) + simpler([(x, high) for x, _, high in strip][::-1])) for strip in done + open_ if len(strip) > 3]


def figures():
    left, top, width, height = FIGURE_BOX
    unit = 1000 / width

    def down(y, ducks):
        return FEET - (FEET - y) * PRESSED if ducks else y

    def pressed(shapes, ducks):
        return [[(x, down(y, ducks)) for x, y in shape] for shape in shapes]

    def dot(degrees, ducks):
        """Where it stands, and which way it is turned. It goes down with the head."""
        a = math.radians(degrees)
        x, y = BITE[0] - AROUND[0], BITE[1] - AROUND[1]
        return AROUND[0] + x * math.cos(a) - y * math.sin(a), down(AROUND[1] + x * math.sin(a) + y * math.cos(a), ducks), a

    def glyph(outlines):
        pen = TTGlyphPen(None)
        for points in outlines:
            points = [(round((x - left) * unit), round((top + height - y) * unit)) for x, y in points]
            pen.moveTo(points[0])
            for point in points[1:]:
                pen.lineTo(point)
            pen.closePath()
        return pen.glyph()

    def eyes_at(degrees, ducks, lid):
        x, y, _ = dot(degrees, False)
        far, tall = math.hypot(x - AROUND[0], y - AROUND[1]), EYE_HEIGHT * lid
        middle = down(EYE_TOP + EYE_HEIGHT / 2 + (y - AROUND[1]) / far * FOLLOW, ducks)
        across = (x - AROUND[0]) / far * FOLLOW
        return [rounded(left + across, middle - tall / 2, wide, tall, min(EYE_ROUND, tall / 2, wide / 2)) for left, wide in EYES]

    poses = [(degrees, ducks, 0.12 if digit == BLINK else 1) for digit, (degrees, ducks) in enumerate(zip(LAP, DUCKS))] + [(RESTS, 0, 1)]

    def parts(pose):
        """What is seen of the body, what of it has light on it, the eyes, the dot, and the dot's own light."""
        degrees, ducks, lid = pose
        x, y, a = dot(degrees, ducks)
        gone = pressed([oval(*BITE)], ducks) + [oval(x, y, GAP)]
        # A bot's dot has its light from the upper left, turned with it as the desktop's is.
        lx, ly = x - 1.6 * math.cos(a) + 1.6 * math.sin(a), y - 1.6 * math.sin(a) - 1.6 * math.cos(a)
        return gone, glyph(eyes_at(degrees, ducks, lid)), glyph([oval(x, y, DOT)]), glyph(outline([oval(lx, ly, 7.2)], [ring(x, y, DOT)])), oval(x, y, DOT)

    def pill(cx, cy):
        turn = math.radians(-24)
        return [(cx + x * math.cos(turn) - y * math.sin(turn), cy + x * math.sin(turn) + y * math.cos(turn)) for x, y in rounded(-11, -4.5, 22, 9, 4.5)]

    def font(name, plain, layers, colours):
        digits(name, name.replace("Kairos", "Kairos ").replace("-", " "), FIGURE_BOX, plain[:10], plain[10], layers, colours)

    for name, shape in [("kip", SHAPES["round"]), *SHAPES.items()]:
        shades, plain, layers = [], [], []
        for pose in poses:
            gone, eyes, gold, shine, spot = parts(pose)
            whole = outline(pressed(shape, pose[1]), gone)
            shades.append(glyph(whole))
            plain.append(glyph(whole + [spot]))     # without colours, and for how large it is
            if name == "kip":
                layers.append([(glyph(whole), TEXT), (eyes, 0), (gold, 1)])
            else:
                lit = outline(pressed(within(shape, -6, -7), pose[1]), gone)
                light = outline(pressed([pill(*LIGHT[name])], pose[1]), gone)
                layers.append([(glyph(lit), TEXT), (glyph(light), 1), (eyes, 0), (gold, 2), (shine, 3)])
        font(f"KairosFace-{name}", plain, layers, KIP if name == "kip" else BOT)
        if name != "kip":
            font(f"KairosBody-{name}", shades, (), ())


def within(shape, dx, dy):
    """What the shape and the same shape moved by that much have in common, as outlines."""
    moved = [[(x + dx, y + dy) for x, y in part] for part in shape]
    left, right = min(x for part in shape for x, _ in part), max(x for part in shape for x, _ in part)
    top, bottom = min(y for part in shape for _, y in part) - 20, max(y for part in shape for _, y in part) + 20
    # All around the shape: what is left of the moved one without that lies in both.
    around = outline([[(left - 20, top), (right + 20, top), (right + 20, bottom), (left - 20, bottom)]], shape)
    return outline(moved, around)


def ring(x, y, r):
    """Everything around a circle, up to a box about it."""
    return oval(x, y, r) + [(x + r, y), (x + 30, y), (x + 30, y - 30), (x - 30, y - 30), (x - 30, y + 30), (x + 30, y + 30), (x + 30, y)]


# --- A font whose digits are poses -----------------------------------------------------------------------------

def digits(ps_name, full, box, poses, dash, layers=(), colours=()):
    tall = round(box[3] * 1000 / box[2])
    names = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine"]
    blank = TTGlyphPen(None).glyph()
    glyphs = {".notdef": blank, "blank": blank, "colon": blank, "hyphen": dash}
    glyphs.update(zip(names, poses))
    painted = {}
    for name, parts in zip([*names, "hyphen"], layers):
        painted[name] = [(f"{name}.{n}", colour) for n, (_, colour) in enumerate(parts)]
        glyphs.update({f"{name}.{n}": part for n, (part, _) in enumerate(parts)})
    font = FontBuilder(1000, isTTF=True)
    font.setupGlyphOrder(list(glyphs))
    codes = {ord(":"): "colon", ord("-"): "hyphen", ord("\u2013"): "hyphen", ord(" "): "blank"}
    codes.update({ord("0") + index: name for index, name in enumerate(names)})
    font.setupCharacterMap(codes)
    font.setupGlyf(glyphs)
    seen = {"hyphen", *names, *(name for parts in painted.values() for name, _ in parts)}
    table = font.font["glyf"]
    font.setupHorizontalMetrics({name: (1000 if name in seen else 0, getattr(table[name], "xMin", 0)) for name in glyphs})
    font.setupHorizontalHeader(ascent=tall, descent=0)
    font.setupNameTable({"familyName": full, "styleName": "Regular", "uniqueFontIdentifier": ps_name,
                         "fullName": full, "psName": ps_name, "version": "Version 1.0"})
    font.setupOS2(sTypoAscender=tall, sTypoDescender=0, sTypoLineGap=0, usWinAscent=tall, usWinDescent=0)
    font.setupPost()
    if painted:
        font.setupCPAL([[tuple(part / 255 for part in colour[:3]) + (colour[3] if len(colour) > 3 else 1.0,) for colour in colours]])
        font.setupCOLR(painted, version=0)
    # Every character with another after it draws nothing and takes no room: "12:47" is the pose for 7.
    every = " ".join(["colon", "hyphen", *names])
    addOpenTypeFeaturesFromString(font.font, f"""
        languagesystem DFLT dflt; languagesystem latn dflt;
        @every = [{every}];
        feature ccmp {{ sub @every' @every by blank; }} ccmp;
    """)
    target = OUT / f"{ps_name}.ttf"
    font.save(target)
    print(f"{target.name}: {target.stat().st_size} bytes")


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    for row in CUTS:
        cut(*row)
    figures()


if __name__ == "__main__":
    main()
