/* Manic EMU QoL build: nothing draws while the app is in the background.
 *
 * iOS refuses work for the GPU then, and one refused frame costs the game its picture for good:
 * MoltenVK marks the Vulkan device as lost (MVKQueue::handleMTLCommandBufferError, Metal's error 7;
 * read in the 1.2.8 this app contains) and RetroArch has no way back from that. With OpenGL ES, iOS
 * closes the whole app. The app pauses the game when it's left, but a game can be resumed after that
 * (a menu that finishes closing, a saved spot that finishes loading), and a DS game that's online
 * isn't paused at all. So the frame loop, resume and whatever else draws ask here first.
 * Tested by CoreSource/tests/background/run.sh. */

#ifndef MANIC_BACKGROUND_H__
#define MANIC_BACKGROUND_H__

#include <boolean.h>

/* ui/drivers/ui_cocoatouch.m. Main thread only. */
bool manic_app_in_background(void);

#endif
