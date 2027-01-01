#!/bin/bash
# Tests for the game log's timing line (Linux, needs gcc and clang), on code extracted here (not
# copied) from the RetroArch fork, Dependencies/Libretro:
#  - runloop.c: manic_timing_* and manic_game_log_timing, a game log line every 5 s on where the
#    frames' time goes (the core's run, the video driver's frame, the sound driver's write) and
#    how the sound does (how full its buffer is, underruns), with the phone's thermal state;
#  - audio/drivers/coreaudio3.m (the Mac's sound driver, not in the iPhone app): its ring buffer, whose playback reports
#    underruns and now plays silence after one (it left old sound in place), with an acquire
#    load of its length (was relaxed: a data race ThreadSanitizer reports on the old code);
#  - where the hooks sit (runloop.c, video_driver.c, audio_driver.c, coreaudio.c, coreaudio3.m,
#    ui_cocoatouch.m) and that audio_driver.c still compiles (syntax check, gcc and clang).
# Built with gcc and clang (strict warnings), run under AddressSanitizer + UBSan, and with
# ThreadSanitizer when it works on this machine (gcc's runtime).
# usage: CoreSource/tests/timing/run.sh [workdir]
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
LR="$ROOT/Dependencies/Libretro"
W="${1:-/tmp/timing-test}"
mkdir -p "$W/old"
fail() { echo "FAIL: $*"; exit 1; }
FLAGS=(-std=gnu99 -Wall -Wextra -Werror -Wshadow -Werror=implicit-function-declaration
       -Wno-unused-function -Wno-sign-compare)

# $1 = runloop.c, $2 = coreaudio3.m, $3 = output dir
extract() {
    # runloop.c: from the block's comment to the end of manic_game_log_timing
    awk '/^\/\* Manic QoL build: where the frames. time goes and how the sound is doing, a game log line/ {p=1}
         p {print}
         p && /^void manic_game_log_timing\(int thermal_state, bool low_power\)$/ {t=1}
         p && t && /^}$/ {exit}' "$1" > "$3/timing.inc"
    # coreaudio3.m: the ring buffer, up to the driver's class (its #pragma marks left out)
    awk '/^#pragma mark - ringbuffer$/ {p=1; next}
         /^#pragma mark - CoreAudio3$/ {exit}
         p {print}' "$2" > "$3/ringbuffer.inc"
}

echo "== extract the code"
extract "$LR/runloop.c" "$LR/audio/drivers/coreaudio3.m" "$W"
grep -q "^void manic_game_log_timing(int thermal_state, bool low_power)$" "$W/timing.inc" \
    && [ "$(tail -n 1 "$W/timing.inc")" = "}" ] || fail "couldn't find the timing block in runloop.c"
grep -q "^static void rb_read_data(ringbuffer_h r,$" "$W/ringbuffer.inc" || fail "couldn't find the ring buffer in coreaudio3.m"
echo "ok"

echo "== where the hooks sit"
RL="$LR/runloop.c"
# the core's run is timed around core_run() in runloop_iterate (its start taken before the
# video driver turns core_run_time into a duration)
awk '/retro_time_t manic_core_start     = runloop_st->core_run_time;/ {s=NR}
     /^         core_run\(\);$/ && s && !c {c=NR}
     /^      manic_timing_core\(cpu_features_get_time_usec\(\) - manic_core_start\);$/ && c {t=NR}
     END {exit !(s && c && t == c + 1)}' "$RL" || fail "runloop_iterate doesn't time core_run()"
awk '/^   runloop_st->core_run_time = cpu_features_get_time_usec\(\);$/ {a=NR}
     /retro_time_t manic_core_start     = runloop_st->core_run_time;/ {b=NR}
     END {exit !(a && b && b > a && b - a <= 6)}' "$RL" || fail "manic_core_start isn't taken right after core_run_time is set"
# the video driver's frame
awk '/retro_time_t manic_frame_start = cpu_features_get_time_usec\(\);/ {s=NR}
     /if \(video_st->current_video->frame\($/ && s && !f {f=NR}
     /manic_timing_video\(cpu_features_get_time_usec\(\) - manic_frame_start\);/ && f {t=NR}
     END {exit !(s && f && t && f - s <= 2 && t - f <= 16)}' "$LR/gfx/video_driver.c" \
    || fail "video_driver_frame doesn't time the video driver's frame"
# the sound driver's write, with the buffer read before it
awk '/manic_start               = cpu_features_get_time_usec\(\);/ {s=NR}
     /audio_st->current_audio->write\(audio_st->context_audio_data,$/ && s && !w {w=NR}
     /manic_timing_audio\(cpu_features_get_time_usec\(\) - manic_start,$/ && w {t=NR}
     END {exit !(s && w == s + 1 && t == w + 2)}' "$LR/audio/audio_driver.c" \
    || fail "audio_driver_flush doesn't time the sound driver's write"
# the sound drivers' underruns
awk '/^static void rb_read_data\(ringbuffer_h r,$/ {p=1} p && /manic_timing_audio_underrun\(\(unsigned\)\(need\/2\)\);/ {h=1}
     p && /continue;/ {c=1} p && /^}$/ {exit} END {exit !(h && !c)}' "$LR/audio/drivers/coreaudio3.m" \
    || fail "coreaudio3.m's playback doesn't report underruns (or still has its continue)"
grep -q "return atomic_load_explicit(&r->len, memory_order_acquire);" "$LR/audio/drivers/coreaudio3.m" \
    || fail "coreaudio3.m's rb_len isn't an acquire load"
awk '/if \(FIFO_READ_AVAIL\(dev->buffer\) < write_avail\)/ {p=1} p && /manic_timing_audio_underrun\(\(unsigned\)number_frames\);/ {h=1}
     p && /return noErr;/ {exit} END {exit !h}' "$LR/audio/drivers/coreaudio.c" \
    || fail "coreaudio.c's playback doesn't report underruns"
grep -qxF "void manic_timing_audio_underrun(unsigned missing_frames);" "$LR/audio/audio_driver.h" \
    || fail "audio_driver.h doesn't declare manic_timing_audio_underrun"
for d in "void manic_timing_core(int64_t us);" "void manic_timing_video(int64_t us);" \
         "void manic_timing_audio(int64_t us, size_t free_bytes, size_t size_bytes);" \
         "bool manic_game_log_timing_due(void);" "void manic_game_log_timing(int thermal_state, bool low_power);" \
         "void manic_timing_reset(void);"; do
    grep -qxF "$d" "$LR/runloop.h" || fail "runloop.h doesn't declare: $d"
done
# the frontend: the line after the status line, a start-over when the draw observer starts,
# and fast-forward's changes in the log
UI="$LR/ui/drivers/ui_cocoatouch.m"
awk '/^   manic_game_log_heartbeat\(ret\);/ {h=NR} /^   if \(manic_game_log_timing_due\(\)\)/ {d=NR}
     /manic_game_log_timing\(\(int\)process.thermalState, process.isLowPowerModeEnabled\);/ {t=NR}
     END {exit !(h && d == h + 1 && t == d + 3)}' "$UI" || fail "the draw observer doesn't write the timing line after the status line"
awk '/^void rarch_start_draw_observer\(void\)$/ {p=1} p && /manic_timing_reset\(\);/ {r=1} p && /^}$/ {exit} END {exit !r}' "$UI" \
    || fail "rarch_start_draw_observer doesn't start the timing over"
awk '/^- \(void\)fastForward:\(float\)rate \{$/ {p=1} p && /manic_game_log\("Frontend", "fast-forward off"\);/ {o=1}
     p && /manic_game_log\("Frontend", "fast-forward at %.2fx", \(double\)rate\);/ {a=1} p && /^}$/ {exit} END {exit !(o && a)}' "$UI" \
    || fail "fastForward: doesn't log its changes"
echo "ok"

echo "== audio_driver.c still compiles (syntax check)"
for cc in gcc clang; do
    (cd "$LR" && "$cc" -fsyntax-only -std=gnu99 -w -I. -Ilibretro-common/include -Ideps \
        -DHAVE_THREADS -DHAVE_DYNAMIC -DRARCH_INTERNAL -DHAVE_CONFIGFILE -DHAVE_MENU -DHAVE_AUDIOMIXER \
        -DHAVE_DSP_FILTER -DHAVE_REWIND -Werror=implicit-function-declaration audio/audio_driver.c) \
        || fail "audio_driver.c doesn't compile with $cc"
done
echo "ok"

echo "== the line and the ring buffer"
INC=(-I"$W")
gcc "${FLAGS[@]}" -O2 "${INC[@]}" "$HERE/timing_test.c" -o "$W/timing_test" -lpthread
clang "${FLAGS[@]}" -O2 "${INC[@]}" "$HERE/timing_test.c" -o "$W/timing_test_clang" -lpthread
gcc "${FLAGS[@]}" -O1 -g -fsanitize=address,undefined -fno-sanitize-recover=all "${INC[@]}" \
    "$HERE/timing_test.c" -o "$W/timing_test_asan" -lpthread
"$W/timing_test"
"$W/timing_test_clang" > "$W/clang.log" || { cat "$W/clang.log"; fail "the clang build"; }
"$W/timing_test_asan" > "$W/asan.log" 2>&1 || { cat "$W/asan.log"; fail "under AddressSanitizer + UBSan"; }
echo "(same results built with clang, and clean with AddressSanitizer + UBSan)"

echo "== threads under ThreadSanitizer"
if gcc "${FLAGS[@]}" -O1 -g -fsanitize=thread "${INC[@]}" "$HERE/timing_test.c" -o "$W/timing_test_tsan" -lpthread 2>/dev/null \
        && "$W/timing_test_tsan" threads-only > "$W/tsan.log" 2>&1; then
    tail -n 2 "$W/tsan.log"
    # the ring buffer before this build (relaxed length): ThreadSanitizer finds the race
    git -C "$ROOT" show 84c01d8f:Dependencies/Libretro/audio/drivers/coreaudio3.m > "$W/old/coreaudio3.m"
    cp "$W/timing.inc" "$W/old/timing.inc"
    awk '/^#pragma mark - ringbuffer$/ {p=1; next} /^#pragma mark - CoreAudio3$/ {exit} p {print}' \
        "$W/old/coreaudio3.m" > "$W/old/ringbuffer.inc"
    grep -q "memory_order_relaxed" "$W/old/ringbuffer.inc" || fail "the old ring buffer isn't the relaxed one"
    gcc "${FLAGS[@]}" -O1 -g -fsanitize=thread -I"$W/old" "$HERE/timing_test.c" -o "$W/timing_test_tsan_old" -lpthread
    if "$W/timing_test_tsan_old" threads-only > "$W/tsan_old.log" 2>&1; then
        fail "ThreadSanitizer found nothing in the old ring buffer (relaxed length)"
    fi
    grep -q "WARNING: ThreadSanitizer: data race" "$W/tsan_old.log" || { tail -n 20 "$W/tsan_old.log"; fail "the old ring buffer failed some other way"; }
    echo "(the old ring buffer, with its relaxed length: ThreadSanitizer reports a data race, as expected)"
else
    [ -f "$W/tsan.log" ] && grep -q "ThreadSanitizer" "$W/tsan.log" && { cat "$W/tsan.log"; fail "ThreadSanitizer found a problem"; }
    echo "(ThreadSanitizer doesn't run on this machine; the threads case ran under ASan above)"
fi
echo "ALL TIMING TESTS PASSED"
