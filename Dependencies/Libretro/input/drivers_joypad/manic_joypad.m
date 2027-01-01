/*  RetroArch - A frontend for libretro.
 *  Copyright (C) 2010-2014 - Hans-Kristian Arntzen
 *  Copyright (C) 2011-2017 - Daniel De Matteis
 *
 *  RetroArch is free software: you can redistribute it and/or modify it under the terms
 *  of the GNU General Public License as published by the Free Software Found-
 *  ation, either version 3 of the License, or (at your option) any later version.
 *
 *  RetroArch is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY;
 *  without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR
 *  PURPOSE.  See the GNU General Public License for more details.
 *
 *  You should have received a copy of the GNU General Public License along with RetroArch.
 *  If not, see <http://www.gnu.org/licenses/>.
 */
#include <stdint.h>
#include <unistd.h>
#include <string.h>
#include <limits.h>

#include <boolean.h>

#include <AvailabilityMacros.h>

#include "../input_driver.h"
#include "../../tasks/tasks_internal.h"

#import <GameController/GameController.h>
#import <CoreHaptics/CoreHaptics.h>

#ifndef MAX_MANIC_CONTROLLERS
#define MAX_MANIC_CONTROLLERS 4
#endif
#ifndef MAX_MANIC_AXES
#define MAX_MANIC_AXES 6
#endif

#if TARGET_OS_IOS
#include "../../configuration.h"

#ifdef HAVE_COREMOTION
#include <features/features_cpu.h>
#include "manic_rumble.h"

/* Manic QoL: made anew. Everything here is only used on the main thread, where games run: iOS calls the engine's handlers
 * on a thread of its own, so they hop over first. The engine is only made once a game vibrates while the setting is on. */
typedef struct {
    CHHapticEngine *engine;
    bool starting;
    bool running;
    bool missing; /* this device can't vibrate */
} manic_haptic_state_t;

static manic_haptic_state_t manic_haptic = {0};
static manic_rumble_t manic_rumble;
#endif

/* TODO/FIXME - static globals */
static uint32_t manic_buttons[MAX_USERS];
static int16_t  manic_axes[MAX_USERS][MAX_MANIC_AXES];

static bool manic_inited;
#ifdef HAVE_COREMOTION
static void manic_haptic_close(void) {
    if (@available(iOS 13.0, *)) {
        CHHapticEngine *engine = manic_haptic.engine;
        manic_haptic.engine    = nil;
        manic_haptic.starting  = false;
        manic_haptic.running   = false;
        manic_haptic.missing   = false;
        memset(&manic_rumble, 0, sizeof(manic_rumble));
        /* (the block keeps the engine until it has stopped) */
        [engine stopWithCompletionHandler:^(NSError *error) { (void)engine; }];
    }
}
#endif

void manic_input_set_deinit(void) {
    if (manic_inited) {
#ifdef HAVE_COREMOTION
        manic_haptic_close();
#endif
    }
    manic_inited = false;
}

/* Manic QoL: a game starts with nothing pressed. A button that was held when the last game closed (the one that closed it,
 * say) is let go of when that game is gone, and would stay pressed here. */
void manic_input_release_all(void) {
    memset(manic_buttons, 0, sizeof(manic_buttons));
    memset(manic_axes, 0, sizeof(manic_axes));
}

void manic_input_button_event(unsigned port, unsigned button_id, bool pressed) {
    uint32_t *buttons        = &manic_buttons[port];
    if (pressed) {
        switch (button_id) {
            case RETRO_DEVICE_ID_JOYPAD_UP:
                *buttons |=  (1 << RETRO_DEVICE_ID_JOYPAD_UP);
                break;
            case RETRO_DEVICE_ID_JOYPAD_DOWN:
                *buttons |=  (1 << RETRO_DEVICE_ID_JOYPAD_DOWN);
                break;
            case RETRO_DEVICE_ID_JOYPAD_LEFT:
                *buttons |=  (1 << RETRO_DEVICE_ID_JOYPAD_LEFT);
                break;
            case RETRO_DEVICE_ID_JOYPAD_RIGHT:
                *buttons |= (1 << RETRO_DEVICE_ID_JOYPAD_RIGHT);
                break;
            case RETRO_DEVICE_ID_JOYPAD_B:
                *buttons |=  (1 << RETRO_DEVICE_ID_JOYPAD_B);
                break;
            case RETRO_DEVICE_ID_JOYPAD_A:
                *buttons |=  (1 << RETRO_DEVICE_ID_JOYPAD_A);
                break;
            case RETRO_DEVICE_ID_JOYPAD_Y:
                *buttons |=  (1 << RETRO_DEVICE_ID_JOYPAD_Y);
                break;
            case RETRO_DEVICE_ID_JOYPAD_X:
                *buttons |=  (1 << RETRO_DEVICE_ID_JOYPAD_X);
                break;
            case RETRO_DEVICE_ID_JOYPAD_L:
                *buttons |=  (1 << RETRO_DEVICE_ID_JOYPAD_L);
                break;
            case RETRO_DEVICE_ID_JOYPAD_R:
                *buttons |=  (1 << RETRO_DEVICE_ID_JOYPAD_R);
                break;
            case RETRO_DEVICE_ID_JOYPAD_L2:
                *buttons |=  (1 << RETRO_DEVICE_ID_JOYPAD_L2);
                break;
            case RETRO_DEVICE_ID_JOYPAD_R2:
                *buttons |=  (1 << RETRO_DEVICE_ID_JOYPAD_R2);
                break;
            case RETRO_DEVICE_ID_JOYPAD_L3:
                *buttons |=  (1 << RETRO_DEVICE_ID_JOYPAD_L3);
                break;
            case RETRO_DEVICE_ID_JOYPAD_R3:
                *buttons |=  (1 << RETRO_DEVICE_ID_JOYPAD_R3);
                break;
            case RETRO_DEVICE_ID_JOYPAD_SELECT:
                *buttons |=  (1 << RETRO_DEVICE_ID_JOYPAD_SELECT);
                break;
            case RETRO_DEVICE_ID_JOYPAD_START:
                *buttons |=  (1 << RETRO_DEVICE_ID_JOYPAD_START);
                break;
            case RARCH_FIRST_CUSTOM_BIND:
                *buttons |=  (1 << RARCH_FIRST_CUSTOM_BIND);
                break;
            default:
                break;
        }
    } else {
        switch (button_id) {
            case RETRO_DEVICE_ID_JOYPAD_UP:
                *buttons &= ~(1 << RETRO_DEVICE_ID_JOYPAD_UP);
                break;
            case RETRO_DEVICE_ID_JOYPAD_DOWN:
                *buttons &= ~(1 << RETRO_DEVICE_ID_JOYPAD_DOWN);
                break;
            case RETRO_DEVICE_ID_JOYPAD_LEFT:
                *buttons &= ~(1 << RETRO_DEVICE_ID_JOYPAD_LEFT);
                break;
            case RETRO_DEVICE_ID_JOYPAD_RIGHT:
                *buttons &= ~(1 << RETRO_DEVICE_ID_JOYPAD_RIGHT);
                break;
            case RETRO_DEVICE_ID_JOYPAD_B:
                *buttons &= ~(1 << RETRO_DEVICE_ID_JOYPAD_B);
                break;
            case RETRO_DEVICE_ID_JOYPAD_A:
                *buttons &= ~(1 << RETRO_DEVICE_ID_JOYPAD_A);
                break;
            case RETRO_DEVICE_ID_JOYPAD_Y:
                *buttons &= ~(1 << RETRO_DEVICE_ID_JOYPAD_Y);
                break;
            case RETRO_DEVICE_ID_JOYPAD_X:
                *buttons &= ~(1 << RETRO_DEVICE_ID_JOYPAD_X);
                break;
            case RETRO_DEVICE_ID_JOYPAD_L:
                *buttons &= ~(1 << RETRO_DEVICE_ID_JOYPAD_L);
                break;
            case RETRO_DEVICE_ID_JOYPAD_R:
                *buttons &= ~(1 << RETRO_DEVICE_ID_JOYPAD_R);
                break;
            case RETRO_DEVICE_ID_JOYPAD_L2:
                *buttons &= ~(1 << RETRO_DEVICE_ID_JOYPAD_L2);
                break;
            case RETRO_DEVICE_ID_JOYPAD_R2:
                *buttons &= ~(1 << RETRO_DEVICE_ID_JOYPAD_R2);
                break;
            case RETRO_DEVICE_ID_JOYPAD_L3:
                *buttons &= ~(1 << RETRO_DEVICE_ID_JOYPAD_L3);
                break;
            case RETRO_DEVICE_ID_JOYPAD_R3:
                *buttons &= ~(1 << RETRO_DEVICE_ID_JOYPAD_R3);
                break;
            case RETRO_DEVICE_ID_JOYPAD_SELECT:
                *buttons &= ~(1 << RETRO_DEVICE_ID_JOYPAD_SELECT);
                break;
            case RETRO_DEVICE_ID_JOYPAD_START:
                *buttons &= ~(1 << RETRO_DEVICE_ID_JOYPAD_START);
                break;
            case RARCH_FIRST_CUSTOM_BIND:
                *buttons &= ~(1 << RARCH_FIRST_CUSTOM_BIND);
                break;
            default:
                break;
        }
    }
}

void manic_input_analog_event(unsigned port, unsigned stick_id, float x_value, float y_value) {
    switch (stick_id) {
        case RETRO_DEVICE_INDEX_ANALOG_LEFT:
            manic_axes[port][0] = x_value * 32767.0f;
            manic_axes[port][1] = y_value * 32767.0f;
            break;
        case RETRO_DEVICE_INDEX_ANALOG_RIGHT:
            manic_axes[port][2] = x_value * 32767.0f;
            manic_axes[port][3] = y_value * 32767.0f;
            break;
        default:
            break;
    }
    
}


static void manic_gamecontroller_joypad_poll(void) { }

#endif

#ifdef HAVE_COREMOTION
/* One buzz: a row of taps, which feels like one vibration. */
static bool manic_haptic_play(unsigned motor, uint16_t strength) {
    if (@available(iOS 13.0, *)) {
        float intensity      = (strength / 65535.0f) * (motor == RETRO_RUMBLE_STRONG ? 1.0f : 0.6f);
        float sharpness      = motor == RETRO_RUMBLE_STRONG ? 0.7f : 0.3f;
        NSMutableArray *taps = [[NSMutableArray alloc] init];
        
        for (int64_t at = 0; at < manic_rumble_length(motor); at += MANIC_RUMBLE_TAP) {
            CHHapticEvent *tap = [[CHHapticEvent alloc] initWithEventType:CHHapticEventTypeHapticTransient
                                                               parameters:@[
                [[CHHapticEventParameter alloc] initWithParameterID:CHHapticEventParameterIDHapticIntensity value:intensity],
                [[CHHapticEventParameter alloc] initWithParameterID:CHHapticEventParameterIDHapticSharpness value:sharpness]
                                                               ]
                                                             relativeTime:at / 1000000.0];
            [taps addObject:tap];
        }
        
        @try {
            CHHapticPattern *pattern = [[CHHapticPattern alloc] initWithEvents:taps parameters:@[] error:nil];
            id<CHHapticPatternPlayer> player = pattern ? [manic_haptic.engine createPlayerWithPattern:pattern error:nil] : nil;
            if (player && [player startAtTime:0 error:nil])
                return true;
        } @catch (NSException *exception) {
        }
    }
    return false;
}

/* iOS stopped the engine (a call, another app, 2 minutes without a vibration): the next buzz starts it again. */
static void manic_haptic_stopped(CHHapticEngine *engine) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (engine && engine == manic_haptic.engine)
            manic_haptic.running = false;
    });
}

/* Makes the engine if there's none yet and starts it. Once it runs, it plays the buzz it was started for. */
static void manic_haptic_start(void) {
    if (@available(iOS 13.0, *)) {
        CHHapticEngine *engine = manic_haptic.engine;
        if (manic_haptic.starting || manic_haptic.missing)
            return;
        if (!engine) {
            if (CHHapticEngine.capabilitiesForHardware.supportsHaptics)
                engine = [[CHHapticEngine alloc] initAndReturnError:nil];
            if (!engine) {
                manic_haptic.missing = true;
                return;
            }
            __weak CHHapticEngine *weakEngine = engine;
            engine.playsHapticsOnly    = YES;
            engine.autoShutdownEnabled = YES;
            engine.stoppedHandler      = ^(CHHapticEngineStoppedReason reason) { manic_haptic_stopped(weakEngine); };
            engine.resetHandler        = ^{ manic_haptic_stopped(weakEngine); };
            manic_haptic.engine        = engine;
        }
        manic_haptic.starting = true;
        [engine startWithCompletionHandler:^(NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                int64_t now = cpu_features_get_time_usec();
                if (engine != manic_haptic.engine) /* the game was closed */
                    return;
                manic_haptic.starting = false;
                manic_haptic.running  = !error;
                for (unsigned motor = 0; motor < 2 && manic_haptic.running; motor++) {
                    if (now < manic_rumble.until[motor])
                        manic_haptic_play(motor, manic_rumble.strength[motor]);
                }
            });
        }];
    }
}
#endif

void *manic_gamecontroller_joypad_init(void *data) {
    if (manic_inited)
        return (void*)-1;
    
    manic_inited = true;
    for (unsigned i = 0; i < MAX_USERS; i++) {
        input_autoconfigure_connect("Manic Controller", [NSString stringWithFormat:@"Manic Player %d", i].UTF8String, manic_joypad.ident, i, 0, 0);
    }
    return (void*)-1;
}

static void manic_gamecontroller_joypad_destroy(void) {
    manic_input_set_deinit();
}

static int32_t manic_gamecontroller_joypad_button(unsigned port, uint16_t joykey) {
    if (port >= DEFAULT_MAX_PADS)
        return 0;
    /* Check hat. */
    else if (GET_HAT_DIR(joykey))
        return 0;
    else if (joykey < 32)
        return ((manic_buttons[port] & (1 << joykey)) != 0);
    return 0;
}

static void manic_gamecontroller_joypad_get_buttons(unsigned port, input_bits_t *state) {
    BITS_COPY16_PTR(state, manic_buttons[port]);
}

static int16_t manic_gamecontroller_joypad_axis(unsigned port, uint32_t joyaxis) {
    if (AXIS_NEG_GET(joyaxis) < MAX_MANIC_AXES) {
        int16_t axis = AXIS_NEG_GET(joyaxis);
        int16_t val  = manic_axes[port][axis];
        if (val < 0)
            return val;
    } else if (AXIS_POS_GET(joyaxis) < MAX_MANIC_AXES) {
        int16_t axis = AXIS_POS_GET(joyaxis);
        int16_t val  = manic_axes[port][axis];
        if (val > 0)
            return val;
    }
    return 0;
}

static int16_t manic_gamecontroller_joypad_state(rarch_joypad_info_t *joypad_info,
                                                 const struct retro_keybind *binds,
                                                 unsigned port)
{
   unsigned i;
   int16_t ret                          = 0;
   uint16_t port_idx                    = joypad_info->joy_idx;

   if (port_idx < DEFAULT_MAX_PADS)
   {
      for (i = 0; i < RARCH_FIRST_CUSTOM_BIND; i++)
      {
         /* Auto-binds are per joypad, not per user. */
         const uint64_t joykey  = (binds[i].joykey != NO_BTN)
            ? binds[i].joykey  : joypad_info->auto_binds[i].joykey;
         const uint32_t joyaxis = (binds[i].joyaxis != AXIS_NONE)
            ? binds[i].joyaxis : joypad_info->auto_binds[i].joyaxis;
         if (     (uint16_t)joykey != NO_BTN
               && !GET_HAT_DIR(i)
               && (i < 32)
               && ((manic_buttons[port_idx] & (1 << i)) != 0)
            )
            ret |= ( 1 << i);
         else if (joyaxis != AXIS_NONE &&
               ((float)abs(manic_gamecontroller_joypad_axis(port_idx, joyaxis))
                / 0x8000) > joypad_info->axis_threshold)
            ret |= (1 << i);
      }
   }

   return ret;
}

static bool manic_gamecontroller_joypad_set_rumble(unsigned pad,
                                                   enum retro_rumble_effect type, uint16_t strength) {
    if (!get_enable_rumble()) {
        return false;
    }
    
    if (get_is_libretro_going_to_stop()) {
        return false;
    }
    
#ifdef HAVE_COREMOTION
    if (!manic_rumble_starts(&manic_rumble, type, strength, cpu_features_get_time_usec()))
        return true;
    if (manic_haptic.running && manic_haptic_play(type, strength))
        return true;
    manic_haptic.running = false;
    manic_haptic_start();
    return !manic_haptic.missing;
#else
    return false;
#endif
}

static bool manic_gamecontroller_joypad_query_pad(unsigned pad)
{
    return pad < MAX_USERS;
}

static const char *manic_gamecontroller_joypad_name(unsigned pad)
{
    if (pad < MAX_USERS)
        return "Manic Controller";
    return NULL;
}

input_device_driver_t manic_joypad = {
    manic_gamecontroller_joypad_init,
    manic_gamecontroller_joypad_query_pad,
    manic_gamecontroller_joypad_destroy,
    manic_gamecontroller_joypad_button,
    manic_gamecontroller_joypad_state,
    manic_gamecontroller_joypad_get_buttons,
    manic_gamecontroller_joypad_axis,
    manic_gamecontroller_joypad_poll,
    manic_gamecontroller_joypad_set_rumble,
    NULL,
    NULL,
    NULL,
    manic_gamecontroller_joypad_name,
    "manic",
};
