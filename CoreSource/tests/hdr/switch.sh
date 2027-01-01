#!/bin/bash
# HDR, looks, turning the phone and fast-forward, switched during a game: see switch_test.c and screen.h.
# Compiles RetroArch's own Vulkan driver and runs it on a pretend phone screen (about 20 seconds). The code of the
# last commit before the fixes has to fail. Called by run.sh.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
LR="$ROOT/Dependencies/Libretro"
D="$LR/deps"
OLD=40355f7d
W="$(mktemp -d)"
trap 'rm -rf "$W"' EXIT
mkdir "$W/old" "$W/new" "$W/lib" "$W/inc"
fail() { echo "FAIL: $*"; exit 1; }

# the iPhone's flags, as far as these files look at them (VULKAN_EMULATE_MAILBOX is on for Apple)
cat > "$W/flags" <<EOF
-DHAVE_VULKAN -DHAVE_DYNAMIC -DHAVE_SLANG -DHAVE_SPIRV_CROSS -DHAVE_GLSLANG -DHAVE_BUILTINGLSLANG -DWANT_GLSLANG
-DHAVE_THREADS -DHAVE_MENU -DHAVE_GFX_WIDGETS -DHAVE_SHADERPIPELINE -DHAVE_RPNG -DHAVE_COCOA_METAL -DRARCH_INTERNAL
-DVULKAN_HDR_SWAPCHAIN -DVULKAN_EMULATE_MAILBOX -DINLINE=inline -D_GNU_SOURCE -DGLSLANG_OSINCLUDE_UNIX
-DHAVE_CONFIGFILE -DNDEBUG -D__LIBRETRO__ -DPACKAGE_VERSION=\"1.22.2\"
-I$LR -I$LR/gfx/include -I$LR/libretro-common/include -I$D/stb -I$D -I$D/SPIRV-Cross -I$D/glslang
-I$D/glslang/glslang/glslang/Public -I$D/glslang/glslang/glslang/MachineIndependent -I$D/glslang/glslang/SPIRV
-I$D/glslang/glslang/glslang/OSDependent/Unix -I$LR/gfx/drivers -I$LR/gfx/common -I$W/inc -I$HERE
EOF

# the functions about the screen, out of the iPhone's context driver
CTX="$LR/gfx/drivers_context/cocoa_vk_ctx.m"
{
    awk '/^typedef struct cocoa_vk_ctx_data$/ {p=1} p {print} /^} cocoa_vk_ctx_data_t;$/ {exit}' "$CTX"
    for f in "static void cocoa_vk_gfx_ctx_destroy(" "static void cocoa_vk_gfx_ctx_check_window(" \
             "static void cocoa_vk_gfx_ctx_swap_interval(" "static void cocoa_vk_gfx_ctx_swap_buffers(" \
             "static void *cocoa_vk_gfx_ctx_get_context_data(" "static bool cocoa_vk_gfx_ctx_set_resize("; do
        grep -qF "$f" "$CTX" || fail "cocoa_vk_ctx.m has no $f"
        awk -v f="$f" 'index($0, f) == 1 {p=1} p {print} p && /^}/ {exit}' "$CTX"
    done
} > "$W/inc/ctx_cut.h"


git -C "$ROOT" show "$OLD:Dependencies/Libretro/gfx/drivers/vulkan.c" > "$W/old/vulkan.c"
git -C "$ROOT" show "$OLD:Dependencies/Libretro/gfx/common/vulkan_common.c" > "$W/old/vulkan_common.c"
{
    for f in cfg cross cross_parsed_ir glsl parser cross_util; do echo "$D/SPIRV-Cross/spirv_$f.cpp lib/spirv_$f.o"; done
    echo "$LR/griffin/griffin_glslang.cpp lib/glslang_all.o"
    echo "$D/glslang/glslang/glslang/OSDependent/Unix/ossource.cpp lib/ossource.o"
    for f in shader_vulkan slang_reflection slang_process glslang_util_cxx; do echo "$LR/gfx/drivers_shader/$f.cpp lib/$f.o"; done
    echo "$LR/gfx/drivers_shader/glslang_util.c lib/glslang_util.o"
    echo "$LR/gfx/video_shader_parse.c lib/video_shader_parse.o"
    for f in compat/compat_strl compat/fopen_utf8 compat/compat_strcasestr compat/compat_posix_string encodings/encoding_utf \
             file/config_file file/file_path file/file_path_io file/retro_dirent lists/dir_list lists/string_list \
             streams/file_stream vfs/vfs_implementation string/stdstring time/rtime features/features_cpu gfx/scaler/scaler \
             gfx/scaler/scaler_filter gfx/scaler/scaler_int gfx/scaler/pixconv rthreads/rthreads vulkan/vulkan_symbol_wrapper; do
        echo "$LR/libretro-common/$f.c lib/rc_$(basename "$f").o"
    done
    for v in old new; do
        src="$LR/gfx"; [ $v = old ] && src="$W/old"
        echo "$src/$([ $v = new ] && echo drivers/)vulkan.c $v/vulkan.o"
        echo "$src/$([ $v = new ] && echo common/)vulkan_common.c $v/vulkan_common.o"
    done
    echo "$HERE/screen.c lib/screen.o"
    echo "$HERE/switch_test.c lib/switch_test.o"
} > "$W/list"

cat > "$W/cc.sh" <<'EOF'
#!/bin/bash
# the driver asks for the current look through a function that switch_test.c gives: video_shader_parse.c's is renamed
cd "$(dirname "$0")"
case "$1" in
    *.cpp) clang++ -std=c++11 -O0 -w @flags -c "$1" -o "$2" ;;
    *video_shader_parse.c) clang -std=gnu99 -O0 -w @flags -Dvideo_shader_get_current_shader_preset=unused_current_preset -c "$1" -o "$2" ;;
    *) clang -std=gnu11 -O1 -w -Werror=implicit-function-declaration @flags -c "$1" -o "$2" ;;
esac || { echo "FAIL: $1 doesn't compile"; exit 255; }
EOF
xargs -P"$(nproc)" -n2 bash "$W/cc.sh" < "$W/list"

build() { # <old or new>: what the driver never uses here gets a stand-in that says so and stops
    clang++ -o "$W/nothing" "$W/$1"/*.o "$W"/lib/*.o -lpthread -ldl -lm -Wl,--no-demangle 2> "$W/link.txt" || true
    {
        printf '#include <stdio.h>\n#include <stdlib.h>\n'
        grep -o "undefined references\? to \`[^']*" "$W/link.txt" | sed 's/.*`//' | sort -u | while read -r f; do
            printf 'void %s(void) { fputs("the test has no %s\\n", stderr); abort(); }\n' "$f" "$f"
        done
    } > "$W/missing.c"
    clang -w -fno-builtin -c "$W/missing.c" -o "$W/missing.o"
    clang++ -o "$W/switch_$1" "$W/$1"/*.o "$W"/lib/*.o "$W/missing.o" -lpthread -ldl -lm
}
build new
build old

"$W/switch_new" "$HERE/looks" > "$W/new.txt" 2>&1 || { cut -c1-400 "$W/new.txt"; fail "a switch during a game gives a wrong picture"; }
grep -v '\[slang\]' "$W/new.txt"
if grep -q SKIPPED "$W/new.txt"; then
    echo "NOT TESTED"
    exit 0
fi
! grep -q "Vulkan error" "$W/new.txt" || fail "wrong Vulkan use"
! "$W/switch_old" "$HERE/looks" > "$W/old.txt" 2>&1 || fail "the code of $OLD passes too: the test doesn't see the bugs"
grep -q '^FAILED:' "$W/old.txt" || { tail -5 "$W/old.txt"; fail "the code of $OLD stopped for another reason"; }
echo "ok: the code of $OLD fails $(grep -c '^FAIL:' "$W/old.txt") of these"
