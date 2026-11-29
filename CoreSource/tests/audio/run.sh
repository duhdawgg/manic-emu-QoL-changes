#!/bin/bash
# Fast-forward audio test: builds the fast-forward block of RetroArch's audio_driver_flush()
# (Dependencies/Libretro/audio/audio_driver.c) into ff_audio_test.c and runs its scenarios.
# Needs: gcc. usage: CoreSource/tests/audio/run.sh [workdir]
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
W="${1:-/tmp/ff-audio-test}"
mkdir -p "$W"
awk '/^   if \(is_fastforward && config_get_ptr\(\)->bools.audio_fastforward_speedup\)/ {p=1}
     p {print}
     p && /the next fast-forward starts over/ {exit}' \
    "$ROOT/Dependencies/Libretro/audio/audio_driver.c" > "$W/ff_block.inc"
[ "$(wc -l < "$W/ff_block.inc")" -gt 20 ] || { echo "FAIL: couldn't find the fast-forward block"; exit 1; }
gcc -std=c99 -Wall -Wextra -Werror -O2 -I"$W" "$HERE/ff_audio_test.c" -o "$W/ff_audio_test" -lm
"$W/ff_audio_test"
