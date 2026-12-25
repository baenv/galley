"""Writes the outlines the page draws its type with: a JSON list of one object for each face, glyph number to SVG path.

    python3 page/glyphs.py OUT.json      needs fontTools

A browser cannot draw a glyph by its number, and the engine speaks in numbers."""
import io, json, os, sys
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.subset import Options, Subsetter
from fontTools.ttLib import TTFont

# In the engine's order: engine/face.blood.
FACES = ["lmroman10-regular", "lmroman10-italic", "lmroman10-bold", "lmroman10-bolditalic", "lmmono10-regular", "lmroman12-bold",
         "lmroman17-regular", "lmroman12-regular", "lmroman9-regular", "lmroman8-regular", "latinmodern-math"]
TEXT = [(0x20, 0x17F), (0x1A0, 0x1B0), (0x1EA0, 0x1EF9), (0x2010, 0x2044), (0xFB00, 0xFB04)]
MATH = [(0x20, 0x7E), (0xA0, 0xFF), (0x2C6, 0x2DD), (0x300, 0x33F), (0x370, 0x3FF), (0x2010, 0x23FF), (0x25A0, 0x25CF), (0x27E6, 0x27FF),
        (0x1D400, 0x1D467), (0x1D49C, 0x1D503), (0x1D538, 0x1D56B), (0x1D6A8, 0x1D71B)]
folder = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "fonts")

out = []
for name in FACES:
    path = os.path.join(folder, name + ".otf")
    whole = TTFont(path)
    order, glyphs = whole.getGlyphOrder(), whole.getGlyphSet()
    # The subsetter knows which larger and smaller forms go with a sign, and which letters join.
    small, how = TTFont(path), Options()
    how.layout_features, how.notdef_outline = ["*"] if "math" in name else ["liga", "kern"], True
    s = Subsetter(how)
    s.populate(unicodes=[c for a, b in (MATH if "math" in name else TEXT) for c in range(a, b + 1)])
    s.subset(small)
    keep, paths = set(small.getGlyphOrder()), {}
    for i, g in enumerate(order):
        if g in keep:
            pen = SVGPathPen(glyphs, lambda v: str(round(v)))
            glyphs[g].draw(pen)
            if pen.getCommands():
                paths[i] = pen.getCommands()
    out.append(paths)
with open(sys.argv[1], "w") as f:
    json.dump(out, f, separators=(",", ":"))
