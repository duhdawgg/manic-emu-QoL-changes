/* The app's microphone code as it is (audio/microphone_driver.c and coreaudio_mic.m, whose few Objective-C calls run.sh
 * turns into C), on a stand-in for iOS in simulated time. What it checks is in run.sh. */
#include <math.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <unistd.h>

#include "fake_ios.h"
#include "audio/microphone_driver.h"
#include "audio/audio_resampler.h"
#include "configuration.h"
#include "list_special.h"
#include "runloop.h"

/* ---- iOS ---- */
struct fake_unit
{
   AudioStreamBasicDescription format;
   AURenderCallbackStruct input;
   bool input_on, ready, running;
};
static struct
{
   const char *category;
   AVAudioSessionCategoryOptions options;
   double rate;             /* the microphone's */
   bool any_rate;           /* gives the rate the app prefers */
   bool taken;              /* iOS took the sound away without a word: the units think they run, nothing comes */
   bool start_fails, category_fails, rate_fails, init_fails;
   unsigned chunk;          /* frames per callback */
   struct fake_unit *unit;  /* the one there is */
   unsigned units, starts, stops;
   double now, next;        /* microseconds */
   uint64_t frames;         /* recorded so far */
} ios;

static double tone(uint64_t frame) { return 12000.0 * sin(2.0 * M_PI * 440.0 * (double)frame / ios.rate); }

bool ios_set_category(const char *category, AVAudioSessionCategoryOptions options, NSError **error)
{
   static NSError no = { -50 };
   if (ios.category_fails)
   {
      if (error) *error = &no;
      return false;
   }
   ios.category = category;
   ios.options  = options;
   return true;
}
bool ios_set_rate(double rate, NSError **error)
{
   static NSError no = { -50 };
   if (ios.rate_fails)
   {
      *error = &no;
      return false;
   }
   if (ios.any_rate) ios.rate = rate;
   return true;
}
double ios_rate(void) { return ios.rate; }
bool ios_category_is(const char *category) { return !strcmp(ios.category, category); }
const char *ios_error_text(NSError *error) { return error ? "no" : "nothing"; }

AudioComponent AudioComponentFindNext(AudioComponent after, const AudioComponentDescription *what)
{
   (void)after; (void)what;
   return (AudioComponent)&ios;
}
OSStatus AudioComponentInstanceNew(AudioComponent component, AudioComponentInstance *unit)
{
   (void)component;
   *unit = ios.unit = calloc(1, sizeof(**unit));
   ios.units++;
   return noErr;
}
OSStatus AudioComponentInstanceDispose(AudioComponentInstance unit)
{
   if (unit == ios.unit) ios.unit = NULL;
   ios.units--;
   free(unit);
   return noErr;
}
OSStatus AudioUnitSetProperty(AudioUnit unit, UInt32 id, UInt32 scope, UInt32 bus, const void *data, UInt32 size)
{
   (void)scope; (void)size;
   if (bus != 1) abort(); /* the microphone's side */
   if (id == kAudioOutputUnitProperty_EnableIO) unit->input_on = *(const UInt32*)data != 0;
   else if (id == kAudioUnitProperty_StreamFormat) unit->format = *(const AudioStreamBasicDescription*)data;
   else if (id == kAudioOutputUnitProperty_SetInputCallback) unit->input = *(const AURenderCallbackStruct*)data;
   else abort();
   return noErr;
}
OSStatus AudioUnitInitialize(AudioUnit unit)
{
   if (ios.init_fails) return -10875;
   unit->ready = true;
   return noErr;
}
OSStatus AudioUnitUninitialize(AudioUnit unit)
{
   if (unit->running) abort(); /* stop it first */
   unit->ready = false;
   return noErr;
}
OSStatus AudioOutputUnitStart(AudioUnit unit)
{
   ios.starts++;
   if (ios.start_fails) return 561015905; /* '!pla' */
   if (!unit->ready) return -10867;
   ios.taken     = false;
   unit->running = true;
   return noErr;
}
OSStatus AudioOutputUnitStop(AudioUnit unit)
{
   ios.stops++;
   unit->running = false;
   return noErr;
}
OSStatus AudioUnitRender(AudioUnit unit, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *time, UInt32 bus,
      UInt32 frames, AudioBufferList *data)
{
   int16_t *out = data->mBuffers[0].mData;
   UInt32 i;
   (void)flags; (void)time; (void)bus;
   if (!ios_category_is("PlayAndRecord")) return -50;
   if (data->mBuffers[0].mDataByteSize != frames * unit->format.mBytesPerFrame) abort();
   for (i = 0; i < frames; i++) out[i] = (int16_t)lrint(tone(ios.frames + i));
   return noErr;
}
/* lets time pass, with the microphone's callbacks that come meanwhile */
static void pass(double us)
{
   double until = ios.now + us;
   while (ios.next <= until)
   {
      AudioUnitRenderActionFlags flags = 0;
      AudioTimeStamp time = { 0 };
      ios.now   = ios.next;
      ios.next += ios.chunk * 1000000.0 / ios.rate;
      if (ios.unit && ios.unit->ready && ios.unit->running && ios.unit->input_on && !ios.taken)
         ios.unit->input.inputProc(ios.unit->input.inputProcRefCon, &flags, &time, 1, ios.chunk, NULL);
      ios.frames += ios.chunk; /* the sound goes by, heard or not */
   }
   ios.now = until;
}

/* ---- RetroArch ---- */
static settings_t settings;
static runloop_state_t runloop;
static unsigned errors, lines;
settings_t *config_get_ptr(void) { return &settings; }
runloop_state_t *runloop_state_get_ptr(void) { return &runloop; }
uint32_t runloop_get_flags(void) { return runloop.flags; }
bool state_manager_frame_is_reversed(void) { return false; }
bool verbosity_is_enabled(void) { return false; }
int driver_find_index(const char *label, const char *name) { (void)label; (void)name; return 0; }
const char *char_list_new_special(enum string_list_type type, void *data) { (void)type; (void)data; return NULL; }
retro_time_t cpu_features_get_time_usec(void) { return (retro_time_t)ios.now + 1000000; }
uint64_t cpu_features_get(void) { return 0; }
static void say(const char *kind, const char *text, va_list list)
{
   if (!getenv("SHOW")) return;
   printf("      %s ", kind);
   vprintf(text, list);
}
#define SAY(name, kind, count) \
   void name(const char *text, ...) { va_list list; va_start(list, text); say(kind, text, list); va_end(list); count; lines++; }
SAY(RARCH_LOG, "log", (void)0)
SAY(RARCH_DBG, "debug", (void)0)
SAY(RARCH_WARN, "warning", (void)0)
SAY(RARCH_ERR, "error", errors++)
void RARCH_LOG_OUTPUT(const char *text, ...) { (void)text; }

/* (the resamplers' own settings, which aren't used here) */
int config_userdata_get_float(void *u, const char *k, float *v, float d) { (void)u; (void)k; *v = d; return 0; }
int config_userdata_get_int(void *u, const char *k, int *v, int d) { (void)u; (void)k; *v = d; return 0; }
int config_userdata_get_float_array(void *u, const char *k, float **v, unsigned *n, const float *d, unsigned c)
{ (void)u; (void)k; (void)v; (void)n; (void)d; (void)c; return 0; }
int config_userdata_get_int_array(void *u, const char *k, int **v, unsigned *n, const int *d, unsigned c)
{ (void)u; (void)k; (void)v; (void)n; (void)d; (void)c; return 0; }
int config_userdata_get_string(void *u, const char *k, char **v, const char *d) { (void)u; (void)k; (void)v; (void)d; return 0; }
void config_userdata_free(void *p) { (void)p; }

/* ---- the tests ---- */
static unsigned bad;
#define CHECK(what, ...) do { if (!(what)) { printf("FAIL (line %d): ", __LINE__); printf(__VA_ARGS__); printf("\n"); bad++; } } while (0)

/* Real time goes on while the code waits for the microphone (build 374's does, in a loop) */
static double waited;
static int (*real_read)(void *, void *, void *, size_t);
static int read_and_time(void *driver, void *mic, void *out, size_t size)
{
   int got = real_read(driver, mic, out, size);
   if (got == 0)
   {
      pass(50);
      waited += 50;
   }
   return got;
}

static retro_microphone_t *open_mic(unsigned rate, double phone_rate, unsigned chunk, bool on)
{
   retro_microphone_params_t want = { rate };
   retro_microphone_t *mic;
   memset(&ios, 0, sizeof(ios));
   ios.category = "Playback";
   ios.rate     = phone_rate;
   ios.chunk    = chunk;
   ios.next     = chunk * 1000000.0 / phone_rate;
   runloop.flags = 0;
   errors = lines = 0;
   waited = 0;
   settings.bools.microphone_enable             = true;
   settings.uints.microphone_latency            = 64;  /* config.def.h */
   settings.uints.microphone_sample_rate        = 48000;
   settings.uints.microphone_resampler_quality  = RESAMPLER_QUALITY_DONTCARE;
   CHECK(microphone_driver_init_internal(&settings), "the driver doesn't start");
   mic = microphone_driver_open_mic(&want);
   CHECK(mic, "the microphone doesn't open");
   if (mic && on)
      CHECK(microphone_driver_set_mic_state(mic, true), "the microphone doesn't go on");
   return mic;
}
static void close_mic(retro_microphone_t *mic)
{
   microphone_driver_close_mic(mic);
   CHECK(ios.units == 0, "%u sound units left open", ios.units);
   CHECK(ios_category_is("Playback"), "the sound session stays at %s", ios.category);
   microphone_driver_deinit(false);
}

/* the DS core: 735 samples per frame into an empty buffer, whatever is returned */
#define DS_FRAME (1000000.0 / 59.8261)
static int16_t sound[1 << 23];
static size_t sound_length;
static int ds_frame(retro_microphone_t *mic)
{
   int got;
   memset(sound + sound_length, 0, 735 * sizeof(*sound));
   got = microphone_driver_read(mic, sound + sound_length, 735);
   sound_length += 735;
   pass(DS_FRAME);
   return got;
}
/* breaks in the tone: places where it isn't the sine it should be (a sine's next sample follows from the last two) */
static unsigned breaks(const int16_t *s, size_t n, double rate)
{
   double k = 2.0 * cos(2.0 * M_PI * 440.0 / rate);
   unsigned count = 0;
   size_t i, last = 0;
   for (i = 2; i < n; i++)
      if (fabs(s[i] - (k * s[i - 1] - s[i - 2])) > 40.0 && (i - last > 64 || !last))
      {
         count++;
         last = i;
      }
   return count;
}

static void ds(double phone_rate, unsigned chunk)
{
   retro_microphone_t *mic = open_mic(44100, phone_rate, chunk, true);
   unsigned frame, short_frames = 0, seconds = 60, at;
   sound_length = 0;
   for (frame = 0; frame < seconds * 60; frame++)
      if (ds_frame(mic) != 735 && frame >= 30)
         short_frames++;
   at = breaks(sound + 30 * 735, sound_length - 30 * 735, 44100);
   printf("   DS, microphone at %.0f Hz, %u at a time: %u frames came up short in %u s, %u breaks in the sound, "
         "the game waited %.1f ms\n", phone_rate, chunk, short_frames, seconds, at, waited / 1000);
   CHECK(short_frames == 0, "frames without enough sound");
   /* the microphone gives a little more than the DS takes (59.83 frames a second), so now and then some is left out */
   CHECK(at <= seconds / 4, "too many breaks");
   CHECK(waited < 100000, "the game waits for the microphone");
   CHECK(errors == 0, "%u errors in the log", errors);
   close_mic(mic);
}

/* the 3DS core: as much as should have come since the last time, and it goes by what's returned */
static void n3ds(double phone_rate, unsigned chunk)
{
   retro_microphone_t *mic = open_mic(48000, phone_rate, chunk, true);
   double start = ios.now;
   int64_t taken = 0;
   unsigned frame, late = 0, at;
   sound_length = 0;
   for (frame = 0; frame < 60 * 60; frame++)
   {
      int64_t want = (int64_t)((ios.now - start) * 48000 / 1000000) - taken;
      int got;
      pass(1000000.0 / 59.8261);
      if (want <= 0) continue;
      if (want > 4096) want = 4096;
      got = microphone_driver_read(mic, sound + sound_length, want);
      CHECK(got >= 0 && got <= want, "returned %d of %d", got, (int)want);
      taken        += got;
      sound_length += got;
      if (want - got > 2048) late++;
   }
   at = breaks(sound + 4096, sound_length - 4096, 48000);
   printf("   3DS, microphone at %.0f Hz, %u at a time: %.1f s of sound in 60 s, %u breaks\n", phone_rate, chunk,
         sound_length / 48000.0, at);
   CHECK(sound_length > 59 * 48000, "too little sound");
   CHECK(late < 10 && at <= 2, "%u times more than 2048 samples behind, %u breaks", late, at);
   close_mic(mic);
}

static void taken_away(void)
{
   retro_microphone_t *mic = open_mic(48000, 48000, 1024, true);
   int16_t out[1536];
   unsigned i, silent = 0;
   int got = 0;
   pass(100000);
   got = microphone_driver_read(mic, out, 1536);
   CHECK(got == 1536, "got %d at first", got);
   ios.taken = true; /* a call */
   lines = 0;
   alarm(5);         /* the old code never comes back from here */
   for (i = 0; i < 600; i++)
   {
      unsigned n;
      memset(out, 0x55, sizeof(out));
      got = microphone_driver_read(mic, out, 800);
      for (n = got > 0 ? got : 0; n < 800; n++)
         if (out[n]) { CHECK(0, "sample %u wasn't cleared", n); break; }
      if (got == 800 && !out[0] && !out[799]) silent++;
      pass(DS_FRAME);
   }
   alarm(0);
   printf("   iOS takes the microphone: every read returns, %u of 600 as silence, %u log lines\n", silent, lines);
   CHECK(silent > 570, "the game doesn't get silence");
   CHECK(lines < 5, "%u log lines", lines);
   ios.starts = 0;
   microphone_driver_start(); /* what the end of the call and resume do */
   CHECK(ios.starts == 1 && ios_category_is("PlayAndRecord"), "it isn't started again");
   pass(100000);
   got = microphone_driver_read(mic, out, 800);
   CHECK(got == 800 && (out[0] || out[1]), "no sound after the call (%d)", got);
   close_mic(mic);
}

static void background(void)
{
   retro_microphone_t *mic = open_mic(44100, 48000, 1024, true);
   int16_t out[735];
   unsigned i, heard = 0;
   AVAudioSessionCategoryOptions all = AVAudioSessionCategoryOptionMixWithOthers | AVAudioSessionCategoryOptionAllowBluetoothA2DP
         | AVAudioSessionCategoryOptionAllowAirPlay | AVAudioSessionCategoryOptionDefaultToSpeaker;
   CHECK(ios.options == all, "the session's options are 0x%lx, not 0x%lx", ios.options, all);
   pass(100000);
   ios_set_category("Playback", AVAudioSessionCategoryOptionMixWithOthers, NULL); /* QoLKeepAlive */
   errors = 0;
   alarm(5);
   for (i = 0; i < 300; i++) { microphone_driver_read(mic, out, 735); pass(DS_FRAME); }
   alarm(0);
   CHECK(errors == 1, "%u errors in the log for 5 s without a microphone", errors);
   microphone_driver_start(); /* resume */
   CHECK(ios_category_is("PlayAndRecord") && ios.options == all, "the session is %s, 0x%lx", ios.category, ios.options);
   for (i = 0; i < 60; i++)
   {
      if (microphone_driver_read(mic, out, 735) == 735 && (out[100] || out[101])) heard++;
      pass(DS_FRAME);
   }
   printf("   back from the background: sound in %u of 60 frames\n", heard);
   CHECK(heard >= 55, "the microphone stays silent");
   close_mic(mic);
}

static void call_goes_on(void)
{
   retro_microphone_t *mic = open_mic(44100, 48000, 1024, true);
   int16_t out[735];
   unsigned i;
   ios_set_category("Ambient", 0, NULL);
   ios.start_fails = true;
   microphone_driver_start();
   errors = 0;
   for (i = 0; i < 100; i++) CHECK(microphone_driver_read(mic, out, 735) == 735 && !out[0] && !out[734], "no silence");
   CHECK(errors == 1, "%u errors in the log, not 1", errors);
   ios.start_fails = false;
   microphone_driver_start();
   pass(200000);
   CHECK(microphone_driver_read(mic, out, 735) == 735 && (out[100] || out[101]), "no sound after the call");
   /* the same with a category that can't be set */
   ios_set_category("Ambient", 0, NULL);
   ios.category_fails = true;
   microphone_driver_start();
   CHECK(microphone_driver_read(mic, out, 735) == 735 && !out[0], "no silence");
   ios.category_fails = false;
   microphone_driver_start();
   pass(200000);
   CHECK(microphone_driver_read(mic, out, 735) == 735 && (out[100] || out[101]), "no sound after the category came back");
   close_mic(mic);
}

static void switched_off(void)
{
   retro_microphone_t *mic = open_mic(44100, 48000, 1024, false);
   int16_t out[735];
   CHECK(ios.unit && !ios.unit->running, "a microphone that the core hasn't switched on is on");
   microphone_driver_start();
   CHECK(ios.unit && !ios.unit->running, "resume switches it on");
   CHECK(microphone_driver_read(mic, out, 735) == 735 && !out[0], "no silence");
   microphone_driver_set_mic_state(mic, true);
   CHECK(ios.unit->running, "the core can't switch it on");
   microphone_driver_stop();
   CHECK(!ios.unit->running, "the driver can't stop it");
   microphone_driver_start();
   CHECK(ios.unit->running, "the driver doesn't start it again");
   microphone_driver_set_mic_state(mic, false);
   microphone_driver_start();
   CHECK(!ios.unit->running, "resume switches it on after the core switched it off");
   close_mic(mic);
}

static void paused(void)
{
   retro_microphone_t *mic = open_mic(48000, 48000, 1024, true);
   int16_t out[4096];
   int got;
   lines = 0;
   pass(60 * 1000000.0); /* the menu is open for a minute, nothing reads */
   CHECK(lines == 0, "%u log lines for a minute's pause", lines);
   got = microphone_driver_read(mic, out, 4096);
   printf("   after a minute's pause: %d samples, %u breaks\n", got, got > 2 ? breaks(out, got, 48000) : 0);
   CHECK(got > 2000 && breaks(out, got, 48000) == 0, "the kept sound is damaged");
   /* callbacks bigger than the buffer */
   ios.chunk = 20000;
   pass(2000000);
   got = microphone_driver_read(mic, out, 4096);
   CHECK(got > 0, "nothing after big callbacks");
   CHECK(microphone_driver_read(mic, out, 40000) == -1, "a request that can't fit isn't refused");
   /* fast forward and a paused core */
   runloop.flags = RUNLOOP_FLAG_FASTMOTION;
   CHECK(microphone_driver_read(mic, out, 800) == 800 && !out[0] && !out[799], "no silence in fast forward");
   runloop.flags = RUNLOOP_FLAG_PAUSED;
   CHECK(microphone_driver_read(mic, out, 800) >= 0, "an error while paused");
   runloop.flags = 0;
   close_mic(mic);
}

static void fails_to_open(void)
{
   retro_microphone_params_t want = { 44100 };
   unsigned i;
   for (i = 0; i < 4; i++)
   {
      memset(&ios, 0, sizeof(ios));
      ios.category = "Playback";
      ios.rate     = 48000;
      ios.chunk    = 1024;
      ios.category_fails = i == 0;
      ios.rate_fails     = i == 1;
      ios.init_fails     = i == 2;
      ios.start_fails    = i == 3;
      CHECK(microphone_driver_init_internal(&settings), "the driver doesn't start");
      CHECK(!microphone_driver_open_mic(&want), "opens although step %u failed", i);
      CHECK(ios.units == 0, "a unit is left open after step %u failed", i);
      microphone_driver_deinit(false);
   }
}

static void anything(unsigned seed)
{
   static int16_t out[4096];
   static const double rates[] = { 16000, 24000, 44100, 48000, 96000 };
   retro_microphone_t *mic;
   unsigned i;
   srand(seed);
   mic = open_mic(rand() % 2 ? 44100 : 48000, rates[rand() % 5], 1 + rand() % 5000, rand() % 2);
   ios.any_rate = rand() % 2;
   alarm(20);
   for (i = 0; i < 4000; i++)
   {
      unsigned want = rand() % 4097;
      int got;
      switch (rand() % 12)
      {
         case 0: ios.taken = true; break;
         case 1: microphone_driver_start(); break;
         case 2: microphone_driver_stop(); break;
         case 3: microphone_driver_set_mic_state(mic, rand() % 2); break;
         case 4: ios_set_category(rand() % 2 ? "Ambient" : "Playback", 0, NULL); break;
         case 5: ios.start_fails = rand() % 2; break;
         case 6: ios.chunk = 1 + rand() % 9000; break;
         case 7: runloop.flags = rand() % 4 ? 0 : RUNLOOP_FLAG_PAUSED; break;
         case 8: ios.category_fails = rand() % 4 == 0; break;
         default: break;
      }
      pass(rand() % 40000);
      got = microphone_driver_read(mic, out, want);
      if (got < -1 || got > (int)want) { CHECK(0, "seed %u: returned %d of %u", seed, got, want); break; }
   }
   alarm(0);
   ios.category_fails = false;
   close_mic(mic);
}

static void too_long(int signal)
{
   static const char text[] = "HANGS: a read never comes back\n";
   (void)signal;
   if (write(1, text, sizeof(text) - 1) < 0) _exit(4);
   _exit(3);
}

int main(int argc, char **argv)
{
   unsigned i;
   signal(SIGALRM, too_long);
   setvbuf(stdout, NULL, _IOLBF, 0);
   real_read = microphone_coreaudio.read;
   microphone_coreaudio.read = read_and_time;
   if (argc > 1 && !strcmp(argv[1], "taken")) { taken_away(); return bad ? 1 : 0; }
   ds(44100, 1024);
   ds(48000, 1024);
   ds(48000, 480);
   ds(24000, 512);   /* a Bluetooth headset */
   n3ds(48000, 1024);
   n3ds(44100, 1024);
   n3ds(16000, 256);
   taken_away();
   background();
   call_goes_on();
   switched_off();
   paused();
   fails_to_open();
   for (i = 1; i <= 60; i++) anything(i);
   printf(bad ? "%u checks FAILED\n" : "all fine\n", bad);
   return bad ? 1 : 0;
}
