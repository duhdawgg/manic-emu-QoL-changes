#!/usr/bin/env python3
"""Checks the software renderer's custom-layout output against an independent reference.

usage: scaled.py NATIVE.ppm OUTPUT.ppm "tx,ty,tw,th,bx,by,bw,bh,W,H"

NATIVE is a frame rendered with the 1:1 layout (top screen above bottom screen, 256x384).
The reference is built from it the way the custom layout is defined: a black W x H buffer,
then each screen scaled into its rect with nearest-neighbor sampling,
source = destination * 256 / width (or 192 / height), clamped; pixels outside the buffer
are skipped. Exits with status 1 unless OUTPUT matches it exactly.
"""
import sys
import numpy as np
from PIL import Image

native = np.asarray(Image.open(sys.argv[1]).convert('RGB'))
out = np.asarray(Image.open(sys.argv[2]).convert('RGB'))
tx, ty, tw, th, bx, by, bw, bh, W, H = (int(v) for v in sys.argv[3].split(','))
# the core grows the buffer to fit both rects
W = max(W, tx + tw, bx + bw)
H = max(H, ty + th, by + bh)
ref = np.zeros((H, W, 3), dtype=np.uint8)
for screen, (x, y, w, h) in ((native[:192], (tx, ty, tw, th)), (native[192:], (bx, by, bw, bh))):
    if w == 0 or h == 0 or x >= W or y >= H:
        continue
    vw, vh = min(w, W - x), min(h, H - y)
    cols = np.minimum(np.arange(vw) * 256 // w, 255)
    rows = np.minimum(np.arange(vh) * 192 // h, 191)
    ref[y:y + vh, x:x + vw] = screen[rows][:, cols]
if ref.shape != out.shape:
    print(f"size differs: reference {ref.shape[1]}x{ref.shape[0]}, output {out.shape[1]}x{out.shape[0]}")
    sys.exit(1)
diff = np.any(ref != out, axis=2)
if diff.any():
    ys, xs = np.nonzero(diff)
    print(f"{diff.sum()} pixels differ, first at ({xs[0]},{ys[0]})")
    sys.exit(1)
