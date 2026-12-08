"""FSR 1 reference in numpy (float32): the math of AMD's ffx_fsr1.h (EASU + RCAS, 32-bit path)
with exact division, as in System.core's FSR look. Images are float32 arrays (H, W, 3) in 0..1,
row 0 at the top. Texels outside the picture read as the nearest edge texel."""
import numpy as np

f32 = np.float32


def fetch(img, x, y):
    h, w, _ = img.shape
    return img[np.clip(y, 0, h - 1), np.clip(x, 0, w - 1)]


def luma(c):
    return c[..., 2] * f32(0.5) + (c[..., 0] * f32(0.5) + c[..., 1])


def easu_set(dirx, diry, ln, w, lA, lB, lC, lD, lE):
    lenX = np.maximum(np.abs(lD - lC), np.abs(lC - lB))
    dirX = lD - lB
    dirx = dirx + dirX * w
    lenX = np.clip(np.abs(dirX) / np.maximum(lenX, f32(1e-30)), 0, 1).astype(f32)
    ln = ln + lenX * lenX * w
    lenY = np.maximum(np.abs(lE - lC), np.abs(lC - lA))
    dirY = lE - lA
    diry = diry + dirY * w
    lenY = np.clip(np.abs(dirY) / np.maximum(lenY, f32(1e-30)), 0, 1).astype(f32)
    ln = ln + lenY * lenY * w
    return dirx, diry, ln


def easu_tap(aC, aW, offx, offy, dirx, diry, lenx, leny, lob, clp, c):
    vx = (offx * dirx + offy * diry) * lenx
    vy = (offx * (-diry) + offy * dirx) * leny
    d2 = np.minimum(vx * vx + vy * vy, clp)
    wB = f32(2.0 / 5.0) * d2 - f32(1.0)
    wA = lob * d2 - f32(1.0)
    wB = wB * wB
    wA = wA * wA
    wB = f32(25.0 / 16.0) * wB - f32(25.0 / 16.0 - 1.0)
    w = wB * wA
    return aC + c * w[..., None], aW + w


def easu(img, out_w, out_h):
    """Upscale img (H, W, 3) to (out_h, out_w, 3). Output pixel o's centre in input texels,
    minus 0.5, is (o + 0.5) * in / out - 0.5 (AMD's FsrEasuCon), worked out exactly with whole
    numbers as in the look: texel 'f' and the fraction."""
    img = img.astype(f32)
    h, w, _ = img.shape
    ox, oy = np.meshgrid(np.arange(out_w, dtype=np.int64), np.arange(out_h, dtype=np.int64))
    numx = (2 * ox + 1) * w - out_w + 2 * out_w
    numy = (2 * oy + 1) * h - out_h + 2 * out_h
    sx = numx // (2 * out_w) - 1
    sy = numy // (2 * out_h) - 1
    px = (numx - (sx + 1) * (2 * out_w)).astype(f32) / f32(2 * out_w)
    py = (numy - (sy + 1) * (2 * out_h)).astype(f32) / f32(2 * out_h)
    T = {}
    for name, dx, dy in (('b', 0, -1), ('c', 1, -1), ('e', -1, 0), ('f', 0, 0), ('g', 1, 0),
                         ('h', 2, 0), ('i', -1, 1), ('j', 0, 1), ('k', 1, 1), ('l', 2, 1),
                         ('n', 0, 2), ('o', 1, 2)):
        T[name] = fetch(img, sx + dx, sy + dy)
    L = {k: luma(v) for k, v in T.items()}
    z = np.zeros_like(px)
    dirx, diry, ln = z, z, z
    dirx, diry, ln = easu_set(dirx, diry, ln, (1 - px) * (1 - py), L['b'], L['e'], L['f'], L['g'], L['j'])
    dirx, diry, ln = easu_set(dirx, diry, ln, px * (1 - py), L['c'], L['f'], L['g'], L['h'], L['k'])
    dirx, diry, ln = easu_set(dirx, diry, ln, (1 - px) * py, L['f'], L['i'], L['j'], L['k'], L['n'])
    dirx, diry, ln = easu_set(dirx, diry, ln, px * py, L['g'], L['j'], L['k'], L['l'], L['o'])
    dirR = dirx * dirx + diry * diry
    zro = dirR < f32(1.0 / 32768.0)
    with np.errstate(divide='ignore'):
        dirR = np.where(zro, f32(1.0), (f32(1.0) / np.sqrt(dirR)).astype(f32))
    dirx = np.where(zro, f32(1.0), dirx)
    dirx = dirx * dirR
    diry = diry * dirR
    ln = ln * f32(0.5)
    ln = ln * ln
    stretch = (dirx * dirx + diry * diry) / np.maximum(np.abs(dirx), np.abs(diry))
    lenx = f32(1.0) + (stretch - f32(1.0)) * ln
    leny = f32(1.0) - f32(0.5) * ln
    lob = f32(0.5) + f32((1.0 / 4.0 - 0.04) - 0.5) * ln
    clp = f32(1.0) / lob
    min4 = np.minimum(np.minimum(T['f'], T['g']), np.minimum(T['j'], T['k']))
    max4 = np.maximum(np.maximum(T['f'], T['g']), np.maximum(T['j'], T['k']))
    aC = np.zeros_like(T['f'])
    aW = np.zeros_like(px)
    for name, dx, dy in (('b', 0, -1), ('c', 1, -1), ('i', -1, 1), ('j', 0, 1), ('f', 0, 0),
                         ('e', -1, 0), ('k', 1, 1), ('l', 2, 1), ('h', 2, 0), ('g', 1, 0),
                         ('o', 1, 2), ('n', 0, 2)):
        aC, aW = easu_tap(aC, aW, f32(dx) - px, f32(dy) - py, dirx, diry, lenx, leny, lob, clp, T[name])
    return np.minimum(max4, np.maximum(min4, aC / aW[..., None])).astype(f32)


def easu64(img, out_w, out_h):
    """easu() in float64. Where it and easu() differ, the result hangs on rounding: EASU decides
    the edge direction by thresholds and divides by a sum of weights that can be near 0."""
    global f32
    keep = f32
    f32 = np.float64
    try:
        return easu(img.astype(np.float64), out_w, out_h)
    finally:
        f32 = keep


def rcas(img, sharpness=0.2):
    img = img.astype(f32)
    h, w, _ = img.shape
    con = f32(2.0 ** -sharpness)
    xs, ys = np.meshgrid(np.arange(w), np.arange(h))
    b = fetch(img, xs, ys - 1)
    d = fetch(img, xs - 1, ys)
    e = img
    f = fetch(img, xs + 1, ys)
    hh = fetch(img, xs, ys + 1)
    mn4 = np.minimum(np.minimum(b, d), np.minimum(f, hh))
    mx4 = np.maximum(np.maximum(b, d), np.maximum(f, hh))
    NONE = f32(-1e30)
    dMin = f32(4.0) * mx4
    dMax = f32(4.0) * mn4 - f32(4.0)
    noMin = dMin <= 0
    noMax = dMax == 0
    hitMin = np.minimum(mn4, e) / np.where(noMin, f32(1.0), dMin)
    hitMax = (f32(1.0) - np.maximum(mx4, e)) / np.where(noMax, f32(-1.0), dMax)
    lobeRGB = np.maximum(np.where(noMin, NONE, -hitMin), np.where(noMax, NONE, hitMax))
    lobe = lobeRGB.max(axis=2)
    lim = f32(0.25 - 1.0 / 16.0)
    lobe = np.where(lobe <= NONE, f32(0.0), np.maximum(-lim, np.minimum(lobe, f32(0.0))) * con)
    lobe = lobe[..., None].astype(f32)
    return ((lobe * b + lobe * d + lobe * hh + lobe * f + e) / (f32(4.0) * lobe + f32(1.0))).astype(f32)


def to8(x):
    return np.clip(np.floor(x * 255.0 + 0.5), 0, 255).astype(np.uint8)


def fsr(img8, out_w, out_h, sharpness=0.2):
    """8-bit in, 8-bit out; the upscaled picture is stored as 8-bit between the passes (as in
    RetroArch's RGBA8 framebuffers)."""
    up = to8(easu(img8.astype(f32) / 255.0, out_w, out_h))
    return to8(rcas(up.astype(f32) / 255.0, sharpness))
