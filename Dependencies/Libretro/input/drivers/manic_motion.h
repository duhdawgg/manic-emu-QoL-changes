/* Manic EMU QoL build: does a controller really have the motion sensors it seems to have?
 *
 * iOS goes by what a controller says it is. The GameSir Pocket Taco says it's a DualShock 4, which has a gyroscope, and
 * RetroArch prefers a controller's sensors to the phone's. A controller that has none always sends the same numbers, so
 * aiming by turning the phone (3DS) did nothing while it was connected.
 * A real sensor is never that still: its last digits change all the time, also when it lies on a table. So a
 * controller's sensors only count while their numbers change, and the phone's are used otherwise.
 * Tested by CoreSource/tests/controllers/run.sh. */

#ifndef MANIC_MOTION_H__
#define MANIC_MOTION_H__

#include <stdint.h>
#include <string.h>
#include <boolean.h>
#include <retro_inline.h>

/* In microseconds: after this long without a change, there's no sensor. */
#define MANIC_MOTION_STILL 1000000

typedef struct
{
   double  value[6]; /* acceleration and rotation, x y z each */
   int64_t changed;  /* when they last changed, in microseconds; 0 = never */
   bool    known;
} manic_motion_t;

static INLINE bool manic_motion_is_real(manic_motion_t *st, const double value[6], int64_t now)
{
   if (!st->known || memcmp(st->value, value, sizeof(st->value)))
   {
      if (st->known)
         st->changed = now;
      memcpy(st->value, value, sizeof(st->value));
      st->known = true;
   }
   return st->changed && now - st->changed < MANIC_MOTION_STILL;
}

#endif
