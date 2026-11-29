#!/bin/bash
# Verifies melonDS DS's OpenGL renderer on Linux, headless:
#   - builds the core twice: OpenGL ES 3.0 (what iOS uses) and desktop OpenGL (reference)
#   - checks that the ES build only imports core OpenGL ES 3.0 functions
#   - builds the test ROMs (bare-metal DS programs, rom/main.c) and the test frontend (lrh.c)
#   - renders every scene with the software renderer and with both OpenGL builds at 1x/2x/4x,
#     using the custom screen layout that Manic uses
#   - fails if the ES and desktop builds differ by a single pixel, and prints how far the
#     OpenGL output is from the software renderer (expect ~1-3% visible differences:
#     triangle-split color interpolation, rounding, and the two-scanline shadow quirk)
#   - renders phone-like layouts (portrait, landscape, single screen, swapped, letterboxed)
#     and changes the layout while running (like rotating the phone): no stale pixels allowed
#   - the test frontend sizes its framebuffer like RetroArch (power-of-two square from the
#     core's maximum output) and fails if that would be over 4096x4096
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
# Apple clang (and GCC 14+) reject these in C code by default; GCC 13 only warns. Make them
# errors here too, so code that only breaks the iOS build fails on Linux as well.
STRICT_C="-Werror=implicit-function-declaration -Werror=implicit-int -Werror=int-conversion -Werror=incompatible-pointer-types"
for profile in OpenGLES3 OpenGL; do
    b="$W/build-$profile"
    cmake -S "$SRC/melonds-ds" -B "$b" -G Ninja -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DENABLE_JIT=OFF \
        -DENABLE_OPENGL=ON -DOPENGL_PROFILE=$profile "-DCMAKE_C_FLAGS=$STRICT_C" \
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
# Manic always uses melonDS DS's custom layout: each screen's rect in output pixels.
COMMON="melonds_boot_mode=direct melonds_sysfile_mode=builtin melonds_console_mode=ds \
melonds_screen_layout1=custom melonds_number_of_screen_layouts=1 melonds_show_cursor=disabled \
melonds_opengl_filtering=nearest melonds_threaded_renderer=disabled"
NATIVE="melonds_custom_layout_config=0,0,256,192,0,192,256,192,256,384"   # 1:1, top above bottom
fail=0

# run <log> <lrh args...>: runs the test frontend; a crash, a framebuffer over the limit or
# any OpenGL error fails the test.
run() {
    local log="$1"; shift
    if ! LRH_GLDEBUG=1 "$W/lrh" "$@" 2> "$log"; then echo "FAIL: $log"; grep "FAIL" "$log" | head -3; fail=1; fi
    if grep -q "^\[gl\]" "$log"; then echo "FAIL: GL errors in $log"; grep "^\[gl\]" "$log" | head -3; fail=1; fi
}
same() { python3 "$HERE/cmp.py" "$1" "$2" --identical > /dev/null || { echo "FAIL: $3"; fail=1; }; }

for t in 1 2 3 4 5 6; do
    run "s${t}_soft.log" "$GLES" "$W/rom/test$t.nds" gles 40 "s${t}_soft" 39 melonds_render_mode=software $COMMON "$NATIVE"
    for scale in 1 2 4; do
        for kind in gles gl; do
            core="$GLES"; [ $kind = gl ] && core="$GL"
            run "s${t}_${kind}$scale.log" "$core" "$W/rom/test$t.nds" $kind 40 "s${t}_${kind}$scale" 39 \
                melonds_render_mode=opengl melonds_opengl_resolution=$scale $COMMON "$NATIVE"
        done
        same "s${t}_gl${scale}_f0039.ppm" "s${t}_gles${scale}_f0039.ppm" "scene $t ${scale}x: ES and desktop OpenGL differ"
    done
    python3 "$HERE/cmp.py" "s${t}_soft_f0039.ppm" "s${t}_gles1_f0039.ppm" --out "s${t}_vs_software.png" | sed "s/^/   scene $t, 1x vs software: /"
done

echo "== phone-like layouts (output in device pixels), 1x and 4x"
LAYOUTS="portrait:0,0,1206,904,0,904,1206,904,1206,1808
landscape:0,0,1311,983,1311,0,1311,983,2622,983
single:0,0,1206,904,0,0,0,0,1206,904
swapped:0,904,1206,904,0,0,1206,904,1206,1808
letterbox:100,50,800,600,100,700,800,600,1000,1400"
for entry in $LAYOUTS; do
    name="${entry%%:*}"; L="melonds_custom_layout_config=${entry#*:}"
    run "l_${name}_soft.log" "$GLES" "$W/rom/test1.nds" gles 40 "l_${name}_soft" 39 melonds_render_mode=software $COMMON "$L"
    for scale in 1 4; do
        for kind in gles gl; do
            core="$GLES"; [ $kind = gl ] && core="$GL"
            run "l_${name}_${kind}$scale.log" "$core" "$W/rom/test1.nds" $kind 40 "l_${name}_${kind}$scale" 39 \
                melonds_render_mode=opengl melonds_opengl_resolution=$scale $COMMON "$L"
        done
        same "l_${name}_gl${scale}_f0039.ppm" "l_${name}_gles${scale}_f0039.ppm" "layout $name ${scale}x: ES and desktop OpenGL differ"
    done
    python3 "$HERE/cmp.py" "l_${name}_soft_f0039.ppm" "l_${name}_gles4_f0039.ppm" | sed "s/^/   $name, 4x vs software: /"
done
grep -h "frontend FBO" l_portrait_gles1.log | sed "s/^/   /"

echo "== layout changes while running (portrait -> landscape -> letterbox)"
for scale in 1 4; do
    LRH_SET_AT="20:melonds_custom_layout_config=0,0,1311,983,1311,0,1311,983,2622,983;30:melonds_custom_layout_config=100,50,800,600,100,700,800,600,1000,1400" \
        run "l_rotate$scale.log" "$GLES" "$W/rom/test1.nds" gles 40 "l_rotate$scale" 25,39 \
        melonds_render_mode=opengl melonds_opengl_resolution=$scale $COMMON "melonds_custom_layout_config=0,0,1206,904,0,904,1206,904,1206,1808"
    same "l_landscape_gles${scale}_f0039.ppm" "l_rotate${scale}_f0025.ppm" "${scale}x: frame after rotating differs from a fresh landscape start"
    same "l_letterbox_gles${scale}_f0039.ppm" "l_rotate${scale}_f0039.ppm" "${scale}x: frame after the second change differs from a fresh start (stale pixels?)"
done

[ $fail = 0 ] && echo "== OK: ES == desktop OpenGL everywhere, no GL errors, frontend framebuffer within 4096x4096"
exit $fail
