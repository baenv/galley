"""Writes fonts/<name>.gm, the numbers the engine sets type with, from fonts/<name>.otf.

Run it when a font changes: /usr/bin/python3 tools/fontpack.py. Fonts whose pack is newer are skipped.
All integers are little-endian. Layout: "GLM2", upem, glyph count, ascender, descender (16 bits each),
advances (u16 each), ink bottom, top and right edge (3 x i16 each), then three tables that start with a u32 count:
code point ranges (start, end, first glyph: u32 each), kerning (left << 16 | right as u32, value as i32)
sorted by key, and ligatures (left, right, result, 0: u16 each)."""
import glob
import os
import struct
from multiprocessing import Pool

from fontTools.pens.boundsPen import BoundsPen
from fontTools.ttLib import TTFont

os.chdir(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "fonts"))


def subtables(lookup):
    for s in lookup.SubTable:
        yield s.ExtSubTable if hasattr(s, "ExtSubTable") else s


def lookups(table, tag):
    seen = []
    for rec in table.FeatureList.FeatureRecord:
        if rec.FeatureTag == tag:
            for i in rec.Feature.LookupListIndex:
                if i not in seen:
                    seen.append(i)
    return [table.LookupList.Lookup[i] for i in sorted(seen)]


def pack(path):
    font = TTFont(path)
    order = font.getGlyphOrder()
    gid = {n: i for i, n in enumerate(order)}
    glyphs = font.getGlyphSet()
    cmap = font.getBestCmap()
    out = bytearray(b"GLM2")
    out += struct.pack("<HHhh", font["head"].unitsPerEm, len(order), font["hhea"].ascent, font["hhea"].descent)
    for n in order:
        out += struct.pack("<H", font["hmtx"][n][0])
    for n in order:
        pen = BoundsPen(glyphs)
        glyphs[n].draw(pen)
        b = pen.bounds or (0, 0, 0, 0)
        out += struct.pack("<hhh", int(b[1] // 1), int(-(-b[3] // 1)), int(-(-b[2] // 1)))

    ranges = []
    for cp in sorted(cmap):
        g = gid[cmap[cp]]
        if ranges and ranges[-1][1] + 1 == cp and ranges[-1][2] + cp - ranges[-1][0] == g:
            ranges[-1][1] = cp
        else:
            ranges.append([cp, cp, g])
    out += struct.pack("<I", len(ranges))
    for r in ranges:
        out += struct.pack("<III", *r)

    # Kerning for the letters a note can hold. Math fonts are spaced by their MATH table.
    text = {n for cp, n in cmap.items() if cp < 0x250 or 0x1E00 <= cp < 0x1F00 or 0x2010 <= cp < 0x2040}
    ligs = []
    if "GSUB" in font and "MATH" not in font:
        chains = {}
        for lk in lookups(font["GSUB"].table, "liga"):
            for s in subtables(lk):
                for first, items in getattr(s, "ligatures", {}).items():
                    for lig in items:
                        chains[(first, *lig.Component)] = lig.LigGlyph
        for parts, made in sorted(chains.items(), key=lambda c: len(c[0])):
            left = parts[0] if len(parts) == 2 else chains.get(parts[:-1])
            if left:
                ligs.append((gid[left], gid[parts[-1]], gid[made]))
                text.add(made)
    kern = {}
    if "GPOS" in font and "MATH" not in font:
        for lk in lookups(font["GPOS"].table, "kern"):
            found = {}
            for s in subtables(lk):
                if s.LookupType != 2:
                    continue
                rows = {}
                rights = {}
                if s.Format == 2:
                    for right in text:
                        rights.setdefault(s.ClassDef2.classDefs.get(right, 0), []).append(right)
                for i, left in enumerate(s.Coverage.glyphs):
                    if left not in text:
                        continue
                    if s.Format == 1:
                        for pv in s.PairSet[i].PairValueRecord:
                            if pv.SecondGlyph in text and pv.Value1:
                                found.setdefault((left, pv.SecondGlyph), pv.Value1.XAdvance or 0)
                    else:
                        c = s.ClassDef1.classDefs.get(left, 0)
                        if c not in rows:
                            cells = s.Class1Record[c].Class2Record
                            rows[c] = [(k, cells[k].Value1.XAdvance or 0) for k in rights if cells[k].Value1]
                        for k, v in rows[c]:
                            for right in rights[k]:
                                found.setdefault((left, right), v)
            for k, v in found.items():
                kern[k] = kern.get(k, 0) + v
    pairs = sorted((gid[a] << 16 | gid[b], v) for (a, b), v in kern.items() if v)
    out += struct.pack("<I", len(pairs))
    for k, v in pairs:
        out += struct.pack("<Ii", k, v)
    out += struct.pack("<I", len(ligs))
    for a, b, c in ligs:
        out += struct.pack("<HHHH", a, b, c, 0)

    name = path[:-4] + ".gm"
    with open(name, "wb") as f:
        f.write(out)
    print(f"{name}: {len(out)} bytes, {len(ranges)} ranges, {len(pairs)} kerns, {len(ligs)} ligatures")


if __name__ == "__main__":
    stale = [p for p in sorted(glob.glob("*.otf"))
             if not os.path.exists(p[:-4] + ".gm") or os.path.getmtime(p[:-4] + ".gm") < os.path.getmtime(p)]
    with Pool(4) as pool:
        pool.map(pack, stale, chunksize=1)
