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
#   - save states made with one renderer load into the other with identical results
#   - the software renderer's custom layout output (the 1x path) matches an independent
#     nearest-neighbor reference (scaled.py), also after live layout changes
#   - the core's own OpenGL context (MANIC_OWN_GL_CONTEXT, what iOS builds use): a third build
#     whose read-back software frames must equal the frontend-context build's, one frame late
#   - the game frame count the FPS counter reads (retro_manic_game_frame_count, exported even
#     though symbols are hidden by default, like with the iOS toolchain): exactly the 3D frames
#     a test ROM draws at 60/30/20/0 FPS, with both renderers and across a save state load
#
# Needs: cmake, ninja, g++, python3 + Pillow + numpy, Mesa (EGL, llvmpipe), libegl-dev, libgles-dev,
#        gcc-arm-none-eabi, glslang-tools (optional, for the shader check).
#   apt-get install cmake ninja-build g++ python3-pil python3-numpy libegl-dev libgles-dev libgl-dev \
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
        -DCMAKE_C_VISIBILITY_PRESET=hidden -DCMAKE_CXX_VISIBILITY_PRESET=hidden -DCMAKE_VISIBILITY_INLINES_HIDDEN=ON \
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

echo "== exports (hidden by default, like the iOS toolchain)"
for lib in "$GLES" "$GL"; do
    nm -D --defined-only "$lib" | awk '{print $3}' | grep -qx "retro_manic_game_frame_count" \
        || { echo "FAIL: $lib doesn't export retro_manic_game_frame_count"; exit 1; }
done
echo "   retro_manic_game_frame_count + $(nm -D --defined-only "$GLES" | awk '{print $3}' | grep -c "^retro_") retro_ symbols in all, $(nm -D --defined-only "$GLES" | awk '{print $3}' | grep -vc "^retro_") others"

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
for k in 0 1 2 3; do   # scene 1, a 3D frame every k video frames (0 = no 3D)
    arm-none-eabi-gcc -mcpu=arm946e-s -marm -O2 -ffreestanding -nostdlib -fno-builtin -DTEST=1 -DSWAP_EVERY=$k \
        -c main.c -o "$W/rom/rate$k.o"
    arm-none-eabi-ld -T ds.ld "$W/rom/crt0.o" "$W/rom/rate$k.o" -o "$W/rom/rate$k.elf" "$LIBGCC"
    arm-none-eabi-objcopy -O binary "$W/rom/rate$k.elf" "$W/rom/rate$k.bin"
    python3 mkrom.py "$W/rom/rate$k.bin" "$W/rom/arm7.bin" "$W/rom/rate$k.nds" "GFRATE$k"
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

echo "== save states across renderers (how Manic switches between software and OpenGL)"
# Save at frame 30 of one run, load into a fresh run with another renderer, either right after
# loading the game (before frame 0, what Manic's reload does; in OpenGL mode the console only
# starts on the first frame) or at frame 5. 29 frames later the picture must equal frame 59 of
# an uninterrupted run (textures, palettes, display captures).
SOFT="melonds_render_mode=software"; GL2="melonds_render_mode=opengl melonds_opengl_resolution=2"
for t in 1 4 6; do
    R="$W/rom/test$t.nds"
    LRH_SAVE_AT=30:"$W/out/ss_soft$t.state" run "ss_ref_soft$t.log" "$GLES" "$R" gles 60 "ss_ref_soft$t" 59 $SOFT $COMMON "$NATIVE"
    LRH_SAVE_AT=30:"$W/out/ss_gl$t.state" run "ss_ref_gl$t.log" "$GLES" "$R" gles 60 "ss_ref_gl$t" 59 $GL2 $COMMON "$NATIVE"
    for at in 0 5; do
        f=$((at + 29)); F=$(printf %04d $f)
        LRH_LOAD_AT=$at:"$W/out/ss_soft$t.state" run "ss_soft2gl${t}_$at.log" "$GLES" "$R" gles $((f + 1)) "ss_soft2gl${t}_$at" $f $GL2 $COMMON "$NATIVE"
        LRH_LOAD_AT=$at:"$W/out/ss_gl$t.state" run "ss_gl2soft${t}_$at.log" "$GLES" "$R" gles $((f + 1)) "ss_gl2soft${t}_$at" $f $SOFT $COMMON "$NATIVE"
        LRH_LOAD_AT=$at:"$W/out/ss_gl$t.state" run "ss_gl2gl${t}_$at.log" "$GLES" "$R" gles $((f + 1)) "ss_gl2gl${t}_$at" $f $GL2 $COMMON "$NATIVE"
        same "ss_ref_gl${t}_f0059.ppm" "ss_soft2gl${t}_${at}_f$F.ppm" "scene $t: software state loaded into OpenGL (before frame $at) differs"
        same "ss_ref_soft${t}_f0059.ppm" "ss_gl2soft${t}_${at}_f$F.ppm" "scene $t: OpenGL state loaded into software (before frame $at) differs"
        same "ss_ref_gl${t}_f0059.ppm" "ss_gl2gl${t}_${at}_f$F.ppm" "scene $t: OpenGL state loaded into OpenGL (before frame $at) differs"
    done
    if grep -h "state " ss_*$t*.log | grep -q FAIL; then echo "FAIL: scene $t: save/load state failed"; fail=1; fi
done
# Saving before the first frame, with a state waiting to be loaded, returns that state.
LRH_LOAD_AT=0:"$W/out/ss_soft6.state" LRH_SAVE_AT=0:"$W/out/ss_resaved6.state" \
    run "ss_resave.log" "$GLES" "$W/rom/test6.nds" gles 2 "ss_resave" 99 $GL2 $COMMON "$NATIVE"
cmp -s "$W/out/ss_soft6.state" "$W/out/ss_resaved6.state" || { echo "FAIL: state saved before the first frame isn't the pending one"; fail=1; }

echo "== software renderer: custom layout scaling (the 1x path) vs an independent reference"
# Every phone-like layout must equal the native frame scaled the way the layout is defined
# (scaled.py), including the black border, and also after the layout changes while running.
run "sw_native.log" "$GLES" "$W/rom/test6.nds" gles 40 sw_native 39 $SOFT $COMMON "$NATIVE"
for entry in $LAYOUTS "odd:0,0,333,250,333,0,333,250,666,250" "small:10,10,200,150,220,10,200,150,430,170" \
             "offbuffer:600,500,800,600,0,0,300,200,1000,800"; do
    name="${entry%%:*}"; L="${entry#*:}"
    run "sw_$name.log" "$GLES" "$W/rom/test6.nds" gles 40 "sw_$name" 39 $SOFT $COMMON "melonds_custom_layout_config=$L"
    python3 "$HERE/scaled.py" sw_native_f0039.ppm "sw_${name}_f0039.ppm" "$L" || { echo "FAIL: software layout $name"; fail=1; }
done
LRH_SET_AT="20:melonds_custom_layout_config=0,0,1311,983,1311,0,1311,983,2622,983;30:melonds_custom_layout_config=100,50,800,600,100,700,800,600,1000,1400" \
    run "sw_live.log" "$GLES" "$W/rom/test6.nds" gles 40 sw_live 39 $SOFT $COMMON "melonds_custom_layout_config=0,0,1206,904,0,904,1206,904,1206,1808"
python3 "$HERE/scaled.py" sw_native_f0039.ppm sw_live_f0039.ppm "100,50,800,600,100,700,800,600,1000,1400" \
    || { echo "FAIL: software layout after live changes (stale pixels?)"; fail=1; }

echo "== game frame rate (FPS counter): 3D frames the game finished, as the core counts them"
# rate<k>.nds draws a 3D frame every k video frames (0 = no 3D at all). Over the 60 frames 20..79
# the core must count exactly 60/k, with either renderer, and keep counting across a state load.
gf_check() {   # <log> <want> <what>
    local got; got="$(sed -n 's/^\[lrh\] game frames 20\.\.80: //p' "$1")"
    echo "   $3: $got"
    [ "$got" = "$2" ] || { echo "FAIL: game frames, $3: got '$got', want $2"; fail=1; }
}
for k in 1 2 3 0; do
    want=0; [ $k -gt 0 ] && want=$((60 / k))
    for mode in software opengl; do
        LRH_GAME_FRAMES=20,80 run "gf_${k}_$mode.log" "$GLES" "$W/rom/rate$k.nds" gles 80 "gf_${k}_$mode" 999 \
            melonds_render_mode=$mode melonds_opengl_resolution=2 $COMMON "$NATIVE"
        gf_check "gf_${k}_$mode.log" $want "a 3D frame every $k, $mode"
    done
done
LRH_SAVE_AT=30:"$W/out/gf1.state" run gf_save.log "$GLES" "$W/rom/rate1.nds" gles 31 gf_save 999 $SOFT $COMMON "$NATIVE"
LRH_LOAD_AT=30:"$W/out/gf1.state" LRH_GAME_FRAMES=20,80 run gf_load.log "$GLES" "$W/rom/rate1.nds" gles 80 gf_load 999 $GL2 $COMMON "$NATIVE"
gf_check gf_load.log 60 "every frame, state loaded at frame 30"

echo "== the core's own OpenGL context, read back as software frames (what iOS builds use)"
# MANIC_OWN_GL_CONTEXT: the core never asks the frontend for an OpenGL context (so Manic keeps
# its Vulkan driver), draws into a framebuffer of its own and hands each frame over one frame
# late (read back through two pixel buffers). So its frame N must equal frame N-1 of the build
# that draws into the frontend's framebuffer, pixel for pixel: every scene at 1x/2x/4x, the
# phone layouts, live layout changes, save states loaded into it, the game frame counts.
OB="$W/build-own"
cmake -S "$SRC/melonds-ds" -B "$OB" -G Ninja -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DENABLE_JIT=OFF \
    -DCMAKE_C_VISIBILITY_PRESET=hidden -DCMAKE_CXX_VISIBILITY_PRESET=hidden -DCMAKE_VISIBILITY_INLINES_HIDDEN=ON \
    -DENABLE_OPENGL=ON -DOPENGL_PROFILE=OpenGLES3 -DMANIC_OWN_GL_CONTEXT=ON "-DCMAKE_C_FLAGS=$STRICT_C" \
    -DFETCHCONTENT_SOURCE_DIR_MELONDS="$SRC/melonDS" > "$W/cmake-own.log"
cmake --build "$OB" -j"$(nproc)" > "$W/build-own.log"
OWN="$OB/src/libretro/melondsds_libretro.so"
nm -D --undefined-only "$OWN" | awk '{print $2}' | grep -E "^gl[A-Z]" | sort > "$W/imports-own.txt"
extra="$(comm -23 "$W/imports-own.txt" "$W/es30.txt")"
[ -z "$extra" ] || { echo "FAIL: the own-context build imports non-ES 3.0 functions: $extra"; fail=1; }
echo "   $(wc -l < "$W/imports-own.txt") OpenGL imports, all ES 3.0"
owncheck() {   # <log>: no context asked of the frontend, every frame a software frame
    if grep -q "SET_HW_RENDER" "$1"; then echo "FAIL: $1: the own-context core asked the frontend for a context"; fail=1; fi
    if grep -q "frame .* hw ->" "$1"; then echo "FAIL: $1: the own-context core handed over a hardware frame"; fail=1; fi
}
own_suite() {   # <file prefix> <name in messages>: every own-context check
    local P="$1" N="$2"
    for t in 1 2 3 4 5 6; do
        for scale in 1 2 4; do
            run "${P}_s${t}_$scale.log" "$OWN" "$W/rom/test$t.nds" gles 41 "${P}_s${t}_$scale" 40 \
                melonds_render_mode=opengl melonds_opengl_resolution=$scale $COMMON "$NATIVE"
            owncheck "${P}_s${t}_$scale.log"
            same "s${t}_gles${scale}_f0039.ppm" "${P}_s${t}_${scale}_f0040.ppm" "$N, scene $t ${scale}x differs from the frontend-context build"
        done
    done
    echo "   6 scenes x 1x/2x/4x identical"
    for entry in $LAYOUTS; do
        name="${entry%%:*}"; L="melonds_custom_layout_config=${entry#*:}"
        for scale in 1 4; do
            run "${P}_l_${name}$scale.log" "$OWN" "$W/rom/test1.nds" gles 41 "${P}_l_${name}$scale" 40 \
                melonds_render_mode=opengl melonds_opengl_resolution=$scale $COMMON "$L"
            owncheck "${P}_l_${name}$scale.log"
            same "l_${name}_gles${scale}_f0039.ppm" "${P}_l_${name}${scale}_f0040.ppm" "$N, layout $name ${scale}x differs"
        done
    done
    echo "   phone layouts at 1x/4x identical"
    for scale in 1 4; do
        LRH_SET_AT="20:melonds_custom_layout_config=0,0,1311,983,1311,0,1311,983,2622,983;30:melonds_custom_layout_config=100,50,800,600,100,700,800,600,1000,1400" \
            run "${P}_rotate$scale.log" "$OWN" "$W/rom/test1.nds" gles 41 "${P}_rotate$scale" 26,40 \
            melonds_render_mode=opengl melonds_opengl_resolution=$scale $COMMON "melonds_custom_layout_config=0,0,1206,904,0,904,1206,904,1206,1808"
        same "l_landscape_gles${scale}_f0039.ppm" "${P}_rotate${scale}_f0026.ppm" "$N, ${scale}x: frame after rotating differs"
        same "l_letterbox_gles${scale}_f0039.ppm" "${P}_rotate${scale}_f0040.ppm" "$N, ${scale}x: frame after the second change differs (stale pixels?)"
    done
    echo "   live layout changes identical"
    for t in 1 4 6; do
        R="$W/rom/test$t.nds"
        for at in 0 5; do
            f=$((at + 30)); F=$(printf %04d $f)
            LRH_LOAD_AT=$at:"$W/out/ss_soft$t.state" run "${P}_ss_soft2gl${t}_$at.log" "$OWN" "$R" gles $((f + 1)) "${P}_ss_soft2gl${t}_$at" $f $GL2 $COMMON "$NATIVE"
            LRH_LOAD_AT=$at:"$W/out/ss_gl$t.state" run "${P}_ss_gl2gl${t}_$at.log" "$OWN" "$R" gles $((f + 1)) "${P}_ss_gl2gl${t}_$at" $f $GL2 $COMMON "$NATIVE"
            same "ss_ref_gl${t}_f0059.ppm" "${P}_ss_soft2gl${t}_${at}_f$F.ppm" "$N, scene $t: software state loaded (before frame $at) differs"
            same "ss_ref_gl${t}_f0059.ppm" "${P}_ss_gl2gl${t}_${at}_f$F.ppm" "$N, scene $t: OpenGL state loaded (before frame $at) differs"
        done
    done
    echo "   save states loaded into it identical"
    for k in 1 2 3 0; do
        want=0; [ $k -gt 0 ] && want=$((60 / k))
        LRH_GAME_FRAMES=20,80 run "${P}_gf_$k.log" "$OWN" "$W/rom/rate$k.nds" gles 80 "${P}_gf_$k" 999 \
            melonds_render_mode=opengl melonds_opengl_resolution=2 $COMMON "$NATIVE"
        gf_check "${P}_gf_$k.log" $want "$N, a 3D frame every $k"
    done
}
own_suite o "own context"
echo "== the same with shared frames (iOS: IOSurface frames; here textures read back at hand-over, rows padded)"
MELONDSDS_TEST_SHARED_FRAMES=1 own_suite x "shared frames"
# Which path each one took (info-level lines: the harness shows warnings and up by default)
LRH_LOG=1 MELONDSDS_TEST_SHARED_FRAMES=1 run x_path.log "$OWN" "$W/rom/test1.nds" gles 5 x_path 999 \
    melonds_render_mode=opengl melonds_opengl_resolution=2 $COMMON "$NATIVE"
LRH_LOG=1 run o_path.log "$OWN" "$W/rom/test1.nds" gles 5 o_path 999 \
    melonds_render_mode=opengl melonds_opengl_resolution=2 $COMMON "$NATIVE"
grep -q "Frames for the frontend: [0-9]*x[0-9]*, textures read back" x_path.log || { echo "FAIL: shared frames weren't used (no 'Frames for the frontend' line)"; fail=1; }
if grep -q "Frames for the frontend" o_path.log; then echo "FAIL: shared frames used without being asked for"; fail=1; fi

[ $fail = 0 ] && echo "== OK: ES == desktop OpenGL everywhere, no GL errors, frontend framebuffer within 4096x4096, game frame counts exact, own-context read-back identical"
exit $fail
