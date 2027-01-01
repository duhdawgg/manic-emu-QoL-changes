/* RetroArch - A frontend for libretro.
 *  Copyright (C) 2011-2016 - Daniel De Matteis
 *
 * RetroArch is free software: you can redistribute it and/or modify it under the terms
 * of the GNU General Public License as published by the Free Software Found-
 * ation, either version 3 of the License, or (at your option) any later version.
 *
 * RetroArch is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY;
 * without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR
 * PURPOSE. See the GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License along with RetroArch.
 * If not, see <http://www.gnu.org/licenses/>.
 */

#import "LibretroCore.h"

#include <stdint.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <dlfcn.h>
#include <mach/mach.h>
#include <mach-o/loader.h>

#include <boolean.h>

#include <dynamic/dylib.h>
#include <file/file_path.h>
#include <queues/task_queue.h>
#include <string/stdstring.h>
#include <retro_timers.h>

#include "cocoa/cocoa_common.h"
#include "cocoa/apple_platform.h"
#include "../ui_companion_driver.h"
#include "../../audio/audio_driver.h"
#include "../../audio/microphone_driver.h"
#include "../../configuration.h"
#include "../../frontend/frontend.h"
#include "../../input/drivers/cocoa_input.h"
#include "../../input/drivers_keyboard/keyboard_event_apple.h"
#include "../../paths.h"
#include "../../retroarch.h"
#include "../../tasks/task_content.h"
#include "../../verbosity.h"
#include "../../cheevos/cheevos.h"
#include "../../gfx/video_driver.h"
#include "../../gfx/video_shader_parse.h"
#include "../../runloop.h"
#include "../../gfx/manic_refresh.h"
#include "../../gfx/manic_background.h"
#include "features/features_cpu.h"

#ifdef HAVE_MENU
#include "../../menu/menu_setting.h"
#endif

#ifdef HAVE_COCOA_METAL
#import <Metal/Metal.h>
#import <simd/simd.h>
#include "../../gfx/video_shader_parse.h"
#include "../../gfx/drivers_shader/slang_process.h"
#include <formats/image.h>
#endif

#import <AVFoundation/AVFoundation.h>
#import <CoreFoundation/CoreFoundation.h>

#import <MetricKit/MetricKit.h>
#import <MetricKit/MXMetricManager.h>

#ifdef HAVE_MFI
#import <GameController/GCMouse.h>
#endif

#ifdef HAVE_SDL2
#define SDL_MAIN_HANDLED
#include "SDL.h"
#endif

#if defined(HAVE_COCOA_METAL) || defined(HAVE_COCOATOUCH)
#import "JITSupport.h"
id<ApplePlatform> apple_platform;
#else
static id apple_platform;
#endif
static CFRunLoopObserverRef iterate_observer;
// 0 = slowmotion off; otherwise the last applied slowmotion_ratio (>= 1.0)
static float g_custom_slowmotion_ratio = 0.0f;

/* Speed limiter for the closed-source jitless Flycast build.
 *
 * That core ends a retro_run when the guest presents, or after a 50 ms guest
 * watchdog if the starved guest CPU never drew, so one call advances 1..3 guest
 * frames. Pacing on a fixed frame period therefore cannot hold 1.0x, and audio
 * is no help either: its AICA runs on a wall clock, handing us exactly
 * sample_rate frames per real second whatever the guest is doing, so a
 * blocking audio driver can never back-pressure.
 *
 * What does work is the core's own speed meter (emulated SH4 cycles per real
 * second / 200 MHz, 100% == realtime): delay the pump until that reads 1.0x.
 * The quantum follows the scene and the SH4 clock rather than our pacing, so
 * the loop settles instead of oscillating. */
#define PACE_WINDOW_US    500000
#define PACE_QUANTUM_MAX  4
/* Hold the period while the measured speed is this close to realtime. */
#define PACE_DEADBAND_PCT 3.0

enum { PACE_UNRESOLVED = 0, PACE_DISABLED, PACE_ACTIVE };

static int pace_state;
static float (*pace_core_speed)(void);

static CFRunLoopTimerRef pace_timer;
static retro_time_t pace_next_allowed_us;
static retro_time_t pace_period_us;      /* 0 until the first measurement */

static unsigned pace_window_runs;
static retro_time_t pace_window_start_us;

static void rarch_pace_timer_cb(CFRunLoopTimerRef timer, void *info)
{
   CFRunLoopWakeUp(CFRunLoopGetMain());
}

static void rarch_pace_invalidate_timer(void)
{
   if (!pace_timer)
      return;
   CFRunLoopTimerInvalidate(pace_timer);
   CFRelease(pace_timer);
   pace_timer = NULL;
}

/* iOS skips retro_sleep while foregrounded, so delay the next BeforeWaiting
 * pump with a timer instead of blocking the main thread. */
static void rarch_pace_schedule_wake(retro_time_t delay_usec)
{
   CFAbsoluteTime fire;

   if (delay_usec < 1000)
      delay_usec = 1000;

   fire = CFAbsoluteTimeGetCurrent() + (delay_usec / 1000000.0);
   if (pace_timer && CFRunLoopTimerIsValid(pace_timer))
   {
      CFRunLoopTimerSetNextFireDate(pace_timer, fire);
      return;
   }

   rarch_pace_invalidate_timer();
   pace_timer = CFRunLoopTimerCreate(kCFAllocatorDefault, fire,
         HUGE_VAL, 0, 0, rarch_pace_timer_cb, NULL);
   if (pace_timer)
      CFRunLoopAddTimer(CFRunLoopGetMain(), pace_timer, kCFRunLoopCommonModes);
}

static void rarch_pace_reset(void)
{
   pace_state           = PACE_UNRESOLVED;
   pace_core_speed      = NULL;
   pace_next_allowed_us = 0;
   pace_period_us       = 0;
   pace_window_runs     = 0;
   pace_window_start_us = 0;
   rarch_pace_invalidate_timer();
}

/* Resolves the core exports on first use. Returns false for every core but
 * jitless Flycast, which keeps the pump untouched for everything else. */
static bool rarch_pace_active(void)
{
   const char *core_path;
   dylib_t lib;

   if (pace_state == PACE_ACTIVE)
      return true;
   if (pace_state == PACE_DISABLED)
      return false;

   core_path = path_get(RARCH_PATH_CORE);

   /* Stay unresolved while the path is still empty: latching here would leave
    * the limiter permanently off if the pump ever ticks before content load
    * sets the core path. */
   if (string_is_empty(core_path))
      return false;

   if (!strstr(core_path, "flycast-jitless"))
   {
      pace_state = PACE_DISABLED;
      return false;
   }

   /* Cores are dlopen'd RTLD_LOCAL, so RTLD_DEFAULT cannot see their exports.
    * Take a second reference to the already-resident image and resolve through
    * it; dylib_load also handles the .framework path rewrite. */
   lib = dylib_load(core_path);
   if (lib)
   {
      pace_core_speed = (float (*)(void))
            dylib_proc(lib, "flycast_spg_cpu_speed_percent");
      dylib_close(lib);
   }

   /* Without the speed meter there is nothing to measure against, and the core
    * would silently run at 1.5-3x again. Loud on purpose: it means a core
    * update dropped or renamed the export. */
   if (!pace_core_speed)
   {
      pace_state = PACE_DISABLED;
      NSLog(@"[Pace]: flycast-jitless speed meter missing, speed limiter disabled");
      return false;
   }

   pace_state = PACE_ACTIVE;
   return true;
}

/* Call once per runloop_iterate(); re-derives the period every window. */
static void rarch_pace_measure(void)
{
   video_driver_state_t *video_st = video_state_get_ptr();
   retro_time_t now               = cpu_features_get_time_usec();
   double fps                     = video_st ? video_st->av_info.timing.fps : 0.0;
   double elapsed;
   double speed;
   double frame_us;

   pace_window_runs++;

   if (!pace_window_start_us)
   {
      pace_window_start_us = now;
      return;
   }

   if (now - pace_window_start_us < PACE_WINDOW_US)
      return;

   /* A window stretched by fast-forward or a trip to the background says
    * nothing about the quantum. Start over rather than act on it. */
   if (now - pace_window_start_us > 2 * PACE_WINDOW_US)
   {
      pace_window_runs     = 0;
      pace_window_start_us = now;
      return;
   }

   elapsed  = (double)(now - pace_window_start_us) / 1000000.0;
   speed    = (double)pace_core_speed();
   frame_us = fps > 1.0 ? 1000000.0 / fps : 0.0;

   /* Only move while off target: a stale meter reading (0) or a speed already
    * at realtime must not disturb a period that is working. */
   if (frame_us > 0.0 && speed > 10.0
         && (speed > 100.0 + PACE_DEADBAND_PCT
          || speed < 100.0 - PACE_DEADBAND_PCT))
   {
      double next;

      if (pace_period_us)
         /* While the period is what binds the pump, speed is inversely
          * proportional to it, so scaling by the error converges without
          * having to guess an integer quantum. Rounding the quantum instead
          * would misread a noisy meter (2.8 -> 3 but 2.2 -> 2) and leave the
          * period hunting between two values. */
         next = (double)pace_period_us * speed / 100.0;
      else
      {
         /* Bootstrap: guest frames advanced over the window divided by the
          * runs it took is the quantum this scene needs budgeting for. */
         double quantum = (speed / 100.0 * fps * elapsed)
               / (double)pace_window_runs;

         next = (quantum < 1.0 ? 1.0 : quantum) * frame_us;
      }

      if (next < frame_us)
         next = frame_us;
      if (next > PACE_QUANTUM_MAX * frame_us)
         next = PACE_QUANTUM_MAX * frame_us;

      pace_period_us = (retro_time_t)next;
   }

   pace_window_runs     = 0;
   pace_window_start_us = now;
}

static void ui_companion_cocoatouch_event_command(
      void *data, enum event_command cmd) { }

static struct string_list *ui_companion_cocoatouch_get_app_icons(void)
{
   static struct string_list *list = NULL;
   static dispatch_once_t onceToken;

   dispatch_once(&onceToken, ^{
         union string_list_elem_attr attr;
         attr.i = 0;
         NSDictionary *iconfiles = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleIcons"];
         NSString *primary;
         const char *cstr;
#if TARGET_OS_TV
         primary = iconfiles[@"CFBundlePrimaryIcon"];
#else
         primary = iconfiles[@"CFBundlePrimaryIcon"][@"CFBundleIconName"];
#endif
         list = string_list_new();
         cstr = [primary cStringUsingEncoding:kCFStringEncodingUTF8];
         if (cstr)
            string_list_append(list, cstr, attr);

         NSArray<NSString *> *alts;
#if TARGET_OS_TV
         alts = iconfiles[@"CFBundleAlternateIcons"];
#else
         alts = [iconfiles[@"CFBundleAlternateIcons"] allKeys];
#endif
         NSArray<NSString *> *sorted = [alts sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
         for (NSString *str in sorted)
         {
            cstr = [str cStringUsingEncoding:kCFStringEncodingUTF8];
            if (cstr)
               string_list_append(list, cstr, attr);
         }
      });

   return list;
}

static void ui_companion_cocoatouch_set_app_icon(const char *iconName)
{
   NSString *str;
   if (!string_is_equal(iconName, "Default"))
      str = [NSString stringWithCString:iconName encoding:NSUTF8StringEncoding];
   [[UIApplication sharedApplication] setAlternateIconName:str completionHandler:nil];
}

static uintptr_t ui_companion_cocoatouch_get_app_icon_texture(const char *icon)
{
   static NSMutableDictionary<NSString *, NSNumber *> *textures = nil;
   static dispatch_once_t once;
   dispatch_once(&once, ^{
      textures = [NSMutableDictionary dictionaryWithCapacity:6];
   });

   NSString *iconName = [NSString stringWithUTF8String:icon];
   if (!textures[iconName])
   {
      UIImage *img = [UIImage imageNamed:iconName];
      if (!img)
      {
         RARCH_LOG("could not load %s\n", icon);
         return 0;
      }
      NSData *png = UIImagePNGRepresentation(img);
      if (!png)
      {
         RARCH_LOG("could not get png for %s\n", icon);
         return 0;
      }

      uintptr_t item;
      gfx_display_reset_textures_list_buffer(&item, TEXTURE_FILTER_MIPMAP_LINEAR,
                                             (void*)[png bytes], (unsigned int)[png length], IMAGE_TYPE_PNG,
                                             NULL, NULL);
      textures[iconName] = [NSNumber numberWithUnsignedLong:item];
   }

   return [textures[iconName] unsignedLongValue];
}

/* Manic EMU QoL build: the 120 Hz option (Settings > Play > 120 Hz; gfx/manic_refresh.h).
 * Manic sets it up before each game (setHighRefreshRate:). With the option on, a CADisplayLink
 * asks iOS for 120 Hz; it only asks and measures, the game still runs from the draw observer.
 * On or off, every half second of play (not slow motion or paused; fast-forward: see the tick) the
 * screen is measured and RetroArch's swap interval follows it: 2 (each frame shown twice)
 * while the screen shows frames at 120 Hz, 1 otherwise, with video_refresh_rate 120 or 60 to
 * match, so the sound's rate control works as it does at 60 Hz. With the option off this is
 * a safety net: the app is allowed 120 Hz (CADisableMinimumFrameDurationOnPhone in its
 * Info.plist), and iOS might use it for the game screen without being asked. OpenGL games
 * (DS 2x-4x) always run at 60 Hz, once per refresh, and the display link isn't asked for
 * them: nothing measures OpenGL frames, and taking the link's 120 Hz on trust showed each
 * frame twice even when the OpenGL screen stayed at 60 Hz, which halved the game's speed
 * (owner, Dec 16: DS 2x and up at 30-36 FPS with choppy sound). */
static bool                  manic_hz_game;       /* a game was set up (setHighRefreshRate:) */
static bool                  manic_hz_wanted;     /* the option is on */
static bool                  manic_hz_running;    /* the game runs (draw observer on) */
static manic_refresh_state_t manic_hz_st;
static manic_link_stats_t    manic_hz_link_stats;
static retro_time_t          manic_hz_window_start;
static bool                  manic_hz_window_bad;
static bool                  manic_hz_window_ff;  /* the window is all fast-forward */
static unsigned              manic_hz_applied = 1; /* the swap interval set in RetroArch */
/* Sharper Motion (Settings > Play; owner, Dec 18): at 120 Hz, each frame is shown once and the next
 * refresh is black (RetroArch's black frame insertion, video_black_frame_insertion = 1, one dark
 * frame) instead of the same frame twice. Like a CRT, the eye sees less blur in motion; the
 * picture is darker. Only while the screen runs at 120 Hz (at 60 it would flicker at 30), and the
 * Vulkan driver skips it in fast-forward, slow motion, pause and the menu. */
static bool                  manic_bfi_wanted;
static CADisplayLink        *_Nullable manic_hz_link; /* (annotated: this file counts as a header in griffin) */

@interface ManicRefreshLinkTarget : NSObject
@end

@implementation ManicRefreshLinkTarget
- (void)tick:(CADisplayLink *_Nonnull)link
{
   /* the link's frame interval: what iOS gives it (120 Hz, or 60 in Low Power Mode) */
   if (manic_hz_running && !manic_hz_window_bad)
      manic_link_stats_add(&manic_hz_link_stats,
            (link.targetTimestamp - link.timestamp) * 1000000.0);
}
@end

static bool manic_refresh_is_vulkan(void)
{
   return apple_platform && [apple_platform viewType] == APPLE_VIEW_TYPE_VULKAN;
}

/* false while the game is on another screen (AirPlay): the display link measures the phone's. */
static bool manic_refresh_on_phone_screen(void)
{
   UIView *view     = apple_platform ? (UIView *)[apple_platform renderView] : nil;
   UIWindow *window = view.window;
   UIScreen *screen = window.windowScene.screen;
   return !screen || screen == [UIScreen mainScreen];
}

/* Asks iOS for 120 Hz while the option is on and the game runs on the phone's screen. */
static void manic_refresh_update_link(void)
{
   bool want = manic_hz_game && manic_hz_wanted && manic_hz_running
         && manic_refresh_is_vulkan() /* OpenGL: always 60 Hz (see above) */
         && manic_refresh_may_go_up(&manic_hz_st)
         && [UIScreen mainScreen].maximumFramesPerSecond > 60
         && manic_refresh_on_phone_screen();
   if (want && !manic_hz_link)
   {
      if (@available(iOS 15.0, *))
      {
         memset(&manic_hz_link_stats, 0, sizeof(manic_hz_link_stats));
         manic_hz_link = [CADisplayLink displayLinkWithTarget:[ManicRefreshLinkTarget new]
                                                     selector:@selector(tick:)];
         manic_hz_link.preferredFrameRateRange = CAFrameRateRangeMake(120, 120, 120);
         [manic_hz_link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
         manic_game_log("Frontend", "120 Hz: asking iOS for 120 Hz");
      }
   }
   else if (!want && manic_hz_link)
   {
      [manic_hz_link invalidate];
      manic_hz_link = nil;
      memset(&manic_hz_link_stats, 0, sizeof(manic_hz_link_stats));
      manic_game_log("Frontend", "120 Hz: not asking for 120 Hz now");
   }
}

/* Sets RetroArch's swap interval, and the refresh rate its sound rate control works from
 * (120 Hz shown twice is the same 60 a second as 60 Hz shown once). */
static void manic_refresh_apply(unsigned swap)
{
   settings_t *settings           = config_get_ptr();
   video_driver_state_t *video_st = video_state_get_ptr();
   float hz                       = (swap > 1) ? 120.0f : 60.0f;
   bool bfi;
   if (     !settings || !video_st
         || !(video_st->flags & VIDEO_FLAG_ACTIVE)
         || !(video_st->av_info.timing.fps > 0.0))
      return; /* tried again at the next window */
   /* Sharper Motion: the second refresh is a black frame instead of a repeat. RetroArch's rate
    * control divides the refresh by (BFI + 1) x swap interval, so it's the same 60 a second. */
   bfi = manic_bfi_wanted && swap > 1 && manic_refresh_is_vulkan();
   settings->uints.video_swap_interval         = bfi ? 1 : swap;
   settings->uints.video_black_frame_insertion = bfi ? 1 : 0;
   settings->uints.video_bfi_dark_frames       = bfi ? 1 : 0;
   driver_ctl(RARCH_DRIVER_CTL_SET_REFRESH_RATE, &hz);
   manic_hz_applied = swap;
   manic_game_log("Frontend", "120 Hz: the screen shows frames at %u Hz, each frame is shown %s",
         manic_hz_st.hz, bfi ? "once, then a black frame (Sharper Motion)" : ((swap > 1) ? "twice" : "once"));
}

static void manic_refresh_restart_window(void)
{
#if defined(HAVE_VULKAN) && defined(HAVE_THREADS)
   manic_present_stats_t discard;
   manic_vulkan_take_present_stats(&discard);
#endif
   memset(&manic_hz_link_stats, 0, sizeof(manic_hz_link_stats));
   manic_timing_take_busy_us();
   manic_hz_window_start = cpu_features_get_time_usec();
   manic_hz_window_bad   = false;
}

/* Every pass of the draw observer: once a measuring window is over, decide. */
static void manic_refresh_tick(void)
{
   manic_present_stats_t presents;
   bool have_presents = false;
   unsigned measured, swap, shortfall;
   retro_time_t now;
   uint32_t flags;
   bool ff;

   if (!manic_hz_game || !manic_hz_running)
      return;
   flags = runloop_get_flags();
   ff    = (flags & RUNLOOP_FLAG_FASTMOTION) != 0;
   if (flags & (RUNLOOP_FLAG_SLOWMOTION | RUNLOOP_FLAG_PAUSED))
   {
      manic_hz_window_bad = true; /* a window with any of these in it says nothing */
      return;
   }
   if (ff != manic_hz_window_ff)
   {
      manic_hz_window_ff = ff;
      manic_refresh_restart_window(); /* never a window with some of each */
      return;
   }
   now = cpu_features_get_time_usec();
   if (now - manic_hz_window_start < 500000)
      return;
   if (manic_hz_window_bad || now - manic_hz_window_start > 1500000)
   {
      manic_refresh_restart_window();
      return;
   }

   if (ff)
   {
      /* Fast-forward (owner, Dec 26: 120 Hz at every speed): RetroArch shows at most
       * video_refresh_rate frames a second, so a game that went into fast-forward before
       * 120 Hz was measured stayed at 60. No frame times here (emulated mailbox), so the
       * display link says what iOS gives. Only up: a 60 is noted (the FPS counter shows it),
       * and the first normal window after fast-forward decides about it. */
      measured = (manic_refresh_is_vulkan() && manic_hz_link)
            ? manic_refresh_classify(NULL, &manic_hz_link_stats) : 0;
      if (measured == 60)
      {
         manic_hz_st.hz    = 60;
         manic_hz_st.votes = 0;
      }
      else if ((swap = manic_refresh_decide(&manic_hz_st, measured, 0)) != manic_hz_applied)
         manic_refresh_apply(swap);
      manic_refresh_update_link(); /* a rest at 60 Hz may have ended */
      manic_refresh_restart_window();
      return;
   }

   memset(&presents, 0, sizeof(presents));
#if defined(HAVE_VULKAN) && defined(HAVE_THREADS)
   if (manic_refresh_is_vulkan())
      have_presents = manic_vulkan_take_present_stats(&presents);
#endif
   if (!manic_refresh_is_vulkan() || (!have_presents && !manic_hz_link))
      measured = 60; /* OpenGL, or nothing measures this screen: once per refresh */
   else
      measured = manic_refresh_classify(have_presents ? &presents : NULL,
            manic_hz_link ? &manic_hz_link_stats : NULL);
   /* Short of 120 a second because the game itself takes nearly a whole frame's time: 60 Hz
    * wouldn't help it. */
   shortfall = (have_presents && manic_timing_take_busy_us() < 13000)
         ? manic_refresh_shortfall(&presents) : 0;
   swap = manic_refresh_decide(&manic_hz_st, measured, shortfall);
   if (swap != manic_hz_applied)
   {
      if (swap == 1 && measured == 120)
         manic_game_log("Frontend", "120 Hz: the screen took only %.0f frames a second, back to 60 Hz for %u s",
               (double)presents.gaps * 1000000000.0 / (double)presents.time_ns, manic_hz_st.rest / 2);
      manic_refresh_apply(swap);
   }
   manic_refresh_update_link();
   manic_refresh_restart_window();
}

/* The game runs / stops running (draw observer on or off: pause, background, close). */
static void manic_refresh_set_running(bool running)
{
   /* After a pause (game menu, Control Center, another app) 120 Hz gets its tries again: Low
    * Power Mode or a TV may be gone. The limit is for a screen that keeps changing while playing. */
   if (running && !manic_hz_running)
      manic_refresh_forgive(&manic_hz_st);
   manic_hz_running = running && manic_hz_game;
   manic_refresh_update_link();
   manic_refresh_restart_window();
}

/* Before a game (or a reload of it) loads: as before, until measured. Without the drivers
 * (they are made from these settings when the game loads). */
static void manic_refresh_reset_for_load(void)
{
   settings_t *settings = config_get_ptr();
   manic_refresh_reset(&manic_hz_st);
   manic_hz_applied = 1;
   if (settings)
   {
      settings->uints.video_swap_interval         = 1;
      settings->uints.video_black_frame_insertion = 0; /* Sharper Motion: only once 120 Hz is measured */
      settings->uints.video_bfi_dark_frames       = 0;
      settings->floats.video_refresh_rate         = 60.0f;
   }
}
/* end of the 120 Hz option */

/* Manic QoL: see gfx/manic_background.h. Both the app and its scenes must say so: a wrong yes would leave the game
 * standing still, also right when the app comes back (the scene's notification could be ahead of the app's state). */
bool manic_app_in_background(void)
{
   if ([UIApplication sharedApplication].applicationState != UIApplicationStateBackground)
      return false;
   for (UIScene *scene in [UIApplication sharedApplication].connectedScenes)
   {
      if (     scene.activationState == UISceneActivationStateForegroundActive
            || scene.activationState == UISceneActivationStateForegroundInactive)
         return false;
   }
   return true;
}

static void rarch_draw_observer(CFRunLoopObserverRef observer,
    CFRunLoopActivity activity, void *info)
{
   static bool waiting_noted = false;
   uint32_t runloop_flags;
   retro_time_t run_start_us = 0;
   bool limit_speed;
   int ret;

   if (get_is_libretro_going_to_stop())
      return;

   /* Manic QoL: a game that still runs waits here until the app is back (gfx/manic_background.h) */
   if (manic_app_in_background())
   {
      if (!waiting_noted)
         manic_game_log("Frontend", "the app is in the background: the running game waits");
      waiting_noted = true;
      return;
   }
   waiting_noted = false;

   manic_refresh_tick(); /* Manic QoL: the 120 Hz option */

   /* rarch_pace_active() is false (and cached) for every core but jitless
    * Flycast, so this short-circuits before touching anything else. Leave the
    * pump alone while the user is fast-forwarding or paused as well. */
   limit_speed = rarch_pace_active()
         && !(runloop_get_flags() & (RUNLOOP_FLAG_FASTMOTION
                                   | RUNLOOP_FLAG_SLOWMOTION
                                   | RUNLOOP_FLAG_PAUSED));

   if (limit_speed)
   {
      /* Other runloop sources also fire BeforeWaiting, so hold the core back
       * until its slot is due instead of running on every wake. */
      if (pace_next_allowed_us)
      {
         retro_time_t now = cpu_features_get_time_usec();

         if (now < pace_next_allowed_us)
         {
            task_queue_check();
            rarch_pace_schedule_wake(pace_next_allowed_us - now);
            return;
         }
      }
      run_start_us = cpu_features_get_time_usec();
   }
   else if (pace_next_allowed_us || pace_timer)
   {
      /* Fast-forward just took over; drop the pending slot and its timer. */
      pace_next_allowed_us = 0;
      rarch_pace_invalidate_timer();
   }

   ret = runloop_iterate();
   manic_game_log_heartbeat(ret); /* Manic QoL build: the game log's status line (every 5 s) */
   if (manic_game_log_timing_due()) /* and where the time goes, how the sound does (runloop.c) */
   {
      NSProcessInfo *process = [NSProcessInfo processInfo];
      manic_game_log_timing((int)process.thermalState, process.isLowPowerModeEnabled);
   }

   if (ret == -1)
   {
      ui_companion_cocoatouch_event_command(
            NULL, CMD_EVENT_MENU_SAVE_CURRENT_CONFIG);
//      main_exit(NULL);
//      exit(0); //禁止杀死应用
      return;
   }

   task_queue_check();

   runloop_flags = runloop_get_flags();
   if (runloop_flags & RUNLOOP_FLAG_IDLE)
      return;

   if (limit_speed)
   {
      rarch_pace_measure();

      /* Budget from the start of the run: the work already done counts towards
       * the quantum, so only the remainder is worth waiting out. */
      if (pace_period_us)
      {
         retro_time_t now = cpu_features_get_time_usec();
         retro_time_t due = run_start_us + pace_period_us;

         if (due < now)
            due = now;
         pace_next_allowed_us = due;
         rarch_pace_schedule_wake(due > now ? due - now : 1000);
         return;
      }
   }

   CFRunLoopWakeUp(CFRunLoopGetMain());
}

void rarch_start_draw_observer(void)
{
   rarch_pace_reset();
   manic_refresh_set_running(true);
   manic_timing_reset(); /* Manic QoL: the game log's timing line starts over (not paused time) */

   if (iterate_observer && CFRunLoopObserverIsValid(iterate_observer))
       return;

   if (iterate_observer != NULL)
      CFRelease(iterate_observer);
   iterate_observer = CFRunLoopObserverCreate(0, kCFRunLoopBeforeWaiting,
                                              true, 0, rarch_draw_observer, 0);
   CFRunLoopAddObserver(CFRunLoopGetMain(), iterate_observer, kCFRunLoopCommonModes);
}

void rarch_stop_draw_observer(void)
{
    rarch_pace_reset();
    manic_refresh_set_running(false);
    if (!iterate_observer || !CFRunLoopObserverIsValid(iterate_observer))
        return;
    CFRunLoopObserverInvalidate(iterate_observer);
    CFRelease(iterate_observer);
    iterate_observer = NULL;
}

void get_ios_version(int *major, int *minor)
{
   static int savedMajor, savedMinor;
   static dispatch_once_t onceToken;

   dispatch_once(&onceToken, ^ {
         NSArray *decomposed_os_version = [[UIDevice currentDevice].systemVersion componentsSeparatedByString:@"."];
         if (decomposed_os_version.count > 0)
            savedMajor = (int)[decomposed_os_version[0] integerValue];
         if (decomposed_os_version.count > 1)
            savedMinor = (int)[decomposed_os_version[1] integerValue];
      });
   if (major) *major = savedMajor;
   if (minor) *minor = savedMinor;
}

bool ios_running_on_ipad(void)
{
   return (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad);
}

/* Input helpers: This is kept here because it needs ObjC */
static void handle_touch_event(NSArray* touches)
{
#if !TARGET_OS_TV
   unsigned i;
   cocoa_input_data_t *apple = (cocoa_input_data_t*)
      input_state_get_ptr()->current_data;
   float scale               = cocoa_screen_get_native_scale();

   if (!apple)
      return;

   apple->touch_count = 0;

   for (i = 0; i < touches.count && (apple->touch_count < MAX_TOUCHES); i++)
   {
      UITouch      *touch = [touches objectAtIndex:i];
      CGPoint       coord = [touch locationInView:[touch view]];
      if (touch.phase != UITouchPhaseEnded && touch.phase != UITouchPhaseCancelled)
      {
         apple->touches[apple->touch_count   ].screen_x = coord.x * scale;
         apple->touches[apple->touch_count ++].screen_y = coord.y * scale;
      }
   }
#endif
}

#ifndef HAVE_APPLE_STORE
/* iOS7 Keyboard support */
@interface UIEvent(iOS7Keyboard)
@property(readonly, nonatomic) long long _keyCode;
@property(readonly, nonatomic) _Bool _isKeyDown;
@property(retain, nonatomic) NSString *_privateInput;
@property(nonatomic) long long _modifierFlags;
- (struct __IOHIDEvent { }*)_hidEvent;
@end

@interface UIApplication(iOS7Keyboard)
- (void)handleKeyUIEvent:(UIEvent*)event;
- (id)_keyCommandForEvent:(UIEvent*)event;
@end
#endif

@interface RApplication : UIApplication
@end

@implementation RApplication

#ifndef HAVE_APPLE_STORE
/* Keyboard handler for iOS 7. */

/* This is copied here as it isn't
 * defined in any standard iOS header */
enum
{
   NSAlphaShiftKeyMask                  = 1 << 16,
   NSShiftKeyMask                       = 1 << 17,
   NSControlKeyMask                     = 1 << 18,
   NSAlternateKeyMask                   = 1 << 19,
   NSCommandKeyMask                     = 1 << 20,
   NSNumericPadKeyMask                  = 1 << 21,
   NSHelpKeyMask                        = 1 << 22,
   NSFunctionKeyMask                    = 1 << 23,
   NSDeviceIndependentModifierFlagsMask = 0xffff0000U
};

/* This is specifically for iOS 9, according to the private headers */
-(void)handleKeyUIEvent:(UIEvent *)event
{
    /* This gets called twice with the same timestamp
     * for each keypress, that's fine for polling
     * but is bad for business with events. */
    static double last_time_stamp;

    if (last_time_stamp == event.timestamp)
       return [super handleKeyUIEvent:event];

    last_time_stamp        = event.timestamp;

    /* If the _hidEvent is NULL, [event _keyCode] will crash.
     * (This happens with the on screen keyboard). */
    if (event._hidEvent)
    {
        NSString       *ch = (NSString*)event._privateInput;
        uint32_t character = 0;
        uint32_t mod       = 0;
        NSUInteger mods    = event._modifierFlags;

        if (mods & NSAlphaShiftKeyMask)
           mod |= RETROKMOD_CAPSLOCK;
        if (mods & NSShiftKeyMask)
           mod |= RETROKMOD_SHIFT;
        if (mods & NSControlKeyMask)
           mod |= RETROKMOD_CTRL;
        if (mods & NSAlternateKeyMask)
           mod |= RETROKMOD_ALT;
        if (mods & NSCommandKeyMask)
           mod |= RETROKMOD_META;
        if (mods & NSNumericPadKeyMask)
           mod |= RETROKMOD_NUMLOCK;

        if (ch && ch.length != 0)
        {
            unsigned i;
            character = [ch characterAtIndex:0];

            apple_input_keyboard_event(event._isKeyDown,
                  (uint32_t)event._keyCode, 0, mod,
                  RETRO_DEVICE_KEYBOARD);

            for (i = 1; i < ch.length; i++)
                apple_input_keyboard_event(event._isKeyDown,
                      0, [ch characterAtIndex:i], mod,
                      RETRO_DEVICE_KEYBOARD);
        }

        apple_input_keyboard_event(event._isKeyDown,
              (uint32_t)event._keyCode, character, mod,
              RETRO_DEVICE_KEYBOARD);
    }

    [super handleKeyUIEvent:event];
}

/* This is for iOS versions < 9.0 */
- (id)_keyCommandForEvent:(UIEvent*)event
{
   /* This gets called twice with the same timestamp
    * for each keypress, that's fine for polling
    * but is bad for business with events. */
   static double last_time_stamp;

   if (last_time_stamp == event.timestamp)
      return [super _keyCommandForEvent:event];
   last_time_stamp = event.timestamp;

   /* If the _hidEvent is null, [event _keyCode] will crash.
    * (This happens with the on screen keyboard). */
   if (event._hidEvent)
   {
      NSString       *ch = (NSString*)event._privateInput;
      uint32_t character = 0;
      uint32_t mod       = 0;
      NSUInteger mods    = event._modifierFlags;

      if (mods & NSAlphaShiftKeyMask)
         mod |= RETROKMOD_CAPSLOCK;
      if (mods & NSShiftKeyMask)
         mod |= RETROKMOD_SHIFT;
      if (mods & NSControlKeyMask)
         mod |= RETROKMOD_CTRL;
      if (mods & NSAlternateKeyMask)
         mod |= RETROKMOD_ALT;
      if (mods & NSCommandKeyMask)
         mod |= RETROKMOD_META;
      if (mods & NSNumericPadKeyMask)
         mod |= RETROKMOD_NUMLOCK;

      if (ch && ch.length != 0)
      {
         unsigned i;
         character = [ch characterAtIndex:0];

         apple_input_keyboard_event(event._isKeyDown,
               (uint32_t)event._keyCode, 0, mod,
               RETRO_DEVICE_KEYBOARD);

         for (i = 1; i < ch.length; i++)
            apple_input_keyboard_event(event._isKeyDown,
                  0, [ch characterAtIndex:i], mod,
                  RETRO_DEVICE_KEYBOARD);
      }

      apple_input_keyboard_event(event._isKeyDown,
            (uint32_t)event._keyCode, character, mod,
            RETRO_DEVICE_KEYBOARD);
   }

   return [super _keyCommandForEvent:event];
}
#else
- (void)handleUIPress:(UIPress *)press withEvent:(UIPressesEvent *)event down:(BOOL)down
{
   NSString       *ch;
   uint32_t character = 0;
   uint32_t mod       = 0;
   NSUInteger mods    = 0;
   if (@available(iOS 13.4, tvOS 13.4, *))
   {
      ch = (NSString*)press.key.characters;
      mods = event.modifierFlags;
   }

   if (mods & UIKeyModifierAlphaShift)
      mod |= RETROKMOD_CAPSLOCK;
   if (mods & UIKeyModifierShift)
      mod |= RETROKMOD_SHIFT;
   if (mods & UIKeyModifierControl)
      mod |= RETROKMOD_CTRL;
   if (mods & UIKeyModifierAlternate)
      mod |= RETROKMOD_ALT;
   if (mods & UIKeyModifierCommand)
      mod |= RETROKMOD_META;
   if (mods & UIKeyModifierNumericPad)
      mod |= RETROKMOD_NUMLOCK;

   if (ch && ch.length != 0)
   {
      unsigned i;
      character = [ch characterAtIndex:0];

      apple_input_keyboard_event(down,
                                 (uint32_t)press.key.keyCode, 0, mod,
                                 RETRO_DEVICE_KEYBOARD);

      for (i = 1; i < ch.length; i++)
         apple_input_keyboard_event(down,
                                    0, [ch characterAtIndex:i], mod,
                                    RETRO_DEVICE_KEYBOARD);
   }

   if (@available(iOS 13.4, tvOS 13.4, *))
      apple_input_keyboard_event(down,
                                 (uint32_t)press.key.keyCode, character, mod,
                                 RETRO_DEVICE_KEYBOARD);
}

- (void)pressesBegan:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event
{
   for (UIPress *press in presses)
      [self handleUIPress:press withEvent:event down:YES];
   [super pressesBegan:presses withEvent:event];
}

- (void)pressesEnded:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event
{
   for (UIPress *press in presses)
      [self handleUIPress:press withEvent:event down:NO];
   [super pressesEnded:presses withEvent:event];
}
#endif

#define GSEVENT_TYPE_KEYDOWN 10
#define GSEVENT_TYPE_KEYUP 11

- (void)sendEvent:(UIEvent *)event
{
   [super sendEvent:event];
   if (@available(iOS 13.4, tvOS 13.4, *))
   {
      if (event.type == UIEventTypeHover)
         return;
   }
   if (event.allTouches.count)
      handle_touch_event(event.allTouches.allObjects);

#if __IPHONE_OS_VERSION_MAX_ALLOWED < 70000
   {
      int major, minor;
      get_ios_version(&major, &minor);

      if ((major < 7) && [event respondsToSelector:@selector(_gsEvent)])
      {
         /* Keyboard event hack for iOS versions prior to iOS 7.
          *
          * Derived from:
                  * http://nacho4d-nacho4d.blogspot.com/2012/01/
                  * catching-keyboard-events-in-ios.html
                  */
         const uint8_t *eventMem = objc_unretainedPointer([event performSelector:@selector(_gsEvent)]);
         int           eventType = eventMem ? *(int*)&eventMem[8] : 0;

         switch (eventType)
         {
            case GSEVENT_TYPE_KEYDOWN:
              case GSEVENT_TYPE_KEYUP:
               apple_input_keyboard_event(eventType == GSEVENT_TYPE_KEYDOWN,
                     *(uint16_t*)&eventMem[0x3C], 0, 0, RETRO_DEVICE_KEYBOARD);
               break;
         }
      }
   }
#endif
}

@end

#ifdef HAVE_COCOA_METAL
@implementation MetalLayerView

+ (Class)layerClass {
    return [CAMetalLayer class];
}

- (instancetype)init {
    self = [super init];
    if (self)
        [self setupMetalLayer];
    return self;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self)
        [self setupMetalLayer];
    return self;
}

- (CAMetalLayer *)metalLayer {
    return (CAMetalLayer *)self.layer;
}

- (void)setupMetalLayer {
    self.metalLayer.device = MTLCreateSystemDefaultDevice();
    self.metalLayer.contentsScale = cocoa_screen_get_native_scale();
    self.metalLayer.opaque = YES;
}

/* Manic (AirPlay): RetroArch sizes its frame as the view's points times the phone's native
 * scale and maps touches the same way, so the drawable keeps that scale in any window, also
 * on the TV's screen (UIKit can give a view its window's screen scale). */
- (void)didMoveToWindow {
    [super didMoveToWindow];
    float scale = cocoa_screen_get_native_scale();
    if (self.window && scale > 0.0f && self.metalLayer.contentsScale != scale) {
        self.contentScaleFactor = scale;
        self.metalLayer.contentsScale = scale;
    }
}

@end
#endif

#if TARGET_OS_IOS
@interface RetroArch_iOS () <MXMetricManagerSubscriber, UIPointerInteractionDelegate>
- (NSArray<CoreOptionCategory *> *_Nullable)collectCoreOptionCategories;
- (BOOL)probeCoreOptionsAtPath:(NSString *_Nonnull)corePath deleteOptFile:(BOOL)deleteOptFile;
- (void)deleteCurrentCoreOptFile;
@end
#endif

@interface RetroArch_iOS (ManicPlaybackSpeed)
- (void)restorePlaybackSpeedAfterDelay;
@end

/* Manic EMU QoL build: the FPS counter's game rate for the 3DS. The shipped Azahar core
 * (Cores/azahar.libretro.framework) counts the frames the game shows itself
 * (Core::PerfStats::game_frames: +1 each time the game swaps the top screen's framebuffer, back
 * to 0 when a game loads) but doesn't export the count, and it can't be rebuilt as shipped (its
 * source isn't fully published: CoreSource/azahar/README.md). So for that exact binary (its
 * LC_UUID) the count is read from the core's memory: Core::System::s_instance (at 0x955d768 in
 * the binary) starts with perf_stats (a std::unique_ptr<PerfStats>, null without a game), and
 * game_frames is a u32 at 0x1a5e6c in PerfStats. Both reads go through vm_read_overwrite, so an
 * unreadable address fails instead of crashing. Returns false for any other core. */
static const uint8_t manic_azahar_uuid[16] = {
   0xC6, 0xC2, 0x74, 0xC5, 0x70, 0x86, 0x38, 0xB8,
   0xA4, 0x96, 0xAD, 0x6F, 0x0F, 0x7A, 0x64, 0xDF };
#define MANIC_AZAHAR_SYSTEM_INSTANCE 0x955d768ULL /* Core::System::s_instance */
#define MANIC_AZAHAR_GAME_FRAMES     0x1a5e6cULL  /* offset of PerfStats::game_frames */

static bool manic_read_memory(uintptr_t address, void *out, size_t size)
{
   vm_size_t got = 0;
   return vm_read_overwrite(mach_task_self(), (vm_address_t)address, (vm_size_t)size,
         (vm_address_t)out, &got) == KERN_SUCCESS && got == size;
}

static bool manic_azahar_game_frames(void *lib_handle, uint64_t *count)
{
#ifdef HAVE_DYNAMIC
   Dl_info info;
   const struct mach_header_64 *mh;
   const uint8_t *cmds;
   uintptr_t slide = 0, perf_stats = 0;
   uint32_t i, off = 0, frames = 0;
   bool has_text = false, is_azahar = false;
   function_t retro_run_fn;

   if (!lib_handle)
      return false;
   retro_run_fn = dylib_proc(lib_handle, "retro_run");
   if (!retro_run_fn || !dladdr((const void *)retro_run_fn, &info) || !info.dli_fbase)
      return false;
   mh = (const struct mach_header_64 *)info.dli_fbase;
   if (mh->magic != MH_MAGIC_64)
      return false;
   cmds = (const uint8_t *)(mh + 1);
   for (i = 0; i < mh->ncmds; i++)
   {
      const struct load_command *lc;
      if (mh->sizeofcmds - off < sizeof(*lc))
         break;
      lc = (const struct load_command *)(cmds + off);
      if (lc->cmdsize < sizeof(*lc) || lc->cmdsize > mh->sizeofcmds - off)
         break;
      if (lc->cmd == LC_UUID && lc->cmdsize >= sizeof(struct uuid_command))
         is_azahar = !memcmp(((const struct uuid_command *)lc)->uuid, manic_azahar_uuid, 16);
      else if (lc->cmd == LC_SEGMENT_64 && lc->cmdsize >= sizeof(struct segment_command_64)
            && !strncmp(((const struct segment_command_64 *)lc)->segname, "__TEXT", 16))
      {
         slide    = (uintptr_t)mh - (uintptr_t)((const struct segment_command_64 *)lc)->vmaddr;
         has_text = true;
      }
      off += lc->cmdsize;
   }
   if (!is_azahar || !has_text)
      return false;
   if (manic_read_memory(slide + MANIC_AZAHAR_SYSTEM_INSTANCE, &perf_stats, sizeof(perf_stats))
         && perf_stats)
      manic_read_memory(perf_stats + MANIC_AZAHAR_GAME_FRAMES, &frames, sizeof(frames));
   *count = frames;
   return true;
#else
   (void)lib_handle;
   (void)count;
   return false;
#endif
}
/* end of the 3DS game rate */

@implementation RetroArch_iOS

#pragma mark - ApplePlatform
-(id)renderView { return _renderView; }
-(bool)hasFocus
{
    return [[UIApplication sharedApplication] applicationState] == UIApplicationStateActive;
}

- (void)setViewType:(apple_view_type_t)vt
{
    if (vt == _vt)
        return;
    
    _vt = vt;
    if (_renderView != nil)
    {
        [_renderView removeFromSuperview];
        _renderView = nil;
    }
    
    switch (vt)
    {
#ifdef HAVE_COCOA_METAL
        case APPLE_VIEW_TYPE_VULKAN:
            _renderView = [MetalLayerView new];
#if TARGET_OS_IOS
            _renderView.multipleTouchEnabled = YES;
#endif
            break;
        case APPLE_VIEW_TYPE_METAL:
        {
            MetalView *v = [MetalView new];
            v.paused                = YES;
            v.enableSetNeedsDisplay = NO;
#if TARGET_OS_IOS
            v.multipleTouchEnabled  = YES;
#endif
            _renderView = v;
        }
            break;
#endif
        case APPLE_VIEW_TYPE_OPENGL_ES:
            _renderView = (BRIDGE GLKView*)glkitview_init();
            break;
            
        case APPLE_VIEW_TYPE_NONE:
        default:
            return;
    }
    
    _renderView.translatesAutoresizingMaskIntoConstraints = NO;
    UIView *rootView = [CocoaView get].view;
    [rootView addSubview:_renderView];
#if TARGET_OS_IOS
    if (@available(iOS 13.4, *))
    {
        [_renderView addInteraction:[[UIPointerInteraction alloc] initWithDelegate:self]];
        _renderView.userInteractionEnabled = YES;
    }
#endif
    [[_renderView.topAnchor constraintEqualToAnchor:rootView.topAnchor] setActive:YES];
    [[_renderView.bottomAnchor constraintEqualToAnchor:rootView.bottomAnchor] setActive:YES];
    [[_renderView.leadingAnchor constraintEqualToAnchor:rootView.leadingAnchor] setActive:YES];
    [[_renderView.trailingAnchor constraintEqualToAnchor:rootView.trailingAnchor] setActive:YES];
    [_renderView layoutIfNeeded];
}

- (apple_view_type_t)viewType { return _vt; }

- (void)setVideoMode:(gfx_ctx_mode_t)mode
{
#ifdef HAVE_COCOA_METAL
    MetalView *metalView = (MetalView*) _renderView;
    CGFloat scale        = [[UIScreen mainScreen] scale];
    [metalView setDrawableSize:CGSizeMake(
                                          _renderView.bounds.size.width * scale,
                                          _renderView.bounds.size.height * scale
                                          )];
#endif
}

- (void)setCursorVisible:(bool)v { /* no-op for iOS */ }
- (bool)setDisableDisplaySleep:(bool)disable
{
#if TARGET_OS_TV
    [[UIApplication sharedApplication] setIdleTimerDisabled:disable];
    return YES;
#else
    return NO;
#endif
}
+ (RetroArch_iOS*)get {
    return (RetroArch_iOS*)[[LibretroCore sharedInstance] retroArch_iOS];
}

-(NSString*)documentsDirectory
{
    if (_documentsDirectory == nil)
    {
#if TARGET_OS_IOS
        NSArray *paths      = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
#elif TARGET_OS_TV
        NSArray *paths      = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES);
#endif
        _documentsDirectory = paths.firstObject;
    }
    return _documentsDirectory;
}

- (void)handleAudioSessionInterruption:(NSNotification *)notification
{
    NSNumber *type = notification.userInfo[AVAudioSessionInterruptionTypeKey];
    if (![type isKindOfClass:[NSNumber class]])
        return;
    
    if ([type unsignedIntegerValue] == AVAudioSessionInterruptionTypeBegan)
    {
        RARCH_LOG("AudioSession Interruption Began\n");
        audio_driver_stop();
    }
    else if ([type unsignedIntegerValue] == AVAudioSessionInterruptionTypeEnded)
    {
        RARCH_LOG("AudioSession Interruption Ended\n");
        audio_driver_start(false);
#ifdef HAVE_MICROPHONE
        // Manic QoL: the call stopped the microphone too. In the background iOS wouldn't give it back: resume does then
        if ([UIApplication sharedApplication].applicationState != UIApplicationStateBackground)
            microphone_driver_start();
#endif
    }
}

- (void)applicationDidFinishLaunching:(UIApplication *)application
{
    char arguments[]   = "retroarch";
    char       *argv[] = {arguments,   NULL};
    int argc           = 1;
    apple_platform     = self;
    
    if ([NSUserDefaults.standardUserDefaults boolForKey:@"restore_default_config"])
    {
        [NSUserDefaults.standardUserDefaults setBool:NO forKey:@"restore_default_config"];
        [NSUserDefaults.standardUserDefaults setObject:@"" forKey:@FILE_PATH_MAIN_CONFIG];
        
        // Get the Caches directory path
        NSArray *paths = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES);
        NSString *cachesDirectory = [paths firstObject];
        
        // Define the original and new file paths
        NSString *originalPath = [cachesDirectory stringByAppendingPathComponent:@"RetroArch/config/retroarch.cfg"];
        NSDateFormatter *dateFormatter = [[NSDateFormatter alloc] init];
        [dateFormatter setDateFormat:@"HHmm-yyMMdd"];
        NSString *timestamp = [dateFormatter stringFromDate:[NSDate date]];
        NSString *newPath = [cachesDirectory stringByAppendingPathComponent:[NSString stringWithFormat:@"RetroArch/config/RetroArch-%@.cfg", timestamp]];
        
        // File manager instance
        NSFileManager *fileManager = [NSFileManager defaultManager];
        
        // Check if the file exists and rename it
        if ([fileManager fileExistsAtPath:originalPath])
        {
            NSError *error = nil;
            if ([fileManager moveItemAtPath:originalPath toPath:newPath error:&error])
                NSLog(@"File renamed to %@", newPath);
            else
                NSLog(@"Error renaming file: %@", error.localizedDescription);
        }
        else
            NSLog(@"File does not exist at path %@", originalPath);
    }
    
    [self setDelegate:self];
    
    /* Setup window */
    self.window        = [[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];
    [self.window makeKeyAndVisible];
    
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(handleAudioSessionInterruption:) name:AVAudioSessionInterruptionNotification object:[AVAudioSession sharedInstance]];
    
    [self showGameView];
    
    rarch_main(argc, argv, NULL);
    
    uico_driver_state_t *uico_st     = uico_state_get_ptr();
    rarch_setting_t *appicon_setting = menu_setting_find_enum(MENU_ENUM_LABEL_APPICON_SETTINGS);
    struct string_list *icons;
    if (               appicon_setting
        && uico_st->drv
        && uico_st->drv->get_app_icons
        && (icons = uico_st->drv->get_app_icons())
        && icons->size > 1)
    {
        int i;
        size_t _len    = 0;
        char *options = NULL;
        const char *icon_name;
        
        appicon_setting->default_value.string = icons->elems[0].data;
        icon_name = [[application alternateIconName] cStringUsingEncoding:kCFStringEncodingUTF8]; /* need to ask uico_st for this */
        for (i = 0; i < (int)icons->size; i++)
        {
            _len += strlen(icons->elems[i].data) + 1;
            if (string_is_equal(icon_name, icons->elems[i].data))
                appicon_setting->value.target.string = icons->elems[i].data;
        }
        options = (char*)calloc(_len, sizeof(char));
        string_list_join_concat(options, _len, icons, "|");
        if (appicon_setting->values)
            free((void*)appicon_setting->values);
        appicon_setting->values = options;
    }
    
    rarch_start_draw_observer();
    
#if TARGET_OS_TV
    update_topshelf();
#endif
    
#if TARGET_OS_IOS
    if (@available(iOS 13.0, *))
        [MXMetricManager.sharedManager addSubscriber:self];
#endif
    
#ifdef HAVE_MFI
    extern void *apple_gamecontroller_joypad_init(void *data);
    apple_gamecontroller_joypad_init(NULL);
    if (@available(macOS 11, iOS 14, tvOS 14, *))
    {
        [[NSNotificationCenter defaultCenter] addObserverForName:GCMouseDidConnectNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(NSNotification *note)
         {
            GCMouse *mouse = note.object;
            mouse.mouseInput.mouseMovedHandler = ^(GCMouseInput * _Nonnull mouse, float delta_x, float delta_y)
            {
                cocoa_input_data_t *apple = (cocoa_input_data_t*) input_state_get_ptr()->current_data;
                if (!apple)
                    return;
                apple->window_pos_x      += (int16_t)delta_x;
                apple->window_pos_y      -= (int16_t)delta_y;
            };
            mouse.mouseInput.leftButton.pressedChangedHandler = ^(GCControllerButtonInput * _Nonnull button, float value, BOOL pressed)
            {
                cocoa_input_data_t *apple = (cocoa_input_data_t*) input_state_get_ptr()->current_data;
                if (!apple)
                    return;
                if (pressed)
                    apple->mouse_buttons |= (1 << 0);
                else
                    apple->mouse_buttons &= ~(1 << 0);
            };
            mouse.mouseInput.rightButton.pressedChangedHandler = ^(GCControllerButtonInput * _Nonnull button, float value, BOOL pressed)
            {
                cocoa_input_data_t *apple = (cocoa_input_data_t*) input_state_get_ptr()->current_data;
                if (!apple)
                    return;
                if (pressed)
                    apple->mouse_buttons |= (1 << 1);
                else
                    apple->mouse_buttons &= ~(1 << 1);
            };
        }];
    }
#endif
}

- (void)applicationDidEnterBackground:(UIApplication *)application
{
#if TARGET_OS_TV
    update_topshelf();
#endif
    rarch_stop_draw_observer();
    command_event(CMD_EVENT_SAVE_FILES, NULL);
}

- (void)applicationWillTerminate:(UIApplication *)application
{
    rarch_stop_draw_observer();
    retroarch_main_quit();
}

- (void)applicationWillResignActive:(UIApplication *)application
{
    self.bgDate = [NSDate date];
    rarch_stop_draw_observer();
}

- (void)applicationDidBecomeActive:(UIApplication *)application
{
    rarch_start_draw_observer();
    NSError *error;
    settings_t *settings            = config_get_ptr();
    bool ui_companion_start_on_boot = settings->bools.ui_companion_start_on_boot;
    
    if (settings->bools.audio_respect_silent_mode)
        [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryAmbient error:&error];
    else
        [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayback error:&error];
    
    if (!ui_companion_start_on_boot)
        [self showGameView];
    
#ifdef HAVE_CLOUDSYNC
    if (self.bgDate)
    {
        if (   [[NSDate date] timeIntervalSinceDate:self.bgDate] > 60.0f
            && (   !(runloop_get_flags() & RUNLOOP_FLAG_CORE_RUNNING)
                || retroarch_ctl(RARCH_CTL_IS_DUMMY_CORE, NULL)))
            task_push_cloud_sync();
        self.bgDate = nil;
    }
#endif
}

-(BOOL)openRetroArchURL:(NSURL *)url
{
    if ([url.host isEqualToString:@"topshelf"])
    {
        NSURLComponents *comp = [[NSURLComponents alloc] initWithURL:url resolvingAgainstBaseURL:NO];
        NSString *ns_path, *ns_core_path;
        char path[PATH_MAX_LENGTH];
        char core_path[PATH_MAX_LENGTH];
        content_ctx_info_t content_info = { 0 };
        for (NSURLQueryItem *q in comp.queryItems)
        {
            if ([q.name isEqualToString:@"path"])
                ns_path = q.value;
            else if ([q.name isEqualToString:@"core_path"])
                ns_core_path = q.value;
        }
        if (!ns_path || !ns_core_path)
            return NO;
        fill_pathname_expand_special(path, [ns_path UTF8String], sizeof(path));
        fill_pathname_expand_special(core_path, [ns_core_path UTF8String], sizeof(core_path));
        RARCH_LOG("TopShelf told us to open %s with %s\n", path, core_path);
        return task_push_load_content_with_new_core_from_companion_ui(core_path, path,
                                                                      NULL, NULL, NULL,
                                                                      &content_info, NULL, NULL);
    }
    return NO;
}

-(BOOL)application:(UIApplication *)app openURL:(NSURL *)url options:(NSDictionary<UIApplicationOpenURLOptionsKey, id> *)options {
    if ([[url scheme] isEqualToString:@"retroarch"])
        return [self openRetroArchURL:url];
    
    NSFileManager *manager = [NSFileManager defaultManager];
    NSString     *filename = (NSString*)url.path.lastPathComponent;
    NSError         *error = nil;
    settings_t *settings   = config_get_ptr();
    char fullpath[PATH_MAX_LENGTH] = {0};
    fill_pathname_join_special(fullpath, settings->paths.directory_core_assets, [filename UTF8String], sizeof(fullpath));
    NSString  *destination = [NSString stringWithUTF8String:fullpath];
    /* Copy file to documents directory if it's not already
     * inside Documents directory */
    if ([url startAccessingSecurityScopedResource])
    {
        if (![[url path] containsString: self.documentsDirectory])
            if (![manager fileExistsAtPath:destination])
                [manager copyItemAtPath:[url path] toPath:destination error:&error];
        [url stopAccessingSecurityScopedResource];
    }
    task_push_dbscan(
                     settings->paths.directory_playlist,
                     settings->paths.path_content_database,
                     fullpath,
                     false,
                     false,
                     NULL);
    return true;
}

- (void)navigationController:(UINavigationController *)navigationController willShowViewController:(UIViewController *)viewController animated:(BOOL)animated
{
#if TARGET_OS_IOS
    [self setToolbarHidden:![[viewController toolbarItems] count] animated:YES];
#endif
}

- (void)showGameView
{
    [self popToRootViewControllerAnimated:NO];
    
#if TARGET_OS_IOS
    [self setToolbarHidden:true animated:NO];
    [[UIApplication sharedApplication] setStatusBarHidden:true withAnimation:UIStatusBarAnimationNone];
    [[UIApplication sharedApplication] setIdleTimerDisabled:true];
#endif
    
    [self.window setRootViewController:[CocoaView get]];
    
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1.0 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        command_event(CMD_EVENT_AUDIO_START, NULL);
    });
}

- (void)supportOtherAudioSessions { }

#if TARGET_OS_IOS
- (void)didReceiveMetricPayloads:(NSArray<MXMetricPayload *> *)payloads API_AVAILABLE(ios(13.0))
{
    for (MXMetricPayload *payload in payloads)
    {
        NSString *json = [[NSString alloc] initWithData:[payload JSONRepresentation] encoding:kCFStringEncodingUTF8];
        RARCH_LOG("Got Metric Payload:\n%s\n", [json cStringUsingEncoding:kCFStringEncodingUTF8]);
    }
}

- (void)didReceiveDiagnosticPayloads:(NSArray<MXDiagnosticPayload *> *)payloads API_AVAILABLE(ios(14.0))
{
    for (MXDiagnosticPayload *payload in payloads)
    {
        NSString *json = [[NSString alloc] initWithData:[payload JSONRepresentation] encoding:kCFStringEncodingUTF8];
        RARCH_LOG("Got Diagnostic Payload:\n%s\n", [json cStringUsingEncoding:kCFStringEncodingUTF8]);
    }
}

- (UIPointerStyle *)pointerInteraction:(UIPointerInteraction *)interaction styleForRegion:(UIPointerRegion *)region API_AVAILABLE(ios(13.4))
{
    cocoa_input_data_t *apple = (cocoa_input_data_t*) input_state_get_ptr()->current_data;
    if (!apple)
        return nil;
    if (apple->mouse_grabbed)
        return [UIPointerStyle hiddenPointerStyle];
    return nil;
}

- (UIPointerRegion *)pointerInteraction:(UIPointerInteraction *)interaction
                       regionForRequest:(UIPointerRegionRequest *)request
                          defaultRegion:(UIPointerRegion *)defaultRegion API_AVAILABLE(ios(13.4))
{
    cocoa_input_data_t *apple = (cocoa_input_data_t*) input_state_get_ptr()->current_data;
    if (!apple || apple->mouse_grabbed)
        return nil;
    CGPoint location = [apple_platform.renderView convertPoint:[request location] fromView:nil];
    apple->touches[0].screen_x = (int16_t)(location.x * [[UIScreen mainScreen] scale]);
    apple->touches[0].screen_y = (int16_t)(location.y * [[UIScreen mainScreen] scale]);
    apple->window_pos_x = (int16_t)(location.x * [[UIScreen mainScreen] scale]);
    apple->window_pos_y = (int16_t)(location.y * [[UIScreen mainScreen] scale]);
    return [UIPointerRegion regionWithRect:[apple_platform.renderView bounds] identifier:@"game view"];
}
#endif

static BOOL LibretroInitial = false;
static BOOL RespectSilentMode = false;
// App-level pause/resume. RUNLOOP_FLAG_PAUSED can lag until the next iterate,
// so resume() then immediate isPaused() would otherwise still report paused.
static BOOL ManicPaused = false;
- (void)startWithCustomSaveDir:(NSString *_Nullable)customSaveDir {
    if (LibretroInitial) {
        return;
    }
    
    //防止音频驱动加载的时候中断别的应用的音频
    [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryAmbient error:nil];
    
    LibretroInitial = true;
    ManicPaused = false;
    set_libretro_is_going_to_stop(false);
    char arguments[]   = "retroarch";
    char       *argv[] = {arguments,   NULL};
    int argc           = 1;
    apple_platform     = self;
    
    [CocoaView get].view.frame = [[UIScreen mainScreen] bounds];
    
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(handleAudioSessionInterruption:) name:AVAudioSessionInterruptionNotification object:[AVAudioSession sharedInstance]];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(handleAudioSessionRouteChange:) name:AVAudioSessionRouteChangeNotification object:[AVAudioSession sharedInstance]];
    
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1.0 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (!LibretroInitial)
            return;
        command_event(CMD_EVENT_AUDIO_START, NULL);
    });
    
    extern void manic_input_set_deinit(void);
    manic_input_set_deinit();
    extern void manic_input_release_all(void);
    manic_input_release_all(); /* Manic QoL: nothing is pressed when a game starts */
    
    if (customSaveDir) {
        set_custom_save_dir(customSaveDir.UTF8String);
    } else {
        set_custom_save_dir(NULL);
    }
    
    rarch_main(argc, argv, NULL);
    /* Content is loaded after this; start the iterate pump in loadGame.
     * Starting it here left VRR (from the last jitless session's cfg)
     * pumping a half-inited core and can deadlock the next launch. */
}

// Manic QoL: while a game uses the microphone, iOS sends its sound to the earpiece, as for a phone call, unless
// headphones or another speaker are connected. A game's sound doesn't belong there: use the speaker then. iOS drops
// this again by itself when something is connected.
- (void)handleAudioSessionRouteChange:(NSNotification *)notification
{
    dispatch_async(dispatch_get_main_queue(), ^{ // it comes on another thread
        AVAudioSession *session = [AVAudioSession sharedInstance];
        if (!LibretroInitial || ![session.category isEqualToString:AVAudioSessionCategoryPlayAndRecord])
            return;
        for (AVAudioSessionPortDescription *output in session.currentRoute.outputs)
        {
            if (![output.portType isEqualToString:AVAudioSessionPortBuiltInReceiver])
                continue;
            NSError *error = nil;
            if (![session overrideOutputAudioPort:AVAudioSessionPortOverrideSpeaker error:&error])
                RARCH_WARN("The sound stays on the earpiece: %s\n", error.localizedDescription.UTF8String);
            break;
        }
    });
}

- (void)pause {
    if (!LibretroInitial) { return; }
    manic_game_log("Frontend", "pause");
    ManicPaused = YES;
    command_event(CMD_EVENT_PAUSE, NULL);
    rarch_stop_draw_observer();
}

- (BOOL)isPaused {
    return ManicPaused;
}

// A display shader to apply right after the next game load (see setShaderAfterNextLoad:).
static BOOL hasShaderAfterNextLoad = NO;
static NSString *_Nullable shaderAfterNextLoad = nil;
// Manic QoL: a display shader that was set while the app was in the background (see setShaderWith:).
static BOOL hasShaderAfterResume = NO;
static NSString *_Nullable shaderAfterResume = nil;

- (void)stop {
    hasShaderAfterNextLoad = NO; // never carry a pending shader into the next game
    shaderAfterNextLoad = nil;
    hasShaderAfterResume = NO;
    shaderAfterResume = nil;
    needToLoadStatePath = nil; // nor a reload that was waiting for a resume (the next game would load this one's state)
    if (!LibretroInitial) { return; }
    manic_game_log("Frontend", "stop: closing the game");
    LibretroInitial = false;
    ManicPaused = false;
    set_libretro_is_going_to_stop(true);
    /* Stop the pump before unload so iterate cannot re-enter Flycast
     * while CLOSE_CONTENT waits on the same thread. */
    rarch_stop_draw_observer();
    manic_hz_game   = false; // Manic QoL: the 120 Hz option, until the next game sets it up
    manic_hz_wanted = false;
    manic_refresh_reset_for_load();
    command_event(CMD_EVENT_CLOSE_CONTENT, NULL);
    command_event(CMD_EVENT_UNLOAD_CORE, NULL);
    main_exit(NULL);
    extern void manic_motion_stop(void);
    manic_motion_stop();
    manic_game_log("Frontend", "stop: done");
    self.gamePath = nil;
    self.corePath = nil;
    [[NSNotificationCenter defaultCenter] removeObserver:self name:AVAudioSessionInterruptionNotification object:[AVAudioSession sharedInstance]];
    [[NSNotificationCenter defaultCenter] removeObserver:self name:AVAudioSessionRouteChangeNotification object:[AVAudioSession sharedInstance]];
}

- (void)resume {
    if (!LibretroInitial) { return; }
    // Manic QoL: something finished after the app was left (gfx/manic_background.h). The app resumes the game again
    // when it's back (UIScene.didActivate in PlayViewController).
    if (manic_app_in_background()) {
        manic_game_log("Frontend", "resume: the app is in the background, so not yet");
        return;
    }
    manic_game_log("Frontend", "resume%s", needToLoadStatePath ? ": reloading the game, then loading its state" : "");

    ManicPaused = NO;

    rarch_start_draw_observer();

    // UNPAUSE clears RUNLOOP_FLAG_PAUSED immediately; RESUME only closes the RA menu.
    command_event(CMD_EVENT_UNPAUSE, NULL);
    command_event(CMD_EVENT_RESUME, NULL);
    // Manic QoL: iOS can have stopped the sound and the microphone meanwhile (a call, the background). RetroArch starts
    // them again when its own menu closes, and this app has none of its menus, so nothing did.
    if (audio_state_get_ptr()->context_audio_data)
        audio_driver_start(false);
#ifdef HAVE_MICROPHONE
    microphone_driver_start(); // does nothing when the game doesn't use one
#endif
    if (needToLoadStatePath) {
        [self loadGame:self.gamePath corePath:self.corePath completion:nil];
        [self restorePlaybackSpeedAfterDelay];
        
        if (needToLoadStateDelay > 0) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(needToLoadStateDelay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [self loadState:needToLoadStatePath];
                needToLoadStatePath = nil;
            });
        } else {
            [self loadState:needToLoadStatePath];
            needToLoadStatePath = nil;
        }
    } else {
        [self restorePlaybackSpeedAfterDelay];
    }
    if (hasShaderAfterResume)
        [self setShaderWith:shaderAfterResume];
}

- (void)setShaderAfterNextLoad:(NSString *_Nullable)path {
    hasShaderAfterNextLoad = YES;
    shaderAfterNextLoad = path;
}

- (double)framesPerSecond {
    // RetroArch counts every frame the core hands to the video driver (frame_count), so the
    // difference between two calls over the time between them is the game's frame rate,
    // including fast-forward. Called on the main thread, like the runloop that counts.
    static retro_time_t lastTime = 0;
    static uint64_t lastCount = 0;
    video_driver_state_t *video_st = video_state_get_ptr();
    retro_time_t now = cpu_features_get_time_usec();
    uint64_t count = video_st ? video_st->frame_count : 0;
    double fps = -1;
    if (lastTime > 0 && now > lastTime && count >= lastCount)
        fps = (double)(count - lastCount) * 1000000.0 / (double)(now - lastTime);
    lastTime = now;
    lastCount = count; // also resyncs after the counter restarts (game reloaded)
    return fps;
}

- (double)gameFramesPerSecond {
    // The frames per second in which the game itself drew something new (the FPS counter's
    // game rate), since the previous call. Three sources:
    //  - a core that counts them itself exports retro_manic_game_frame_count (QoL build of
    //    melonDS DS: the 3D frames the game finished);
    //  - the shipped Azahar core (3DS) counts them too, read from its memory
    //    (manic_azahar_game_frames: the frames the game showed on the top screen);
    //  - otherwise the video driver compares each software frame with the one before
    //    (gfx/video_game_frames.h; mGBA for GB, GBC and GBA), only while this keeps asking.
    // -1 when nothing new was drawn (e.g. a DS screen without 3D, a still GBA screen), when the
    // frames can't be looked at (hardware-rendered, no count), and on the first call after a
    // change. Called on the main thread, like the runloop that runs the core.
    static retro_time_t lastTime = 0;
    static uint64_t lastCount = 0;
    static int lastSource = 0; // 1 = the core's own count, 2 = compared frames, 3 = Azahar's count
    uint64_t (*coreCount)(void) = NULL;
    void *lib = NULL;
#ifdef HAVE_DYNAMIC
    runloop_state_t *runloop_st = runloop_state_get_ptr();
    if (runloop_st)
        lib = runloop_st->lib_handle;
    if (lib)
        coreCount = (uint64_t (*)(void))dylib_proc(lib, "retro_manic_game_frame_count");
#endif
    uint64_t count = 0;
    int source;
    if (coreCount) {
        count = coreCount();
        source = 1;
    } else if (manic_azahar_game_frames(lib, &count)) {
        source = 3;
    } else {
        video_driver_want_game_frames();
        video_driver_get_game_frames(&count, NULL);
        source = 2;
    }
    retro_time_t now = cpu_features_get_time_usec();
    double fps = -1;
    if (source == lastSource && lastTime > 0 && now > lastTime && count > lastCount)
        fps = (double)(count - lastCount) * 1000000.0 / (double)(now - lastTime);
    lastTime = now;
    lastCount = count; // also resyncs after a count restarts (game reloaded)
    lastSource = source;
    return fps;
}

- (void)setHighRefreshRate:(BOOL)enabled {
    // Manic QoL: the 120 Hz option (see manic_refresh_tick). Called before each game, and
    // when the option changes during one.
    if (!manic_hz_game || manic_hz_wanted != (bool)enabled)
    {
        manic_game_log("Frontend", "120 Hz option: %s", enabled ? "on" : "off");
        manic_refresh_forgive(&manic_hz_st); // switched (settings, Auto Cool-Down): earlier drops to 60 don't count
    }
    manic_hz_game   = true;
    manic_hz_wanted = enabled;
    manic_hz_running = manic_hz_running || (iterate_observer && CFRunLoopObserverIsValid(iterate_observer));
    manic_refresh_update_link();
}

- (void)setSharperMotion:(BOOL)enabled {
    // Manic QoL: Sharper Motion (see manic_bfi_wanted). Called before each game and when it changes;
    // the app also asks for 120 Hz while it's on (setHighRefreshRate:).
    if (manic_bfi_wanted == (bool)enabled)
        return;
    manic_bfi_wanted = enabled;
    manic_game_log("Frontend", "Sharper Motion: %s", enabled ? "on" : "off");
    if (manic_hz_applied > 1)
        manic_refresh_apply(manic_hz_applied); // at 120 Hz now: switch at once
}

- (void)setHDREnabled:(BOOL)enabled paperWhiteNits:(float)nits vividColors:(BOOL)vivid {
    // Manic QoL: HDR. The Vulkan driver compares video_hdr_enable every frame and rebuilds its
    // swapchain (HDR10 or SDR) when it changed. The brightness and the colors it only reads when it
    // starts, so a running driver is told (until build 350 they waited for the next game start).
    // Where HDR can't be shown (no HDR10 swapchain format, or an OpenGL driver), it stays SDR.
    settings_t *settings           = config_get_ptr();
    video_driver_state_t *video_st = video_state_get_ptr();
    if (!settings)
        return;
    if (nits < 80.0f)  nits = 80.0f;
    if (nits > 600.0f) nits = 600.0f;
    if (settings->bools.video_hdr_enable != (bool)enabled
          || settings->floats.video_hdr_paper_white_nits != nits
          || settings->bools.video_hdr_expand_gamut != (bool)vivid)
        manic_game_log("Frontend", "HDR: %s, normal white %.0f nits, %s colors%s", enabled ? "on" : "off", (double)nits,
              vivid ? "vivid" : "natural",
              video_driver_supports_hdr() ? "" : " (this screen/driver can't show HDR: stays SDR)");
    configuration_set_float(settings, settings->floats.video_hdr_paper_white_nits, nits);
    configuration_set_bool(settings, settings->bools.video_hdr_expand_gamut, vivid);
    configuration_set_bool(settings, settings->bools.video_hdr_enable, enabled);
    if (video_st && video_st->data && (video_st->flags & VIDEO_FLAG_ACTIVE) && video_st->poke)
    {
        if (video_st->poke->set_hdr_paper_white_nits)
            video_st->poke->set_hdr_paper_white_nits(video_st->data, nits);
        if (video_st->poke->set_hdr_expand_gamut)
            video_st->poke->set_hdr_expand_gamut(video_st->data, vivid);
    }
}

- (double)displayRefreshRate {
    return manic_hz_game ? (double)manic_hz_st.hz : 0.0;
}

- (BOOL)loadGame:(NSString *_Nonnull)gamePath corePath:(NSString *_Nonnull)corePath completion:(void(^ _Nullable)(NSDictionary *_Nullable))completion {
    settings_t *settings = config_get_ptr();
    manic_refresh_reset_for_load(); // Manic QoL: the 120 Hz option starts each load at 60 Hz
    settings->bools.video_font_enable = false;//禁用通知
    settings->bools.audio_respect_silent_mode = RespectSilentMode;
    set_custom_save_ext(g_customSaveExtension ? g_customSaveExtension.UTF8String : NULL);
    content_ctx_info_t content_info;
    content_info.argc        = 0;
    content_info.argv        = NULL;
    content_info.args        = NULL;
    content_info.environ_get = NULL;
    
    NSError *error;
    AVAudioSessionCategoryOptions options = AVAudioSessionCategoryOptionMixWithOthers |
    AVAudioSessionCategoryOptionAllowBluetoothA2DP |
    AVAudioSessionCategoryOptionAllowAirPlay;
    if (RespectSilentMode) {
        [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryAmbient withOptions:options error:&error];
    } else {
        [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayback withOptions:options error:&error];
    }
    
    manic_game_log("Frontend", "load game: %s, core %s",
                   gamePath.lastPathComponent.UTF8String ?: "?", corePath.lastPathComponent.UTF8String ?: "?");
    bool loaded = task_push_load_content_with_new_core_from_menu(corePath.UTF8String,
                                                   gamePath.UTF8String,
                                                   &content_info,
                                                   CORE_TYPE_PLAIN,
                                                   NULL,
                                                   NULL);
    manic_game_log("Frontend", "load game: %s", loaded ? "done" : "FAILED");
    rarch_start_draw_observer();
    
    self.gamePath = gamePath;
    self.corePath = corePath;
    
    // The content (and its video driver) is loaded now: apply a shader asked for this load.
    if (hasShaderAfterNextLoad) {
        NSString *path = shaderAfterNextLoad;
        hasShaderAfterNextLoad = NO;
        shaderAfterNextLoad = nil;
        [self setShaderWith:path];
    }
    
    //核心信息
    core_info_t *core_info      = NULL;
    core_info_get_current_core(&core_info);
    
    if (completion) {
        completion(nil);
    }
    return YES;
}

- (void)loadCoreWithoutContent:(NSString *_Nonnull)corePath {
    settings_t *settings = config_get_ptr();
    settings->bools.video_font_enable = false;//禁用通知
    settings->bools.audio_respect_silent_mode = RespectSilentMode;
    set_custom_save_ext(g_customSaveExtension ? g_customSaveExtension.UTF8String : NULL);
    // 直接调用RetroArch的无内容核心加载函数
    task_push_load_contentless_core_from_menu(corePath.UTF8String);
    rarch_start_draw_observer();
}

- (void)loadCoreWithoutRunning:(NSString *_Nonnull)corePath {
    content_ctx_info_t content_info;
    content_info.argc        = 0;
    content_info.argv        = NULL;
    content_info.args        = NULL;
    content_info.environ_get = NULL;
    // 设置核心路径并通过 CMD_EVENT_LOAD_CORE 加载动态库，触发 retro_set_environment
    // 使核心有机会注册其 core options，但不加载任何游戏内容
    task_push_load_new_core(corePath.UTF8String, NULL, &content_info, CORE_TYPE_PLAIN, NULL, NULL);
}

/// 从当前 runloop 的 core_options 组装 UI 数据。字符串已在 manager 内 strdup，dylib 关闭后仍可读。
- (NSArray<CoreOptionCategory *> *_Nullable)collectCoreOptionCategories {
    runloop_state_t *runloop_st = runloop_state_get_ptr();
    core_option_manager_t *opt = runloop_st ? runloop_st->core_options : NULL;
    if (!opt || opt->size == 0)
        return nil;

    NSMutableArray<CoreOptionCategory *> *categories = [NSMutableArray array];
    NSMutableArray<CoreOption *> *uncategorizedOptions = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSMutableArray<CoreOption *> *> *categoryOptionsMap = [NSMutableDictionary dictionary];

    for (size_t i = 0; i < opt->size; i++) {
        struct core_option *option = &opt->opts[i];
        if (!option->key)
            continue;

        CoreOption *coreOption        = [[CoreOption alloc] init];
        coreOption.key                = @(option->key);
        coreOption.index              = (NSInteger)option->index;
        coreOption.visible            = core_option_manager_get_visible(opt, i);

        BOOL isCategorized            = option->category_key != NULL;
        const char *desc              = core_option_manager_get_desc(opt, i, isCategorized);
        coreOption.desc               = desc ? @(desc) : @"";

        const char *info              = core_option_manager_get_info(opt, i, isCategorized);
        coreOption.info               = info ? @(info) : @"";

        const char *val               = core_option_manager_get_val(opt, i);
        coreOption.value              = val ? @(val) : @"";

        const char *valLabel          = core_option_manager_get_val_label(opt, i);
        coreOption.label              = valLabel ? @(valLabel) : @"";

        coreOption.defaultValue       = coreOption.value;
        coreOption.defaultLabel       = coreOption.label;
        if (option->vals && option->default_index < option->vals->size) {
            const char *defaultVal = option->vals->elems[option->default_index].data;
            coreOption.defaultValue = defaultVal ? @(defaultVal) : coreOption.value;
            const char *defaultLabel = (option->val_labels && option->default_index < option->val_labels->size)
                ? option->val_labels->elems[option->default_index].data
                : defaultVal;
            coreOption.defaultLabel = defaultLabel ? @(defaultLabel) : coreOption.defaultValue;
        }

        NSMutableArray<Options *> *optItems = [NSMutableArray array];
        if (option->vals) {
            for (size_t j = 0; j < option->vals->size; j++) {
                const char *v = option->vals->elems[j].data;
                const char *l = (option->val_labels && j < option->val_labels->size)
                                    ? option->val_labels->elems[j].data : NULL;
                Options *opt_item  = [[Options alloc] init];
                opt_item.value = v ? @(v) : @"";
                opt_item.label = l ? @(l) : (v ? @(v) : @"");
                [optItems addObject:opt_item];
            }
        }
        coreOption.options = [optItems copy];

        if (option->category_key) {
            NSString *catKey = @(option->category_key);
            NSMutableArray<CoreOption *> *catOpts = categoryOptionsMap[catKey];
            if (!catOpts) {
                catOpts = [NSMutableArray array];
                categoryOptionsMap[catKey] = catOpts;
            }
            [catOpts addObject:coreOption];
        } else {
            [uncategorizedOptions addObject:coreOption];
        }
    }

    if (uncategorizedOptions.count > 0) {
        CoreOptionCategory *cat = [[CoreOptionCategory alloc] init];
        cat.title   = @"";
        cat.desc    = @"";
        cat.info    = @"";
        cat.index   = 0;
        cat.options = [uncategorizedOptions copy];
        cat.visible = YES;
        [categories addObject:cat];
    }

    for (size_t i = 0; i < opt->cats_size; i++) {
        struct core_category *cat_def = &opt->cats[i];
        if (!cat_def->key)
            break;

        NSString *catKey = @(cat_def->key);
        NSMutableArray<CoreOption *> *catOpts = categoryOptionsMap[catKey];

        CoreOptionCategory *cat = [[CoreOptionCategory alloc] init];
        const char *catDesc     = core_option_manager_get_category_desc(opt, cat_def->key);
        cat.title               = catDesc ? @(catDesc) : catKey;
        cat.desc                = catKey;
        const char *catInfo     = core_option_manager_get_category_info(opt, cat_def->key);
        cat.info                = catInfo ? @(catInfo) : @"";
        cat.index               = (NSInteger)categories.count;
        cat.options             = catOpts ? [catOpts copy] : @[];
        cat.visible             = core_option_manager_get_category_visible(opt, cat_def->key);
        [categories addObject:cat];
    }

    return categories.count > 0 ? [categories copy] : nil;
}

/// Load the core dylib and call retro_set_environment (and retro_init if needed)
/// so SET_CORE_OPTIONS* / SET_VARIABLES populate the runloop.
/// Does not load content, so supports_no_game is not required.
- (BOOL)probeCoreOptionsAtPath:(NSString *_Nonnull)corePath deleteOptFile:(BOOL)deleteOptFile {
    if (corePath.length == 0)
        return NO;

    const char *path = corePath.UTF8String;
    path_set(RARCH_PATH_CORE, path);

    dylib_t lib = dylib_load(path);
    if (!lib)
        return NO;

    void (*get_system_info)(struct retro_system_info *) =
        (void (*)(struct retro_system_info *))dylib_proc(lib, "retro_get_system_info");
    void (*set_environment)(retro_environment_t) =
        (void (*)(retro_environment_t))dylib_proc(lib, "retro_set_environment");
    void (*core_init)(void) =
        (void (*)(void))dylib_proc(lib, "retro_init");
    void (*core_deinit)(void) =
        (void (*)(void))dylib_proc(lib, "retro_deinit");

    if (!get_system_info || !set_environment) {
        dylib_close(lib);
        return NO;
    }

    struct retro_system_info info;
    memset(&info, 0, sizeof(info));
    get_system_info(&info);

    // library_name is used to build config/CoreName/CoreName.opt
    runloop_state_t *runloop_st = runloop_state_get_ptr();
    runloop_st->flags &= ~RUNLOOP_FLAG_IGNORE_ENVIRONMENT_CB;
    if (info.library_name) {
        strlcpy(runloop_st->current_library_name, info.library_name,
                sizeof(runloop_st->current_library_name));
        runloop_st->system.info.library_name = runloop_st->current_library_name;
    }
    if (info.library_version) {
        strlcpy(runloop_st->current_library_version, info.library_version,
                sizeof(runloop_st->current_library_version));
        runloop_st->system.info.library_version = runloop_st->current_library_version;
    }

    if (deleteOptFile)
        [self deleteCurrentCoreOptFile];

    // DeSmuME and similar cores register options inside set_environment
    set_environment(runloop_environment_cb);

    BOOL did_init = NO;
    // DOSBox-pure only calls set_variables() inside retro_init → SET_CORE_OPTIONS_V2
    if (!(runloop_st->core_options && runloop_st->core_options->size > 0) && core_init) {
        core_init();
        did_init = YES;
    }

    BOOL ok = runloop_st->core_options && runloop_st->core_options->size > 0;
    /* Same Apple Flycast jitless trap as runloop_event_deinit_core: do not
     * retro_deinit() or the next in-process launch deadlocks. */
    if (did_init && core_deinit
        && [corePath rangeOfString:@"flycast-jitless"].location == NSNotFound)
        core_deinit();
    dylib_close(lib);
    return ok;
}

- (void)deleteCurrentCoreOptFile {
    runloop_state_t *runloop_st = runloop_state_get_ptr();
    NSString *optPath = nil;
    if (runloop_st && runloop_st->core_options && runloop_st->core_options->conf_path[0]) {
        optPath = @(runloop_st->core_options->conf_path);
    } else if (runloop_st && runloop_st->current_library_name[0]) {
        NSString *workspace = self.workspace;
        if (workspace.length == 0)
            workspace = [NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:@"Libretro"];
        optPath = [NSString stringWithFormat:@"%@/config/%s/%s.opt",
                   workspace,
                   runloop_st->current_library_name,
                   runloop_st->current_library_name];
    }
    if (optPath.length > 0)
        [[NSFileManager defaultManager] removeItemAtPath:optPath error:nil];
}

- (NSArray<CoreOptionCategory *> *_Nullable)getCoreOptions:(NSString *_Nonnull)corePath {
    return [self getCoreOptions:corePath resetOptFile:NO];
}

- (NSArray<CoreOptionCategory *> *_Nullable)getCoreOptions:(NSString *_Nonnull)corePath resetOptFile:(BOOL)resetOptFile {
    if (corePath.length == 0)
        return nil;

    runloop_state_t *runloop_st = runloop_state_get_ptr();
    BOOL coreRunning = LibretroInitial && runloop_st
        && (runloop_st->flags & RUNLOOP_FLAG_CORE_RUNNING);

    // Running core: read the live option table; another core cannot be loaded.
    if (coreRunning) {
        if (resetOptFile)
            [self deleteCurrentCoreOptFile];
        return [self collectCoreOptionCategories];
    }

    // Drop a leftover contentless frontend from a previous probe so it cannot shadow this load.
    if (LibretroInitial)
        [self stop];

    [self startWithCustomSaveDir:nil];

    // 1) Light probe: set_environment (+ retro_init if needed), no content
    // 2) Fall back to contentless load for cores that only register options in CORE_INIT
    if (![self probeCoreOptionsAtPath:corePath deleteOptFile:resetOptFile])
        [self loadCoreWithoutContent:corePath];

    NSArray<CoreOptionCategory *> *result = [self collectCoreOptionCategories];

    [self stop];
    return result;
}

extern void manic_input_button_event(unsigned port, unsigned button_id, bool pressed);
extern void manic_input_analog_event(unsigned port, unsigned stick_id, float x_value, float y_value);
- (void)pressButton:(unsigned)button playerIndex:(unsigned)playerIndex {
    manic_input_button_event(playerIndex, button, true);
}

- (void)releaseButton:(unsigned)button playerIndex:(unsigned)playerIndex {
    manic_input_button_event(playerIndex, button, false);
}

- (void)moveStick:(BOOL)isLeft x:(CGFloat)x y:(CGFloat)y playerIndex:(unsigned)playerIndex {
    manic_input_analog_event(playerIndex, isLeft ? RETRO_DEVICE_INDEX_ANALOG_LEFT : RETRO_DEVICE_INDEX_ANALOG_RIGHT, x, y);
}

- (void)sendEvent:(UIEvent * _Nonnull)event {
    if (@available(iOS 13.4, tvOS 13.4, *))
    {
        if (event.type == UIEventTypeHover)
            return;
    }
    if (event.allTouches.count)
        handle_touch_event(event.allTouches.allObjects);
}

- (void)mute:(BOOL)mute {
    audio_driver_state_t *audio = audio_state_get_ptr();
    audio->mute_enable = !mute;
}

- (void)snapshot:(void(^ _Nullable)(UIImage *_Nullable image))completion {
    if (!completion) {
        return;
    }
    
    // 在主线程上执行截图操作，确保在游戏循环中正确执行
    dispatch_async(dispatch_get_main_queue(), ^{
        struct video_viewport vp;
        video_driver_state_t *video_st = video_state_get_ptr();
        runloop_state_t *runloop_st = runloop_state_get_ptr();
        uint8_t *buffer = NULL;
        
        // Manic QoL: taking the picture draws (gfx/manic_background.h); the state is then kept without one
        if (manic_app_in_background()) {
            completion(nil);
            return;
        }
        
        // 检查视频驱动是否可用
        if (!video_st || !video_st->current_video || !video_st->current_video->read_viewport) {
            completion(nil);
            return;
        }
        
        // 初始化视口
        vp.x = 0;
        vp.y = 0;
        vp.width = 0;
        vp.height = 0;
        vp.full_width = 0;
        vp.full_height = 0;
        
        // 获取视口信息
        if (!video_driver_get_viewport_info(&vp) || !vp.width || !vp.height) {
            completion(nil);
            return;
        }
        
        // 分配缓冲区 (RGB24格式，每像素3字节)
        buffer = (uint8_t*)malloc(vp.width * vp.height * 3);
        if (!buffer) {
            completion(nil);
            return;
        }
        
        // 获取当前运行循环标志
        uint32_t runloop_flags = runloop_get_flags();
        bool is_idle = (runloop_flags & RUNLOOP_FLAG_IDLE) ? true : false;
        bool is_fastforward = (runloop_flags & RUNLOOP_FLAG_FASTMOTION) ? true : false;
        bool is_paused = (runloop_flags & RUNLOOP_FLAG_PAUSED) ? true : false;
        
        if (!is_paused) {
            [self pause];
        }
        
        // 为了确保能够读取到帧缓冲，我们需要多次尝试
        bool read_success = false;
        int retry_count = 0;
        const int max_retries = is_fastforward ? 10 : 3;
        
        // 在快进状态下，我们需要先暂停快进，截图后再恢复
        bool need_restore_fastforward = false;
        if (is_fastforward && runloop_st) {
            NSLog(@"[snapshot2] 检测到快进状态，临时暂停快进以确保截图成功");
            // 临时禁用快进
            runloop_st->flags &= ~RUNLOOP_FLAG_FASTMOTION;
            need_restore_fastforward = true;
            
            // 强制渲染一帧以确保有可用的后备缓冲区
            if (runloop_st->flags & RUNLOOP_FLAG_CORE_RUNNING) {
                video_driver_cached_frame();
            }
            
            // 给渲染一些时间完成
            usleep(5000); // 等待5ms
        }
        
        while (!read_success && retry_count < max_retries) {
            // 强制渲染当前帧
            if (runloop_st && (runloop_st->flags & RUNLOOP_FLAG_CORE_RUNNING)) {
                video_driver_cached_frame();
            }
            
            // 给渲染一些时间完成，特别是第一次尝试
            if (retry_count == 0) {
                usleep(2000); // 等待2ms
            } else if (retry_count > 0) {
                usleep(1000); // 等待1ms
            }
            
            // 尝试读取视口数据
            read_success = video_st->current_video->read_viewport(video_st->data, buffer, is_idle);
            retry_count++;
            
            if (!read_success) {
                NSLog(@"[snapshot2] 读取视口失败，重试次数: %d/%d, 快进: %s, 暂停: %s",
                      retry_count, max_retries, is_fastforward ? "是" : "否", is_paused ? "是" : "否");
            }
        }
        
        // 恢复快进状态
        if (need_restore_fastforward && runloop_st) {
            NSLog(@"[snapshot2] 恢复快进状态");
            runloop_st->flags |= RUNLOOP_FLAG_FASTMOTION;
        }
        if (!is_paused) {
            [self resume];
        }
        
        if (read_success) {
            // 成功读取，转换为UIImage
            UIImage *image = [self createUIImageFromBGRBuffer:buffer width:vp.width height:vp.height];
            free(buffer);
            
            if (image) {
                NSLog(@"[snapshot2] 截图成功，尺寸: %.0fx%.0f", image.size.width, image.size.height);
                completion(image);
            } else {
                NSLog(@"[snapshot2] 图像转换失败");
                completion(nil);
            }
        } else {
            // 所有重试都失败了
            NSLog(@"[snapshot2] 读取视口失败，已重试 %d 次", max_retries);
            free(buffer);
            completion(nil);
        }
    });
}

- (UIImage *_Nullable)createUIImageFromBGRBuffer:(uint8_t *_Nullable)buffer width:(NSUInteger)width height:(NSUInteger)height {
    if (!buffer || width == 0 || height == 0) {
        NSLog(@"[createUIImageFromBGRBuffer] 无效参数: buffer=%p, width=%lu, height=%lu", buffer, (unsigned long)width, (unsigned long)height);
        return nil;
    }
    
    NSLog(@"[createUIImageFromBGRBuffer] 开始创建图像，尺寸: %lux%lu", (unsigned long)width, (unsigned long)height);
    
    // 检查前几个字节的数据以确认有效性
    NSLog(@"[createUIImageFromBGRBuffer] 前12字节数据(BGR): %02X %02X %02X %02X %02X %02X %02X %02X %02X %02X %02X %02X",
          buffer[0], buffer[1], buffer[2], buffer[3], buffer[4], buffer[5],
          buffer[6], buffer[7], buffer[8], buffer[9], buffer[10], buffer[11]);
    
    // Metal驱动返回的数据实际上是BGR格式，我们需要转换为RGBA
    size_t totalPixels = width * height;
    uint8_t *rgbaBuffer = malloc(totalPixels * 4); // RGBA需要4字节每像素
    if (!rgbaBuffer) {
        NSLog(@"[createUIImageFromBGRBuffer] 分配RGBA缓冲区失败");
        return nil;
    }
    
    // 将BGR转换为RGBA（添加Alpha通道），同时翻转图像使其正向显示
    for (size_t y = 0; y < height; y++) {
        for (size_t x = 0; x < width; x++) {
            // 源数据是bottom-up，所以从底部开始读取
            size_t srcRow = (height - 1 - y);
            size_t srcIndex = (srcRow * width + x) * 3;
            
            // 目标数据是top-down，正常顺序写入
            size_t dstIndex = (y * width + x) * 4;
            
            // Metal驱动输出的是BGR格式，我们需要交换R和B通道，并添加Alpha
            rgbaBuffer[dstIndex + 0] = buffer[srcIndex + 2]; // R = 原来的B
            rgbaBuffer[dstIndex + 1] = buffer[srcIndex + 1]; // G = 原来的G
            rgbaBuffer[dstIndex + 2] = buffer[srcIndex + 0]; // B = 原来的R
            rgbaBuffer[dstIndex + 3] = 255;                  // A = 完全不透明
        }
    }
    
    NSLog(@"[createUIImageFromBGRBuffer] 转换后前16字节数据(RGBA): %02X %02X %02X %02X %02X %02X %02X %02X %02X %02X %02X %02X %02X %02X %02X %02X",
          rgbaBuffer[0], rgbaBuffer[1], rgbaBuffer[2], rgbaBuffer[3],
          rgbaBuffer[4], rgbaBuffer[5], rgbaBuffer[6], rgbaBuffer[7],
          rgbaBuffer[8], rgbaBuffer[9], rgbaBuffer[10], rgbaBuffer[11],
          rgbaBuffer[12], rgbaBuffer[13], rgbaBuffer[14], rgbaBuffer[15]);
    
    // 创建CGColorSpace
    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    if (!colorSpace) {
        NSLog(@"[createUIImageFromBGRBuffer] 创建颜色空间失败");
        free(rgbaBuffer);
        return nil;
    }
    
    size_t bytesPerRow = width * 4; // RGBA每行4字节每像素
    
    // 使用CGBitmapContext创建图像，使用RGBA格式
    CGContextRef context = CGBitmapContextCreate(
                                                 rgbaBuffer,                    // 数据指针
                                                 width,                         // 宽度
                                                 height,                        // 高度
                                                 8,                            // 每个组件的位数
                                                 bytesPerRow,                  // 每行字节数
                                                 colorSpace,                   // 色彩空间
                                                 kCGImageAlphaNoneSkipLast | kCGBitmapByteOrderDefault  // RGBA格式
                                                 );
    
    CGColorSpaceRelease(colorSpace);
    
    if (!context) {
        NSLog(@"[createUIImageFromBGRBuffer] 创建CGContext失败");
        free(rgbaBuffer);
        return nil;
    }
    
    // 从context创建CGImage
    CGImageRef cgImage = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    
    // 现在可以安全地释放RGBA缓冲区
    free(rgbaBuffer);
    
    if (!cgImage) {
        NSLog(@"[createUIImageFromBGRBuffer] 创建CGImage失败");
        return nil;
    }
    
    // 由于我们在转换时已经处理了bottom-up到top-down的翻转，现在可以使用正常方向
    UIImage *image = [UIImage imageWithCGImage:cgImage scale:1.0 orientation:UIImageOrientationUp];
    CGImageRelease(cgImage);
    
    if (!image) {
        NSLog(@"[createUIImageFromBGRBuffer] 创建UIImage失败");
        return nil;
    }
    
    NSLog(@"[createUIImageFromBGRBuffer] 成功创建图像，最终尺寸: %.0fx%.0f", image.size.width, image.size.height);
    return image;
}

- (BOOL)saveState:(void(^ _Nullable)(NSString *_Nullable path))completion {
    if (!completion) {
        return NO;
    }
    // Manic QoL: a core that draws through RetroArch's GPU driver (3DS) also needs the GPU to save its state
    if (manic_app_in_background() && video_state_get_ptr()->hw_render.context_type != RETRO_HW_CONTEXT_NONE) {
        manic_game_log("Frontend", "save state: the app is in the background, so not saved");
        return NO;
    }
    NSLog(@"开始存档");
    NSString *statePath = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"%f.state", [[NSDate now] timeIntervalSince1970] * 1000]];
    if (content_save_state(statePath.UTF8String, true)) {
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            content_wait_for_save_state_task();
            dispatch_async(dispatch_get_main_queue(), ^{
                NSLog(@"开始结束");
                completion(statePath);
            });
        });
        return YES;
    }
    return NO;
}

- (BOOL)loadState:(NSString *_Nonnull)path {
    BOOL queued = content_load_state(path.UTF8String, false, false);
    manic_game_log("Frontend", "load state: %s", queued ? "queued" : "FAILED");
    return queued;
}

// 存储自定义的快进速率，避免被配置重载覆盖
static float g_custom_fastforward_ratio = 0.0f;

- (void)fastForward:(float)rate {
    settings_t *settings = config_get_ptr();
    if (!settings) {
        return;
    }
    
    runloop_state_t *runloop_st = runloop_state_get_ptr();
    input_driver_state_t *input_st = input_state_get_ptr();
    audio_driver_state_t *audio_st = audio_state_get_ptr();
    video_driver_state_t *video_st = video_state_get_ptr();
    
    if (!runloop_st || !input_st || !audio_st || !video_st) {
        return;
    }
    
    bool audio_fastforward_mute = settings->bools.audio_fastforward_mute;
    bool frame_time_counter_reset_after_ffwd = settings->bools.frame_time_counter_reset_after_fastforwarding;
    
    if (rate <= 1.0f)
        manic_game_log("Frontend", "fast-forward off");
    else
        manic_game_log("Frontend", "fast-forward at %.2fx", (double)rate);

    if (rate <= 1.0f) {
        // ===== 恢复正常速度 =====
        
        // 1. 恢复 fastforward ratio 到用户配置或 1.0
        g_custom_fastforward_ratio = 0.0f;
        
        // 2. 清除快进标志
        runloop_st->flags &= ~RUNLOOP_FLAG_FASTMOTION;
        
        // 3. 清除非阻塞输入标志
        input_st->flags &= ~INP_FLAG_NONBLOCKING;
        
        // 4. 设置 fastforward_after_frames，用于平滑过渡
        runloop_st->fastforward_after_frames = 1;
        
        // 5. 恢复音频状态（取消静音）
        if (audio_fastforward_mute) {
            audio_st->flags &= ~AUDIO_FLAG_MUTED;
        }
        
        // 6. 使用 driver_set_nonblock_state() 统一设置驱动非阻塞状态
        // 这个函数会自动处理音频和视频驱动的非阻塞状态，以及 chunk_size
        driver_set_nonblock_state();
        
        // 7. 重置视频帧时间计数器（如果需要）
        if (frame_time_counter_reset_after_ffwd && video_st) {
            video_st->frame_time_count = 0;
        }
        
        // 8. 更新帧率限制为正常速度
        command_event(CMD_EVENT_SET_FRAME_LIMIT, NULL);
        
    } else {
        // ===== 启用快进 =====
        
        // 1. 保存自定义快进速率
        g_custom_fastforward_ratio = rate;
        
        // 2. 设置快进标志
        runloop_st->flags |= RUNLOOP_FLAG_FASTMOTION;
        
        // 3. 设置非阻塞输入标志
        input_st->flags |= INP_FLAG_NONBLOCKING;
        
        // 4. 根据设置决定是否静音音频
        if (audio_fastforward_mute) {
            audio_st->flags |= AUDIO_FLAG_MUTED;
        } else {
            audio_st->flags &= ~AUDIO_FLAG_MUTED;
        }
        
        // 5. 使用 driver_set_nonblock_state() 统一设置驱动非阻塞状态
        driver_set_nonblock_state();
        
        // 6. 更新帧率限制为快进速率
        command_event(CMD_EVENT_SET_FRAME_LIMIT, NULL);
    }
}

// 获取当前应该使用的快进速率
// 这个函数会在 runloop 中被调用，用于获取实际的快进倍率
float get_custom_fastforward_ratio(void) {
    return g_custom_fastforward_ratio;
}

- (void)setRewindEnable:(BOOL)enable
            granularity:(unsigned)granularity
           bufferSizeMB:(unsigned)bufferSizeMB
       bufferSizeStepMB:(unsigned)bufferSizeStepMB
                   mute:(BOOL)mute {
#ifdef HAVE_REWIND
    settings_t *settings = config_get_ptr();
    if (!settings) {
        return;
    }

    if (enable) {
        configuration_set_uint(settings, settings->uints.rewind_granularity, granularity ? granularity : 1);
        configuration_set_uint(settings, settings->sizes.rewind_buffer_size, (size_t)bufferSizeMB * 1024 * 1024);
        configuration_set_uint(settings, settings->uints.rewind_buffer_size_step, bufferSizeStepMB);
        configuration_set_bool(settings, settings->bools.audio_rewind_mute, mute);
        configuration_set_bool(settings, settings->bools.rewind_enable, true);
        // 先 DEINIT 再 INIT：既能在已开启时重建缓冲区使新参数生效，
        // 也能清掉上次初始化失败残留的 INIT_ATTEMPTED 标志
        command_event(CMD_EVENT_REWIND_DEINIT, NULL);
        command_event(CMD_EVENT_REWIND_INIT, NULL);
    } else {
        runloop_set_rewind_hold(false);
        configuration_set_bool(settings, settings->bools.rewind_enable, false);
        command_event(CMD_EVENT_REWIND_DEINIT, NULL);
    }
#endif
}

- (void)setRewind:(BOOL)rewinding {
#ifdef HAVE_REWIND
    runloop_set_rewind_hold(rewinding);
#endif
}

- (void)setSlowmotionEnable:(BOOL)enable ratio:(float)ratio {
    settings_t *settings = config_get_ptr();
    runloop_state_t *runloop_st = runloop_state_get_ptr();
    if (!settings || !runloop_st) {
        return;
    }

    float clampedRatio = (ratio < 1.0f) ? 1.0f : ratio;
    configuration_set_float(settings, settings->floats.slowmotion_ratio, clampedRatio);

    if (enable) {
        g_custom_slowmotion_ratio = clampedRatio;
        // Fast-forward wins in the throttle path; turn it off so slowmotion can take effect.
        if (g_custom_fastforward_ratio > 0.0f)
            [self fastForward:0.0f];
        runloop_st->flags |= RUNLOOP_FLAG_SLOWMOTION;
    } else {
        g_custom_slowmotion_ratio = 0.0f;
        runloop_st->flags &= ~RUNLOOP_FLAG_SLOWMOTION;
    }
}

- (void)restorePlaybackSpeedAfterDelay {
    float fastforwardRate = g_custom_fastforward_ratio;
    float slowmotionRatio = g_custom_slowmotion_ratio;
    if (fastforwardRate > 0.0f) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 0.1 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            if (g_custom_fastforward_ratio == fastforwardRate) // not switched off or changed meanwhile
                [self fastForward:fastforwardRate];
        });
    } else if (slowmotionRatio >= 1.0f) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 0.1 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            if (g_custom_slowmotion_ratio == slowmotionRatio)
                [self setSlowmotionEnable:YES ratio:slowmotionRatio];
        });
    }
}

- (void)reload {
    [self reloadByKeepState: NO];
}

static NSString *_Nullable needToLoadStatePath = nil;
- (void)reloadByKeepState:(BOOL)keepState {
    manic_game_log("Frontend", "reload the game%s", keepState ? ", keeping its state: saving it" : "");
    if (keepState) {
        NSString *reloadingGame = self.gamePath;
        BOOL saving = [self saveState:^(NSString * _Nullable path) {
            if (!LibretroInitial || (self.gamePath != reloadingGame && ![self.gamePath isEqualToString:reloadingGame])) {
                manic_game_log("Frontend", "reload: the game was closed meanwhile, so not reloading");
                return;
            }
            bool running = iterate_observer && !manic_app_in_background(); // Manic QoL: loading a game uses the GPU
            manic_game_log("Frontend", "reload: state %s; %s", path ? "saved" : "NOT saved",
                           running ? "running, so reloading now" : "paused, so reloading on resume");
            if (running) {
                // Running: reload content, then restore the save.
                [self loadGame:self.gamePath corePath:self.corePath completion:nil];
                [self restorePlaybackSpeedAfterDelay];
                
                if (needToLoadStateDelay > 0) {
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(needToLoadStateDelay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        [self loadState:path];
                    });
                } else {
                    [self loadState:path];
                }
            } else {
                // Paused: load game + state on the next resume.
                needToLoadStatePath = path;
            }
        }];
        if (!saving)
            manic_game_log("Frontend", "reload: saving the state FAILED, so the game isn't reloaded");
    } else {
        [self loadGame:self.gamePath corePath:self.corePath completion:nil];
        [self restorePlaybackSpeedAfterDelay];
    }
}


- (void)updatePSPCheat:(NSString *_Nonnull)cheatCode cheatFilePath:(NSString *_Nonnull)cheatFilePath reloadGame:(BOOL)reloadGame {
    NSFileManager *fileManager = [NSFileManager defaultManager];
    if ([fileManager fileExistsAtPath:cheatFilePath]) {
        [fileManager removeItemAtPath:cheatFilePath error:nil];
    }
    if (cheatCode && ![cheatCode isEqualToString:@""]) {
        [fileManager createDirectoryAtPath:[cheatFilePath stringByDeletingLastPathComponent] withIntermediateDirectories:true attributes:nil error:nil];
        [cheatCode writeToFile:cheatFilePath atomically:true encoding:NSUTF8StringEncoding error:nil];
    }
    if (reloadGame) {
        [self reloadByKeepState:YES];
    }
}

- (void)setPSPResolution:(unsigned)resolution reload:(BOOL)reload {
    NSString *configFilePath = [self.workspace stringByAppendingPathComponent:@"config/PPSSPP/PPSSPP.opt"];
    if (![[NSFileManager defaultManager] fileExistsAtPath:configFilePath]) {
        core_options_flush();//生成配置
    }
    
    NSError *error = nil;
    NSString *fileContents = [NSString stringWithContentsOfFile:configFilePath encoding:NSUTF8StringEncoding error:&error];
    
    if (error) {
        NSLog(@"读取文件失败: %@", error.localizedDescription);
        return;
    }
    
    // 正则匹配并替换
    NSString *pattern = @"ppsspp_internal_resolution\\s*=\\s*\"[^\"]*\"";
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:&error];
    
    if (error) {
        NSLog(@"正则表达式错误: %@", error.localizedDescription);
        return;
    }
    
    NSString *newValue = [NSString stringWithFormat:@"%dx%d", 480*resolution, 272*resolution];
    NSString *replacement = [NSString stringWithFormat:@"ppsspp_internal_resolution = \"%@\"", newValue];
    NSString *updatedContents = [regex stringByReplacingMatchesInString:fileContents
                                                                options:0
                                                                  range:NSMakeRange(0, fileContents.length)
                                                           withTemplate:replacement];
    
    
    
    // 写回文件
    [updatedContents writeToFile:configFilePath atomically:YES encoding:NSUTF8StringEncoding error:&error];
    
    if (reload) {
        [self reloadByKeepState:YES];
    }
}

- (void)updateCoreConfig:(NSString *_Nonnull)coreName key:(NSString *_Nonnull)key value:(NSString *_Nonnull)value reload:(BOOL)reload {
    [self updateCoreConfig:coreName configs:@{key: value} reload:reload];
}

- (void)updateCoreConfig:(NSString *_Nonnull)coreName configs:(NSDictionary<NSString*, NSString*> *_Nullable)configs reload:(BOOL)reload {
    if (configs.count == 0) return;
    
    NSString *configPath = [NSString stringWithFormat:@"config/%@/%@.opt", coreName, coreName];
    NSString *configFilePath = [self.workspace stringByAppendingPathComponent:configPath];
    
    if (![[NSFileManager defaultManager] fileExistsAtPath:configFilePath]) {
        core_options_flush();
    }
    
    NSError *error = nil;
    NSString *fileContents = [NSString stringWithContentsOfFile:configFilePath encoding:NSUTF8StringEncoding error:&error];
    
    if (error || !fileContents) {
        NSLog(@"读取文件失败: %@", error.localizedDescription);
        [NSFileManager.defaultManager createDirectoryAtPath:[configFilePath stringByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil error:nil];
        
        NSMutableArray *newLines = [NSMutableArray array];
        [configs enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSString *value, BOOL *stop) {
            [newLines addObject:[NSString stringWithFormat:@"%@ = \"%@\"", key, value]];
        }];
        NSString *newFileContent = [newLines componentsJoinedByString:@"\n"];
        [newFileContent writeToFile:configFilePath atomically:YES encoding:NSUTF8StringEncoding error:nil];
        
        if (reload) {
            [self reloadByKeepState:YES];
        }
        return;
    }
    
    NSMutableString *updatedContents = [fileContents mutableCopy];
    __block BOOL changed = NO;
    
    [configs enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSString *value, BOOL *stop) {
        NSString *oldValue = [self configValueForKey:key inFileContents:fileContents];
        if ([oldValue isEqualToString:value]) return;
        
        NSString *pattern = [NSString stringWithFormat:@"%@\\s*=\\s*\"[^\"]*\"", key];
        NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil];
        NSString *replacement = [NSString stringWithFormat:@"%@ = \"%@\"", key, value];
        
        if ([regex numberOfMatchesInString:updatedContents options:0 range:NSMakeRange(0, updatedContents.length)] > 0) {
            [regex replaceMatchesInString:updatedContents options:0 range:NSMakeRange(0, updatedContents.length) withTemplate:replacement];
        } else {
            [updatedContents appendFormat:@"\n%@", replacement];
        }
        
        changed = YES;
    }];
    
    if (changed) {
        [updatedContents writeToFile:configFilePath atomically:YES encoding:NSUTF8StringEncoding error:nil];
        if (reload) {
            [self reloadByKeepState:YES];
        }
    }
}

- (void)updateCoreConfig:(NSString *_Nonnull)coreName content:(NSString *_Nullable)content reload:(BOOL)reload {
    NSString *configPath = [NSString stringWithFormat:@"config/%@/%@.opt", coreName, coreName];
    NSString *configFilePath = [self.workspace stringByAppendingPathComponent:configPath];
    
    [NSFileManager.defaultManager removeItemAtPath:configFilePath error:nil];
    if (content && [content stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].length > 0) {
        [content writeToFile:configFilePath atomically:YES encoding:NSUTF8StringEncoding error:nil];
    } else {
        //Remove the configuration and let the core generate it automatically—that way, it'll just use the default settings.
    }
    if (reload) {
        [self reloadByKeepState:YES];
    }
}

- (void)updateRunningCoreConfigs:(NSDictionary<NSString*, NSString*> *_Nullable)configs flush:(BOOL)flush {
    // 获取 runloop 状态
    runloop_state_t *runloop_st = runloop_state_get_ptr();
    
    // 确保核心选项管理器存在
    if (!runloop_st->core_options) {
        return;
    }
    
    [configs enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSString *value, BOOL *stop) {
        // 方法1：通过键名设置配置
        const char *option_key = [key cStringUsingEncoding:NSUTF8StringEncoding];
        const char *option_value = [value cStringUsingEncoding:NSUTF8StringEncoding];
        size_t option_idx, value_idx;
        
        // 1. 根据键名获取选项索引
        if (core_option_manager_get_idx(runloop_st->core_options, option_key, &option_idx)) {
            // 2. 根据值字符串获取值索引
            if (core_option_manager_get_val_idx(runloop_st->core_options, option_idx, option_value, &value_idx)) {
                // 3. 设置配置值
                core_option_manager_set_val(runloop_st->core_options, option_idx, value_idx, false);
            }
        }
        if (flush) {
            core_options_flush();
        }
    }];
}

- (void)updateRuningLibretroConfigs:(NSDictionary<NSString*, NSString*> *_Nullable)configs {
    if (!LibretroInitial || configs.count == 0)
        return;

    [configs enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSString *value, BOOL *stop) {
        if (key.length == 0)
            return;
        config_set_runtime_value(key.UTF8String, value.UTF8String ?: "");
    }];
}

- (void)updateLibretroConfigs:(NSDictionary<NSString*, NSString*> *_Nullable)configs {
    if (configs.count == 0) return;
    
    NSString *configFilePath = [NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSUserDomainMask, YES).firstObject stringByAppendingString:@"/Libretro/config/retroarch.cfg"];
    
    NSError *error = nil;
    NSString *fileContents = [NSString stringWithContentsOfFile:configFilePath encoding:NSUTF8StringEncoding error:&error];
    
    if (error || !fileContents) {
        NSLog(@"读取文件失败: %@", error.localizedDescription);
        [NSFileManager.defaultManager createDirectoryAtPath:[configFilePath stringByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil error:nil];
        
        NSMutableArray *newLines = [NSMutableArray array];
        [configs enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSString *value, BOOL *stop) {
            [newLines addObject:[NSString stringWithFormat:@"%@ = \"%@\"", key, value]];
        }];
        NSString *newFileContent = [newLines componentsJoinedByString:@"\n"];
        [newFileContent writeToFile:configFilePath atomically:YES encoding:NSUTF8StringEncoding error:nil];
        return;
    }
    
    NSMutableString *updatedContents = [fileContents mutableCopy];
    __block BOOL changed = NO;
    
    [configs enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSString *value, BOOL *stop) {
        NSString *oldValue = [self configValueForKey:key inFileContents:fileContents];
        if ([oldValue isEqualToString:value]) return;
        
        NSString *pattern = [NSString stringWithFormat:@"%@\\s*=\\s*\"[^\"]*\"", key];
        NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil];
        NSString *replacement = [NSString stringWithFormat:@"%@ = \"%@\"", key, value];
        
        if ([regex numberOfMatchesInString:updatedContents options:0 range:NSMakeRange(0, updatedContents.length)] > 0) {
            [regex replaceMatchesInString:updatedContents options:0 range:NSMakeRange(0, updatedContents.length) withTemplate:replacement];
        } else {
            [updatedContents appendFormat:@"\n%@", replacement];
        }
        
        changed = YES;
    }];
    
    if (changed) {
        [updatedContents writeToFile:configFilePath atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
}

- (void)updateLibretroConfig:(NSString *_Nonnull)key value:(NSString *_Nonnull)value {
    NSString *configFilePath = [NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSUserDomainMask, YES).firstObject stringByAppendingString:@"/Libretro/config/retroarch.cfg"];
    
    NSError *error = nil;
    NSString *fileContents = [NSString stringWithContentsOfFile:configFilePath encoding:NSUTF8StringEncoding error:&error];
    if (error) {
        NSLog(@"读取文件失败: %@", error.localizedDescription);
        [NSFileManager.defaultManager createDirectoryAtPath:[configFilePath stringByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil error:nil];
        fileContents = [NSString stringWithFormat:@"%@ = \"%@\"", key, value];
        // 写回文件
        [fileContents writeToFile:configFilePath atomically:YES encoding:NSUTF8StringEncoding error:&error];
        return;
    }
    
    NSString *oldValue = [self configValueForKey:key inFileContents:fileContents];
    if ([oldValue isEqualToString:value]) {
        return;
    }
    
    if (!oldValue) {
        //当前key不存在 直接添加到末尾
        fileContents = [fileContents stringByAppendingString:[NSString stringWithFormat:@"\n%@ = \"%@\"", key, value]];
        [fileContents writeToFile:configFilePath atomically:YES encoding:NSUTF8StringEncoding error:&error];
        return;
    }
    
    // 正则匹配并替换
    NSString *pattern = [NSString stringWithFormat:@"%@\\s*=\\s*\"[^\"]*\"", key] ;
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:&error];
    
    if (error) {
        NSLog(@"正则表达式错误: %@", error.localizedDescription);
        return;
    }
    NSString *replacement = [NSString stringWithFormat:@"%@ = \"%@\"", key, value];
    NSString *updatedContents = [regex stringByReplacingMatchesInString:fileContents
                                                                options:0
                                                                  range:NSMakeRange(0, fileContents.length)
                                                           withTemplate:replacement];
    // 写回文件
    [updatedContents writeToFile:configFilePath atomically:YES encoding:NSUTF8StringEncoding error:&error];
}

- (NSString * _Nullable)coreConfigValue:(NSString * _Nonnull)coreName key:(NSString * _Nonnull)key {
    NSString *configPath = [NSString stringWithFormat:@"config/%@/%@.opt", coreName, coreName];
    NSString *configFilePath = [self.workspace stringByAppendingPathComponent:configPath];
    if (![[NSFileManager defaultManager] fileExistsAtPath:configFilePath]) {
        core_options_flush();//生成配置
    }
    
    NSError *error = nil;
    NSString *fileContents = [NSString stringWithContentsOfFile:configFilePath encoding:NSUTF8StringEncoding error:&error];
    
    if (error || !fileContents) {
        return nil;
    }
    
    return [self configValueForKey:key inFileContents:fileContents];
}

- (NSString * _Nullable)libretroConfigValue:(NSString * _Nonnull)key {
    NSString *configFilePath = [NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSUserDomainMask, YES).firstObject stringByAppendingString:@"/Libretro/config/retroarch.cfg"];
    
    NSError *error = nil;
    NSString *fileContents = [NSString stringWithContentsOfFile:configFilePath encoding:NSUTF8StringEncoding error:&error];
    if (error) {
        return nil;
    }
    return [self configValueForKey:key inFileContents:fileContents];
}

- (NSString * _Nullable)configValueForKey:(NSString * _Nonnull)key inFileContents:(NSString * _Nonnull)fileContents {
    NSError *error = nil;
    // 构建正则表达式
    NSString *pattern = [NSString stringWithFormat:@"%@\\s*=\\s*\"([^\"]*)\"", key];
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:&error];
    
    if (error) {
        NSLog(@"正则表达式错误: %@", error.localizedDescription);
        return nil;
    }
    
    NSTextCheckingResult *match = [regex firstMatchInString:fileContents options:0 range:NSMakeRange(0, fileContents.length)];
    
    if (match && match.numberOfRanges > 1) {
        NSRange valueRange = [match rangeAtIndex:1];
        return [fileContents substringWithRange:valueRange];
    }
    
    return nil;
}

- (BOOL)setShaderWith:(NSString *_Nullable)path {
    // Manic QoL: building a look uses the GPU (gfx/manic_background.h), so resume does it when the app is back
    hasShaderAfterResume = manic_app_in_background();
    shaderAfterResume    = hasShaderAfterResume ? path : nil;
    if (hasShaderAfterResume)
        return YES;
    manic_game_log("Frontend", "shader: %s", path ? (path.lastPathComponent.UTF8String ?: "?") : "none");
    settings_t *settings = config_get_ptr();
    if (!settings) {
        return NO;
    }
    if (path && [[NSFileManager defaultManager] fileExistsAtPath:path]) {
        settings->bools.video_shader_enable = true;
#ifdef HAVE_MENU
        if (menu_shader_get())
#endif
            video_shader_toggle(settings, true);
        return set_shader_preset(path.UTF8String);
    } else {
        settings->bools.video_shader_enable = false;
#ifdef HAVE_MENU
        if (menu_shader_get())
#endif
            video_shader_toggle(settings, true);
        return NO;
    }
}

bool set_shader_preset(const char * _Nullable preset_path)
{
    settings_t *settings = config_get_ptr();
    video_driver_state_t *video_st = video_state_get_ptr();
    runloop_state_t *runloop_st = runloop_state_get_ptr();
    
    if (!video_st || !video_st->current_video || !video_st->current_video->set_shader)
        return false;
    
    // 获取 shader 类型
    enum rarch_shader_type type = video_shader_parse_type(preset_path);
    if (type == RARCH_SHADER_NONE)
        return false;
    
    // 设置 shader
    if (video_st->current_video->set_shader(video_st->data, type, preset_path))
    {
        // 启用 shader
        configuration_set_bool(settings, settings->bools.video_shader_enable, true);
        
        // 更新运行时 shader preset 路径
        if (!string_is_empty(preset_path))
        {
            if (runloop_st->runtime_shader_preset_path != preset_path)
                strlcpy(runloop_st->runtime_shader_preset_path,
                        preset_path,
                        sizeof(runloop_st->runtime_shader_preset_path));
            
            // 更新 shader manager
            struct video_shader *shader = menu_shader_get();
            if (shader)
            {
                if (menu_shader_manager_set_preset(shader, type, preset_path, false))
                    shader->flags &= ~SHDR_FLAG_MODIFIED;
            }
        }
        else
        {
            runloop_st->runtime_shader_preset_path[0] = '\0';
        }
        return true;
    } else {
        return false;
    }
}

- (void)appendShader:(NSString *_Nonnull)path prepend:(BOOL)prepend {
    if (!path || ![[NSFileManager defaultManager] fileExistsAtPath:path]) {
        RARCH_ERR("[Shader] Append shader failed: file does not exist");
        return;
    }

    settings_t *settings = config_get_ptr();
    if (!settings) return;

    // 获取当前shader
    struct video_shader *current_shader = menu_shader_get();
    if (!current_shader) {
        RARCH_ERR("[Shader] No current shader to append to");
        return;
    }

    menu_shader_manager_append_preset(current_shader, path.UTF8String, prepend);
}

- (NSArray<ShaderParameter *> *_Nullable)loadParameters {
    // 获取当前shader
    struct video_shader *shader = menu_shader_get();
    if (!shader || shader->num_parameters == 0) {
        RARCH_LOG("[Shader] No shader parameters found");
        return @[];
    }

    NSMutableArray<ShaderParameter *> *parameters = [NSMutableArray arrayWithCapacity:shader->num_parameters];

    // 遍历所有参数
    for (unsigned i = 0; i < shader->num_parameters; i++) {
        struct video_shader_parameter *param = &shader->parameters[i];

        ShaderParameter *shaderParam = [[ShaderParameter alloc] init];
        shaderParam.identifier = [NSString stringWithUTF8String:param->id];
        shaderParam.desc = [NSString stringWithUTF8String:param->desc];
        shaderParam.current = param->current;
        shaderParam.initial = param->initial;
        shaderParam.minimum = param->minimum;
        shaderParam.maximum = param->maximum;
        shaderParam.step = param->step;
        shaderParam.pass = param->pass;

        [parameters addObject:shaderParam];

        RARCH_LOG("[Shader] Loaded parameter: %s (%.3f) - %s",
                  param->id, param->current, param->desc);
    }

    RARCH_LOG("[Shader] Loaded %lu shader parameters", (unsigned long)parameters.count);
    return parameters;
}

- (void)updateParameterWith:(NSString *_Nonnull)identifier
                      value:(float)value
               changingPath:(NSString *_Nonnull)changingPath {
    if (!identifier || identifier.length == 0) {
        RARCH_ERR("[Shader] Update parameter failed: invalid identifier");
        return;
    }

    // 获取当前shader
    struct video_shader *shader = menu_shader_get();
    if (!shader || shader->num_parameters == 0) {
        RARCH_ERR("[Shader] No shader parameters found to update");
        return;
    }

    // 查找匹配的参数
    struct video_shader_parameter *target_param = NULL;
    for (unsigned i = 0; i < shader->num_parameters; i++) {
        if (strcmp(shader->parameters[i].id, identifier.UTF8String) == 0) {
            target_param = &shader->parameters[i];
            break;
        }
    }

    if (!target_param) {
        RARCH_ERR("[Shader] Parameter not found: %s", identifier.UTF8String);
        return;
    }

    // 验证并修正值范围
    float clamped_value = value;
    if (clamped_value < target_param->minimum) {
        clamped_value = target_param->minimum;
        RARCH_LOG("[Shader] Parameter value clamped to minimum: %.3f", clamped_value);
    } else if (clamped_value > target_param->maximum) {
        clamped_value = target_param->maximum;
        RARCH_LOG("[Shader] Parameter value clamped to maximum: %.3f", clamped_value);
    }

    // 更新参数值
    target_param->current = clamped_value;

    // 标记shader为已修改
    shader->flags |= SHDR_FLAG_MODIFIED;
    
    video_shader_write_preset(changingPath.UTF8String, shader, true);
}


- (void)addCheatCode:(NSString *_Nonnull)code index:(unsigned)index enable:(BOOL)enable {
    runloop_state_t *runloop_st = runloop_state_get_ptr();
    if (runloop_st && runloop_st->current_core.retro_cheat_set) {
        runloop_st->current_core.retro_cheat_set(index, enable, code.UTF8String);
    }
}

- (void)resetCheatCode {
    runloop_state_t *runloop_st = runloop_state_get_ptr();
    if (runloop_st && runloop_st->current_core.retro_cheat_reset) {
        runloop_st->current_core.retro_cheat_reset();
    }
}

- (void)setRespectSilentMode:(BOOL)respect {
    RespectSilentMode = respect;
}

- (void)setDiskIndex:(unsigned)index delay:(BOOL)delay {
    command_event(CMD_EVENT_DISK_EJECT_TOGGLE, NULL);
    if (delay) {
        BOOL wasPaused = [self isPaused];
        [self resume];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            unsigned mutableIndex = index;
            command_event(CMD_EVENT_DISK_INDEX, &mutableIndex);
            command_event(CMD_EVENT_DISK_EJECT_TOGGLE, NULL);
            if (wasPaused) {
                [self pause];
            }
        });
    } else {
        command_event(CMD_EVENT_DISK_INDEX, &index);
        command_event(CMD_EVENT_DISK_EJECT_TOGGLE, NULL);
    }
}

- (void)setDiskIndex2:(unsigned)index {
    runloop_state_t *runloop_st = runloop_state_get_ptr();
    if (!runloop_st) {
        return;
    }
    disk_control_interface_t *disk_control = &runloop_st->system.disk_control;
    if (!disk_control_enabled(disk_control)) {
        return;
    }
    // 直接调用底层同步 API，避免使用 CMD_EVENT 事件触发的异步路径
    // eject → set_index → close，三步均同步完成，无需延迟
    if (!disk_control_get_eject_state(disk_control)) {
        disk_control_set_eject_state(disk_control, true, false);
    }
    disk_control_set_index(disk_control, index, false);
    disk_control_set_eject_state(disk_control, false, false);
}

- (LibretroDisk *_Nullable)getDiskInfo {
    runloop_state_t *runloop_st = runloop_state_get_ptr();
    if (!runloop_st) {
        return nil;
    }
    disk_control_interface_t *disk_control = &runloop_st->system.disk_control;
    if (!disk_control_enabled(disk_control)) {
        return nil;
    }

    unsigned num   = disk_control_get_num_images(disk_control);
    unsigned index = disk_control_get_image_index(disk_control);
    bool ejected   = disk_control_get_eject_state(disk_control);

    // 支持 get_image_path 时读取路径，否则路径留空
    BOOL hasPath  = disk_control_initial_image_enabled(disk_control);
    // 支持 get_image_label 时读取标签，否则回退使用路径的文件名
    BOOL hasLabel = disk_control_image_label_enabled(disk_control);

    NSMutableArray<NSString *> *paths  = [NSMutableArray arrayWithCapacity:num];
    NSMutableArray<NSString *> *labels = [NSMutableArray arrayWithCapacity:num];

    for (unsigned i = 0; i < num; i++) {
        // 路径
        NSString *pathStr = @"";
        if (hasPath) {
            char pathBuf[PATH_MAX_LENGTH];
            pathBuf[0] = '\0';
            disk_control->cb.get_image_path(i, pathBuf, sizeof(pathBuf));
            if (pathBuf[0] != '\0') {
                pathStr = @(pathBuf);
            }
        }
        [paths addObject:pathStr];

        // 标签：优先使用核心提供的 label，其次取路径的文件名，最后留空
        NSString *labelStr = @"";
        if (hasLabel) {
            char labelBuf[512];
            labelBuf[0] = '\0';
            disk_control_get_image_label(disk_control, i, labelBuf, sizeof(labelBuf));
            if (labelBuf[0] != '\0') {
                labelStr = @(labelBuf);
            }
        }
        if (labelStr.length == 0 && pathStr.length > 0) {
            labelStr = [pathStr lastPathComponent];
        }
        [labels addObject:labelStr];
    }

    LibretroDisk *info      = [[LibretroDisk alloc] init];
    info.diskCount          = num;
    info.currentDiskIndex   = index;
    info.ejected            = ejected;
    info.diskPaths          = [paths copy];
    info.diskLabels         = [labels copy];
    return info;
}

- (BOOL)insertDisk:(NSString *_Nonnull)path {
    runloop_state_t *runloop_st = runloop_state_get_ptr();
    if (!runloop_st) {
        return NO;
    }
    disk_control_interface_t *disk_control = &runloop_st->system.disk_control;
    // disk_control_append_image 内部会验证 add_image_index / replace_image_index 等回调，
    // 会自动处理弹出→追加→切换到新磁盘→关闭的完整流程
    bool success = disk_control_append_image(disk_control, path.UTF8String);
    if (success) {
        LibretroDisk *disk = [self getDiskInfo];
        [self setDiskIndex2:(unsigned)disk.diskCount];
        return YES;
    } else {
        return NO;
    }
}

- (void)setPSXAnalog:(BOOL)isAnalog {
    if (isAnalog) {
        for (unsigned i = 0; i < 8; i++) {
            retro_ctx_controller_info_t pad;
            pad.port   = i;
            pad.device = 517;
            core_set_controller_port_device(&pad);
            input_config_set_device(i, 517);
        }
    } else {
        for (unsigned i = 0; i < 8; i++) {
            retro_ctx_controller_info_t pad;
            pad.port   = i;
            pad.device = 1;
            core_set_controller_port_device(&pad);
            input_config_set_device(i, 1);
        }
    }
}

- (void)setWiiController:(NSInteger)controllerType {
    // Dolphin DolphinLibretro/Input.cpp — Wii devices on ports 0–3:
    // RETRO_DEVICE_WIIMOTE           = RETRO_DEVICE_JOYPAD
    // RETRO_DEVICE_WIIMOTE_SW        = (2 << 8) | JOYPAD
    // RETRO_DEVICE_WIIMOTE_NC        = (3 << 8) | JOYPAD
    // RETRO_DEVICE_WIIMOTE_CC        = (4 << 8) | JOYPAD
    // RETRO_DEVICE_WIIMOTE_CC_PRO    = (5 << 8) | JOYPAD
    // RETRO_DEVICE_GC_ON_WII         = (6 << 8) | JOYPAD
    // RETRO_DEVICE_WIIMOTE_MP        = (7 << 8) | JOYPAD
    // RETRO_DEVICE_WIIMOTE_MP_SW     = (8 << 8) | JOYPAD
    // RETRO_DEVICE_WIIMOTE_MP_NC     = (9 << 8) | JOYPAD
    // RETRO_DEVICE_WIIMOTE_MP_CC     = (10 << 8) | JOYPAD
    // RETRO_DEVICE_WIIMOTE_MP_CC_PRO = (11 << 8) | JOYPAD
    unsigned device = (5 << 8) | RETRO_DEVICE_JOYPAD;
    switch (controllerType) {
        case LibretroWiiControllerWiimote:
            device = RETRO_DEVICE_JOYPAD;
            break;
        case LibretroWiiControllerWiimoteSideways:
            device = (2 << 8) | RETRO_DEVICE_JOYPAD;
            break;
        case LibretroWiiControllerWiimoteNunchuk:
            device = (3 << 8) | RETRO_DEVICE_JOYPAD;
            break;
        case LibretroWiiControllerClassic:
            device = (4 << 8) | RETRO_DEVICE_JOYPAD;
            break;
        case LibretroWiiControllerWiimoteMotionPlus:
            device = (7 << 8) | RETRO_DEVICE_JOYPAD;
            break;
        case LibretroWiiControllerWiimoteMotionPlusSideways:
            device = (8 << 8) | RETRO_DEVICE_JOYPAD;
            break;
        case LibretroWiiControllerWiimoteMotionPlusNunchuk:
            device = (9 << 8) | RETRO_DEVICE_JOYPAD;
            break;
        case LibretroWiiControllerWiimoteMotionPlusClassic:
            device = (10 << 8) | RETRO_DEVICE_JOYPAD;
            break;
        case LibretroWiiControllerWiimoteMotionPlusClassicPro:
            device = (11 << 8) | RETRO_DEVICE_JOYPAD;
            break;
        case LibretroWiiControllerGameCube:
            device = (6 << 8) | RETRO_DEVICE_JOYPAD;
            break;
        case LibretroWiiControllerClassicPro:
        default:
            break;
    }
    for (unsigned i = 0; i < 4; i++) {
        retro_ctx_controller_info_t pad;
        pad.port   = i;
        pad.device = device;
        core_set_controller_port_device(&pad);
        input_config_set_device(i, device);
    }
}

static double needToLoadStateDelay = 0;
- (void)setReloadDelay:(double)delay {
    needToLoadStateDelay = delay;
}

- (void)turnOffHardcode {
    settings_t *settings = config_get_ptr();
    configuration_set_bool(settings, settings->bools.cheevos_hardcore_mode_enable, false);
    rcheevos_hardcore_enabled_changed();
}

- (void)resetRetroAchievements {
    rcheevos_reset_game(false);
}

static NSString * _Nullable g_customSaveExtension = nil;
- (void)setCustomSaveExtension:(NSString *_Nullable)customSaveExtension {
    g_customSaveExtension = customSaveExtension;
}

- (void)setEnableRumble:(BOOL)enable {
    set_enable_rumble(enable);
}

- (BOOL)getSensorEnable:(int)playerIndex {
    return input_get_sensor_enable(playerIndex);
}

- (void)sendTouchEventX:(CGFloat)x y:(CGFloat)y {
#if !TARGET_OS_TV
    cocoa_input_data_t *apple = (cocoa_input_data_t*) input_state_get_ptr()->current_data;
    float scale = cocoa_screen_get_native_scale();
    
    if (!apple) {
        return;
    }
    
    // 模拟触摸开始
    apple->touch_count = 1;
    apple->touches[0].screen_x = x * scale;
    apple->touches[0].screen_y = y * scale;
#endif
}

- (void)releaseTouchEvent {
#if !TARGET_OS_TV
    cocoa_input_data_t *apple = (cocoa_input_data_t*) input_state_get_ptr()->current_data;

    if (!apple) {
        return;
    }

    apple->touch_count = 0;
#endif
}

- (void)sendMultiTouchEvent:(NSArray<NSDictionary *> *_Nonnull)points {
#if !TARGET_OS_TV
    cocoa_input_data_t *apple = (cocoa_input_data_t*) input_state_get_ptr()->current_data;
    float scale = cocoa_screen_get_native_scale();

    if (!apple) {
        return;
    }

    NSUInteger count = MIN(points.count, (NSUInteger)MAX_TOUCHES);
    apple->touch_count = (int)count;

    for (NSUInteger i = 0; i < count; i++) {
        NSDictionary *point = points[i];
        NSNumber *x = point[@"x"];
        NSNumber *y = point[@"y"];
        if (x && y) {
            apple->touches[i].screen_x = [x floatValue] * scale;
            apple->touches[i].screen_y = [y floatValue] * scale;
        }
    }
#endif
}

- (NSString *_Nullable)getCoreConfigs:(NSString *_Nonnull)coreName {
    NSString *configPath = [NSString stringWithFormat:@"config/%@/%@.opt", coreName, coreName];
    NSString *configFilePath = [self.workspace stringByAppendingPathComponent:configPath];
    if (![[NSFileManager defaultManager] fileExistsAtPath:configFilePath]) {
        core_options_flush();//生成配置
    }
    
    NSError *error = nil;
    NSString *fileContents = [NSString stringWithContentsOfFile:configFilePath encoding:NSUTF8StringEncoding error:&error];
    if (error || !fileContents) {
        return nil;
    }
    
    return fileContents;
}

- (void)updateFBNeoCheatCode:(NSArray<NSString *> *_Nonnull)keys enable:(BOOL)enable {
    // 获取 runloop 状态
    runloop_state_t *runloop_st = runloop_state_get_ptr();
    
    // 确保核心选项管理器存在
    if (!runloop_st->core_options) {
        return;
    }
    
    [keys enumerateObjectsUsingBlock:^(NSString * _Nonnull key, NSUInteger idx, BOOL * _Nonnull stop) {
        const char *option_key = [key cStringUsingEncoding:NSUTF8StringEncoding];
        size_t option_idx, value_idx = enable ? 1 : 0;
        
        if (core_option_manager_get_idx(runloop_st->core_options, option_key, &option_idx)) {
            core_option_manager_set_val(runloop_st->core_options, option_idx, value_idx, false);
        }
    }];
    
    core_options_flush();
}

- (void)setFastforwardFrameSkip:(BOOL)frameSkip {
    settings_t *settings = config_get_ptr();
    if (!settings) {
        return;
    }
    settings->bools.fastforward_frameskip = frameSkip;
}

- (void)loadAmiibo:(NSString *_Nonnull)path {
#ifdef HAVE_DYNAMIC
    runloop_state_t *runloop_st = runloop_state_get_ptr();
    if (!runloop_st || !runloop_st->lib_handle) {
        return;
    }
    
    typedef bool (*retro_azahar_load_amiibo_t)(const char*);
    retro_azahar_load_amiibo_t load_amiibo =
        (retro_azahar_load_amiibo_t)dylib_proc(runloop_st->lib_handle, "retro_azahar_load_amiibo");
    if (load_amiibo) {
        load_amiibo([path UTF8String]);
    }
#endif
}

- (BOOL)isSearchingAmiibo {
#ifdef HAVE_DYNAMIC
    runloop_state_t *runloop_st = runloop_state_get_ptr();
    if (!runloop_st || !runloop_st->lib_handle) {
        return NO;
    }
    
    typedef bool (*retro_azahar_is_searching_amiibo_t)(void);
    retro_azahar_is_searching_amiibo_t is_searching =
        (retro_azahar_is_searching_amiibo_t)dylib_proc(runloop_st->lib_handle,
                                                       "retro_azahar_is_searching_amiibo");
    if (is_searching) {
        return is_searching() ? YES : NO;
    }
#endif
    return NO;
}

- (void)setFullScreen:(BOOL)isFullScreen {
    settings_t *settings = config_get_ptr();
    if (!settings) {
        return;
    }
    
    configuration_set_uint(settings, settings->uints.video_aspect_ratio_idx, isFullScreen ? ASPECT_RATIO_FULL : ASPECT_RATIO_CORE)
    
    command_event(CMD_EVENT_VIDEO_SET_ASPECT_RATIO, NULL);
}

@end

ui_companion_driver_t ui_companion_cocoatouch = {
   NULL, /* init */
   NULL, /* deinit */
   NULL, /* toggle */
   ui_companion_cocoatouch_event_command,
   NULL, /* notify_refresh */
   NULL, /* msg_queue_push */
   NULL, /* render_messagebox */
   NULL, /* get_main_window */
   NULL, /* log_msg */
   NULL, /* is_active */
   ui_companion_cocoatouch_get_app_icons,
   ui_companion_cocoatouch_set_app_icon,
   ui_companion_cocoatouch_get_app_icon_texture,
   NULL, /* browser_window */
   NULL, /* msg_window */
   NULL, /* window */
   NULL, /* application */
   "cocoatouch",
};

#ifndef NO_ROOT_VIEW
int main(int argc, char *argv[])
{
#if TARGET_OS_IOS
    if (jb_enable_ptrace_hack())
        RARCH_LOG("Ptrace hack complete, JIT support is enabled.\n");
    else
        RARCH_WARN("Ptrace hack NOT available; Please use an app like Jitterbug.\n");
#endif
#ifdef HAVE_SDL2
    SDL_SetMainReady();
#endif
   @autoreleasepool {
      return UIApplicationMain(argc, argv, NSStringFromClass([RApplication class]), NSStringFromClass([RetroArch_iOS class]));
   }
}
#endif


