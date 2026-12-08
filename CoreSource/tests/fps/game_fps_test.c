/* Tests for the FPS counter's game rate (QoL build), on Linux:
 *  - gfx/video_game_frames.h: the changed-frame counter for cores that don't count their own
 *    frames (mGBA: GB, GBC, GBA), with frames shaped like mGBA's (RGB565, rows padded to 256
 *    pixels, one reused buffer, NULL when frameskip skips a frame);
 *  - the code RetroArch runs (extracted by run.sh, not copied): video_driver.c's per-frame block
 *    and its want/get functions, and the body of ui_cocoatouch.m's gameFramesPerSecond, with a
 *    fake clock and a fake core (one that exports retro_manic_game_frame_count, like the DS
 *    core, or one that doesn't).
 * Every check prints its numbers; any failure makes the program exit 1. */
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <libretro.h>

/* retro_time_t comes from libretro.h */
static retro_time_t fake_now = 1000000;
static retro_time_t cpu_features_get_time_usec(void) { return fake_now; }

#include "gfx/video_game_frames.h"
#include "state_block.inc"           /* video_driver.c: state, video_driver_want/get_game_frames */

/* video_driver.c's block in video_driver_frame(), with the variables it uses */
static void video_frame(const void *data, unsigned width, unsigned height, size_t pitch,
      enum retro_pixel_format video_driver_pix_fmt)
{
   retro_time_t new_time = fake_now;
#include "frame_block.inc"
}

/* ui_cocoatouch.m's gameFramesPerSecond, as C, with a fake loaded core */
typedef struct { void *lib_handle; } runloop_state_t;
static runloop_state_t fake_runloop;
static runloop_state_t *runloop_state_get_ptr(void) { return &fake_runloop; }
typedef void (*function_t)(void);
static bool core_exports_count;
static uint64_t core_count;
static uint64_t fake_core_count_fn(void) { return core_count; }
static function_t dylib_proc(void *lib, const char *sym)
{
   if (lib && core_exports_count && !strcmp(sym, "retro_manic_game_frame_count"))
      return (function_t)fake_core_count_fn;
   return NULL;
}
#define HAVE_DYNAMIC 1
static double game_frames_per_second(void)
{
#include "objc_block.inc"
}

static int failures;
static void check(bool ok, const char *what)
{
   printf("   %s %s\n", ok ? "ok  " : "FAIL", what);
   if (!ok)
      failures++;
}

/* ---- frames like mGBA's ---- */
#define PITCH_PX 256                      /* VIDEO_WIDTH_MAX in mGBA's libretro.c */
static uint8_t frame_buf[PITCH_PX * 224 * 4];
static uint32_t rng = 12345;
static uint32_t next_rand(void) { rng = rng * 1103515245u + 12345u; return rng >> 8; }

/* Draws picture number `pic` (same number = same picture) into the reused buffer; the padding
 * past the width gets new garbage every time, as it may in a real core. */
static void draw(unsigned w, unsigned h, unsigned bpp, unsigned pic)
{
   unsigned x, y, b;
   size_t pitch = (size_t)PITCH_PX * bpp;
   for (y = 0; y < h; y++)
   {
      uint8_t *row = frame_buf + y * pitch;
      for (x = 0; x < w; x++)
         for (b = 0; b < bpp; b++)
            row[x * bpp + b] = (uint8_t)(x * 7 + y * 13 + b * 29 + pic * 101);
      for (x = w * bpp; x < pitch; x++)
         row[x] = (uint8_t)next_rand();
   }
}

static void reset_counter(video_game_frames_t *g) { video_game_frames_free(g); memset(g, 0, sizeof(*g)); }

/* Feeds 1 + n frames where the picture changes every k-th frame (k = 0: never). */
static void feed_pattern(video_game_frames_t *g, unsigned w, unsigned h, unsigned k, unsigned n)
{
   unsigned i, pic = 0;
   draw(w, h, 2, pic);
   video_game_frames_add(g, frame_buf, false, w, h, PITCH_PX * 2, 2);
   for (i = 1; i <= n; i++)
   {
      if (k && i % k == 0)
         pic++;
      draw(w, h, 2, pic);
      video_game_frames_add(g, frame_buf, false, w, h, PITCH_PX * 2, 2);
   }
}

static void test_counter(void)
{
   video_game_frames_t g;
   unsigned k;
   char what[160];
   uint64_t c0, n0;
   memset(&g, 0, sizeof(g));

   printf("== changed-frame counter (gfx/video_game_frames.h)\n");
   for (k = 0; k <= 4; k++)
   {
      unsigned want = k ? 60 / k : 0;
      /* GBA 240x160 and GB 160x144, RGB565, rows padded to 256 pixels */
      reset_counter(&g);
      feed_pattern(&g, 240, 160, k, 60);
      snprintf(what, sizeof(what), "GBA, a new picture every %u frames (0: never): %llu changed of %llu (want %u of 60)",
            k, (unsigned long long)g.changed, (unsigned long long)g.classified, want);
      check(g.changed == want && g.classified == 60, what);
      reset_counter(&g);
      feed_pattern(&g, 160, 144, k, 60);
      snprintf(what, sizeof(what), "GB, a new picture every %u frames (0: never): %llu changed of %llu (want %u of 60)",
            k, (unsigned long long)g.changed, (unsigned long long)g.classified, want);
      check(g.changed == want && g.classified == 60, what);
   }

   /* one pixel anywhere: first, middle, last; also only the high byte of the last pixel */
   {
      static const struct { unsigned x, y, byte; } spots[] = { {0,0,0}, {119,80,1}, {239,159,0}, {239,159,1} };
      unsigned s;
      for (s = 0; s < sizeof(spots) / sizeof(spots[0]); s++)
      {
         reset_counter(&g);
         draw(240, 160, 2, 7);
         video_game_frames_add(&g, frame_buf, false, 240, 160, PITCH_PX * 2, 2);
         frame_buf[spots[s].y * PITCH_PX * 2 + spots[s].x * 2 + spots[s].byte] ^= 0x40;
         video_game_frames_add(&g, frame_buf, false, 240, 160, PITCH_PX * 2, 2);
         video_game_frames_add(&g, frame_buf, false, 240, 160, PITCH_PX * 2, 2); /* same again */
         snprintf(what, sizeof(what), "one changed byte at pixel %u,%u (byte %u): %llu changed of %llu (want 1 of 2)",
               spots[s].x, spots[s].y, spots[s].byte, (unsigned long long)g.changed, (unsigned long long)g.classified);
         check(g.changed == 1 && g.classified == 2, what);
      }
   }

   /* frameskip: NULL repeats the last frame */
   reset_counter(&g);
   draw(240, 160, 2, 1);
   video_game_frames_add(&g, NULL, false, 240, 160, PITCH_PX * 2, 2);       /* nothing to repeat yet */
   video_game_frames_add(&g, frame_buf, false, 240, 160, PITCH_PX * 2, 2);
   video_game_frames_add(&g, NULL, false, 240, 160, PITCH_PX * 2, 2);
   draw(240, 160, 2, 2);
   video_game_frames_add(&g, frame_buf, false, 240, 160, PITCH_PX * 2, 2);
   video_game_frames_add(&g, NULL, false, 240, 160, PITCH_PX * 2, 2);
   snprintf(what, sizeof(what), "repeated frames (NULL) count as unchanged: %llu changed of %llu (want 1 of 3)",
         (unsigned long long)g.changed, (unsigned long long)g.classified);
   check(g.changed == 1 && g.classified == 3, what);

   /* hardware frames can't be looked at; the next software frame has nothing to compare to */
   reset_counter(&g);
   draw(240, 160, 2, 1);
   video_game_frames_add(&g, frame_buf, false, 240, 160, PITCH_PX * 2, 2);
   video_game_frames_add(&g, NULL, true, 240, 160, 0, 2);
   video_game_frames_add(&g, NULL, true, 240, 160, 0, 2);
   video_game_frames_add(&g, NULL, false, 240, 160, PITCH_PX * 2, 2);       /* repeat of a hw frame */
   video_game_frames_add(&g, frame_buf, false, 240, 160, PITCH_PX * 2, 2);
   draw(240, 160, 2, 2);
   video_game_frames_add(&g, frame_buf, false, 240, 160, PITCH_PX * 2, 2);
   snprintf(what, sizeof(what), "hardware frames aren't counted: %llu changed of %llu (want 1 of 1)",
         (unsigned long long)g.changed, (unsigned long long)g.classified);
   check(g.changed == 1 && g.classified == 1, what);

   /* size change (Super Game Boy borders): counts as a change, then compares at the new size */
   reset_counter(&g);
   draw(160, 144, 2, 1);
   video_game_frames_add(&g, frame_buf, false, 160, 144, PITCH_PX * 2, 2);
   draw(256, 224, 2, 1);
   video_game_frames_add(&g, frame_buf, false, 256, 224, PITCH_PX * 2, 2);
   draw(256, 224, 2, 1);
   video_game_frames_add(&g, frame_buf, false, 256, 224, PITCH_PX * 2, 2);
   snprintf(what, sizeof(what), "160x144 -> 256x224: %llu changed of %llu (want 1 of 2), copy %zu bytes",
         (unsigned long long)g.changed, (unsigned long long)g.classified, g.last_cap);
   check(g.changed == 1 && g.classified == 2 && g.last_cap == 256 * 224 * 2, what);

   /* packed rows (pitch == width * bpp) */
   reset_counter(&g);
   {
      static uint8_t packed[100 * 50 * 2];
      memset(packed, 3, sizeof(packed));
      video_game_frames_add(&g, packed, false, 100, 50, 200, 2);
      video_game_frames_add(&g, packed, false, 100, 50, 200, 2);
      packed[sizeof(packed) - 1] ^= 1;
      video_game_frames_add(&g, packed, false, 100, 50, 200, 2);
   }
   snprintf(what, sizeof(what), "packed rows: %llu changed of %llu (want 1 of 2)",
         (unsigned long long)g.changed, (unsigned long long)g.classified);
   check(g.changed == 1 && g.classified == 2, what);

   /* too big to compare (over 4 MiB): unknown, no copy kept */
   reset_counter(&g);
   {
      size_t big_pitch = 2048 * 4;
      uint8_t *big = (uint8_t*)calloc(1, big_pitch * 1024);
      video_game_frames_add(&g, big, false, 2048, 1024, big_pitch, 4);
      video_game_frames_add(&g, big, false, 2048, 1024, big_pitch, 4);
      free(big);
   }
   snprintf(what, sizeof(what), "frames over 4 MiB aren't compared: %llu of %llu, copy %zu bytes",
         (unsigned long long)g.changed, (unsigned long long)g.classified, g.last_cap);
   check(g.changed == 0 && g.classified == 0 && g.last_cap == 0, what);

   /* a pitch smaller than a row is invalid: ignored */
   reset_counter(&g);
   draw(240, 160, 2, 1);
   video_game_frames_add(&g, frame_buf, false, 240, 160, 100, 2);
   video_game_frames_add(&g, frame_buf, false, 240, 160, 100, 2);
   check(g.classified == 0, "pitch smaller than a row: ignored");

   /* forget (a new game): the next frame isn't compared with the old game's */
   reset_counter(&g);
   draw(240, 160, 2, 1);
   video_game_frames_add(&g, frame_buf, false, 240, 160, PITCH_PX * 2, 2);
   video_game_frames_forget(&g);
   draw(240, 160, 2, 2);
   video_game_frames_add(&g, frame_buf, false, 240, 160, PITCH_PX * 2, 2);
   c0 = g.changed; n0 = g.classified;
   snprintf(what, sizeof(what), "after forget: %llu changed of %llu (want 0 of 0)", (unsigned long long)c0, (unsigned long long)n0);
   check(c0 == 0 && n0 == 0, what);
   reset_counter(&g);
}

/* ---- the per-frame block in video_driver_frame() ---- */
static void run_frames(unsigned n, unsigned w, unsigned h, unsigned k, unsigned *pic, unsigned *frame_no,
      enum retro_pixel_format fmt, bool hw)
{
   unsigned i;
   unsigned bpp = fmt == RETRO_PIXEL_FORMAT_XRGB8888 ? 4 : 2;
   for (i = 0; i < n; i++)
   {
      (*frame_no)++;
      fake_now += 16667;
      if (hw)
      {
         video_frame(RETRO_HW_FRAME_BUFFER_VALID, w, h, 0, fmt);
         continue;
      }
      if (k && *frame_no % k == 0)
         (*pic)++;
      draw(w, h, bpp, *pic);
      video_frame(frame_buf, w, h, (size_t)PITCH_PX * bpp, fmt);
   }
}

static void test_driver_block(void)
{
   char what[200];
   unsigned pic = 0, frame_no = 0;
   uint64_t changed, classified, c0, n0;

   printf("== video_driver.c: per-frame block and want/get\n");
   video_driver_get_game_frames(&c0, &n0);
   run_frames(30, 240, 160, 1, &pic, &frame_no, RETRO_PIXEL_FORMAT_RGB565, false);
   video_driver_get_game_frames(&changed, &classified);
   check(changed == c0 && classified == n0 && video_game_frames_st.last == NULL,
         "not asked: frames aren't compared and nothing is kept");

   video_driver_want_game_frames();
   video_driver_get_game_frames(&c0, &n0);
   run_frames(61, 240, 160, 2, &pic, &frame_no, RETRO_PIXEL_FORMAT_RGB565, false);
   video_driver_get_game_frames(&changed, &classified);
   snprintf(what, sizeof(what), "asked, a new picture every 2nd frame: %llu changed of %llu (want 30 of 60)",
         (unsigned long long)(changed - c0), (unsigned long long)(classified - n0));
   check(changed - c0 == 30 && classified - n0 == 60, what);

   /* XRGB8888: rows are 4 bytes per pixel (a change in the last pixel's last byte counts) */
   video_driver_want_game_frames();
   draw(240, 160, 4, 50);
   video_frame(frame_buf, 240, 160, PITCH_PX * 4, RETRO_PIXEL_FORMAT_XRGB8888);
   video_driver_get_game_frames(&c0, &n0);
   frame_buf[159 * PITCH_PX * 4 + 239 * 4 + 2] ^= 0x10;
   video_frame(frame_buf, 240, 160, PITCH_PX * 4, RETRO_PIXEL_FORMAT_XRGB8888);
   video_driver_get_game_frames(&changed, &classified);
   check(changed - c0 == 1 && classified - n0 == 1, "XRGB8888: compares 4 bytes per pixel");

   /* hardware frames (3DS) */
   video_driver_want_game_frames();
   video_driver_get_game_frames(&c0, &n0);
   run_frames(30, 400, 480, 1, &pic, &frame_no, RETRO_PIXEL_FORMAT_XRGB8888, true);
   video_driver_get_game_frames(&changed, &classified);
   check(changed == c0 && classified == n0, "hardware frames: not counted");

   /* stops 2 s after the last request and lets go of its copy; starts again when asked */
   video_driver_want_game_frames();
   run_frames(30, 240, 160, 1, &pic, &frame_no, RETRO_PIXEL_FORMAT_RGB565, false);
   check(video_game_frames_st.last != NULL, "while asked, a copy of the last frame is kept");
   run_frames(120, 240, 160, 1, &pic, &frame_no, RETRO_PIXEL_FORMAT_RGB565, false);   /* 2 more seconds */
   video_driver_get_game_frames(&c0, &n0);
   run_frames(30, 240, 160, 1, &pic, &frame_no, RETRO_PIXEL_FORMAT_RGB565, false);
   video_driver_get_game_frames(&changed, &classified);
   check(video_game_frames_st.last == NULL && video_game_frames_wanted_until == 0 && changed == c0 && classified == n0,
         "2 s after the last request: stopped, copy freed");
   video_driver_want_game_frames();
   run_frames(31, 240, 160, 1, &pic, &frame_no, RETRO_PIXEL_FORMAT_RGB565, false);
   video_driver_get_game_frames(&changed, &classified);
   snprintf(what, sizeof(what), "asked again: %llu changed of %llu (want 30 of 30: the first frame has nothing to compare to)",
         (unsigned long long)(changed - c0), (unsigned long long)(classified - n0));
   check(changed - c0 == 30 && classified - n0 == 30, what);
}

/* ---- gameFramesPerSecond (ui_cocoatouch.m) ---- */
/* One 0.5 s tick of the FPS counter: 30 frames, then the call. */
static double tick(unsigned k, unsigned *pic, unsigned *frame_no, bool hw, unsigned core_frames)
{
   if (core_exports_count)
   {
      fake_now += 500000;
      core_count += core_frames;
   }
   else
      run_frames(30, 240, 160, k, pic, frame_no, RETRO_PIXEL_FORMAT_RGB565, hw);
   return game_frames_per_second();
}

static void test_rate(void)
{
   char what[200];
   unsigned pic = 0, frame_no = 0, k, i;
   double fps;
   static int dummy_lib;

   printf("== gameFramesPerSecond (ui_cocoatouch.m)\n");
   fake_runloop.lib_handle = &dummy_lib;

   /* GB/GBA-like core: compared frames */
   core_exports_count = false;
   fps = game_frames_per_second();
   check(fps < 0, "first call: -1 (nothing to compare yet)");
   for (k = 1; k <= 3; k++)
   {
      double r1, r2;
      tick(k, &pic, &frame_no, false, 0);   /* settle on this pattern */
      r1 = tick(k, &pic, &frame_no, false, 0);
      r2 = tick(k, &pic, &frame_no, false, 0);
      snprintf(what, sizeof(what), "GBA game drawing every %u frames: %.2f, %.2f (want %.2f)", k, r1, r2, 60.0 / k);
      check(fabs(r1 - 60.0 / k) < 0.01 && fabs(r2 - 60.0 / k) < 0.01, what);
   }
   tick(0, &pic, &frame_no, false, 0);
   fps = tick(0, &pic, &frame_no, false, 0);
   snprintf(what, sizeof(what), "still screen: %.2f (want -1: no game number)", fps);
   check(fps < 0, what);

   /* 3DS-like: no count of its own, hardware frames */
   for (i = 0; i < 3; i++)
      fps = tick(1, &pic, &frame_no, true, 0);
   snprintf(what, sizeof(what), "hardware-rendered (3DS): %.2f (want -1)", fps);
   check(fps < 0, what);

   /* DS-like core with its own count */
   core_exports_count = true;
   core_count = 5000;
   fps = game_frames_per_second();
   check(fps < 0, "switched to the core's count: -1 on the first call");
   fps = tick(0, &pic, &frame_no, false, 15);
   snprintf(what, sizeof(what), "DS game at 30: %.2f (want 30)", fps);
   check(fabs(fps - 30.0) < 0.01, what);
   fps = tick(0, &pic, &frame_no, false, 30);
   snprintf(what, sizeof(what), "DS game at 60: %.2f (want 60)", fps);
   check(fabs(fps - 60.0) < 0.01, what);
   fps = tick(0, &pic, &frame_no, false, 0);
   snprintf(what, sizeof(what), "DS screen without 3D: %.2f (want -1)", fps);
   check(fps < 0, what);
   for (i = 0; i < 5; i++)  /* the core's frames aren't compared meanwhile: that stops after 2 s */
      tick(0, &pic, &frame_no, false, 15);
   run_frames(5, 240, 160, 1, &pic, &frame_no, RETRO_PIXEL_FORMAT_RGB565, false);
   check(video_game_frames_st.last == NULL && video_game_frames_wanted_until == 0,
         "with the core's own count, the video driver stops comparing frames");
   core_count = 3;          /* game reloaded: the count starts over */
   fps = tick(0, &pic, &frame_no, false, 0);
   snprintf(what, sizeof(what), "count started over (game reloaded): %.2f (want -1)", fps);
   check(fps < 0, what);
   fps = tick(0, &pic, &frame_no, false, 20);
   snprintf(what, sizeof(what), "then: %.2f (want 40)", fps);
   check(fabs(fps - 40.0) < 0.01, what);
   fps = tick(0, &pic, &frame_no, false, 60);
   snprintf(what, sizeof(what), "fast-forward 4x, game at 30: %.2f (want 120)", fps);
   check(fabs(fps - 120.0) < 0.01, what);

   /* back to compared frames: -1 once; the next interval may miss its first frame (comparing
    * starts again with nothing to compare to; the app doesn't show that reading either: it
    * skips the first interval after the counter appears), then the rate */
   core_exports_count = false;
   fps = tick(2, &pic, &frame_no, false, 0);
   check(fps < 0, "switched back to compared frames: -1 on the first call");
   tick(2, &pic, &frame_no, false, 0);
   fps = tick(2, &pic, &frame_no, false, 0);
   snprintf(what, sizeof(what), "then: %.2f (want 30)", fps);
   check(fabs(fps - 30.0) < 0.01, what);

   /* no core loaded */
   fake_runloop.lib_handle = NULL;
   core_exports_count = true;
   fps = game_frames_per_second();
   check(true, "no core loaded: no crash");
   (void)fps;
}

int main(void)
{
   test_counter();
   test_driver_block();
   test_rate();
   video_game_frames_free(&video_game_frames_st);
   if (failures)
   {
      printf("== %d FAILED\n", failures);
      return 1;
   }
   printf("== all game frame rate checks passed\n");
   return 0;
}
