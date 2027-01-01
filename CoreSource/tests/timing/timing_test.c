/* Game log timing line test. Compiles the real code, extracted by run.sh:
 *  - timing.inc: runloop.c's manic_timing_* and manic_game_log_timing (the 5 s line on where
 *    the frames' time goes and how the sound does);
 *  - ringbuffer.inc: the ring buffer of the Mac's sound driver (audio/drivers/coreaudio3.m),
 *    whose playback side reports underruns to it;
 * against small stand-ins, and checks the line's text, its timing, the start-over, and the
 * ring buffer: data in order, silence (not old sound) after an underrun, and with a writer and
 * a reader thread at once (run under ThreadSanitizer too): every sample in order or silence.
 * usage: timing_test [threads-only] */
#include <pthread.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef int64_t retro_time_t;
#ifndef MIN
#define MIN(a, b) ((a) < (b) ? (a) : (b))
#endif

static int fails;
#define CHECK(cond, ...) do { if (!(cond)) { fails++; printf("FAIL: " __VA_ARGS__); printf("\n"); } } while (0)

/* ---- stand-ins for runloop.c's surroundings ---- */
static retro_time_t g_now;
static retro_time_t cpu_features_get_time_usec(void) { return g_now; }

typedef struct { const char *ident; } audio_driver_t;
typedef struct { const audio_driver_t *current_audio; } audio_driver_state_t;
static const audio_driver_t g_ca3 = { "coreaudio3" };
static audio_driver_state_t g_audio = { &g_ca3 };
static audio_driver_state_t *audio_state_get_ptr(void) { return &g_audio; }

typedef struct { struct { unsigned audio_output_sample_rate; } uints; } settings_t;
static settings_t g_settings = { { 48000 } };
static settings_t *g_settings_ptr = &g_settings;
static settings_t *config_get_ptr(void) { return g_settings_ptr; }

static char g_line[1024];
static int g_lines;
static void manic_game_log(const char *tag, const char *fmt, ...)
{
   va_list ap;
   int n = snprintf(g_line, sizeof(g_line), "%s: ", tag);
   va_start(ap, fmt);
   vsnprintf(g_line + n, sizeof(g_line) - (size_t)n, fmt, ap);
   va_end(ap);
   g_lines++;
}

/* the declarations runloop.h and audio_driver.h give the real code */
void manic_timing_core(int64_t us);
void manic_timing_video(int64_t us);
void manic_timing_audio(int64_t us, size_t free_bytes, size_t size_bytes);
void manic_timing_audio_underrun(unsigned missing_frames);
void manic_timing_reset(void);
bool manic_game_log_timing_due(void);
void manic_game_log_timing(int thermal_state, bool low_power);

#include "timing.inc"

/* ---- stand-ins for coreaudio3.m's surroundings ---- */
static void memset_pattern4(void *b, const void *pattern4, size_t len)
{
   unsigned char *p = (unsigned char *)b;
   size_t i;
   for (i = 0; i < len; i++)
      p[i] = ((const unsigned char *)pattern4)[i % 4];
}

#include "ringbuffer.inc"

static unsigned underruns_now(void) { return __atomic_load_n(&manic_timing_underruns, __ATOMIC_RELAXED); }
static unsigned missing_now(void)   { return __atomic_load_n(&manic_timing_missing, __ATOMIC_RELAXED); }

static void expect_line(const char *want, const char *what)
{
   CHECK(strcmp(g_line, want) == 0, "%s:\n  got  \"%s\"\n  want \"%s\"", what, g_line, want);
}

static void test_line(void)
{
   int i;
   g_now = 1000000;
   manic_timing_reset();
   CHECK(!manic_game_log_timing_due(), "a line is due right after the start");
   g_now += 4999999;
   CHECK(!manic_game_log_timing_due(), "a line is due before 5 s");
   g_now += 1;
   CHECK(manic_game_log_timing_due(), "no line due after 5 s");

   /* nothing ran (and no underruns): no line, and the next is 5 s away */
   g_lines = 0;
   manic_game_log_timing(0, false);
   CHECK(g_lines == 0, "a line while nothing ran");
   CHECK(!manic_game_log_timing_due(), "due again right after a line was considered");

   /* a 5 s window: 300 core runs (200 x 10 ms, 100 x 16 ms), 300 video frames (2 and 4 ms),
    * 300 sound writes (one waited 3 ms), the buffer 20-90% full, 3 underruns (40 ms) */
   for (i = 0; i < 300; i++)
   {
      manic_timing_core(i < 200 ? 10000 : 16000);
      manic_timing_video(i % 2 ? 2000 : 4000);
      manic_timing_audio(i == 7 ? 3000 : 0, (size_t)(i == 3 ? 80 : i == 4 ? 10 : 50), 100);
   }
   manic_timing_audio(0, 200, 100); /* (more free than its size: not a reading) */
   manic_timing_audio_underrun(480);
   manic_timing_audio_underrun(960);
   manic_timing_audio_underrun(480);
   g_now += 5000000;
   manic_game_log_timing(2, true);
   CHECK(g_lines == 1, "no line after a window with frames");
   expect_line("Frontend: timing (5 s): core run 300 times, 12.0 ms on average, longest 16.0 ms; "
         "video frame 3.0 ms on average, longest 4.0 ms; sound write waited 0.0 ms on average, "
         "longest 3.0 ms, sound buffer 20-90% full; 3 underruns (40 ms of silence); "
         "sound driver coreaudio3; phone heat serious, Low Power Mode", "the line");
   CHECK(underruns_now() == 0 && missing_now() == 0, "the underruns weren't taken");

   /* the counts start over: nothing since, no line */
   g_lines = 0;
   g_now += 5000000;
   manic_game_log_timing(0, false);
   CHECK(g_lines == 0, "a line from counts that should have started over");

   /* underruns only (the game didn't run its core), unknown thermal state, no sound
    * driver, no rate known, no buffer readings */
   manic_timing_audio_underrun(100);
   g_audio.current_audio = NULL;
   g_settings_ptr = NULL;
   g_now += 5000000;
   manic_game_log_timing(7, false);
   CHECK(g_lines == 1, "no line with only underruns");
   expect_line("Frontend: timing (5 s): core run 0 times, 0.0 ms on average, longest 0.0 ms; "
         "video frame 0.0 ms on average, longest 0.0 ms; sound write waited 0.0 ms on average, "
         "longest 0.0 ms; 1 underruns (0 ms of silence); sound driver none; phone heat normal",
         "the line with only underruns");
   manic_game_log_timing(-1, false); /* (another, at once: nothing in it) */
   CHECK(g_lines == 1, "a line with nothing in it");
   g_audio.current_audio = &g_ca3;
   g_settings_ptr = &g_settings;

   /* the start-over (a resume) drops what was counted, the underruns of the pause too */
   manic_timing_core(5000);
   manic_timing_audio_underrun(4800);
   g_now += 3000000;
   manic_timing_reset();
   CHECK(!manic_game_log_timing_due(), "due right after the start-over");
   g_now += 5000000;
   g_lines = 0;
   manic_game_log_timing(0, false);
   CHECK(g_lines == 0, "a line from before the start-over");

   /* each thermal state's name */
   {
      static const char *const names[] = { "normal", "fair", "serious", "critical" };
      for (i = 0; i < 4; i++)
      {
         manic_timing_core(1000);
         g_now += 5000000;
         manic_game_log_timing(i, false);
         CHECK(strstr(g_line, names[i]) && !strstr(g_line, "Low Power"), "thermal state %d", i);
      }
   }
   if (!fails)
      printf("ok: the line (text, every 5 s, starting over, odd values)\n");
}

static void test_ring(void)
{
   ringbuffer_t rb;
   float in[400], d0[300], d1[300];
   size_t i;
   int f0 = fails;

   rb_init(&rb, 2 * 256); /* 256 stereo frames */
   for (i = 0; i < 400; i++)
      in[i] = (float)(i + 1);

   /* 100 frames in, 160 asked for: the 100, then 60 of silence (not what the buffers held) */
   manic_timing_reset();
   rb_write_data(&rb, in, 200);
   for (i = 0; i < 300; i++) d0[i] = d1[i] = -7.0f;
   rb_read_data(&rb, d0, d1, 160);
   for (i = 0; i < 100; i++)
      CHECK(d0[i] == (float)(2 * i + 1) && d1[i] == (float)(2 * i + 2), "frame %zu", i);
   for (i = 100; i < 160; i++)
      CHECK(d0[i] == 0.0f && d1[i] == 0.0f, "frame %zu after the underrun isn't silence (%g, %g)", i, d0[i], d1[i]);
   CHECK(d0[160] == -7.0f, "wrote past what was asked");
   CHECK(underruns_now() == 1 && missing_now() == 60, "underrun counted %u, %u missing", underruns_now(), missing_now());
   CHECK(rb_len(&rb) == 0, "buffer not empty after the underrun");

   /* exact amounts and wrapping around the end: no underrun */
   manic_timing_reset();
   {
      size_t k, next = 1;
      for (k = 0; k < 50; k++)
      {
         size_t frames = 37 + (k * 13) % 90, j;
         float buf[2 * 130];
         for (j = 0; j < 2 * frames; j++) buf[j] = (float)(next + j);
         rb_write_data(&rb, buf, 2 * frames);
         rb_read_data(&rb, d0, d1, frames);
         for (j = 0; j < frames; j++)
            CHECK(d0[j] == (float)(next + 2 * j) && d1[j] == (float)(next + 2 * j + 1), "wrap %zu frame %zu", k, j);
         next += 2 * frames;
      }
      CHECK(underruns_now() == 0, "underruns without one");
   }
   /* full: a write takes what fits */
   {
      float big[2 * 300];
      memset(big, 0, sizeof(big));
      rb_write_data(&rb, big, 600);
      CHECK(rb_len(&rb) == 512 && rb_avail(&rb) == 0, "a write past full: len %zu", rb_len(&rb));
   }
   rb_free(&rb);
   if (fails == f0)
      printf("ok: ring buffer (order, silence after an underrun, wrapping, full)\n");
}

/* A writer and a reader thread at once, as the game and the playback: every sample comes out
 * in order or as silence, never old sound, and the underruns are counted. */
static ringbuffer_t g_rb;
static atomic_bool g_stop;
static void *writer(void *arg)
{
   float buf[2 * 200];
   uint32_t rng = 12345, next = 1;
   (void)arg;
   while (!atomic_load(&g_stop))
   {
      size_t frames = 1 + (rng = rng * 1664525u + 1013904223u) % 200, j, n;
      size_t room = rb_avail(&g_rb);
      if (frames * 2 > room)
         frames = room / 2;
      for (j = 0; j < 2 * frames; j++) buf[j] = (float)(next + j);
      n = 2 * frames;
      rb_write_data(&g_rb, buf, n);
      next += (uint32_t)n;
      if (next > 8000000) /* (floats stay exact) */
         next = 1;
   }
   return NULL;
}

static int test_threads(void)
{
   pthread_t t;
   float d0[256], d1[256];
   uint32_t rng = 777;
   float last = 0;
   long reads = 0, silent = 0;
   unsigned expect_underruns = 0;
   int f0 = fails;

   manic_timing_reset();
   rb_init(&g_rb, 2 * 1024);
   atomic_store(&g_stop, false);
   pthread_create(&t, NULL, writer, NULL);
   while (reads < 200000 && fails == f0)
   {
      size_t frames = 1 + (rng = rng * 1664525u + 1013904223u) % 256, j;
      bool gap = false;
      for (j = 0; j < frames; j++) d0[j] = d1[j] = -7.0f;
      rb_read_data(&g_rb, d0, d1, frames);
      for (j = 0; j < frames; j++)
      {
         if (d0[j] == 0.0f && d1[j] == 0.0f)
         {
            gap = true;
            silent++;
            continue;
         }
         CHECK(!gap, "sound after silence in one read (frame %zu)", j);
         CHECK(d0[j] > 0.0f && d1[j] == d0[j] + 1.0f, "frame %zu: %g %g", j, d0[j], d1[j]);
         CHECK(d0[j] == last + 1.0f || last == 0.0f || d0[j] == 1.0f, "out of order: %g after %g", d0[j], last);
         last = d1[j];
      }
      if (gap)
         expect_underruns++;
      reads++;
   }
   atomic_store(&g_stop, true);
   pthread_join(t, NULL);
   CHECK(underruns_now() == expect_underruns, "underruns counted %u, reads with silence %u", underruns_now(), expect_underruns);
   rb_free(&g_rb);
   if (fails == f0)
      printf("ok: a writer and a reader thread (%ld reads, %u with an underrun, %ld silent frames)\n",
            reads, expect_underruns, silent);
   return 0;
}

int main(int argc, char **argv)
{
   bool threads_only = argc > 1 && !strcmp(argv[1], "threads-only");
   if (!threads_only)
   {
      test_line();
      test_ring();
   }
   test_threads();
   printf(fails ? "FAIL (%d)\n" : "timing_test: all checks passed\n", fails);
   return fails ? 1 : 0;
}
