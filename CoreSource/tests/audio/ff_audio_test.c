/* Fast-forward audio test. Compiles the real fast-forward block of RetroArch's
 * audio_driver_flush() (extracted by run.sh into ff_block.inc), with the real
 * time-stretcher it calls (audio_ff_stretch.h), against small stand-ins. Then plays
 * scenarios through a model of the audio path: a core delivering a tone in bursts,
 * the fast-forward block, RetroArch's dynamic rate control, and a 200 ms output
 * buffer drained in real time at 48 kHz. Fails on any dropped audio (overflow,
 * which crackles), any gap (underrun), a fast-forwarded tone whose pitch moved, or
 * a fast-forward that hands the buffer back far from half full (normal speed then
 * has little to spare, and refills it only slowly: the sound cut out after
 * fast-forward, owner, Dec 16). */
#include <math.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "audio/audio_ff_stretch.h"

typedef int64_t retro_time_t;
#define MAX(a, b) ((a) > (b) ? (a) : (b))
#define MIN(a, b) ((a) < (b) ? (a) : (b))
#define AUDIO_MAX_RATIO 16
#define TONE 440.0

#define AUDIO_FLAG_CONTROL 1
struct retro_fastforwarding_override { float ratio; bool fastforward; bool notification; bool inhibit_toggle; };
typedef struct { size_t (*write_avail)(void *data); } audio_driver_t;
typedef struct { struct { struct retro_fastforwarding_override current; } fastmotion_override; } runloop_state_t;
typedef struct { struct { bool audio_fastforward_speedup; } bools; } settings_t;
typedef struct {
   retro_time_t ff_window_start, ff_last_flush;
   double ff_speed;
   size_t ff_window_frames;
   unsigned ff_measurements;
   struct audio_ff_stretch *ff_stretch;
   float input;
   uint8_t flags;
   size_t buffer_size;
   const audio_driver_t *current_audio;
   void *context_audio_data;
} audio_driver_state_t;
struct resampler_data { const float *data_in; size_t input_frames; double ratio; };

static settings_t g_settings = {{true}};
static runloop_state_t g_runloop;
static float g_target;
static retro_time_t g_now;
static settings_t *config_get_ptr(void) { return &g_settings; }
static runloop_state_t *runloop_state_get_ptr(void) { return &g_runloop; }
static retro_time_t cpu_features_get_time_usec(void) { return g_now; }
static float runloop_get_fastforward_ratio(settings_t *s, struct retro_fastforwarding_override *o)
{ (void)s; (void)o; return g_target; }

/* The output buffer, in 48 kHz frames: what the driver reports to RetroArch. */
static double g_level, g_buf;
static size_t model_write_avail(void *data) { (void)data; return (size_t)(g_buf - g_level); }
static const audio_driver_t model_driver = { model_write_avail };

/* What the real code hands on to the resampler for one flush: the audio
 * (returned, *frames_out frames) and the resampling ratio. */
static const float *ff_flush(audio_driver_state_t *audio_st, bool is_fastforward,
      const float *in, size_t frames, size_t *frames_out, double *ratio)
{
   struct resampler_data src_data;
   src_data.ratio        = 1.0;
   src_data.data_in      = in;
   src_data.input_frames = frames;
#include "ff_block.inc"
   *frames_out = src_data.input_frames;
   *ratio      = src_data.ratio;
   return src_data.data_in;
}

static uint32_t rng = 1;
static double jitter(void) /* uniform in [-1, 1) */
{
   rng = rng * 1664525u + 1013904223u;
   return (double)(rng >> 8) / (double)(1u << 23) - 1.0;
}

typedef double (*speed_fn)(double t);
static double speed_2(double t) { (void)t; return 2; }
static double speed_3(double t) { (void)t; return 3; }
static double speed_1_8(double t) { (void)t; return 1.8; }
static double speed_4(double t) { (void)t; return 4; }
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
   double tap_every, tap_for; /* taps: fast-forward for tap_for s every tap_every s */
};

/* Rising zero crossings of the left channel, for the pitch: counted within each
 * fast-forward (separate ones aren't continuous), summed over all of them. */
struct pitch { double first, last; float prev; long count; double pos, cycles, span; };
static void pitch_close(struct pitch *p)
{
   if (p->count > 1) { p->cycles += (double)(p->count - 1); p->span += p->last - p->first; }
   p->count = 0; p->pos = 0; p->prev = 0;
}
static void pitch_feed(struct pitch *p, const float *b, size_t frames)
{
   size_t i;
   for (i = 0; i < frames; i++, p->pos += 1)
   {
      float c = b[2 * i];
      if (p->pos > 0 && p->prev < 0 && c >= 0)
      {
         double t = p->pos - 1 + p->prev / (p->prev - c);
         if (p->count == 0) p->first = t;
         p->last = t;
         p->count++;
      }
      p->prev = c;
   }
}

static int run(const struct scenario *sc)
{
   const double out_rate = 48000, buf = out_rate * 0.2, rc_delta = 0.005;
   audio_driver_state_t st;
   struct pitch pitch;
   double t = 0, dropped = 0, missing = 0, phase = 0, lowest = buf, highest = 0;
   double end_low = buf, end_high = 0; /* the buffer when a fast-forward ends */
   bool was_ff = false;
   float *tone = malloc(4096 * 2 * sizeof(float));
   memset(&st, 0, sizeof(st));
   memset(&pitch, 0, sizeof(pitch));
   st.input = (float)sc->in_rate;
   st.flags = AUDIO_FLAG_CONTROL;
   st.buffer_size = (size_t)buf;
   st.current_audio = &model_driver;
   g_buf = buf;
   g_level = buf / 2;
   g_target = sc->target;
   rng = 1;
   while (t < 20)
   {
      bool ff = (t >= sc->ff_on[0] && t < sc->ff_on[1]) || (t >= sc->ff_on2[0] && t < sc->ff_on2[1])
             || (sc->tap_every > 0 && t > 1 && fmod(t, sc->tap_every) < sc->tap_for);
      double speed, dt;
      size_t per;
      int i;
      if (t >= sc->pause[0] && t < sc->pause[1]) { t += 1.0 / 60; continue; } /* audio stopped */
      speed = ff ? sc->actual(t) : 1.0;
      dt    = 1.0 / (60 * speed) * (1 + 0.15 * jitter());
      g_level -= out_rate * dt;
      if (g_level < 0) { missing += -g_level; g_level = 0; } /* a gap */
      if (g_level < lowest) lowest = g_level;
      t += dt;
      if (ff && !was_ff) pitch_close(&pitch);
      if (!ff && was_ff && sc->tap_every == 0)
      {
         end_low  = MIN(end_low, g_level);
         end_high = MAX(end_high, g_level);
      }
      was_ff = ff;
      per = (size_t)(sc->frames_per_frame / sc->bursts);
      for (i = 0; i < sc->bursts; i++)
      {
         double avail, adjust, out, ratio;
         size_t n, k;
         const float *o;
         for (k = 0; k < per; k++, phase += TONE / sc->in_rate)
            tone[2 * k] = tone[2 * k + 1] = (float)(0.5 * sin(6.28318530717958647692 * phase));
         g_now  = (retro_time_t)((t + i * 0.0002) * 1e6);
         o      = ff_flush(&st, ff, tone, per, &n, &ratio);
         if (ff)
            pitch_feed(&pitch, o, n);
         avail  = buf - g_level;
         adjust = 1 + rc_delta * ((avail - buf / 2) / (buf / 2));
         out    = (double)n * ratio * (out_rate / sc->in_rate) * adjust;
         if (g_level + out > buf) { dropped += g_level + out - buf; g_level = buf; }
         else g_level += out;
         if (g_level > highest) highest = g_level;
      }
   }
   pitch_close(&pitch);
   {
      double hz = pitch.span > 0 ? pitch.cycles * sc->in_rate / pitch.span : 0;
      /* Fast-forward hands the buffer back about half full (100 ms), as it was, so
       * normal speed doesn't start with little to spare (not checked for taps,
       * too short to steer). */
      bool ends_ok = sc->tap_every > 0 || (end_low >= buf * 0.3 && end_high <= buf * 0.7);
      int ok    = dropped == 0 && missing == 0 && fabs(hz / TONE - 1) < 0.01 && ends_ok;
      char ends[40] = "";
      if (sc->tap_every == 0)
         snprintf(ends, sizeof(ends), "  at the end %3.0f-%3.0f ms", end_low / 48, end_high / 48);
      printf("%-4s %-50s dropped %3.0f ms  gaps %3.0f ms  buffer %3.0f-%3.0f ms%s  tone %5.1f Hz\n",
            ok ? "ok" : "FAIL", sc->name, dropped / 48, missing / 48, lowest / 48, highest / 48, ends, hz);
      audio_ff_stretch_free(st.ff_stretch);
      free(tone);
      return ok ? 0 : 1;
   }
}

int main(void)
{
   const struct scenario scenarios[] = {
      { "DS-like, 3x, fast-forward twice (state reset)", 32768, 547, 1, 3, speed_3,      {2, 7}, {12, 17}, {-1, -1}, 0, 0 },
      { "3DS-like, 4 bursts per frame, 3x",              32728, 546, 4, 3, speed_3,      {2, 7}, {12, 17}, {-1, -1}, 0, 0 },
      { "3DS-like, 3x asked, device reaches 1.8x",       32728, 546, 4, 3, speed_1_8,    {2, 7}, {12, 17}, {-1, -1}, 0, 0 },
      { "GBA-like, 5x, paused for 1 s meanwhile",        32768, 548, 1, 5, speed_5,      {2, 9}, {-1, -1}, {4, 5}, 0, 0 },
      { "3DS-like, 3x with a 2 s stretch at 2x",         32728, 546, 4, 3, speed_dip,    {2, 9}, {-1, -1}, {-1, -1}, 0, 0 },
      { "DS-like, speed wandering between 2.6x and 3x",  32768, 547, 1, 3, speed_wander, {2, 12}, {-1, -1}, {-1, -1}, 0, 0 },
      { "GBA-like, 2x (Manic's lowest)",                 32768, 548, 1, 2, speed_2,      {2, 12}, {-1, -1}, {-1, -1}, 0, 0 },
      { "DS-like, 3x in taps: 40 ms every 0.5 s",        32768, 547, 1, 3, speed_3,      {-1, -1}, {-1, -1}, {-1, -1}, 0.5, 0.04 },
      { "GBA-like, 4x in taps: 0.3 s every 0.7 s",       32768, 548, 1, 4, speed_4,      {-1, -1}, {-1, -1}, {-1, -1}, 0.7, 0.3 },
   };
   int fails = 0;
   size_t i;
   for (i = 0; i < sizeof(scenarios) / sizeof(scenarios[0]); i++)
      fails += run(&scenarios[i]);
   printf(fails ? "FAIL\n" : "OK: no dropped audio, no gaps, fast-forward keeps the tone's pitch and leaves the buffer about half full\n");
   return fails ? 1 : 0;
}
