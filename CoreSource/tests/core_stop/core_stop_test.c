/* Tests for the RES crash fixes (QoL build); see run.sh. The code under test is extracted from
 * Dependencies/Libretro by run.sh into the *.inc files included below; everything it calls that
 * isn't under test is stubbed here. Built twice: as the code is now, and with -DBEFORE_FIX on
 * the code build-94 shipped (only the "before-crash" case runs then: it must crash). */
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <pthread.h>
#include <sys/types.h>

#include <boolean.h>
#include <libretro.h>
#include <retro_miscellaneous.h>
#include <compat/strl.h>
#include <lists/string_list.h>
#include <queues/task_queue.h>
#include <streams/interface_stream.h>

#include "runloop.h"
#include "configuration.h"
#include "content.h"
#include "msg_hash.h"
#include "verbosity.h"
#include "tasks/tasks_internal.h"

static int failures = 0;
#define CHECK(cond, ...) do { if (!(cond)) { failures++; printf("FAIL (%s:%d): ", __FILE__, __LINE__); \
   printf(__VA_ARGS__); printf("\n"); } } while (0)

/* ---- what the extracted code calls ---- */
static runloop_state_t runloop_state;
runloop_state_t *runloop_state_get_ptr(void) { return &runloop_state; }

static settings_t test_settings;
settings_t *config_get_ptr(void) { return &test_settings; }

static struct string_list *test_savefile_list = NULL;
void *savefile_ptr_get(void) { return test_savefile_list; }

const char *msg_hash_to_str(enum msg_hash_enums msg) { (void)msg; return "(msg)"; }

static int log_calls = 0, err_calls = 0;
void RARCH_LOG(const char *fmt, ...) { (void)fmt; log_calls++; }
void RARCH_ERR(const char *fmt, ...) { (void)fmt; err_calls++; }

/* The state helpers (runloop.c, extracted). */
#include "helpers_block.inc"

/* content_save_state as far as the crash: the real one (task_save.c) checks that the core info
 * supports states (the DS core's info stays current after the unload), then asks the core for
 * the state's size: content_save_state+88 in the crash report, a call through a null pointer. */
static int save_state_calls = 0;
bool content_save_state(const char *path, bool save_to_disk)
{
   (void)path;
   (void)save_to_disk;
   save_state_calls++;
   return core_serialize_size() != 0;
}

/* content_deserialize_state: hands the data to the core (core_unserialize), as the real one. */
static int deserialize_calls = 0;
static const void *deserialize_data = NULL;
static size_t deserialize_len = 0;
bool content_deserialize_state(const void *serialized_data, size_t serialized_size)
{
   retro_ctx_serialize_info_t info;
   deserialize_calls++;
   deserialize_data   = serialized_data;
   deserialize_len    = serialized_size;
   info.data_const    = serialized_data;
   info.data          = NULL;
   info.size          = serialized_size;
   return core_unserialize(&info);
}

/* task_save.c, extracted: its state types and buffers, and content_load_state_cb */
#include "types_block.inc"
#include "callback_block.inc"

/* ---- a fake core ---- */
static uint8_t fake_sram[64];
static int unserialize_calls = 0, serialize_calls = 0;
static size_t unserialize_size = 0;
static bool special_seen = false;
static size_t fake_serialize_size(void)
{
   special_seen = (runloop_state.flags & RUNLOOP_FLAG_REQUEST_SPECIAL_SAVESTATE) != 0;
   return 1234;
}
static bool fake_serialize(void *data, size_t size)
{
   (void)data;
   (void)size;
   serialize_calls++;
   special_seen = (runloop_state.flags & RUNLOOP_FLAG_REQUEST_SPECIAL_SAVESTATE) != 0;
   return true;
}
static bool fake_unserialize(const void *data, size_t size)
{
   (void)data;
   unserialize_calls++;
   unserialize_size = size;
   special_seen = (runloop_state.flags & RUNLOOP_FLAG_REQUEST_SPECIAL_SAVESTATE) != 0;
   memset(fake_sram, 0xEE, sizeof(fake_sram)); /* a state overwrites the game's save RAM */
   return true;
}
static size_t fake_get_memory_size(unsigned id) { return id == RETRO_MEMORY_SAVE_RAM ? sizeof(fake_sram) : 0; }
static void *fake_get_memory_data(unsigned id) { return id == RETRO_MEMORY_SAVE_RAM ? fake_sram : NULL; }

static void core_unloaded(void)
{
   /* as uninit_libretro_symbols leaves it: memset(current_core, 0, sizeof(struct retro_core_t)) */
   memset(&runloop_state.current_core, 0, sizeof(runloop_state.current_core));
}

static void core_with_game(void)
{
   core_unloaded();
   runloop_state.current_core.retro_serialize_size  = fake_serialize_size;
   runloop_state.current_core.retro_serialize       = fake_serialize;
   runloop_state.current_core.retro_unserialize     = fake_unserialize;
   runloop_state.current_core.retro_get_memory_size = fake_get_memory_size;
   runloop_state.current_core.retro_get_memory_data = fake_get_memory_data;
   runloop_state.current_core.flags                 = RETRO_CORE_FLAG_INITED | RETRO_CORE_FLAG_GAME_LOADED;
}

static void reset_counts(void)
{
   log_calls = err_calls = save_state_calls = deserialize_calls = 0;
   unserialize_calls = serialize_calls = 0;
   unserialize_size = 0;
   deserialize_data = NULL;
   deserialize_len = 0;
}

/* a state read from disk, as task_load_handler hands it to the callback */
static load_task_data_t *loaded_state(size_t size, uint8_t flags)
{
   load_task_data_t *load_data = (load_task_data_t*)calloc(1, sizeof(*load_data));
   load_data->data  = malloc(size);
   memset(load_data->data, 0x5A, size);
   load_data->size  = (ssize_t)size;
   load_data->flags = flags;
   strlcpy(load_data->path, "game.state", sizeof(load_data->path));
   return load_data;
}

/* SRAM kept over a state load (block_sram_overwrite), so the callback's SRAM path runs too */
static struct string_list_elem sram_elem;
static struct string_list sram_list;
static void block_sram_overwrite(bool on)
{
   memset(&sram_elem, 0, sizeof(sram_elem));
   sram_elem.attr.i            = RETRO_MEMORY_SAVE_RAM;
   sram_list.elems             = &sram_elem;
   sram_list.size              = 1;
   sram_list.cap               = 1;
   test_savefile_list          = on ? &sram_list : NULL;
   test_settings.bools.block_sram_overwrite = on;
}

#ifdef BEFORE_FIX
/* The code build-94 shipped: the core asked to shut down right after Manic's reload queued a
 * state, RetroArch unloaded it at the next frame, and the app's quit gathered the queued state
 * (retro_task_gcd_wait in driver_uninit): content_load_state_cb -> content_save_state ->
 * core_serialize_size -> null. */
static void before_crash(void)
{
   core_unloaded();
   block_sram_overwrite(false);
   printf("calling content_load_state_cb with the core unloaded\n");
   fflush(stdout);
   content_load_state_cb(NULL, loaded_state(100, 0), NULL, NULL);
   printf("no crash\n");
}

int main(int argc, char **argv)
{
   (void)undo_load_buf;
   (void)ram_buf;
   (void)fake_sram;
   (void)failures;
   if (argc > 1 && !strcmp(argv[1], "before-crash"))
   {
      before_crash();
      return 0;
   }
   printf("usage: %s before-crash\n", argv[0]);
   return 2;
}
#else

/* runloop.c, extracted: the core's errors, and the blocks that keep them */
#include "errors_block.inc"

static void log_cb_block(enum retro_log_level level, const char *fmt, ...)
{
#include "log_block.inc"
}

static void set_message_ext_block(const struct retro_message_ext *msg)
{
#include "message_block.inc"
}

static char out[4096];
static const char *take(void)
{
   size_t len = manic_core_errors_take(out, sizeof(out));
   CHECK(len == strlen(out), "take returned %zu for %zu bytes", len, strlen(out));
   return out;
}

static void test_errors(void)
{
   char line[1000];
   unsigned i;

   printf("== the core's last errors\n");
   CHECK(!strcmp(take(), ""), "nothing noted: got '%s'", out);

   manic_core_errors_note("first error\n");
   manic_core_errors_note("  second  \r\n");
   CHECK(!strcmp(take(), "first error\n  second"), "trimmed, oldest first: got '%s'", out);
   CHECK(!strcmp(take(), ""), "taking forgets them: got '%s'", out);

   manic_core_errors_note(NULL);
   manic_core_errors_note("");
   manic_core_errors_note("\n \r\n");
   CHECK(!strcmp(take(), ""), "empty lines aren't kept: got '%s'", out);

   manic_core_errors_note("x");
   manic_core_errors_note("x\n");
   manic_core_errors_note("y");
   manic_core_errors_note("x");
   CHECK(!strcmp(take(), "x\ny\nx"), "the same error twice in a row is kept once: got '%s'", out);

   for (i = 1; i <= 10; i++)
   {
      snprintf(line, sizeof(line), "e%u", i);
      manic_core_errors_note(line);
   }
   CHECK(!strcmp(take(), "e5\ne6\ne7\ne8\ne9\ne10"), "the last 6, oldest first: got '%s'", out);

   for (i = 1; i <= 6; i++)
   {
      snprintf(line, sizeof(line), "e%u", i);
      manic_core_errors_note(line);
   }
   CHECK(!strcmp(take(), "e1\ne2\ne3\ne4\ne5\ne6"), "exactly 6: got '%s'", out);

   manic_core_errors_note("old game");
   manic_core_errors_clear();
   CHECK(!strcmp(take(), ""), "cleared when a core loads: got '%s'", out);

   memset(line, 'A', sizeof(line) - 1);
   line[sizeof(line) - 1] = '\0';
   manic_core_errors_note(line);
   take();
   CHECK(strlen(out) == MANIC_CORE_ERROR_SIZE - 1 && strspn(out, "A") == MANIC_CORE_ERROR_SIZE - 1,
         "a long line is cut to %d bytes: got %zu", MANIC_CORE_ERROR_SIZE - 1, strlen(out));

   /* LibretroCore.m takes them into 2048 bytes: 6 lines of the longest kind always fit */
   for (i = 0; i < 6; i++)
   {
      line[0] = (char)('a' + i); /* not the same line twice */
      manic_core_errors_note(line);
   }
   {
      char shutdown_buffer[2048];
      size_t len = manic_core_errors_take(shutdown_buffer, sizeof(shutdown_buffer));
      CHECK(len == 6 * (MANIC_CORE_ERROR_SIZE - 1) + 5 && len < sizeof(shutdown_buffer),
            "6 longest lines take %zu bytes in LibretroCore.m's 2048", len);
   }

   manic_core_errors_note("hello");
   manic_core_errors_note("world");
   {
      char small[8];
      size_t len = manic_core_errors_take(small, sizeof(small));
      CHECK(len == 7 && !strcmp(small, "hello\nw"), "a small buffer gets what fits: got '%s' (%zu)", small, len);
   }
   CHECK(!strcmp(take(), ""), "and they're still taken: got '%s'", out);
   CHECK(manic_core_errors_take(NULL, 10) == 0, "no buffer");
   CHECK(manic_core_errors_take(out, 0) == 0, "no room");

   /* the log callback's block: error lines only, formatted */
   reset_counts();
   log_cb_block(RETRO_LOG_DEBUG, "debug %d\n", 1);
   log_cb_block(RETRO_LOG_INFO, "info %d\n", 2);
   log_cb_block(RETRO_LOG_WARN, "warning %d\n", 3);
   log_cb_block(RETRO_LOG_ERROR, "[melonDS] Failed to compile %s shader: %d\n", "fragment", 7);
   CHECK(!strcmp(take(), "[melonDS] Failed to compile fragment shader: 7"), "log lines: got '%s'", out);
   memset(line, 'B', sizeof(line) - 1);
   line[sizeof(line) - 1] = '\0';
   log_cb_block(RETRO_LOG_ERROR, "%s", line);
   take();
   CHECK(strlen(out) == MANIC_CORE_ERROR_SIZE - 1, "a long log line is cut: got %zu", strlen(out));

   /* SET_MESSAGE_EXT: error messages only */
   {
      struct retro_message_ext msg;
      memset(&msg, 0, sizeof(msg));
      msg.msg   = "An internal error occurred in the emulated console.";
      msg.level = RETRO_LOG_ERROR;
      set_message_ext_block(&msg);
      msg.msg   = "a warning";
      msg.level = RETRO_LOG_WARN;
      set_message_ext_block(&msg);
      msg.msg   = "information";
      msg.level = RETRO_LOG_INFO;
      set_message_ext_block(&msg);
      msg.msg   = NULL;
      msg.level = RETRO_LOG_ERROR;
      set_message_ext_block(&msg);
      CHECK(!strcmp(take(), "An internal error occurred in the emulated console."), "messages: got '%s'", out);
   }
}

/* The core can report from its own threads while the app takes them (lock). */
#define THREADS 8
#define NOTES 3000
static char dots[200];
static void *noter(void *arg)
{
   unsigned id = (unsigned)(uintptr_t)arg, i;
   char line[MANIC_CORE_ERROR_SIZE];
   for (i = 0; i < NOTES; i++)
   {
      /* lengths vary, so a torn copy would show */
      snprintf(line, sizeof(line), "thread %u note %u %.*s|", id, i, (int)((i * 37 + id * 11) % 200), dots);
      manic_core_errors_note(line);
   }
   return NULL;
}

static bool line_is_whole(const char *l, size_t n)
{
   unsigned id, i;
   int used = 0;
   char copy[MANIC_CORE_ERROR_SIZE + 1];
   size_t ndots;
   if (n >= sizeof(copy))
      return false;
   memcpy(copy, l, n);
   copy[n] = '\0';
   if (sscanf(copy, "thread %u note %u %n", &id, &i, &used) != 2 || id >= THREADS || i >= NOTES)
      return false;
   ndots = strspn(copy + used, ".");
   return ndots == (size_t)((i * 37 + id * 11) % 200) && !strcmp(copy + used + ndots, "|");
}

static void check_lines(const char *text, unsigned *lines)
{
   const char *p = text;
   while (*p)
   {
      const char *e = strchr(p, '\n');
      size_t n = e ? (size_t)(e - p) : strlen(p);
      CHECK(line_is_whole(p, n), "torn line '%.*s'", (int)n, p);
      (*lines)++;
      p += n;
      if (*p == '\n')
         p++;
   }
}

static void test_threads(void)
{
   pthread_t t[THREADS];
   unsigned i, takes = 0, lines = 0;
   printf("== %d threads noting errors while they're taken\n", THREADS);
   memset(dots, '.', sizeof(dots));
   manic_core_errors_clear();
   for (i = 0; i < THREADS; i++)
      pthread_create(&t[i], NULL, noter, (void*)(uintptr_t)i);
   for (i = 0; i < 2000; i++)
   {
      manic_core_errors_take(out, sizeof(out));
      check_lines(out, &lines);
      takes++;
   }
   for (i = 0; i < THREADS; i++)
      pthread_join(t[i], NULL);
   manic_core_errors_take(out, sizeof(out));
   check_lines(out, &lines);
   CHECK(lines > 0, "nothing was taken");
   printf("%u takes, %u whole lines\n", takes, lines);
}
#endif /* !BEFORE_FIX */

#ifndef BEFORE_FIX
static void test_helpers(void)
{
   retro_ctx_serialize_info_t info;
   retro_ctx_memory_info_t mem;
   uint8_t data[16] = {0};

   printf("== the state helpers with no core (unloaded: its functions cleared)\n");
   core_unloaded();
   runloop_state.flags = 0;
   memset(&info, 0, sizeof(info));
   info.data       = data;
   info.data_const = data;
   info.size       = sizeof(data);
   CHECK(core_serialize_size() == 0, "core_serialize_size");
   CHECK(core_serialize_size_special() == 0, "core_serialize_size_special");
   CHECK(!core_serialize(&info), "core_serialize");
   CHECK(!core_serialize_special(&info), "core_serialize_special");
   CHECK(!core_unserialize(&info), "core_unserialize");
   CHECK(!core_unserialize_special(&info), "core_unserialize_special");
   CHECK(!core_unserialize(NULL) && !core_serialize(NULL), "no info");
   mem.id   = RETRO_MEMORY_SAVE_RAM;
   mem.data = data;
   mem.size = 99;
   CHECK(core_get_memory(&mem) && mem.size == 0 && mem.data == NULL, "core_get_memory: %zu %p", mem.size, mem.data);
   CHECK(!core_get_memory(NULL), "core_get_memory(NULL)");
   CHECK(!(runloop_state.flags & RUNLOOP_FLAG_REQUEST_SPECIAL_SAVESTATE), "special flag left set");

   printf("== the state helpers with a core: as before\n");
   core_with_game();
   reset_counts();
   CHECK(core_serialize_size() == 1234 && !special_seen, "core_serialize_size");
   CHECK(core_serialize_size_special() == 1234 && special_seen, "core_serialize_size_special");
   CHECK(core_serialize(&info) && serialize_calls == 1 && !special_seen, "core_serialize");
   CHECK(core_serialize_special(&info) && serialize_calls == 2 && special_seen, "core_serialize_special");
   CHECK(core_unserialize(&info) && unserialize_calls == 1 && unserialize_size == sizeof(data) && !special_seen, "core_unserialize");
   CHECK(core_unserialize_special(&info) && unserialize_calls == 2 && special_seen, "core_unserialize_special");
   CHECK(core_get_memory(&mem) && mem.size == sizeof(fake_sram) && mem.data == fake_sram, "core_get_memory");
   CHECK(!(runloop_state.flags & RUNLOOP_FLAG_REQUEST_SPECIAL_SAVESTATE), "special flag left set");
}

static void test_callback(void)
{
   load_task_data_t *load_data;

   printf("== a state gathered after the core was unloaded (the crash on quit)\n");
   core_unloaded();
   block_sram_overwrite(true);
   reset_counts();
   content_load_state_cb(NULL, loaded_state(100, 0), NULL, NULL);
   CHECK(save_state_calls == 0 && deserialize_calls == 0 && unserialize_calls == 0,
         "the core was asked: %d %d %d", save_state_calls, deserialize_calls, unserialize_calls);
   CHECK(err_calls == 1, "a failed load is logged: %d", err_calls);
   /* the state and its task data are freed (LeakSanitizer checks at exit) */

   printf("== a state loaded into a running game: as before\n");
   core_with_game();
   memset(fake_sram, 0x11, sizeof(fake_sram));
   reset_counts();
   load_data = loaded_state(100, 0);
   {
      const void *buf = load_data->data;
      content_load_state_cb(NULL, load_data, NULL, NULL);
      CHECK(save_state_calls == 1, "undo backup: %d", save_state_calls);
      CHECK(deserialize_calls == 1 && deserialize_data == buf && deserialize_len == 100, "loaded: %d %zu",
            deserialize_calls, deserialize_len);
      CHECK(unserialize_calls == 1 && unserialize_size == 100, "the core got it: %d", unserialize_calls);
   }
   CHECK(fake_sram[0] == 0x11 && fake_sram[sizeof(fake_sram) - 1] == 0x11, "save RAM kept (block_sram_overwrite)");
   CHECK(err_calls == 0, "no error: %d", err_calls);

   printf("== a state read for undo, with no core: as before (it never needed one)\n");
   core_unloaded();
   block_sram_overwrite(false);
   reset_counts();
   content_load_state_cb(NULL, loaded_state(50, SAVE_TASK_FLAG_LOAD_TO_BACKUP_BUFF), NULL, NULL);
   CHECK(undo_save_buf.data && undo_save_buf.size == 50 && !strcmp(undo_save_buf.path, "game.state"),
         "undo buffer: %zu", undo_save_buf.size);
   CHECK(save_state_calls == 0 && deserialize_calls == 0 && err_calls == 0, "nothing else");
   free(undo_save_buf.data);
   undo_save_buf.data = NULL;
   (void)undo_load_buf;
   (void)ram_buf;
}

int main(int argc, char **argv)
{
   if (argc > 1 && !strcmp(argv[1], "threads-only"))
      test_threads();
   else
   {
      test_errors();
      test_threads();
      test_helpers();
      test_callback();
   }
   if (failures)
   {
      printf("%d FAILED\n", failures);
      return 1;
   }
   printf("all passed\n");
   return 0;
}
#endif
