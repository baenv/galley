"""Lists the bands of ink on a page of two PDFs, in TeX points from the top: exact where text extraction is not.

    tools/rows.py OURS.pdf LATEX.pdf [PAGE]
"""
import subprocess, sys

def bands(path, page):
    raw = subprocess.run(["pdftoppm", "-r", "722.7", "-gray", "-f", page, "-l", page, path], capture_output=True, check=True).stdout
    head, at = [], 0
    while len(head) < 4:
        end = min(i for i in (raw.find(b" ", at), raw.find(b"\n", at)) if i >= 0)
        head.append(raw[at:end]); at = end + 1
    w, h = int(head[1]), int(head[2])
    ink = [min(raw[at + y * w:at + (y + 1) * w]) < 128 for y in range(h)]
    out, start = [], None
    for y in range(h + 1):
        on = y < h and ink[y]
        if on and start is None: start = y
        if not on and start is not None: out.append((start / 10, y / 10)); start = None
    return out

page = sys.argv[3] if len(sys.argv) > 3 else "1"
a, b = bands(sys.argv[1], page), bands(sys.argv[2], page)
print("ours top-bottom | latex top-bottom | top differs, bottom differs")
for i in range(max(len(a), len(b))):
    x, y = a[i] if i < len(a) else None, b[i] if i < len(b) else None
    print(x, "|", y, "|", f"{x[0] - y[0]:+.1f} {x[1] - y[1]:+.1f}" if x and y else "")
