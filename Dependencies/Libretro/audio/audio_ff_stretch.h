/**
 *  RetroArch - A frontend for libretro.
 *
 *  RetroArch is free software: you can redistribute it and/or modify it under
 *  the terms of the GNU General Public License as published by the Free
 *  Software Foundation, either version 3 of the License, or (at your option)
 *  any later version.
 *
 *  RetroArch is distributed in the hope that it will be useful, but WITHOUT
 *  ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
 *  FITNESS FOR A PARTICULAR PURPOSE.  See the GNU General Public License for
 *  more details.
 *
 *  You should have received a copy of the GNU General Public License along
 *  with RetroArch. If not, see <http://www.gnu.org/licenses/>.
 **/

/* Fast-forward audio at its normal pitch.
 *
 * Fast-forward makes N seconds of game audio per second. Resampling that to fit
 * in real time (what audio_fastforward_speedup used to do) raises the pitch N
 * times: an octave at 2x, two octaves at 4x. This shortens the audio instead,
 * the way SoundTouch does (WSOLA): it plays slices of the game audio at their
 * normal pitch and skips what lies between them. Each slice starts where the
 * audio best continues the previous one (the highest correlation within a short
 * search window) and is crossfaded into it, so the joins don't click.
 *
 * Slices are 40 ms long at 2x and above (up to 73 ms at 1x), joins are searched
 * within 15 ms (18 ms at 1x) and crossfaded over 8 ms: SoundTouch's settings.
 *
 * The output keeps the amounts resampling gave: each call hands out its input's
 * length divided by the speed, so the output buffer fills just as before. Slices
 * are copied out as their input arrives, and each is placed (a search window and
 * a crossfade earlier than the speed alone would put it) so that it can start
 * before the one ahead of it has played out: the hand-out never waits for input
 * at a steady speed, from the first call on.
 *
 * Only audio_driver.c includes this (and the tests in CoreSource/tests/audio). */

#ifndef __AUDIO_FF_STRETCH_H
#define __AUDIO_FF_STRETCH_H

#include <math.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>

#include <boolean.h>

#define FF_STRETCH_OVERLAP_MS    8.0
#define FF_STRETCH_SEQ_MS_MAX   74.0 /* the longest slice is 73.3 ms (at 1x) */
#define FF_STRETCH_SEEK_MS_MAX  19.0 /* the widest search is 18.3 ms (at 1x) */
#define FF_STRETCH_CHUNK      2048   /* frames queued at a time (flushes bring <= 1024) */
#define FF_STRETCH_PI            3.14159265358979323846

/* audio_driver_flush, while fast-forwarding: up to this much more audio while the
 * output buffer is under half full (empty: all of it), or less while it's over,
 * which brings it back to half full in about a second. */
#define AUDIO_FF_STEER           0.25

/* What the stretcher is doing. */
#define FF_STRETCH_OFF           0   /* not fast-forwarding */
#define FF_STRETCH_COPY          1   /* copying a slice out of the input */
#define FF_STRETCH_TAIL          2   /* slice done: keeping what follows it */
#define FF_STRETCH_SEARCH        3   /* waiting for the input to place the next */

struct audio_ff_stretch
{
   float   *fifo;         /* Input, interleaved stereo: the frames at stream
                           * positions fifo_pos to fifo_pos + fifo_frames. */
   float   *ready;        /* Output made but not handed out yet. */
   float   *out;          /* Output of the last call. */
   float   *tail;         /* The audio right after the last finished slice:
                           * what it would have continued with. Fades out under
                           * the start of the next one. */
   float   *fade;         /* Crossfade weights, rising from 0 to 1. */
   double   next_start;   /* Stream position the next slice should start at (it
                           * starts up to a search window later). */
   double   seg_start;    /* Where the slice under way was to start (before its
                           * search). */
   double   due;          /* Output due (input / tempo) not handed out, frames. */
   size_t   in_pos;       /* Stream position of the next input frame. Input
                           * before fifo_pos is dropped as it arrives. */
   size_t   fifo_pos;
   size_t   fifo_frames;
   size_t   fifo_cap;     /* frames */
   size_t   ready_frames;
   size_t   ready_cap;    /* frames */
   size_t   out_frames;
   size_t   out_cap;      /* frames */
   size_t   src;          /* Stream position the slice copies from next (then,
                           * once done, where its tail starts). */
   size_t   done;         /* Frames of the slice made so far. */
   size_t   len;          /* Length of the slice. */
   unsigned rate;         /* Sample rate the buffers are sized for. */
   unsigned overlap;      /* Crossfade length, frames. */
   unsigned fade_pos;     /* After fast-forward: tail frames already faded out. */
   int      state;        /* FF_STRETCH_... */
   bool     crossfade;    /* The slice fades in from the tail. */
   bool     first;        /* The slice under way is fast-forward's first. */
   bool     fading_out;   /* Fast-forward ended; tail is fading out. */
};

static void audio_ff_stretch_release(struct audio_ff_stretch *s)
{
   free(s->fifo);
   free(s->ready);
   free(s->out);
   free(s->tail);
   free(s->fade);
   memset(s, 0, sizeof(*s));
}

static struct audio_ff_stretch *audio_ff_stretch_new(void)
{
   return (struct audio_ff_stretch*)calloc(1, sizeof(struct audio_ff_stretch));
}

static void audio_ff_stretch_free(struct audio_ff_stretch *s)
{
   if (!s)
      return;
   audio_ff_stretch_release(s);
   free(s);
}

/* Sizes the buffers for a sample rate. Forgets any audio in them. */
static bool audio_ff_stretch_setup(struct audio_ff_stretch *s, unsigned rate)
{
   size_t   seq_max  = (size_t)(rate * FF_STRETCH_SEQ_MS_MAX  / 1000.0) + 1;
   size_t   seek_max = (size_t)(rate * FF_STRETCH_SEEK_MS_MAX / 1000.0) + 1;
   unsigned overlap  = (unsigned)(rate * FF_STRETCH_OVERLAP_MS / 1000.0);
   unsigned i;

   audio_ff_stretch_release(s);
   if (rate < 1000 || rate > 1000000)
      return false;
   if (overlap < 8)
      overlap    = 8;

   s->fifo_cap   = seq_max + seek_max + FF_STRETCH_CHUNK;
   s->ready_cap  = 2 * s->fifo_cap;
   s->out_cap    = 2 * s->fifo_cap;
   s->fifo       = (float*)malloc(s->fifo_cap  * 2 * sizeof(float));
   s->ready      = (float*)malloc(s->ready_cap * 2 * sizeof(float));
   s->out        = (float*)malloc(s->out_cap   * 2 * sizeof(float));
   s->tail       = (float*)malloc(overlap * 2 * sizeof(float));
   s->fade       = (float*)malloc(overlap * sizeof(float));
   if (!s->fifo || !s->ready || !s->out || !s->tail || !s->fade)
   {
      audio_ff_stretch_release(s);
      return false;
   }

   /* Raised cosine: the two weights of a crossfade always add up to 1. */
   for (i = 0; i < overlap; i++)
      s->fade[i] = (float)(0.5 - 0.5 * cos(FF_STRETCH_PI * (i + 0.5) / overlap));

   s->overlap    = overlap;
   s->rate       = rate;
   return true;
}

/* Slice length and search window for a tempo, in frames: SoundTouch's
 * automatic settings, 90 ms slices searched within 20 ms at half speed and
 * 40 ms within 15 ms at 2x and above, linear in between. */
static void audio_ff_stretch_lengths(const struct audio_ff_stretch *s,
      double tempo, size_t *seq, size_t *seek)
{
   double t       = (tempo < 1.0) ? 1.0 : (tempo > 2.0) ? 2.0 : tempo;
   double seq_ms  = 90.0 - (t - 0.5) * (50.0 / 1.5);
   double seek_ms = 20.0 - (t - 0.5) * ( 5.0 / 1.5);

   *seq           = (size_t)(s->rate * seq_ms  / 1000.0);
   *seek          = (size_t)(s->rate * seek_ms / 1000.0);
   if (*seq < 2 * (size_t)s->overlap + 1)
      *seq        = 2 * (size_t)s->overlap + 1;
   if (*seek < 1)
      *seek       = 1;
}

/* Where, within the first `seek` frames of x, the audio best continues the
 * tail: the highest normalized correlation over one crossfade's length (both
 * channels). x must hold seek + overlap frames. */
static size_t audio_ff_stretch_best_offset(const struct audio_ff_stretch *s,
      const float *x, size_t seek)
{
   size_t n           = (size_t)s->overlap * 2;
   size_t best        = 0;
   double best_ncc    = -2.0;
   double tail_energy = 0.0;
   double energy      = 0.0;
   size_t i, k;

   for (i = 0; i < n; i++)
   {
      tail_energy    += (double)s->tail[i] * s->tail[i];
      energy         += (double)x[i] * x[i];
   }

   for (k = 0; k < seek; k++)
   {
      const float *c  = x + 2 * k;
      double corr     = 0.0;
      double norm     = tail_energy * ((energy > 0.0) ? energy : 0.0);

      if (norm > 1e-24) /* (silence matches anything: keep the first) */
      {
         double ncc;
         for (i = 0; i < n; i++)
            corr     += (double)s->tail[i] * c[i];
         ncc          = corr / sqrt(norm);
         if (ncc > best_ncc)
         {
            best_ncc  = ncc;
            best      = k;
         }
      }

      /* Slide the energy window one frame on. */
      if (k + 1 < seek)
         energy      += (double)c[n] * c[n] + (double)c[n + 1] * c[n + 1]
                      - (double)c[0] * c[0] - (double)c[1] * c[1];
   }

   return best;
}

/* Where the next slice should start: `tempo` times the slice under way further
 * into the input than that one was to start. After the first slice, also a
 * search window, a crossfade and a millisecond earlier (but not before the
 * first ends), so that each slice is under way by the time the one before has
 * played out, and the output never waits for input. Placed again at every call,
 * so a change of speed counts from the slice under way. */
static void audio_ff_stretch_place_next(struct audio_ff_stretch *s,
      double tempo, size_t seek)
{
   s->next_start   = s->seg_start + tempo * (double)s->len;
   if (s->first)
   {
      s->next_start -= (double)(seek + s->overlap) + tempo * s->rate / 1000.0;
      if (s->next_start < (double)s->len)
         s->next_start = (double)s->len;
   }
}

/* Makes as much output as the queued input allows. */
static void audio_ff_stretch_make(struct audio_ff_stretch *s, double tempo,
      size_t slice, size_t seek)
{
   size_t ov = s->overlap;

   for (;;)
   {
      size_t end = s->fifo_pos + s->fifo_frames; /* (stream position) */

      if (s->state == FF_STRETCH_COPY)
      {
         size_t n = s->len - s->done, i;
         float *o;
         if (end - s->src < n)
            n     = end - s->src;
         if (s->ready_cap - s->ready_frames < n)
            n     = s->ready_cap - s->ready_frames;
         if (!n)
            return;
         o        = s->ready + 2 * s->ready_frames;
         memcpy(o, s->fifo + 2 * (s->src - s->fifo_pos), n * 2 * sizeof(float));
         if (s->crossfade)
            for (i = 0; i < n && s->done + i < ov; i++)
            {
               size_t j     = s->done + i;
               float w      = s->fade[j];
               o[2 * i]     = s->tail[2 * j]     * (1.0f - w) + o[2 * i]     * w;
               o[2 * i + 1] = s->tail[2 * j + 1] * (1.0f - w) + o[2 * i + 1] * w;
            }
         s->src          += n;
         s->done         += n;
         s->ready_frames += n;
         if (s->done == s->len)
            s->state      = FF_STRETCH_TAIL;
      }
      else if (s->state == FF_STRETCH_TAIL)
      {
         if (end - s->src < ov)
            return;
         memcpy(s->tail, s->fifo + 2 * (s->src - s->fifo_pos), ov * 2 * sizeof(float));
         s->state         = FF_STRETCH_SEARCH;
      }
      else /* FF_STRETCH_SEARCH */
      {
         size_t start     = (size_t)s->next_start;
         if (start < s->fifo_pos)
            start         = s->fifo_pos;
         if (end < start + seek + ov)
            return;
         s->src           = start + audio_ff_stretch_best_offset(s,
               s->fifo + 2 * (start - s->fifo_pos), seek);
         s->done          = 0;
         s->len           = slice;
         s->crossfade     = true;
         s->state         = FF_STRETCH_COPY;
         s->seg_start     = s->next_start;
         s->first         = false;
         audio_ff_stretch_place_next(s, tempo, seek);
      }
   }
}

/* Forgets the input that nothing needs any more: everything before the slice
 * being copied (or its tail) and before where the next slice may start. */
static void audio_ff_stretch_trim(struct audio_ff_stretch *s)
{
   size_t need = (size_t)s->next_start, n;

   if (     (s->state == FF_STRETCH_COPY || s->state == FF_STRETCH_TAIL)
         && s->src < need)
      need       = s->src;
   if (need <= s->fifo_pos)
      return;
   n             = need - s->fifo_pos;
   if (n >= s->fifo_frames)
      s->fifo_frames  = 0; /* (input up to `need` is dropped as it comes) */
   else
   {
      s->fifo_frames -= n;
      memmove(s->fifo, s->fifo + 2 * n, s->fifo_frames * 2 * sizeof(float));
   }
   s->fifo_pos   = need;
}

/* Shortens `frames` frames of stereo audio by `tempo` (1 or more), keeping its
 * pitch. Hands out s->out_frames frames, in s->out: the input's length divided
 * by the tempo. Returns false if out of memory (s->out_frames is then 0). */
static bool audio_ff_stretch_process(struct audio_ff_stretch *s, unsigned rate,
      double tempo, const float *in, size_t frames)
{
   size_t seq, seek, slice, n;

   s->out_frames     = 0;
   /* (Sized for a rate within 1%: RetroArch nudges the core's rate a little to
    * match the display, which shouldn't start everything over.) */
   if (     (!s->fifo || rate > s->rate + s->rate / 100 || rate + s->rate / 100 < s->rate)
         && !audio_ff_stretch_setup(s, rate))
      return false;

   /* Fast-forward came back before the last fade-out ended: the first slice
    * continues the new audio, so the fade-out has nothing left to do. */
   s->fading_out     = false;

   if (!(tempo >= 1.0)) /* (also catches NaN) */
      tempo          = 1.0;
   else if (tempo > 64.0)
      tempo          = 64.0;
   audio_ff_stretch_lengths(s, tempo, &seq, &seek);
   slice             = seq - s->overlap; /* frames per slice */

   if (s->state == FF_STRETCH_OFF)
   {
      /* Fast-forward starts. The first slice continues the audio played
       * before it, right where it is: no search, no crossfade. */
      s->in_pos      = 0;
      s->fifo_pos    = 0;
      s->fifo_frames = 0;
      s->ready_frames = 0;
      s->src         = 0;
      s->done        = 0;
      s->len         = slice;
      s->crossfade   = false;
      s->first       = true;
      s->seg_start   = 0.0;
      s->state       = FF_STRETCH_COPY;
      s->due         = 0.0;
   }
   audio_ff_stretch_place_next(s, tempo, seek);
   s->due           += (double)frames / tempo;

   while (frames)
   {
      size_t take;

      /* Drop the input that lies between slices. */
      if (s->in_pos < s->fifo_pos)
      {
         n           = s->fifo_pos - s->in_pos;
         if (n > frames)
            n        = frames;
         in         += 2 * n;
         frames     -= n;
         s->in_pos  += n;
         continue;
      }

      take           = s->fifo_cap - s->fifo_frames;
      if (take > frames)
         take        = frames;
      if (!take)
      {
         /* Nothing fits: can't happen (the output is handed out as fast as
          * it's made), but never loop forever. Start over at the next call. */
         s->state    = FF_STRETCH_OFF;
         break;
      }
      memcpy(s->fifo + 2 * s->fifo_frames, in, take * 2 * sizeof(float));
      s->fifo_frames += take;
      s->in_pos     += take;
      in            += 2 * take;
      frames        -= take;

      audio_ff_stretch_make(s, tempo, slice, seek);
      audio_ff_stretch_trim(s);
   }

   /* Hand out what's due (at most a chunk: the resampler after this is sized
    * for RetroArch's flushes; any more comes out with the next call). */
   n                 = (s->due > 0.0) ? (size_t)s->due : 0;
   if (n > s->ready_frames)
      n              = s->ready_frames;
   if (n > FF_STRETCH_CHUNK)
      n              = FF_STRETCH_CHUNK;
   memcpy(s->out, s->ready, n * 2 * sizeof(float));
   s->ready_frames  -= n;
   memmove(s->ready, s->ready + 2 * n, s->ready_frames * 2 * sizeof(float));
   s->due           -= (double)n;
   s->out_frames     = n;
   return true;
}

/* Back to normal speed (call it for every flush that isn't fast-forwarded).
 *
 * Pays what fast-forward still owes (if the output had to wait for input, after
 * a drop in speed): the output made but not handed out, then, if that runs out,
 * the end of the queue (the audio just before the normal audio, which continues
 * it). So a fast-forward of any length leaves exactly its input divided by its
 * speed in the output buffer. Then fades what the audio handed out would have
 * continued with into the normal audio, so the jump back doesn't click, and
 * forgets the rest.
 *
 * Returns the audio to play, s->out_frames frames: `in` itself, or s->out
 * holding it (after what's paid, with the fade). */
static const float *audio_ff_stretch_end(struct audio_ff_stretch *s,
      const float *in, size_t frames)
{
   size_t paid = 0, prefix = 0, prefix_from = 0, total, i, n;

   if (s->state != FF_STRETCH_OFF)
   {
      /* Fast-forward just ended. */
      size_t ov        = s->overlap;
      size_t end       = s->fifo_pos + s->fifo_frames;
      size_t want      = (s->due > 0.0) ? (size_t)(s->due + 0.5) : 0;
      size_t left;
      /* The audio made runs right up to the newest input: */
      bool caught_up   = (s->state == FF_STRETCH_COPY || s->state == FF_STRETCH_TAIL)
         && s->src == end && end == s->in_pos;

      if (want > FF_STRETCH_CHUNK) /* (as in process: what the resampler takes) */
         want          = FF_STRETCH_CHUNK;

      paid             = (want < s->ready_frames) ? want : s->ready_frames;
      want            -= paid;
      left             = s->ready_frames - paid; /* (made, not handed out) */

      if (caught_up && left < ov && !want)
      {
         /* Hand out all of it: the normal audio continues it, so nothing to
          * join (a very short tap: up to a crossfade's length more than due).
          * A crossfade into the slice still under way is finished. */
         paid         += left;
         if (     s->state == FF_STRETCH_COPY && s->crossfade
               && s->done < ov)
         {
            s->fading_out = true;
            s->fade_pos   = (unsigned)s->done;
         }
      }
      else
      {
         /* Fade out what the audio handed out would have continued with: the
          * rest of what was made, then the input the slice was copying (which
          * runs on into the normal audio), or the tail. */
         size_t k     = 0, avail;
         float *t     = s->out; /* (scratch: the output is put together below) */
         avail        = (left < ov) ? left : ov;
         memcpy(t, s->ready + 2 * paid, avail * 2 * sizeof(float));
         k            = avail;
         if (k < ov && s->state == FF_STRETCH_SEARCH)
         {
            memcpy(t + 2 * k, s->tail, (ov - k) * 2 * sizeof(float));
            k         = ov;
         }
         if (k < ov && s->src < end)
         {
            avail     = end - s->src;
            if (avail > ov - k)
               avail  = ov - k;
            memcpy(t + 2 * k, s->fifo + 2 * (s->src - s->fifo_pos), avail * 2 * sizeof(float));
            k        += avail;
         }
         if (k < ov && end == s->in_pos)
         {
            avail     = (frames < ov - k) ? frames : ov - k;
            memcpy(t + 2 * k, in, avail * 2 * sizeof(float));
            k        += avail;
         }
         if (k < ov) /* (only if the normal audio comes in tiny pieces) */
            memset(t + 2 * k, 0, (ov - k) * 2 * sizeof(float));
         memcpy(s->tail, t, ov * 2 * sizeof(float));

         /* Anything still owed: replay the end of the queue. */
         prefix       = (want < s->fifo_frames) ? want : s->fifo_frames;
         prefix_from  = s->fifo_frames - prefix;
         s->fading_out = true;
         s->fade_pos  = 0;
      }
      s->state         = FF_STRETCH_OFF;
      s->due           = 0.0;
   }

   total               = paid + prefix + frames;
   s->out_frames       = frames;
   if (!paid && !prefix && (!s->fading_out || !frames))
   {
      s->ready_frames  = 0;
      s->fifo_frames   = 0;
      return in;
   }
   if (total > s->out_cap) /* (not with RetroArch's flush sizes) */
   {
      s->ready_frames  = 0;
      s->fifo_frames   = 0;
      s->fading_out    = false;
      return in;
   }

   memcpy(s->out, s->ready, paid * 2 * sizeof(float));
   memcpy(s->out + 2 * paid, s->fifo + 2 * prefix_from, prefix * 2 * sizeof(float));
   memcpy(s->out + 2 * (paid + prefix), in, frames * 2 * sizeof(float));
   s->ready_frames     = 0;
   s->fifo_frames      = 0;
   s->out_frames       = total;

   if (s->fading_out)
   {
      float *o         = s->out + 2 * paid;
      n                = s->overlap - s->fade_pos;
      if (n > total - paid)
         n             = total - paid;
      for (i = 0; i < n; i++)
      {
         unsigned j    = s->fade_pos + (unsigned)i;
         float w       = s->fade[j];
         o[2 * i]      = s->tail[2 * j]     * (1.0f - w) + o[2 * i]     * w;
         o[2 * i + 1]  = s->tail[2 * j + 1] * (1.0f - w) + o[2 * i + 1] * w;
      }
      s->fade_pos     += (unsigned)n;
      if (s->fade_pos >= s->overlap)
         s->fading_out = false;
   }
   return s->out;
}

#endif
