/* HDR, looks, turning the phone and fast-forward, switched while a game runs: the picture must become exactly what a
 * game started with those settings shows (same kind of swapchain, same pixels), and so must the picture the app
 * takes for a save state. RetroArch's own Vulkan driver runs
 * here on a pretend phone screen (screen.h); run.sh cuts the screen functions of the iPhone's context driver out of
 * cocoa_vk_ctx.m into ctx_cut.h.
 * usage: switch_test <folder with the looks> [anything: say more] */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <dlfcn.h>

#include <boolean.h>
#include <retro_timers.h>
#include <string/stdstring.h>

#include "configuration.h"
#include "retroarch.h"
#include "runloop.h"
#include "verbosity.h"
#include "gfx/video_driver.h"
#include "gfx/font_driver.h"
#include "gfx/common/vulkan_common.h"
#include "record/record_driver.h"
#include "menu/menu_driver.h"

#include "screen.h"

extern video_driver_t video_vulkan;

/* ---- the rest of RetroArch, as far as the driver asks for it ---- */

static settings_t settings;
static video_driver_state_t video_st;
static runloop_state_t runloop_st;
static recording_state_t recording_st;
static struct menu_state menu_st;
static struct retro_hw_render_callback hw_render;
static const gfx_ctx_driver_t *ctx_driver;
static unsigned video_w, video_h;
static bool hdr_support;
static bool verbose;

settings_t *config_get_ptr(void)                        { return &settings; }
video_driver_state_t *video_state_get_ptr(void)         { return &video_st; }
runloop_state_t *runloop_state_get_ptr(void)            { return &runloop_st; }
recording_state_t *recording_state_get_ptr(void)        { return &recording_st; }
struct menu_state *menu_state_get_ptr(void)             { return &menu_st; }
uint32_t runloop_get_flags(void)                        { return 0; }
unsigned int retroarch_get_rotation(void)               { return 0; }
unsigned int retroarch_get_core_requested_rotation(void){ return 0; }
struct retro_hw_render_callback *video_driver_get_hw_context(void) { return &hw_render; }
void video_driver_set_hdr_support(void)                 { hdr_support = true; }
void video_driver_unset_hdr_support(void)               { hdr_support = false; }
bool video_driver_supports_hdr(void)                    { return hdr_support; }
bool video_driver_supports_rgba(void)                   { return true; }
bool video_driver_test_all_flags(enum display_flags f)  { (void)f; return false; }
void video_driver_get_size(unsigned *w, unsigned *h)    { *w = video_w; *h = video_h; }
void video_driver_set_size(unsigned w, unsigned h)      { video_w = w; video_h = h; }
float video_driver_get_aspect_ratio(void)               { return (float)video_w / (float)video_h; }
float video_driver_get_core_aspect(void)                { return 1.0f; }
float video_driver_get_original_fps(void)               { return 60.0f; }
retro_time_t video_driver_get_frame_time_delta_usec(void) { return 16667; }
void video_driver_set_gpu_api_devices(enum gfx_ctx_api api, struct string_list *l) { (void)api; (void)l; }
size_t video_driver_set_gpu_api_version_string(const char *s) { return strlen(s); }
bool video_context_driver_set(const gfx_ctx_driver_t *d) { ctx_driver = d; return true; }
void video_context_driver_free(void)                    { ctx_driver = NULL; }
bool video_context_driver_get_refresh_rate(float *r)    { *r = 60.0f; return true; }
bool video_context_driver_get_flags(gfx_ctx_flags_t *f) { f->flags = 0; return true; }
void font_driver_init_osd(void *d, const video_info_t *v, bool a, bool b, enum font_driver_render_api api) { (void)d; (void)v; (void)a; (void)b; (void)api; }
void font_driver_free_osd(void)                         { }
void font_driver_render_msg(void *d, const char *m, const struct font_params *p, void *f) { (void)d; (void)m; (void)p; (void)f; }

const char *msg_hash_to_str(enum msg_hash_enums m)      { (void)m; return "RetroArch"; }

static void fullscreen(struct video_viewport *vp, unsigned w, unsigned h)
{
   vp->x = vp->y = 0;
   vp->width  = vp->full_width  = w;
   vp->height = vp->full_height = h;
}
void video_viewport_get_scaled_integer(struct video_viewport *vp, unsigned w, unsigned h, float aspect, bool keep, bool ydown)
{ (void)aspect; (void)keep; (void)ydown; fullscreen(vp, w, h); }
void video_viewport_get_scaled_aspect2(struct video_viewport *vp, unsigned w, unsigned h, bool ydown, float device, float desired)
{ (void)ydown; (void)device; (void)desired; fullscreen(vp, w, h); }

const gfx_ctx_driver_t *video_context_driver_init(bool shared, settings_t *s, void *data, const gfx_ctx_driver_t *ctx, const char *ident,
      enum gfx_ctx_api api, unsigned major, unsigned minor, bool hw, void **ctx_data)
{
   (void)shared; (void)s; (void)ident; (void)hw;
   return (ctx->bind_api(data, api, major, minor) && (*ctx_data = ctx->init(data))) ? ctx : NULL;
}

#define LOGGER(name, on) void name(const char *fmt, ...) { if (on) { va_list ap; va_start(ap, fmt); printf("   "); vprintf(fmt, ap); va_end(ap); } }
LOGGER(RARCH_LOG, verbose)
LOGGER(RARCH_DBG, verbose)
LOGGER(RARCH_WARN, true)
LOGGER(RARCH_ERR, true)
void manic_game_log(const char *tag, const char *fmt, ...)
{
   va_list ap;
   if (!verbose)
      return;
   va_start(ap, fmt);
   printf("   %s: ", tag);
   vprintf(fmt, ap);
   printf("\n");
   va_end(ap);
}

dylib_t dylib_load(const char *path)                    { (void)path; return (dylib_t)&screen; }
void dylib_close(dylib_t lib)                           { (void)lib; }
function_t dylib_proc(dylib_t lib, const char *name)
{
   (void)lib;
   return !strcmp(name, "vkGetInstanceProcAddr") ? (function_t)screen_get_instance_proc_addr() : NULL;
}

/* ---- the iPhone's context driver: the functions about the screen are the real ones ---- */

static void cocoa_vk_gfx_ctx_get_video_size(void *data, unsigned *width, unsigned *height)
{
   (void)data;
   *width  = screen_width;
   *height = screen_height;
}

#include "ctx_cut.h"

static void *ctx_init(void *video_driver)
{
   cocoa_vk_ctx_data_t *c = (cocoa_vk_ctx_data_t*)calloc(1, sizeof(*c));
   (void)video_driver;
   if (!vulkan_context_init(&c->vk, VULKAN_WSI_MVK_IOS))
      abort();
   return c;
}
static bool ctx_bind_api(void *data, enum gfx_ctx_api api, unsigned major, unsigned minor) { (void)data; (void)api; (void)major; (void)minor; return true; }
static bool ctx_set_video_mode(void *data, unsigned width, unsigned height, bool fullscreen)
{
   cocoa_vk_ctx_data_t *c = (cocoa_vk_ctx_data_t*)data;
   (void)fullscreen;
   c->width  = width;
   c->height = height;
   return vulkan_surface_create(&c->vk, VULKAN_WSI_MVK_IOS, NULL, &screen, width, height, c->swap_interval);
}
static enum gfx_ctx_api ctx_get_api(void *data) { (void)data; return GFX_CTX_VULKAN_API; }

const gfx_ctx_driver_t gfx_ctx_null = {
   .init = ctx_init, .destroy = cocoa_vk_gfx_ctx_destroy, .get_api = ctx_get_api, .bind_api = ctx_bind_api,
   .swap_interval = cocoa_vk_gfx_ctx_swap_interval, .set_video_mode = ctx_set_video_mode,
   .get_video_size = cocoa_vk_gfx_ctx_get_video_size, .check_window = cocoa_vk_gfx_ctx_check_window,
   .set_resize = cocoa_vk_gfx_ctx_set_resize, .swap_buffers = cocoa_vk_gfx_ctx_swap_buffers,
   .get_context_data = cocoa_vk_gfx_ctx_get_context_data, .ident = "cocoavk",
};

/* ---- playing ---- */

static void *vk;
static const video_poke_interface_t *poke;
static uint64_t frames;
static bool fast;
static const char *looks;
static const char *look; /* NULL: none */

static const char *look_path(const char *name)
{
   static char path[1024];
   if (!name)
      return NULL;
   snprintf(path, sizeof(path), "%s/%s.slangp", looks, name);
   return path;
}
const char *video_shader_get_current_shader_preset(void) { return look_path(look); }

static void frame(unsigned n)
{
   /* a game picture: greys from black to white, and the colours */
   static uint32_t game[8 * 8];
   video_frame_info_t info;
   unsigned x, y;
   for (y = 0; y < 8; y++)
      for (x = 0; x < 8; x++)
      {
         unsigned v  = (y * 8 + x) * 255 / 31;
         game[y * 8 + x] = y < 4 ? 0xff000000u | v * 0x010101u
            : 0xff000000u | (x & 1 ? 0xff0000u : 0) | (x & 2 ? 0xff00u : 0) | (x & 4 ? 0xffu : 0) >> (y - 4);
      }
   while (n--)
   {
      video_vulkan.alive(vk);
      memset(&info, 0, sizeof(info));
      info.width                       = video_w;
      info.height                      = video_h;
      info.shader_active               = true;
      info.hdr_enable                  = settings.bools.video_hdr_enable;
      info.input_driver_nonblock_state = fast;
      info.refresh_rate                = 60.0f;
      if (!video_vulkan.frame(vk, game, 8, 8, frames++, 8 * 4, NULL, &info))
      {
         printf("FAIL: the driver gave up on a frame (%s)\n", screen_step);
         exit(1);
      }
   }
}

static void start(bool hdr, float nits, const char *with)
{
   video_info_t video;
   input_driver_t *input = NULL;
   void *input_data      = NULL;
   memset(&video, 0, sizeof(video));
   video.vsync         = true;
   video.swap_interval = 1;
   video.fullscreen    = true;
   video.rgb32         = true;
   video.input_scale   = 1;
   fast   = false;
   frames = 0;
   look   = with;
   settings.bools.video_vsync                   = true;
   settings.bools.video_hdr_enable              = hdr;
   settings.bools.video_hdr_expand_gamut        = true;
   settings.bools.video_shader_enable           = true;
   settings.floats.video_hdr_max_nits           = 1000.0f;
   settings.floats.video_hdr_paper_white_nits   = nits;
   settings.floats.video_hdr_display_contrast   = 5.0f;
   settings.uints.video_max_swapchain_images    = 3;
   strlcpy(settings.arrays.video_context_driver, "cocoavk", sizeof(settings.arrays.video_context_driver));
   if (!(vk = video_vulkan.init(&video, &input, &input_data)))
   {
      printf("FAIL: the driver doesn't start\n");
      exit(1);
   }
   video_vulkan.poke_interface(vk, &poke);
   frame(4);
}

static void stop(void) { video_vulkan.free(vk); vk = NULL; }

/* as -[RetroArch_iOS setHDREnabled:paperWhiteNits:vividColors:] does while a game runs */
static void set_hdr(bool on, float nits)
{
   settings.floats.video_hdr_paper_white_nits = nits;
   settings.bools.video_hdr_enable            = on;
   poke->set_hdr_paper_white_nits(vk, nits);
}
static void set_look(const char *name)
{
   look = name;
   video_vulkan.set_shader(vk, name ? RARCH_SHADER_SLANG : RARCH_SHADER_NONE, look_path(name));
}
static void set_fast(bool on) { fast = on; video_vulkan.set_nonblock_state(vk, on, false, 1); }
static void turn(void) { unsigned w = screen_width; screen_width = screen_height; screen_height = w; }

/* ---- comparing ---- */

static unsigned failures;

typedef struct
{
   screen_t shown;
   uint8_t *picture; /* what the app gets for a save state: B, G, R, from the bottom line up */
} shot_t;

/* as -[RetroArch_iOS snapshot:] does: draws the frame again and reads it, a few tries */
void video_driver_cached_frame(void) { frame(1); }
static uint8_t *take_picture(void)
{
   uint8_t *p = (uint8_t*)calloc(video_w * video_h, 3);
   int tries  = fast ? 10 : 3;
   while (tries--)
   {
      video_driver_cached_frame();
      if (video_vulkan.read_viewport(vk, p, false))
         return p;
   }
   free(p);
   return NULL;
}

static shot_t keep(void)
{
   shot_t s;
   size_t n       = (size_t)screen.width * screen.height * 4;
   s.shown        = screen;
   s.shown.pixels = (uint32_t*)malloc(n);
   memcpy(s.shown.pixels, screen.pixels, n);
   s.picture      = take_picture();
   if (!s.picture)
   {
      printf("FAIL: no picture for a save state (%s)\n", screen_step);
      exit(1);
   }
   return s;
}

static unsigned picture_differs(const uint8_t *a, const uint8_t *b, unsigned n, unsigned allowed)
{
   unsigned i, wrong = 0;
   for (i = 0; i < n; i++)
      if ((unsigned)abs((int)a[i] - (int)b[i]) > allowed)
         wrong++;
   return wrong;
}

static const char *kind(const screen_t *s)
{
   return s->colour_space == VK_COLOR_SPACE_HDR10_ST2084_EXT ? "HDR10" : "SDR";
}

/* what the eye sees of a grey: in nits; an SDR screen's white is shown as 200 here */
static double light(const screen_t *s, uint32_t p)
{
   if (s->colour_space == VK_COLOR_SPACE_HDR10_ST2084_EXT)
   {
      double v = ((p >> 10) & 1023) / 1023.0;
      double e = pow(v, 1.0 / 78.84375);
      double a = e - 0.8359375;
      return 10000.0 * pow((a > 0 ? a : 0) / (18.8515625 - 18.6875 * e), 1.0 / 0.1593017578125);
   }
   return s->format == VK_FORMAT_A2B10G10R10_UNORM_PACK32
      ? 200.0 * pow(((p >> 10) & 1023) / 1023.0, 2.2) : 200.0 * pow(((p >> 8) & 255) / 255.0, 2.2);
}

static void same(const char *what, const shot_t *shot)
{
   const screen_t *want = &shot->shown;
   uint8_t *picture     = NULL;
   size_t i, n = (size_t)want->width * want->height, wrong = 0, first = 0;
   bool ok     = screen.width == want->width && screen.height == want->height
      && screen.format == want->format && screen.colour_space == want->colour_space;
   if (screen.width == want->width && screen.height == want->height)
      for (i = 0; i < n; i++)
         if (screen.pixels[i] != want->pixels[i] && !wrong++)
            first = i;
   if (ok && !wrong)
   {
      unsigned bad = !(picture = take_picture()) ? ~0u : picture_differs(picture, shot->picture, (unsigned)n * 3, 0);
      free(picture);
      if (!bad)
      {
         printf("ok: %s (%ux%u, %s)\n", what, screen.width, screen.height, kind(&screen));
         return;
      }
      failures++;
      printf("FAIL: %s: the screen is right, the save state's picture isn't (%d of %zu values)\n", what, (int)bad, n * 3);
      return;
   }
   failures++;
   printf("FAIL: %s: %ux%u %s (format %d) instead of %ux%u %s (format %d), %zu of %zu pixels wrong", what,
         screen.width, screen.height, kind(&screen), screen.format, want->width, want->height, kind(want), want->format, wrong, n);
   if (screen.width == want->width && screen.height == want->height)
   {
      size_t white = (want->height * 7 / 16) * want->width + want->width * 15 / 16; /* the white square */
      size_t grey  = (want->height * 3 / 16) * want->width + want->width * 15 / 16; /* the middle grey */
      printf("; white shows as %.0f nits instead of %.0f, middle grey as %.1f instead of %.1f",
            light(&screen, screen.pixels[white]), light(want, want->pixels[white]),
            light(&screen, screen.pixels[grey]), light(want, want->pixels[grey]));
      (void)first;
   }
   printf("\n");
}

static shot_t fresh(bool hdr, float nits, const char *with)
{
   shot_t s;
   start(hdr, nits, with);
   s = keep();
   stop();
   return s;
}

#define STEP(s) do { screen_step = s; if (verbose) printf("-- %s\n", s); } while (0)

int main(int argc, char **argv)
{
   shot_t sdr, hdr, sdr_crt, hdr_crt, hdr_bright, sdr_look, hdr_look, hdr_two, sdr_wide, hdr_wide, hdr_crt_wide, hdr_two_wide;
   unsigned before;
   looks   = argc > 1 ? argv[1] : ".";
   verbose = argc > 2;
   if (!screen_get_instance_proc_addr() || !screen_has_gpu())
   {
      printf("SKIPPED: no Vulkan here (apt-get install mesa-vulkan-drivers vulkan-validationlayers)\n");
      return 0;
   }
   printf("Vulkan's own checker: %s\n", screen_has_validation() ? "on" : "not installed (only pictures are compared)");

   STEP("games started with each setting");
   sdr        = fresh(false, 200, NULL);
   hdr        = fresh(true,  200, NULL);
   hdr_bright = fresh(true,  300, NULL);
   sdr_crt    = fresh(false, 200, "crt");
   hdr_crt    = fresh(true,  200, "crt");
   sdr_look   = fresh(false, 200, "hdrlook");
   hdr_look   = fresh(true,  200, "hdrlook");
   hdr_two    = fresh(true,  200, "two");
   turn();
   sdr_wide     = fresh(false, 200, NULL);
   hdr_wide     = fresh(true,  200, NULL);
   hdr_crt_wide = fresh(true,  200, "crt");
   hdr_two_wide = fresh(true,  200, "two");
   turn();
   if (sdr.shown.colour_space != VK_COLOR_SPACE_SRGB_NONLINEAR_KHR || hdr.shown.colour_space != VK_COLOR_SPACE_HDR10_ST2084_EXT)
   {
      printf("FAIL: a game started with HDR isn't shown in HDR, or the other way around\n");
      return 1;
   }
   {
      unsigned n = sdr.shown.width * sdr.shown.height * 3;
      unsigned a = picture_differs(sdr.picture, hdr.picture, n, 1), b = picture_differs(sdr_crt.picture, hdr_crt.picture, n, 1);
      if (a || b)
      {
         failures++;
         printf("FAIL: a save state's picture looks different with HDR on (%u and %u of %u values)\n", a, b, n);
      }
      else
         printf("ok: a save state's picture is the same with and without HDR\n");
   }

   STEP("HDR on, no look");
   start(false, 200, NULL);
   set_hdr(true, 200);  frame(3); same("HDR switched on", &hdr);
   STEP("HDR brightness");
   set_hdr(true, 300);  frame(3); same("HDR brightness changed", &hdr_bright);
   STEP("HDR off, no look");
   set_hdr(false, 200); frame(3); same("HDR switched off", &sdr);
   set_hdr(true, 200);  frame(3); same("HDR switched on again", &hdr);
   STEP("turning with HDR");
   turn();              frame(3); same("the phone turned, with HDR", &hdr_wide);
   set_hdr(false, 200); frame(3); same("HDR switched off while turned", &sdr_wide);
   turn();              frame(3); same("turned back, without HDR", &sdr);
   stop();

   STEP("a game started with HDR");
   start(true, 200, NULL);
   set_hdr(false, 200); frame(3); same("started with HDR, switched off", &sdr);
   set_hdr(true, 200);  frame(3); same("started with HDR, off and on", &hdr);
   stop();

   STEP("with a CRT look");
   start(false, 200, "crt");
   set_hdr(true, 200);  frame(3); same("a CRT look, HDR switched on", &hdr_crt);
   turn();              frame(3); same("a CRT look, HDR, turned", &hdr_crt_wide);
   turn();              frame(3);
   set_hdr(false, 200); frame(3); same("a CRT look, HDR switched off", &sdr_crt);
   set_look("two");     frame(3);
   set_hdr(true, 200);  frame(3); same("a look in two steps, HDR switched on", &hdr_two);
   turn();              frame(3); same("a look in two steps, turned", &hdr_two_wide);
   turn();              frame(3); same("a look in two steps, turned back", &hdr_two);
   stop();

   STEP("the look taken off after HDR was switched");
   start(false, 200, NULL);
   set_look("crt");     frame(3); same("a CRT look chosen during the game", &sdr_crt);
   set_hdr(true, 200);  frame(3); same("then HDR on", &hdr_crt);
   set_look(NULL);      frame(3); same("then the look taken off", &hdr);
   set_look("crt");     frame(3); same("and chosen again", &hdr_crt);
   set_hdr(false, 200); frame(3);
   set_look(NULL);      frame(3); same("HDR off, then the look taken off", &sdr);
   stop();

   STEP("a look that makes HDR itself");
   start(false, 200, "hdrlook");
   set_hdr(true, 200);  frame(3); same("an HDR look, HDR switched on", &hdr_look);
   set_hdr(false, 200); frame(3); same("an HDR look, HDR switched off", &sdr_look);
   set_look("crt");     frame(3);
   set_hdr(true, 200);  frame(3); same("then a CRT look, HDR on", &hdr_crt);
   stop();
   STEP("an HDR look replaced while HDR is off");
   start(true, 200, "hdrlook");
   set_hdr(false, 200); frame(3);
   set_look("crt");     frame(3); same("started with an HDR look; HDR off, a CRT look", &sdr_crt);
   set_hdr(true, 200);  frame(3); same("then HDR on again", &hdr_crt);
   set_look(NULL);      frame(3); same("then no look", &hdr);
   stop();

   STEP("fast-forward");
   start(false, 200, NULL);
   before = screen.swapchains;
   set_fast(true);      frame(3);
   set_hdr(true, 200);  frame(3);
   set_fast(false);     frame(3); same("HDR switched on while fast-forwarding", &hdr);
   set_fast(true);      frame(3);
   turn();              frame(3);
   turn();              frame(3);
   set_hdr(false, 200); frame(3);
   set_fast(false);     frame(3); same("turned twice and HDR off while fast-forwarding", &sdr);
   if (screen.swapchains - before > 4)
   {
      failures++;
      printf("FAIL: %u swapchains made, 4 are needed (HDR on, turned twice, HDR off)\n", screen.swapchains - before);
   }
   stop();

   STEP("a screen without HDR");
   screen_offers_hdr = false;
   start(false, 200, "crt");
   before = screen.swapchains;
   set_hdr(true, 200);  frame(10); same("HDR wanted on a screen without HDR", &sdr_crt);
   if (screen.swapchains != before)
   {
      failures++;
      printf("FAIL: %u swapchains made for nothing on a screen without HDR\n", screen.swapchains - before);
   }
   stop();
   screen_offers_hdr = true;

   STEP("a setting that didn't change");
   start(true, 200, "crt");
   before = screen.swapchains;
   set_hdr(true, 120);  frame(3);
   set_hdr(true, 200);  frame(10); same("only the brightness changed and back", &hdr_crt);
   if (screen.swapchains != before)
   {
      failures++;
      printf("FAIL: %u swapchains made for a brightness change\n", screen.swapchains - before);
   }
   stop();

   if (screen_errors)
      printf("Vulkan errors: %u\n", screen_errors);
   printf("%s: %u wrong\n", failures ? "FAILED" : "passed", failures);
   return failures ? 1 : 0;
}
