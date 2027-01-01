#!/bin/bash
# Tests for the sound and the microphone when iOS stops them without a word (Linux, needs gcc and clang), on the real files
# of the RetroArch fork, Dependencies/Libretro, with a small stand-in for iOS (fake_ios.h):
#  - mic_test.c: audio/microphone_driver.c with audio/drivers_microphone/coreaudio_mic.m (its few Objective-C calls turned
#    into C here; clang checks the file as it is). In simulated time: DS and 3DS reading for a minute at several rates (no
#    missing samples, no breaks), iOS taking the microphone away (a read must always come back: the code of build 374
#    never does, which is checked too), the background, a call that goes on, the core switching it off, a long pause,
#    callbacks bigger than the buffer, a microphone that doesn't open, and 60 random runs.
#  - sound_test.c: audio/drivers/coreaudio.c with a playback thread in real time: normal playing, iOS stopping the sound
#    (only the first frame waits, build 374 waits 0.3 s for every one), starting again, a call, stop and start; and
#    audio_driver.c's audio_driver_start after a start that failed.
#  - where the frontend (ui_cocoatouch.m) starts them again, and its handleAudioSessionRouteChange (the speaker instead of
#    the earpiece; only its types are checked).
# Run under AddressSanitizer + UBSan, sound_test.c also under ThreadSanitizer when it works on this machine.
# usage: CoreSource/tests/sound/run.sh [workdir]   (BEFORE=<git rev> for the "before" code)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
LR="$ROOT/Dependencies/Libretro"
W="${1:-/tmp/sound-test}"
BEFORE="${BEFORE:-f357f986}" # build 374
fail() { echo "FAIL: $*"; exit 1; }
rm -rf "$W/ios" "$W/now" "$W/before"
mkdir -p "$W/now" "$W/before"
for h in AudioToolbox/AudioToolbox AVFoundation/AVFoundation AudioUnit/AudioUnit AudioUnit/AUComponent CoreAudio/CoreAudioTypes \
         AvailabilityMacros TargetConditionals; do
    mkdir -p "$W/ios/$(dirname "$h")"
    echo '#include "fake_ios.h"' > "$W/ios/$h.h"
done
INC=(-I"$W/ios" -I"$HERE" -I"$LR" -I"$LR/audio" -I"$LR/audio/drivers" -I"$LR/libretro-common/include")
# (in the app these files are compiled as one with others, griffin_objc.m, which have configuration.h)
DEFS=(-DHAVE_COREAUDIO -DHAVE_MICROPHONE -DHAVE_THREADS -DRARCH_INTERNAL -DHAVE_CONFIGFILE -DIOS -DTARGET_OS_IPHONE=1 -include "$LR/configuration.h")
WARN=(-std=gnu99 -Wall -Wextra -Wno-unused-parameter -Wno-sign-compare -Wno-missing-field-initializers)
ASAN=(-g -O1 -fsanitize=address,undefined -fno-sanitize-recover=all)
LC="$LR/libretro-common"
COMMON=("$LC/queues/fifo_queue.c" "$LC/memmap/memalign.c" "$LC/audio/resampler/audio_resampler.c"
        "$LC/audio/resampler/drivers/sinc_resampler.c" "$LC/audio/resampler/drivers/nearest_resampler.c"
        "$LC/audio/conversion/float_to_s16.c" "$LC/audio/conversion/s16_to_float.c" "$LC/audio/conversion/mono_to_stereo_float.c"
        "$LC/audio/conversion/stereo_to_mono_float.c" "$LC/compat/compat_strl.c" "$LC/string/stdstring.c" "$LC/encodings/encoding_utf.c")

# coreaudio_mic.m in C: $1 = the file, $2 = the result
to_c() {
    sed -E -e 's/\[\[AVAudioSession sharedInstance\] setCategory:([A-Za-z]+) withOptions:options error:([&a-z]+)\]/ios_set_category(\1, options, \2)/' \
        -e 's/\[audioSession setCategory:([A-Za-z]+) withOptions:(.*) error:&error\]/ios_set_category(\1, \2, \&error)/' \
        -e 's/\[audioSession setPreferredSampleRate:rate error:&error\]/ios_set_rate(rate, \&error)/' \
        -e 's/\[audioSession sampleRate\]/ios_rate()/' \
        -e 's/\[\[error localizedDescription\] UTF8String\]/ios_error_text(error)/' \
        -e 's/\[\[AVAudioSession sharedInstance\]\.category isEqualToString:([A-Za-z]+)\]/ios_category_is(\1)/' \
        -e '/AVAudioSession \*audioSession = \[AVAudioSession sharedInstance\];/d' \
        -e 's/^#import/#include/' -e 's/error:nil/error:NULL/' -e 's/, nil\)/, NULL)/' "$1" > "$2"
    ! grep -nE '\[[A-Za-z]+ [a-z]|\[\[' "$2" || fail "an Objective-C call in $1 that this test doesn't know"
}

echo "== the iPhone microphone driver as it is (clang's type check)"
clang -fsyntax-only -x objective-c -Wall -Wextra -Wno-unused-parameter -Wno-sign-compare -Wno-macro-redefined -Werror "${INC[@]}" \
    -I"$LR/audio/drivers_microphone" "${DEFS[@]}" "$LR/audio/drivers_microphone/coreaudio_mic.m"
echo "ok"

echo "== the microphone"
to_c "$LR/audio/drivers_microphone/coreaudio_mic.m" "$W/now/coreaudio_mic.c"
gcc "${WARN[@]}" "${ASAN[@]}" "${INC[@]}" -I"$LR/audio/drivers_microphone" "${DEFS[@]}" "$HERE/mic_test.c" "$LR/audio/microphone_driver.c" \
    "$W/now/coreaudio_mic.c" "${COMMON[@]}" -lm -o "$W/mic_test"
"$W/mic_test" || fail "microphone"

if git -C "$ROOT" cat-file -e "$BEFORE^{commit}" 2>/dev/null; then
    echo "== the same on the code before ($BEFORE): it must hang there"
    git -C "$ROOT" show "$BEFORE:Dependencies/Libretro/audio/microphone_driver.c" > "$W/before/microphone_driver.c"
    git -C "$ROOT" show "$BEFORE:Dependencies/Libretro/audio/drivers_microphone/coreaudio_mic.m" > "$W/before/coreaudio_mic.m"
    to_c "$W/before/coreaudio_mic.m" "$W/before/coreaudio_mic.c"
    gcc -w -std=gnu99 -O1 -g "${INC[@]}" -I"$LR/audio/drivers_microphone" "${DEFS[@]}" "$HERE/mic_test.c" "$W/before/microphone_driver.c" \
        "$W/before/coreaudio_mic.c" "${COMMON[@]}" -lm -o "$W/mic_test_before"
    code=0; "$W/mic_test_before" taken || code=$?
    [ $code = 3 ] || fail "the code before doesn't hang ($code), so this test shows nothing"
    echo "ok"
else
    echo "(the code before, $BEFORE, isn't in this clone: not compared)"
fi

echo "== the sound"
awk '/^bool audio_driver_start\(bool is_shutdown\)$/ {p=1} p {print} p && /^}$/ {exit}' "$LR/audio/audio_driver.c" > "$W/now/audio_start.inc"
grep -q "manic_start_failed" "$W/now/audio_start.inc" || fail "couldn't find audio_driver_start in audio_driver.c"
SOUND=("$HERE/sound_test.c" "$LC/rthreads/rthreads.c" "$LC/queues/fifo_queue.c" -lpthread -lm)
gcc "${WARN[@]}" "${ASAN[@]}" "${INC[@]}" -I"$W/now" "${DEFS[@]}" "$LR/audio/drivers/coreaudio.c" "${SOUND[@]}" -o "$W/sound_test"
"$W/sound_test" || fail "sound"
if gcc "${WARN[@]}" -O1 -g -fsanitize=thread "${INC[@]}" -I"$W/now" "${DEFS[@]}" "$LR/audio/drivers/coreaudio.c" "${SOUND[@]}" \
      -o "$W/sound_test_tsan" 2>/dev/null && setarch -R "$W/sound_test_tsan" stopped > /dev/null 2>&1; then
    echo "== the same under ThreadSanitizer"
    TSAN_OPTIONS=halt_on_error=1 setarch -R "$W/sound_test_tsan" || fail "sound under ThreadSanitizer"
else
    echo "(ThreadSanitizer doesn't work here: left out)"
fi
if [ -f "$W/before/microphone_driver.c" ]; then
    echo "== the code before: every frame waits once iOS has stopped the sound"
    git -C "$ROOT" show "$BEFORE:Dependencies/Libretro/audio/drivers/coreaudio.c" > "$W/before/coreaudio.c"
    gcc -w -std=gnu99 -O1 -g -DNO_START_TEST "${INC[@]}" "${DEFS[@]}" "$W/before/coreaudio.c" "${SOUND[@]}" -o "$W/sound_test_before"
    "$W/sound_test_before" stopped | tee "$W/before/times" | tr '\n' ' '; echo
    awk '$1 < 250 {bad=1} END {exit bad || NR != 5}' "$W/before/times" || fail "the code before doesn't wait, so this test shows nothing"
    "$W/sound_test" stopped | tee "$W/now/times" | tr '\n' ' '; echo "(now)"
    awk '$1 > 50 {bad=1} END {exit bad || NR != 5}' "$W/now/times" || fail "frames still wait"
fi

echo "== where they're started again"
M="$LR/ui/drivers/ui_cocoatouch.m"
awk '/^- \(void\)resume \{$/ {p=1} p {print} p && /^}$/ {exit}' "$M" > "$W/now/resume.txt"
awk '/command_event\(CMD_EVENT_UNPAUSE, NULL\);/ {u=NR} /^        audio_driver_start\(false\);$/ {a=NR} /^    microphone_driver_start\(\);/ {m=NR}
     /^    if \(needToLoadStatePath\) \{$/ {l=NR} END {exit !(u && a > u && m > a && l > m)}' "$W/now/resume.txt" \
    || fail "resume doesn't start the sound and the microphone"
grep -B1 "^        audio_driver_start(false);$" "$W/now/resume.txt" | grep -q "if (audio_state_get_ptr()->context_audio_data)" \
    || fail "resume starts the sound without checking that there is some"
awk '/^- \(void\)handleAudioSessionInterruption:/ {p=1} p {print} p && /^}$/ {exit}' "$M" > "$W/now/interruption.txt"
awk '/AVAudioSessionInterruptionTypeEnded/ {e=NR} /audio_driver_start\(false\);/ {a=NR} /UIApplicationStateBackground/ {b=NR}
     /microphone_driver_start\(\);/ {m=NR} END {exit !(e && a > e && b > a && m == b + 1)}' "$W/now/interruption.txt" \
    || fail "the end of a call doesn't start them"
awk '/^static bool audio_driver_deinit_internal\(bool audio_enable\)$/ {p=1} p && /manic_start_failed += false;/ {ok=1} p && /^}$/ {exit} END {exit !ok}' \
    "$LR/audio/audio_driver.c" || fail "manic_start_failed isn't cleared with the driver"
awk '/^- \(void\)handleAudioSessionRouteChange:/ {p=1} p {print} p && /^}$/ {exit}' "$M" > "$W/now/route.inc"
clang -fsyntax-only -fblocks -x objective-c -Wall -Wextra -Wno-unused-parameter -Werror -I"$W/now" "${INC[@]}" "$HERE/route_check.m"
[ "$(grep -c "addObserver:self selector:@selector(handleAudioSessionRouteChange:)" "$M")" = 1 ] \
    && [ "$(grep -c "removeObserver:self name:AVAudioSessionRouteChangeNotification" "$M")" = 1 ] || fail "the route change isn't watched"
awk '/^static BOOL LibretroInitial = false;$/ {d=NR} /^- \(void\)handleAudioSessionRouteChange:/ {m=NR} END {exit !(d && m > d)}' "$M" \
    || fail "handleAudioSessionRouteChange uses LibretroInitial before it's declared"
# this file can't be compiled here: what it calls must at least be declared (a missing one fails the build)
for h in audio/audio_driver.h audio/microphone_driver.h; do
    grep -qx "#include \"../../$h\"" "$M" || fail "ui_cocoatouch.m doesn't include $h"
done
for f in audio_driver_start audio_state_get_ptr microphone_driver_start; do
    grep -qE "^[a-z_]+ \*?$f\(" "$LR/audio/audio_driver.h" "$LR/audio/microphone_driver.h" || fail "$f isn't declared"
done
for cc in gcc clang; do
    for f in audio/audio_driver.c audio/microphone_driver.c; do
        (cd "$LR" && "$cc" -fsyntax-only -std=gnu99 -w -I. -Ilibretro-common/include -Ideps -DHAVE_THREADS -DHAVE_DYNAMIC -DRARCH_INTERNAL \
            -DHAVE_CONFIGFILE -DHAVE_MENU -DHAVE_AUDIOMIXER -DHAVE_DSP_FILTER -DHAVE_REWIND -DHAVE_MICROPHONE -DHAVE_NETWORKING \
            -Werror=implicit-function-declaration "$f") || fail "$f doesn't compile with $cc"
    done
done
echo "ok"
echo "ALL SOUND TESTS PASSED"
