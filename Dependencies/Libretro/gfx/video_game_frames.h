/* Manic EMU QoL build: the FPS counter's game rate for cores that don't count their own frames
 * (mGBA: GB, GBC, GBA). It counts the software frames that differ from the frame before. A frame
 * the core repeats (no data) counts as unchanged; hardware-rendered frames can't be looked at, so
 * they count neither way (the rate is then unknown).
 *
 * Included only by video_driver.c (like audio_ff_stretch.h by audio_driver.c, so the Xcode
 * project doesn't change), which decides when it runs: only while the FPS counter asks for it.
 * Self-contained so it can be tested on Linux (CoreSource/tests/fps/run.sh). */
#ifndef VIDEO_GAME_FRAMES_H__
#define VIDEO_GAME_FRAMES_H__

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

/* Bigger frames aren't compared (unknown rate): mGBA's are at most 256x224 (Super Game Boy
 * borders) at 4 bytes per pixel, 224 KiB. */
#define VIDEO_GAME_FRAMES_MAX_BYTES (4u * 1024u * 1024u)

typedef struct video_game_frames
{
   uint8_t *last;        /* copy of the last software frame, rows packed */
   size_t last_cap;      /* bytes allocated for it */
   size_t row_bytes;     /* bytes per row of the copy; 0 = there is no copy */
   unsigned height;      /* rows in the copy */
   uint64_t changed;     /* frames that differed from the frame before */
   uint64_t classified;  /* frames counted as changed or unchanged */
} video_game_frames_t;

/* Nothing to compare the next frame with (a new game, a hardware frame, a frame too big). */
static void video_game_frames_forget(video_game_frames_t *g)
{
   g->row_bytes = 0;
   g->height    = 0;
}

static void video_game_frames_free(video_game_frames_t *g)
{
   free(g->last);
   g->last     = NULL;
   g->last_cap = 0;
   video_game_frames_forget(g);
}

/* One frame as the core handed it over: data NULL = the core repeats the last frame,
 * hw = a hardware-rendered frame (RETRO_HW_FRAME_BUFFER_VALID). */
static void video_game_frames_add(video_game_frames_t *g, const void *data, bool hw,
      unsigned width, unsigned height, size_t pitch, unsigned bytes_per_pixel)
{
   const uint8_t *src = (const uint8_t*)data;
   size_t row_bytes   = (size_t)width * bytes_per_pixel;
   unsigned y;

   if (hw)
   {
      video_game_frames_forget(g);
      return;
   }

   if (!src)
   {
      /* A repeat is unchanged, as long as what it repeats was looked at. */
      if (g->row_bytes)
         g->classified++;
      return;
   }

   if (     !row_bytes
         || !height
         || pitch < row_bytes
         || row_bytes > VIDEO_GAME_FRAMES_MAX_BYTES / height)
   {
      video_game_frames_forget(g);
      return;
   }

   if (g->row_bytes == row_bytes && g->height == height)
   {
      /* Same size: compare row by row; from the first row that differs on, take the new rows. */
      for (y = 0; y < height; y++)
      {
         if (memcmp(g->last + (size_t)y * row_bytes, src + (size_t)y * pitch, row_bytes))
            break;
      }
      g->classified++;
      if (y < height)
      {
         g->changed++;
         for (; y < height; y++)
            memcpy(g->last + (size_t)y * row_bytes, src + (size_t)y * pitch, row_bytes);
      }
      return;
   }

   /* The first frame, or a new size (counts as changed when there was a frame before). */
   if (row_bytes * height > g->last_cap)
   {
      uint8_t *buf = (uint8_t*)realloc(g->last, row_bytes * height);
      if (!buf)
      {
         video_game_frames_forget(g);
         return;
      }
      g->last     = buf;
      g->last_cap = row_bytes * height;
   }
   for (y = 0; y < height; y++)
      memcpy(g->last + (size_t)y * row_bytes, src + (size_t)y * pitch, row_bytes);
   if (g->row_bytes)
   {
      g->classified++;
      g->changed++;
   }
   g->row_bytes = row_bytes;
   g->height    = height;
}

#endif
