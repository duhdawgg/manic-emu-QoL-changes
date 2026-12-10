#!/bin/bash
# FPS counter game rate tests (Linux, needs gcc and clang):
#  - game_fps_test.c: gfx/video_game_frames.h (the changed-frame counter for GB/GBC/GBA) with
#    frames shaped like mGBA's, and the code RetroArch runs, extracted here (not copied) from
#    gfx/video_driver.c (the per-frame block, want/get) and ui/drivers/ui_cocoatouch.m
#    (gameFramesPerSecond), with a fake clock and fake cores. Built with gcc and clang, and
#    run again with AddressSanitizer + UBSan.
#  - the 3DS game rate (manic_azahar_game_frames in ui_cocoatouch.m, also extracted): what it
#    relies on is read from the shipped core itself (Cores/azahar.libretro.framework, with
#    llvm-objdump and llvm-nm): its UUID, Core::System::s_instance, where GPU::SetBufferSwap
#    counts PerfStats::game_frames and the size System::Load allocates for PerfStats. These
#    must match the constants in ui_cocoatouch.m, and the test lays its fake memory out at the
#    binary's values, on the shipped core's real Mach-O header.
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
# ui_cocoatouch.m: the 3DS game rate (manic_azahar_game_frames and its constants)
awk '/^\/\* Manic EMU QoL build: the FPS counter.s game rate for the 3DS\./ {p=1}
     p {print}
     p && /^\/\* end of the 3DS game rate \*\/$/ {exit}' "$LR/ui/drivers/ui_cocoatouch.m" > "$W/azahar_block.inc"
grep -q "^static bool manic_azahar_game_frames(void \*lib_handle, uint64_t \*count)$" "$W/azahar_block.inc" \
    && grep -q "^/\* end of the 3DS game rate \*/$" "$W/azahar_block.inc" \
    && grep -q "manic_azahar_game_frames(lib, &count)" "$W/objc_block.inc" \
    || { echo "FAIL: couldn't find manic_azahar_game_frames in ui_cocoatouch.m"; exit 1; }
# a new game (video driver init) doesn't compare its first frame with the last game's
grep -A3 "video_st->frame_count             = 0;" "$LR/gfx/video_driver.c" \
    | grep -q "video_game_frames_forget(&video_game_frames_st);" \
    || { echo "FAIL: video_driver_init_internal doesn't forget the last frame"; exit 1; }

echo "== the shipped 3DS core: what the 3DS game rate reads"
AZ="$ROOT/Cores/azahar.libretro.framework/azahar.libretro"
# instructions as "mnemonic operands", comments dropped
disasm() {
    llvm-objdump -d --no-show-raw-insn --disassemble-symbols="$1" "$AZ" \
        | awk -F'\t' '$1 ~ /^ *[0-9a-f]+: *$/ && NF >= 2 {o = (NF >= 3) ? $3 : ""; sub(/[ \t]*;.*$/, "", o); sub(/[ \t]+$/, "", o); print (o == "" ? $2 : $2 " " o)}'
}
define() { awk -v n="$1" '$1 == "#define" && $2 == n {v = $3; sub(/ULL$/, "", v); print v}' "$W/azahar_block.inc"; }
UUID_BIN=$(llvm-objdump --macho --private-headers "$AZ" | awk '$1 == "cmd" && $2 == "LC_UUID" {f = 1} f && $1 == "uuid" {print $2; exit}' | tr -d '-' | tr 'a-f' 'A-F')
UUID_SRC=$(sed -n '/manic_azahar_uuid\[16\] = {/,/};/p' "$W/azahar_block.inc" | grep -o '0x[0-9A-Fa-f][0-9A-Fa-f]' | sed 's/^0x//' | tr -d '\n' | tr 'a-f' 'A-F')
[ ${#UUID_BIN} -eq 32 ] && [ "$UUID_BIN" = "$UUID_SRC" ] \
    || { echo "FAIL: the shipped core's UUID ($UUID_BIN) isn't manic_azahar_uuid ($UUID_SRC)"; exit 1; }
SINST_HEX=$(llvm-nm "$AZ" | awk '$3 == "__ZN4Core6System10s_instanceE" {print $1}')
[ "$(echo "$SINST_HEX" | wc -w)" -eq 1 ] || { echo "FAIL: no single Core::System::s_instance in the shipped core"; exit 1; }
SINST=$(( 16#$SINST_HEX ))
# GPU::SetBufferSwap, screen 0: perf_stats = *(System + 0) (GPU -> impl -> system), lock,
# PerfStats::game_frames += 1
disasm __ZN9VideoCore3GPU13SetBufferSwapEjRKN7Service3GSP15FrameBufferInfoE > "$W/set_buffer_swap.s"
GF_PARTS=$(awk '{ins[NR] = $0}
    END {for (i = 1; i + 9 <= NR; i++)
        if (ins[i] == "ldr x8, [x19, #0x8]" && ins[i+1] == "ldr x8, [x8, #0x8]" && ins[i+2] == "ldr x20, [x8]" \
            && ins[i+3] == "mov x0, x20" && ins[i+4] ~ /^bl / \
            && ins[i+5] ~ /^mov w8, #0x[0-9a-f]+$/ && ins[i+6] ~ /^movk w8, #0x[0-9a-f]+, lsl #16$/ \
            && ins[i+7] == "ldr w9, [x20, x8]" && ins[i+8] == "add w9, w9, #0x1" && ins[i+9] == "str w9, [x20, x8]") {
            lo = ins[i+5]; sub(/^mov w8, #0x/, "", lo); hi = ins[i+6]; sub(/^movk w8, #0x/, "", hi); sub(/, lsl #16$/, "", hi)
            print hi, lo}}' "$W/set_buffer_swap.s")
[ "$(echo "$GF_PARTS" | wc -l)" -eq 1 ] && [ -n "$GF_PARTS" ] \
    || { echo "FAIL: couldn't find the game frame count in GPU::SetBufferSwap"; exit 1; }
GF=$(( (16#${GF_PARTS% *} << 16) | 16#${GF_PARTS#* } ))
# System::Load (x19 = the System): the PerfStats it allocates goes to System + 0
disasm __ZN4Core6System4LoadERN8Frontend9EmuWindowERKNSt3__112basic_stringIcNS4_11char_traitsIcEENS4_9allocatorIcEEEEPS2_ > "$W/system_load.s"
PS_PARTS=$(awk '{ins[NR] = $0}
    END {for (i = 1; i + 3 <= NR; i++)
        if (ins[i] ~ /^mov w0, #0x[0-9a-f]+$/ && ins[i+1] ~ /^movk w0, #0x[0-9a-f]+, lsl #16$/ \
            && ins[i+2] ~ /^bl / && ins[i+3] == "mov x23, x0") {
            lo = ins[i]; sub(/^mov w0, #0x/, "", lo); hi = ins[i+1]; sub(/^movk w0, #0x/, "", hi); sub(/, lsl #16$/, "", hi)
            print hi, lo, i + 3}}' "$W/system_load.s")
L_THIS=$(head -n 20 "$W/system_load.s" | grep -n '^mov x19, x0$' | cut -d: -f1)
L_STORE=$(grep -n '^str x23, \[x19\]$' "$W/system_load.s" | cut -d: -f1)
# instructions that change register $1 (callee-saved, so calls keep it)
writes() {
    grep -E "^[a-z0-9.]+ $1,|^ldp x[0-9]+, $1,|\[$1(, #[^]]*)?\]!|\[$1\], #" \
        | grep -cvE "^(str|strb|strh|stur|stp|stlr|cmp|cmn|tst|ccmp|cbz|cbnz|tbz|tbnz) " || true
}
[ "$(echo "$PS_PARTS" | wc -l)" -eq 1 ] && [ -n "$PS_PARTS" ] \
    && [ "$(echo "$L_THIS" | wc -w)" -eq 1 ] && [ "$(echo "$L_STORE" | wc -w)" -eq 1 ] \
    && L_NEW=${PS_PARTS##* } && [ "$L_THIS" -lt "$L_NEW" ] && [ "$L_NEW" -lt "$L_STORE" ] \
    && [ "$(sed -n "$((L_THIS + 1)),$((L_STORE - 1))p" "$W/system_load.s" | writes x19)" -eq 0 ] \
    && [ "$(sed -n "$((L_NEW + 1)),$((L_STORE - 1))p" "$W/system_load.s" | writes x23)" -eq 0 ] \
    || { echo "FAIL: couldn't find System::Load putting a new PerfStats at System + 0"; exit 1; }
PS_PARTS=${PS_PARTS% *}
PSIZE=$(( (16#${PS_PARTS% *} << 16) | 16#${PS_PARTS#* } ))
printf '   UUID %s; s_instance 0x%x; game_frames at PerfStats + 0x%x (u32), PerfStats 0x%x bytes\n' \
    "$UUID_BIN" "$SINST" "$GF" "$PSIZE"
[ $(( $(define MANIC_AZAHAR_SYSTEM_INSTANCE) )) -eq "$SINST" ] \
    || { echo "FAIL: MANIC_AZAHAR_SYSTEM_INSTANCE isn't the shipped core's s_instance"; exit 1; }
[ $(( $(define MANIC_AZAHAR_GAME_FRAMES) )) -eq "$GF" ] && [ $(( GF % 4 )) -eq 0 ] && [ $(( GF + 4 )) -le "$PSIZE" ] \
    || { echo "FAIL: MANIC_AZAHAR_GAME_FRAMES isn't where the shipped core counts the game's frames"; exit 1; }
echo "   ui_cocoatouch.m's constants match the binary"
SHIPPED=(-DSHIPPED_S_INSTANCE="$SINST" -DSHIPPED_GAME_FRAMES="$GF" -DSHIPPED_PERFSTATS_SIZE="$PSIZE")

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
gcc "${FLAGS[@]}" -O2 "${INC[@]}" "${SHIPPED[@]}" "$HERE/game_fps_test.c" -o "$W/game_fps_test" -lm
clang "${FLAGS[@]}" -O2 "${INC[@]}" "${SHIPPED[@]}" "$HERE/game_fps_test.c" -o "$W/game_fps_test_clang" -lm
gcc "${FLAGS[@]}" -O1 -g -fsanitize=address,undefined -fno-sanitize-recover=all \
    "${INC[@]}" "${SHIPPED[@]}" "$HERE/game_fps_test.c" -o "$W/game_fps_test_asan" -lm
echo "   header strict (gcc, clang), video_driver.c syntax (gcc, clang), test (gcc, clang, ASan)"

"$W/game_fps_test" "$AZ"
"$W/game_fps_test_clang" "$AZ" > "$W/clang.log" 2>&1 || { cat "$W/clang.log"; exit 1; }
"$W/game_fps_test_asan" "$AZ" > "$W/asan.log" 2>&1 || { cat "$W/asan.log"; exit 1; }
echo "(same results built with clang, and clean with AddressSanitizer + UBSan)"
