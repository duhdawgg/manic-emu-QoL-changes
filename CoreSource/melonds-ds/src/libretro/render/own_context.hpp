/*
    Manic EMU QoL build: an OpenGL context of the core's own (MANIC_OWN_GL_CONTEXT).

    With it the core no longer asks the frontend for an OpenGL context (SET_HW_RENDER), so the
    frontend keeps its usual video driver (Vulkan in Manic: HDR, the slang looks, 120 Hz
    measuring). The OpenGL renderer draws into a framebuffer of the core's own
    (render/opengl.cpp), reads each frame back through two pixel buffers (one frame late, so it
    never waits for the GPU) and hands it over as a software frame (XRGB8888).

    iOS: an EAGLContext (OpenGL ES 3), made through the Objective-C runtime (no .mm file needed).
    Elsewhere (the Linux tests): an EGL context on Mesa's surfaceless platform.
*/

#ifndef MELONDSDS_RENDER_OWN_CONTEXT_HPP
#define MELONDSDS_RENDER_OWN_CONTEXT_HPP

namespace MelonDsDs::OwnGl {
    // Makes the context and makes it current. False if it can't (the core then falls back to
    // the software renderer). Desktop builds (not OpenGL ES) ask for a 3.3 core profile.
    bool Create() noexcept;

    // Makes the context current again (before every frame: nothing else should use OpenGL on
    // this thread, but it's cheap and keeps the core safe if something does).
    void MakeCurrent() noexcept;

    // Releases the context (after every OpenGL object was deleted).
    void Destroy() noexcept;

    // OpenGL function lookup, for glsm (as the frontend's get_proc_address would be).
    void* GetProcAddress(const char* name) noexcept;

    // iOS: the EAGLContext (for CoreVideo's texture cache); nullptr elsewhere.
    void* NativeContext() noexcept;
}

#endif // MELONDSDS_RENDER_OWN_CONTEXT_HPP
