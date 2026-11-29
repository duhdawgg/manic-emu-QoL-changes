/* Fast-forward audio test. Compiles the real fast-forward block of RetroArch's
 * audio_driver_flush() (extracted by run.sh into ff_block.inc) against small stand-ins,
 * then plays scenarios through a model of the audio path: a core delivering audio in
 * bursts, the speedup factor, RetroArch's dynamic rate control, and a 200 ms output
 * buffer drained in real time at 48 kHz. Fails on any dropped audio (overflow, which
 * crackles) or gap (underrun), and prints the pitch spread (speedup factor deviation). */
#include <math.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>

typedef int64_t retro_time_t;
#define MAX(a, b) ((a) > (b) ? (a) : (b))
#define MIN(a, b) ((a) < (b) ? (a) : (b))
#define AUDIO_MAX_RATIO 16
#define AUDIO_MIN_RATIO 0.0625

struct retro_fastforwarding_override { float ratio; bool fastforward; bool notification; bool inhibit_toggle; };
typedef struct { struct { struct retro_fastforwarding_override current; } fastmotion_override; } runloop_state_t;
typedef struct { struct { bool audio_fastforward_speedup; } bools; } settings_t;
typedef struct {
#ifdef TEST_ORIGINAL_CODE
   retro_time_t last_flush_time, avg_flush_delta; /* fields of the code this replaced */
#endif
   retro_time_t ff_window_start, ff_last_flush;
   double ff_speed;
   size_t ff_window_frames;
   unsigned ff_measurements;
   float input;
} audio_driver_state_t;
struct resampler_data { double ratio; size_t input_frames; };

static settings_t g_settings = {{true}};
static runloop_state_t g_runloop;
static float g_target;
static retro_time_t g_now;
static settings_t *config_get_ptr(void) { return &g_settings; }
static runloop_state_t *runloop_state_get_ptr(void) { return &g_runloop; }
static retro_time_t cpu_features_get_time_usec(void) { return g_now; }
static float runloop_get_fastforward_ratio(settings_t *s, struct retro_fastforwarding_override *o)
{ (void)s; (void)o; return g_target; }

/* The speedup factor the real code applies to one flush. */
static double ff_factor(audio_driver_state_t *audio_st, bool is_fastforward, size_t frames)
{
   struct resampler_data src_data;
   src_data.ratio        = 1.0;
   src_data.input_frames = frames;
#include "ff_block.inc"
   return src_data.ratio;
}

static uint32_t rng = 1;
static double jitter(void) /* uniform in [-1, 1) */
{
   rng = rng * 1664525u + 1013904223u;
   return (double)(rng >> 8) / (double)(1u << 23) - 1.0;
}

typedef double (*speed_fn)(double t);
static double speed_3(double t) { (void)t; return 3; }
static double speed_1_8(double t) { (void)t; return 1.8; }
static double speed_5(double t) { (void)t; return 5; }
static double speed_dip(double t) { return (t >= 4 && t < 6) ? 2 : 3; }
static double speed_wander(double t) { return 2.8 + 0.2 * sin(t * 3); }

struct scenario {
   const char *name;
   double in_rate, frames_per_frame;
   int bursts;
   float target;
   speed_fn actual;
   double ff_on[2], ff_on2[2];
   double pause[2];
};

static int run(const struct scenario *sc)
{
   const double out_rate = 48000, buf = out_rate * 0.2, rc_delta = 0.005;
   audio_driver_state_t st = {0};
   double level = buf / 2, t = 0, dropped = 0, missing = 0;
   double sum = 0, sum2 = 0; long n = 0;
   st.input = (float)sc->in_rate;
   g_target = sc->target;
   rng = 1;
   while (t < 20)
   {
      bool ff = (t >= sc->ff_on[0] && t < sc->ff_on[1]) || (t >= sc->ff_on2[0] && t < sc->ff_on2[1]);
      double speed, dt, per;
      int i;
      if (t >= sc->pause[0] && t < sc->pause[1]) { t += 1.0 / 60; continue; } /* audio stopped */
      speed = ff ? sc->actual(t) : 1.0;
      dt    = 1.0 / (60 * speed) * (1 + 0.15 * jitter());
      level -= out_rate * dt;
      if (level < 0) { missing += -level; level = 0; } /* a gap */
      t += dt;
      per = sc->frames_per_frame / sc->bursts;
      for (i = 0; i < sc->bursts; i++)
      {
         double f, avail, adjust, out;
         g_now  = (retro_time_t)((t + i * 0.0002) * 1e6);
         f      = ff_factor(&st, ff, (size_t)per);
         avail  = buf - level;
         adjust = 1 + rc_delta * ((avail - buf / 2) / (buf / 2));
         out    = per * (out_rate / sc->in_rate) * adjust * f;
         if (ff && t > sc->ff_on[0] + 1 && sc->actual != speed_dip && sc->actual != speed_wander)
         { sum += f; sum2 += f * f; n++; }
         if (level + out > buf) { dropped += level + out - buf; level = buf; }
         else level += out;
      }
   }
   {
      double mean   = n ? sum / n : 1, sd = n ? sqrt(MAX(0, sum2 / n - mean * mean)) : 0;
      int ok        = dropped == 0 && missing == 0;
      printf("%-4s %-52s dropped %6.1f ms  gaps %5.1f ms  pitch spread %5.2f%%\n",
            ok ? "ok" : "FAIL", sc->name, dropped / 48, missing / 48, n ? sd / mean * 100 : 0);
      return ok ? 0 : 1;
   }
}

int main(void)
{
   const struct scenario scenarios[] = {
      { "DS-like, 3x, fast-forward twice (state reset)", 32768, 547, 1, 3, speed_3,      {2, 7}, {12, 17}, {-1, -1} },
      { "3DS-like, 4 bursts per frame, 3x",              32728, 546, 4, 3, speed_3,      {2, 7}, {12, 17}, {-1, -1} },
      { "3DS-like, 3x asked, device reaches 1.8x",       32728, 546, 4, 3, speed_1_8,    {2, 7}, {12, 17}, {-1, -1} },
      { "GBA-like, 5x, paused for 1 s meanwhile",        32768, 548, 1, 5, speed_5,      {2, 9}, {-1, -1}, {4, 5} },
      { "3DS-like, 3x with a 2 s stretch at 2x",         32728, 546, 4, 3, speed_dip,    {2, 9}, {-1, -1}, {-1, -1} },
      { "DS-like, speed wandering between 2.6x and 3x",  32768, 547, 1, 3, speed_wander, {2, 12}, {-1, -1}, {-1, -1} },
   };
   int fails = 0;
   size_t i;
   for (i = 0; i < sizeof(scenarios) / sizeof(scenarios[0]); i++)
      fails += run(&scenarios[i]);
   printf(fails ? "FAIL\n" : "OK: no dropped audio and no gaps in any scenario\n");
   return fails ? 1 : 0;
}
