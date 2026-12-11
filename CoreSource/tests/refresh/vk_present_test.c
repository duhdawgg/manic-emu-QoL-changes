/* The 120 Hz option's frame times on the Vulkan side (Linux): the block of
 * gfx/common/vulkan_common.c that collects them (vk_block.inc, extracted by run.sh), with a
 * stand-in for MoltenVK's vkGetPastPresentationTimingGOOGLE that behaves like MoltenVK 1.2.8's
 * MVKSwapchain::getPastPresentationTiming (hands out the oldest, removes them, VK_INCOMPLETE
 * when more are left), and libretro-common's real rthreads for the lock. */

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <pthread.h>

#include <boolean.h>
#include <retro_miscellaneous.h>
#include <rthreads/rthreads.h>
#define VK_NO_PROTOTYPES /* as RetroArch's vksym.h: the functions come from the loader */
#include <vulkan/vulkan_core.h>

static int failures;
#define CHECK(cond, ...) do { if (!(cond)) { failures++; printf("FAIL %s:%d: ", __FILE__, __LINE__); \
   printf(__VA_ARGS__); printf("\n"); } } while (0)

/* what vulkan_common.c has around the block */
#define VK_DATA_FLAG_EMULATING_MAILBOX (1 << 4)
typedef struct
{
   struct { VkDevice device; } context;
   VkSwapchainKHR swapchain;
   uint8_t flags;
} gfx_ctx_vulkan_data_t;
#define RARCH_LOG(...) do { } while (0)

/* MoltenVK's history (kMaxPresentationHistory = 60) */
#define HISTORY_MAX 60
static VkPastPresentationTimingGOOGLE history[HISTORY_MAX];
static uint32_t history_count, history_head;
static int fake_calls;
static VkDevice expected_device = (VkDevice)(uintptr_t)0x1000;
static VkSwapchainKHR expected_swapchain = (VkSwapchainKHR)(uintptr_t)0x2000;
static pthread_mutex_t history_lock = PTHREAD_MUTEX_INITIALIZER;

static void mvk_presented(uint64_t ns)
{
   pthread_mutex_lock(&history_lock);
   if (history_count < HISTORY_MAX)
      history_count++;
   else
      history_head = (history_head + 1) % HISTORY_MAX;
   history[(history_head + history_count - 1) % HISTORY_MAX].actualPresentTime = ns;
   pthread_mutex_unlock(&history_lock);
}

static VKAPI_ATTR VkResult VKAPI_CALL fake_get_past_presentation_timing(VkDevice device,
      VkSwapchainKHR swapchain, uint32_t *pCount, VkPastPresentationTimingGOOGLE *pTimings)
{
   uint32_t n, i;
   VkResult res;
   fake_calls++;
   if (device != expected_device || swapchain != expected_swapchain)
   {
      failures++;
      printf("FAIL: called with the wrong device or swapchain\n");
   }
   pthread_mutex_lock(&history_lock);
   if (!pTimings)
   {
      *pCount = history_count;
      pthread_mutex_unlock(&history_lock);
      return VK_SUCCESS;
   }
   n   = history_count < *pCount ? history_count : *pCount;
   res = (*pCount >= history_count) ? VK_SUCCESS : VK_INCOMPLETE;
   *pCount = n;
   for (i = 0; i < n; i++)
   {
      pTimings[i] = history[history_head];
      history_head = (history_head + 1) % HISTORY_MAX;
      history_count--;
   }
   pthread_mutex_unlock(&history_lock);
   return res;
}

static bool give_function = true;
static PFN_vkVoidFunction vkGetDeviceProcAddr(VkDevice device, const char *name)
{
   (void)device;
   if (give_function && !strcmp(name, "vkGetPastPresentationTimingGOOGLE"))
      return (PFN_vkVoidFunction)fake_get_past_presentation_timing;
   return NULL;
}

#include "vk_block.inc"

static void present_frames(gfx_ctx_vulkan_data_t *vk, uint64_t *t, uint64_t gap_ns, int n, int per_collect)
{
   int i, k;
   for (i = 0; i < n; i++)
   {
      for (k = 0; k < per_collect; k++)
      {
         *t += gap_ns;
         mvk_presented(*t);
      }
      manic_vulkan_collect_present_times(vk); /* vulkan_present, after vkQueuePresentKHR */
   }
}

static int stop_thread; /* __atomic: TSan checks the test itself too */
static void *presenter(void *arg)
{
   gfx_ctx_vulkan_data_t *vk = (gfx_ctx_vulkan_data_t *)arg;
   uint64_t t = 5000000000ULL;
   while (!__atomic_load_n(&stop_thread, __ATOMIC_ACQUIRE))
      present_frames(vk, &t, 8333333ULL, 1, 1);
   return NULL;
}

int main(void)
{
   gfx_ctx_vulkan_data_t vk;
   manic_present_stats_t s;
   uint64_t t = 1000000000ULL;
   pthread_t th;
   unsigned total;
   int i;

   memset(&vk, 0, sizeof(vk));
   vk.context.device = expected_device;
   vk.swapchain      = expected_swapchain;

   /* before any device: nothing, no crash */
   CHECK(!manic_vulkan_take_present_stats(&s) && s.gaps == 0, "stats before init");
   manic_vulkan_collect_present_times(&vk);
   CHECK(fake_calls == 0, "collected before init");

   /* a device without the extension: no function, nothing collected */
   give_function = false;
   manic_vulkan_init_present_times(&vk);
   present_frames(&vk, &t, 16666667ULL, 10, 1);
   CHECK(fake_calls == 0, "called without the function");
   CHECK(!manic_vulkan_take_present_stats(&s) && s.gaps == 0, "stats without the function");
   history_count = 0;

   /* with it: 60 Hz, one at a time */
   give_function = true;
   manic_vulkan_init_present_times(&vk);
   present_frames(&vk, &t, 16666667ULL, 31, 1);
   CHECK(manic_vulkan_take_present_stats(&s), "function not reported");
   CHECK(s.gaps == 30 && s.gaps_60 == 30 && s.gaps_120 == 0, "60 Hz: %u %u %u", s.gaps, s.gaps_60, s.gaps_120);
   CHECK(history_count == 0, "history not drained (%u left)", history_count);
   /* the counts start over, the last time is kept: the next gap still counts */
   present_frames(&vk, &t, 8333333ULL, 1, 1);
   manic_vulkan_take_present_stats(&s);
   CHECK(s.gaps == 1 && s.gaps_120 == 1, "gap across a take: %u %u", s.gaps, s.gaps_120);

   /* several at once, and more than one batch (16) per call: up to 60 waiting */
   present_frames(&vk, &t, 8333333ULL, 1, 50);
   manic_vulkan_take_present_stats(&s);
   CHECK(s.gaps == 50 && s.gaps_120 == 50 && history_count == 0, "50 at once: %u %u, %u left", s.gaps, s.gaps_120, history_count);
   present_frames(&vk, &t, 8333333ULL, 1, 80); /* MoltenVK keeps the last 60 */
   manic_vulkan_take_present_stats(&s);
   /* 59: the gap from the last one taken to the oldest kept spans the 20 dropped (175 ms) */
   CHECK(s.gaps == 59 && s.gaps_120 == 59 && history_count == 0, "80 waiting: %u gaps, %u left", s.gaps, history_count);

   /* emulated mailbox (fast-forward): not collected, MoltenVK keeps them */
   vk.flags = VK_DATA_FLAG_EMULATING_MAILBOX;
   i = fake_calls;
   present_frames(&vk, &t, 4000000ULL, 10, 1);
   CHECK(fake_calls == i, "collected during emulated mailbox");
   vk.flags = 0;
   history_count = 0; /* a new swapchain after fast-forward starts with no history */
   manic_vulkan_take_present_stats(&s);

   /* no swapchain: not collected */
   vk.swapchain = VK_NULL_HANDLE;
   i = fake_calls;
   present_frames(&vk, &t, 8333333ULL, 3, 1);
   CHECK(fake_calls == i, "collected without a swapchain");
   vk.swapchain = expected_swapchain;
   history_count = 0;

   /* a new device: counts and last time start over */
   manic_vulkan_init_present_times(&vk);
   CHECK(manic_vulkan_take_present_stats(&s) && s.gaps == 0 && s.last_ns == 0, "init didn't start over");

   /* presents on another thread while the frontend takes the counts (the lock) */
   __atomic_store_n(&stop_thread, 0, __ATOMIC_RELEASE);
   pthread_create(&th, NULL, presenter, &vk);
   total = 0;
   for (i = 0; i < 20000000 && total < 20000; i++)
   {
      manic_vulkan_take_present_stats(&s);
      total += s.gaps;
      CHECK(s.gaps == s.gaps_120, "threaded: %u gaps, %u at 120", s.gaps, s.gaps_120);
   }
   CHECK(total >= 20000, "threaded: only %u gaps counted", total);
   __atomic_store_n(&stop_thread, 1, __ATOMIC_RELEASE);
   pthread_join(th, NULL);
   printf("  threaded: %u gaps counted while taking them %d times\n", total, i);

   if (failures)
   {
      printf("%d check(s) failed\n", failures);
      return 1;
   }
   printf("vk_present_test: all checks passed\n");
   return 0;
}
