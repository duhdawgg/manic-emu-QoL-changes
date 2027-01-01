/* The few types the extracted code needs, in place of RetroArch's and Apple's headers. */
typedef int64_t retro_time_t;
typedef struct observer { void (*call)(struct observer*, int, void*); bool valid; } *CFRunLoopObserverRef;
typedef int CFRunLoopActivity;
enum { kCFRunLoopBeforeWaiting, kCFRunLoopCommonModes };
enum { RUNLOOP_FLAG_PAUSED = 1, RUNLOOP_FLAG_FASTMOTION = 2, RUNLOOP_FLAG_SLOWMOTION = 4, RUNLOOP_FLAG_IDLE = 8 };
enum { CMD_EVENT_PAUSE, CMD_EVENT_UNPAUSE, CMD_EVENT_RESUME, CMD_EVENT_MENU_SAVE_CURRENT_CONFIG };
enum { RETRO_CORE_FLAG_INITED = 1 };
#define RETRO_HW_FRAME_BUFFER_VALID ((void*)-1)
typedef struct { void *context_audio_data; } audio_driver_state_t;
typedef struct { struct { bool video_shader_enable; } bools; } settings_t;
struct retro_callbacks { void (*frame_cb)(const void*, unsigned, unsigned, size_t); };
typedef struct { struct retro_callbacks retro_ctx; struct { unsigned flags; } current_core; } runloop_state_t;
typedef struct { void *data; } recording_state_t;
typedef struct { const void *frame_cache_data; unsigned frame_cache_width, frame_cache_height; size_t frame_cache_pitch; } video_driver_state_t;
#define manic_game_log log_line
