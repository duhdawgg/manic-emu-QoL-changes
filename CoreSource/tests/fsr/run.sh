#!/bin/bash
# Checks Manic's FSR look (System.core/Libretro/shaders/default/{slang,glsl}/upscale) on Linux,
# headless:
#   - every stage compiles: the GLSL twin as GLSL ES 3.00 the way RetroArch's OpenGL driver
#     hands it over, the slang twin for Vulkan (SPIR-V); the FSR functions are the same text in
#     both; the presets have 2 passes, the upscale fills the viewport, the last pass is unscaled
#   - runs the look on test pictures (fsr_gl.c, Mesa EGL): the GLSL twin as RetroArch's OpenGL
#     driver does (power-of-two textures, frames from software cores and from OpenGL cores, the
#     last pass at a viewport offset) and the slang twin as its Vulkan driver feeds it
#   - compares each pass with a numpy reference (ref.py), and AMD's own FSR 1 code with it
#   - fails if the textures' spare texels ever reach the picture, or if the two twins differ
#
# Needs: gcc, python3 + numpy, Mesa (EGL, llvmpipe), libegl-dev, libgles-dev, glslang-tools, curl.
#   apt-get install gcc python3-numpy libegl-dev libgles-dev libgl-dev mesa-utils-bin glslang-tools curl
#
# usage: CoreSource/tests/fsr/run.sh [workdir]      (default /tmp/fsr-test)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
W="${1:-/tmp/fsr-test}"
mkdir -p "$W/ffx"

# AMD's FidelityFX FSR 1 headers (MIT; the same files as in RetroArch's shader pack).
fetch() {
    local f="$1" sum="$2"
    if ! echo "$sum  $W/ffx/$f" | sha256sum -c --quiet 2>/dev/null; then
        curl -fsSL -o "$W/ffx/$f" "https://raw.githubusercontent.com/GPUOpen-Effects/FidelityFX-FSR/master/ffx-fsr/$f"
        echo "$sum  $W/ffx/$f" | sha256sum -c --quiet
    fi
}
fetch ffx_a.h f60e2722fcd13989523b9164d776ab382b3692791767f3bf8bb19967f763f3fb
fetch ffx_fsr1.h 93c3922362ea7fc99cbcc698ca30c98de4f8c246d1fbb0b09e015ddef38ce3a5

gcc -O2 -Wall -Wextra "$HERE/fsr_gl.c" -o "$W/fsr_gl" -lEGL -lGLESv2 -lm
python3 "$HERE/check.py" "$W" "$ROOT/System.core/Libretro/shaders/default" "$W/ffx"
