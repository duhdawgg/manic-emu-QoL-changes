# FSR 1 look

AMD FidelityFX Super Resolution 1 as a Manic look: EASU upscales the game picture to the screen,
then RCAS sharpens it. It shows up as "FSR" in the look list, with the built-in looks.

Status (Dec 7 2026): done on branch `claude/fsr-on-hold` (from main at 7a5e4cad, build-55); the
owner picked FSR up again after putting it on hold. Not built yet: it gets its own build after
the FPS counter build. No Swift compiler here, so the app code was checked by reading and with a
Swift parser (tree-sitter), not compiled.

## The look
- `System.core/Libretro/shaders/default/slang/upscale/FSR.slangp` and its GLSL twin
  `glsl/upscale/FSR.glslp`. DS at 2x-4x runs RetroArch's OpenGL driver, which only runs GLSL.
  - Two passes: EASU upscales to the viewport, then RCAS sharpens and draws straight into the
    viewport. A scale on the last pass would make RetroArch add a copy pass (gl2 and Vulkan).
  - The math is AMD's (`ffx_fsr1.h`, 32-bit path), with exact division in place of AMD's fast
    approximations. The FSR functions are the same text in both kinds.
  - Reads whole texels, clamped to the picture. RetroArch's OpenGL driver keeps pictures in
    power-of-two textures, so the texture's edge isn't the picture's.
  - EASU works out each pixel's position with whole numbers. Its 12-tap pattern changes where a
    pixel centre lands exactly on a texel (every 3rd pixel at 3x). Rounding the interpolated
    texture coordinate put some of those pixels on the other side, which showed at edges.
  - Sharpening parameter `FSR_SHARPENING` (0 = sharpest, default 0.2), adjustable like any
    look's parameters.

## The app side
- `PlayViewController.updateDualScreenViews`: with an FSR look, the core draws the DS/3DS
  screens at the game's own render size, so FSR does the whole upscale (other looks get 1.25
  pixels per point; without a look the screens get the device's pixels). `upscalerLayoutScale`:
  - The biggest screen on show gets exactly the render size: DS 192 rows × Resolution, 3DS 240
    rows × Resolution (both screens of each console have the same height, so swapping screens
    doesn't matter).
  - A smaller second screen never goes below the console's own resolution (DS portrait default
    skin at 1x: the bottom screen is 1:1 and the top one is drawn 1.22x before FSR). The DS
    software renderer scales by dropping or repeating pixels, so less would lose rows.
  - Never more than the device's pixels.
  - 3DS: Azahar draws a custom layout into a frame of at least 400x480 and would put a smaller
    one out of shape, so only the short side grows (3DS landscape at 1x: rows are drawn 2x
    before FSR; at 2x it's exact). The frame fills the game view whatever its proportions, which
    is also why the "fix 3DS Scale" landscape hack (left out for FSR) works.
  - Laid out again when the Resolution changes (3DS, and DS within the OpenGL renderer).
  - Default skins on an iPhone 17 Pro (worked out, not seen): DS landscape is 1:1 at 1x-3x, DS
    portrait 1:1 for the top screen at 2x-4x, 3DS portrait within 3% of 1:1 at 1x-2x. At 3DS
    3x-4x and DS 4x landscape the render is already about the device's pixels, so FSR mostly
    just sharpens.
  - Not done: AirPlay keeps the other looks' 1.25 pixels per point.
- `Shader.isUpscaler`: the built-in FSR look (either kind), RetroArch's FSR presets (slang
  `edge-smoothing/fsr/`, GLSL `fsr/`), and saved tweaks of them (followed through `#reference`).
- `Shader.glslEquivalent`: maps the built-in FSR look to its GLSL twin, and the downloaded slang
  pack's `edge-smoothing/X` looks to the GLSL pack's `X` (that pack keeps those folders at its top
  level), so they work at DS 2x-4x too where a GLSL version exists.
- GB/GBC/GBA: the look works as is (one screen, and RetroArch already hands it the game's own
  picture), but pixel art isn't what FSR is made for.

## Tests (Linux)
`CoreSource/tests/fsr/run.sh [workdir]` (default `/tmp/fsr-test`). Needs Mesa (EGL, llvmpipe),
libegl-dev, libgles-dev, glslang-tools, gcc, python3 + numpy, curl. It fetches AMD's FSR 1
headers (MIT, SHA-256 checked), builds the harness and runs `check.py`:
- Compiles every stage with glslangValidator: the GLSL twin as GLSL ES 3.00 the way RetroArch's
  OpenGL driver hands it over, the slang twin to SPIR-V. Checks the FSR functions are the same
  text in both, and the presets.
- Runs the look on test pictures in 9 size cases (DS and 3DS screens at 1.25x-4.7x, uneven
  scales, same size) in 6 modes with `fsr_gl.c` (Mesa EGL, surfaceless):
  - `gl sw` / `gl hw`: RetroArch's OpenGL path (power-of-two textures with a pad color, frames
    from software cores and from OpenGL cores, last pass at a viewport offset).
  - `vk`: the slang twin, turned into GLSL ES.
  - `amd`: AMD's original FSR 1 code (desktop OpenGL 4.5); `amd-exact`: the same with its fast
    approximations swapped for exact math.
- Compares each pass with `ref.py` (numpy float32): EASU with the reference upscale of the same
  input, RCAS with the reference sharpening of that pass's own input. EASU is very sensitive to
  rounding by design (the float32 and float64 references differ at hundreds of pixels), so it must
  stay within those two references ±1 level in all but 1 pixel in 2000.
- Fails if the textures' spare texels ever reach the picture, or if the two twins differ.

`gen/gen.py` writes both kinds of the look from `gen/core_easu.glsl` and `gen/core_rcas.glsl`
(`python3 gen/gen.py System.core/Libretro/shaders/default`), so the twins stay identical.
`FSR_DUMP_EASU=<file.ppm>` makes `fsr_gl` also write the picture before sharpening.

## Last results (Dec 7 2026): all checks pass
- Every stage compiles; the twins' FSR functions are identical (EASU 128 lines, RCAS 36).
- The look, all 9 cases, OpenGL (software and OpenGL-core frames) and slang alike: EASU outside
  the rounding band at 0-249 pixels (about 0.02% of a picture at most), RCAS within 1 level,
  the whole chain at a PSNR of 57-64 dB against the reference. The pad color never reached the
  picture, and the slang twin's pictures matched the GLSL twin's exactly.
- AMD's code made exact: 0-206 pixels outside the band.
- AMD's original code (fast approximations) is further from the exact math than this look: PSNR
  38.6-43 dB.
