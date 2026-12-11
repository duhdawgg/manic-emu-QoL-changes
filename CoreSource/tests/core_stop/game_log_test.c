/* Tests for the game log (QoL build: Documents/Logs/game-log.txt on the phone); see run.sh. The
 * code under test is extracted from Dependencies/Libretro by run.sh into the gamelog_*.inc files
 * included below; everything it calls is stubbed here (the clock is a fake one, so seconds pass
 * as the test says).
 * usage: game_log_test <empty folder> [threads-only] */
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <pthread.h>
#include <sys/stat.h>
#include <sys/types.h>

#include <boolean.h>
#include <libretro.h>
#include <retro_miscellaneous.h>
#include <dynamic/dylib.h>

#include "runloop.h"
#include "verbosity.h"
#include "gfx/video_driver.h"

static int failures = 0;
#define CHECK(cond, ...) do { if (!(cond)) { failures++; printf("FAIL (%s:%d): ", __FILE__, __LINE__); \
   printf(__VA_ARGS__); printf("\n"); } } while (0)

/* ---- what the extracted code calls ---- */
/* The clock: fake_now, or with fake_step set, fake_now moved on by fake_step at every call (the
 * threads case) */
static retro_time_t fake_now  = 5000000000LL;
static retro_time_t fake_step = 0;
retro_time_t cpu_features_get_time_usec(void)
{
   if (fake_step)
      return __atomic_add_fetch(&fake_now, fake_step, __ATOMIC_RELAXED);
   return __atomic_load_n(&fake_now, __ATOMIC_RELAXED);
}

/* for the status line */
static runloop_state_t runloop_state;
static video_driver_state_t test_video_st;
static const char *test_video_ident = NULL;
video_driver_state_t *video_state_get_ptr(void) { return &test_video_st; }
struct retro_hw_render_callback *video_driver_get_hw_context(void) { return &test_video_st.hw_render; }
const char *video_driver_get_ident(void) { return test_video_ident; }

static int fake_lib;
static bool fake_lib_counts = false;
static uint64_t fake_game_frames = 0;
static uint64_t fake_frame_count(void) { return fake_game_frames; }
function_t dylib_proc(dylib_t lib, const char *proc)
{
   if (lib == (dylib_t)&fake_lib && fake_lib_counts && !strcmp(proc, "retro_manic_game_frame_count"))
      return (function_t)fake_frame_count;
   return NULL;
}

/* RetroArch's own log (verbosity.c), behind the game log in RARCH_LOG & co. */
#define DEFAULT_FRONTEND_LOG_LEVEL 1
static int log_v_calls = 0;
static char log_v_text[1024];
void RARCH_LOG_V(const char *tag, const char *fmt, va_list ap)
{
   int n = snprintf(log_v_text, sizeof(log_v_text), "%s ", tag);
   vsnprintf(log_v_text + n, sizeof(log_v_text) - (size_t)n, fmt, ap);
   log_v_calls++;
}

/* runloop.c, extracted: the game log, its block in libretro_log_cb, and the status line */
#include "gamelog_block.inc"

static void core_log(enum retro_log_level level, const char *fmt, ...)
{
#include "gamelog_cb_block.inc"
}

#include "gamelog_heartbeat.inc"

/* verbosity.c, extracted: its state, RARCH_LOG, RARCH_WARN and RARCH_ERR */
#include "gamelog_verbosity.inc"

/* ---- helpers ---- */
static const char *base_dir;
static char log_path[PATH_MAX_LENGTH], previous_path[PATH_MAX_LENGTH];

/* as when the app starts again: nothing open, no folder */
static void new_launch(void)
{
   if (manic_game_log_fp)
      fclose(manic_game_log_fp);
   manic_game_log_fp            = NULL;
   manic_game_log_opened        = false;
   manic_game_log_path[0]       = '\0';
   manic_game_log_previous_path[0] = '\0';
   manic_game_log_size          = 0;
   manic_game_log_start         = 0;
   manic_game_log_second        = 0;
   manic_game_log_in_second     = 0;
   manic_game_log_dropped       = 0;
}

static void use_folder(const char *name)
{
   char dir[PATH_MAX_LENGTH / 2]; /* room for the file names after it */
   snprintf(dir, sizeof(dir), "%s/%s", base_dir, name);
   mkdir(dir, 0755);
   snprintf(log_path, sizeof(log_path), "%s/game-log.txt", dir);
   snprintf(previous_path, sizeof(previous_path), "%s/game-log-previous.txt", dir);
}

/* a new launch with an empty folder, set as the app does */
static void fresh_log(const char *name)
{
   char dir[PATH_MAX_LENGTH / 2]; /* room for the file names after it */
   new_launch();
   use_folder(name);
   remove(log_path);
   remove(previous_path);
   snprintf(dir, sizeof(dir), "%s/%s", base_dir, name);
   manic_game_log_set_dir(dir);
}

static char *read_file(const char *path)
{
   FILE *f = fopen(path, "rb");
   long n;
   char *buf;
   if (!f)
      return NULL;
   fseek(f, 0, SEEK_END);
   n   = ftell(f);
   fseek(f, 0, SEEK_SET);
   buf = (char*)malloc((size_t)n + 1);
   if (fread(buf, 1, (size_t)n, f) != (size_t)n)
      n = 0;
   buf[n] = '\0';
   fclose(f);
   return buf;
}

static void write_file(const char *path, const char *text)
{
   FILE *f = fopen(path, "wb");
   fputs(text, f);
   fclose(f);
}

static long file_size(const char *path)
{
   struct stat st;
   return stat(path, &st) ? -1 : (long)st.st_size;
}

static bool file_exists(const char *path) { return file_size(path) >= 0; }

/* the file holds exactly what's expected */
static void check_file(const char *path, const char *expect, const char *what)
{
   char *text = read_file(path);
   size_t i   = 0;
   if (!text)
   {
      CHECK(0, "%s: no file %s", what, path);
      return;
   }
   while (text[i] && text[i] == expect[i])
      i++;
   CHECK(!text[i] && !expect[i], "%s: differs at byte %zu:\n--- got:\n%.200s\n--- expected:\n%.200s", what, i,
         text + (i > 40 ? i - 40 : 0), expect + (i > 40 ? i - 40 : 0));
   free(text);
}

/* appends "[%10.3f] tag: text\n" (seconds from the log's first line) */
static void add_line(char *buf, size_t size, double seconds, const char *line)
{
   size_t len = strlen(buf);
   snprintf(buf + len, size - len, "[%10.3f] %s\n", seconds, line);
}

/* manic_game_log_v as libretro_log_cb hands it a format: also NULL */
static void log_v(const char *tag, const char *fmt, ...)
{
   va_list ap;
   va_start(ap, fmt);
   manic_game_log_v(tag, fmt, ap);
   va_end(ap);
}

/* ---- the tests ---- */
static void test_files(void)
{
   static char expect[8192];
   char line[4096], dir[PATH_MAX_LENGTH / 2];
   retro_time_t t0;

   printf("== no folder yet: nothing written\n");
   new_launch();
   use_folder("a");
   remove(log_path);
   remove(previous_path);
   manic_game_log("Test", "before the folder is set");
   manic_game_log_set_dir(NULL);
   manic_game_log_set_dir("");
   manic_game_log("Test", "still no folder");
   CHECK(!file_exists(log_path) && !manic_game_log_opened && !manic_game_log_fp, "something was written");

   printf("== the log of the launch before is kept, the one before that goes\n");
   write_file(log_path, "the launch before\n");
   write_file(previous_path, "two launches before\n");
   new_launch();
   snprintf(dir, sizeof(dir), "%s/a", base_dir);
   manic_game_log_set_dir(dir);
   check_file(log_path, "the launch before\n", "nothing moves before the first line");
   t0       = fake_now;
   manic_game_log("App", "Manic EMU QoL %s (build %s) on %s, iOS %s", "2.0.95", "1095", "iPhone18,1", "27.2");
   check_file(previous_path, "the launch before\n", "previous log");
   expect[0] = '\0';
   add_line(expect, sizeof(expect), 0, "App: Manic EMU QoL 2.0.95 (build 1095) on iPhone18,1, iOS 27.2");
   check_file(log_path, expect, "first line");

   printf("== lines: time since the first one, tag, text on one line\n");
   fake_now = t0 + 1500000;
   manic_game_log("Test", "hello %d", 42);
   add_line(expect, sizeof(expect), 1.5, "Test: hello 42");
   fake_now = t0 + 12345678;
   manic_game_log("Test", "text\n");
   manic_game_log("Test", "a\nb\r\nc\n\n");
   manic_game_log("Test", "spaces at the end   \r\n");
   manic_game_log("Test", "%s", "");
   manic_game_log("Test", "\n");
   manic_game_log("Test", " \r\n");
   log_v("Test", NULL);
   log_v(NULL, "no tag");
   add_line(expect, sizeof(expect), 12.346, "Test: text");
   add_line(expect, sizeof(expect), 12.346, "Test: a|b||c");
   add_line(expect, sizeof(expect), 12.346, "Test: spaces at the end");
   add_line(expect, sizeof(expect), 12.346, "?: no tag");
   check_file(log_path, expect, "line format");

   printf("== a long line is cut at %d characters\n", MANIC_GAME_LOG_LINE - 1);
   memset(line, 'L', sizeof(line) - 1);
   line[sizeof(line) - 1] = '\0';
   manic_game_log("Test", "%s", line);
   {
      char cut[MANIC_GAME_LOG_LINE + 16];
      snprintf(cut, sizeof(cut), "Test: %.*s", MANIC_GAME_LOG_LINE - 1, line);
      add_line(expect, sizeof(expect), 12.346, cut);
   }
   check_file(log_path, expect, "long line");

   printf("== a second folder doesn't move the log\n");
   use_folder("b");
   snprintf(dir, sizeof(dir), "%s/b", base_dir);
   manic_game_log_set_dir(dir);
   manic_game_log("Test", "after a second folder");
   CHECK(!file_exists(log_path), "the second folder got a log");
   use_folder("a");
   add_line(expect, sizeof(expect), 12.346, "Test: after a second folder");
   check_file(log_path, expect, "same file");
   check_file(previous_path, "the launch before\n", "previous log untouched");
}

static void test_rate_limit(void)
{
   static char expect[32768];
   char line[64];
   retro_time_t t0 = fake_now;
   int i;

   printf("== more than %d lines a second: the rest are counted, then noted\n", MANIC_GAME_LOG_RATE);
   fresh_log("rate");
   expect[0] = '\0';
   for (i = 0; i < 250; i++)
      manic_game_log("Test", "burst %d", i);
   fake_now = t0 + 999999; /* still the same second */
   manic_game_log("Test", "late");
   fake_now = t0 + 1000000;
   manic_game_log("Test", "next second");
   for (i = 0; i < MANIC_GAME_LOG_RATE; i++)
   {
      snprintf(line, sizeof(line), "Test: burst %d", i);
      add_line(expect, sizeof(expect), 0, line);
   }
   add_line(expect, sizeof(expect), 1, "Log: 51 lines left out (over 200 a second)");
   add_line(expect, sizeof(expect), 1, "Test: next second");
   check_file(log_path, expect, "rate limit");

   /* a quiet second after a full one: nothing to note */
   fake_now = t0 + 3000000;
   manic_game_log("Test", "later");
   add_line(expect, sizeof(expect), 3, "Test: later");
   check_file(log_path, expect, "no note without dropped lines");
}

static void test_core_and_retroarch(void)
{
   static char expect[4096];

   printf("== the core's messages (info and up) and RetroArch's, also with its log off\n");
   fresh_log("messages");
   expect[0] = '\0';
   core_log(RETRO_LOG_DEBUG, "debug %d\n", 1);
   core_log(RETRO_LOG_INFO, "[melonDS] %s\n", "Started emulated console");
   core_log(RETRO_LOG_WARN, "Custom layout: required width overflow; clamping to %u\n", 7u);
   core_log(RETRO_LOG_ERROR, "Failed to compile %s shader: %d\n", "fragment", 3);
   add_line(expect, sizeof(expect), 0, "Core: [melonDS] Started emulated console");
   add_line(expect, sizeof(expect), 0, "Core warning: Custom layout: required width overflow; clamping to 7");
   add_line(expect, sizeof(expect), 0, "Core ERROR: Failed to compile fragment shader: 3");

   log_v_calls                  = 0;
   main_verbosity_st.verbosity  = false; /* as in the app */
   verbosity_log_level          = 1;
   RARCH_LOG("[Core]: Loading dynamic libretro core from: \"%s\"\n", "melondsds.libretro");
   RARCH_WARN("[Video]: %s %d\n", "warning", 2);
   RARCH_ERR("[Content]: %s\n", "Failed to load content");
   add_line(expect, sizeof(expect), 0, "RetroArch: [Core]: Loading dynamic libretro core from: \"melondsds.libretro\"");
   add_line(expect, sizeof(expect), 0, "RetroArch warning: [Video]: warning 2");
   add_line(expect, sizeof(expect), 0, "RetroArch ERROR: [Content]: Failed to load content");
   CHECK(log_v_calls == 0, "RetroArch's own log ran while off: %d", log_v_calls);

   /* with its log on, RetroArch still gets the same text (the arguments are read twice) */
   main_verbosity_st.verbosity = true;
   verbosity_log_level         = 0;
   RARCH_LOG("again %d %s\n", 5, "info");
   CHECK(log_v_calls == 1 && !strcmp(log_v_text, "[INFO] again 5 info\n"), "RARCH_LOG: '%s'", log_v_text);
   RARCH_WARN("again %d %s\n", 6, "warn");
   CHECK(log_v_calls == 2 && !strcmp(log_v_text, "[WARN] again 6 warn\n"), "RARCH_WARN: '%s'", log_v_text);
   RARCH_ERR("again %d %s\n", 7, "error");
   CHECK(log_v_calls == 3 && !strcmp(log_v_text, "[ERROR] again 7 error\n"), "RARCH_ERR: '%s'", log_v_text);
   add_line(expect, sizeof(expect), 0, "RetroArch: again 5 info");
   add_line(expect, sizeof(expect), 0, "RetroArch warning: again 6 warn");
   add_line(expect, sizeof(expect), 0, "RetroArch ERROR: again 7 error");
   check_file(log_path, expect, "messages");
   main_verbosity_st.verbosity = false;
}

static void test_heartbeat(void)
{
   static char expect[4096];
   retro_time_t t0 = fake_now;

   printf("== the status line, every 5 s\n");
   fresh_log("heartbeat");
   expect[0] = '\0';
   runloop_state.current_core.flags          = RETRO_CORE_FLAG_INITED | RETRO_CORE_FLAG_GAME_LOADED;
   runloop_state.flags                       = 0;
   runloop_state.lib_handle                  = (dylib_t)&fake_lib;
   fake_lib_counts                           = true;
   fake_game_frames                          = 77;
   test_video_st.frame_count                 = 120;
   test_video_st.frame_cache_width           = 256;
   test_video_st.frame_cache_height          = 384;
   test_video_st.hw_render.context_type      = RETRO_HW_CONTEXT_OPENGLES3;
   test_video_ident                          = "gl";
   manic_game_log_heartbeat(0);
   add_line(expect, sizeof(expect), 0, "Frontend: running: runloop_iterate 0, game loaded, video frames 120, "
         "game 3D frames 77, last frame 256x384, video driver gl (the core draws with the GPU)");

   fake_now = t0 + 4999999;
   manic_game_log_heartbeat(0);

   fake_now = t0 + 5000000;
   runloop_state.current_core.flags          = 0;
   runloop_state.flags                       = RUNLOOP_FLAG_PAUSED | RUNLOOP_FLAG_SHUTDOWN_INITIATED;
   runloop_state.lib_handle                  = NULL;
   test_video_st.frame_count                 = 121;
   test_video_st.frame_cache_width           = 0;
   test_video_st.frame_cache_height          = 0;
   test_video_st.hw_render.context_type      = RETRO_HW_CONTEXT_NONE;
   test_video_ident                          = NULL;
   manic_game_log_heartbeat(-1);
   add_line(expect, sizeof(expect), 5, "Frontend: running: runloop_iterate -1, game not loaded, paused, "
         "core asked to stop, video frames 121, last frame 0x0, video driver none");

   /* a core without the count */
   fake_now = t0 + 10000000;
   runloop_state.current_core.flags          = RETRO_CORE_FLAG_GAME_LOADED;
   runloop_state.flags                       = 0;
   runloop_state.lib_handle                  = (dylib_t)&fake_lib;
   fake_lib_counts                           = false;
   test_video_st.frame_count                 = 122;
   test_video_st.frame_cache_width           = 240;
   test_video_st.frame_cache_height          = 160;
   test_video_ident                          = "vulkan";
   manic_game_log_heartbeat(1);
   add_line(expect, sizeof(expect), 10, "Frontend: running: runloop_iterate 1, game loaded, video frames 122, "
         "last frame 240x160, video driver vulkan");
   check_file(log_path, expect, "status lines");
   runloop_state.lib_handle = NULL;
}

static void test_size_cap(void)
{
   /* each line here: "[%10.3f] " (13) + "T: " (3) + 1000 + "\n" = 1017 bytes */
   const long line_size    = 1017;
   const long lines_to_cap = (MANIC_GAME_LOG_MAX + line_size - 1) / line_size; /* the first count at the cap */
   static char expect[4096];
   char big[1001];
   long i, size;
   retro_time_t t0 = fake_now;

   printf("== a log that reaches %d bytes starts over\n", MANIC_GAME_LOG_MAX);
   fresh_log("cap");
   write_file(log_path, "the launch before\n"); /* kept as the previous log at the first line */
   memset(big, 'B', 1000);
   big[1000] = '\0';
   for (i = 0; i < lines_to_cap; i++)
   {
      fake_now = t0 + i * 10000; /* 100 lines a second: none left out */
      manic_game_log("T", "%s", big);
   }
   size = file_size(log_path);
   CHECK(size == lines_to_cap * line_size && (size_t)size == manic_game_log_size,
         "%ld lines: %ld bytes, counted %zu", lines_to_cap, size, manic_game_log_size);
   CHECK(size >= MANIC_GAME_LOG_MAX && size - line_size < MANIC_GAME_LOG_MAX, "the cap is reached exactly here: %ld", size);

   fake_now = t0 + lines_to_cap * 10000;
   memset(big, 'C', 1000);
   manic_game_log("T", "%s", big);
   expect[0] = '\0';
   {
      char line[1100];
      double seconds = (double)(lines_to_cap * 10000) / 1000000.0;
      snprintf(line, sizeof(line), "Log: the file reached %d bytes, so it started over", MANIC_GAME_LOG_MAX);
      add_line(expect, sizeof(expect), seconds, line);
      snprintf(line, sizeof(line), "T: %s", big);
      add_line(expect, sizeof(expect), seconds, line);
   }
   check_file(log_path, expect, "started over");
   CHECK(manic_game_log_size == strlen(expect), "counted %zu, wrote %zu", manic_game_log_size, strlen(expect));
   check_file(previous_path, "the launch before\n", "the previous log stays");

   fake_now += 10000;
   manic_game_log("T", "and on");
   add_line(expect, sizeof(expect), (double)((lines_to_cap + 1) * 10000) / 1000000.0, "T: and on");
   check_file(log_path, expect, "goes on");
}

/* Lines from many threads at once (the core's threads, RetroArch's, the app's): whole lines,
 * each once, and every line written or counted as left out. */
#define THREADS 8
#define LINES 2000
static char dots[200];
static void *writer(void *arg)
{
   unsigned id = (unsigned)(uintptr_t)arg, i;
   for (i = 0; i < LINES; i++)
      manic_game_log("Thread", "thread %u line %u %.*s|", id, i, (int)((i * 37 + id * 11) % 200), dots);
   return NULL;
}

static void test_threads(void)
{
   static unsigned char seen[THREADS][LINES];
   pthread_t t[THREADS];
   unsigned i, written = 0, dropped = 0, notes = 0, bad = 0;
   char *text, *p;

   printf("== %d threads writing %d lines each, about 1000 a second\n", THREADS, LINES);
   fresh_log("threads");
   memset(dots, '.', sizeof(dots));
   memset(seen, 0, sizeof(seen));
   fake_step = 1000;
   for (i = 0; i < THREADS; i++)
      pthread_create(&t[i], NULL, writer, (void*)(uintptr_t)i);
   for (i = 0; i < THREADS; i++)
      pthread_join(t[i], NULL);
   fake_step = 0;
   fake_now += 2000000;
   manic_game_log("Test", "after the threads"); /* notes the last second's left-out lines */

   text = read_file(log_path);
   CHECK(text && *text && text[strlen(text) - 1] == '\n', "the file doesn't end with a whole line");
   for (p = text; p && *p; )
   {
      char *e = strchr(p, '\n');
      unsigned id, n, count, rate;
      int used = 0;
      size_t ndots;
      if (!e)
         break;
      *e = '\0';
      if (strlen(p) < 13 || p[0] != '[' || p[11] != ']' || p[12] != ' ')
         bad++;
      else if (sscanf(p + 13, "Thread: thread %u line %u %n", &id, &n, &used) == 2 && used)
      {
         ndots = strspn(p + 13 + used, ".");
         if (id >= THREADS || n >= LINES || seen[id][n] || ndots != (size_t)((n * 37 + id * 11) % 200)
               || strcmp(p + 13 + used + ndots, "|"))
            bad++;
         else
         {
            seen[id][n] = 1;
            written++;
         }
      }
      else if (sscanf(p + 13, "Log: %u lines left out (over %u a second)", &count, &rate) == 2 && rate == 200)
      {
         dropped += count;
         notes++;
      }
      else if (strcmp(p + 13, "Test: after the threads"))
         bad++;
      p = e + 1;
   }
   free(text);
   CHECK(bad == 0, "%u torn or unknown lines", bad);
   CHECK(written + dropped == THREADS * LINES, "written %u + left out %u != %u", written, dropped, THREADS * LINES);
   CHECK(dropped > 0 && notes > 0, "the rate limit never came in: %u", dropped);
   printf("%u lines written, %u left out (%u notes)\n", written, dropped, notes);
}

int main(int argc, char **argv)
{
   if (argc < 2)
   {
      printf("usage: %s <empty folder> [threads-only]\n", argv[0]);
      return 2;
   }
   base_dir = argv[1];
   if (argc > 2 && !strcmp(argv[2], "threads-only"))
      test_threads();
   else
   {
      test_files();
      test_rate_limit();
      test_core_and_retroarch();
      test_heartbeat();
      test_size_cap();
      test_threads();
   }
   new_launch(); /* closes the file */
   if (failures)
   {
      printf("%d FAILED\n", failures);
      return 1;
   }
   printf("all passed\n");
   return 0;
}
