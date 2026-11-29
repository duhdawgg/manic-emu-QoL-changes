#!/usr/bin/env python3
"""Compares two frame dumps (PPM/PNG).

usage: cmp.py A B [--identical] [--out side_by_side.png]

Prints how many pixels differ and how many differ by more than 24 levels (a visible
difference). With --identical, exits with status 1 unless the images are exactly equal.
Images of different sizes are compared after scaling B to A's size.
"""
import sys
from PIL import Image, ImageChops

args = [a for a in sys.argv[1:] if not a.startswith('--')]
identical = '--identical' in sys.argv
out = sys.argv[sys.argv.index('--out') + 1] if '--out' in sys.argv else None
if out in args:
    args.remove(out)

a = Image.open(args[0]).convert('RGB')
b = Image.open(args[1]).convert('RGB')
if a.size != b.size:
    b = b.resize(a.size, Image.BOX)

d = ImageChops.difference(a, b)
pixels = d.get_flattened_data() if hasattr(d, 'get_flattened_data') else d.getdata()
worst = [max(p) for p in pixels]
n = len(worst)
anydiff = sum(1 for v in worst if v > 0)
visible = sum(1 for v in worst if v > 24)
print(f"{args[0]} vs {args[1]}: differing px {anydiff}/{n} ({100*anydiff/n:.2f}%), "
      f">24 levels: {visible} ({100*visible/n:.2f}%), max {max(worst)}")

if out:
    w, h = a.size
    side = Image.new('RGB', (w * 3, h))
    side.paste(a, (0, 0))
    side.paste(b, (w, 0))
    side.paste(d.point(lambda v: min(255, v * 4)), (2 * w, 0))
    side.save(out)

sys.exit(1 if identical and anydiff else 0)
