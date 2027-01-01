/* The pretend screen: see screen.h. Everything that isn't about the screen goes to the real Vulkan. */
#include <dlfcn.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define VK_NO_PROTOTYPES
#define VK_USE_PLATFORM_METAL_EXT
#include <vulkan/vulkan.h>

#include "screen.h"

#define IMAGES 4
#define CHECK(x) do { if (!(x)) { fprintf(stderr, "screen.c:%d: %s failed (%s)\n", __LINE__, #x, screen_step); abort(); } } while (0)

screen_t screen;
unsigned screen_width = 96, screen_height = 200; /* 12 and 25 per game pixel: no pixel sits on a border */
bool screen_offers_hdr = true;
unsigned screen_errors;
const char *screen_step = "start";

typedef struct
{
   VkImage image[IMAGES];
   VkDeviceMemory memory[IMAGES];
   bool held[IMAGES];
   uint32_t count, next;
   VkExtent2D extent;
   VkFormat format;
   VkColorSpaceKHR colour_space;
} swapchain_t;

static PFN_vkGetInstanceProcAddr real_gipa;
static PFN_vkGetDeviceProcAddr real_gdpa;
static VkInstance instance;
static VkPhysicalDevice gpu;
static VkDevice device;
static VkQueue queue;
static VkCommandPool pool;
static VkDebugUtilsMessengerEXT messenger;
/* On the phone MoltenVK takes care of several threads using the queue; here this lock does. */
static pthread_mutex_t queue_lock;

static PFN_vkVoidFunction inst(const char *name)
{
   PFN_vkVoidFunction f = real_gipa(instance, name);
   CHECK(f);
   return f;
}
#define I(name) ((PFN_##name)inst(#name))
#define D(name) ((PFN_##name)real_gdpa(device, #name))

static VkBool32 VKAPI_CALL on_message(VkDebugUtilsMessageSeverityFlagBitsEXT severity, VkDebugUtilsMessageTypeFlagsEXT type,
      const VkDebugUtilsMessengerCallbackDataEXT *data, void *user)
{
   static char seen[64][96];
   static unsigned n;
   unsigned i;
   const char *id = data->pMessageIdName ? data->pMessageIdName : "?";
   (void)type; (void)user;
   if (!(severity & VK_DEBUG_UTILS_MESSAGE_SEVERITY_ERROR_BIT_EXT))
      return VK_FALSE;
   screen_errors++;
   for (i = 0; i < n; i++)
      if (!strcmp(seen[i], id))
         return VK_FALSE;
   if (n < 64)
      snprintf(seen[n++], sizeof(seen[0]), "%s", id);
   fprintf(stderr, "   Vulkan error (%s): %s\n      %.420s\n", screen_step, id, data->pMessage);
   return VK_FALSE;
}

bool screen_has_validation(void)
{
   PFN_vkEnumerateInstanceLayerProperties f = (PFN_vkEnumerateInstanceLayerProperties)real_gipa(NULL, "vkEnumerateInstanceLayerProperties");
   VkLayerProperties layers[64];
   uint32_t n = 64, i;
   if (f(&n, layers) < 0)
      return false;
   for (i = 0; i < n; i++)
      if (!strcmp(layers[i].layerName, "VK_LAYER_KHRONOS_validation"))
         return true;
   return false;
}

bool screen_has_gpu(void)
{
   PFN_vkCreateInstance create = (PFN_vkCreateInstance)real_gipa(NULL, "vkCreateInstance");
   VkInstanceCreateInfo info;
   uint32_t n = 0;
   memset(&info, 0, sizeof(info));
   info.sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO;
   if (!create || create(&info, NULL, &instance) != VK_SUCCESS)
      return false;
   I(vkEnumeratePhysicalDevices)(instance, &n, NULL);
   I(vkDestroyInstance)(instance, NULL);
   instance = VK_NULL_HANDLE;
   return n > 0;
}

/* ---- the instance and the device: the real ones, plus what the phone has ---- */

static const char *const phone_extensions[] = { "VK_EXT_metal_surface", "VK_EXT_swapchain_colorspace" };

static VkResult VKAPI_CALL my_EnumerateInstanceExtensionProperties(const char *layer, uint32_t *count, VkExtensionProperties *out)
{
   PFN_vkEnumerateInstanceExtensionProperties f = (PFN_vkEnumerateInstanceExtensionProperties)real_gipa(NULL, "vkEnumerateInstanceExtensionProperties");
   uint32_t n = 0, i;
   VkResult r = f(layer, &n, NULL);
   if (r != VK_SUCCESS)
      return r;
   if (out)
   {
      uint32_t real = n;
      CHECK(*count >= n + 2);
      r = f(layer, &real, out);
      for (i = 0; i < 2; i++)
      {
         memset(&out[n + i], 0, sizeof(out[0]));
         strcpy(out[n + i].extensionName, phone_extensions[i]);
      }
   }
   *count = n + 2;
   return r;
}

static VkResult VKAPI_CALL my_CreateInstance(const VkInstanceCreateInfo *info, const VkAllocationCallbacks *a, VkInstance *out)
{
   PFN_vkCreateInstance f = (PFN_vkCreateInstance)real_gipa(NULL, "vkCreateInstance");
   static const char *const layer = "VK_LAYER_KHRONOS_validation";
   const char *names[32];
   VkInstanceCreateInfo mine = *info;
   uint32_t n = 0, i;
   bool validation = screen_has_validation();
   VkResult r;

   for (i = 0; i < info->enabledExtensionCount; i++)
      if (strcmp(info->ppEnabledExtensionNames[i], phone_extensions[0]) && strcmp(info->ppEnabledExtensionNames[i], phone_extensions[1]))
         names[n++] = info->ppEnabledExtensionNames[i];
   if (validation)
   {
      names[n++]                = "VK_EXT_debug_utils";
      mine.enabledLayerCount    = 1;
      mine.ppEnabledLayerNames  = &layer;
   }
   mine.enabledExtensionCount   = n;
   mine.ppEnabledExtensionNames = names;
   r = f(&mine, a, out);
   if (r != VK_SUCCESS)
      return r;
   instance  = *out;
   real_gdpa = (PFN_vkGetDeviceProcAddr)real_gipa(instance, "vkGetDeviceProcAddr");
   if (validation)
   {
      VkDebugUtilsMessengerCreateInfoEXT m;
      memset(&m, 0, sizeof(m));
      m.sType           = VK_STRUCTURE_TYPE_DEBUG_UTILS_MESSENGER_CREATE_INFO_EXT;
      m.messageSeverity = VK_DEBUG_UTILS_MESSAGE_SEVERITY_ERROR_BIT_EXT;
      m.messageType     = VK_DEBUG_UTILS_MESSAGE_TYPE_VALIDATION_BIT_EXT;
      m.pfnUserCallback = on_message;
      CHECK(I(vkCreateDebugUtilsMessengerEXT)(instance, &m, NULL, &messenger) == VK_SUCCESS);
   }
   return r;
}

static void VKAPI_CALL my_DestroyInstance(VkInstance i, const VkAllocationCallbacks *a)
{
   PFN_vkDestroyInstance f = I(vkDestroyInstance);
   if (messenger)
      I(vkDestroyDebugUtilsMessengerEXT)(i, messenger, NULL);
   messenger = VK_NULL_HANDLE;
   f(i, a);
   instance = VK_NULL_HANDLE;
}

static VkResult VKAPI_CALL my_CreateDevice(VkPhysicalDevice g, const VkDeviceCreateInfo *info, const VkAllocationCallbacks *a, VkDevice *out)
{
   VkCommandPoolCreateInfo p;
   VkResult r = I(vkCreateDevice)(g, info, a, out);
   if (r != VK_SUCCESS)
      return r;
   gpu    = g;
   device = *out;
   D(vkGetDeviceQueue)(device, info->pQueueCreateInfos[0].queueFamilyIndex, 0, &queue);
   memset(&p, 0, sizeof(p));
   p.sType            = VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO;
   p.queueFamilyIndex = info->pQueueCreateInfos[0].queueFamilyIndex;
   CHECK(D(vkCreateCommandPool)(device, &p, NULL, &pool) == VK_SUCCESS);
   return r;
}

static void VKAPI_CALL my_DestroyDevice(VkDevice d, const VkAllocationCallbacks *a)
{
   PFN_vkDestroyDevice f = D(vkDestroyDevice);
   D(vkDestroyCommandPool)(d, pool, NULL);
   f(d, a);
   device = VK_NULL_HANDLE;
}

static VkResult VKAPI_CALL my_QueueSubmit(VkQueue q, uint32_t n, const VkSubmitInfo *s, VkFence f)
{
   VkResult r;
   pthread_mutex_lock(&queue_lock);
   r = D(vkQueueSubmit)(q, n, s, f);
   pthread_mutex_unlock(&queue_lock);
   return r;
}

static VkResult VKAPI_CALL my_QueueWaitIdle(VkQueue q)
{
   VkResult r;
   pthread_mutex_lock(&queue_lock);
   r = D(vkQueueWaitIdle)(q);
   pthread_mutex_unlock(&queue_lock);
   return r;
}

static VkResult VKAPI_CALL my_DeviceWaitIdle(VkDevice d)
{
   VkResult r;
   pthread_mutex_lock(&queue_lock);
   r = D(vkDeviceWaitIdle)(d);
   pthread_mutex_unlock(&queue_lock);
   return r;
}

/* ---- the screen ---- */

static VkResult VKAPI_CALL my_CreateMetalSurface(VkInstance i, const VkMetalSurfaceCreateInfoEXT *info, const VkAllocationCallbacks *a, VkSurfaceKHR *out)
{
   (void)i; (void)info; (void)a;
   *out = (VkSurfaceKHR)(uintptr_t)0x5c4ee;
   return VK_SUCCESS;
}

static void VKAPI_CALL my_DestroySurface(VkInstance i, VkSurfaceKHR s, const VkAllocationCallbacks *a) { (void)i; (void)s; (void)a; }

static VkResult VKAPI_CALL my_SurfaceSupport(VkPhysicalDevice g, uint32_t family, VkSurfaceKHR s, VkBool32 *out)
{
   (void)g; (void)family; (void)s;
   *out = VK_TRUE;
   return VK_SUCCESS;
}

static VkResult VKAPI_CALL my_SurfaceCapabilities(VkPhysicalDevice g, VkSurfaceKHR s, VkSurfaceCapabilitiesKHR *out)
{
   (void)g; (void)s;
   memset(out, 0, sizeof(*out));
   out->minImageCount           = 2;
   out->maxImageCount           = 3;
   out->currentExtent.width     = screen_width;
   out->currentExtent.height    = screen_height;
   out->minImageExtent.width    = out->minImageExtent.height = 1;
   out->maxImageExtent.width    = out->maxImageExtent.height = 16384;
   out->maxImageArrayLayers     = 1;
   out->supportedTransforms     = VK_SURFACE_TRANSFORM_IDENTITY_BIT_KHR;
   out->currentTransform        = VK_SURFACE_TRANSFORM_IDENTITY_BIT_KHR;
   out->supportedCompositeAlpha = VK_COMPOSITE_ALPHA_OPAQUE_BIT_KHR;
   out->supportedUsageFlags     = ~0u;
   return VK_SUCCESS;
}

static VkResult VKAPI_CALL my_SurfaceFormats(VkPhysicalDevice g, VkSurfaceKHR s, uint32_t *count, VkSurfaceFormatKHR *out)
{
   static const VkSurfaceFormatKHR all[] = {
      { VK_FORMAT_B8G8R8A8_UNORM,           VK_COLOR_SPACE_SRGB_NONLINEAR_KHR },
      { VK_FORMAT_B8G8R8A8_SRGB,            VK_COLOR_SPACE_SRGB_NONLINEAR_KHR },
      { VK_FORMAT_A2B10G10R10_UNORM_PACK32, VK_COLOR_SPACE_SRGB_NONLINEAR_KHR },
      { VK_FORMAT_B8G8R8A8_UNORM,           VK_COLOR_SPACE_HDR10_ST2084_EXT },
      { VK_FORMAT_A2B10G10R10_UNORM_PACK32, VK_COLOR_SPACE_HDR10_ST2084_EXT },
   };
   uint32_t n = screen_offers_hdr ? 5 : 3;
   (void)g; (void)s;
   if (out)
      memcpy(out, all, n * sizeof(all[0]));
   *count = n;
   return VK_SUCCESS;
}

static VkResult VKAPI_CALL my_PresentModes(VkPhysicalDevice g, VkSurfaceKHR s, uint32_t *count, VkPresentModeKHR *out)
{
   (void)g; (void)s;
   if (out)
      out[0] = VK_PRESENT_MODE_FIFO_KHR;
   *count = 1;
   return VK_SUCCESS;
}

static uint32_t memory_type(uint32_t bits, VkMemoryPropertyFlags want)
{
   VkPhysicalDeviceMemoryProperties p;
   uint32_t i;
   I(vkGetPhysicalDeviceMemoryProperties)(gpu, &p);
   for (i = 0; i < p.memoryTypeCount; i++)
      if ((bits & (1u << i)) && (p.memoryTypes[i].propertyFlags & want) == want)
         return i;
   CHECK(!"memory type");
   return 0;
}

static VkResult VKAPI_CALL my_CreateSwapchain(VkDevice d, const VkSwapchainCreateInfoKHR *info, const VkAllocationCallbacks *a, VkSwapchainKHR *out)
{
   swapchain_t *s = (swapchain_t*)calloc(1, sizeof(*s));
   uint32_t i;
   (void)a;
   CHECK(info->imageExtent.width == screen_width && info->imageExtent.height == screen_height);
   CHECK(info->minImageCount >= 2 && info->minImageCount <= 3);
   s->count        = info->minImageCount;
   s->extent       = info->imageExtent;
   s->format       = info->imageFormat;
   s->colour_space = info->imageColorSpace;
   for (i = 0; i < s->count; i++)
   {
      VkImageCreateInfo ii;
      VkMemoryRequirements req;
      VkMemoryAllocateInfo mi;
      memset(&ii, 0, sizeof(ii));
      ii.sType         = VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO;
      ii.imageType     = VK_IMAGE_TYPE_2D;
      ii.format        = info->imageFormat;
      ii.extent.width  = info->imageExtent.width;
      ii.extent.height = info->imageExtent.height;
      ii.extent.depth  = ii.mipLevels = ii.arrayLayers = 1;
      ii.samples       = VK_SAMPLE_COUNT_1_BIT;
      ii.usage         = info->imageUsage | VK_IMAGE_USAGE_TRANSFER_SRC_BIT;
      CHECK(D(vkCreateImage)(d, &ii, NULL, &s->image[i]) == VK_SUCCESS);
      D(vkGetImageMemoryRequirements)(d, s->image[i], &req);
      memset(&mi, 0, sizeof(mi));
      mi.sType           = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO;
      mi.allocationSize  = req.size;
      mi.memoryTypeIndex = memory_type(req.memoryTypeBits, 0);
      CHECK(D(vkAllocateMemory)(d, &mi, NULL, &s->memory[i]) == VK_SUCCESS);
      CHECK(D(vkBindImageMemory)(d, s->image[i], s->memory[i], 0) == VK_SUCCESS);
   }
   screen.swapchains++;
   *out = (VkSwapchainKHR)(uintptr_t)s;
   return VK_SUCCESS;
}

static void VKAPI_CALL my_DestroySwapchain(VkDevice d, VkSwapchainKHR sc, const VkAllocationCallbacks *a)
{
   swapchain_t *s = (swapchain_t*)(uintptr_t)sc;
   uint32_t i;
   (void)a;
   if (!s)
      return;
   my_QueueWaitIdle(queue); /* Metal keeps a texture alive while something still uses it */
   for (i = 0; i < s->count; i++)
   {
      D(vkDestroyImage)(d, s->image[i], NULL);
      D(vkFreeMemory)(d, s->memory[i], NULL);
   }
   memset(s, 0xdd, sizeof(*s));
   free(s);
}

static VkResult VKAPI_CALL my_SwapchainImages(VkDevice d, VkSwapchainKHR sc, uint32_t *count, VkImage *out)
{
   swapchain_t *s = (swapchain_t*)(uintptr_t)sc;
   (void)d;
   if (out)
      memcpy(out, s->image, s->count * sizeof(VkImage));
   *count = s->count;
   return VK_SUCCESS;
}

static VkResult VKAPI_CALL my_AcquireNextImage(VkDevice d, VkSwapchainKHR sc, uint64_t timeout, VkSemaphore sem, VkFence fence, uint32_t *index)
{
   swapchain_t *s = (swapchain_t*)(uintptr_t)sc;
   VkSubmitInfo si;
   (void)d; (void)timeout;
   CHECK(!s->held[s->next]);
   *index          = s->next;
   s->held[*index] = true;
   s->next         = (s->next + 1) % s->count;
   memset(&si, 0, sizeof(si));
   si.sType = VK_STRUCTURE_TYPE_SUBMIT_INFO;
   if (sem)
   {
      si.signalSemaphoreCount = 1;
      si.pSignalSemaphores    = &sem;
   }
   CHECK(my_QueueSubmit(queue, 1, &si, fence) == VK_SUCCESS);
   return VK_SUCCESS;
}

static void barrier(VkCommandBuffer cmd, VkImage image, VkImageLayout from, VkImageLayout to)
{
   VkImageMemoryBarrier b;
   memset(&b, 0, sizeof(b));
   b.sType               = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER;
   b.srcAccessMask       = b.dstAccessMask = VK_ACCESS_MEMORY_READ_BIT | VK_ACCESS_MEMORY_WRITE_BIT;
   b.oldLayout           = from;
   b.newLayout           = to;
   b.srcQueueFamilyIndex = b.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
   b.image               = image;
   b.subresourceRange.aspectMask = VK_IMAGE_ASPECT_COLOR_BIT;
   b.subresourceRange.levelCount = b.subresourceRange.layerCount = 1;
   D(vkCmdPipelineBarrier)(cmd, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, 0, 0, NULL, 0, NULL, 1, &b);
}

/* shows the picture: copies it from the swapchain's image, with what the swapchain says its colours mean */
static VkResult VKAPI_CALL my_QueuePresent(VkQueue q, const VkPresentInfoKHR *info)
{
   swapchain_t *s = (swapchain_t*)(uintptr_t)info->pSwapchains[0];
   uint32_t i     = info->pImageIndices[0];
   VkDeviceSize size = (VkDeviceSize)s->extent.width * s->extent.height * 4;
   VkBufferCreateInfo bi;
   VkMemoryRequirements req;
   VkMemoryAllocateInfo mi;
   VkCommandBufferAllocateInfo ai;
   VkCommandBufferBeginInfo begin;
   VkBufferImageCopy copy;
   VkSubmitInfo si;
   VkBuffer buffer;
   VkDeviceMemory memory;
   VkCommandBuffer cmd;
   VkPipelineStageFlags stage = VK_PIPELINE_STAGE_ALL_COMMANDS_BIT;
   void *data;

   CHECK(i < s->count && s->held[i]);
   memset(&bi, 0, sizeof(bi));
   bi.sType = VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO;
   bi.size  = size;
   bi.usage = VK_BUFFER_USAGE_TRANSFER_DST_BIT;
   CHECK(D(vkCreateBuffer)(device, &bi, NULL, &buffer) == VK_SUCCESS);
   D(vkGetBufferMemoryRequirements)(device, buffer, &req);
   memset(&mi, 0, sizeof(mi));
   mi.sType           = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO;
   mi.allocationSize  = req.size;
   mi.memoryTypeIndex = memory_type(req.memoryTypeBits, VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT);
   CHECK(D(vkAllocateMemory)(device, &mi, NULL, &memory) == VK_SUCCESS);
   CHECK(D(vkBindBufferMemory)(device, buffer, memory, 0) == VK_SUCCESS);

   memset(&ai, 0, sizeof(ai));
   ai.sType              = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO;
   ai.commandPool        = pool;
   ai.level              = VK_COMMAND_BUFFER_LEVEL_PRIMARY;
   ai.commandBufferCount = 1;
   CHECK(D(vkAllocateCommandBuffers)(device, &ai, &cmd) == VK_SUCCESS);
   memset(&begin, 0, sizeof(begin));
   begin.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO;
   CHECK(D(vkBeginCommandBuffer)(cmd, &begin) == VK_SUCCESS);
   barrier(cmd, s->image[i], VK_IMAGE_LAYOUT_PRESENT_SRC_KHR, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL);
   memset(&copy, 0, sizeof(copy));
   copy.imageSubresource.aspectMask = VK_IMAGE_ASPECT_COLOR_BIT;
   copy.imageSubresource.layerCount = 1;
   copy.imageExtent.width           = s->extent.width;
   copy.imageExtent.height          = s->extent.height;
   copy.imageExtent.depth           = 1;
   D(vkCmdCopyImageToBuffer)(cmd, s->image[i], VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, buffer, 1, &copy);
   CHECK(D(vkEndCommandBuffer)(cmd) == VK_SUCCESS);

   memset(&si, 0, sizeof(si));
   si.sType              = VK_STRUCTURE_TYPE_SUBMIT_INFO;
   si.waitSemaphoreCount = info->waitSemaphoreCount;
   si.pWaitSemaphores    = info->pWaitSemaphores;
   si.pWaitDstStageMask  = &stage;
   si.commandBufferCount = 1;
   si.pCommandBuffers    = &cmd;
   CHECK(my_QueueSubmit(q, 1, &si, VK_NULL_HANDLE) == VK_SUCCESS);
   CHECK(my_QueueWaitIdle(q) == VK_SUCCESS);

   CHECK(D(vkMapMemory)(device, memory, 0, size, 0, &data) == VK_SUCCESS);
   screen.width        = s->extent.width;
   screen.height       = s->extent.height;
   screen.format       = s->format;
   screen.colour_space = s->colour_space;
   screen.pixels       = (uint32_t*)realloc(screen.pixels, size);
   memcpy(screen.pixels, data, size);
   screen.shown++;
   D(vkUnmapMemory)(device, memory);

   D(vkFreeCommandBuffers)(device, pool, 1, &cmd);
   D(vkDestroyBuffer)(device, buffer, NULL);
   D(vkFreeMemory)(device, memory, NULL);
   s->held[i] = false;
   if (info->pResults)
      info->pResults[0] = VK_SUCCESS;
   return VK_SUCCESS;
}

/* ---- who gets what ---- */

static PFN_vkVoidFunction mine(const char *name)
{
   static const struct { const char *name; PFN_vkVoidFunction f; } all[] = {
#define M(n, f) { #n, (PFN_vkVoidFunction)f }
      M(vkEnumerateInstanceExtensionProperties, my_EnumerateInstanceExtensionProperties),
      M(vkCreateInstance, my_CreateInstance),
      M(vkDestroyInstance, my_DestroyInstance),
      M(vkCreateDevice, my_CreateDevice),
      M(vkDestroyDevice, my_DestroyDevice),
      M(vkQueueSubmit, my_QueueSubmit),
      M(vkQueueWaitIdle, my_QueueWaitIdle),
      M(vkDeviceWaitIdle, my_DeviceWaitIdle),
      M(vkCreateMetalSurfaceEXT, my_CreateMetalSurface),
      M(vkDestroySurfaceKHR, my_DestroySurface),
      M(vkGetPhysicalDeviceSurfaceSupportKHR, my_SurfaceSupport),
      M(vkGetPhysicalDeviceSurfaceCapabilitiesKHR, my_SurfaceCapabilities),
      M(vkGetPhysicalDeviceSurfaceFormatsKHR, my_SurfaceFormats),
      M(vkGetPhysicalDeviceSurfacePresentModesKHR, my_PresentModes),
      M(vkCreateSwapchainKHR, my_CreateSwapchain),
      M(vkDestroySwapchainKHR, my_DestroySwapchain),
      M(vkGetSwapchainImagesKHR, my_SwapchainImages),
      M(vkAcquireNextImageKHR, my_AcquireNextImage),
      M(vkQueuePresentKHR, my_QueuePresent),
#undef M
   };
   unsigned i;
   for (i = 0; i < sizeof(all) / sizeof(all[0]); i++)
      if (!strcmp(all[i].name, name))
         return all[i].f;
   return NULL;
}

static PFN_vkVoidFunction VKAPI_CALL my_GetDeviceProcAddr(VkDevice d, const char *name)
{
   PFN_vkVoidFunction f = mine(name);
   return f ? f : real_gdpa(d, name);
}

static PFN_vkVoidFunction VKAPI_CALL my_GetInstanceProcAddr(VkInstance i, const char *name)
{
   PFN_vkVoidFunction f;
   if (!strcmp(name, "vkGetInstanceProcAddr"))
      return (PFN_vkVoidFunction)my_GetInstanceProcAddr;
   if (!strcmp(name, "vkGetDeviceProcAddr"))
      return (PFN_vkVoidFunction)my_GetDeviceProcAddr;
   f = mine(name);
   return f ? f : real_gipa(i, name);
}

void *screen_get_instance_proc_addr(void)
{
   if (!real_gipa)
   {
      pthread_mutexattr_t a;
      void *lib = dlopen("libvulkan.so.1", RTLD_NOW | RTLD_GLOBAL);
      if (!lib)
         return NULL;
      real_gipa = (PFN_vkGetInstanceProcAddr)dlsym(lib, "vkGetInstanceProcAddr");
      pthread_mutexattr_init(&a);
      pthread_mutexattr_settype(&a, PTHREAD_MUTEX_RECURSIVE);
      pthread_mutex_init(&queue_lock, &a);
   }
   return (void*)my_GetInstanceProcAddr;
}
