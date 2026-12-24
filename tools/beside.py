"""Compares our PDF with the one real LaTeX makes from the exported .tex: where each word stands on its page.

    tools/beside.py OURS.pdf LATEX.pdf
"""
import html, re, subprocess, sys
from collections import Counter

def words(path):
    out, page = [], 0
    text = subprocess.run(["pdftotext", "-bbox", path, "-"], capture_output=True, text=True, check=True).stdout
    for line in text.splitlines():
        if "<page " in line: page += 1
        m = re.search(r'xMin="([\d.]+)" yMin="([\d.]+)" xMax="([\d.]+)" yMax="([\d.]+)">(.*?)</word>', line)
        if m: out.append((page, float(m[1]), float(m[4]), html.unescape(m[5])))
    return out

a, b = words(sys.argv[1]), words(sys.argv[2])
import difflib
pairs = [(i + k, j + k) for i, j, n in difflib.SequenceMatcher(None, [w[3] for w in a], [w[3] for w in b], autojunk=False).get_matching_blocks() for k in range(n)]
dx = [round(a[i][1] - b[j][1], 1) for i, j in pairs if a[i][0] == b[j][0]]
dy = [round(a[i][2] - b[j][2], 1) for i, j in pairs if a[i][0] == b[j][0]]
moved = sum(a[i][0] != b[j][0] for i, j in pairs)
print(f"{len(a)} words here, {len(b)} there, {len(pairs)} the same, {moved} on another page")
if dx:
    print("within 1 pt across:", sum(abs(v) <= 1 for v in dx), "within 1 pt down:", sum(abs(v) <= 1 for v in dy), "of", len(dx))
    last = None
    for (i, j) in pairs:
        if a[i][0] != b[j][0]: continue
        d = (round(a[i][1] - b[j][1]), round(a[i][2] - b[j][2], 1))
        if d != last and (last is None or abs(d[1] - last[1]) > 0.4 or abs(d[0] - last[0]) > 1): print(f"  page {a[i][0]} at y {b[j][2]:.0f}: across {d[0]:+}, down {d[1]:+}  {a[i][3]!r}")
        last = d
