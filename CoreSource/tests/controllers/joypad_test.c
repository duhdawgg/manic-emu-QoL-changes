/* The emulator's side of the controls: which vibration calls start a buzz (manic_rumble.h), and that a game starts with
 * nothing pressed (manic_joypad.m, its C functions). run.sh cuts them out; OLD_RUMBLE = the decision before the fix. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <libretro.h>
#include "input/input_defines.h"
#include "input/drivers_joypad/manic_rumble.h"

static int failures;
#define CHECK(ok, ...) do { if (!(ok)) { failures++; printf("FAILED (line %d): ", __LINE__); printf(__VA_ARGS__); printf("\n"); } } while (0)

#define MAX_MANIC_AXES 6
static uint32_t manic_buttons[MAX_USERS];
static int16_t  manic_axes[MAX_USERS][MAX_MANIC_AXES];
#include "joypad.inc"

static int64_t now; /* in microseconds */
static uint64_t mach_absolute_time(void) { return (uint64_t)now * 24; } /* an iPhone's clock: 24 ticks per microsecond */
static struct { uint64_t lastRumbleTime[2]; uint16_t lastRumbleStrength[2]; } hapticState;
#include "old_rumble.inc"

static manic_rumble_t st;
static bool old_code;
static bool starts(unsigned motor, uint16_t strength)
{
   return old_code ? !manic_should_ignore_rumble(motor, strength) : manic_rumble_starts(&st, motor, strength, now);
}

typedef struct { int buzzes, silent; double felt; int64_t last_end; } result_t;

/* A game at 60 fps (a frame can be a bit early or late) that sets both motors for every frame, like mGBA. */
static result_t play(double seconds, uint16_t (*strength)(double t))
{
   result_t r      = {0};
   int64_t  end    = now + (int64_t)(seconds * 1e6), from = now, until = 0, wanted = 0, felt = 0;
   while (now < end)
   {
      unsigned motor;
      uint16_t s    = strength((now - from) / 1e6);
      int64_t  step = 16667 + rand() % 4000 - 2000;
      for (motor = 0; motor < 2; motor++)
      {
         if (!starts(motor, s))
            continue;
         r.buzzes++;
         r.silent += !s;
         if (motor == 0 && s)
            until = now + manic_rumble_length(0);
      }
      if (s)
      {
         wanted += step;
         felt   += until > now ? (until - now < step ? until - now : step) : 0;
      }
      now += step;
   }
   r.felt     = wanted ? (double)felt / wanted : 0;
   r.last_end = until - now;
   return r;
}

static uint16_t off(double t)    { (void)t; return 0; }
static uint16_t full(double t)   { (void)t; return 0xFFFF; }
static uint16_t uneven(double t) { (void)t; return 0x6666 + rand() % 0x3333; } /* a motor that's switched on and off quickly */
static uint16_t rising(double t) { return 0x1000 + (uint16_t)(0xE000 * (t < 0.5 ? t * 2 : 1)); }
static uint16_t pulses(double t) { return ((int)(t / 0.25)) % 2 ? 0 : 0xFFFF; }

static void rumble(void)
{
   result_t r;
   int i;
   for (i = 0; i < 200; i++)
   {
      r = play(3, full);
      CHECK(r.felt > 0.93 && r.buzzes <= 2 * 21, "3 seconds: felt %.0f%%, %d buzzes", r.felt * 100, r.buzzes);
      CHECK(r.last_end <= 200000, "it goes on for %d ms after the game stopped it", (int)(r.last_end / 1000));
      r = play(1, off);
      CHECK(r.buzzes == 0, "nothing for 'off', not %d", r.buzzes);
      r = play(3, uneven);
      CHECK(r.felt > 0.93 && r.buzzes <= 2 * 40, "an uneven strength: felt %.0f%%, %d buzzes", r.felt * 100, r.buzzes);
      play(1, off);
      r = play(0.5, rising);
      CHECK(r.felt > 0.93 && r.buzzes <= 2 * 10, "getting stronger: felt %.0f%%, %d buzzes", r.felt * 100, r.buzzes);
      play(1, off);
      r = play(4, pulses);
      CHECK(r.felt > 0.9, "pulses: felt %.0f%%", r.felt * 100);
      play(1, off);
   }
   CHECK(!manic_rumble_starts(&st, 2, 0xFFFF, now) && !manic_rumble_starts(&st, 77, 0xFFFF, now), "there are two motors");
   /* and the code before, so that this proves something */
   old_code = true;
   r = play(3, full);
   CHECK(r.felt < 0.3, "the old code did buzz on: felt %.0f%%", r.felt * 100);
   printf("   before: of a vibration of 3 seconds %.0f%% was felt", r.felt * 100);
   r = play(3, uneven);
   CHECK(r.buzzes > 250, "the old code started %d buzzes", r.buzzes);
   printf(", an uneven one of 3 seconds started %d buzzes", r.buzzes);
   play(1, off);
   r = play(10, off);
   CHECK(r.silent > 0, "the old code stayed quiet");
   printf(", and 10 seconds without any %d silent ones\n", r.silent);
}

static void buttons(void)
{
   unsigned port, id, axis;
   for (port = 0; port < 4; port++)
   {
      for (id = 0; id < RARCH_FIRST_CUSTOM_BIND; id++)
      {
         manic_input_button_event(port, id, true);
         CHECK(manic_buttons[port] == (1u << id), "player %u, button %u: %x", port + 1, id, manic_buttons[port]);
         manic_input_button_event(port, id, false);
         CHECK(!manic_buttons[port], "let go of");
      }
      for (id = 0; id < RARCH_FIRST_CUSTOM_BIND; id++)
         manic_input_button_event(port, id, true);
      manic_input_analog_event(port, RETRO_DEVICE_INDEX_ANALOG_LEFT, -1, 0.5f);
      manic_input_analog_event(port, RETRO_DEVICE_INDEX_ANALOG_RIGHT, 1, -0.5f);
      CHECK(manic_axes[port][0] == -32767 && manic_axes[port][2] == 32767, "the sticks");
   }
   manic_input_release_all();
   for (port = 0; port < MAX_USERS; port++)
   {
      CHECK(!manic_buttons[port], "player %u starts with a button pressed", port + 1);
      for (axis = 0; axis < MAX_MANIC_AXES; axis++)
         CHECK(!manic_axes[port][axis], "player %u starts with a stick pushed", port + 1);
   }
}

int main(void)
{
   now = 5000000;
   rumble();
   buttons();
   printf(failures ? "%d FAILED\n" : "OK\n", failures);
   return failures ? 1 : 0;
}
