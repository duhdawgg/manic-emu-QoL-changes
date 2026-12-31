/* Tests for the 120 Hz option (Linux). Built by run.sh, which extracts the real code first:
 *  - gfx/manic_refresh.h (included as is): the gap counting, the verdicts, the decisions;
 *  - ui/drivers/ui_cocoatouch.m: the controller's state and its C functions (decls.inc,
 *    funcs.inc: manic_refresh_restart_window, manic_refresh_tick, manic_refresh_set_running,
 *    manic_refresh_reset_for_load). Its Objective-C parts (the display link, the screen checks,
 *    manic_refresh_apply) are stubbed here the way they behave;
 *  - gfx/drivers/gl2.c: the block that shows each frame more than once (dupe_block.inc),
 *    inside a stand-in gl2_frame.
 * Then a simulated phone: a screen refreshing at 60 or 120 Hz (Low Power Mode, iOS raising
 * it without being asked, AirPlay), Metal's three drawables shown in order (FIFO), the
 * sound clock that keeps a game at its speed, fast-forward, pauses, and slow frames. The
 * real controller runs in it; checked: the game's speed, how long each frame stays on screen
 * once settled, when it switches and that it doesn't flap. */

#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "manic_refresh.h"

static int failures;
#define CHECK(cond, ...) do { if (!(cond)) { failures++; printf("FAIL %s:%d: ", __FILE__, __LINE__); \
   printf(__VA_ARGS__); printf("\n"); } } while (0)

/* ------------------------------------------------------------------------------------------ */
/* 1. The header on its own                                                                   */

static void add_gaps(manic_present_stats_t *s, uint64_t *t_ns, const double *gaps_ms, int n, int repeat)
{
   int r, i;
   for (r = 0; r < repeat; r++)
      for (i = 0; i < n; i++)
      {
         *t_ns += (uint64_t)llround(gaps_ms[i] * 1e6);
         manic_present_stats_add(s, *t_ns);
      }
}

static void test_header(void)
{
   manic_present_stats_t s;
   manic_link_stats_t l;
   manic_refresh_state_t st;
   uint64_t t;
   int i;
   static const double g60[]   = { 16.667 };
   static const double g120[]  = { 8.333 };
   static const double g80[]   = { 12.5 };
   static const double jit[]   = { 16.5, 16.9, 16.6, 16.75 };
   static const double mixed[] = { 8.333, 25.0, 16.667, 16.667, 8.333, 25.0 };

   /* the first frame starts the count, no gap */
   memset(&s, 0, sizeof(s)); t = 1000000000ULL;
   manic_present_stats_add(&s, t);
   CHECK(s.gaps == 0 && s.last_ns == t, "first frame counted as a gap");
   /* 60 Hz, 30 frames: 30 gaps of 16.7 */
   add_gaps(&s, &t, g60, 1, 30);
   CHECK(s.gaps == 30 && s.gaps_60 == 30 && s.gaps_120 == 0, "60 Hz: %u %u %u", s.gaps, s.gaps_60, s.gaps_120);
   CHECK(manic_refresh_classify(&s, NULL) == 60, "60 Hz not classified 60");
   /* jitter of a few tenths of a ms stays 60 */
   memset(&s, 0, sizeof(s)); t = 5; manic_present_stats_add(&s, t);
   add_gaps(&s, &t, jit, 4, 8);
   CHECK(s.gaps_60 == 32 && manic_refresh_classify(&s, NULL) == 60, "jittered 60 Hz");
   /* 120 Hz, frames shown twice: all 8.3 */
   memset(&s, 0, sizeof(s)); t = 5; manic_present_stats_add(&s, t);
   add_gaps(&s, &t, g120, 1, 60);
   CHECK(s.gaps_120 == 60 && manic_refresh_classify(&s, NULL) == 120, "120 Hz");
   /* 120 Hz, frames shown once and held back by the sound: a mix, some one refresh apart */
   memset(&s, 0, sizeof(s)); t = 5; manic_present_stats_add(&s, t);
   add_gaps(&s, &t, mixed, 6, 5);
   CHECK(s.gaps_120 == 10 && manic_refresh_classify(&s, NULL) == 120, "uneven 120 Hz: %u", s.gaps_120);
   /* 80 Hz (not a multiple of 60): not 120 */
   memset(&s, 0, sizeof(s)); t = 5; manic_present_stats_add(&s, t);
   add_gaps(&s, &t, g80, 1, 40);
   CHECK(s.gaps_120 == 0 && s.gaps_60 == 0 && manic_refresh_classify(&s, NULL) == 60, "80 Hz");
   /* too few gaps: no verdict from frames */
   memset(&s, 0, sizeof(s)); t = 5; manic_present_stats_add(&s, t);
   add_gaps(&s, &t, g120, 1, 19);
   CHECK(manic_refresh_classify(&s, NULL) == 0, "19 gaps gave a verdict");
   /* pauses of 100 ms or more aren't gaps; time going backwards isn't either */
   memset(&s, 0, sizeof(s)); t = 1000000000ULL; manic_present_stats_add(&s, t);
   manic_present_stats_add(&s, t + 100000000ULL);
   manic_present_stats_add(&s, t + 99999999ULL);
   manic_present_stats_add(&s, t + 100000000ULL);
   CHECK(s.gaps == 0 && s.last_ns == t + 100000000ULL, "pause or backwards time counted");
   /* two frames at the same time (a drawable never shown, timed at its handler) */
   manic_present_stats_add(&s, t + 100000000ULL);
   CHECK(s.gaps == 0, "zero gap counted");
   /* a few stray 8 ms gaps in a 60 Hz window: under 3 stays 60 */
   memset(&s, 0, sizeof(s)); t = 5; manic_present_stats_add(&s, t);
   add_gaps(&s, &t, g60, 1, 25);
   add_gaps(&s, &t, g120, 1, 2);
   CHECK(manic_refresh_classify(&s, NULL) == 60, "2 stray gaps made it 120");

   /* display link: 80 % of samples must agree */
   memset(&l, 0, sizeof(l));
   for (i = 0; i < 9; i++) manic_link_stats_add(&l, 8333.3);
   CHECK(manic_refresh_classify(NULL, &l) == 0, "9 link samples gave a verdict");
   manic_link_stats_add(&l, 8333.3);
   CHECK(manic_refresh_classify(NULL, &l) == 120, "link at 120");
   for (i = 0; i < 3; i++) manic_link_stats_add(&l, 16666.7);
   CHECK(manic_refresh_classify(NULL, &l) == 0, "mixed link (10 of 13) gave a verdict");
   memset(&l, 0, sizeof(l));
   for (i = 0; i < 20; i++) manic_link_stats_add(&l, 16666.7);
   CHECK(manic_refresh_classify(NULL, &l) == 60, "link at 60");
   /* frames win over the link */
   memset(&s, 0, sizeof(s)); t = 5; manic_present_stats_add(&s, t);
   add_gaps(&s, &t, g60, 1, 30);
   memset(&l, 0, sizeof(l));
   for (i = 0; i < 20; i++) manic_link_stats_add(&l, 8333.3);
   CHECK(manic_refresh_classify(&s, &l) == 60, "link won over frames");
   /* not enough frames: the link decides */
   memset(&s, 0, sizeof(s));
   CHECK(manic_refresh_classify(&s, &l) == 120, "link not used without frames");

   /* short of 120 a second: how much */
   memset(&s, 0, sizeof(s)); t = 5; manic_present_stats_add(&s, t);
   CHECK(manic_refresh_shortfall(&s) == 0 && manic_refresh_shortfall(NULL) == 0, "shortfall without frames");
   add_gaps(&s, &t, g120, 1, 58);
   CHECK(manic_refresh_shortfall(&s) == 0, "full 120 is short");
   add_gaps(&s, &t, g60, 1, 1);
   CHECK(manic_refresh_shortfall(&s) == 0, "one missed refresh is short");
   add_gaps(&s, &t, g60, 1, 5);
   CHECK(manic_refresh_shortfall(&s) == 1, "six of 64 missed isn't short");
   add_gaps(&s, &t, g60, 1, 30);
   CHECK(manic_refresh_shortfall(&s) == 2, "a third missed isn't well short");
   memset(&s, 0, sizeof(s)); t = 5; manic_present_stats_add(&s, t);
   add_gaps(&s, &t, g120, 1, 30);
   t += 400000000ULL; manic_present_stats_add(&s, t); /* one long stop isn't a slow screen */
   add_gaps(&s, &t, g120, 1, 10);
   CHECK(manic_refresh_shortfall(&s) == 0, "a pause counted as short");

   /* decisions: up after two 120 windows, down at the first other one, then a rest that grows */
   manic_refresh_reset(&st);
   CHECK(st.swap == 1 && st.hz == 0 && manic_refresh_may_go_up(&st), "reset");
   CHECK(manic_refresh_decide(&st, 0, 0) == 1 && st.hz == 0, "no verdict changed something");
   CHECK(manic_refresh_decide(&st, 120, 0) == 1 && st.hz == 120, "went up after one window");
   CHECK(manic_refresh_decide(&st, 0, 0) == 1 && st.votes == 1, "no verdict reset the votes");
   CHECK(manic_refresh_decide(&st, 60, 0) == 1 && st.votes == 0, "60 didn't reset the votes");
   {
      static const unsigned rests[] = { 8, 16, 32, 60, 60, 60 };
      for (i = 0; i < 6; i++)
      {
         unsigned n;
         CHECK(manic_refresh_decide(&st, 120, 0) == 1 && manic_refresh_decide(&st, 120, 0) == 2, "up %d", i);
         CHECK(manic_refresh_decide(&st, 120, 0) == 2, "120 at 2 changed it");
         CHECK(manic_refresh_decide(&st, 60, 0) == 1 && st.rest == rests[i], "rest %d is %u", i, st.rest);
         for (n = 1; n < rests[i]; n++)
            CHECK(manic_refresh_decide(&st, (n & 1) ? 120 : 0, 0) == 1 && !manic_refresh_may_go_up(&st), "rest %d over after %u", i, n);
         CHECK(manic_refresh_decide(&st, 0, 0) == 1 && manic_refresh_may_go_up(&st), "rest %d not over", i);
      }
   }
   manic_refresh_forgive(&st);
   CHECK(st.downs == 0 && st.rest == 0, "forgive");
   /* short: well short at once, somewhat short twice in a row, never the first window */
   manic_refresh_decide(&st, 120, 0); manic_refresh_decide(&st, 120, 0);
   CHECK(st.swap == 2 && manic_refresh_decide(&st, 120, 2) == 2, "the first window counted");
   CHECK(manic_refresh_decide(&st, 120, 1) == 2 && manic_refresh_decide(&st, 120, 0) == 2
         && manic_refresh_decide(&st, 120, 1) == 2, "single short windows");
   CHECK(manic_refresh_decide(&st, 120, 1) == 1 && st.downs == 1 && st.rest == 8, "two in a row");
   for (i = 0; i < 8; i++) manic_refresh_decide(&st, 60, 0);
   manic_refresh_decide(&st, 120, 2); manic_refresh_decide(&st, 120, 2);
   CHECK(st.swap == 2, "short counted while shown once");
   for (i = 0; i < MANIC_REFRESH_GOOD; i++) manic_refresh_decide(&st, 120, 0);
   CHECK(st.downs == 0, "10 s at 120 Hz didn't forget the earlier return");
   CHECK(manic_refresh_decide(&st, 120, 2) == 1 && st.rest == 8, "well short");
   manic_refresh_reset(&st);
   CHECK(st.swap == 1 && !st.downs && !st.votes && !st.hz && !st.rest && !st.good && !st.shorts, "reset after a game");
}

/* ------------------------------------------------------------------------------------------ */
/* 2. gl2.c's block that shows a frame more than once, in a stand-in gl2_frame                */

#define GL2_FLAG_FRAME_DUPE_LOCK      (1 << 22)
#define GL2_FLAG_MENU_TEXTURE_ENABLE  (1 << 9)
typedef struct { unsigned black_frame_insertion; bool input_driver_nonblock_state; } video_frame_info_t;
typedef struct { uint32_t flags; unsigned manic_swap_interval; int presents; int frames_drawn; int fail_at; } gl2_t;

static bool gl2_frame(gl2_t *gl, const void *frame, unsigned frame_width, unsigned frame_height,
      uint64_t frame_count, unsigned pitch, const char *msg, video_frame_info_t *video_info)
{
   bool input_driver_nonblock_state = video_info->input_driver_nonblock_state;
   (void)frame; (void)frame_width; (void)frame_height; (void)pitch; (void)msg;
   gl->frames_drawn++;
   gl->presents++;                                   /* swap_buffers */
   if (gl->fail_at && gl->presents == gl->fail_at)
      return false;
#define IOS 1
#include "dupe_block.inc"
#undef IOS
   (void)frame_count;
   return true;
}

static void test_gl2_dupes(void)
{
   gl2_t gl;
   video_frame_info_t vi;
   unsigned swap;
   int frame;

   for (swap = 0; swap <= 3; swap++)
   {
      memset(&gl, 0, sizeof(gl)); memset(&vi, 0, sizeof(vi));
      gl.manic_swap_interval = swap;
      for (frame = 0; frame < 10; frame++)
         CHECK(gl2_frame(&gl, &gl, 1, 1, frame, 1, NULL, &vi), "frame failed");
      CHECK(gl.presents == 10 * (int)(swap > 1 ? swap : 1), "swap %u: %d presents for 10 frames", swap, gl.presents);
      CHECK(!(gl.flags & GL2_FLAG_FRAME_DUPE_LOCK), "lock left on");
   }
   /* not while fast-forwarding, with black frame insertion, or in the menu */
   memset(&gl, 0, sizeof(gl)); memset(&vi, 0, sizeof(vi));
   gl.manic_swap_interval = 2; vi.input_driver_nonblock_state = true;
   gl2_frame(&gl, &gl, 1, 1, 0, 1, NULL, &vi);
   CHECK(gl.presents == 1, "repeated while fast-forwarding");
   memset(&gl, 0, sizeof(gl)); memset(&vi, 0, sizeof(vi));
   gl.manic_swap_interval = 2; vi.black_frame_insertion = 1;
   gl2_frame(&gl, &gl, 1, 1, 0, 1, NULL, &vi);
   CHECK(gl.presents == 1, "repeated with black frame insertion");
   memset(&gl, 0, sizeof(gl)); memset(&vi, 0, sizeof(vi));
   gl.manic_swap_interval = 2; gl.flags = GL2_FLAG_MENU_TEXTURE_ENABLE;
   gl2_frame(&gl, &gl, 1, 1, 0, 1, NULL, &vi);
   CHECK(gl.presents == 1, "repeated in the menu");
   /* a repeat that fails: false, lock released */
   memset(&gl, 0, sizeof(gl)); memset(&vi, 0, sizeof(vi));
   gl.manic_swap_interval = 2; gl.fail_at = 2;
   CHECK(!gl2_frame(&gl, &gl, 1, 1, 0, 1, NULL, &vi), "failed repeat not reported");
   CHECK(!(gl.flags & GL2_FLAG_FRAME_DUPE_LOCK), "lock left on after a failure");
}

/* ------------------------------------------------------------------------------------------ */
/* 3. The real controller in a simulated phone                                                 */

typedef int64_t retro_time_t;
typedef struct CADisplayLink CADisplayLink; /* an Objective-C class in the app */
#define _Nullable /* clang's nullability annotation, nothing for gcc */
#define RUNLOOP_FLAG_SLOWMOTION (1 << 25)
#define RUNLOOP_FLAG_FASTMOTION (1 << 26)
#define RUNLOOP_FLAG_PAUSED     (1 << 27)
#define HAVE_VULKAN  1
#define HAVE_THREADS 1

typedef struct { struct { unsigned video_swap_interval, video_black_frame_insertion, video_bfi_dark_frames; } uints; struct { float video_refresh_rate; } floats; } settings_t;
static settings_t sim_settings;
static settings_t *config_get_ptr(void) { return &sim_settings; }

static retro_time_t sim_now;
static uint32_t     sim_flags;
static retro_time_t cpu_features_get_time_usec(void) { return sim_now; }
static uint32_t runloop_get_flags(void) { return sim_flags; }

#include "decls.inc" /* the controller's state, from ui_cocoatouch.m */

/* What the stubs stand for */
static bool sim_vulkan;              /* the game uses the Vulkan driver (else OpenGL: DS 2x-4x) */
static bool sim_presents_available;  /* MoltenVK gave vkGetPastPresentationTimingGOOGLE */
static bool sim_on_phone;            /* not AirPlay */
static bool sim_screen_120;          /* a ProMotion screen */
static manic_present_stats_t sim_present_stats;
static int  sim_link_storage;
static int  sim_applies;
static unsigned sim_swap_requested;  /* what manic_refresh_apply asked RetroArch for */

/* gfx/common/vulkan_common.c's: hands out the counts since the last call (tested on its own
 * by vk_present_test.c) */
bool manic_vulkan_take_present_stats(manic_present_stats_t *out)
{
   *out = sim_present_stats;
   sim_present_stats.time_ns = 0;
   sim_present_stats.gaps = sim_present_stats.gaps_120 = sim_present_stats.gaps_60 = 0;
   if (!sim_presents_available)
      memset(out, 0, sizeof(*out));
   return sim_presents_available;
}

static bool manic_refresh_is_vulkan(void) { return sim_vulkan; }

/* ui_cocoatouch.m's manic_refresh_update_link, the same conditions without UIKit */
static void manic_refresh_update_link(void)
{
   bool want = manic_hz_game && manic_hz_wanted && manic_hz_running
         && manic_refresh_is_vulkan()
         && manic_refresh_may_go_up(&manic_hz_st)
         && sim_screen_120
         && sim_on_phone;
   if (want && !manic_hz_link)
   {
      memset(&manic_hz_link_stats, 0, sizeof(manic_hz_link_stats));
      manic_hz_link = (CADisplayLink *)(void *)&sim_link_storage;
   }
   else if (!want && manic_hz_link)
   {
      manic_hz_link = NULL;
      memset(&manic_hz_link_stats, 0, sizeof(manic_hz_link_stats));
   }
}

/* ui_cocoatouch.m's manic_refresh_apply: RetroArch takes the new swap interval */
static void manic_refresh_apply(unsigned swap)
{
   sim_settings.uints.video_swap_interval = swap;
   sim_settings.floats.video_refresh_rate = (swap > 1) ? 120.0f : 60.0f;
   manic_hz_applied   = swap;
   sim_swap_requested = swap;
   sim_applies++;
}

static void manic_game_log(const char *tag, const char *fmt, ...) { (void)tag; (void)fmt; }
static int64_t sim_busy_us;
static int64_t manic_timing_take_busy_us(void) { return sim_busy_us; }

#include "funcs.inc" /* manic_refresh_restart_window, _tick, _set_running, _reset_for_load */

/* -- the simulated phone -- */
#define MAX_FRAMES 400000
#define AUDIO_FRAME_US (1000000.0 / 60.0) /* the sound rate control keeps a game at 60 a second */

typedef struct
{
   double t;                /* now, us */
   double next_vsync;
   double refresh_us;
   bool   low_power;        /* iOS caps the screen at 60 */
   bool   auto_raise;       /* iOS runs the screen at 120 without being asked */
   int    queue[16]; int qn;/* images waiting to be shown (frame number) */
   int    shown;            /* frame on screen, -1: none */
   unsigned swap;           /* RetroArch's swap interval in use */
   long   frames;           /* game frames run */
   double audio_made;       /* game frames of sound made (after rate control) */
   double audio_played;     /* game frames of sound played */
   double next_audio;       /* next CoreAudio callback */
   double audio_chunk_us;
   double render_us;        /* a game frame's time (emulation + drawing) */
   double render_jitter_us; /* + up to this much more, pseudo-random */
   uint32_t rng;
   double first_shown[MAX_FRAMES]; /* when each game frame first reached the screen (0: never) */
   bool   ff;               /* fast-forward */
   double miss;             /* a notification is up: the share of refreshes that take no frame */
   double miss_sum;
   bool   banner_60;        /* a notification is up: iOS runs the screen at 60 */
   long   sound_gaps;       /* sound callbacks with nothing left to play */
} phone_t;

static phone_t P;

static double frand(void)
{
   P.rng = P.rng * 1664525u + 1013904223u;
   return (double)(P.rng >> 8) / 16777216.0;
}

static double screen_period(void)
{
   bool at_120 = sim_screen_120 && !P.low_power && !P.banner_60 && sim_on_phone && (manic_hz_link || P.auto_raise);
   if (!sim_on_phone) /* AirPlay: a TV at 60 */
      return 1000000.0 / 60.0;
   return at_120 ? 1000000.0 / 120.0 : 1000000.0 / 60.0;
}

/* One screen refresh: the next waiting image is shown (FIFO), the display link fires. */
static void vsync(void)
{
   P.t = P.next_vsync;
   P.miss_sum += P.miss;
   if (P.miss_sum >= 1.0)
      P.miss_sum -= 1.0;
   else if (P.qn)
   {
      int f = P.queue[0];
      memmove(P.queue, P.queue + 1, (size_t)(P.qn - 1) * sizeof(int));
      P.qn--;
      P.shown = f;
      if (f >= 0 && f < MAX_FRAMES && P.first_shown[f] == 0)
         P.first_shown[f] = P.t;
      if (!P.ff) /* MoltenVK's times aren't collected during emulated mailbox */
         manic_present_stats_add(&sim_present_stats, (uint64_t)llround(P.t * 1000.0));
   }
   if (manic_hz_link && manic_hz_running && !manic_hz_window_bad) /* ManicRefreshLinkTarget */
      manic_link_stats_add(&manic_hz_link_stats, P.refresh_us);
   P.refresh_us  = screen_period();
   P.next_vsync += P.refresh_us;
}

static void audio_tick(void)
{
   P.t = P.next_audio;
   P.audio_played += P.audio_chunk_us / AUDIO_FRAME_US;
   P.next_audio   += P.audio_chunk_us;
   if (P.audio_played > P.audio_made && !P.ff && P.frames > 60)
   {
      P.sound_gaps++;
      P.audio_played = P.audio_made; /* silence */
   }
}

/* Lets time pass until `until` (us), refreshing the screen and playing sound on the way. */
static void advance_to(double until)
{
   while (P.next_vsync <= until || P.next_audio <= until)
   {
      if (P.next_vsync <= P.next_audio)
         vsync();
      else
         audio_tick();
   }
   P.t = until;
}

/* Waits for the next event (a refresh or a sound callback). */
static void wait_event(void)
{
   if (P.next_vsync <= P.next_audio)
      vsync();
   else
      audio_tick();
}

static void present(int frame)
{
   if (P.ff)
   {
      /* emulated mailbox: never waits, a newer image replaces a waiting one */
      if (P.qn) P.queue[P.qn - 1] = frame;
      else      P.queue[P.qn++]   = frame;
      return;
   }
   /* Metal has three drawables: the one on screen and up to two waiting */
   while ((P.shown >= 0 ? 1 : 0) + P.qn >= 3)
      wait_event();
   P.queue[P.qn++] = frame;
}

/* One pass of the draw observer: the controller, then a game frame (runloop_iterate). */
static void iterate(void)
{
   unsigned k, shows;
   sim_now = (retro_time_t)P.t;
   manic_refresh_tick();
   if (sim_swap_requested != P.swap)
   {
      /* RetroArch rebuilds the swapchain: the waiting images are shown first */
      while (P.qn)
         wait_event();
      P.swap = sim_swap_requested;
   }
   advance_to(P.t + P.render_us + P.render_jitter_us * frand());
   shows = (P.ff || P.swap < 2) ? 1 : P.swap;
   for (k = 0; k < shows; k++)
   {
      if (k > 0)
         advance_to(P.t + 1000.0); /* the repeat is drawn again (shaders), about 1 ms */
      present((int)P.frames);
   }
   P.frames++;
   if (P.ff)
   {
      /* fast-forward at 2x: the frame limiter, no sound waits (the sound is stretched to
       * real time, the buffer stays half full) */
      advance_to(P.t + 1000000.0 / 120.0 - P.render_us > P.t ? P.t + 1000000.0 / 120.0 - P.render_us : P.t);
      P.audio_made = P.audio_played + 6.0;
   }
   else
   {
      /* RetroArch's sound: a 200 ms buffer (12 game frames). Its rate control (0.5 %) makes
       * a frame's sound a little shorter while the buffer is over half full and longer while
       * under, and writing waits while the frame's sound doesn't fit. */
      double fill   = P.audio_made - P.audio_played;
      double adjust = 1.0 + 0.005 * ((6.0 - (fill < 0.0 ? 0.0 : (fill > 12.0 ? 12.0 : fill))) / 6.0);
      while (P.audio_made + adjust - P.audio_played > 12.0)
         wait_event();
      P.audio_made += adjust;
   }
}

typedef struct
{
   const char *name;
   bool vulkan, presents, wanted, screen_120, on_phone, auto_raise;
   double render_us, jitter_us, chunk_us;
} scenario_t;

static void phone_start(const scenario_t *sc)
{
   memset(&P, 0, sizeof(P));
   P.shown = -1;
   P.rng = 12345;
   P.render_us = sc->render_us; P.render_jitter_us = sc->jitter_us;
   P.audio_chunk_us = sc->chunk_us;
   sim_busy_us = (int64_t)(sc->render_us + sc->jitter_us / 2.0);
   P.auto_raise = sc->auto_raise;
   P.t = 1000000.0;
   sim_now = (retro_time_t)P.t; /* the controller's clock is the phone's */
   P.next_audio = P.t + P.audio_chunk_us;
   sim_vulkan = sc->vulkan; sim_presents_available = sc->presents;
   sim_screen_120 = sc->screen_120; sim_on_phone = sc->on_phone;
   memset(&sim_present_stats, 0, sizeof(sim_present_stats));
   sim_applies = 0; sim_flags = 0;
   sim_settings.uints.video_swap_interval = 7; sim_settings.floats.video_refresh_rate = 7.0f;

   /* PlayViewController: setHighRefreshRate: before the game, then loadGame, then the draw
    * observer starts (ui_cocoatouch.m) */
   manic_hz_game = true; manic_hz_wanted = sc->wanted;
   manic_refresh_update_link();
   manic_refresh_reset_for_load();
   P.swap = sim_swap_requested = sim_settings.uints.video_swap_interval;
   manic_refresh_set_running(true);
   P.refresh_us = screen_period();
   P.next_vsync = P.t + P.refresh_us;
}

static void phone_stop(void)
{
   sim_now = (retro_time_t)P.t;
   manic_refresh_set_running(false); /* rarch_stop_draw_observer */
   manic_hz_game = false; manic_hz_wanted = false;
   manic_refresh_reset_for_load();
}

/* Runs until time `until` (s, from the start). */
static void run_until(double until_s)
{
   double until = 1000000.0 + until_s * 1000000.0;
   while (P.t < until && P.frames < MAX_FRAMES - 4)
      iterate();
}

/* Game frames per second between two times (s), by when they first reached the screen. */
static double game_fps(double from_s, double to_s)
{
   long f, n = 0;
   double from = 1000000.0 + from_s * 1000000.0, to = 1000000.0 + to_s * 1000000.0;
   for (f = 0; f < P.frames; f++)
      if (P.first_shown[f] >= from && P.first_shown[f] < to)
         n++;
   return (double)n / (to_s - from_s);
}

/* Of the frames first shown between the two times, how many stayed on screen for a time
 * other than 1/60 s (uneven frames). */
static long uneven_frames(double from_s, double to_s, long *counted)
{
   long f, bad = 0, n = 0;
   double from = 1000000.0 + from_s * 1000000.0, to = 1000000.0 + to_s * 1000000.0;
   for (f = 1; f < P.frames - 1; f++)
   {
      double a = P.first_shown[f], b = P.first_shown[f + 1];
      if (a < from || a >= to || b == 0)
         continue;
      n++;
      if (fabs((b - a) - 1000000.0 / 60.0) > 200.0)
         bad++;
   }
   if (counted) *counted = n;
   return bad;
}

static void expect_settled(const char *name, double from_s, double to_s, unsigned swap)
{
   long counted, bad = uneven_frames(from_s, to_s, &counted);
   double fps = game_fps(from_s, to_s);
   CHECK(P.swap == swap, "%s: shown %ux, expected %ux", name, P.swap, swap);
   CHECK(fabs(fps - 60.0) < 0.6, "%s: %.2f game frames a second (%.0f-%.0f s)", name, fps, from_s, to_s);
   CHECK(counted > 50 && bad == 0, "%s: %ld of %ld frames uneven (%.0f-%.0f s)", name, bad, counted, from_s, to_s);
}

static void test_phone(void)
{
   static const scenario_t base = { "", true, true, false, true, true, false, 4000.0, 0.0, 512.0 / 48000.0 * 1000000.0 };
   scenario_t sc;
   long counted, bad;
   double fps;

   /* 1. option off, iOS keeps 60 Hz: as before (shown once), never touched */
   sc = base; sc.name = "off, 60 Hz";
   phone_start(&sc);
   run_until(10.0);
   expect_settled(sc.name, 1.0, 10.0, 1);
   CHECK(sim_applies == 0 && manic_hz_link == NULL && manic_hz_st.hz == 60, "%s: %d changes, hz %u", sc.name, sim_applies, manic_hz_st.hz);
   phone_stop();
   CHECK(sim_settings.uints.video_swap_interval == 1 && sim_settings.floats.video_refresh_rate == 60.0f, "settings not reset at stop");

   /* 2. option on: 120 Hz, each frame shown twice, within 1.6 s */
   sc = base; sc.name = "on, 120 Hz"; sc.wanted = true;
   phone_start(&sc);
   CHECK(manic_hz_link != NULL, "%s: no display link", sc.name);
   run_until(1.6);
   CHECK(P.swap == 2, "%s: not shown twice after 1.6 s", sc.name);
   run_until(12.0);
   expect_settled(sc.name, 2.5, 12.0, 2);
   CHECK(sim_applies == 1 && manic_hz_st.hz == 120 && manic_hz_st.downs == 0, "%s: %d changes, %u downs", sc.name, sim_applies, manic_hz_st.downs);
   /* frames shown once on a 120 Hz screen (before the switch) were uneven: that's the point */
   bad = uneven_frames(0.2, 0.9, &counted);
   CHECK(bad > 0, "%s: shown once at 120 Hz was even (%ld of %ld): the test can't see the problem", sc.name, bad, counted);
   {
      long counted_after, bad_after = uneven_frames(2.5, 12.0, &counted_after);
      printf("  %s: before the switch %ld of %ld frames uneven, after it %ld of %ld\n",
            sc.name, bad, counted, bad_after, counted_after);
   }
   phone_stop();
   CHECK(manic_hz_link == NULL, "link left after the game");

   /* 3. option on, Low Power Mode from the start: iOS gives 60, stays once */
   sc = base; sc.name = "on, Low Power Mode"; sc.wanted = true;
   phone_start(&sc);
   P.low_power = true; P.refresh_us = screen_period(); P.next_vsync = P.t + P.refresh_us;
   run_until(8.0);
   expect_settled(sc.name, 1.0, 8.0, 1);
   CHECK(sim_applies == 0, "%s: %d changes", sc.name, sim_applies);
   phone_stop();

   /* 4. option on, Low Power Mode switched on and off during the game, twice */
   sc = base; sc.name = "on, Low Power Mode during the game"; sc.wanted = true;
   phone_start(&sc);
   run_until(10.0);
   expect_settled("before Low Power Mode", 3.0, 10.0, 2);
   P.low_power = true;
   run_until(11.2);
   CHECK(P.swap == 1, "%s: still shown twice 1.2 s after Low Power Mode", sc.name);
   fps = game_fps(10.0, 11.2);
   CHECK(fps > 40.0, "%s: game ran at %.1f fps while switching down", sc.name, fps);
   run_until(20.0);
   expect_settled("in Low Power Mode", 12.0, 20.0, 1);
   P.low_power = false;
   run_until(30.0);
   expect_settled("after Low Power Mode", 22.0, 30.0, 2);
   P.low_power = true; /* second time: down, a longer rest, then 120 Hz again by itself */
   run_until(31.2);
   CHECK(P.swap == 1 && manic_hz_link == NULL, "%s: second down (swap %u, link %p)", sc.name, P.swap, (void *)manic_hz_link);
   P.low_power = false;
   run_until(50.0);
   expect_settled("after the second Low Power Mode", 43.0, 50.0, 2);
   CHECK(sim_applies == 5, "%s: %d changes, expected 5", sc.name, sim_applies);
   /* a pause ends a rest */
   P.low_power = true;
   run_until(51.2);
   CHECK(P.swap == 1 && manic_hz_link == NULL, "%s: third down", sc.name);
   P.low_power = false;
   manic_refresh_set_running(false);
   advance_to(P.t + 2000000.0);
   sim_now = (retro_time_t)P.t;
   manic_refresh_set_running(true);
   CHECK(manic_hz_link != NULL, "%s: not asking for 120 Hz again after a pause", sc.name);
   run_until(62.0);
   expect_settled("after the third down and a pause", 57.0, 62.0, 2);
   phone_stop();

   /* 5. option off, but iOS runs the screen at 120 Hz anyway: the safety net */
   sc = base; sc.name = "off, iOS at 120 Hz anyway"; sc.auto_raise = true;
   phone_start(&sc);
   run_until(10.0);
   expect_settled(sc.name, 2.5, 10.0, 2);
   CHECK(manic_hz_link == NULL, "%s: asked for 120 Hz with the option off", sc.name);
   phone_stop();

   /* 6. OpenGL (DS 2x-4x): always 60 Hz, once per refresh, and no display link: nothing
    *    measures OpenGL frames, and taking the link's 120 Hz on trust showed each frame twice
    *    while the OpenGL screen stayed at 60 Hz, halving the game's speed (owner, Dec 16) */
   sc = base; sc.name = "OpenGL, on"; sc.vulkan = false; sc.presents = false; sc.wanted = true;
   phone_start(&sc);
   run_until(10.0);
   expect_settled(sc.name, 1.0, 10.0, 1);
   CHECK(manic_hz_link == NULL && sim_applies == 0, "%s: link %p, %d changes", sc.name, (void *)manic_hz_link, sim_applies);
   phone_stop();
   /* a renderer switch from Vulkan at 120 Hz (DS 1x) to OpenGL (DS 2x): loadGame resets it */
   sc = base; sc.name = "Vulkan at 120 Hz, then OpenGL"; sc.wanted = true;
   phone_start(&sc);
   run_until(6.0);
   CHECK(P.swap == 2 && manic_hz_link != NULL, "%s: not at 120 Hz on Vulkan (swap %u)", sc.name, P.swap);
   sim_vulkan = false; sim_presents_available = false;
   manic_refresh_reset_for_load(); /* -[RetroArch_iOS loadGame:] */
   P.swap = sim_swap_requested = sim_settings.uints.video_swap_interval;
   run_until(16.0);
   expect_settled(sc.name, 8.0, 16.0, 1);
   CHECK(manic_hz_link == NULL, "%s: still asking for 120 Hz on OpenGL", sc.name);
   phone_stop();
   sc.name = "OpenGL, off"; sc.wanted = false;
   phone_start(&sc);
   run_until(8.0);
   expect_settled(sc.name, 1.0, 8.0, 1);
   CHECK(sim_applies == 0, "%s: %d changes", sc.name, sim_applies);
   phone_stop();

   /* 7. AirPlay: the game on a 60 Hz TV */
   sc = base; sc.name = "AirPlay, Vulkan, on"; sc.wanted = true; sc.on_phone = false;
   phone_start(&sc);
   run_until(8.0);
   expect_settled(sc.name, 1.0, 8.0, 1);
   CHECK(manic_hz_link == NULL && sim_applies == 0, "%s: link %p, %d changes", sc.name, (void *)manic_hz_link, sim_applies);
   phone_stop();
   sc = base; sc.name = "AirPlay started during an OpenGL game"; sc.vulkan = false; sc.presents = false; sc.wanted = true;
   phone_start(&sc);
   run_until(6.0);
   CHECK(P.swap == 1 && manic_hz_link == NULL, "%s: not once before AirPlay", sc.name);
   sim_on_phone = false; /* the game view moves to the TV */
   run_until(14.0);
   expect_settled(sc.name, 8.0, 14.0, 1);
   CHECK(manic_hz_link == NULL && sim_applies == 0, "%s: link %p, %d changes", sc.name, (void *)manic_hz_link, sim_applies);
   phone_stop();

   /* 8. a heavy game (3DS-like: 6-14 ms a frame) at 120 Hz: settles, no flapping */
   sc = base; sc.name = "on, heavy frames"; sc.wanted = true; sc.render_us = 6000.0; sc.jitter_us = 8000.0;
   phone_start(&sc);
   run_until(20.0);
   expect_settled(sc.name, 3.0, 20.0, 2);
   CHECK(sim_applies == 1 && manic_hz_st.downs == 0, "%s: %d changes, %u downs", sc.name, sim_applies, manic_hz_st.downs);
   phone_stop();

   /* 8a. notifications (owner, Dec 28: they slow the game down for a few seconds): 5 s each, 25 s
    *     apart, with 120 Hz not kept up by some refreshes, or gone. At most a second of slow game
    *     at the start of one, 120 Hz back after each. (At 60 Hz the screen is taken to keep up.) */
   {
      static const double misses[] = { 0.10, 0.20, 0.33, 0.50, 0.0 };
      int m, n;
      for (m = 0; m < 5; m++)
      {
         sc = base; sc.name = "on, notifications"; sc.wanted = true;
         phone_start(&sc);
         run_until(5.0);
         for (n = 0; n < 4; n++)
         {
            double from = 5.0 + 25.0 * n, x;
            long gaps = P.sound_gaps;
            P.banner_60 = misses[m] == 0.0;
            for (x = 0.0; x < 5.0; x += 0.02)
            {
               P.miss = P.swap == 2 ? misses[m] : 0.0;
               run_until(from + x);
            }
            fps = game_fps(from + 1.6, from + 4.4);
            CHECK(fps > 59.0 && fps < 63.0 /* the sound buffer fills up again */, "missing %.0f%%, notification %d: %.1f fps after 1.6 s", misses[m] * 100.0, n, fps);
            CHECK(P.sound_gaps - gaps < 80, "missing %.0f%%, notification %d: %ld sound gaps", misses[m] * 100.0, n, P.sound_gaps - gaps);
            if (n == 0)
               printf("  notification, %.0f%% missed%s: %.0f fps in its first second, then %.0f; %ld short sound gaps\n",
                     misses[m] * 100.0, P.banner_60 ? " (screen at 60)" : "", game_fps(from, from + 1.0), fps, P.sound_gaps - gaps);
            P.miss = 0.0; P.banner_60 = false;
            run_until(from + 25.0);
            CHECK(P.swap == 2, "missing %.0f%%: no 120 Hz 20 s after notification %d", misses[m] * 100.0, n);
         }
         phone_stop();
      }
   }

   /* 8a2. a game that needs more than a frame's time itself: left at 120 Hz, no flapping */
   sc = base; sc.name = "on, a game too slow for 60"; sc.wanted = true; sc.render_us = 21000.0; sc.jitter_us = 3000.0;
   phone_start(&sc);
   run_until(30.0);
   CHECK(sim_applies <= 1, "%s: %d changes", sc.name, sim_applies);
   phone_stop();

   /* 8b. fast-forward before 120 Hz was measured: goes to 120 during it, stays after it */
   sc = base; sc.name = "on, fast-forward from the start"; sc.wanted = true;
   phone_start(&sc);
   P.ff = true; sim_flags = RUNLOOP_FLAG_FASTMOTION;
   run_until(3.0);
   CHECK(sim_settings.floats.video_refresh_rate == 120.0f && manic_hz_st.hz == 120 && sim_applies == 1,
         "%s: rate %.0f, hz %u, %d changes", sc.name, sim_settings.floats.video_refresh_rate, manic_hz_st.hz, sim_applies);
   P.ff = false; sim_flags = 0;
   run_until(10.0);
   expect_settled(sc.name, 4.0, 10.0, 2);
   CHECK(sim_applies == 1 && manic_hz_st.downs == 0, "%s: %d changes, %u downs", sc.name, sim_applies, manic_hz_st.downs);
   phone_stop();

   /* 8c. the same in Low Power Mode, and with the option off: stays at 60 */
   sc.name = "fast-forward, Low Power Mode";
   phone_start(&sc);
   P.low_power = true; P.refresh_us = screen_period();
   P.ff = true; sim_flags = RUNLOOP_FLAG_FASTMOTION;
   run_until(3.0);
   CHECK(sim_applies == 0 && manic_hz_st.hz == 60, "%s: %d changes, hz %u", sc.name, sim_applies, manic_hz_st.hz);
   phone_stop();
   sc.name = "fast-forward, option off"; sc.wanted = false;
   phone_start(&sc);
   P.ff = true; sim_flags = RUNLOOP_FLAG_FASTMOTION;
   run_until(3.0);
   CHECK(sim_applies == 0, "%s: %d changes", sc.name, sim_applies);
   phone_stop();

   /* 9. fast-forward and slow motion during a 120 Hz game: no decisions in them */
   sc = base; sc.name = "on, fast-forward"; sc.wanted = true;
   phone_start(&sc);
   run_until(5.0);
   P.ff = true; sim_flags = RUNLOOP_FLAG_FASTMOTION;
   run_until(9.0);
   CHECK(P.swap == 2 && sim_applies == 1, "%s: changed during fast-forward (swap %u, %d changes)", sc.name, P.swap, sim_applies);
   P.ff = false; sim_flags = RUNLOOP_FLAG_SLOWMOTION;
   run_until(10.0);
   sim_flags = 0;
   run_until(18.0);
   expect_settled("after fast-forward", 11.0, 18.0, 2);
   CHECK(sim_applies == 1 && manic_hz_st.downs == 0, "%s: %d changes, %u downs", sc.name, sim_applies, manic_hz_st.downs);
   phone_stop();

   /* 10. a pause (game menu): no 120 Hz request meanwhile, back after it */
   sc = base; sc.name = "on, pause"; sc.wanted = true;
   phone_start(&sc);
   run_until(5.0);
   manic_refresh_set_running(false); /* pause: rarch_stop_draw_observer */
   CHECK(manic_hz_link == NULL, "%s: still asking for 120 Hz while paused", sc.name);
   advance_to(P.t + 3000000.0);
   sim_now = (retro_time_t)P.t;
   manic_refresh_set_running(true);  /* resume */
   CHECK(manic_hz_link != NULL, "%s: not asking again after the pause", sc.name);
   run_until(16.0);
   expect_settled("after the pause", 9.5, 16.0, 2);
   phone_stop();

   /* 11. Vulkan without frame times (a device made without the extension): link only */
   sc = base; sc.name = "Vulkan without frame times, on"; sc.presents = false; sc.wanted = true;
   phone_start(&sc);
   run_until(8.0);
   expect_settled(sc.name, 2.5, 8.0, 2);
   phone_stop();
   sc.name = "Vulkan without frame times, off"; sc.wanted = false; sc.auto_raise = false;
   phone_start(&sc);
   run_until(6.0);
   expect_settled(sc.name, 1.0, 6.0, 1);
   phone_stop();

   /* 12. a 60 Hz screen (no ProMotion), option on anyway: never asks, never changes */
   sc = base; sc.name = "60 Hz screen, on"; sc.wanted = true; sc.screen_120 = false;
   phone_start(&sc);
   run_until(6.0);
   expect_settled(sc.name, 1.0, 6.0, 1);
   CHECK(manic_hz_link == NULL && sim_applies == 0, "%s: link or changes", sc.name);
   phone_stop();

   /* 13. games that aren't set up (a look's preview, setHighRefreshRate: never called) */
   manic_hz_game = false;
   manic_refresh_set_running(true);
   CHECK(!manic_hz_running && manic_hz_link == NULL, "controller ran without a game");
   manic_refresh_set_running(false);
}

int main(void)
{
   manic_bfi_wanted = false; /* Sharper Motion: tested on its own by sharper_test.c */
   test_header();
   test_gl2_dupes();
   test_phone();
   if (failures)
   {
      printf("%d check(s) failed\n", failures);
      return 1;
   }
   printf("refresh_test: all checks passed\n");
   return 0;
}
