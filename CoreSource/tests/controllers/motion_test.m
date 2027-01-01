/* Motion sensors: RetroArch's own functions for them (cocoa_input.m; run.sh cuts them out and takes the iOS version checks
 * away), run on stand-ins for Apple's classes: a real DualShock 4, a GameSir Pocket Taco that only says it's one, the phone. */
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <libretro.h>
#include "input/drivers/manic_motion.h"
#define RETRO_SENSOR_USER_VERTICAL_ACCEL 16
#define HAVE_COREMOTION 1

typedef unsigned char BOOL; /* (GNU's Objective-C runtime) */
#define YES ((BOOL)1)
#define NO ((BOOL)0)
#define nil ((id)0)
id class_createInstance(Class cls, size_t extra);
typedef struct { double x, y, z; } XYZ;
@interface Root { Class isa; } + (id)new; @end
@implementation Root + (id)new { return class_createInstance(self, 0); } @end
@interface GCMotion : Root { BOOL active, manual; XYZ acceleration, rotationRate; }
@property (nonatomic) BOOL sensorsActive; @property (nonatomic, readonly) BOOL sensorsRequireManualActivation, hasGravityAndUserAcceleration;
@property (nonatomic) XYZ acceleration, rotationRate; @property (nonatomic, readonly) XYZ gravity, userAcceleration;
@end
@implementation GCMotion
@synthesize sensorsActive = active, acceleration, rotationRate;
- (BOOL)sensorsRequireManualActivation { return YES; }
- (BOOL)hasGravityAndUserAcceleration { return NO; }
- (XYZ)gravity { return acceleration; }
- (XYZ)userAcceleration { XYZ zero = {0}; return zero; }
@end
@interface GCController : Root { long playerIndex; GCMotion *motion; }
@property (nonatomic) long playerIndex; @property (nonatomic, assign) GCMotion *motion;
+ (id)controllers;
@end
/* [GCController controllers], to go through with "for (... in ...)" */
static GCController *list[4]; static unsigned long count;
@interface List : Root @end
struct enumeration { unsigned long state; id *items; unsigned long *mutations; unsigned long extra[5]; };
@implementation List
- (unsigned long)countByEnumeratingWithState:(struct enumeration *)state objects:(id *)objects count:(unsigned long)length {
   static unsigned long never; (void)objects; (void)length;
   if (state->state) return 0;
   state->state = 1; state->items = (id *)list; state->mutations = &never; return count;
}
@end
@implementation GCController
@synthesize playerIndex, motion;
+ (id)controllers { static List *all; if (!all) all = [List new]; return all; }
@end
@interface CMDeviceMotion : Root { XYZ gravity, rotationRate; } @property (nonatomic) XYZ gravity, rotationRate; @property (nonatomic, readonly) XYZ userAcceleration; @end
@implementation CMDeviceMotion @synthesize gravity, rotationRate; - (XYZ)userAcceleration { XYZ zero = {0}; return zero; } @end
@interface CMMotionManager : Root { BOOL active; double interval; CMDeviceMotion *last; }
@property (nonatomic, readonly) BOOL deviceMotionAvailable, deviceMotionActive; @property (nonatomic) double deviceMotionUpdateInterval;
@property (nonatomic, assign) CMDeviceMotion *last; @property (nonatomic, readonly) CMDeviceMotion *deviceMotion;
- (void)startDeviceMotionUpdates; - (void)stopDeviceMotionUpdates;
@end
@implementation CMMotionManager
@synthesize deviceMotionUpdateInterval = interval, last;
- (BOOL)deviceMotionAvailable { return YES; }
- (BOOL)deviceMotionActive { return active; }
- (CMDeviceMotion *)deviceMotion { return active ? last : nil; }
- (void)startDeviceMotionUpdates { active = YES; }
- (void)stopDeviceMotionUpdates { active = NO; }
@end
static CMMotionManager *motionManager;
static int64_t now = 7000000;
int64_t cpu_features_get_time_usec(void) { return now; }

#include "motion.inc"

static int failures;
#define CHECK(ok, ...) do { if (!(ok)) { if (++failures < 12) { printf("FAILED (line %d): ", __LINE__); printf(__VA_ARGS__); printf("\n"); } } } while (0)
static double noise(void) { return (rand() % 41 - 20) / 8192.0; } /* a 16-bit sensor that lies still */
static XYZ xyz(double x, double y, double z) { XYZ v = {x, y, z}; return v; }
static GCController *connect_pad(long player)
{
   GCController *pad = [GCController new]; pad.motion = [GCMotion new]; pad.playerIndex = player; list[count++] = pad; return pad;
}
static bool sensors(unsigned port, bool on, unsigned rate)
{
   bool tilt = cocoa_input_set_sensor_state(NULL, port, on ? RETRO_SENSOR_ACCELEROMETER_ENABLE : RETRO_SENSOR_ACCELEROMETER_DISABLE, rate);
   bool turn = cocoa_input_set_sensor_state(NULL, port, on ? RETRO_SENSOR_GYROSCOPE_ENABLE : RETRO_SENSOR_GYROSCOPE_DISABLE, rate);
   return tilt && turn;
}
/* One frame of a game that aims by turning: the phone turns at `phone`, and lies or is held at 1 g. */
typedef enum { NONE, TACO_ZERO, TACO_FIXED, DUALSHOCK } pad_t;
static void frame(GCController *pad, pad_t kind, double phone, double stick, XYZ *turn, XYZ *tilt)
{
   now += 16667;
   motionManager.last.rotationRate = xyz(phone + noise(), noise(), noise());
   motionManager.last.gravity      = xyz(noise(), -1 + noise(), noise());
   if (kind == TACO_FIXED) pad.motion.acceleration = xyz(0, 0, -1);
   if (kind == DUALSHOCK)
   {
      pad.motion.rotationRate = xyz(stick + noise(), noise(), noise());
      pad.motion.acceleration = xyz(noise(), noise(), -1 + noise());
   }
   *turn = xyz(cocoa_input_get_sensor_input(NULL, 0, RETRO_SENSOR_GYROSCOPE_X), cocoa_input_get_sensor_input(NULL, 0, RETRO_SENSOR_GYROSCOPE_Y),
               cocoa_input_get_sensor_input(NULL, 0, RETRO_SENSOR_GYROSCOPE_Z));
   *tilt = xyz(cocoa_input_get_sensor_input(NULL, 0, RETRO_SENSOR_ACCELEROMETER_X), cocoa_input_get_sensor_input(NULL, 0, RETRO_SENSOR_ACCELEROMETER_Y),
               cocoa_input_get_sensor_input(NULL, 0, RETRO_SENSOR_ACCELEROMETER_Z));
}
#define NEAR(a, b) (fabs((a) - (b)) < 0.02)

int main(void)
{
   XYZ turn, tilt; int i; pad_t kind; GCController *pad;
   motionManager = [CMMotionManager new]; motionManager.last = [CMDeviceMotion new];
   CHECK(sensors(0, true, 60) && motionManager.deviceMotionActive && input_get_sensor_enable(0), "the game switches the sensors on");
   CHECK(NEAR(motionManager.deviceMotionUpdateInterval, 1 / 60.0), "60 times a second");
   for (i = 0; i < 300; i++)
   {
      frame(NULL, NONE, i % 7 - 3, 0, &turn, &tilt);
      CHECK(NEAR(turn.x, i % 7 - 3) && NEAR(tilt.y, -1), "without a controller: the phone (%.2f)", turn.x);
   }
   for (kind = TACO_ZERO; kind <= TACO_FIXED; kind++)
   {
      count = 0; pad = connect_pad(0); pad.motion.sensorsActive = YES;
      for (i = 0; i < 600; i++)
      {
         frame(pad, kind, i % 7 - 3, 0, &turn, &tilt);
         /* (another controller was there just before: a second at most until it's clear that this one's numbers never change) */
         CHECK((kind == TACO_FIXED && i <= 61) || (NEAR(turn.x, i % 7 - 3) && NEAR(tilt.y, -1)), "with a %s that has no sensors, frame %d: %.2f instead of %d", kind == TACO_ZERO ? "Taco" : "controller", i, turn.x, i % 7 - 3);
      }
   }
   count = 0; pad = connect_pad(0); pad.motion.sensorsActive = YES;
   for (i = 0; i < 600; i++)
   {
      frame(pad, DUALSHOCK, 5, i < 300 ? 0 : 2, &turn, &tilt); /* lies still for 5 seconds, then turns */
      CHECK(i == 0 || (NEAR(turn.x, i < 300 ? 0 : 2) && NEAR(tilt.z, -1)), "a real DualShock 4, frame %d: %.2f", i, turn.x);
   }
   now += 600000000; /* 10 minutes of pause */
   for (i = 0; i < 60; i++)
   {
      frame(pad, DUALSHOCK, 5, 1, &turn, &tilt);
      CHECK(NEAR(turn.x, 1), "after a pause, frame %d: %.2f", i, turn.x);
   }
   count = 0; pad = connect_pad(0); pad.motion.sensorsActive = YES;
   for (i = 0; i < 300; i++)
   {
      frame(pad, TACO_ZERO, 3, 0, &turn, &tilt);
      CHECK(i <= 61 || NEAR(turn.x, 3), "a Taco after a DualShock 4, frame %d: %.2f", i, turn.x);
   }
   CHECK(cocoa_input_get_sensor_input(NULL, 1, RETRO_SENSOR_GYROSCOPE_X) == 0, "player 2 doesn't get the phone's sensors");
#ifndef BEFORE
   manic_motion_stop();
   CHECK(!motionManager.deviceMotionActive && !pad.motion.sensorsActive && !input_get_sensor_enable(0), "the sensors stay on after the game");
#endif
   sensors(0, true, 0);
   CHECK(pad.motion.sensorsActive, "the controller's are on too");
   CHECK(motionManager.deviceMotionUpdateInterval > 0 && motionManager.deviceMotionUpdateInterval < 0.1, "a game that names no rate: every %.3f s", motionManager.deviceMotionUpdateInterval);
   sensors(0, false, 60);
   CHECK(!motionManager.deviceMotionActive && !pad.motion.sensorsActive, "off again");
   CHECK(!input_get_sensor_enable(0), "the app still thinks that they're on");
   printf(failures ? "%d FAILED\n" : "OK\n", failures);
   return failures != 0;
}
