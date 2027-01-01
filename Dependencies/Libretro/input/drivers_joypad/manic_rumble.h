/* Manic EMU QoL build: which of a game's vibration calls start a buzz.
 *
 * A core says how strong the strong and the weak motor run, mGBA for every frame, with 0 while they're off. The phone
 * plays buzzes of a fixed length instead. So: nothing for 0, nothing while a buzz that's about as strong still plays, and
 * the first call after it starts the next one, so a long vibration goes on until the game stops it.
 * (Before, this measured in ticks of the phone's clock as if they were nanoseconds: 2 seconds instead of 50 ms. A long
 * vibration was a short buzz every 2 seconds, and a strength that changed a little every frame started one every frame.)
 * Tested by CoreSource/tests/controllers/run.sh. */

#ifndef MANIC_RUMBLE_H__
#define MANIC_RUMBLE_H__

#include <stdint.h>
#include <boolean.h>
#include <retro_inline.h>

/* A buzz is a row of taps, this far apart (in microseconds). */
#define MANIC_RUMBLE_TAP 50000

typedef struct
{
   int64_t  until[2];    /* when the buzz that plays ends; [0] = strong motor, [1] = weak motor */
   uint16_t strength[2];
} manic_rumble_t;

/* How long a buzz is, in microseconds. */
static INLINE int64_t manic_rumble_length(unsigned motor)
{
   return motor == 0 ? 4 * MANIC_RUMBLE_TAP : 3 * MANIC_RUMBLE_TAP;
}

/* now = in microseconds. true = start a buzz of this strength. */
static INLINE bool manic_rumble_starts(manic_rumble_t *st, unsigned motor, uint16_t strength, int64_t now)
{
   if (motor > 1 || !strength)
      return false;
   if (now < st->until[motor] && strength <= st->strength[motor] + 0x2000)
      return false;
   st->until[motor]    = now + manic_rumble_length(motor);
   st->strength[motor] = strength;
   return true;
}

#endif
