# FSR 1 look: unfinished, on hold

The owner put this on hold on Dec 7 2026: don't continue unless they bring it up again. It has
never been built and is not wired into the app. This branch (`claude/fsr-on-hold`) starts from
main at 7a5e4cad (build-55).

Don't ship these files as they are. Built-in looks are found by scanning
`System.core/Libretro/shaders/default/slang`, so the look would show up as "FSR" in the look list
without the app changes below, and the game screen would get a frame of the wrong size.

## What's here
- The look: `System.core/Libretro/shaders/default/slang/upscale/FSR.slangp` and its GLSL twin
  `glsl/upscale/FSR.glslp` (DS 2x-4x runs RetroArch's OpenGL driver, which only runs GLSL).
  - Two passes: EASU upscales to the viewport, then RCAS sharpens and draws straight into the
    viewport. A scale on the last pass would make RetroArch add a copy pass (gl2 and Vulkan).
  - The math is AMD's (`ffx_fsr1.h`, 32-bit path), with exact division in place of AMD's fast
    approximations. The FSR functions are the same text in both kinds.
  - Reads whole texels, clamped to the picture. RetroArch's OpenGL driver keeps pictures in
    power-of-two textures, so the texture's edge isn't the picture's.
  - EASU works out each pixel's position with whole numbers. Its 12-tap pattern changes where a
    pixel centre lands exactly on a texel (every 3rd pixel at 3x). Rounding the interpolated
    texture coordinate put some of those pixels on the other side, which showed at edges.
  - Sharpening parameter `FSR_SHARPENING` (0 = sharpest, default 0.2).
- `gen/`: writes both kinds of the look from `core_easu.glsl` / `core_rcas.glsl`, so the twins
  stay identical (`python3 gen/gen.py System.core/Libretro/shaders/default`).
- `ref.py`: numpy float32 reference of the same math.
- `fsr_gl.c`: Linux test harness (Mesa EGL, surfaceless). It has four modes:
  - `gl`: RetroArch's OpenGL path. GLSL ES 3.00 with RetroArch's defines, power-of-two textures
    with a pad color, frames from software or OpenGL cores, last pass at a viewport offset.
  - `vk`: the slang twins, turned into GLSL ES.
  - `amd`: AMD's original FSR 1 code on desktop OpenGL 4.5.
  - `amd-exact`: the same AMD code with its fast approximations swapped for exact math.

  `FSR_DUMP_EASU=<file.ppm>` also writes the picture before sharpening.
- `check.py`: compiles every stage with glslangValidator (GLSL ES 3.00; slang to SPIR-V). Then it
  runs 8 size cases in 6 modes and compares the results with `ref.py`.

## Running the tests (no run.sh yet)
Needs Mesa (EGL, llvmpipe), libegl-dev, libgles-dev, glslang-tools, gcc, python3 and numpy.
AMD's headers are MIT and identical to the copies in RetroArch's shader pack:

    curl -O https://raw.githubusercontent.com/GPUOpen-Effects/FidelityFX-FSR/master/ffx-fsr/ffx_a.h
    curl -O https://raw.githubusercontent.com/GPUOpen-Effects/FidelityFX-FSR/master/ffx-fsr/ffx_fsr1.h
    # sha256 ffx_a.h    f60e2722fcd13989523b9164d776ab382b3692791767f3bf8bb19967f763f3fb
    # sha256 ffx_fsr1.h 93c3922362ea7fc99cbcc698ca30c98de4f8c246d1fbb0b09e015ddef38ce3a5
    gcc -O2 -Wall fsr_gl.c -o $W/fsr_gl -lEGL -lGLESv2 -lm
    python3 check.py $W <repo>/System.core/Libretro/shaders/default <dir with the two headers>

## Last results
The saved shader files compile: GLSL ES 3.00 for the GLSL twin, SPIR-V for the slang twin
(glslangValidator, checked when this branch was saved).

The numbers below are from one run of `check.py` before the whole-number positions went in.
Nothing has been run since:
- The pad color never reached the picture.
- At scales that aren't whole numbers (1.25x to 4.7x), the look matched the reference at a PSNR
  of about 59-63 dB. Frames from software cores and from OpenGL cores did equally well.
  - Most of the difference is RCAS amplifying the ±1 rounding of the 8-bit picture between the
    passes, by up to 4x at full sharpness.
  - EASU alone, at 2.4x, was off by more than 1 level in 70 of 283,054 pixels. AMD's own code
    made exact was off in 50, in the same parts of the test picture.
- At exactly 3x, the look was off by up to 109 levels, or 136 for OpenGL-core frames. That is
  the rounding problem the whole-number positions fix.
- AMD's original code (fast approximations) matched the reference at a PSNR of 41-43 dB.
- `check.py`'s pass limits are too strict as written. They compare the whole chain to ±1, so they
  fail on the amplified rounding.

## To do if it's picked up again
1. Tests:
   - Compare stage by stage: EASU against the reference, then RCAS run in numpy on the GPU's own
     EASU picture.
   - Re-run, add a `run.sh`, then list the test in CLAUDE.md.
2. App, `PlayViewController.updateDualScreenViews`: when the look is FSR, size the frame to the
   game's render size.
   - Pixels per point = render width / the screen's width in points, at most the screen's scale.
     DS render width: 256 × the resolution. 3DS: 400 × `citra_resolution_factor`.
   - 3DS: keep the frame at least 400x480 (Azahar's smallest custom layout) and leave out the
     1.75 landscape fix.
   - Lay out again when the resolution changes.
3. `Shader.glslEquivalent`:
   - Map `default/slang/upscale/FSR.slangp` to `default/glsl/upscale/FSR.glslp`.
   - Optionally map `retroarch/slang/edge-smoothing/X` to `retroarch/glsl/X` (the downloaded GLSL
     pack keeps those folders at its top level).
4. Its own build. Check the frame rate with the FPS counter.
