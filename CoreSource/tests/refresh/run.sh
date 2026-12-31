#!/bin/bash
# 120 Hz option tests (Linux, needs gcc and clang). See refresh_test.c and vk_present_test.c.
#  - refresh_test.c: gfx/manic_refresh.h; the controller's C code extracted from
#    ui/drivers/ui_cocoatouch.m (its state, manic_refresh_restart_window/_tick/_set_running/
#    _reset_for_load); gl2.c's block that shows a frame twice; and the controller in a
#    simulated phone (60/120 Hz screen, Low Power Mode, iOS at 120 Hz unasked, AirPlay, OpenGL,
#    fast-forward, pauses, heavy frames): game speed, frames evenly on screen, no flapping.
#  - vk_present_test.c: the block of gfx/common/vulkan_common.c that collects frame times from
#    MoltenVK, with a stand-in for vkGetPastPresentationTimingGOOGLE and the real rthreads.
#  - checks that every hook is where it should be (draw observer, loadGame, stop, Vulkan
#    device init and present, gl2 vsync changes, the Info.plist key, the app's calls).
# All built with gcc and clang (-Wall -Wextra -Werror), and run again with ASan + UBSan (gcc;
# this machine's clang has no sanitizer runtimes); vk_present_test also with TSan.
# usage: CoreSource/tests/refresh/run.sh [workdir]
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
LR="$ROOT/Dependencies/Libretro"
APP="$ROOT/ManicEmu/ManicEmu"
W="${1:-/tmp/refresh-test}"
mkdir -p "$W"
UI="$LR/ui/drivers/ui_cocoatouch.m"
fail() { echo "FAIL: $*"; exit 1; }

echo "== extracting the real code"
# ui_cocoatouch.m: the controller's state
awk '/^static bool                  manic_hz_game;/ {p=1}
     p {print}
     p && /^static CADisplayLink        \*_Nullable manic_hz_link;/ {exit}' "$UI" > "$W/decls.inc"
grep -q "manic_hz_applied = 1;" "$W/decls.inc" && grep -q "^static CADisplayLink" "$W/decls.inc" \
    || fail "couldn't find the controller's state in ui_cocoatouch.m"
# ui_cocoatouch.m: its C functions
: > "$W/funcs.inc"
for f in manic_refresh_restart_window manic_refresh_tick manic_refresh_set_running manic_refresh_reset_for_load; do
    awk -v sig="^static void $f\\\\((void|bool running)\\\\)\$" '$0 ~ sig {p=1} p {print} p && /^}$/ {exit}' "$UI" > "$W/f.inc"
    [ -s "$W/f.inc" ] || fail "couldn't find $f in ui_cocoatouch.m"
    cat "$W/f.inc" >> "$W/funcs.inc"
done
grep -q "manic_refresh_decide(&manic_hz_st, measured, shortfall)" "$W/funcs.inc" || fail "manic_refresh_tick doesn't decide"
# ui_cocoatouch.m: manic_refresh_apply and _reset_for_load for sharper_test.c (Sharper Motion)
: > "$W/apply.inc"
for f in manic_refresh_apply manic_refresh_reset_for_load; do
    awk -v sig="^static void $f\\\\((void|unsigned swap)\\\\)\$" '$0 ~ sig {p=1} p {print} p && /^}$/ {exit}' "$UI" > "$W/f.inc"
    [ -s "$W/f.inc" ] || fail "couldn't find $f in ui_cocoatouch.m"
    cat "$W/f.inc" >> "$W/apply.inc"
done
grep -q "bfi = manic_bfi_wanted && swap > 1 && manic_refresh_is_vulkan();" "$W/apply.inc" || fail "Sharper Motion's condition changed"
# gl2.c: the block that shows a frame more than once
awk '/^   \/\* Manic QoL \(120 Hz option, gfx\/manic_refresh.h\): show the frame manic_swap_interval$/ {p=1; print "#if defined(IOS)"}
     p {print}
     p && /^#endif$/ {exit}' "$LR/gfx/drivers/gl2.c" > "$W/dupe_block.inc"
grep -B1 "Manic QoL (120 Hz option, gfx/manic_refresh.h): show the frame manic_swap_interval" "$LR/gfx/drivers/gl2.c" \
    | head -1 | grep -qx "#if defined(IOS)" || fail "gl2.c's block isn't under #if defined(IOS)"
grep -q "gl2_frame(gl, NULL, 0, 0, frame_count, 0, msg, video_info)" "$W/dupe_block.inc" \
    && grep -q "^#endif$" "$W/dupe_block.inc" || fail "couldn't find gl2.c's block"
# vulkan_common.c: collecting frame times
awk '/^#ifdef MANIC_VK_PRESENT_TIMES$/ && !done {p=1}
     p {print}
     p && /^#endif$/ {exit}' "$LR/gfx/common/vulkan_common.c" \
    | sed 's#^\#include "../manic_refresh.h"$#\#include "manic_refresh.h"#' > "$W/vk_block.inc"
grep -q "^bool manic_vulkan_take_present_stats(manic_present_stats_t \*out)$" "$W/vk_block.inc" \
    && grep -q "^static void manic_vulkan_collect_present_times(gfx_ctx_vulkan_data_t \*vk)$" "$W/vk_block.inc" \
    && grep -q "^static void manic_vulkan_init_present_times(gfx_ctx_vulkan_data_t \*vk)$" "$W/vk_block.inc" \
    && grep -q '#include "manic_refresh.h"' "$W/vk_block.inc" || fail "couldn't find vulkan_common.c's block"

echo "== the hooks"
VKC="$LR/gfx/common/vulkan_common.c"
# the draw observer measures before each frame, starts and stops with the game
awk '/^static void rarch_draw_observer\(CFRunLoopObserverRef observer,$/ {p=1}
     p && /manic_refresh_tick\(\);/ {t=NR}
     p && /ret = runloop_iterate\(\);/ {r=NR; exit}
     END {exit !(t && r && t < r)}' "$UI" || fail "manic_refresh_tick isn't called before runloop_iterate"
awk '/^void rarch_start_draw_observer\(void\)$/ {p=1} p && /manic_refresh_set_running\(true\);/ {f=1} p && /^}$/ {exit} END {exit !f}' "$UI" \
    || fail "rarch_start_draw_observer doesn't start the controller"
awk '/^void rarch_stop_draw_observer\(void\)$/ {p=1} p && /manic_refresh_set_running\(false\);/ {f=1} p && /^}$/ {exit} END {exit !f}' "$UI" \
    || fail "rarch_stop_draw_observer doesn't stop the controller"
awk '/^- \(void\)setHighRefreshRate:/ {p=1} p && /manic_refresh_forgive\(&manic_hz_st\);/ {f=1} p && /^}$/ {exit} END {exit !f}' "$UI" \
    || fail "switching the option doesn't give 120 Hz its tries again"
awk '/^- \(BOOL\)loadGame:\(NSString \*_Nonnull\)gamePath corePath:/ {p=1} p && /manic_refresh_reset_for_load\(\);/ {f=1; exit} p && /content_info.argc/ {exit} END {exit !f}' "$UI" \
    || fail "loadGame doesn't reset the controller before the content loads"
awk '/^- \(void\)stop \{$/ {p=1} p && /rarch_stop_draw_observer\(\);/ {s=1} p && s && /manic_hz_game   = false;/ {g=1} p && g && /manic_refresh_reset_for_load\(\);/ {f=1} p && /^}$/ {exit} END {exit !f}' "$UI" \
    || fail "stop doesn't end the controller's game"
grep -q "^- (void)setHighRefreshRate:(BOOL)enabled {$" "$UI" && grep -q "^- (double)displayRefreshRate {$" "$UI" \
    || fail "ui_cocoatouch.m lacks setHighRefreshRate:/displayRefreshRate"
for h in "$LR/ui/drivers/cocoa/apple_platform.h" "$LR/ui/drivers/cocoa/LibretroCore.h"; do
    grep -q "^- (void)setHighRefreshRate:(BOOL)enabled;$" "$h" && grep -q "^- (double)displayRefreshRate;$" "$h" \
        || fail "$(basename "$h") doesn't declare them"
done
grep -q "\[\[self getRetroArch\] setHighRefreshRate:enabled\];" "$LR/ui/drivers/LibretroCore.m" \
    && grep -q "return \[\[self getRetroArch\] displayRefreshRate\];" "$LR/ui/drivers/LibretroCore.m" \
    || fail "LibretroCore.m doesn't pass them on"
grep -q '#include "../../gfx/manic_refresh.h"' "$UI" || fail "ui_cocoatouch.m doesn't include the header"
# Vulkan: the extension (optional), the function after the device's, frame times after each present
awk '/^static const char \*vulkan_optional_device_extensions\[\] = \{$/ {p=1} p && /"VK_GOOGLE_display_timing"/ {f=1} p && /^};$/ {exit} END {exit !f}' "$VKC" \
    || fail "VK_GOOGLE_display_timing isn't an optional device extension"
awk '/if \(!vulkan_load_device_symbols\(vk\)\)/ {p=1} p && /manic_vulkan_init_present_times\(vk\);/ {f=1; exit} END {exit !f}' "$VKC" \
    || fail "the timing function isn't taken after the device's functions"
awk '/^void vulkan_present\(gfx_ctx_vulkan_data_t \*vk, unsigned index\)$/ {p=1} p && /err = vkQueuePresentKHR/ {q=1} p && q && /manic_vulkan_collect_present_times\(vk\);/ {f=1} p && /^}$/ {exit} END {exit !f}' "$VKC" \
    || fail "vulkan_present doesn't collect after presenting"
[ "$(grep -c "MANIC_VK_PRESENT_TIMES" "$VKC")" -eq 5 ] || fail "MANIC_VK_PRESENT_TIMES used an unexpected number of times"
# gl2: the swap interval kept at init and at every vsync change
grep -q "^   unsigned manic_swap_interval;$" "$LR/gfx/common/gl2_common.h" || fail "gl2_t lacks manic_swap_interval"
awk '/^static void gl2_set_nonblock_state\($/ {p=1} p && /gl->manic_swap_interval      = state \? 0 : swap_interval;/ {f=1} p && /^}$/ {exit} END {exit !f}' "$LR/gfx/drivers/gl2.c" \
    || fail "gl2_set_nonblock_state doesn't keep the swap interval"
awk '/^static void \*gl2_init\(const video_info_t \*video,$/ {p=1} p && /gl->manic_swap_interval = interval;/ {f=1; exit} END {exit !f}' "$LR/gfx/drivers/gl2.c" \
    || fail "gl2_init doesn't keep the swap interval"
# OpenGL games (DS 2x-4x) stay at 60 Hz: the real manic_refresh_update_link (UIKit, so the test
# has its own copy) asks for 120 Hz only for Vulkan, as the copy does
awk '/^static void manic_refresh_update_link\(void\)$/ {p=1} p && /bool want = /{w=1} w && /manic_refresh_is_vulkan\(\)/ {f=1} p && /;$/ && w {exit} END {exit !f}' "$UI" \
    || fail "manic_refresh_update_link asks for 120 Hz for OpenGL games"
grep -qF 'if (!manic_refresh_is_vulkan() || (!have_presents && !manic_hz_link))' "$UI" \
    || fail "manic_refresh_tick doesn't keep OpenGL games at 60 Hz"
# the app
python3 - "$APP/Resources/Info.plist" <<'PY' || fail "the Info.plist key"
import plistlib, sys
d = plistlib.load(open(sys.argv[1], 'rb'))
sys.exit(0 if d.get('CADisableMinimumFrameDurationOnPhone') is True else 1)
PY
PVC="$APP/Sources/Business/Play/VIewControllers/PlayViewController.swift"
awk '/setHighRefreshRate\(Self.highRefreshRateEnabled\)/ && !s {s=NR} /LibretroCore.sharedInstance\(\).loadGame\(romPath, corePath: corePath/ {l=NR} END {exit !(s && l && s < l)}' "$PVC" \
    || fail "PlayViewController doesn't set the option before loadGame"
[ "$(grep -c "setHighRefreshRate(Self.highRefreshRateEnabled)" "$PVC")" -eq 2 ] || fail "PlayViewController: expected 2 calls (start, live change)"
grep -q "case highRefreshRate$" "$APP/Sources/Business/Common/Models/ExtraKey.swift" || fail "ExtraKey.highRefreshRate"
grep -q "HighRefreshRateChange" "$APP/Sources/Business/Settings/Views/SettingsListView.swift" || fail "Settings doesn't post the change"
[ "$(grep -c "setSharperMotion(Self.sharperMotionEnabled)" "$PVC")" -eq 2 ] || fail "PlayViewController: Sharper Motion not set at start and on changes"
grep -q "|| sharperMotionWanted)" "$PVC" || fail "Sharper Motion doesn't ask for 120 Hz"
grep -q -- "- (void)setSharperMotion:(BOOL)enabled;" "$LR/ui/drivers/cocoa/LibretroCore.h" || fail "LibretroCore.h lacks setSharperMotion:"
grep -q -- "- (void)setSharperMotion:(BOOL)enabled;" "$LR/ui/drivers/cocoa/apple_platform.h" || fail "apple_platform.h lacks setSharperMotion:"
grep -q "case sharperMotion$" "$APP/Sources/Business/Common/Models/ExtraKey.swift" || fail "ExtraKey.sharperMotion"
awk '/^         sharperMotionToggle, / {a=NR} /^         hdrToggle, / {b=NR} /^         hdrBrightness, / {c=NR} /^         hdrColors / {d=NR}
     END {exit !(a && b==a+1 && c==a+2 && d==a+3)}' "$APP/Sources/Business/Games/Models/GameOption.swift" \
    || fail "GameOption's newest cases were moved (stored by raw value: only append)"

# video_driver.c: which frames fast-forward shows (ff_skip_test.c)
awk '/^      int32_t frame_time_accumulator_prev  = frame_time_accumulator;$/ {p=1}
     p && /^   }$/ {exit}
     p {print}' "$LR/gfx/video_driver.c" > "$W/ff_skip.inc"
grep -q "render_frame = frame_time_accumulator >= frame_time_target;" "$W/ff_skip.inc" || fail "couldn't find fast-forward's frame skip"
grep -Rq "DIOS" "$LR"/*.xcconfig "$LR"/pkg/apple/*.xcconfig "$APP/Resources"/*.xcconfig 2>/dev/null \
    || grep -Rqs "\-DIOS" "$ROOT/ManicEmu" --include=*.xcconfig --include=project.pbxproj || fail "IOS isn't defined for the iOS build"

CFLAGS=(-std=c99 -Wall -Wextra -Werror -Wshadow -Werror=implicit-function-declaration -D_GNU_SOURCE)
INC=(-I"$W" -I"$LR/gfx" -I"$LR/libretro-common/include" -I"$LR/gfx/include")
RTH="$LR/libretro-common/rthreads/rthreads.c"

echo "== the header alone, strict"
for cc in gcc clang; do
    echo '#include "manic_refresh.h"' | $cc "${CFLAGS[@]}" -Wmissing-prototypes -Wstrict-prototypes -pedantic "${INC[@]}" -x c -fsyntax-only - \
        || fail "manic_refresh.h with $cc"
done

for cc in gcc clang; do
    echo "== $cc"
    $cc "${CFLAGS[@]}" -O2 "${INC[@]}" "$HERE/refresh_test.c" -lm -o "$W/refresh_test_$cc"
    "$W/refresh_test_$cc"
    $cc "${CFLAGS[@]}" -O2 -DIOS "${INC[@]}" "$HERE/ff_skip_test.c" -o "$W/ff_skip_test_$cc"
    "$W/ff_skip_test_$cc"
    $cc "${CFLAGS[@]}" -O2 "${INC[@]}" "$HERE/sharper_test.c" -o "$W/sharper_test_$cc"
    "$W/sharper_test_$cc"
    $cc "${CFLAGS[@]}" -O2 -DMANIC_VK_PRESENT_TIMES "${INC[@]}" "$HERE/vk_present_test.c" "$RTH" -lpthread -o "$W/vk_present_test_$cc"
    "$W/vk_present_test_$cc"
done

echo "== ASan + UBSan"
SAN=(-O1 -g -fsanitize=address,undefined -fno-omit-frame-pointer -fno-sanitize-recover=all)
gcc "${CFLAGS[@]}" "${SAN[@]}" "${INC[@]}" "$HERE/refresh_test.c" -lm -o "$W/refresh_test_san"
gcc "${CFLAGS[@]}" "${SAN[@]}" "${INC[@]}" "$HERE/sharper_test.c" -o "$W/sharper_test_san"
"$W/sharper_test_san"
"$W/refresh_test_san"
gcc "${CFLAGS[@]}" "${SAN[@]}" -DMANIC_VK_PRESENT_TIMES "${INC[@]}" "$HERE/vk_present_test.c" "$RTH" -lpthread -o "$W/vk_present_test_san"
"$W/vk_present_test_san"
echo "== TSan (the lock around the frame times)"
gcc "${CFLAGS[@]}" -O1 -g -fsanitize=thread -DMANIC_VK_PRESENT_TIMES "${INC[@]}" "$HERE/vk_present_test.c" "$RTH" -lpthread -o "$W/vk_present_test_tsan"
"$W/vk_present_test_tsan"

echo "OK: 120 Hz option tests passed"
