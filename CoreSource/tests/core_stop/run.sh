#!/bin/bash
# Tests for the RES crash fixes (Linux, needs gcc and clang), on code extracted here (not
# copied) from the RetroArch fork, Dependencies/Libretro:
#  - runloop.c: the core's last errors (manic_core_errors_*, and the blocks in libretro_log_cb
#    and RETRO_ENVIRONMENT_SET_MESSAGE_EXT that keep them), which LibretroCore.m's
#    shutdownCallback hands to the app when a core asks to shut down;
#  - runloop.c: the state helpers (core_serialize_size & co.) with no core loaded (its functions
#    cleared, as after uninit_libretro_symbols) and with one;
#  - tasks/task_save.c: content_load_state_cb gathered after the core was unloaded (the crash on
#    quit, build-94) and with a game loaded. The same test on the code before the fix (git HEAD
#    of these files, or the revision in BEFORE) must crash there, as the app did.
# Built with gcc and clang (strict warnings), run under AddressSanitizer + UBSan, and with
# ThreadSanitizer when it works on this machine (both with gcc's runtimes). runloop.c and task_save.c must also still
# compile as a whole (syntax check, gcc and clang).
# usage: CoreSource/tests/core_stop/run.sh [workdir]   (BEFORE=<git rev> for the "before" code)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
LR="$ROOT/Dependencies/Libretro"
W="${1:-/tmp/core-stop-test}"
BEFORE="${BEFORE:-8b5d7039}" # build-94's commit: the code that crashed
mkdir -p "$W/after" "$W/before"
INC=(-I"$W" -I"$LR" -I"$LR/libretro-common/include")
DEFS=(-DHAVE_THREADS -DRARCH_INTERNAL)
# (RetroArch's task callbacks don't use all their parameters)
FLAGS=(-std=gnu99 -Wall -Wextra -Werror -Wshadow -Werror=implicit-function-declaration -Wno-unused-function -Wno-unused-parameter)

# $1 = runloop.c, $2 = task_save.c, $3 = output dir
extract() {
    local RL="$1" TS="$2" O="$3"
    # runloop.c: the core's errors, from their comment to the end of manic_core_errors_take
    awk '/^\/\* Manic QoL build: the last errors the core reported, so the app can say why/ {p=1}
         p {print}
         p && /^size_t manic_core_errors_take\(/ {t=1}
         p && t && /^}$/ {exit}' "$RL" > "$O/errors_block.inc"
    # runloop.c: the block in libretro_log_cb
    awk '/^   \/\* Manic QoL build: keep the core.s errors \(see manic_core_errors_note\) \*\/$/ {p=1}
         p {print}
         p && /^   }$/ {exit}' "$RL" > "$O/log_block.inc"
    # runloop.c: the lines in RETRO_ENVIRONMENT_SET_MESSAGE_EXT
    awk '/^         \/\* Manic QoL build: keep the core.s error messages \(see manic_core_errors_note\) \*\/$/ {p=1}
         p {print; n++}
         n == 3 {exit}' "$RL" > "$O/message_block.inc"
    # runloop.c: the state helpers
    : > "$O/helpers_block.inc"
    for sig in 'bool core_get_memory(retro_ctx_memory_info_t *info)' \
               'bool core_unserialize(retro_ctx_serialize_info_t *info)' \
               'bool core_unserialize_special(retro_ctx_serialize_info_t *info)' \
               'bool core_serialize(retro_ctx_serialize_info_t *info)' \
               'bool core_serialize_special(retro_ctx_serialize_info_t *info)' \
               'size_t core_serialize_size(void)' \
               'size_t core_serialize_size_special(void)'; do
        awk -v s="$sig" '$0 == s {p=1} p {print} p && /^}$/ {exit}' "$RL" > "$O/one.inc"
        grep -q '^}$' "$O/one.inc" || { echo "FAIL: couldn't find '$sig' in $RL"; exit 1; }
        cat "$O/one.inc" >> "$O/helpers_block.inc"
    done
    # task_save.c: the types and buffers the callback uses, and the callback
    awk '/^struct save_state_buf$/ {p=1}
         p && /^static bool save_state_in_background/ {exit}
         p {print}' "$TS" > "$O/types_block.inc"
    awk '/^static void content_load_state_cb\(retro_task_t \*task,$/ {p=1}
         p {print}
         p && /^}$/ {exit}' "$TS" > "$O/callback_block.inc"
    grep -q "^typedef save_task_state_t load_task_data_t;" "$O/types_block.inc" \
        && grep -q "^static struct save_state_buf undo_save_buf;" "$O/types_block.inc" \
        || { echo "FAIL: couldn't find task_save.c's state types"; exit 1; }
    grep -q 'content_save_state("RAM", false);' "$O/callback_block.inc" && grep -q "^}$" "$O/callback_block.inc" \
        || { echo "FAIL: couldn't find content_load_state_cb in $TS"; exit 1; }
}

echo "== extract the code (now, and before the fix: $BEFORE)"
extract "$LR/runloop.c" "$LR/tasks/task_save.c" "$W/after"
grep -q "^size_t manic_core_errors_take(char \*out, size_t size)$" "$W/after/errors_block.inc" \
    && grep -q "^static void manic_core_errors_note(const char \*text)$" "$W/after/errors_block.inc" \
    && grep -q "^static void manic_core_errors_clear(void)$" "$W/after/errors_block.inc" \
    || { echo "FAIL: couldn't find runloop.c's core errors"; exit 1; }
grep -q "if (level >= RETRO_LOG_ERROR)" "$W/after/log_block.inc" && grep -q "manic_core_errors_note(text);" "$W/after/log_block.inc" \
    || { echo "FAIL: couldn't find the block in libretro_log_cb"; exit 1; }
grep -q "if (msg->level >= RETRO_LOG_ERROR)" "$W/after/message_block.inc" && grep -q "manic_core_errors_note(msg->msg);" "$W/after/message_block.inc" \
    || { echo "FAIL: couldn't find the lines in RETRO_ENVIRONMENT_SET_MESSAGE_EXT"; exit 1; }
# the log block sits in libretro_log_cb, the message lines in SET_MESSAGE_EXT
awk '/^static void libretro_log_cb\($/ {f=1} f && /^}$/ {exit} f' "$LR/runloop.c" | grep -q "manic_core_errors_note(text);" \
    || { echo "FAIL: libretro_log_cb doesn't keep the core's errors"; exit 1; }
awk '/case RETRO_ENVIRONMENT_SET_MESSAGE_EXT:/ {f=1} f && /case RETRO_ENVIRONMENT_/ && !/SET_MESSAGE_EXT/ {exit} f' "$LR/runloop.c" \
    | grep -q "manic_core_errors_note(msg->msg);" \
    || { echo "FAIL: SET_MESSAGE_EXT doesn't keep the core's error messages"; exit 1; }
# a core that loads starts over (runloop_event_init_core, before the core's symbols are loaded)
awk '/^bool runloop_event_init_core\(/ {f=1} f && /^}$/ {exit} f' "$LR/runloop.c" \
    | awk '/manic_core_errors_clear\(\);/ {c=NR} /runloop_init_libretro_symbols\(/ && !s {s=NR} END {exit !(c && s && c < s)}' \
    || { echo "FAIL: runloop_event_init_core doesn't clear the core's errors before loading it"; exit 1; }
# LibretroCore.m hands them over with the shutdown notification, from a buffer they always fit in
awk '/^static void shutdownCallback\(void\) \{$/ {f=1} f && /^}$/ {exit} f' "$LR/ui/drivers/LibretroCore.m" > "$W/shutdown_cb.txt"
grep -q "char errors\[2048\];" "$W/shutdown_cb.txt" \
    && grep -q "manic_core_errors_take(errors, sizeof(errors));" "$W/shutdown_cb.txt" \
    && grep -q "postNotificationName:LibretroDidShutdownNotification object:coreErrors" "$W/shutdown_cb.txt" \
    || { echo "FAIL: LibretroCore.m's shutdownCallback doesn't hand over the core's errors"; exit 1; }
grep -q "manic_core_errors_take(char \*out, size_t size);" "$LR/runloop.h" \
    || { echo "FAIL: runloop.h doesn't declare manic_core_errors_take"; exit 1; }
git -C "$ROOT" show "$BEFORE:Dependencies/Libretro/runloop.c" > "$W/before/runloop.c"
git -C "$ROOT" show "$BEFORE:Dependencies/Libretro/tasks/task_save.c" > "$W/before/task_save.c"
extract "$W/before/runloop.c" "$W/before/task_save.c" "$W/before"
# the "before" build has no core errors: the test then only runs the state cases
: > "$W/before/errors_block.inc"; : > "$W/before/log_block.inc"; : > "$W/before/message_block.inc"

STRL="$LR/libretro-common/compat/compat_strl.c"
build() { # $1 = compiler, $2 = out, $3 = dir with the blocks, rest = extra flags
    local cc="$1" out="$2" dir="$3"; shift 3
    "$cc" "${FLAGS[@]}" "${DEFS[@]}" -I"$dir" "${INC[@]}" "$@" -o "$out" "$HERE/core_stop_test.c" "$STRL" -lpthread
}
for cc in gcc clang; do
    echo "== $cc: build and run"
    build "$cc" "$W/test-$cc" "$W/after"
    "$W/test-$cc"
done
echo "== AddressSanitizer + UBSan"
build gcc "$W/test-asan" "$W/after" -O1 -g -fsanitize=address,undefined -fno-sanitize-recover=all
ASAN_OPTIONS=detect_leaks=1 "$W/test-asan"
echo "== ThreadSanitizer (the lock)"
if build gcc "$W/test-tsan" "$W/after" -O1 -g -fsanitize=thread 2>/dev/null && "$W/test-tsan" threads-only >/dev/null 2>&1; then
    "$W/test-tsan" threads-only
else
    echo "(ThreadSanitizer doesn't run on this machine; the threads case ran under ASan above)"
fi

echo "== before the fix ($BEFORE): the same unload case crashes, as the app did"
build clang "$W/test-before" "$W/before" -DBEFORE_FIX
set +e
"$W/test-before" before-crash > "$W/before.log" 2>&1
rc=$?
set -e
[ "$rc" -eq 139 ] || { cat "$W/before.log"; echo "FAIL: the code before the fix didn't crash (exit $rc)"; exit 1; }
grep -q "^calling content_load_state_cb with the core unloaded$" "$W/before.log" \
    || { cat "$W/before.log"; echo "FAIL: the code before the fix crashed somewhere else"; exit 1; }
echo "crashed (SIGSEGV) in content_load_state_cb, as in the crash report"

echo "== runloop.c and task_save.c still compile (syntax check)"
for cc in gcc clang; do
    for f in runloop.c tasks/task_save.c; do
        (cd "$LR" && "$cc" -fsyntax-only -std=gnu99 -w -I. -Ilibretro-common/include -Ideps \
            -DHAVE_THREADS -DHAVE_DYNAMIC -DRARCH_INTERNAL -DHAVE_CONFIGFILE -DHAVE_RUNAHEAD \
            -DHAVE_REWIND -DHAVE_PATCH -DHAVE_SCREENSHOTS -DHAVE_ZLIB -DHAVE_MENU "$f") \
            || { echo "FAIL: $f doesn't compile with $cc"; exit 1; }
    done
done
echo "ok"
echo "ALL CORE STOP TESTS PASSED"
