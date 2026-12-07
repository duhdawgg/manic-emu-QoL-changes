"""FSR look tests: runs fsr_gl in every mode on test pictures and compares with ref.py (numpy).

usage: check.py <work dir> <System.core/Libretro/shaders/default> <dir with AMD's ffx_a.h, ffx_fsr1.h>
"""
import os
import re
import subprocess
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import ref  # noqa: E402

W, SHADERS, FFX = sys.argv[1], sys.argv[2], sys.argv[3]
FSR_GL = os.path.join(W, 'fsr_gl')
GLSL = os.path.join(SHADERS, 'glsl/upscale/shaders')
SLANG = os.path.join(SHADERS, 'slang/upscale/shaders')
failures = []


def fail(msg):
    failures.append(msg)
    print('  FAIL: ' + msg)


def write_ppm(path, img):
    h, w, _ = img.shape
    with open(path, 'wb') as f:
        f.write(b'P6\n%d %d\n255\n' % (w, h))
        f.write(np.ascontiguousarray(img, dtype=np.uint8).tobytes())


def read_ppm(path):
    with open(path, 'rb') as f:
        data = f.read()
    m = re.match(rb'P6\s+(\d+)\s+(\d+)\s+255\s', data)
    w, h = int(m.group(1)), int(m.group(2))
    return np.frombuffer(data[m.end():], np.uint8).reshape(h, w, 3)


def picture(w, h, seed):
    """A test picture: anti-aliased shapes on a gradient, pixel art, 1-pixel lines and dots,
    noise, and flat black/white/saturated areas (RCAS's divide-by-zero cases)."""
    rng = np.random.default_rng(seed)
    ys, xs = np.mgrid[0:h, 0:w].astype(np.float64)
    img = np.zeros((h, w, 3))
    hw, hh = w // 2, h // 2
    # Top left: gradient with anti-aliased discs and lines at many angles (8x8 supersampled).
    ss = 8
    sy, sx = np.mgrid[0:hh * ss, 0:hw * ss].astype(np.float64)
    sy = (sy + 0.5) / ss
    sx = (sx + 0.5) / ss
    q = np.stack([0.2 + 0.6 * sx / hw, 0.3 + 0.4 * sy / hh, 0.5 + 0 * sx], -1)
    for _ in range(6):
        cx, cy, r = rng.uniform(0, hw), rng.uniform(0, hh), rng.uniform(4, hh / 3)
        col = rng.uniform(0, 1, 3)
        q[(sx - cx) ** 2 + (sy - cy) ** 2 < r * r] = col
    for k in range(10):
        a = np.pi * k / 10 + 0.1
        cx, cy = rng.uniform(0, hw), rng.uniform(0, hh)
        d = np.abs((sx - cx) * np.sin(a) - (sy - cy) * np.cos(a))
        q[d < rng.uniform(0.4, 1.5)] = rng.uniform(0, 1, 3)
    img[:hh, :hw] = q.reshape(hh, ss, hw, ss, 3).mean(axis=(1, 3))
    # Top right: pixel art, 8x8 tiles from a 5-color palette with outlines.
    pal = np.array([[0.06, 0.06, 0.1], [0.9, 0.85, 0.7], [0.8, 0.2, 0.2], [0.2, 0.5, 0.9], [0.3, 0.8, 0.3]])
    tiles = rng.integers(0, 5, ((hh + 7) // 8, (w - hw + 7) // 8))
    art = pal[np.kron(tiles, np.ones((8, 8), int))[:hh, :w - hw]]
    edge = (np.arange(w - hw) % 8 == 0)[None, :] | (np.arange(hh) % 8 == 0)[:, None]
    art[edge] = pal[0]
    img[:hh, hw:] = art
    # Bottom left: 1-pixel lines and dots, black on white and white on black, a checkerboard.
    bl = np.ones((h - hh, hw, 3))
    bl[:, : hw // 2] = 0.0
    yy, xx = np.mgrid[0:h - hh, 0:hw]
    bl[(yy % 5 == 0) & (xx < hw // 2)] = 1.0
    bl[(xx % 7 == 3) & (xx >= hw // 2)] = 0.0
    bl[(yy + xx) % 11 == 0] = [1.0, 0.0, 1.0]
    cb = (yy // 1 + xx // 1) % 2 == 0
    region = (yy > (h - hh) * 2 // 3) & (xx > hw // 3) & (xx < 2 * hw // 3)
    bl[region & cb] = 1.0
    bl[region & ~cb] = 0.0
    img[hh:, :hw] = bl
    # Bottom right: noise, then flat pure black, pure white, saturated red/green/blue blocks.
    br = rng.uniform(0, 1, (h - hh, w - hw, 3))
    bh, bw = h - hh, w - hw
    br[: bh // 2, : bw // 3] = 0.0
    br[: bh // 2, bw // 3: 2 * bw // 3] = 1.0
    br[bh // 2:, : bw // 3] = [1.0, 0.0, 0.0]
    br[bh // 2:, bw // 3: 2 * bw // 3] = [0.0, 1.0, 0.0]
    br[bh // 2: 3 * bh // 4, 2 * bw // 3:] = [0.0, 0.0, 1.0]
    img[hh:, hw:] = br
    return np.clip(np.floor(img * 255 + 0.5), 0, 255).astype(np.uint8)


def stats(a, b):
    d = np.abs(a.astype(int) - b.astype(int))
    mse = np.mean((a.astype(float) - b.astype(float)) ** 2)
    psnr = float('inf') if mse == 0 else 10 * np.log10(255 ** 2 / mse)
    return d.max(), np.count_nonzero(d.max(axis=2) > 1), d.size // 3, psnr


def slang_stages(path):
    """Split a slang file into its two stages, as RetroArch's slang preprocessing does."""
    vert, frag, stage = [], [], None
    for line in open(path).read().splitlines():
        m = re.match(r'\s*#pragma\s+stage\s+(\w+)', line)
        if m:
            stage = m.group(1)
            continue
        if stage in (None, 'vertex'):
            vert.append(line)
        if stage in (None, 'fragment'):
            frag.append(line)
    return '\n'.join(vert) + '\n', '\n'.join(frag) + '\n'


def slang_to_gles(src):
    """A slang stage as GLSL ES 3.00 with plain uniforms (for fsr_gl's vk mode)."""
    src = src.replace('#version 450', '#version 300 es\nprecision highp float;\nprecision highp int;')
    m = re.search(r'layout\(push_constant\)\s*uniform\s+Push\s*\{([^}]*)\}\s*params\s*;', src)
    members = ''.join('uniform %s;\n' % s.strip() for s in m.group(1).split(';') if s.strip())
    src = src[:m.start()] + members + src[m.end():]
    src = re.sub(r'layout\([^)]*\)\s*uniform\s+UBO\s*\{[^}]*\}\s*global\s*;', 'uniform mat4 MVP;', src)
    src = src.replace('params.', '').replace('global.', '')
    return re.sub(r'layout\((location|set)[^)]*\)\s*', '', src)


def glslang(path, stage, extra=()):
    r = subprocess.run(['glslangValidator', '-S', stage] + list(extra) + [path], capture_output=True, text=True)
    return r.returncode == 0, r.stdout + r.stderr


# ---- 1. The shader text: same FSR functions in both kinds; every stage compiles ----
print('== shader text and compilers')
for name in ('fsr-easu', 'fsr-rcas'):
    g = open(os.path.join(GLSL, name + '.glsl')).read()
    s = open(os.path.join(SLANG, name + '.slang')).read()
    cut = lambda t: t[t.index('// ---- FSR 1'):t.index('// ---- end of FSR 1')]
    if cut(g) != cut(s):
        fail('%s: the FSR functions differ between the GLSL and slang files' % name)
    else:
        print('  %s: FSR functions identical in .glsl and .slang (%d lines)' % (name, cut(g).count('\n')))
    # GLSL as RetroArch hands it to OpenGL ES (glslang is stricter than Mesa about ES rules).
    rest = g[g.index('#version 130') + len('#version 130'):]
    for stage, define in (('vert', 'VERTEX'), ('frag', 'FRAGMENT')):
        p = os.path.join(W, '%s.es.%s' % (name, stage))
        open(p, 'w').write('#version 300 es\n#define %s\n#define PARAMETER_UNIFORM\n#define _HAS_ORIGINALASPECT_UNIFORMS\n'
                           '#define _HAS_FRAMETIME_UNIFORMS\n%s' % (define, rest))
        ok, out = glslang(p, stage)
        if not ok:
            fail('%s.glsl (%s) does not compile as GLSL ES 3.00:\n%s' % (name, stage, out))
    # slang as Vulkan GLSL (SPIR-V), and as GLSL ES 3.00 for the vk mode below.
    vert, frag = slang_stages(os.path.join(SLANG, name + '.slang'))
    for stage, text in (('vert', vert), ('frag', frag)):
        p = os.path.join(W, '%s.vk.%s' % (name, stage))
        open(p, 'w').write(text)
        ok, out = glslang(p, stage, ['-V', '-o', p + '.spv'])
        if not ok:
            fail('%s.slang (%s) does not compile for Vulkan:\n%s' % (name, stage, out))
        p = os.path.join(W, '%s.gles.%s' % (name, stage))
        open(p, 'w').write(slang_to_gles(text))
        ok, out = glslang(p, stage)
        if not ok:
            fail('%s.slang (%s) as GLSL ES failed:\n%s' % (name, stage, out))
print('  all stages compile (GLSL ES 3.00; slang to SPIR-V)' if not failures else '')

# ---- 2. The presets ----
print('== presets')
for kind, ext in (('slang', 'slang'), ('glsl', 'glsl')):
    path = os.path.join(SHADERS, kind, 'upscale', 'FSR.%sp' % ext)
    kv = dict(re.match(r'\s*(\S+)\s*=\s*"?([^"]*)"?\s*$', l).groups()
              for l in open(path).read().splitlines() if '=' in l)
    shader = os.path.join(SLANG if kind == 'slang' else GLSL, 'fsr-rcas.' + ext)
    pragma = re.search(r'#pragma parameter FSR_SHARPENING "[^"]*" (\S+) (\S+) (\S+) (\S+)', open(shader).read())
    problems = []
    if kv.get('shaders') != '2':
        problems.append('not 2 passes')
    if kv.get('shader0') != 'shaders/fsr-easu.' + ext or kv.get('shader1') != 'shaders/fsr-rcas.' + ext:
        problems.append('wrong pass files')
    if (kv.get('scale_type0'), kv.get('scale0')) != ('viewport', '1.0'):
        problems.append('the upscale pass must fill the viewport')
    if 'scale_type1' in kv or 'scale1' in kv:
        problems.append('the last pass has a scale (RetroArch would add a copy pass)')
    if not pragma or float(kv.get('FSR_SHARPENING', 'nan')) != float(pragma.group(1)):
        problems.append('FSR_SHARPENING default differs from the shader\'s #pragma parameter')
    for k in ('shader0', 'shader1'):
        if not os.path.isfile(os.path.join(os.path.dirname(path), kv.get(k, '?'))):
            problems.append(k + ' missing')
    if problems:
        fail('FSR.%sp: %s' % (ext, ', '.join(problems)))
    else:
        print('  FSR.%sp: 2 passes, upscale to the viewport, last pass unscaled, sharpening %s'
              % (ext, kv['FSR_SHARPENING']))

# ---- 3. Pictures, one pass at a time ----
# (input w, h) -> (output w, h), sharpness. Manic's FSR frame is the game's own size; the output
# is the screen area in device pixels.
CASES = [
    ((256, 192), (512, 384), 0.2, 'DS screen 2x'),
    ((256, 192), (614, 461), 0.2, 'DS screen 2.4x'),
    ((256, 192), (768, 576), 0.0, 'DS screen 3x (every 3rd pixel on a texel), sharpest'),
    ((400, 240), (1640, 984), 0.2, '3DS top screen 4.1x'),
    ((320, 240), (400, 300), 2.0, '3DS bottom screen 1.25x, softest'),
    ((256, 384), (1206, 1809), 0.2, 'DS both screens (portrait), 4.7x'),
    ((256, 192), (700, 400), 0.5, 'not the same scale across and down'),
    ((640, 480), (1206, 905), 0.2, 'DS 2.5x render (640x480) to 1206 px'),
    ((400, 240), (400, 240), 0.2, 'same size (no upscale, sharpening only)'),
]
LOOK = ('gl sw', 'gl hw', 'vk')

print('== pictures (differences in 8-bit levels from ref.py, numpy float32)')
print('   EASU: the upscaled picture against the reference upscale of the same input;')
print('   RCAS: the sharpened picture against the reference sharpening of that pass\'s own input.')
for i, ((w, h), (ow, oh), sharp, what) in enumerate(CASES):
    img = picture(w, h, 1000 + i)
    src = os.path.join(W, 'in%d.ppm' % i)
    write_ppm(src, img)
    # Reference upscales in float32 and float64, of the picture and of the picture upside down
    # (an OpenGL core's frame is stored bottom-up, so the look upscales it that way round, and
    # EASU's 12 taps aren't symmetric up and down).
    refs = {}
    for flip in (False, True):
        pic = img[::-1] if flip else img
        r32 = ref.to8(ref.easu(pic.astype(np.float32) / 255.0, ow, oh))
        r64 = ref.to8(ref.easu64(pic.astype(np.float64) / 255.0, ow, oh))
        if flip:
            r32, r64 = r32[::-1], r64[::-1]
        whole = ref.to8(ref.rcas(r32.astype(np.float32) / 255.0, sharp))
        refs[flip] = (r32, r64, whole)
    glsl_args = [os.path.join(GLSL, 'fsr-easu.glsl'), os.path.join(GLSL, 'fsr-rcas.glsl'), src, None,
                 str(ow), str(oh), str(sharp)]
    jobs = {
        'gl sw': ['gl'] + glsl_args + ['sw', 'ff00ff'],
        'gl sw, green pad': ['gl'] + glsl_args + ['sw', '00ff00'],
        'gl hw': ['gl'] + glsl_args + ['hw', 'ff00ff'],
        'vk': ['vk'] + [os.path.join(W, 'fsr-%s.gles.%s' % (p, s)) for p in ('easu', 'rcas') for s in ('vert', 'frag')]
              + [src, None, str(ow), str(oh), str(sharp)],
        'amd-exact': ['amd-exact', os.path.join(FFX, 'ffx_a.h'), os.path.join(FFX, 'ffx_fsr1.h'), src, None,
                      str(ow), str(oh), str(sharp)],
        'amd': ['amd', os.path.join(FFX, 'ffx_a.h'), os.path.join(FFX, 'ffx_fsr1.h'), src, None,
                str(ow), str(oh), str(sharp)],
    }
    print('%dx%d -> %dx%d, sharpness %.1f: %s' % (w, h, ow, oh, sharp, what))
    easu, final = {}, {}
    for name, args in jobs.items():
        tag = name.replace(' ', '_').replace(',', '')
        out = os.path.join(W, 'out%d_%s.ppm' % (i, tag))
        mid = os.path.join(W, 'easu%d_%s.ppm' % (i, tag))
        args[args.index(None)] = out
        env = dict(os.environ, FSR_DUMP_EASU=mid)
        r = subprocess.run([FSR_GL] + args, capture_output=True, text=True, env=env)
        if r.returncode != 0:
            raise SystemExit('fsr_gl %s failed:\n%s' % (args[0], r.stderr))
        easu[name], final[name] = read_ppm(mid), read_ppm(out)
        if name == 'gl sw, green pad':
            continue
        r32, r64, whole_ref = refs[name == 'gl hw']
        e = stats(easu[name], r32)
        # Outside the band the two reference upscales span, plus 1 level.
        got = easu[name].astype(int)
        lo = np.minimum(r32, r64).astype(int) - 1
        hi = np.maximum(r32, r64).astype(int) + 1
        band = ((got < lo) | (got > hi)).any(axis=2)
        own = ref.to8(ref.rcas(easu[name].astype(np.float32) / 255.0, sharp))
        rc = stats(final[name], own)
        whole = stats(final[name], whole_ref)
        print('  %-9s EASU max %3d, %4d px outside the rounding band | RCAS max %d | whole: PSNR %.1f dB'
              % (name, e[0], band.sum(), rc[0], whole[3]))
        # Limits. The look and AMD's code made exact: EASU within rounding (at most 1 pixel in
        # 2000 outside the band: spots where the GPU's own rounding tips the result), RCAS within
        # 1 level. AMD's own code (fast approximations): close, not equal.
        if name in LOOK or name == 'amd-exact':
            if band.sum() > e[2] // 2000:
                fail('case %d (%s): %s upscale differs from the reference' % (i, what, name))
            if rc[0] > 1:
                fail('case %d (%s): %s sharpening differs from the reference' % (i, what, name))
        elif e[3] < 38 or rc[3] < 38:
            fail('case %d (%s): AMD\'s own code is far from the reference (PSNR %.1f / %.1f)'
                 % (i, what, e[3], rc[3]))
    # The pad color (the unused part of RetroArch's textures) never reaches the picture.
    if not (np.array_equal(easu['gl sw'], easu['gl sw, green pad'])
            and np.array_equal(final['gl sw'], final['gl sw, green pad'])):
        fail('case %d: the pad color changed the picture' % i)
    # The GLSL and slang twins give the same picture (same positions, same math).
    if not (np.array_equal(easu['gl sw'], easu['vk']) and np.array_equal(final['gl sw'], final['vk'])):
        fail('case %d: the GLSL and slang versions give different pictures' % i)

print()
if failures:
    print('%d FAILED' % len(failures))
    sys.exit(1)
print('all FSR checks passed')
