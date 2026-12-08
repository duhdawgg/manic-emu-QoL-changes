// Minimal headless libretro frontend for testing melonDS DS's OpenGL renderer.
// Creates an EGL surfaceless context (OpenGL ES 3.0 like iOS, or desktop GL 3.3 core),
// renders into a frontend-owned FBO (non-zero, like iOS), and dumps frames as PPM.
//
// usage: lrh <core.so> <rom> <gles|gl> <frames> <outprefix> <dumpframes,...> [key=value ...]
#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <sys/stat.h>
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GLES3/gl3.h>
#include "libretro.h"

static struct {
    void (*init)(void); void (*deinit)(void);
    void (*set_environment)(retro_environment_t); void (*set_video_refresh)(retro_video_refresh_t);
    void (*set_audio_sample)(retro_audio_sample_t); void (*set_audio_sample_batch)(retro_audio_sample_batch_t);
    void (*set_input_poll)(retro_input_poll_t); void (*set_input_state)(retro_input_state_t);
    bool (*load_game)(const struct retro_game_info*); void (*unload_game)(void);
    void (*run)(void); void (*get_system_av_info)(struct retro_system_av_info*);
    void (*get_system_info)(struct retro_system_info*);
    size_t (*serialize_size)(void); bool (*serialize)(void*, size_t); bool (*unserialize)(const void*, size_t);
} core;

static const char* opt_keys[256]; static const char* opt_vals[256]; static int nopts;
static struct retro_hw_render_callback hw; static bool hw_requested;
static bool use_gles = true;
static GLuint fbo, color_rb, depth_rb; static int fb_w, fb_h;
static int frame_no; static const char* outprefix; static int dump[64], ndump;
static long audio_frames; static double run_ms[100000];
static int last_w, last_h; static bool last_hw;
static char sysdir[512], savedir[512];
static unsigned pixfmt = RETRO_PIXEL_FORMAT_0RGB1555;
static int log_level_min = RETRO_LOG_WARN;
static bool vars_updated;
static bool game_loaded, pending_context_reset;
static void set_opt(const char* key, const char* val)
{
    for (int i = 0; i < nopts; i++) if (!strcmp(opt_keys[i], key)) { opt_vals[i] = val; vars_updated = true; return; }
    opt_keys[nopts] = key; opt_vals[nopts++] = val; vars_updated = true;
}

static void core_log(enum retro_log_level level, const char* fmt, ...)
{
    if ((int)level < log_level_min) return;
    va_list ap; va_start(ap, fmt);
    fprintf(stderr, "[core %d] ", level); vfprintf(stderr, fmt, ap);
    va_end(ap);
}

static uintptr_t get_fb(void) { return fbo; }
static retro_proc_address_t get_proc(const char* sym) { return (retro_proc_address_t)eglGetProcAddress(sym); }

// The frontend's framebuffer, sized the way RetroArch's OpenGL driver (gl2.c) sizes it: a
// square, the next power of two above the larger of the core's max_width/max_height, with a
// depth (or depth+stencil) renderbuffer only if the core asked for one. A framebuffer larger
// than LRH_MAX_FBO (default 4096, what a phone can afford) fails the run.
static unsigned next_pow2(unsigned v) { unsigned p = 1; while (p < v) p <<= 1; return p; }
static void make_fbo(unsigned max_w, unsigned max_h)
{
    int size = (int)next_pow2(max_w > max_h ? max_w : max_h);
    int limit = getenv("LRH_MAX_FBO") ? atoi(getenv("LRH_MAX_FBO")) : 4096;
    if (size > limit) {
        fprintf(stderr, "[lrh] FAIL: the core's maximum output %ux%u needs a %dx%d frontend framebuffer (limit %d)\n",
                max_w, max_h, size, size, limit);
        exit(3);
    }
    if (fbo && size <= fb_w) return;
    if (!fbo) { glGenFramebuffers(1, &fbo); glGenRenderbuffers(1, &color_rb); glGenRenderbuffers(1, &depth_rb); }
    fb_w = fb_h = size;
    glBindFramebuffer(GL_FRAMEBUFFER, fbo);
    glBindRenderbuffer(GL_RENDERBUFFER, color_rb);
    glRenderbufferStorage(GL_RENDERBUFFER, GL_RGBA8, fb_w, fb_h);
    glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_RENDERBUFFER, color_rb);
    bool depth = hw_requested && hw.depth, stencil = hw_requested && hw.stencil;
    if (depth) {
        glBindRenderbuffer(GL_RENDERBUFFER, depth_rb);
        glRenderbufferStorage(GL_RENDERBUFFER, stencil ? GL_DEPTH24_STENCIL8 : GL_DEPTH_COMPONENT16, fb_w, fb_h);
        glFramebufferRenderbuffer(GL_FRAMEBUFFER, stencil ? GL_DEPTH_STENCIL_ATTACHMENT : GL_DEPTH_ATTACHMENT, GL_RENDERBUFFER, depth_rb);
    } else {
        glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_DEPTH_STENCIL_ATTACHMENT, GL_RENDERBUFFER, 0);
    }
    if (glCheckFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE) { fprintf(stderr, "frontend FBO incomplete\n"); exit(2); }
    fprintf(stderr, "[lrh] frontend FBO %u: %dx%d (core max %ux%u), depth %s\n", fbo, fb_w, fb_h, max_w, max_h,
            depth ? (stencil ? "+stencil" : "16-bit") : "none");
}

static bool env(unsigned cmd, void* data)
{
    switch (cmd & 0xFFFF)
    {
    case RETRO_ENVIRONMENT_GET_LOG_INTERFACE: ((struct retro_log_callback*)data)->log = core_log; return true;
    case RETRO_ENVIRONMENT_SET_PIXEL_FORMAT: pixfmt = *(unsigned*)data; return true;
    case RETRO_ENVIRONMENT_GET_SYSTEM_DIRECTORY: *(const char**)data = sysdir; return true;
    case RETRO_ENVIRONMENT_GET_SAVE_DIRECTORY: *(const char**)data = savedir; return true;
    case RETRO_ENVIRONMENT_GET_CORE_OPTIONS_VERSION: *(unsigned*)data = 2; return true;
    case RETRO_ENVIRONMENT_SET_CORE_OPTIONS_V2: case RETRO_ENVIRONMENT_SET_CORE_OPTIONS_V2_INTL:
    case RETRO_ENVIRONMENT_SET_CORE_OPTIONS_DISPLAY: case RETRO_ENVIRONMENT_SET_CORE_OPTIONS_UPDATE_DISPLAY_CALLBACK:
    case RETRO_ENVIRONMENT_SET_VARIABLES: case RETRO_ENVIRONMENT_SET_CORE_OPTIONS: case RETRO_ENVIRONMENT_SET_CORE_OPTIONS_INTL:
        return true;
    case RETRO_ENVIRONMENT_GET_VARIABLE: {
        struct retro_variable* v = data;
        for (int i = 0; i < nopts; i++) if (!strcmp(opt_keys[i], v->key)) { v->value = opt_vals[i]; return true; }
        v->value = NULL; return false;
    }
    case RETRO_ENVIRONMENT_GET_VARIABLE_UPDATE: *(bool*)data = vars_updated; vars_updated = false; return true;
    case RETRO_ENVIRONMENT_GET_PREFERRED_HW_RENDER: *(unsigned*)data = use_gles ? RETRO_HW_CONTEXT_OPENGLES3 : RETRO_HW_CONTEXT_OPENGL_CORE; return true;
    case RETRO_ENVIRONMENT_SET_HW_RENDER: {
        struct retro_hw_render_callback* cb = data;
        if (cb->context_type == RETRO_HW_CONTEXT_NONE) { hw_requested = false; return true; }
        bool ok = use_gles ? (cb->context_type == RETRO_HW_CONTEXT_OPENGLES3 || cb->context_type == RETRO_HW_CONTEXT_OPENGLES_VERSION)
                           : (cb->context_type == RETRO_HW_CONTEXT_OPENGL_CORE || cb->context_type == RETRO_HW_CONTEXT_OPENGL);
        fprintf(stderr, "[lrh] SET_HW_RENDER type=%d %u.%u -> %s\n", cb->context_type, cb->version_major, cb->version_minor, ok ? "ok" : "rejected");
        if (!ok) return false;
        cb->get_current_framebuffer = get_fb;
        cb->get_proc_address = get_proc;
        hw = *cb; hw_requested = true;
        if (game_loaded) pending_context_reset = true; // RetroArch reinits the driver, then calls context_reset
        return true;
    }
    case RETRO_ENVIRONMENT_SET_GEOMETRY: return true;
    case RETRO_ENVIRONMENT_SET_SYSTEM_AV_INFO: {
        // RetroArch reinitializes its video driver here, recreating the framebuffer.
        const struct retro_system_av_info* av = data;
        if (game_loaded) make_fbo(av->geometry.max_width, av->geometry.max_height);
        return true;
    }
    case RETRO_ENVIRONMENT_GET_INPUT_BITMASKS: return true;
    case RETRO_ENVIRONMENT_GET_LANGUAGE: *(unsigned*)data = RETRO_LANGUAGE_ENGLISH; return true;
    case RETRO_ENVIRONMENT_SET_CONTROLLER_INFO: case RETRO_ENVIRONMENT_SET_INPUT_DESCRIPTORS:
    case RETRO_ENVIRONMENT_SET_SUBSYSTEM_INFO: case RETRO_ENVIRONMENT_SET_CONTENT_INFO_OVERRIDE:
    case RETRO_ENVIRONMENT_SET_MEMORY_MAPS: case RETRO_ENVIRONMENT_SET_SUPPORT_NO_GAME:
    case RETRO_ENVIRONMENT_SET_SERIALIZATION_QUIRKS: case RETRO_ENVIRONMENT_SET_PERFORMANCE_LEVEL:
    case RETRO_ENVIRONMENT_SET_MESSAGE: case RETRO_ENVIRONMENT_SET_MESSAGE_EXT:
    case RETRO_ENVIRONMENT_SET_AUDIO_BUFFER_STATUS_CALLBACK: case RETRO_ENVIRONMENT_SET_MINIMUM_AUDIO_LATENCY:
        return true;
    default: return false;
    }
}

static void write_ppm(const char* path, const uint8_t* rgba, int w, int h, int stride, bool flip)
{
    FILE* f = fopen(path, "wb"); fprintf(f, "P6\n%d %d\n255\n", w, h);
    for (int y = 0; y < h; y++) {
        const uint8_t* row = rgba + (size_t)(flip ? h - 1 - y : y) * stride;
        for (int x = 0; x < w; x++) fwrite(row + x * 4, 1, 3, f);
    }
    fclose(f);
}

static bool want_dump(void) { for (int i = 0; i < ndump; i++) if (dump[i] == frame_no) return true; return false; }

static void video(const void* data, unsigned w, unsigned h, size_t pitch)
{
    last_w = w; last_h = h; last_hw = (data == RETRO_HW_FRAME_BUFFER_VALID);
    if (!want_dump() || !data) return;
    char path[600]; snprintf(path, sizeof path, "%s_f%04d.ppm", outprefix, frame_no);
    if (data == RETRO_HW_FRAME_BUFFER_VALID) {
        uint8_t* px = malloc((size_t)w * h * 4);
        glBindFramebuffer(GL_READ_FRAMEBUFFER, fbo);
        glPixelStorei(GL_PACK_ALIGNMENT, 4);
        glReadPixels(0, 0, w, h, GL_RGBA, GL_UNSIGNED_BYTE, px);
        write_ppm(path, px, w, h, w * 4, true); // bottom-left origin
        free(px);
    } else {
        uint8_t* px = malloc((size_t)w * h * 4);
        for (unsigned y = 0; y < h; y++) for (unsigned x = 0; x < w; x++) {
            uint32_t c = ((const uint32_t*)((const uint8_t*)data + y * pitch))[x];
            uint8_t* o = px + (y * w + x) * 4; o[0] = c >> 16; o[1] = c >> 8; o[2] = c; o[3] = 255;
        }
        write_ppm(path, px, w, h, w * 4, false);
        free(px);
    }
    fprintf(stderr, "[lrh] frame %d: %ux%u %s -> %s\n", frame_no, w, h, last_hw ? "hw" : "sw", path);
}
static void audio1(int16_t l, int16_t r) { (void)l; (void)r; audio_frames++; }
static size_t audiob(const int16_t* d, size_t n) { (void)d; audio_frames += n; return n; }
static void poll(void) {}
// LRH_TOUCH=x,y: hold a touch (pointer) at libretro pointer coordinates (-32767..32767).
static int16_t input(unsigned port, unsigned dev, unsigned idx, unsigned id)
{
    (void)idx;
    const char* touch = getenv("LRH_TOUCH");
    if (touch && port == 0 && dev == RETRO_DEVICE_POINTER) {
        int x = atoi(touch), y = atoi(strchr(touch, ',') + 1);
        if (id == RETRO_DEVICE_ID_POINTER_X) return (int16_t)x;
        if (id == RETRO_DEVICE_ID_POINTER_Y) return (int16_t)y;
        if (id == RETRO_DEVICE_ID_POINTER_PRESSED) return 1;
        if (id == RETRO_DEVICE_ID_POINTER_COUNT) return 1;
    }
    return 0;
}

static int gldbg_count;
static void gldbg(GLenum src, GLenum type, GLuint id, GLenum sev, GLsizei len, const GLchar* msg, const void* u)
{
    (void)src; (void)id; (void)len; (void)u;
    if (type == 0x824C /* ERROR */ || type == 0x824D /* DEPRECATED */ || type == 0x824E /* UNDEFINED */ || sev == 0x9146 /* HIGH */)
        if (gldbg_count++ < 40) fprintf(stderr, "[gl] type=0x%x sev=0x%x frame=%d: %s\n", type, sev, frame_no, msg);
}

static double now_ms(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1e3 + t.tv_nsec / 1e6; }

int main(int argc, char** argv)
{
    if (argc < 7) { fprintf(stderr, "usage\n"); return 1; }
    use_gles = !strcmp(argv[3], "gles");
    int frames = atoi(argv[4]); outprefix = argv[5];
    for (char* t = strtok(argv[6], ","); t; t = strtok(NULL, ",")) dump[ndump++] = atoi(t);
    for (int i = 7; i < argc; i++) { char* eq = strchr(argv[i], '='); *eq = 0; opt_keys[nopts] = argv[i]; opt_vals[nopts++] = eq + 1; }
    if (getenv("LRH_LOG")) log_level_min = atoi(getenv("LRH_LOG"));
    snprintf(sysdir, sizeof sysdir, "%s_sys", outprefix); snprintf(savedir, sizeof savedir, "%s_save", outprefix);
    mkdir(sysdir, 0755); mkdir(savedir, 0755);

    // EGL surfaceless context
    PFNEGLGETPLATFORMDISPLAYEXTPROC gpd = (void*)eglGetProcAddress("eglGetPlatformDisplayEXT");
    EGLDisplay d = gpd(EGL_PLATFORM_SURFACELESS_MESA, EGL_DEFAULT_DISPLAY, NULL);
    EGLint maj, min; if (!eglInitialize(d, &maj, &min)) { fprintf(stderr, "egl init\n"); return 1; }
    eglBindAPI(use_gles ? EGL_OPENGL_ES_API : EGL_OPENGL_API);
    EGLint ca[] = {EGL_RENDERABLE_TYPE, use_gles ? EGL_OPENGL_ES3_BIT : EGL_OPENGL_BIT, EGL_NONE}; EGLConfig c; EGLint n;
    eglChooseConfig(d, ca, &c, 1, &n);
    EGLint dbg = getenv("LRH_GLDEBUG") ? EGL_TRUE : EGL_FALSE;
    EGLint cxg[] = {EGL_CONTEXT_MAJOR_VERSION, 3, EGL_CONTEXT_MINOR_VERSION, 0, EGL_CONTEXT_OPENGL_DEBUG, dbg, EGL_NONE};
    EGLint cxd[] = {EGL_CONTEXT_MAJOR_VERSION, 3, EGL_CONTEXT_MINOR_VERSION, 3, EGL_CONTEXT_OPENGL_PROFILE_MASK, EGL_CONTEXT_OPENGL_CORE_PROFILE_BIT, EGL_CONTEXT_OPENGL_DEBUG, dbg, EGL_NONE};
    EGLContext ctx = eglCreateContext(d, n ? c : NULL, EGL_NO_CONTEXT, use_gles ? cxg : cxd);
    if (!ctx) { fprintf(stderr, "ctx fail 0x%x\n", eglGetError()); return 1; }
    eglMakeCurrent(d, EGL_NO_SURFACE, EGL_NO_SURFACE, ctx);
    fprintf(stderr, "[lrh] %s / %s\n", glGetString(GL_VERSION), glGetString(GL_RENDERER));
    if (dbg) {
        typedef void (*cbt)(GLenum, GLenum, GLuint, GLenum, GLsizei, const GLchar*, const void*);
        void (*setcb)(cbt, const void*) = (void*)eglGetProcAddress("glDebugMessageCallbackKHR");
        if (!setcb) setcb = (void*)eglGetProcAddress("glDebugMessageCallback");
        if (setcb) { glEnable(0x8242 /* GL_DEBUG_OUTPUT_SYNCHRONOUS */); glEnable(0x92E0 /* GL_DEBUG_OUTPUT */); setcb(gldbg, NULL); fprintf(stderr, "[lrh] GL debug output on\n"); }
    }

    void* h = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL); if (!h) { fprintf(stderr, "%s\n", dlerror()); return 1; }
#define L(n) *(void**)&core.n = dlsym(h, "retro_" #n)
    L(init); L(deinit); L(set_environment); L(set_video_refresh); L(set_audio_sample); L(set_audio_sample_batch);
    L(set_input_poll); L(set_input_state); L(load_game); L(unload_game); L(run); L(get_system_av_info); L(get_system_info);
    L(serialize_size); L(serialize); L(unserialize);
    core.set_environment(env); core.set_video_refresh(video); core.set_audio_sample(audio1); core.set_audio_sample_batch(audiob);
    core.set_input_poll(poll); core.set_input_state(input);
    core.init();

    FILE* rf = fopen(argv[2], "rb"); if (!rf) { perror(argv[2]); return 1; }
    fseek(rf, 0, SEEK_END); long sz = ftell(rf); rewind(rf);
    void* rom = malloc(sz);
    if (fread(rom, 1, sz, rf) != (size_t)sz) { fprintf(stderr, "can't read %s\n", argv[2]); return 1; }
    fclose(rf);
    struct retro_game_info gi = {argv[2], rom, (size_t)sz, NULL};
    if (!core.load_game(&gi)) { fprintf(stderr, "load_game failed\n"); return 1; }
    struct retro_system_av_info av; core.get_system_av_info(&av);
    make_fbo(av.geometry.max_width, av.geometry.max_height);
    if (hw_requested && hw.context_reset) { fprintf(stderr, "[lrh] context_reset\n"); hw.context_reset(); }
    game_loaded = true;

    // LRH_GAME_FRAMES=a,b: print how many 3D frames the core says the game finished while frames
    // a..b-1 ran (retro_manic_game_frame_count, what the FPS counter's game rate reads).
    uint64_t (*game_frames)(void) = (uint64_t (*)(void))dlsym(h, "retro_manic_game_frame_count");
    int gf_from = -1, gf_to = -1; uint64_t gf_start = 0;
    if (getenv("LRH_GAME_FRAMES")) {
        if (sscanf(getenv("LRH_GAME_FRAMES"), "%d,%d", &gf_from, &gf_to) != 2 || gf_from < 0 || gf_to <= gf_from || gf_to > frames) {
            fprintf(stderr, "[lrh] FAIL: bad LRH_GAME_FRAMES\n"); return 1;
        }
        if (!game_frames) { fprintf(stderr, "[lrh] FAIL: core doesn't export retro_manic_game_frame_count\n"); return 1; }
    }

    for (frame_no = 0; frame_no <= frames; frame_no++) {
        if (frame_no == gf_from) gf_start = game_frames();
        if (frame_no == gf_to)
            fprintf(stderr, "[lrh] game frames %d..%d: %llu\n", gf_from, gf_to, (unsigned long long)(game_frames() - gf_start));
        if (frame_no == frames) break;
        if (getenv("LRH_SAVESTATE_AT") && frame_no == atoi(getenv("LRH_SAVESTATE_AT"))) {
            size_t ss = core.serialize_size(); void* b = malloc(ss);
            bool a = core.serialize(b, ss), bb = core.unserialize(b, ss);
            fprintf(stderr, "[lrh] savestate round trip at frame %d: %s/%s (%zu bytes)\n", frame_no, a ? "ok" : "FAIL", bb ? "ok" : "FAIL", ss);
            free(b);
        }
        if (getenv("LRH_SET_AT")) {
            static char* spec; if (!spec) spec = strdup(getenv("LRH_SET_AT"));
            char* copy = strdup(spec);
            for (char* item = strtok(copy, ";"); item; item = strtok(NULL, ";")) {
                int f = atoi(item); char* kv = strchr(item, ':'); if (!kv || f != frame_no) continue;
                char* k = strdup(kv + 1); char* eq = strchr(k, '='); *eq = 0;
                fprintf(stderr, "[lrh] frame %d: set %s=%s\n", frame_no, k, eq + 1);
                set_opt(k, eq + 1);
            }
        }
        // LRH_LOAD_AT=frame:path / LRH_SAVE_AT=frame:path: load a save state from a file (e.g. one
        // made by another run with another renderer, like Manic's reload-keeping-state), or write
        // one. Both happen before that frame runs; a load comes first.
        if (getenv("LRH_LOAD_AT") && frame_no == atoi(getenv("LRH_LOAD_AT"))) {
            const char* path = strchr(getenv("LRH_LOAD_AT"), ':') + 1;
            FILE* f = fopen(path, "rb"); bool ok = false;
            if (f) {
                fseek(f, 0, SEEK_END); long n = ftell(f); rewind(f);
                void* b = malloc(n); ok = fread(b, 1, n, f) == (size_t)n && core.unserialize(b, n);
                fclose(f); free(b);
            }
            fprintf(stderr, "[lrh] frame %d: load state <- %s: %s\n", frame_no, path, ok ? "ok" : "FAIL");
        }
        if (getenv("LRH_SAVE_AT") && frame_no == atoi(getenv("LRH_SAVE_AT"))) {
            const char* path = strchr(getenv("LRH_SAVE_AT"), ':') + 1;
            size_t ss = core.serialize_size(); void* b = malloc(ss);
            bool ok = core.serialize(b, ss);
            FILE* f = fopen(path, "wb"); ok = ok && f && fwrite(b, 1, ss, f) == ss; if (f) fclose(f);
            fprintf(stderr, "[lrh] frame %d: save state -> %s: %s\n", frame_no, path, ok ? "ok" : "FAIL");
            free(b);
        }
        if (getenv("LRH_RESET_AT") && frame_no == atoi(getenv("LRH_RESET_AT"))) {
            void (*rst)(void) = dlsym(h, "retro_reset"); fprintf(stderr, "[lrh] reset at frame %d\n", frame_no); rst();
        }
        double t0 = now_ms();
        core.run();
        if (getenv("LRH_FINISH")) glFinish();
        run_ms[frame_no] = now_ms() - t0;
        if (pending_context_reset && hw.context_reset) {
            pending_context_reset = false;
            fprintf(stderr, "[lrh] frame %d: runtime context_reset\n", frame_no);
            double t1 = now_ms(); hw.context_reset(); run_ms[frame_no] += now_ms() - t1;
        }
    }
    // frame time stats (skip the first 10 frames: boot)
    double sum = 0, mx = 0; int mxi = 0; int cnt = 0;
    for (int i = 10; i < frames; i++) { sum += run_ms[i]; cnt++; if (run_ms[i] > mx) { mx = run_ms[i]; mxi = i; } }
    fprintf(stderr, "[lrh] frames=%d last=%dx%d %s audio_frames=%ld avg_ms=%.2f max_ms=%.2f (frame %d)\n",
        frames, last_w, last_h, last_hw ? "hw" : "sw", audio_frames, cnt ? sum / cnt : 0, mx, mxi);
    if (getenv("LRH_TIMES")) { FILE* tf = fopen(getenv("LRH_TIMES"), "w"); for (int i = 0; i < frames; i++) fprintf(tf, "%d %.3f\n", i, run_ms[i]); fclose(tf); }
    GLenum e = glGetError(); if (e) fprintf(stderr, "[lrh] glGetError at exit: 0x%x\n", e);
    core.unload_game(); core.deinit();
    return 0;
}
