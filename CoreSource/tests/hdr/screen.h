/* A pretend phone screen under RetroArch's own Vulkan driver, for the tests (Linux, software Vulkan).
 *
 * RetroArch's files (gfx/drivers/vulkan.c, gfx/common/vulkan_common.c, gfx/drivers_shader) are compiled as they
 * are and run on lavapipe. Only what belongs to the iPhone is replaced: the screen and its swapchain. The pretend
 * screen offers what MoltenVK offers on the phone (8 bit SDR and HDR10), and keeps what was last shown on it:
 * size, format, colour space and every pixel. So a test can compare "HDR switched during the game" with "game
 * started with HDR", the picture the eye would see. */
#ifndef MANIC_TEST_SCREEN_H
#define MANIC_TEST_SCREEN_H

#include <stdint.h>
#include <stdbool.h>

typedef struct
{
   unsigned width, height;
   int format;          /* VkFormat of the swapchain it was shown with */
   int colour_space;    /* VkColorSpaceKHR, same */
   uint32_t *pixels;    /* as the swapchain holds them, width * height */
   unsigned shown;      /* frames shown so far */
   unsigned swapchains; /* swapchains made so far */
} screen_t;

extern screen_t screen;
extern unsigned screen_width, screen_height; /* turn the phone: swap these */
extern bool screen_offers_hdr;
extern unsigned screen_errors;               /* Vulkan errors seen by the validation layer */
extern const char *screen_step;              /* named in those errors */

/* the library RetroArch "loads": gives it our vkGetInstanceProcAddr */
void *screen_get_instance_proc_addr(void);
/* is there a (software) graphics card here? */
bool screen_has_gpu(void);
/* is the validation layer there, so that wrong Vulkan use is seen too? */
bool screen_has_validation(void);

#endif
