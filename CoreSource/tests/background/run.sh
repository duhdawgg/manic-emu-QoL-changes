#!/bin/bash
# Nothing may draw while the app is in the background (Linux, needs gcc and clang; gfx/manic_background.h says why):
#  - the real frame loop, pause, resume and setShaderWith: (ui_cocoatouch.m, turned into C here) and
#    video_driver_cached_frame (video_driver.c), on a pretend iOS whose GPU is gone for good after its first use in the
#    background: leaving, menus that finish closing, states that finish loading, online games, looks, and 20,000
#    random games of it. The code before the fix must lose the picture there;
#  - manic_app_in_background's types, and that the snapshot, the saved state of a GPU core and a reload ask it first;
#  - MoltenVK keeps the device after other GPU errors: the switch is set before its first use, and it knows it;
#  - the app (PlayViewController.swift) starts a game only while it's active.
# usage: CoreSource/tests/background/run.sh [workdir]   (BEFORE=<git rev> for the "before" code)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
LR="$ROOT/Dependencies/Libretro"
UI="$LR/ui/drivers/ui_cocoatouch.m"
VD="$LR/gfx/video_driver.c"
VKC="$LR/gfx/common/vulkan_common.c"
W="${1:-/tmp/background-test}"
BEFORE="${BEFORE:-88f3e97a}" # the last commit without the fix
mkdir -p "$W/now" "$W/before"
fail() { echo "FAIL: $*"; exit 1; }

# $1 = ui_cocoatouch.m, $2 = video_driver.c, $3 = output dir
extract() {
    local UI="$1" VD="$2" O="$3"
    : > "$O/observer.inc"
    for f in 'static void rarch_draw_observer(CFRunLoopObserverRef observer,' 'void rarch_start_draw_observer(void)' 'void rarch_stop_draw_observer(void)'; do
        awk -v s="$f" '$0 == s {p=1} p {print} p && /^}$/ {exit}' "$UI" > "$O/one.inc"
        grep -q '^}$' "$O/one.inc" || fail "couldn't find '$f'"
        sed -e '/NSProcessInfo \*process = \[NSProcessInfo processInfo\];/d' \
            -e 's/(int)process.thermalState, process.isLowPowerModeEnabled/0, false/' "$O/one.inc" >> "$O/observer.inc"
    done
    echo 'static bool set_shader(const char *path);' > "$O/methods.inc"
    grep -E '^static (BOOL hasShaderAfterResume|NSString \*_Nullable shaderAfterResume) = ' "$UI" > "$O/one.inc" || true
    for f in '- (void)pause {' '- (void)resume {' '- (BOOL)setShaderWith:(NSString *_Nullable)path {'; do
        awk -v s="$f" '$0 == s {p=1} p {print} p && /^}$/ {exit}' "$UI" > "$O/two.inc"
        grep -q '^}$' "$O/two.inc" || fail "couldn't find '$f'"
        cat "$O/two.inc" >> "$O/one.inc"
    done
    sed -e 's/^- (void)pause {$/static void game_pause(void) {/' -e 's/^- (void)resume {$/static void game_resume(void) {/' \
        -e 's/^- (BOOL)setShaderWith:.*{$/static bool set_shader(const char *path) {/' \
        -e 's/^static BOOL /static bool /' -e 's/^static NSString \*_Nullable /static const char */' \
        -e 's/\[self loadGame:self\.gamePath corePath:self\.corePath completion:nil\];/load_game();/' \
        -e 's/\[self restorePlaybackSpeedAfterDelay\];/restore_speed();/' \
        -e 's/\[self loadState:needToLoadStatePath\];/load_state(needToLoadStatePath);/' \
        -e 's/\[self setShaderWith:shaderAfterResume\];/set_shader(shaderAfterResume);/' \
        -e 's/dispatch_after(.*dispatch_get_main_queue(), \^{$/{/' -e 's/^            });$/            }/' \
        -e 's/path\.lastPathComponent\.UTF8String/path/' -e 's/path\.UTF8String/path/' \
        -e 's/\[\[NSFileManager defaultManager\] fileExistsAtPath:path\]/file_exists(path)/' \
        -e 's/\bYES\b/true/g' -e 's/\bNO\b/false/g' -e 's/\bnil\b/NULL/g' "$O/one.inc" >> "$O/methods.inc"
    ! grep -nE '\[(self|\[)|\^\{|@' "$O/methods.inc" || fail "a line above isn't translated"
    awk '/^void video_driver_cached_frame\(void\)$/ {p=1} p {print} p && /^}$/ {exit}' "$VD" > "$O/cached_frame.inc"
    grep -q 'cbs->frame_cb(' "$O/cached_frame.inc" || fail "couldn't find video_driver_cached_frame"
}
extract "$UI" "$VD" "$W/now"
git -C "$ROOT" show "$BEFORE:Dependencies/Libretro/ui/drivers/ui_cocoatouch.m" > "$W/before/ui.m"
git -C "$ROOT" show "$BEFORE:Dependencies/Libretro/gfx/video_driver.c" > "$W/before/vd.c"
extract "$W/before/ui.m" "$W/before/vd.c" "$W/before"

DEFS=(-DIOS -DHAVE_MENU -DHAVE_MICROPHONE)
WARN=(-std=gnu99 -Wall -Wextra -Werror -Wno-unused-parameter) # (the frame loop's are Apple's)
echo "== the game while the app is left and comes back"
gcc -O1 -g "${WARN[@]}" -fsanitize=address,undefined -fno-sanitize-recover=all "${DEFS[@]}" -I"$W/now" -I"$HERE" "$HERE/background_test.c" -o "$W/now/test"
"$W/now/test" || fail "the test above"
clang -O2 "${WARN[@]}" "${DEFS[@]}" -I"$W/now" -I"$HERE" "$HERE/background_test.c" -o "$W/now/test_clang"
"$W/now/test_clang" > /dev/null || fail "the same built with clang"
echo "== the same on the code before ($BEFORE): it must lose the picture"
gcc -O1 -w -std=gnu99 "${DEFS[@]}" -I"$W/before" -I"$HERE" "$HERE/background_test.c" -o "$W/before/test"
if "$W/before/test"; then fail "the code before passes too, so the test proves nothing"; else echo "ok (it does)"; fi

echo "== the rest"
awk '/^bool manic_app_in_background\(void\)$/ {p=1} p {print} p && /^}$/ {exit}' "$UI" > "$W/now/scene.inc"
grep -q "UISceneActivationStateForegroundInactive" "$W/now/scene.inc" || fail "couldn't find manic_app_in_background"
mkdir -p "$W/now/h"; cp "$LR/gfx/manic_background.h" "$W/now/h/"; printf '#include <stdbool.h>\n' > "$W/now/h/boolean.h"
clang -fsyntax-only -x objective-c -Wall -Wextra -Werror -Wno-objc-root-class -I"$W/now" -I"$W/now/h" "$HERE/scene_check.m"
# $1 = the method's first line, $2 = the check, $3 = what it must come before
first() {
    awk -v m="$1" -v a="$2" -v b="$3" 'index($0, m) == 1 {p=1} p && index($0, a) && !x {x=NR} p && index($0, b) && !y {y=NR}
        p && /^}$/ {exit} END {exit !(x && y && x < y)}' "$UI" || fail "$1: '$2' doesn't come before '$3'"
}
first '- (void)snapshot:' 'manic_app_in_background()' 'video_driver_get_viewport_info('
first '- (BOOL)saveState:' 'manic_app_in_background()' 'content_save_state('
first '- (void)reloadByKeepState:' '!manic_app_in_background()' '[self loadGame:'
grep -q '#include "../../gfx/manic_background.h"' "$UI" && grep -q '#include "manic_background.h"' "$VD" || fail "the header isn't included"
awk '/setenv\("MVK_CONFIG_RESUME_LOST_DEVICE", "1", 0\);/ {s=NR} /^   vulkan_symbol_wrapper_init\(GetInstanceProcAddr\);$/ {i=NR} END {exit !(s && i && s < i)}' "$VKC" \
    || fail "MoltenVK's switch isn't set before its first use"
grep -qa "MVK_CONFIG_RESUME_LOST_DEVICE" "$LR/pkg/apple/Frameworks/MoltenVK.xcframework/ios-arm64/MoltenVK.framework/MoltenVK" \
    || fail "this MoltenVK doesn't know MVK_CONFIG_RESUME_LOST_DEVICE"
PV="$ROOT/ManicEmu/ManicEmu/Sources/Business/Play/VIewControllers/PlayViewController.swift"
[ "$(grep -c "isConfigLoaded = true" "$PV")" = 1 ] && awk '/private func startWhenActive\(\) \{/ {p=1} p && /startWaiting = !Self.isPhoneSceneActive/ {g=NR}
    p && /isConfigLoaded = true/ {exit !(g && g < NR)}' "$PV" || fail "a game can start without startWhenActive"
echo "ok"
echo "ALL BACKGROUND TESTS PASSED"
