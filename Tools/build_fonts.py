"""Build the app's static fonts from the variable web fonts in Fonts/source.

The Kairos desktop app ships Jost and Cormorant Garamond Italic as variable
WOFF2 files (both under the SIL Open Font License, texts beside them). iOS
wants plain TTF files with one weight each, so this script cuts the weights
the app uses and writes them to KairosAgents/Resources/Fonts.

It also draws KairosEyes.ttf, the eyes the Live Activity's figure looks around with (see `eyes`).

Needs: fonttools and brotli (the workflow installs pinned versions).
"""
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


# --- The eyes that look around ---------------------------------------------------------------------------------
#
# A Live Activity cannot run a loop, but iOS itself moves a timer text on once a second. In this font a digit is not a
# number but a pair of eyes, and only the last digit of the time is drawn, so the eyes take the next of these ten poses
# every second. To change the poses, change this list; to change the eyes, change EYES. Units are those of the figure's
# own drawing (KairosAgents/Design/Mascot.swift, 140 by 140), and FigureEyes.swift lays the text over the same box.

EYES = [(49, 12), (73, 12)]             # each eye's left edge and width
EYE_TOP, EYE_HEIGHT, EYE_ROUND = 62, 26, 6
EYE_BOX = (39, 54, 56, 42)              # left, top, width, height: the text's box in the drawing
# (look right, look down, how far open), for the last digit 0 to 9
LOOKS = [(0, 0, 1), (0, 0, 1), (-7, 0, 1), (-7, 0, 1), (0, 0, 1), (0, 0, 0.12), (0, 0, 1), (7, -1, 1), (7, -1, 1), (0, 0, 1)]


def eyes():
    left, top, width, height = EYE_BOX
    unit = 1000 / width
    names = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine"]

    def draw(look):
        across, down, lid = look
        pen = TTGlyphPen(None)
        for x, wide in EYES:
            tall = max(EYE_HEIGHT * lid, 3)
            middle = EYE_TOP + EYE_HEIGHT / 2 + down
            x0, x1 = (x + across - left) * unit, (x + wide + across - left) * unit
            y0, y1 = (height - (middle + tall / 2 - top)) * unit, (height - (middle - tall / 2 - top)) * unit
            r = min(EYE_ROUND, tall / 2, wide / 2) * unit
            k = r * 0.4142                      # an octant's quadratic control point
            d = r * 0.2929
            pen.moveTo((round(x0 + r), round(y0)))
            for corner in (
                [(x0 + r - k, y0), (x0 + d, y0 + d), (x0, y0 + r - k), (x0, y0 + r)], [(x0, y1 - r)],
                [(x0, y1 - r + k), (x0 + d, y1 - d), (x0 + r - k, y1), (x0 + r, y1)], [(x1 - r, y1)],
                [(x1 - r + k, y1), (x1 - d, y1 - d), (x1, y1 - r + k), (x1, y1 - r)], [(x1, y0 + r)],
                [(x1, y0 + r - k), (x1 - d, y0 + d), (x1 - r + k, y0), (x1 - r, y0)],
            ):
                points = [(round(a), round(b)) for a, b in corner]
                if len(points) == 1:
                    pen.lineTo(points[0])
                else:
                    pen.qCurveTo(points[0], points[1])
                    pen.qCurveTo(points[2], points[3])
            pen.closePath()
        return pen.glyph()

    blank = TTGlyphPen(None).glyph()
    # The Always-On display writes the seconds as dashes: eyes straight ahead there too.
    glyphs = {".notdef": blank, "blank": blank, "colon": blank, "hyphen": draw((0, 0, 1))}
    glyphs.update({name: draw(look) for name, look in zip(names, LOOKS)})
    font = FontBuilder(1000, isTTF=True)
    font.setupGlyphOrder(list(glyphs))
    codes = {ord(":"): "colon", ord("-"): "hyphen", ord("\u2013"): "hyphen", ord(" "): "blank"}
    codes.update({ord("0") + index: name for index, name in enumerate(names)})
    font.setupCharacterMap(codes)
    font.setupGlyf(glyphs)
    seen = {"hyphen", *names}
    table = font.font["glyf"]
    font.setupHorizontalMetrics({name: (1000 if name in seen else 0, getattr(table[name], "xMin", 0)) for name in glyphs})
    tall = round(height * unit)
    font.setupHorizontalHeader(ascent=tall, descent=0)
    font.setupNameTable({"familyName": "Kairos Eyes", "styleName": "Regular", "uniqueFontIdentifier": "KairosEyes",
                         "fullName": "Kairos Eyes", "psName": "KairosEyes", "version": "Version 1.0"})
    font.setupOS2(sTypoAscender=tall, sTypoDescender=0, sTypoLineGap=0, usWinAscent=tall, usWinDescent=0)
    font.setupPost()
    # Every character with another after it draws nothing and takes no room: "12:47" is the eyes for 7.
    every = " ".join(["colon", "hyphen", *names])
    addOpenTypeFeaturesFromString(font.font, f"""
        languagesystem DFLT dflt; languagesystem latn dflt;
        @every = [{every}];
        feature ccmp {{ sub @every' @every by blank; }} ccmp;
    """)
    target = OUT / "KairosEyes.ttf"
    font.save(target)
    print(f"{target.name}: {target.stat().st_size} bytes")


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    for row in CUTS:
        cut(*row)
    eyes()


if __name__ == "__main__":
    main()
