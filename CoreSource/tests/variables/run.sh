#!/bin/bash
# GET_VARIABLE's copies of the values the app hands cores (runloop.c manic_variable_copy):
# freed when the same key is asked for again. Built with gcc and clang; run under ASan +
# LeakSanitizer (gcc), which fails on any leak. Also checks every value the app hands out goes
# through it. usage: CoreSource/tests/variables/run.sh [workdir]
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
RL="$ROOT/Dependencies/Libretro/runloop.c"
W="${1:-/tmp/variables-test}"
mkdir -p "$W"
awk '/^static char \*manic_variable_copies\[6\];$/ {p=1} p {print} p && /^}$/ {exit}' "$RL" > "$W/copy_block.inc"
grep -q "^static const char \*manic_variable_copy(char \*\*slot, const char \*value)$" "$W/copy_block.inc" \
    || { echo "FAIL: couldn't find manic_variable_copy in runloop.c"; exit 1; }
awk '/case RETRO_ENVIRONMENT_GET_VARIABLE:/ {p=1} p && /var->value = strdup\(/ {bad=1} p && /core_option_manager_get_idx/ {exit} END {exit bad}' "$RL" \
    || { echo "FAIL: GET_VARIABLE still strdups a value"; exit 1; }
n=$(awk '/case RETRO_ENVIRONMENT_GET_VARIABLE:/ {p=1} p && /manic_variable_copy\(&manic_variable_copies\[[0-5]\], g_/ {c++} p && /core_option_manager_get_idx/ {print c; exit}' "$RL")
[ "$n" = 6 ] || { echo "FAIL: expected 6 values through manic_variable_copy, got $n"; exit 1; }
F=(-std=c99 -Wall -Wextra -Werror -D_GNU_SOURCE -I"$W")
for cc in gcc clang; do $cc "${F[@]}" -O2 "$HERE/variables_test.c" -o "$W/t_$cc"; "$W/t_$cc"; done
gcc "${F[@]}" -O1 -g -fsanitize=address,undefined -fno-sanitize-recover=all "$HERE/variables_test.c" -o "$W/t_san"
ASAN_OPTIONS=detect_leaks=1 "$W/t_san"
echo "OK: GET_VARIABLE copy tests passed"
