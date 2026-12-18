/* Sharper Motion (black frame insertion at 120 Hz): the real manic_refresh_apply and
 * manic_refresh_reset_for_load from ui_cocoatouch.m (extracted by run.sh into apply.inc),
 * with RetroArch stubbed. Checks what RetroArch is told, and that its rate control
 * (refresh / ((BFI + 1) x swap interval), as audio_driver_monitor_adjust_system_rates and
 * video_driver_monitor_adjust_system_rates compute it) still gets 60 frames a second. */
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "manic_refresh.h"

typedef int64_t retro_time_t;
typedef struct CADisplayLink CADisplayLink;
#define _Nullable

typedef struct { struct { unsigned video_swap_interval, video_black_frame_insertion, video_bfi_dark_frames; } uints;
                 struct { float video_refresh_rate; } floats; } settings_t;
static settings_t sim_settings;
static settings_t *config_get_ptr(void) { return &sim_settings; }

#define VIDEO_FLAG_ACTIVE 1u
typedef struct { unsigned flags; struct { struct { double fps; } timing; } av_info; } video_driver_state_t;
static video_driver_state_t sim_video;
static video_driver_state_t *video_state_get_ptr(void) { return &sim_video; }

enum { RARCH_DRIVER_CTL_SET_REFRESH_RATE = 1 };
static float sim_refresh;
static int   sim_refresh_calls;
static bool driver_ctl(int state, void *data)
{
   if (state == RARCH_DRIVER_CTL_SET_REFRESH_RATE) { sim_refresh = *(float *)data; sim_refresh_calls++; }
   return true;
}
static char sim_log[256];
static void manic_game_log(const char *tag, const char *fmt, ...) { (void)tag; snprintf(sim_log, sizeof(sim_log), "%s", fmt); }

#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wunused-variable" /* the controller state this test does not use */
#include "decls.inc"
#pragma GCC diagnostic pop
static bool sim_vulkan = true;
static bool manic_refresh_is_vulkan(void) { return sim_vulkan; }
#include "apply.inc"

static int failures;
#define CHECK(c, ...) do { if (!(c)) { failures++; printf("FAIL: "); printf(__VA_ARGS__); printf("\n"); } } while (0)

static double content_rate(void)
{
   return sim_refresh / ((sim_settings.uints.video_black_frame_insertion + 1.0) * sim_settings.uints.video_swap_interval);
}

static void expect(const char *name, unsigned swap, unsigned bfi, unsigned dark, float hz)
{
   CHECK(sim_settings.uints.video_swap_interval == swap, "%s: swap %u, want %u", name, sim_settings.uints.video_swap_interval, swap);
   CHECK(sim_settings.uints.video_black_frame_insertion == bfi, "%s: BFI %u, want %u", name, sim_settings.uints.video_black_frame_insertion, bfi);
   CHECK(sim_settings.uints.video_bfi_dark_frames == dark, "%s: dark frames %u, want %u", name, sim_settings.uints.video_bfi_dark_frames, dark);
   CHECK(sim_refresh == hz, "%s: refresh %.0f, want %.0f", name, sim_refresh, hz);
   CHECK(content_rate() > 59.9 && content_rate() < 60.1, "%s: rate control sees %.2f a second", name, content_rate());
}

int main(void)
{
   sim_video.flags = VIDEO_FLAG_ACTIVE; sim_video.av_info.timing.fps = 60.0;

   manic_bfi_wanted = false;
   manic_refresh_apply(2); expect("off, 120 Hz", 2, 0, 0, 120.0f);
   manic_refresh_apply(1); expect("off, 60 Hz", 1, 0, 0, 60.0f);

   manic_bfi_wanted = true;
   manic_refresh_apply(2); expect("on, 120 Hz", 1, 1, 1, 120.0f);
   CHECK(manic_hz_applied == 2, "on, 120 Hz: applied %u (the controller must still know it's at 120)", manic_hz_applied);
   CHECK(strstr(sim_log, "%s") != NULL, "log line");
   manic_refresh_apply(1); expect("on, back to 60 Hz (Low Power Mode)", 1, 0, 0, 60.0f);

   sim_vulkan = false; /* OpenGL (only if DS 2x-4x ever goes back to the frontend's OpenGL driver) */
   manic_refresh_apply(2); expect("on, OpenGL, 120 Hz", 2, 0, 0, 120.0f);
   sim_vulkan = true;

   /* a new game: no BFI until 120 Hz is measured again */
   manic_refresh_apply(2);
   manic_refresh_reset_for_load();
   CHECK(sim_settings.uints.video_black_frame_insertion == 0 && sim_settings.uints.video_bfi_dark_frames == 0
         && sim_settings.uints.video_swap_interval == 1 && manic_hz_applied == 1, "reset for load leaves BFI on");

   /* drivers not up yet: nothing changes (tried again at the next window) */
   sim_video.flags = 0; sim_refresh_calls = 0;
   manic_refresh_apply(2);
   CHECK(sim_refresh_calls == 0 && sim_settings.uints.video_black_frame_insertion == 0, "applied without a driver");

   if (failures) { printf("%d check(s) failed\n", failures); return 1; }
   printf("sharper_test: all checks passed\n");
   return 0;
}
