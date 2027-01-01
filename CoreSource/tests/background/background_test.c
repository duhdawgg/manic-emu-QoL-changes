/* The game while the app is left and comes back (see run.sh): the real frame loop, pause, resume and setShaderWith: of
 * ui_cocoatouch.m and video_driver_cached_frame, with an iOS that behaves like the real one in the one way that
 * matters here: the first use of the GPU in the background loses it for good. */
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "stubs.h"

/* ---- a pretend iOS ---- */
static enum { ACTIVE, INACTIVE, BACKGROUND } scene = ACTIVE;
static bool gpu_lost;              /* for good, as MoltenVK does it */
static const char *lost_by;
static unsigned frames;            /* frames the game has run */
static const char *look_shown;     /* the look the game has now */
static bool state_queued, state_loaded;
static bool reloaded;

static void use_gpu(const char *what)
{
   if (scene == BACKGROUND && !gpu_lost)
   {
      gpu_lost = true;
      lost_by  = what;
   }
}
bool manic_app_in_background(void) { return scene == BACKGROUND; }

/* ---- what the extracted code calls ---- */
static bool going_to_stop, paused_flag;
static bool LibretroInitial = true, ManicPaused;
static audio_driver_state_t audio_st = { (void*)1 };
static double needToLoadStateDelay;
static const char *needToLoadStatePath;
static retro_time_t pace_next_allowed_us, pace_period_us;
static void *pace_timer;
static settings_t settings_st;
static CFRunLoopObserverRef iterate_observer;
static runloop_state_t runloop_state;
static recording_state_t recording_state;
static video_driver_state_t video_driver_st;
static unsigned observer_count;

static bool get_is_libretro_going_to_stop(void) { return going_to_stop; }
static void manic_refresh_tick(void) { }
static void manic_refresh_set_running(bool on) { (void)on; }
static void manic_timing_reset(void) { }
static bool rarch_pace_active(void) { return false; }
static void rarch_pace_reset(void) { }
static void rarch_pace_measure(void) { }
static void rarch_pace_invalidate_timer(void) { }
static void rarch_pace_schedule_wake(retro_time_t us) { (void)us; }
static retro_time_t cpu_features_get_time_usec(void) { return 1; }
static uint32_t runloop_get_flags(void) { return paused_flag ? RUNLOOP_FLAG_PAUSED : 0; }
static void manic_game_log_heartbeat(int ret) { (void)ret; }
static bool manic_game_log_timing_due(void) { return false; }
static void manic_game_log_timing(int heat, bool low_power) { (void)heat; (void)low_power; }
static void ui_companion_cocoatouch_event_command(void *d, int c) { (void)d; (void)c; }
static audio_driver_state_t *audio_state_get_ptr(void) { return &audio_st; }
static bool audio_driver_start(bool shutdown) { (void)shutdown; return true; }
static bool microphone_driver_start(void) { return true; }
static settings_t *config_get_ptr(void) { return &settings_st; }
static runloop_state_t *runloop_state_get_ptr(void) { return &runloop_state; }
static recording_state_t *recording_state_get_ptr(void) { return &recording_state; }
static bool menu_shader_get(void) { return true; }
static void video_shader_toggle(settings_t *s, bool on) { (void)s; (void)on; use_gpu("switching the look"); look_shown = NULL; }
static bool set_shader_preset(const char *path) { use_gpu("building a look"); look_shown = path; return true; }
static bool file_exists(const char *path) { return path != NULL; }
static void restore_speed(void) { }
static void load_game(void) { use_gpu("loading the game"); reloaded = true; }
static bool load_state(const char *path) { (void)path; state_queued = true; return true; }
static void log_line(const char *tag, const char *fmt, ...) { (void)tag; (void)fmt; }

static void draw_last_frame(const void *d, unsigned w, unsigned h, size_t p)
{
   (void)d; (void)w; (void)h; (void)p;
   use_gpu("drawing the last frame again");
}
static void task_queue_check(void)
{
   if (state_queued) /* a 3DS state goes to the GPU when it's loaded */
   {
      use_gpu("loading a state");
      state_queued = false;
      state_loaded = true;
   }
}
static int runloop_iterate(void)
{
   if (!paused_flag)
   {
      use_gpu("a frame of the game");
      frames++;
   }
   return 0;
}
static CFRunLoopObserverRef CFRunLoopObserverCreate(int a, int b, bool c, int d, void (*f)(CFRunLoopObserverRef, CFRunLoopActivity, void*), int e)
{
   CFRunLoopObserverRef o = calloc(1, sizeof(*o));
   (void)a; (void)b; (void)c; (void)d; (void)e;
   o->call = f;
   o->valid = true;
   observer_count++;
   return o;
}
static void CFRunLoopAddObserver(int loop, CFRunLoopObserverRef o, int mode) { (void)loop; (void)o; (void)mode; }
static bool CFRunLoopObserverIsValid(CFRunLoopObserverRef o) { return o->valid; }
static void CFRunLoopObserverInvalidate(CFRunLoopObserverRef o) { o->valid = false; }
static void CFRelease(CFRunLoopObserverRef o) { observer_count--; free(o); }
static int CFRunLoopGetMain(void) { return 0; }
static void CFRunLoopWakeUp(int loop) { (void)loop; }

#include "cached_frame.inc"

/* CMD_EVENT_PAUSE draws the last frame again (runloop_pause_checks) */
static void command_event(int cmd, void *data)
{
   (void)data;
   if (cmd == CMD_EVENT_PAUSE)
   {
      paused_flag = true;
      video_driver_cached_frame();
   }
   else if (cmd == CMD_EVENT_UNPAUSE)
      paused_flag = false;
}

#include "observer.inc"
#include "methods.inc"

/* ---- the app around it (PlayViewController) ---- */
static bool menu_open, online;
static const char *look_wanted;
static void tick(void) { if (iterate_observer && iterate_observer->valid) iterate_observer->call(iterate_observer, 0, NULL); }

static void leave(void) /* UIScene.willDeactivate */
{
   scene = INACTIVE;
   if (!online)
      game_pause();
}
static void come_back(void) /* willEnterForeground, then didActivate */
{
   scene = INACTIVE;
   tick();
   scene = ACTIVE;
   if (!menu_open)
      game_resume();
}

static void start_over(void)
{
   if (iterate_observer)
      rarch_stop_draw_observer();
   scene = ACTIVE; gpu_lost = false; lost_by = NULL; frames = 0; paused_flag = false; ManicPaused = false;
   menu_open = online = state_queued = state_loaded = reloaded = false;
   look_shown = look_wanted = NULL; needToLoadStatePath = NULL; needToLoadStateDelay = 0;
   runloop_state.current_core.flags = RETRO_CORE_FLAG_INITED;
   runloop_state.retro_ctx.frame_cb = draw_last_frame;
   rarch_start_draw_observer();
}

static int bad;
static void check(const char *what, bool ok)
{
   if (gpu_lost)
      printf("   %-62s the picture is GONE (%s)\n", what, lost_by);
   else
      printf("   %-62s %s\n", what, ok ? "fine" : "WRONG");
   if (gpu_lost || !ok)
      bad++;
}

int main(void)
{
   unsigned i, n, games = 20000, lost = 0;
   char first[80] = "";

   start_over(); leave(); scene = BACKGROUND; for (i = 0; i < 5; i++) tick(); come_back(); tick();
   check("left and back again", frames == 1);

   start_over(); menu_open = true; game_pause(); leave(); menu_open = false; game_resume(); scene = BACKGROUND;
   for (i = 0; i < 5; i++) tick();
   come_back(); n = frames; tick();
   check("the game menu finishes closing while the app is left", frames == n + 1);

   start_over(); leave(); scene = BACKGROUND; load_state("spot"); game_resume(); tick(); come_back(); tick();
   check("a 3DS game's saved spot is loaded after the app was left", state_loaded && frames);

   start_over(); online = true; leave(); tick(); scene = BACKGROUND; for (i = 0; i < 5; i++) tick(); come_back(); n = frames; tick();
   check("an online DS game (it isn't paused) is left", frames == n + 1);

   start_over(); online = true; leave(); scene = BACKGROUND; online = false; game_pause(); come_back(); tick();
   check("a game is paused only after the app was left", frames > 0);

   start_over(); leave(); scene = BACKGROUND; set_shader("lcd"); come_back(); tick();
   check("a look is set while the app is in the background", look_shown && !strcmp(look_shown, "lcd"));

   start_over(); set_shader("lcd"); leave(); scene = BACKGROUND; set_shader("lcd"); set_shader(NULL); come_back(); tick();
   check("a look is switched off in the background", look_shown == NULL);

   start_over(); leave(); scene = BACKGROUND; set_shader("lcd"); menu_open = true; come_back();
   set_shader("crt"); menu_open = false; game_resume(); tick();
   check("another look picked in the menu after coming back stays", look_shown && !strcmp(look_shown, "crt"));

   start_over(); menu_open = true; game_pause(); needToLoadStatePath = "kept"; leave(); menu_open = false; game_resume();
   scene = BACKGROUND; tick(); come_back(); tick();
   check("a reload (another resolution) that waits for resume", reloaded && state_loaded && frames);

   srand(1);
   for (i = 0; i < games; i++)
   {
      unsigned steps = 5 + rand() % 40;
      start_over();
      while (steps--)
      {
         switch (rand() % 12)
         {
            case 0: if (scene == ACTIVE) leave(); break;
            case 1: if (scene == INACTIVE) scene = BACKGROUND; break;
            case 2: if (scene != ACTIVE) come_back(); break;
            case 3: if (scene == ACTIVE && !menu_open && !online) { menu_open = true; game_pause(); } break;
            case 4: if (menu_open) { menu_open = false; game_resume(); } break;       /* its closing ends at any time */
            case 5: if (!menu_open) { load_state("spot"); game_resume(); } break;      /* a timer */
            case 6: set_shader(look_wanted = (rand() % 3 ? "lcd" : NULL)); break;
            case 7: if (!menu_open) online = rand() % 2; break;
            case 8: if (!online) game_pause(); break;                                  /* an alert, say */
            case 9: if (paused_flag && !needToLoadStatePath) needToLoadStatePath = "kept"; break;
            default: tick(); break;
         }
      }
      if (scene != ACTIVE)
         come_back();
      if (menu_open) { menu_open = false; game_resume(); }
      if (paused_flag) game_resume();
      n = frames;
      tick();
      if (gpu_lost)
      {
         lost++;
         if (!*first)
            snprintf(first, sizeof(first), "%s", lost_by);
      }
      else if (frames != n + 1 || look_shown != look_wanted || state_queued || needToLoadStatePath || observer_count != 1)
      {
         printf("   game %u: back in the app, but it isn't as it should be (frames %u -> %u, look %s, wanted %s)\n", i, n, frames,
               look_shown ? look_shown : "none", look_wanted ? look_wanted : "none");
         return 2;
      }
   }
   if (lost)
      printf("   %u random games: the picture is GONE in %u (the first by: %s)\n", games, lost, first);
   else
      printf("   %u random games of leaving and coming back: every one goes on, with its look\n", games);
   rarch_stop_draw_observer();
   if (bad || lost)
      return 1;
   printf("all fine\n");
   return 0;
}
