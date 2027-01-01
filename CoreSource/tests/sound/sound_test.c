/* The app's sound driver as it is (audio/drivers/coreaudio.c) with a stand-in for iOS that plays in real time on its own
 * thread, and audio_driver.c's audio_driver_start (run.sh takes it from there). What it checks is in run.sh. */
#include <math.h>
#include <pthread.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <time.h>
#include <unistd.h>

#include "fake_ios.h"
#include "audio/audio_driver.h"
#include "msg_hash.h"
#include "verbosity.h"

extern audio_driver_t audio_coreaudio;

/* ---- iOS ---- */
#define RATE 48000
#define CHUNK 1024
struct fake_unit
{
   AudioStreamBasicDescription format;
   AURenderCallbackStruct render;
   bool ready, running;
};
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER; /* held during a callback: a stop waits for it, as on iOS */
static struct fake_unit *unit;
static bool taken;        /* iOS stopped the sound without a word: the unit thinks it runs, nothing is asked for */
static bool start_fails, done;
static unsigned starts, stops, gaps, callbacks;
static float expected;    /* the next sample: the test writes 0, 1, 2, ... */

static double now(void)
{
   struct timespec t;
   clock_gettime(CLOCK_MONOTONIC, &t);
   return t.tv_sec + t.tv_nsec / 1e9;
}
static void nap(double seconds) { if (seconds > 0) usleep((useconds_t)(seconds * 1e6)); }

static void *play(void *nothing)
{
   double next = now();
   (void)nothing;
   for (;;)
   {
      static float out[CHUNK * 2];
      next += (double)CHUNK / RATE;
      nap(next - now());
      pthread_mutex_lock(&lock);
      if (done) { pthread_mutex_unlock(&lock); return NULL; }
      if (unit && unit->ready && unit->running && !taken)
      {
         AudioUnitRenderActionFlags flags = 0;
         AudioTimeStamp time = { 0 };
         AudioBufferList list = { 1, { { 2, sizeof(out), out } } };
         unsigned i;
         unit->render.inputProc(unit->render.inputProcRefCon, &flags, &time, 0, CHUNK, &list);
         callbacks++;
         if (!(flags & kAudioUnitRenderAction_OutputIsSilence))
            for (i = 0; i < CHUNK; i++)
            {
               if (out[i * 2] != expected || out[i * 2 + 1] != -expected) gaps++;
               expected = out[i * 2] + 1;
            }
      }
      pthread_mutex_unlock(&lock);
   }
}
AudioComponent AudioComponentFindNext(AudioComponent after, const AudioComponentDescription *what)
{
   (void)after; (void)what;
   return (AudioComponent)&unit;
}
OSStatus AudioComponentInstanceNew(AudioComponent component, AudioComponentInstance *result)
{
   (void)component;
   pthread_mutex_lock(&lock);
   *result = unit = calloc(1, sizeof(**result));
   pthread_mutex_unlock(&lock);
   return noErr;
}
OSStatus AudioComponentInstanceDispose(AudioComponentInstance one)
{
   pthread_mutex_lock(&lock);
   unit = NULL;
   pthread_mutex_unlock(&lock);
   free(one);
   return noErr;
}
OSStatus AudioUnitSetProperty(AudioUnit one, UInt32 id, UInt32 scope, UInt32 bus, const void *data, UInt32 size)
{
   (void)scope; (void)bus; (void)size;
   if (id == kAudioUnitProperty_StreamFormat) one->format = *(const AudioStreamBasicDescription*)data;
   else if (id == kAudioUnitProperty_SetRenderCallback) one->render = *(const AURenderCallbackStruct*)data;
   else abort();
   return noErr;
}
OSStatus AudioUnitGetProperty(AudioUnit one, UInt32 id, UInt32 scope, UInt32 bus, void *data, UInt32 *size)
{
   (void)id; (void)scope; (void)bus; (void)size;
   *(AudioStreamBasicDescription*)data = one->format;
   return noErr;
}
OSStatus AudioUnitInitialize(AudioUnit one)
{
   pthread_mutex_lock(&lock);
   one->ready = true;
   pthread_mutex_unlock(&lock);
   return noErr;
}
OSStatus AudioOutputUnitStart(AudioUnit one)
{
   OSStatus result = noErr;
   pthread_mutex_lock(&lock);
   starts++;
   if (start_fails) result = 561015905; /* '!pla', a call */
   else if (!one->running)              /* started while it thinks it runs: nothing happens */
   {
      one->running = true;
      taken        = false;
   }
   pthread_mutex_unlock(&lock);
   return result;
}
OSStatus AudioOutputUnitStop(AudioUnit one)
{
   pthread_mutex_lock(&lock);
   stops++;
   one->running = false;
   pthread_mutex_unlock(&lock);
   return noErr;
}

/* ---- RetroArch ---- */
static unsigned warnings;
retro_time_t cpu_features_get_time_usec(void) { return (retro_time_t)(now() * 1e6); }
void manic_timing_audio_underrun(unsigned missing_frames) { (void)missing_frames; }
void RARCH_LOG(const char *text, ...) { if (getenv("SHOW")) printf("      log %s", text); }
void RARCH_WARN(const char *text, ...) { warnings++; if (getenv("SHOW")) printf("      warning %s", text); }
void RARCH_ERR(const char *text, ...) { if (getenv("SHOW")) printf("      error %s", text); }

/* ---- the tests ---- */
static unsigned bad;
#define CHECK(what, ...) do { if (!(what)) { printf("FAIL (line %d): ", __LINE__); printf(__VA_ARGS__); printf("\n"); bad++; } } while (0)

static float counter;
static void *open_sound(void)
{
   unsigned rate = 0;
   void *sound;
   pthread_mutex_lock(&lock);
   taken = start_fails = false;
   starts = stops = gaps = callbacks = 0;
   expected = 0;
   pthread_mutex_unlock(&lock);
   counter = 0;
   warnings = 0;
   sound = audio_coreaudio.init(NULL, RATE, 200, 0, &rate); /* 200 ms, as in the app */
   CHECK(sound && rate == RATE, "the driver doesn't start (%u Hz)", rate);
   return sound;
}
/* one frame of a game's sound; returns how long the game waited for it. What isn't taken isn't counted, so that every
 * gap in what's played is the driver's. */
static double frame(void *sound, size_t *written)
{
   float out[800 * 2];
   double start;
   ssize_t got;
   unsigned i;
   for (i = 0; i < 800; i++)
   {
      out[i * 2]     = counter + i;
      out[i * 2 + 1] = -(counter + i);
   }
   start = now();
   got   = audio_coreaudio.write(sound, out, sizeof(out));
   CHECK(got >= 0 && got <= (ssize_t)sizeof(out) && got % 8 == 0, "write returned %zd", got);
   counter += got / 8;
   if (written) *written = got;
   return now() - start;
}
/* `seconds` of a game at 60 fps; returns the longest wait */
static double game(void *sound, double seconds, double *total)
{
   double until = now() + seconds, next = now(), longest = 0, sum = 0;
   while (now() < until)
   {
      double wait = frame(sound, NULL);
      sum += wait;
      if (wait > longest) longest = wait;
      next += 1.0 / 60;
      nap(next - now());
      if (next < now()) next = now();
   }
   if (total) *total = sum;
   return longest;
}
static unsigned get(unsigned *what)
{
   unsigned value;
   pthread_mutex_lock(&lock);
   value = *what;
   pthread_mutex_unlock(&lock);
   return value;
}
static void take(bool on, bool fails)
{
   pthread_mutex_lock(&lock);
   if (on) taken = true;
   start_fails = fails;
   pthread_mutex_unlock(&lock);
}

static void normal(void)
{
   void *sound = open_sound();
   double longest = game(sound, 1.2, NULL);
   printf("   normal playing: the longest wait is %.0f ms, %u gaps\n", longest * 1000, get(&gaps));
   CHECK(longest < 0.08, "waits too long");
   CHECK(get(&gaps) == 0 && warnings == 0, "%u gaps, %u warnings", get(&gaps), warnings);
   CHECK(get(&callbacks) > 40, "only %u callbacks", get(&callbacks));
   /* a game that's as fast as it can be is held to the sound's speed (how the app keeps the pace), and that isn't
    * taken for a stop */
   {
      double start = now();
      unsigned frames = 0;
      while (now() - start < 1.0)
      {
         frame(sound, NULL);
         frames++;
      }
      printf("   without a pace of its own: %u frames in a second\n", frames);
      CHECK(frames >= 56 && frames <= 78, "%u frames in a second", frames); /* 60 and what the buffer takes, 12 */
      CHECK(warnings == 0 && get(&gaps) == 0, "%u warnings, %u gaps", warnings, get(&gaps));
   }
   audio_coreaudio.free(sound);
}

static void stopped_by_ios(void)
{
   void *sound = open_sound();
   double longest, sum;
   unsigned before;
   game(sound, 0.5, NULL);
   /* it works again as soon as it's started again */
   take(true, false);
   longest = game(sound, 1.0, &sum);
   printf("   iOS stops the sound, a new start works: waited %.0f ms in all\n", sum * 1000);
   CHECK(longest < 0.45 && sum < 0.6, "waits %.0f ms, %.0f ms in all", longest * 1000, sum * 1000);
   CHECK(warnings == 1, "%u warnings", warnings);
   before = get(&callbacks);
   game(sound, 0.3, NULL);
   CHECK(get(&callbacks) > before + 8, "the sound doesn't play again");
   CHECK(get(&gaps) == 0, "%u gaps in what's played", get(&gaps));
   /* a call: every start fails for a while */
   take(true, true);
   before  = get(&starts);
   longest = game(sound, 2.2, &sum);
   printf("   a call (no start works): waited %.0f ms in 2.2 s, tried %u times\n", sum * 1000, get(&starts) - before);
   CHECK(sum < 0.45, "waits %.0f ms in all", sum * 1000);
   CHECK(get(&starts) - before >= 2 && get(&starts) - before <= 4, "tried %u times", get(&starts) - before);
   CHECK(warnings == 2, "%u warnings", warnings);
   take(false, false); /* the call is over: back within a second, without the app's help */
   before = get(&callbacks);
   game(sound, 1.3, NULL);
   CHECK(get(&callbacks) > before + 8, "the sound doesn't come back after the call");
   longest = game(sound, 0.4, NULL);
   CHECK(longest < 0.08, "waits %.0f ms after it", longest * 1000);
   CHECK(get(&gaps) == 0, "%u gaps in what's played", get(&gaps));
   /* closed while it's stopped */
   take(true, true);
   game(sound, 0.7, NULL);
   audio_coreaudio.free(sound);
}

static void stop_and_start(void)
{
   void *sound = open_sound();
   size_t written;
   double wait;
   game(sound, 0.4, NULL);
   CHECK(audio_coreaudio.stop(sound) && !audio_coreaudio.alive(sound), "it can't be stopped");
   wait = frame(sound, &written);
   CHECK(wait < 0.05 && written == 0, "a stopped driver waits %.0f ms, takes %zu", wait * 1000, written);
   take(false, true);
   CHECK(!audio_coreaudio.start(sound, false) && !audio_coreaudio.alive(sound), "a start that fails counts as one that works");
   CHECK(frame(sound, NULL) < 0.05, "waits after a start that failed");
   take(false, false);
   CHECK(audio_coreaudio.start(sound, false) && audio_coreaudio.alive(sound), "it can't be started");
   CHECK(audio_coreaudio.start(sound, false) && audio_coreaudio.alive(sound), "a second start fails"); /* resume does that */
   CHECK(game(sound, 0.4, NULL) < 0.08, "waits after a start");
   CHECK(warnings == 0 && get(&gaps) == 0, "%u warnings, %u gaps", warnings, get(&gaps));
   /* fast forward with sound: never waits, also when iOS stopped it */
   audio_coreaudio.set_nonblock_state(sound, true);
   CHECK(game(sound, 0.3, NULL) < 0.05, "waits in fast forward");
   take(true, false);
   CHECK(game(sound, 0.5, NULL) < 0.05, "waits in fast forward when iOS stopped the sound");
   audio_coreaudio.set_nonblock_state(sound, false);
   game(sound, 0.6, NULL);
   {
      unsigned before = get(&callbacks);
      game(sound, 0.3, NULL);
      CHECK(get(&callbacks) > before + 8, "silent after fast forward");
   }
   /* resume's start when iOS stopped it and the unit knows */
   take(true, false);
   audio_coreaudio.stop(sound);
   audio_coreaudio.start(sound, false);
   CHECK(game(sound, 0.4, NULL) < 0.08, "waits after resume");
   audio_coreaudio.free(sound);
}

/* ---- audio_driver.c's audio_driver_start ---- */
static audio_driver_state_t audio_driver_st;
static bool manic_start_failed;
static bool start_works;
static bool start_it(void *data, bool is_shutdown) { (void)data; (void)is_shutdown; return start_works; }
const char *msg_hash_to_str(enum msg_hash_enums msg) { (void)msg; return "a start failed"; }
#undef RARCH_DBG
#define RARCH_DBG(...) ((void)0)
#ifndef NO_START_TEST
#include "audio_start.inc"

static void start_after_a_failure(void)
{
   static audio_driver_t driver;
#define ON (audio_driver_st.flags & AUDIO_FLAG_ACTIVE)
   driver.start = start_it;
   driver.ident = "test";
   CHECK(!audio_driver_start(false), "starts without a driver");
   audio_driver_st.current_audio      = &driver;
   audio_driver_st.context_audio_data = &driver;
   audio_driver_st.flags              = AUDIO_FLAG_ACTIVE | AUDIO_FLAG_USE_FLOAT;
   start_works = true;
   CHECK(audio_driver_start(false) && ON, "a start that works switches the sound off");
   start_works = false;
   CHECK(!audio_driver_start(false) && !ON, "a start that fails leaves the sound on");
   CHECK(!audio_driver_start(false) && !ON, "the second one too");
   start_works = true;
   CHECK(audio_driver_start(false) && ON, "the sound stays off after a start that works");
   CHECK(audio_driver_st.flags == (AUDIO_FLAG_ACTIVE | AUDIO_FLAG_USE_FLOAT), "the other flags changed");
   audio_driver_st.flags = 0; /* sound that's off for another reason stays off */
   CHECK(audio_driver_start(false) && !ON, "a start switches sound on that is off");
   start_works = false;
   audio_driver_start(false);
   start_works = true;
   CHECK(audio_driver_start(false) && !ON, "a start after a failure switches sound on that was off");
}
#endif

static void too_long(int signal)
{
   static const char text[] = "HANGS\n";
   (void)signal;
   if (write(1, text, sizeof(text) - 1) < 0) _exit(4);
   _exit(3);
}

int main(int argc, char **argv)
{
   pthread_t thread;
   signal(SIGALRM, too_long);
   setvbuf(stdout, NULL, _IOLBF, 0);
   alarm(60);
   pthread_create(&thread, NULL, play, NULL);
   if (argc > 1 && !strcmp(argv[1], "stopped"))
   {  /* for the code before: how long 5 frames take once the sound is stopped */
      void *sound = open_sound();
      unsigned i;
      game(sound, 0.4, NULL);
      take(true, true);
      game(sound, 0.35, NULL);
      for (i = 0; i < 5; i++) printf("%.0f ms\n", frame(sound, NULL) * 1000);
      audio_coreaudio.free(sound);
      return 0;
   }
   normal();
   stopped_by_ios();
   stop_and_start();
#ifndef NO_START_TEST
   start_after_a_failure();
#endif
   pthread_mutex_lock(&lock);
   done = true;
   pthread_mutex_unlock(&lock);
   pthread_join(thread, NULL);
   printf(bad ? "%u checks FAILED\n" : "all fine\n", bad);
   return bad ? 1 : 0;
}
