#!/bin/bash
# Verifies melonDS DS's OpenGL renderer on Linux, headless:
#   - builds the core twice: OpenGL ES 3.0 (what iOS uses) and desktop OpenGL (reference)
#   - checks that the ES build only imports core OpenGL ES 3.0 functions
#   - builds the test ROMs (bare-metal DS programs, rom/main.c) and the test frontend (lrh.c)
#   - renders every scene with the software renderer and with both OpenGL builds at 1x/2x/4x
#   - fails if the ES and desktop builds differ by a single pixel, and prints how far the
#     OpenGL output is from the software renderer (expect ~1-3% visible differences:
#     triangle-split color interpolation, rounding, and the two-scanline shadow quirk)
#
# Needs: cmake, ninja, g++, python3 + Pillow, Mesa (EGL, llvmpipe), libegl-dev, libgles-dev,
#        gcc-arm-none-eabi, glslang-tools (optional, for the shader check).
#   apt-get install cmake ninja-build g++ python3-pil libegl-dev libgles-dev libgl-dev \
#                   mesa-utils-bin gcc-arm-none-eabi libnewlib-arm-none-eabi glslang-tools
#
# usage: CoreSource/tests/gl/run.sh [workdir]      (default /tmp/melonds-gltest)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="$(cd "$HERE/../.." && pwd)"           # CoreSource
W="${1:-/tmp/melonds-gltest}"
mkdir -p "$W/out" "$W/rom"

echo "== building the core (OpenGL ES 3 and desktop OpenGL)"
for profile in OpenGLES3 OpenGL; do
    b="$W/build-$profile"
    cmake -S "$SRC/melonds-ds" -B "$b" -G Ninja -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DENABLE_JIT=OFF \
        -DENABLE_OPENGL=ON -DOPENGL_PROFILE=$profile \
        -DFETCHCONTENT_SOURCE_DIR_MELONDS="$SRC/melonDS" > "$W/cmake-$profile.log"
    cmake --build "$b" -j"$(nproc)" > "$W/build-$profile.log"
done
GLES="$W/build-OpenGLES3/src/libretro/melondsds_libretro.so"
GL="$W/build-OpenGL/src/libretro/melondsds_libretro.so"

echo "== OpenGL functions imported by the ES build that aren't core OpenGL ES 3.0"
grep -oE "GL_APIENTRY gl[A-Za-z0-9]+" /usr/include/GLES3/gl3.h | awk '{print $2}' | sort -u > "$W/es30.txt"
nm -D --undefined-only "$GLES" | awk '{print $2}' | grep -E "^gl[A-Z]" | sort > "$W/imports.txt"
extra="$(comm -23 "$W/imports.txt" "$W/es30.txt")"
if [ -n "$extra" ]; then echo "FAIL: $extra"; exit 1; fi
echo "   none ($(wc -l < "$W/imports.txt") imports, all ES 3.0)"

echo "== test ROMs"
cd "$HERE/rom"
arm-none-eabi-as -mcpu=arm946e-s arm7.s -o "$W/rom/arm7.o"
arm-none-eabi-ld -Ttext=0x037F8000 "$W/rom/arm7.o" -o "$W/rom/arm7.elf" 2>/dev/null
arm-none-eabi-objcopy -O binary "$W/rom/arm7.elf" "$W/rom/arm7.bin"
arm-none-eabi-gcc -mcpu=arm946e-s -c crt0.s -o "$W/rom/crt0.o"
LIBGCC="$(arm-none-eabi-gcc -mcpu=arm946e-s -print-libgcc-file-name)"
for t in 1 2 3 4 5 6; do
    arm-none-eabi-gcc -mcpu=arm946e-s -marm -O2 -ffreestanding -nostdlib -fno-builtin -DTEST=$t \
        -c main.c -o "$W/rom/main$t.o"
    arm-none-eabi-ld -T ds.ld "$W/rom/crt0.o" "$W/rom/main$t.o" -o "$W/rom/arm9_$t.elf" "$LIBGCC"
    arm-none-eabi-objcopy -O binary "$W/rom/arm9_$t.elf" "$W/rom/arm9_$t.bin"
    python3 mkrom.py "$W/rom/arm9_$t.bin" "$W/rom/arm7.bin" "$W/rom/test$t.nds" "GLTEST$t"
done

echo "== test frontend"
cp "$W/build-OpenGLES3/_deps/libretro-common-src/include/libretro.h" "$W/"
gcc -O2 -I"$W" "$HERE/lrh.c" -o "$W/lrh" -ldl -lEGL -lGLESv2

echo "== scenes"
# 1 opaque/translucent/toon/fog/edge marking/all texture formats/lines/wireframe
# 2 shadow volumes, translucency against a transparent rear plane, alpha-31 translucent textures
# 3 perspective, W-buffer, fog on the rear plane
# 4 display capture of the 3D layer (readback path) + master brightness
# 5 3D layer scrolled (BG0HOFS) and blended over a 2D layer, brightness down
# 6 textures and palettes changing every frame (partial texture uploads)
cd "$W/out"
COMMON="melonds_boot_mode=direct melonds_sysfile_mode=builtin melonds_console_mode=ds \
melonds_screen_layout1=top-bottom melonds_number_of_screen_layouts=1 melonds_show_cursor=disabled \
melonds_opengl_filtering=nearest melonds_threaded_renderer=disabled"
fail=0
for t in 1 2 3 4 5 6; do
    "$W/lrh" "$GLES" "$W/rom/test$t.nds" gles 40 "s${t}_soft" 39 melonds_render_mode=software $COMMON 2>/dev/null
    for scale in 1 2 4; do
        for kind in gles gl; do
            core="$GLES"; [ $kind = gl ] && core="$GL"
            LRH_GLDEBUG=1 "$W/lrh" "$core" "$W/rom/test$t.nds" $kind 40 "s${t}_${kind}$scale" 39 \
                melonds_render_mode=opengl melonds_opengl_resolution=$scale $COMMON 2> "s${t}_${kind}$scale.log"
            if grep -q "^\[gl\]" "s${t}_${kind}$scale.log"; then echo "FAIL: GL errors, scene $t $kind ${scale}x"; grep "^\[gl\]" "s${t}_${kind}$scale.log" | head -3; fail=1; fi
        done
        python3 "$HERE/cmp.py" "s${t}_gl${scale}_f0039.ppm" "s${t}_gles${scale}_f0039.ppm" --identical > /dev/null \
            || { echo "FAIL: scene $t ${scale}x: ES and desktop OpenGL differ"; fail=1; }
    done
    python3 "$HERE/cmp.py" "s${t}_soft_f0039.ppm" "s${t}_gles1_f0039.ppm" --out "s${t}_vs_software.png" | sed "s/^/   scene $t, 1x vs software: /"
done

[ $fail = 0 ] && echo "== OK: ES == desktop OpenGL at 1x/2x/4x for every scene, no GL errors"
exit $fail
