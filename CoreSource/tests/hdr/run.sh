#!/bin/bash
# Checks for the HDR build (Linux, needs clang): RetroArch's Vulkan HDR code is switched on for
# the iOS framework (LibretroConfig.xcconfig), both Vulkan files still compile with and without
# it, the frontend's live setter and the swapchain log line are in place, and the app hands the
# HDR settings to each game. (Whether the phone shows HDR can only be seen on the phone: the
# game log's "Vulkan: swapchain ..." line says what the screen got.)
# usage: CoreSource/tests/hdr/run.sh
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
LR="$ROOT/Dependencies/Libretro"
APP="$ROOT/ManicEmu/ManicEmu/Sources"
fail() { echo "FAIL: $*"; exit 1; }

echo "== the iOS framework builds RetroArch's HDR code"
grep -qx 'OTHER_CFLAGS = $(inherited) -DVULKAN_HDR_SWAPCHAIN' "$LR/pkg/apple/ManicEMU/LibretroConfig.xcconfig" \
    || fail "LibretroConfig.xcconfig doesn't define VULKAN_HDR_SWAPCHAIN"
# MoltenVK (iPhone slice) offers what the HDR swapchain needs
MVK="$LR/pkg/apple/Frameworks/MoltenVK.xcframework/ios-arm64/MoltenVK.framework/MoltenVK"
MVK_STRINGS="$(strings -a "$MVK")"
for s in VK_EXT_swapchain_colorspace _kCGColorSpaceITUR_2100_PQ setWantsExtendedDynamicRangeContentMVK:; do
    grep -qF "$s" <<< "$MVK_STRINGS" || fail "MoltenVK (iOS) lacks $s"
done
for f in "$LR"/gfx/drivers/vulkan_shaders/hdr.frag.inc "$LR"/gfx/drivers/vulkan_shaders/hdr_tonemap.frag.inc; do
    [ -s "$f" ] || fail "missing $f"
done
echo "ok"

echo "== the Vulkan files compile, with and without HDR (clang, syntax)"
for hdr in "" -DVULKAN_HDR_SWAPCHAIN; do
    for f in gfx/common/vulkan_common.c gfx/drivers/vulkan.c; do
        (cd "$LR" && clang -fsyntax-only -std=gnu99 -w -I. -Ilibretro-common/include -Ideps -Igfx/include \
            -DHAVE_VULKAN -DHAVE_DYNAMIC -DHAVE_SLANG -DHAVE_THREADS -DHAVE_MENU -DHAVE_GFX_WIDGETS \
            -DRARCH_INTERNAL -DVK_USE_PLATFORM_METAL_EXT $hdr -Werror=implicit-function-declaration "$f") \
            || fail "$f doesn't compile (${hdr:-without HDR})"
    done
done
echo "ok"

echo "== the hooks"
UI="$LR/ui/drivers/ui_cocoatouch.m"
awk '/^- \(void\)setHDREnabled:\(BOOL\)enabled paperWhiteNits:\(float\)nits vividColors:\(BOOL\)vivid \{$/ {p=1}
     p && /configuration_set_bool\(settings, settings->bools.video_hdr_enable, enabled\);/ {b=1}
     p && /configuration_set_float\(settings, settings->floats.video_hdr_paper_white_nits, nits\);/ {f=1}
     p && /poke->set_hdr_paper_white_nits\(video_st->data, nits\);/ {w=1}
     p && /poke->set_hdr_expand_gamut\(video_st->data, vivid\);/ {g=1}
     p && /^}$/ {exit} END {exit !(b && f && w && g)}' "$UI" || fail "ui_cocoatouch.m's setHDREnabled doesn't set the values, or doesn't tell the running driver"
for h in "$LR/ui/drivers/cocoa/LibretroCore.h" "$LR/ui/drivers/cocoa/apple_platform.h"; do
    grep -qF -- "- (void)setHDREnabled:(BOOL)enabled paperWhiteNits:(float)nits vividColors:(BOOL)vivid;" "$h" || fail "$h doesn't declare setHDREnabled"
done
grep -qF "[[self getRetroArch] setHDREnabled:enabled paperWhiteNits:nits vividColors:vivid];" "$LR/ui/drivers/LibretroCore.m" || fail "LibretroCore.m doesn't pass setHDREnabled on"
grep -qF 'manic_game_log("Vulkan", "swapchain %ux%u, format %d, %s%s",' "$LR/gfx/common/vulkan_common.c" || fail "no swapchain line in the game log"
P="$APP/Business/Play/VIewControllers/PlayViewController.swift"
for k in '"video_hdr_enable": hdrEnabled ? "true" : "false",' '"video_hdr_paper_white_nits": "\(QoLHDR.nits(for: manicGame.gameType))",' '"video_hdr_max_nits": "1000"'; do
    grep -qF "$k" "$P" || fail "PlayViewController doesn't hand the game $k"
done
[ "$(grep -c 'self.applyHDR()$' "$P")" -eq 2 ] \
    || fail "PlayViewController doesn't set HDR before each game and on changes"
grep -q 'return UIScreen.main.potentialEDRHeadroom > 1.0' "$APP/Business/Settings/Models/SettingItem.swift" || fail "HDR isn't limited to HDR screens"
# appended in this order (stored by raw value); newer cases may only follow them
awk '/^enum ExtraKey: String \{$/ {p=1} p && /^    case / {names = names " " $2} p && /^}$/ {exit}
     END {exit !(names " " ~ / hdr hdrBrightness sharperMotion dynamicIsland autoCoolDown autoBackup quickSaveButton keepGameOpen /)}' \
    "$APP/Business/Common/Models/ExtraKey.swift" || fail "ExtraKey's newest cases were moved or removed"
# The first frame with HDR on at the game's start doesn't use the HDR buffer before it exists
# (build-176 crashed there: it's only made in the resize block at the end of a frame)
grep -qF 'if (use_main_buffer && vk->main_buffer.image == VK_NULL_HANDLE)' "$LR/gfx/drivers/vulkan.c" \
    || fail "vulkan_frame can draw into the HDR buffer before it exists"
# The default chain's HDR check reads the default chain (vk->filter_chain is still NULL when
# the driver starts: build-179 crashed in vulkan_filter_chain_get_preset)
awk '/^static bool vulkan_init_default_filter_chain\(vk_t \*vk\)$/ {p=1}
     p && /vulkan_filter_chain_get_preset\(/ {g=$0}
     p && /^}$/ {exit} END {exit !(g ~ /\(chain\)/)}' "$LR/gfx/drivers/vulkan.c" \
    && grep -qF 'vulkan_filter_chain_t *chain       = (vulkan_filter_chain_t*)vk->filter_chain_default;' "$LR/gfx/drivers/vulkan.c" \
    || fail "vulkan_init_default_filter_chain's HDR check reads vk->filter_chain"
echo "ok"
echo "ALL HDR CHECKS PASSED"
