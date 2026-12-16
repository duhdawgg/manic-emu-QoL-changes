#!/bin/bash
# Fast-forward audio tests (Linux, needs gcc):
#  - stretch_test.c: the time-stretcher (Dependencies/Libretro/audio/audio_ff_stretch.h)
#    on its own: pitch, length, clicks, switching, memory safety (also run with
#    AddressSanitizer and UBSan).
#  - ff_audio_test.c: the fast-forward block of RetroArch's audio_driver_flush()
#    (Dependencies/Libretro/audio/audio_driver.c, extracted here) with the stretcher,
#    in scenarios through a model of the output buffer: no dropped audio, no gaps, and
#    the buffer about half full when fast-forward ends.
# usage: CoreSource/tests/audio/run.sh [workdir]
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
W="${1:-/tmp/ff-audio-test}"
mkdir -p "$W"
INC=(-I"$W" -I"$ROOT/Dependencies/Libretro" -I"$ROOT/Dependencies/Libretro/libretro-common/include")
FLAGS=(-std=c99 -Wall -Wextra -Werror -Wshadow -Werror=implicit-function-declaration)

# The block runs from the fast-forward "if" to the end of its "else".
awk '/^   if \(is_fastforward && config_get_ptr\(\)->bools.audio_fastforward_speedup\)/ {p=1}
     p {print}
     p && /the next fast-forward starts over/ {m=1}
     m && /^   }$/ {exit}' \
    "$ROOT/Dependencies/Libretro/audio/audio_driver.c" > "$W/ff_block.inc"
[ "$(wc -l < "$W/ff_block.inc")" -gt 30 ] && grep -q "audio_ff_stretch_end" "$W/ff_block.inc" \
    || { echo "FAIL: couldn't find the fast-forward block"; exit 1; }

# The stretcher must also be clean C89 (RetroArch's style) under strict warnings.
printf '#include "audio/audio_ff_stretch.h"\nint use(const float *in, size_t n) { struct audio_ff_stretch *s = audio_ff_stretch_new(); const float *o; int ok = audio_ff_stretch_process(s, 32768u, 3.0, in, n); o = audio_ff_stretch_end(s, in, n); audio_ff_stretch_free(s); return ok && o != 0; }\n' > "$W/header_check.c"
gcc -std=c89 -pedantic -Wall -Wextra -Werror -Wshadow -Wconversion -Wdeclaration-after-statement \
    "${INC[@]}" -c "$W/header_check.c" -o "$W/header_check.o"

gcc "${FLAGS[@]}" -O2 "${INC[@]}" "$HERE/stretch_test.c" -o "$W/stretch_test" -lm
gcc "${FLAGS[@]}" -O1 -g -fsanitize=address,undefined -fno-sanitize-recover=all \
    "${INC[@]}" "$HERE/stretch_test.c" -o "$W/stretch_test_asan" -lm
gcc "${FLAGS[@]}" -O2 "${INC[@]}" "$HERE/ff_audio_test.c" -o "$W/ff_audio_test" -lm
gcc "${FLAGS[@]}" -O1 -g -fsanitize=address,undefined -fno-sanitize-recover=all \
    "${INC[@]}" "$HERE/ff_audio_test.c" -o "$W/ff_audio_test_asan" -lm

echo "== time-stretcher"
"$W/stretch_test"
echo "== time-stretcher, with AddressSanitizer + UBSan"
"$W/stretch_test_asan" > "$W/stretch_asan.log" 2>&1 || { cat "$W/stretch_asan.log"; exit 1; }
tail -1 "$W/stretch_asan.log"
echo "== fast-forward block in the audio path"
"$W/ff_audio_test"
"$W/ff_audio_test_asan" > "$W/ff_asan.log" 2>&1 || { cat "$W/ff_asan.log"; exit 1; }
echo "(also clean with AddressSanitizer + UBSan)"
