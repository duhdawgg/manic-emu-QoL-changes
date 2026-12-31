/* Manic EMU QoL build: the 120 Hz option (Settings > Play > 120 Hz).
 *
 * The game screen is paced by the screen itself: each frame waits for the screen to take it
 * (vsync), and the sound keeps the game at its own speed. iPhones with ProMotion can refresh
 * at 120 Hz, games run at about 60 frames a second, so at 120 Hz each game frame has to be
 * shown for exactly two refreshes ("swap interval" 2: RetroArch shows it twice). Showing it
 * once per refresh would let the game run ahead and wait on the sound, so frames would come
 * out uneven.
 *
 * iOS decides the refresh rate and can change it at any time (Low Power Mode, heat, the
 * Accessibility frame rate limit), so the screen is measured all the time and the swap
 * interval follows it. Two measurements:
 *  - the times frames reached the screen, from Metal through MoltenVK
 *    (VK_GOOGLE_display_timing's past presentation times; Vulkan driver only): a gap of one
 *    refresh between two frames (about 8.3 ms) only happens on a 120 Hz screen;
 *  - with the option on, a CADisplayLink asks iOS for 120 Hz; how often it fires is the rate
 *    iOS gives (used when the first measurement isn't available, e.g. the OpenGL driver).
 *
 * This file holds the parts that need no Apple APIs (tested on Linux by
 * CoreSource/tests/refresh/run.sh). No global state here: it is included by
 * gfx/common/vulkan_common.c and ui/drivers/ui_cocoatouch.m, which are built separately. */

#ifndef MANIC_REFRESH_H__
#define MANIC_REFRESH_H__

#include <stdint.h>
#include <boolean.h>
#include <retro_inline.h>

/* Gaps between frames reaching the screen, sorted by length. */
typedef struct manic_present_stats
{
   uint64_t last_ns;   /* when the last frame reached the screen (0: none yet) */
   unsigned gaps;      /* gaps counted (pauses of 100 ms or more aren't) */
   uint64_t time_ns;   /* their length together */
   unsigned gaps_120;  /* 7.0-9.7 ms: one refresh at 120 Hz (8.3 ms) */
   unsigned gaps_60;   /* 15.0-18.4 ms: one refresh at 60 Hz (16.7 ms), or two at 120 Hz */
} manic_present_stats_t;

/* gfx/common/vulkan_common.c (iOS): copies the gaps counted since the last call into *out
 * and starts counting again. Returns false (and all zero) when frame present times aren't
 * available (no Vulkan device yet, or one created without VK_GOOGLE_display_timing). */
bool manic_vulkan_take_present_stats(manic_present_stats_t *out);

/* One frame reached the screen at present_ns (nanoseconds, any steady clock). */
static INLINE void manic_present_stats_add(manic_present_stats_t *s, uint64_t present_ns)
{
   if (s->last_ns && present_ns > s->last_ns)
   {
      uint64_t gap_us = (present_ns - s->last_ns) / 1000;
      if (gap_us < 100000)
      {
         s->gaps++;
         s->time_ns += present_ns - s->last_ns;
         if (gap_us >= 7000 && gap_us <= 9700)
            s->gaps_120++;
         else if (gap_us >= 15000 && gap_us <= 18400)
            s->gaps_60++;
      }
   }
   if (present_ns > s->last_ns)
      s->last_ns = present_ns;
}

/* How often the display link fired (its frame interval), sorted the same way. */
typedef struct manic_link_stats
{
   unsigned samples;
   unsigned at_120;    /* 7.0-9.7 ms */
   unsigned at_60;     /* 15.0-18.4 ms */
} manic_link_stats_t;

static INLINE void manic_link_stats_add(manic_link_stats_t *s, double interval_us)
{
   s->samples++;
   if (interval_us >= 7000.0 && interval_us <= 9700.0)
      s->at_120++;
   else if (interval_us >= 15000.0 && interval_us <= 18400.0)
      s->at_60++;
}

/* What one measuring window says about the screen: 120 (it shows frames at 120 Hz), 60 (it
 * doesn't: 60 Hz, or a rate that isn't a multiple of the game's), 0 (not enough to tell).
 * Frames reaching the screen are the real thing, so they win over the display link. */
static INLINE unsigned manic_refresh_classify(const manic_present_stats_t *presents,
      const manic_link_stats_t *link)
{
   if (presents && presents->gaps >= 20)
   {
      /* Two frames one 8.3 ms refresh apart can only happen on a 120 Hz screen (at 60 Hz
       * every gap is 16.7 ms or more). A few such gaps are enough: at the start, before
       * frames are shown twice, the game runs ahead of the screen and waits on the sound,
       * so only some gaps are one refresh long. */
      return (presents->gaps_120 >= 3) ? 120 : 60;
   }
   if (link && link->samples >= 10)
   {
      if (link->at_120 * 5 >= link->samples * 4)
         return 120;
      if (link->at_60 * 5 >= link->samples * 4)
         return 60;
   }
   return 0;
}

/* While each frame is shown twice at 120 Hz, the screen has to take 120 a second, or the game
 * itself runs slow and its sound breaks up. 0: it does (a little short is fine), 1: somewhat
 * short, 2: well short. Such a window still has 8.3 ms gaps, so classify says 120. (Owner, Dec 28:
 * the game slows down for a few seconds when a notification shows.) */
static INLINE unsigned manic_refresh_shortfall(const manic_present_stats_t *presents)
{
   double rate;
   if (!presents || presents->gaps < 20 || !presents->time_ns)
      return 0;
   rate = (double)presents->gaps * 1000000000.0 / (double)presents->time_ns;
   return (rate < 90.0) ? 2 : (rate < 114.0) ? 1 : 0;
}

/* The swap interval in use and the decisions behind it, for one game. */
typedef struct manic_refresh_state
{
   unsigned swap;      /* 1: each frame shown once (60 Hz), 2: twice (120 Hz) */
   unsigned hz;        /* the screen's last measured rate: 120, 60 or 0 (not known yet) */
   unsigned votes;     /* windows in a row that said 120 while frames were shown once */
   unsigned downs;     /* times it went back to once lately */
   unsigned rest;      /* windows left before 120 Hz is asked for again */
   unsigned good;      /* windows at 120 Hz since it went up */
   unsigned shorts;    /* windows in a row somewhat short of 120 a second */
} manic_refresh_state_t;

/* After going back to once: rest this many windows (half seconds), twice as many each time in a
 * row, up to the most. Until build 350 the second return was for the rest of the game, so two
 * notifications could cost 120 Hz. */
#define MANIC_REFRESH_REST     8
#define MANIC_REFRESH_REST_MAX 60
/* After this many windows at 120 Hz, earlier returns are forgotten. */
#define MANIC_REFRESH_GOOD     20

static INLINE void manic_refresh_reset(manic_refresh_state_t *st)
{
   st->swap   = 1;
   st->hz     = 0;
   st->votes  = 0;
   st->downs  = 0;
   st->rest   = 0;
   st->good   = 0;
   st->shorts = 0;
}

/* Earlier returns to once don't count any more (a pause, the option switched). */
static INLINE void manic_refresh_forgive(manic_refresh_state_t *st)
{
   st->downs = 0;
   st->rest  = 0;
}

/* false while it rests at 60 Hz: 120 Hz isn't asked for then, so frames stay even. */
static INLINE bool manic_refresh_may_go_up(const manic_refresh_state_t *st)
{
   return st->rest == 0;
}

/* Takes one window's verdict (manic_refresh_classify) and shortfall (0 when the game itself is
 * what's slow), and returns the swap interval to use. Back to once at the first window that
 * doesn't say 120 (frames shown twice on a 60 Hz screen would run the game at half speed) or is
 * well short of it, or the second in a row somewhat short; up to twice only after two windows in
 * a row say 120 (frames shown once on a 120 Hz screen are uneven, but keep the game's speed). */
static INLINE unsigned manic_refresh_decide(manic_refresh_state_t *st, unsigned measured,
      unsigned shortfall)
{
   if (st->rest)
      st->rest--;
   if (!measured)
      return st->swap;
   st->hz = measured;
   if (st->swap == 1)
   {
      if (measured != 120)
         st->votes = 0;
      else if (manic_refresh_may_go_up(st) && ++st->votes >= 2)
      {
         st->swap   = 2;
         st->votes  = 0;
         st->good   = 0;
         st->shorts = 0;
      }
      return st->swap;
   }
   if (measured == 120)
   {
      st->good++;
      /* the first window after going up has the switch itself in it */
      st->shorts = (shortfall && st->good > 1) ? st->shorts + shortfall : 0;
      if (st->shorts < 2)
      {
         if (st->good >= MANIC_REFRESH_GOOD)
            st->downs = 0;
         return st->swap;
      }
   }
   st->swap = 1;
   st->rest = MANIC_REFRESH_REST;
   if (st->downs < 3)
      st->rest <<= st->downs;
   if (st->downs >= 3 || st->rest > MANIC_REFRESH_REST_MAX)
      st->rest = MANIC_REFRESH_REST_MAX;
   st->downs++;
   return st->swap;
}

#endif
