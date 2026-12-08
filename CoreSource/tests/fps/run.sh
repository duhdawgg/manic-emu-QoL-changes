#!/bin/bash
# FPS counter game rate tests (Linux, needs gcc and clang):
#  - game_fps_test.c: gfx/video_game_frames.h (the changed-frame counter for GB/GBC/GBA) with
#    frames shaped like mGBA's, and the code RetroArch runs, extracted here (not copied) from
#    gfx/video_driver.c (the per-frame block, want/get) and ui/drivers/ui_cocoatouch.m
#    (gameFramesPerSecond), with a fake clock and fake cores. Built with gcc and clang, and
#    run again with AddressSanitizer + UBSan.
#  - the header compiles cleanly on its own under strict warnings, and video_driver.c still
#    compiles (syntax check) with gcc and clang.
# The DS core's own count (retro_manic_game_frame_count) is tested by CoreSource/tests/gl/run.sh.
# usage: CoreSource/tests/fps/run.sh [workdir]
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
LR="$ROOT/Dependencies/Libretro"
W="${1:-/tmp/game-fps-test}"
mkdir -p "$W"
INC=(-I"$W" -I"$LR" -I"$LR/libretro-common/include")
FLAGS=(-std=c99 -Wall -Wextra -Werror -Wshadow -Werror=implicit-function-declaration)

# video_driver.c: the state and want/get functions (from their comment to video_state_get_ptr)
awk '/^\/\* Manic EMU QoL build: the FPS counter.s game rate for cores that don.t count their own frames/ {p=1}
     p && /^video_driver_state_t \*video_state_get_ptr\(void\)/ {exit}
     p {print}' "$LR/gfx/video_driver.c" > "$W/state_block.inc"
# video_driver.c: the block in video_driver_frame()
awk '/^   \/\* Manic QoL: compare the frame with the one before/ {p=1}
     p {print}
     p && /^   }$/ {exit}' "$LR/gfx/video_driver.c" > "$W/frame_block.inc"
# ui_cocoatouch.m: the body of gameFramesPerSecond
awk '/^- \(double\)gameFramesPerSecond \{/ {p=1; next}
     p && /^\}$/ {exit}
     p {print}' "$LR/ui/drivers/ui_cocoatouch.m" > "$W/objc_block.inc"
grep -q "^void video_driver_want_game_frames(void)" "$W/state_block.inc" \
    && grep -q "^void video_driver_get_game_frames(" "$W/state_block.inc" \
    || { echo "FAIL: couldn't find video_driver.c's want/get functions"; exit 1; }
grep -q "video_game_frames_add" "$W/frame_block.inc" && grep -q "video_game_frames_free" "$W/frame_block.inc" \
    || { echo "FAIL: couldn't find video_driver.c's per-frame block"; exit 1; }
grep -q "retro_manic_game_frame_count" "$W/objc_block.inc" && grep -q "return fps;" "$W/objc_block.inc" \
    || { echo "FAIL: couldn't find gameFramesPerSecond in ui_cocoatouch.m"; exit 1; }
# a new game (video driver init) doesn't compare its first frame with the last game's
grep -A3 "video_st->frame_count             = 0;" "$LR/gfx/video_driver.c" \
    | grep -q "video_game_frames_forget(&video_game_frames_st);" \
    || { echo "FAIL: video_driver_init_internal doesn't forget the last frame"; exit 1; }

echo "== compile"
printf '#include <string.h>\n#include "gfx/video_game_frames.h"\nint use(const void *p);\nint use(const void *p) { video_game_frames_t g; memset(&g, 0, sizeof(g)); video_game_frames_add(&g, p, false, 1, 1, 2, 2); video_game_frames_forget(&g); video_game_frames_free(&g); return (int)g.changed; }\n' > "$W/header_check.c"
for cc in gcc clang; do
    $cc -std=c99 -pedantic -Wall -Wextra -Werror -Wshadow -Wconversion -Wdeclaration-after-statement \
        -Wmissing-prototypes "${INC[@]}" -c "$W/header_check.c" -o "$W/header_check_$cc.o"
    $cc -fsyntax-only -std=gnu99 -I"$LR" -I"$LR/libretro-common/include" -I"$LR/deps" \
        -DHAVE_DYNAMIC -DHAVE_THREADS -DHAVE_MENU -DHAVE_GFX_WIDGETS \
        -Werror=implicit-function-declaration -Werror=int-conversion -Werror=incompatible-pointer-types \
        "$LR/gfx/video_driver.c"
done
gcc "${FLAGS[@]}" -O2 "${INC[@]}" "$HERE/game_fps_test.c" -o "$W/game_fps_test" -lm
clang "${FLAGS[@]}" -O2 "${INC[@]}" "$HERE/game_fps_test.c" -o "$W/game_fps_test_clang" -lm
gcc "${FLAGS[@]}" -O1 -g -fsanitize=address,undefined -fno-sanitize-recover=all \
    "${INC[@]}" "$HERE/game_fps_test.c" -o "$W/game_fps_test_asan" -lm
echo "   header strict (gcc, clang), video_driver.c syntax (gcc, clang), test (gcc, clang, ASan)"

"$W/game_fps_test"
"$W/game_fps_test_clang" > "$W/clang.log" 2>&1 || { cat "$W/clang.log"; exit 1; }
"$W/game_fps_test_asan" > "$W/asan.log" 2>&1 || { cat "$W/asan.log"; exit 1; }
echo "(same results built with clang, and clean with AddressSanitizer + UBSan)"
