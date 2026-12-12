/* The 3DS texture filter's xBRZ fix (Linux): runloop.c's block (xbrz_block.inc, extracted by
 * run.sh) with the iOS SDK's Mach-O layouts and a fake dladdr that says the core's image starts
 * at `image`: the real header and load commands of the shipped core
 * (Cores/azahar.libretro.framework/azahar.libretro), read from the file. */

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <boolean.h>
#include <string/stdstring.h>

static int failures;
#define CHECK(cond, ...) do { if (!(cond)) { failures++; printf("FAIL %s:%d: ", __FILE__, __LINE__); \
   printf(__VA_ARGS__); printf("\n"); } } while (0)

/* mach-o/loader.h (iOS SDK layouts) */
struct mach_header_64 { uint32_t magic; int32_t cputype, cpusubtype; uint32_t filetype, ncmds, sizeofcmds, flags, reserved; };
struct load_command { uint32_t cmd, cmdsize; };
struct uuid_command { uint32_t cmd, cmdsize; uint8_t uuid[16]; };
#define MH_MAGIC_64 0xfeedfacfu
#define LC_UUID     0x1bu

/* dlfcn.h */
typedef struct { const char *dli_fname; void *dli_fbase; const char *dli_sname; void *dli_saddr; } Dl_info;
static void *fake_image;
static bool fake_dladdr_fails;
static int dladdr(const void *addr, Dl_info *info)
{
   (void)addr;
   if (fake_dladdr_fails)
      return 0;
   memset(info, 0, sizeof(*info));
   info->dli_fbase = fake_image;
   return 1;
}

/* the parts of runloop_state_t the block uses */
struct retro_system_info;
typedef struct { struct { void (*retro_get_system_info)(struct retro_system_info *); } current_core; } runloop_state_t;
static void fake_get_system_info(struct retro_system_info *i) { (void)i; }

#include "xbrz_block.inc"

#define IMAGE_SIZE (1 << 16)

int main(int argc, char **argv)
{
   static uint64_t image_words[IMAGE_SIZE / 8];  /* aligned like a mapped image */
   uint8_t *image = (uint8_t *)image_words;
   struct mach_header_64 *mh = (struct mach_header_64 *)image;
   struct uuid_command *uc = NULL;
   runloop_state_t rs;
   const char *v;
   uint32_t i, off = 0;
   size_t got;
   FILE *f;

   if (argc != 2 || !(f = fopen(argv[1], "rb")))
   {
      printf("usage: xbrz_test <azahar.libretro>\n");
      return 2;
   }
   got = fread(image, 1, IMAGE_SIZE, f);
   fclose(f);
   CHECK(got == IMAGE_SIZE && mh->magic == MH_MAGIC_64 && sizeof(*mh) + mh->sizeofcmds <= IMAGE_SIZE,
         "the shipped core's header");
   for (i = 0; i < mh->ncmds; i++)
   {
      struct load_command *lc = (struct load_command *)(image + sizeof(*mh) + off);
      if (lc->cmd == LC_UUID) { uc = (struct uuid_command *)lc; break; }
      off += lc->cmdsize;
   }
   CHECK(uc != NULL, "the shipped core has an LC_UUID");
   if (!uc)
      return 1;

   fake_image = image;
   memset(&rs, 0, sizeof(rs));
   rs.current_core.retro_get_system_info = fake_get_system_info;

   /* the shipped core: xBRZ becomes the name it takes, nothing else changes */
   v = manic_core_variable_value(&rs, "citra_texture_filter", "xBRZ");
   CHECK(v && !strcmp(v, "xBRZ freescale"), "xBRZ not translated: %s", v ? v : "(null)");
   CHECK(!strcmp(manic_core_variable_value(&rs, "citra_texture_filter", "none"), "none"), "none changed");
   CHECK(!strcmp(manic_core_variable_value(&rs, "citra_texture_filter", "Bicubic"), "Bicubic"), "Bicubic changed");
   CHECK(!strcmp(manic_core_variable_value(&rs, "citra_texture_filter", "ScaleForce"), "ScaleForce"), "ScaleForce changed");
   CHECK(!strcmp(manic_core_variable_value(&rs, "citra_texture_filter", "MMPX"), "MMPX"), "MMPX changed");
   CHECK(!strcmp(manic_core_variable_value(&rs, "citra_texture_filter", "xbrz"), "xbrz"), "case-insensitive");
   CHECK(!strcmp(manic_core_variable_value(&rs, "citra_texture_sampling", "xBRZ"), "xBRZ"), "another key changed");
   CHECK(!strcmp(manic_core_variable_value(&rs, "melonds_x", "xBRZ"), "xBRZ"), "another core's key changed");
   CHECK(manic_core_variable_value(&rs, "citra_texture_filter", NULL) == NULL, "no value became one");

   /* another core (a different UUID): as it is */
   uc->uuid[15] ^= 0xff;
   CHECK(!strcmp(manic_core_variable_value(&rs, "citra_texture_filter", "xBRZ"), "xBRZ"), "another 3DS core translated");
   uc->uuid[15] ^= 0xff;
   /* no core functions, dladdr failing, not a 64-bit Mach-O: as it is, no crash */
   rs.current_core.retro_get_system_info = NULL;
   CHECK(!strcmp(manic_core_variable_value(&rs, "citra_texture_filter", "xBRZ"), "xBRZ"), "translated without a core");
   rs.current_core.retro_get_system_info = fake_get_system_info;
   fake_dladdr_fails = true;
   CHECK(!strcmp(manic_core_variable_value(&rs, "citra_texture_filter", "xBRZ"), "xBRZ"), "translated without dladdr");
   fake_dladdr_fails = false;
   fake_image = NULL;
   CHECK(!strcmp(manic_core_variable_value(&rs, "citra_texture_filter", "xBRZ"), "xBRZ"), "translated without an image");
   fake_image = image;
   mh->magic ^= 1;
   CHECK(!strcmp(manic_core_variable_value(&rs, "citra_texture_filter", "xBRZ"), "xBRZ"), "translated a bad header");
   mh->magic ^= 1;
   /* broken load commands: the walk stops, nothing read past them */
   {
      struct load_command *first = (struct load_command *)(image + sizeof(*mh));
      uint32_t saved = first->cmdsize;
      first->cmdsize = 0;
      CHECK(!manic_core_image_has_uuid(image, manic_azahar_xbrz_uuid), "zero cmdsize walked on");
      first->cmdsize = mh->sizeofcmds + 8;
      CHECK(!manic_core_image_has_uuid(image, manic_azahar_xbrz_uuid), "oversized cmdsize walked on");
      first->cmdsize = saved;
      saved = mh->ncmds;
      mh->ncmds = 100000;
      CHECK(manic_core_image_has_uuid(image, manic_azahar_xbrz_uuid), "a huge ncmds broke it");
      mh->ncmds = saved;
   }
   CHECK(manic_core_image_has_uuid(image, manic_azahar_xbrz_uuid), "the header was left changed");

   if (failures)
   {
      printf("%d check(s) failed\n", failures);
      return 1;
   }
   printf("xbrz_test: all checks passed\n");
   return 0;
}
