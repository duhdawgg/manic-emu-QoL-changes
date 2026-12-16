#!/bin/bash
# 3DS texture filter tests (Linux, needs gcc, clang, llvm-objdump, python3).
#  - From the shipped 3DS core (Cores/azahar.libretro.framework/azahar.libretro): its LC_UUID is
#    the one runloop.c's xBRZ fix (and ui_cocoatouch.m's 3DS game rate) look for; its
#    citra_texture_filter option offers none/Anime4K/Bicubic/ScaleForce/xBRZ/MMPX; and the code
#    that reads it (LibRetro::ParseCoreOptions) compares with "Bicubic", "ScaleForce", "MMPX"
#    and the 14-letter "xBRZ freescale", never "xBRZ" (the bug the fix works around).
#  - xbrz_test.c: runloop.c's block (extracted) on the shipped core's real Mach-O header.
#  - The hooks: runloop.c gives the core the translated value; the app offers exactly the
#    values the core takes (GameOption.AzaharTextureFilter), and only for Azahar games.
# usage: CoreSource/tests/texture_filter/run.sh [workdir]
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
LR="$ROOT/Dependencies/Libretro"
APP="$ROOT/ManicEmu/ManicEmu/Sources"
AZ="$ROOT/Cores/azahar.libretro.framework/azahar.libretro"
W="${1:-/tmp/texture-filter-test}"
mkdir -p "$W"
fail() { echo "FAIL: $*"; exit 1; }

echo "== extracting runloop.c's block"
awk '/^\/\* Manic EMU QoL build: the 3DS texture filter.s xBRZ \(GameOption.AzaharTextureFilter in the$/ {p=1}
     p {print}
     p && /^\/\* end of the 3DS xBRZ fix \*\/$/ {exit}' "$LR/runloop.c" > "$W/xbrz_block.inc"
grep -q "^static const char \*manic_core_variable_value(runloop_state_t \*runloop_st,$" "$W/xbrz_block.inc" \
    && grep -q "^/\* end of the 3DS xBRZ fix \*/$" "$W/xbrz_block.inc" || fail "couldn't find runloop.c's block"
# GET_VARIABLE gives the core the translated value, right after RetroArch's own lookup
awk '/case RETRO_ENVIRONMENT_GET_VARIABLE:/ {p=1}
     p && /var->value = core_option_manager_get_val\(/ {g=NR}
     p && /var->value = manic_core_variable_value\(runloop_st, var->key, var->value\);/ {m=NR}
     p && /if \(!var->value\)/ {e=NR; exit}
     END {exit !(g && m && e && g < m && m < e)}' "$LR/runloop.c" || fail "GET_VARIABLE doesn't use the fix"
grep -q "^#if defined(HAVE_COCOATOUCH) && defined(HAVE_DYNAMIC)$" "$W/xbrz_block.inc" && fail "the block's #if was extracted" || true

echo "== the shipped 3DS core"
UUID_BIN=$(llvm-objdump --macho --private-headers "$AZ" | awk '$1 == "cmd" && $2 == "LC_UUID" {f = 1} f && $1 == "uuid" {print $2; exit}' | tr -d '-' | tr 'a-f' 'A-F')
UUID_FIX=$(sed -n '/manic_azahar_xbrz_uuid\[16\] = {/,/};/p' "$W/xbrz_block.inc" | grep -o '0x[0-9A-Fa-f][0-9A-Fa-f]' | sed 's/^0x//' | tr -d '\n' | tr 'a-f' 'A-F')
UUID_RATE=$(sed -n '/manic_azahar_uuid\[16\] = {/,/};/p' "$LR/ui/drivers/ui_cocoatouch.m" | grep -o '0x[0-9A-Fa-f][0-9A-Fa-f]' | sed 's/^0x//' | tr -d '\n' | tr 'a-f' 'A-F')
[ ${#UUID_BIN} -eq 32 ] && [ "$UUID_BIN" = "$UUID_FIX" ] && [ "$UUID_FIX" = "$UUID_RATE" ] \
    || fail "UUIDs: binary $UUID_BIN, xBRZ fix $UUID_FIX, game rate $UUID_RATE"
echo "  LC_UUID $UUID_BIN"
# the option's values, in the order the core lists them (after its description)
strings -n 3 "$AZ" > "$W/az_strings.txt" # (a file: a pipe into awk/grep -q would end in SIGPIPE)
awk '/^Apply texture filtering to enhance visual quality\. Some filters may significantly impact performance\.$/ {p=1; next}
     p {print; if (++n == 6) exit}' "$W/az_strings.txt" > "$W/filter_values.txt"
printf '%s\n' "Anime4K" "Anime4K (OpenGL only)" "Bicubic" "ScaleForce" "xBRZ" "MMPX" | diff - "$W/filter_values.txt" >/dev/null \
    || { cat "$W/filter_values.txt"; fail "the core's texture filter values aren't as expected"; }
grep -qx "xBRZ freescale" "$W/az_strings.txt" && fail "the core now has an \"xBRZ freescale\" string: look again" || true
# the text constants LibRetro::ParseCoreOptions compares option values with (mov/movk-built,
# little-endian; the ordered compares use rev, so their constants read backwards)
llvm-objdump -d --no-show-raw-insn --disassemble-symbols=__ZN8LibRetro16ParseCoreOptionsEv "$AZ" > "$W/parse.s"
[ "$(wc -l < "$W/parse.s")" -gt 1000 ] || fail "couldn't disassemble LibRetro::ParseCoreOptions"
python3 - "$W/parse.s" > "$W/constants.txt" <<'PY'
import re, sys
regs = {}
for line in open(sys.argv[1]):
    parts = line.rstrip('\n').split('\t')
    if len(parts) < 3:
        continue
    op, args = parts[-2].strip(), parts[-1].split(';')[0].strip()
    if op not in ('mov', 'movz', 'movk'):
        continue
    a = [x.strip() for x in args.split(',')]
    if not a[1].startswith('#'):
        continue
    try:
        imm = int(a[1][1:], 0)
    except ValueError:
        continue
    shift = int(a[2].split('#')[1]) if len(a) > 2 and 'lsl' in a[2] else 0
    width = 8 if a[0].startswith('x') else 4
    mask = (1 << (8 * width)) - 1
    if op in ('mov', 'movz'):
        regs[a[0]] = (imm << shift) & mask  # (a negative mov immediate wraps, as in the CPU)
        continue
    v = ((regs.get(a[0], 0) & ~(0xffff << shift)) | (imm << shift)) & mask
    regs[a[0]] = v
    b = v.to_bytes(width, 'little')
    if all(32 <= c < 127 for c in b):
        print(width, b.decode())
PY
have() { grep -qx "$1 $2" "$W/constants.txt"; }
have 8 "xBRZ fre" && have 8 "reescale" || fail "ParseCoreOptions doesn't compare with \"xBRZ freescale\""
have 4 "xBRZ" || have 4 "ZRBx" && fail "ParseCoreOptions compares with a 4-letter \"xBRZ\" (fixed core? then drop the fix)" || true
have 4 "Bicu" && have 4 "ubic" || fail "ParseCoreOptions doesn't compare with \"Bicubic\""
have 8 "ScaleFor" || fail "ParseCoreOptions doesn't compare with \"ScaleForce\""
have 4 "XPMM" || have 4 "MMPX" || fail "ParseCoreOptions doesn't compare with \"MMPX\""
echo "  ParseCoreOptions takes Bicubic, ScaleForce, MMPX and \"xBRZ freescale\" (not \"xBRZ\")"

echo "== the app"
TYPES="$APP/Business/Games/Models/GameOptionTypes.swift"
OPTS="$APP/Business/Games/Models/GameOption.swift"
grep -q '^        case none, Bicubic, ScaleForce, xBRZ, MMPX$' "$TYPES" || fail "the app's filters aren't none, Bicubic, ScaleForce, xBRZ, MMPX"
grep -q 'static let coreOptionKey = "citra_texture_filter"' "$TYPES" || fail "the app's option key"
# (It was the enum's last case when added; the one-tap switches came after it, build-152.)
grep -Eq '^         azaharTextureFilter,? //QoL build: 3DS texture filter' "$OPTS" \
    && awk '/^         fpsCounter, \/\/QoL build/ {f=NR} /^         azaharTextureFilter,? \/\/QoL build/ {a=NR} END {exit !(f && a == f + 1)}' "$OPTS" \
    || fail "GameOption.azaharTextureFilter moved (raw values are saved: it stays right after fpsCounter)"
grep -q 'allOptions.subtract(\[.azaharEmulationAccuracy, .azaharTextureFilter\])' "$OPTS" || fail "the option isn't limited to Azahar games"

CFLAGS=(-std=c99 -Wall -Wextra -Werror -Wshadow -Werror=implicit-function-declaration -D_GNU_SOURCE)
INC=(-I"$W" -I"$LR/libretro-common/include")
for cc in gcc clang; do
    echo "== $cc"
    $cc "${CFLAGS[@]}" -O2 "${INC[@]}" "$HERE/xbrz_test.c" -o "$W/xbrz_test_$cc"
    "$W/xbrz_test_$cc" "$AZ"
done
echo "== ASan + UBSan"
gcc "${CFLAGS[@]}" -O1 -g -fsanitize=address,undefined -fno-omit-frame-pointer -fno-sanitize-recover=all "${INC[@]}" "$HERE/xbrz_test.c" -o "$W/xbrz_test_san"
"$W/xbrz_test_san" "$AZ"

echo "OK: 3DS texture filter tests passed"
