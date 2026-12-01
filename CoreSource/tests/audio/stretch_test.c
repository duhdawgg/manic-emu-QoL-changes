/* Fast-forward time-stretch test: Dependencies/Libretro/audio/audio_ff_stretch.h.
 *
 * Checks, at the sample rates of the shipped cores and at 1x to 5x:
 *  - pitch: a 440 Hz tone (and a 587 Hz one on the other channel) stays at its
 *    frequency (resampling, the old way, multiplied it by the speed);
 *  - a melody keeps its notes;
 *  - length: the output is the input divided by the speed;
 *  - no clicks: the output is as smooth as the input, level unchanged;
 *  - stereo: identical channels stay identical;
 *  - the output doesn't depend on how the input is split into flushes, and each
 *    flush gets its input divided by the speed (what resampling gave);
 *  - switching in and out of fast-forward is seamless (as audio_driver.c does it),
 *    and a fast-forward of any length leaves exactly its input / speed;
 *  - silence stays silence;
 *  - random use (speeds, flush sizes, rates, toggling) is memory-safe (run.sh also
 *    builds this with AddressSanitizer and UBSan) and never produces NaN;
 *  - speed: CPU time per second of fast-forwarded audio. */
#include <math.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "audio/audio_ff_stretch.h"

#define TWO_PI 6.28318530717958647692

static int failures;
#define CHECK(cond, ...) do { if (!(cond)) { failures++; printf("FAIL: " __VA_ARGS__); printf("\n"); } } while (0)

static uint32_t rng = 12345;
static uint32_t rnd(void) { rng = rng * 1664525u + 1013904223u; return rng >> 8; }
static double rndf(void) { return (double)rnd() / (double)(1u << 24); } /* [0, 1) */

/* Stereo test signal, interleaved. */
static float *tone(size_t frames, double rate, double fl, double fr, double al, double ar)
{
   float *b = malloc(frames * 2 * sizeof(float));
   size_t i;
   for (i = 0; i < frames; i++)
   {
      b[2 * i]     = (float)(al * sin(TWO_PI * fl * i / rate));
      b[2 * i + 1] = (float)(ar * sin(TWO_PI * fr * i / rate));
   }
   return b;
}

/* Runs `frames` frames through the stretcher at `tempo`, in flushes of random
 * size (max_chunk at most; 0 = fixed `fixed_chunk`). Returns the output. */
static float *stretch(struct audio_ff_stretch *s, unsigned rate, double tempo,
      const float *in, size_t frames, size_t max_chunk, size_t fixed_chunk, size_t *out_frames)
{
   size_t cap = frames + 100000, n = 0, pos = 0;
   float *out = malloc(cap * 2 * sizeof(float));
   while (pos < frames)
   {
      size_t c = fixed_chunk ? fixed_chunk : 1 + rnd() % max_chunk;
      if (c > frames - pos)
         c = frames - pos;
      if (!audio_ff_stretch_process(s, rate, tempo, in + 2 * pos, c))
      { printf("FAIL: out of memory\n"); exit(1); }
      if (n + s->out_frames > cap) { printf("FAIL: output too long\n"); exit(1); }
      memcpy(out + 2 * n, s->out, s->out_frames * 2 * sizeof(float));
      n   += s->out_frames;
      pos += c;
   }
   *out_frames = n;
   return out;
}

/* Frequency of one channel from its rising zero crossings (interpolated). */
static double frequency(const float *b, size_t from, size_t to, int ch, double rate)
{
   double first = -1, last = -1;
   long count = 0;
   size_t i;
   for (i = from + 1; i < to; i++)
   {
      float a = b[2 * (i - 1) + ch], c = b[2 * i + ch];
      if (a < 0 && c >= 0)
      {
         double t = (i - 1) + a / (a - c);
         if (first < 0) first = t;
         last = t;
         count++;
      }
   }
   return count > 1 ? (count - 1) * rate / (last - first) : 0;
}

static double max_step(const float *b, size_t from, size_t to, int ch)
{
   double m = 0;
   size_t i;
   for (i = from + 1; i < to; i++)
   {
      double d = fabs((double)b[2 * i + ch] - b[2 * (i - 1) + ch]);
      if (d > m) m = d;
   }
   return m;
}

static double rms(const float *b, size_t from, size_t to, int ch)
{
   double s = 0;
   size_t i;
   for (i = from; i < to; i++) s += (double)b[2 * i + ch] * b[2 * i + ch];
   return to > from ? sqrt(s / (to - from)) : 0;
}

/* Energy of one channel at frequency f (Goertzel), normalized per frame. */
static double energy_at(const float *b, size_t frames, int ch, double f, double rate)
{
   double w = TWO_PI * f / rate, cw = 2 * cos(w), s1 = 0, s2 = 0;
   size_t i;
   for (i = 0; i < frames; i++)
   {
      double s0 = b[2 * i + ch] + cw * s1 - s2;
      s2 = s1; s1 = s0;
   }
   return (s1 * s1 + s2 * s2 - cw * s1 * s2) / ((double)frames * frames);
}

static void test_tones(void)
{
   static const unsigned rates[]   = { 32768, 32728, 44100, 48000 };
   static const double   tempos[]  = { 1.0, 1.25, 1.5, 2.0, 2.5, 3.0, 4.0, 5.0 };
   size_t r, t;
   double worst_pitch = 0, worst_step = 0, worst_level = 0, worst_len = 0;

   for (r = 0; r < sizeof(rates) / sizeof(rates[0]); r++)
   {
      unsigned rate  = rates[r];
      size_t frames  = rate * 8;
      /* Different tones on each channel (a harder join), then the same tone. */
      float *in2     = tone(frames, rate, 440.0, 587.33, 0.5, 0.4);
      float *in1     = tone(frames, rate, 440.0, 440.0, 0.5, 0.5);
      double in_step = max_step(in1, 0, frames, 0);

      for (t = 0; t < sizeof(tempos) / sizeof(tempos[0]); t++)
      {
         double tempo = tempos[t];
         struct audio_ff_stretch *s = audio_ff_stretch_new();
         size_t n, from, i;
         float *out   = stretch(s, rate, tempo, in2, frames, 1100, 0, &n);
         double fl, fr, expect = frames / tempo, len_err;
         from         = rate / 4; /* (past the first slices) */

         fl = frequency(out, from, n, 0, rate);
         fr = frequency(out, from, n, 1, rate);
         CHECK(fabs(fl / 440.0 - 1) < 0.01 && fabs(fr / 587.33 - 1) < 0.01,
               "%u Hz %.2fx: tones at %.1f / %.1f Hz (want 440 / 587.3)", rate, tempo, fl, fr);
         if (fabs(fl / 440.0 - 1) * 100 > worst_pitch) worst_pitch = fabs(fl / 440.0 - 1) * 100;
         if (fabs(fr / 587.33 - 1) * 100 > worst_pitch) worst_pitch = fabs(fr / 587.33 - 1) * 100;

         /* Length: frames/tempo, give or take one slice: input still queued at
          * the end (< 92 ms at 1x), or a last slice reaching past it (< 66 ms). */
         len_err = (expect - n) / rate;
         CHECK(len_err > -0.07 && len_err < 0.1, "%u Hz %.2fx: %zu frames out, want ~%.0f", rate, tempo, n, expect);
         if (fabs(len_err) > worst_len) worst_len = fabs(len_err);
         free(out);
         audio_ff_stretch_free(s);

         /* Same tone on both channels: joins should be invisible. */
         s   = audio_ff_stretch_new();
         out = stretch(s, rate, tempo, in1, frames, 1100, 0, &n);
         {
            double step  = max_step(out, 0, n, 0) / in_step;
            double level = rms(out, from, n, 0) / rms(in1, 0, frames, 0);
            CHECK(step < 1.05, "%u Hz %.2fx: a join jumps %.2fx the tone's steepest step", rate, tempo, step);
            CHECK(fabs(level - 1) < 0.02, "%u Hz %.2fx: level changed to %.3f", rate, tempo, level);
            if (step > worst_step) worst_step = step;
            if (fabs(level - 1) * 100 > worst_level) worst_level = fabs(level - 1) * 100;
         }
         for (i = 0; i < n; i++)
            if (out[2 * i] != out[2 * i + 1]) break;
         CHECK(i == n, "%u Hz %.2fx: identical channels came out different", rate, tempo);
         free(out);
         audio_ff_stretch_free(s);
      }
      free(in1);
      free(in2);
   }
   printf("ok   tones at 32768/32728/44100/48000 Hz, 1x-5x: pitch within %.2f%%, steepest join %.3fx the tone's own, level within %.2f%%, length within %.0f ms\n",
         worst_pitch, worst_step, worst_level, worst_len * 1000);
}

/* Energy at the notes over energy at 3x the notes (square waves have some there
 * too: their 3rd harmonic). */
static double note_ratio(const float *b, size_t frames, const double *notes, double up, double rate)
{
   double at_notes = 0, at_up = 0;
   int k;
   for (k = 0; k < 4; k++)
   {
      at_notes += energy_at(b, frames, 0, notes[k], rate);
      at_up    += energy_at(b, frames, 0, notes[k] * up, rate);
   }
   return at_notes / (at_up > 0 ? at_up : 1e-30);
}

/* A chiptune-like melody: square-wave notes (with a bass) changing every
 * 125 ms. At 3x the notes must stay where they are in the original; resampling
 * (the old way, modelled by keeping every 3rd sample) moves them 3x higher. */
static void test_melody(void)
{
   static const double notes[] = { 261.63, 329.63, 392.00, 523.25 };
   const unsigned rate = 32768;
   const double tempo  = 3.0;
   size_t frames = rate * 12, n, i;
   float *in = malloc(frames * 2 * sizeof(float)), *out, *resampled;
   struct audio_ff_stretch *s = audio_ff_stretch_new();
   double r_in, r_out, r_old;

   for (i = 0; i < frames; i++)
   {
      double f  = notes[(i / (rate / 8)) % 4], b = notes[0] / 2;
      float sq  = (fmod(f * i / rate, 1.0) < 0.5) ? 0.25f : -0.25f;
      float bs  = (fmod(b * i / rate, 1.0) < 0.5) ? 0.15f : -0.15f;
      in[2 * i] = in[2 * i + 1] = sq + bs;
   }
   out       = stretch(s, rate, tempo, in, frames, 1024, 0, &n);
   resampled = malloc((frames / 3) * 2 * sizeof(float));
   for (i = 0; i < frames / 3; i++)
   {
      resampled[2 * i]     = in[2 * 3 * i];
      resampled[2 * i + 1] = in[2 * 3 * i + 1];
   }
   r_in  = note_ratio(in, frames, notes, tempo, rate);
   r_out = note_ratio(out, n, notes, tempo, rate);
   r_old = note_ratio(resampled, frames / 3, notes, tempo, rate);
   CHECK(r_out > 0.5 * r_in && r_old < 1, "melody at 3x: note/3x-note energy %.1f (original %.1f, resampled %.2f)", r_out, r_in, r_old);
   printf("ok   melody at 3x keeps its notes: note vs 3x-higher energy %.1f (original %.1f; resampling, the old way: %.2f)\n",
         r_out, r_in, r_old);
   free(in); free(out); free(resampled);
   audio_ff_stretch_free(s);
}

/* The output must not depend on how the input arrives. */
static void test_chunking(void)
{
   const unsigned rate = 32768;
   size_t frames = rate * 5, na, nb, nc;
   float *in = tone(frames, rate, 300.0, 700.0, 0.5, 0.5), *a, *b, *c;
   struct audio_ff_stretch *sa = audio_ff_stretch_new(), *sb = audio_ff_stretch_new(), *sc = audio_ff_stretch_new();
   size_t i;
   for (i = 0; i < frames; i++) in[2 * i] += (float)(0.2 * (rndf() - 0.5)); /* some noise */
   a = stretch(sa, rate, 3.0, in, frames, 0, 1, &na);       /* one frame at a time */
   b = stretch(sb, rate, 3.0, in, frames, 0, 1024, &nb);    /* RetroArch's largest */
   c = stretch(sc, rate, 3.0, in, frames, 4000, 0, &nc);    /* random, up to 4000 */
   {
      /* (The totals can differ by a frame: what's due is rounded per flush.) */
      size_t m = na < nb ? na : nb;
      m = m < nc ? m : nc;
      CHECK(na + 1 >= m && nb + 1 >= m && nc + 1 >= m && na <= m + 1 && nb <= m + 1 && nc <= m + 1
            && !memcmp(a, b, m * 2 * sizeof(float)) && !memcmp(b, c, m * 2 * sizeof(float)),
            "output depends on flush sizes (%zu / %zu / %zu frames)", na, nb, nc);
   }
   printf("ok   same output whether audio comes 1, 1024 or random up to 4000 frames at a time\n");
   free(in); free(a); free(b); free(c);
   audio_ff_stretch_free(sa); audio_ff_stretch_free(sb); audio_ff_stretch_free(sc);
}

/* Each flush gets its input divided by the speed (rounded): the amounts
 * resampling gave, so the output buffer fills the same way, from the first flush
 * on. Never more. From about 1.6x up never less either; below that the second
 * slice can't be placed early enough without replaying audio, so the output can
 * fall behind, at most by a search window and a crossfade (divided by the speed). */
static void test_pacing(void)
{
   static const double tempos[] = { 1.0, 1.25, 1.5, 1.6, 2.0, 3.0, 4.0, 5.0, 8.0 };
   static const unsigned rates[] = { 32768, 48000 };
   size_t t, r;
   double worst_fast = 0, worst_slow_ms = 0;
   for (r = 0; r < 2; r++)
   {
      const unsigned rate = rates[r];
      size_t frames = rate * 4;
      float *in = tone(frames, rate, 440.0, 660.0, 0.5, 0.5);
      for (t = 0; t < sizeof(tempos) / sizeof(tempos[0]); t++)
      {
         struct audio_ff_stretch *s = audio_ff_stretch_new();
         double gap = 0, worst = 0, ahead = 0;
         size_t pos = 0, seq, seek;
         while (pos < frames)
         {
            size_t c = 1 + rnd() % 1024;
            if (c > frames - pos) c = frames - pos;
            audio_ff_stretch_process(s, rate, tempos[t], in + 2 * pos, c);
            gap += (double)c / tempos[t] - (double)s->out_frames;
            if (-gap > ahead) ahead = -gap;
            if (gap > worst) worst = gap;
            pos += c;
         }
         audio_ff_stretch_lengths(s, tempos[t], &seq, &seek);
         CHECK(ahead < 1e-6, "%u Hz %.2fx: a flush got %.2f frames more than due", rate, tempos[t], ahead);
         if (tempos[t] >= 1.6)
         {
            CHECK(worst < 1.0 + 1e-6, "%u Hz %.2fx: output fell %.1f frames behind input / speed", rate, tempos[t], worst);
            if (worst > worst_fast) worst_fast = worst;
         }
         else
         {
            CHECK(worst <= (double)(seek + s->overlap) / tempos[t] + 1, "%u Hz %.2fx: output fell %.0f frames behind", rate, tempos[t], worst);
            if (worst / rate * 1000 > worst_slow_ms) worst_slow_ms = worst / rate * 1000;
         }
         audio_ff_stretch_free(s);
      }
      free(in);
   }
   printf("ok   every flush gets its input / speed from the first on, never more: within %.2f frame at 1.6x-8x; below, up to %.0f ms behind\n",
         worst_fast, worst_slow_ms);
}

/* Normal -> fast-forward -> normal, as audio_driver_flush does it: the stream that
 * goes on to the resampler must have no jump at either switch, and a fast-forward
 * of any length must leave exactly its input / speed. */
static void test_switching(void)
{
   const unsigned rate = 32768;
   const double ff_lengths[] = { 0.003, 0.02, 0.05, 0.3, 2.0 };
   size_t frames = rate * 9, k; /* (the longest: 1 s normal, 6 s fast-forwarded, 2 s normal) */
   float *in = tone(frames, rate, 440.0, 440.0, 0.5, 0.5);
   double in_step = max_step(in, 0, frames, 0), worst = 0;

   for (k = 0; k < sizeof(ff_lengths) / sizeof(ff_lengths[0]); k++)
   {
      struct audio_ff_stretch *s = audio_ff_stretch_new();
      float *out = malloc(frames * 2 * sizeof(float));
      size_t n = 0, pos = 0, ff_in = 0, ff_from = rate, ff_to = rate + (size_t)(ff_lengths[k] * rate * 3);
      while (pos < frames)
      {
         size_t c = 547; /* one DS frame of audio */
         const float *o;
         size_t on;
         bool ff = pos >= ff_from && pos < ff_to;
         if (c > frames - pos) c = frames - pos;
         if (ff)
         {
            audio_ff_stretch_process(s, rate, 3.0, in + 2 * pos, c);
            o = s->out; on = s->out_frames;
            ff_in += c;
         }
         else
         {
            o = audio_ff_stretch_end(s, in + 2 * pos, c);
            on = s->out_frames;
         }
         memcpy(out + 2 * n, o, on * 2 * sizeof(float));
         n += on; pos += c;
      }
      {
         double step = max_step(out, 0, n, 0) / in_step;
         /* Joins of the same tone are seamless; the jump back out crossfades two
          * phases of it, at most twice as steep. A click would be ~20x. */
         CHECK(step < 2.0, "fast-forward %.3f s: a switch jumps %.2fx the tone's steepest step", ff_lengths[k], step);
         double expect = (double)(frames - ff_in) + ff_in / 3.0;
         if (step > worst) worst = step;
         CHECK(fabs((double)n - expect) <= 2, "fast-forward %.3f s: %zu frames out, want %.0f (its input / 3)", ff_lengths[k], n, expect);
      }
      free(out);
      audio_ff_stretch_free(s);
   }
   printf("ok   in and out of fast-forward (taps of 3 ms to 2 s): steepest step %.2fx the tone's own (a click would be ~20x), length exact\n", worst);
   free(in);
}

static void test_silence(void)
{
   const unsigned rate = 48000;
   size_t frames = rate * 2, n, i;
   float *in = calloc(frames * 2, sizeof(float)), *out;
   struct audio_ff_stretch *s = audio_ff_stretch_new();
   out = stretch(s, rate, 4.0, in, frames, 1024, 0, &n);
   for (i = 0; i < 2 * n; i++) if (out[i] != 0.0f) break;
   CHECK(n > 0 && i == 2 * n, "silence didn't stay silent");
   printf("ok   silence stays silence\n");
   free(in); free(out);
   audio_ff_stretch_free(s);
}

/* Random use, for the sanitizers: speeds (also odd ones), flush sizes, rates,
 * toggling, loud/odd content. Checks bounds and NaN. */
static void test_random(void)
{
   static const unsigned rates[] = { 32768, 32728, 44100, 48000, 22050, 8000, 96000, 1000 };
   struct audio_ff_stretch *s = audio_ff_stretch_new();
   float *in = malloc(6000 * 2 * sizeof(float));
   unsigned rate = 32768;
   long steps = 0, out_total = 0;
   int i;
   for (i = 0; i < 6000 * 2; i++) in[i] = (float)(rndf() * 2 - 1);
   for (i = 0; i < 40000; i++)
   {
      size_t c = rnd() % 5000, j;
      double tempo;
      int what = (int)(rnd() % 100);
      if (what < 2) rate = rates[rnd() % (sizeof(rates) / sizeof(rates[0]))];
      tempo = what < 5 ? rndf() * 0.9 : what < 8 ? 16 + rndf() * 100 : 1 + rndf() * 5;
      if (what % 7 == 0)
      {
         const float *o = audio_ff_stretch_end(s, in, c);
         CHECK((o == in && s->out_frames == c) || (o == s->out && s->out_frames <= c + FF_STRETCH_CHUNK + s->overlap),
               "end() returned %zu frames for %zu", s->out_frames, c);
      }
      else
      {
         CHECK(audio_ff_stretch_process(s, rate, tempo, in, c), "process failed at %u Hz", rate);
         CHECK(s->out_frames <= FF_STRETCH_CHUNK, "a call handed out %zu frames (more than a chunk)", s->out_frames);
         for (j = 0; j < 2 * s->out_frames; j++)
            if (!(s->out[j] >= -1.0001f && s->out[j] <= 1.0001f)) break;
         CHECK(j == 2 * s->out_frames, "output out of range or NaN");
         out_total += (long)s->out_frames;
      }
      steps++;
   }
   printf("ok   %ld random calls (speeds 0-116x, flushes 0-5000 frames, 8 rates, toggling): in bounds, no NaN, %ld frames out\n",
         steps, out_total);
   free(in);
   audio_ff_stretch_free(s);
}

static void test_speed(void)
{
   const unsigned rate = 48000;
   const double tempo = 5.0;
   size_t frames = rate * 60, n;
   float *in = tone(frames, rate, 440.0, 660.0, 0.5, 0.5), *out;
   struct audio_ff_stretch *s = audio_ff_stretch_new();
   clock_t c0 = clock();
   double secs;
   out  = stretch(s, rate, tempo, in, frames, 0, 1024, &n);
   secs = (double)(clock() - c0) / CLOCKS_PER_SEC;
   /* At 5x, 1 s of output takes 5 s of game audio: */
   printf("info 48 kHz at 5x: %.2f ms of CPU per second of fast-forward (this machine)\n",
         secs / ((double)n / rate) * 1000);
   free(in); free(out);
   audio_ff_stretch_free(s);
}

int main(void)
{
   test_tones();
   test_melody();
   test_chunking();
   test_pacing();
   test_switching();
   test_silence();
   test_random();
   test_speed();
   printf(failures ? "FAIL: %d check(s)\n" : "OK: pitch kept, no clicks, seamless switching\n", failures);
   return failures ? 1 : 0;
}
