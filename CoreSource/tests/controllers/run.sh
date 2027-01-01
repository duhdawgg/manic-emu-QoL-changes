#!/bin/bash
# Controllers (Linux): the app's own code, on stand-ins for iOS.
#  - Swift (DeltaCore's controller classes, its EmulatorCore, the 3DS buttons, PlayViewController's letting go): buttons and
#    sticks reach the game, also when a stick goes straight to the other side, the controller is taken off in the middle of
#    a press or pressed while it connects, comes twice, comes with a keyboard, or is held while a game closes. The code from
#    before these fixes must fail in the same places. Needs a Swift toolchain (SWIFTC=/path/to/swiftc).
#  - C and Objective-C: vibration, a game starts with nothing pressed, and the types of the whole file (manic_joypad.m); the
#    motion sensors of the phone and the controller (cocoa_input.m). Needs clang, gcc and libobjc.
# usage: CoreSource/tests/controllers/run.sh [workdir]   (BEFORE=<git rev> for the "before" code)   (half a minute)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../../.." && pwd)"; LR="$ROOT/Dependencies/Libretro"
W="${1:-/tmp/controllers-test}"; rm -rf "$W"; mkdir -p "$W/now" "$W/before" "$W/before-src" "$W/c"
BEFORE="${BEFORE:-52d0c3ad}" # the last commit without the fixes
fail() { echo "FAIL: $*"; exit 1; }
JOY=Dependencies/Libretro/input/drivers_joypad/manic_joypad.m

echo "== the emulator's side: vibration, buttons"
clang -fsyntax-only -x objective-c -std=gnu11 -fobjc-arc -fblocks -fobjc-exceptions -fobjc-runtime=ios-15.0 -Wall -Wextra -Werror \
    -Wno-objc-root-class -Wno-unused-parameter -Wno-sign-compare -DIOS -DTARGET_OS_IOS=1 -DHAVE_COREMOTION -DHAVE_MENU \
    -I"$HERE/apple" -I"$LR/libretro-common/include" -I"$LR" -I"$LR/deps" "$ROOT/$JOY" || fail "types in manic_joypad.m"
for f in manic_input_release_all manic_input_button_event manic_input_analog_event; do
    awk -v s="void $f(" 'index($0, s) == 1 {p=1} p {print} p && /^}$/ {exit}' "$ROOT/$JOY" > "$W/c/one"; [ -s "$W/c/one" ] || fail "no $f"; cat "$W/c/one"
done > "$W/c/joypad.inc"
git -C "$ROOT" show "$BEFORE:$JOY" | awk '/^static bool manic_should_ignore_rumble\(/ {p=1} p {print} p && /^}$/ {exit}' \
    | sed -e 's/@available(iOS 13.0, \*)/true/' -e 's/enum retro_rumble_effect type/unsigned type/' > "$W/c/old_rumble.inc"
grep -q timeDiff "$W/c/old_rumble.inc" || fail "the old decision isn't in $BEFORE"
gcc -O1 -g -std=gnu99 -Wall -Wextra -Werror -fsanitize=address,undefined -fno-sanitize-recover=all -I"$W/c" -I"$LR" -I"$LR/libretro-common/include" \
    "$HERE/joypad_test.c" -o "$W/c/test"
"$W/c/test" || fail "the test above"
awk '/^- \(void\)startWithCustomSaveDir:/ {p=1} p && /manic_input_release_all\(\);/ {r=NR} p && /rarch_main\(argc, argv, NULL\);/ {exit !(r && r < NR)}' \
    "$LR/ui/drivers/ui_cocoatouch.m" || fail "a game starts without manic_input_release_all"

echo "== motion sensors"
motion() { # $1 = now or before, stdin = cocoa_input.m: the functions for the sensors
    awk '/^static uint64_t g_input_sensor_enable/ {p=1} /^#if TARGET_OS_IOS/ && p {p=0} p; /^bool input_get_sensor_enable/,/^}/' \
        | sed -E 's/@available\([^)]*\)/true/; s/^API_AVAILABLE\(.*\)$//' > "$W/$1/motion.inc"
    grep -q cocoa_input_get_sensor_input "$W/$1/motion.inc" && grep -q "^bool input_get_sensor_enable" "$W/$1/motion.inc" || fail "the sensor functions aren't in cocoa_input.m"
    clang -fobjc-runtime=gcc -O1 -g -Wall -Wextra -Werror -Wno-objc-root-class -Wno-unused-parameter -Wno-sign-compare -I"$W/$1" -I"$LR" -I"$LR/libretro-common/include" "${@:2}" \
        "$HERE/motion_test.m" -o "$W/$1/motion" -lobjc -lm
}
motion now < "$LR/input/drivers/cocoa_input.m" && "$W/now/motion" || fail "the test above"
git -C "$ROOT" show "$BEFORE:Dependencies/Libretro/input/drivers/cocoa_input.m" | motion before -DBEFORE
if "$W/before/motion" > "$W/before/out"; then fail "the code before passes too, so this proves nothing"; fi
echo "   before: $(grep -m1 Taco "$W/before/out")"
awk '/^- \(void\)stop \{/ {p=1} p && /main_exit\(NULL\);/ {m=NR} p && /manic_motion_stop\(\);/ {exit !(m && m < NR)}' "$LR/ui/drivers/ui_cocoatouch.m" || fail "the sensors stay on after a game"

echo "== the app's side"
SWIFTC="${SWIFTC:-$(command -v swiftc || true)}"; [ -n "$SWIFTC" ] || fail "no swiftc (set SWIFTC)"
git -C "$ROOT" archive "$BEFORE" Dependencies/DeltaCore/DeltaCore ManicEmu/ManicEmu/Sources/Business/Play ManicEmu/ManicEmu/Sources/Tools/Cores | tar xf - -C "$W/before-src"
build() { # $1 = now or before, $2 = its source
    python3 -I "$HERE/prepare.py" "$2" "$W/$1"
    "$SWIFTC" -swift-version 5 -parse-as-library -Onone -g "$W/$1"/*.swift "$HERE/apple.swift" "$HERE/controllers_test.swift" -o "$W/$1/test" > "$W/$1/log" 2>&1 \
        || { grep error: "$W/$1/log"; return 1; }
}
build now "$ROOT" & a=$!; build before "$W/before-src" & b=$!
wait $a || fail "can't build it"; wait $b || fail "can't build the code before"
export SYSTEM_CORE="$ROOT/System.core" SWIFT_BACKTRACE=enable=no
timeout 120 "$W/now/test" || fail "the test above"
echo "== the code before ($BEFORE) must fail in these"
for t in "a stick that goes straight to the other side" "taken off in the middle of a press" "pressed while it connects" "the same controller reported twice" \
         "player numbers" "the game's window isn't active (yet)" "a game closes with the stick and a button held"; do
    if (timeout 60 "$W/before/test" "$t") > "$W/before/out" 2>&1; then fail "'$t' passes there too, so it proves nothing"; fi
    echo "   $t: $(grep -m1 -oE "FAILED|Fatal error: [^0]*" "$W/before/out" | head -1)"
done 2> /dev/null
echo "ALL CONTROLLER TESTS PASSED"
