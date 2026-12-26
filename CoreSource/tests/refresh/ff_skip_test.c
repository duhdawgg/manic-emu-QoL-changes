/* How many frames fast-forward shows: the real frame skip block of gfx/video_driver.c
 * (ff_skip.inc, extracted by run.sh), with the frame limiter's times and 1 ms of jitter. */
#include <stdint.h>
#include <stdio.h>
#include <math.h>
#include <stdbool.h>

typedef int64_t retro_time_t;
static struct { uint16_t frame_time_target; } video_info;
static int32_t frame_time_accumulator;
static int8_t  nonblock_active;
static retro_time_t last_time;

static bool frame(retro_time_t new_time)
{
   bool render_frame = true;
   {
#include "ff_skip.inc"
   }
   last_time = new_time;
   return render_frame;
}

int main(void)
{
   static const double fps[] = { 239, 240, 299, 300, 360, 419, 420, 480, 150, 90 };
   static const int    hz[]  = { 120, 60 };
   int failures = 0;
   unsigned i, h, rng = 1;
   for (h = 0; h < 2; h++)
      for (i = 0; i < sizeof(fps) / sizeof(fps[0]); i++)
      {
         long n = 0, k;
         double want = fps[i] < hz[h] ? fps[i] : hz[h], got;
         video_info.frame_time_target = (uint16_t)(1000000.0f / hz[h]);
         frame_time_accumulator = 0; nonblock_active = 0; last_time = 0;
         for (k = 1; k <= (long)(fps[i] * 20); k++)
         {
            rng = rng * 1103515245u + 12345u;
            n += frame((retro_time_t)(k * 1000000.0 / fps[i]) + (rng >> 16) % 1000);
         }
         got = n / 20.0;
         printf("  %3.0f fps on %3d Hz: %.1f shown\n", fps[i], hz[h], got);
         if (fabs(got - want) > want * 0.03) { printf("FAIL\n"); failures++; }
      }
   return failures ? 1 : 0;
}
