/*
    Manic EMU QoL build: the core's own OpenGL context. See own_context.hpp.
*/

#include "own_context.hpp"

#if defined(__APPLE__)
#include <dlfcn.h>
#include <objc/message.h>
#include <objc/runtime.h>

namespace {
    id s_context = nullptr; // EAGLContext, retained by alloc/init

    id SendId(id receiver, const char* selector) {
        return reinterpret_cast<id (*)(id, SEL)>(objc_msgSend)(receiver, sel_registerName(selector));
    }
}

bool MelonDsDs::OwnGl::Create() noexcept {
    if (s_context)
        return true;
    Class eagl = objc_getClass("EAGLContext");
    if (!eagl)
        return false;
    id allocated = SendId(reinterpret_cast<id>(eagl), "alloc");
    // -[EAGLContext initWithAPI:kEAGLRenderingAPIOpenGLES3] (EAGLRenderingAPI 3)
    s_context = reinterpret_cast<id (*)(id, SEL, unsigned long)>(objc_msgSend)(
        allocated, sel_registerName("initWithAPI:"), 3UL);
    if (!s_context)
        return false;
    MakeCurrent();
    return true;
}

void MelonDsDs::OwnGl::MakeCurrent() noexcept {
    if (!s_context)
        return;
    // +[EAGLContext setCurrentContext:]
    reinterpret_cast<signed char (*)(id, SEL, id)>(objc_msgSend)(
        reinterpret_cast<id>(objc_getClass("EAGLContext")), sel_registerName("setCurrentContext:"), s_context);
}

void MelonDsDs::OwnGl::Destroy() noexcept {
    if (!s_context)
        return;
    reinterpret_cast<signed char (*)(id, SEL, id)>(objc_msgSend)(
        reinterpret_cast<id>(objc_getClass("EAGLContext")), sel_registerName("setCurrentContext:"), nullptr);
    SendId(s_context, "release"); // the core is built without ARC
    s_context = nullptr;
}

void* MelonDsDs::OwnGl::NativeContext() noexcept {
    return s_context;
}

void* MelonDsDs::OwnGl::GetProcAddress(const char* name) noexcept {
    // Every OpenGL ES function is an exported symbol of OpenGLES.framework, which the core links.
    return dlsym(RTLD_DEFAULT, name);
}

#else // EGL (Linux tests)
#include <EGL/egl.h>
#include <EGL/eglext.h>

namespace {
    EGLDisplay s_display = EGL_NO_DISPLAY;
    EGLContext s_context = EGL_NO_CONTEXT;
}

bool MelonDsDs::OwnGl::Create() noexcept {
    if (s_context != EGL_NO_CONTEXT)
        return true;
    auto getPlatformDisplay = reinterpret_cast<PFNEGLGETPLATFORMDISPLAYEXTPROC>(
        eglGetProcAddress("eglGetPlatformDisplayEXT"));
    s_display = getPlatformDisplay
        ? getPlatformDisplay(EGL_PLATFORM_SURFACELESS_MESA, EGL_DEFAULT_DISPLAY, nullptr)
        : eglGetDisplay(EGL_DEFAULT_DISPLAY);
    EGLint major = 0, minor = 0;
    if (s_display == EGL_NO_DISPLAY || !eglInitialize(s_display, &major, &minor))
        return false;
#ifdef HAVE_OPENGLES
    const EGLenum api = EGL_OPENGL_ES_API;
    const EGLint renderable = EGL_OPENGL_ES3_BIT;
    const EGLint contextAttribs[] = {EGL_CONTEXT_MAJOR_VERSION, 3, EGL_CONTEXT_MINOR_VERSION, 0, EGL_NONE};
#else
    const EGLenum api = EGL_OPENGL_API;
    const EGLint renderable = EGL_OPENGL_BIT;
    const EGLint contextAttribs[] = {EGL_CONTEXT_MAJOR_VERSION, 3, EGL_CONTEXT_MINOR_VERSION, 3,
        EGL_CONTEXT_OPENGL_PROFILE_MASK, EGL_CONTEXT_OPENGL_CORE_PROFILE_BIT, EGL_NONE};
#endif
    if (!eglBindAPI(api))
        return false;
    const EGLint configAttribs[] = {EGL_RENDERABLE_TYPE, renderable, EGL_NONE};
    EGLConfig config = nullptr;
    EGLint count = 0;
    eglChooseConfig(s_display, configAttribs, &config, 1, &count);
    s_context = eglCreateContext(s_display, count ? config : nullptr, EGL_NO_CONTEXT, contextAttribs);
    if (s_context == EGL_NO_CONTEXT)
        return false;
    MakeCurrent();
    return true;
}

void MelonDsDs::OwnGl::MakeCurrent() noexcept {
    if (s_context != EGL_NO_CONTEXT) {
#ifdef HAVE_OPENGLES
        eglBindAPI(EGL_OPENGL_ES_API);
#else
        eglBindAPI(EGL_OPENGL_API);
#endif
        eglMakeCurrent(s_display, EGL_NO_SURFACE, EGL_NO_SURFACE, s_context);
    }
}

void MelonDsDs::OwnGl::Destroy() noexcept {
    if (s_context == EGL_NO_CONTEXT)
        return;
    eglMakeCurrent(s_display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
    eglDestroyContext(s_display, s_context);
    s_context = EGL_NO_CONTEXT;
}

void* MelonDsDs::OwnGl::GetProcAddress(const char* name) noexcept {
    return reinterpret_cast<void*>(eglGetProcAddress(name));
}

void* MelonDsDs::OwnGl::NativeContext() noexcept {
    return nullptr;
}
#endif
