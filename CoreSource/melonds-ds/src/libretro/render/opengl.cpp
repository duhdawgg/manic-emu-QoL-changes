/*
    Copyright 2023 Jesse Talavera-Greenberg

    melonDS DS is free software: you can redistribute it and/or modify it under
    the terms of the GNU General Public License as published by the Free
    Software Foundation, either version 3 of the License, or (at your option)
    any later version.

    melonDS DS is distributed in the hope that it will be useful, but WITHOUT ANY
    WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS
    FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.

    You should have received a copy of the GNU General Public License along
    with melonDS DS. If not, see http://www.gnu.org/licenses/.
*/


#include "opengl.hpp"
#include "manic_timing.hpp"

#include <array>

#include <GPU3D_OpenGL.h>
#include <NDS.h>
#include <OpenGLSupport.h>

#include <gfx/gl_capabilities.h>
#include <glsm/glsm.h>
#include <retro_assert.h>
#include <embedded/melondsds_fragment_shader.h>
#include <embedded/melondsds_vertex_shader.h>

#include "../core/core.hpp"
#include "exceptions.hpp"
#ifdef MANIC_OWN_GL_CONTEXT
#include "own_context.hpp"
#endif
#include "format.hpp"
#include "screenlayout.hpp"
#include "tracy.hpp"

#ifdef MANIC_OWN_GL_CONTEXT
#include <cstdlib>
#include <utility>
#if defined(__APPLE__)
// Shared frames: textures over IOSurfaces, read by the CPU without glReadPixels
#define COREVIDEO_SILENCE_GL_DEPRECATION 1
#include <CoreFoundation/CoreFoundation.h>
#include <CoreVideo/CVPixelBuffer.h>
#include <CoreVideo/CVOpenGLESTextureCache.h>
#ifndef GL_BGRA_EXT
#define GL_BGRA_EXT 0x80E1
#endif
namespace {
    CVOpenGLESTextureCacheRef s_textureCache = nullptr;
    bool s_ioSurfaceFailed = false; // then plain textures, read back
}
#endif
#endif

using glm::ivec2;
using glm::vec2;
using std::array;
using MelonDsDs::ScreenLayout;

constexpr float PIXEL_PAD = 1.0f / (MelonDsDs::NDS_SCREEN_HEIGHT * 2 + 2);
constexpr unsigned VERTEXES_PER_SCREEN = 6;
constexpr array TOP_SCREEN_TEXCOORDS {
    vec2(0), // northwest
    vec2(0, 0.5f - PIXEL_PAD), // southwest
    vec2(1, 0.5f - PIXEL_PAD), // southeast
    vec2(0), //northwest
    vec2(1, 0), // northeast
    vec2(1, 0.5f - PIXEL_PAD), // southeast
};
constexpr array BOTTOM_SCREEN_TEXCOORDS {
    vec2(0, 0.5f + PIXEL_PAD), // northwest
    vec2(0, 1), // southwest
    vec2(1), // southeast
    vec2(0, 0.5f + PIXEL_PAD), // northwest
    vec2(1, 0.5f + PIXEL_PAD), // northeast
    vec2(1), // southeast
};

constexpr array<unsigned, 18> GetPositionIndexes(MelonDsDs::ScreenLayout layout) noexcept {
    array<unsigned, VERTEXES_PER_SCREEN> topPositionIndexes = {0, 3, 2, 0, 1, 2};
    array<unsigned, VERTEXES_PER_SCREEN> bottomPositionIndexes = {4, 7, 6, 4, 5, 6};
    array<unsigned, VERTEXES_PER_SCREEN> hybridPositionIndexes = {8, 11, 10, 8, 9, 10};
    array<unsigned, VERTEXES_PER_SCREEN*3> indexes = {};

    switch (layout) {
        case ScreenLayout::TopBottom:
        case ScreenLayout::TurnLeft:
        case ScreenLayout::TurnRight:
        case ScreenLayout::UpsideDown:
        case ScreenLayout::LeftRight:
        case ScreenLayout::Custom: // corners 0-3 are the top screen's rect, 4-7 the bottom's
            for (unsigned i = 0; i < VERTEXES_PER_SCREEN; ++i) {
                indexes[i] = topPositionIndexes[i];
                indexes[i + VERTEXES_PER_SCREEN] = bottomPositionIndexes[i];
            }
            break;
        case ScreenLayout::RightLeft:
        case ScreenLayout::BottomTop:
            for (unsigned i = 0; i < VERTEXES_PER_SCREEN; ++i) {
                indexes[i] = bottomPositionIndexes[i];
                indexes[i + VERTEXES_PER_SCREEN] = topPositionIndexes[i];
            }
            break;
        case ScreenLayout::TopOnly:
            for (unsigned i = 0; i < VERTEXES_PER_SCREEN; ++i) {
                indexes[i] = topPositionIndexes[i];
            }
            break;
        case ScreenLayout::BottomOnly:
            for (unsigned i = 0; i < VERTEXES_PER_SCREEN; ++i) {
                indexes[i] = bottomPositionIndexes[i];
            }
            break;
        case ScreenLayout::HybridTop:
        case ScreenLayout::FlippedHybridTop:
            for (unsigned i = 0; i < VERTEXES_PER_SCREEN; ++i) {
                indexes[i] = hybridPositionIndexes[i];
                indexes[i + VERTEXES_PER_SCREEN] = bottomPositionIndexes[i];
                indexes[i + VERTEXES_PER_SCREEN*2] = topPositionIndexes[i];
            }
            break;
        case ScreenLayout::HybridBottom:
        case ScreenLayout::FlippedHybridBottom:
            for (unsigned i = 0; i < VERTEXES_PER_SCREEN; ++i) {
                indexes[i] = hybridPositionIndexes[i];
                indexes[i + VERTEXES_PER_SCREEN] = topPositionIndexes[i];
                indexes[i + VERTEXES_PER_SCREEN*2] = bottomPositionIndexes[i];
            }
            break;
    }

    return indexes;
}

constexpr unsigned GetVertexCount(ScreenLayout layout, MelonDsDs::HybridSideScreenDisplay hybridScreen) noexcept {
    switch (layout) {
        case ScreenLayout::TopOnly:
        case ScreenLayout::BottomOnly:
            return 6; // 1 screen, 2 triangles
        case ScreenLayout::HybridTop:
        case ScreenLayout::HybridBottom:
        case ScreenLayout::FlippedHybridTop:
        case ScreenLayout::FlippedHybridBottom:
            if (hybridScreen == MelonDsDs::HybridSideScreenDisplay::Both)
                return 18; // 3 screens, 6 triangles
        [[fallthrough]];
        default:
            return 12; // 2 screens, 4 triangles
    }
}

// HACK: Defined in glsm.c, but we need to peek into it occasionally
extern retro_hw_render_callback hw_render;

static const char* const SHADER_PROGRAM_NAME = "melonDS DS Shader Program";

#ifdef MANIC_OWN_GL_CONTEXT
// The core's own framebuffer (see opengl.hpp): what glsm gets as the "frontend's" framebuffer.
static GLuint s_ownFbo = 0;
static uintptr_t OwnCurrentFramebuffer() { return s_ownFbo; }
static retro_proc_address_t OwnGetProcAddress(const char* name) {
    return reinterpret_cast<retro_proc_address_t>(MelonDsDs::OwnGl::GetProcAddress(name));
}
// glsm asks for its context through the environment callback (SET_HW_RENDER); answer it here
// with the core's own context instead of asking the frontend, which then keeps its own video
// driver. Everything else goes to the frontend as usual.
static bool OwnEnvironment(unsigned cmd, void* data) {
    if (cmd == RETRO_ENVIRONMENT_SET_HW_RENDER) {
        auto* cb = static_cast<retro_hw_render_callback*>(data);
        cb->get_current_framebuffer = OwnCurrentFramebuffer;
        cb->get_proc_address = OwnGetProcAddress;
        return true;
    }
    return retro::environment(cmd, data);
}
#endif

// Debug labels need glObjectLabel (OpenGL 4.3 / ES 3.2 / KHR_debug), which OpenGL ES 3.0
// (and iOS) doesn't have; on ES builds labels are skipped.
static void LabelObject(bool debugAvailable, GLenum identifier, GLuint name, const char* label) noexcept {
#ifndef MELONDS_GLES
    if (debugAvailable)
        glObjectLabel(identifier, name, -1, label);
#else
    (void)debugAvailable; (void)identifier; (void)name; (void)label;
#endif
}


std::unique_ptr<MelonDsDs::OpenGLRenderState> MelonDsDs::OpenGLRenderState::New() noexcept {
    ZoneScopedN(TracyFunction);
    try {
        return std::make_unique<OpenGLRenderState>();
    } catch (const opengl_not_initialized_exception& e) {
        retro::debug("OpenGL context could not be initialized: {}", e.what());
        return nullptr;
    }
}

MelonDsDs::OpenGLRenderState::OpenGLRenderState() {
    ZoneScopedN(TracyFunction);
    retro::debug(TracyFunction);
    glsm_ctx_params_t params = {};

    // MelonDS needs at least OpenGL 3.2 for OpenGL renderer
    // (it doesn't use the legacy fixed-function pipeline).
    // On OpenGL ES builds glsm requests an OpenGL ES 3.0 context instead and ignores these.
    params.context_type = RETRO_HW_CONTEXT_OPENGL_CORE;
    params.major = 3;
    params.minor = 2;
    params.context_reset = HardwareContextReset;
    params.context_destroy = HardwareContextDestroyed;
#ifdef MANIC_OWN_GL_CONTEXT
    if (!OwnGl::Create()) {
        retro::error("Couldn't create the core's own OpenGL context");
        throw opengl_not_initialized_exception();
    }
    params.environ_cb = OwnEnvironment;
#else
    params.environ_cb = retro::environment;
#endif
    params.stencil = false;
    params.framebuffer_lock = nullptr;

#ifndef NDEBUG
    hw_render.debug_context = true;
#endif

    if (!glsm_ctl(GLSM_CTL_STATE_CONTEXT_INIT, &params)) {
        throw opengl_not_initialized_exception();
    }

    // glsm always asks the frontend for a depth buffer, but the frontend's framebuffer only
    // receives the final 2D pass that places the two screens (melonDS renders 3D into its own
    // framebuffers). Ask again without one: the frontend's framebuffer can be as large as
    // 4096x4096, so this saves up to 32 MB and the bandwidth to write it back every frame.
    // (SET_HW_RENDER only records the request; the framebuffer is created after loading.)
    hw_render.depth = false;
    hw_render.stencil = false;
#ifndef MANIC_OWN_GL_CONTEXT
    if (!retro::set_hw_render(hw_render)) {
        throw opengl_not_initialized_exception();
    }
#endif

#ifndef NDEBUG
    retro_assert(hw_render.debug_context);
#endif

    gl_query_core_context_set(hw_render.context_type == RETRO_HW_CONTEXT_OPENGL_CORE);
}

MelonDsDs::OpenGLRenderState::~OpenGLRenderState() noexcept {
    retro::debug(TracyFunction);
    if (_contextInitialized) {
        TracyGpuZone(TracyFunction);
        glsm_ctl(GLSM_CTL_STATE_BIND, nullptr);
        glDeleteTextures(1, &screen_framebuffer_texture);

        glDeleteVertexArrays(1, &vao);
        glDeleteBuffers(1, &vbo);
        glDeleteProgram(_screenProgram);
#ifdef MANIC_OWN_GL_CONTEXT
        DeleteOwnTarget();
#endif
        glsm_ctl(GLSM_CTL_STATE_UNBIND, nullptr);

#ifdef HAVE_TRACY
        _tracyCapture = std::nullopt;
#endif
    }
    glsm_ctl(GLSM_CTL_STATE_CONTEXT_DESTROY, nullptr);
    gl_query_core_context_unset();

#ifdef MANIC_OWN_GL_CONTEXT
    // The frontend never had a context of ours to drop: just release our own.
    OwnGl::Destroy();
#else
    // Disable OpenGL hardware rendering;
    // this may not actually tear down the OpenGL context
    // (i.e. the frame may still be presented with OpenGL),
    // but it does signal to the frontend that we're back to software rendering.
    retro_hw_render_callback none {};
    none.context_type = RETRO_HW_CONTEXT_NONE;
    retro::set_hw_render(none);
#endif
}

void MelonDsDs::OpenGLRenderState::ContextReset(melonDS::NDS& nds, const CoreConfig& config) {
    ZoneScopedN(TracyFunction);
    retro::debug(TracyFunction);

    // Initialize all OpenGL function pointers
    retro::debug("Initializing OpenGL function pointers");
#ifdef MANIC_OWN_GL_CONTEXT
    OwnGl::MakeCurrent();
#endif
    glsm_ctl(GLSM_CTL_STATE_CONTEXT_RESET, nullptr);
    TracyGpuContext; // Must be called AFTER the function pointers are bound!
#ifdef MANIC_OWN_GL_CONTEXT
    // The core's own framebuffer, which glsm takes as the frontend's (a 1x1 target until the
    // first frame sizes it to the layout).
    if (!s_ownFbo)
        glGenFramebuffers(1, &s_ownFbo);
    // Shared frames on iOS (see opengl.hpp); the Linux tests can ask for them too
#if defined(__APPLE__)
    _ownShared = true;
#else
    _ownShared = std::getenv("MELONDSDS_TEST_SHARED_FRAMES") != nullptr;
#endif
    EnsureOwnTarget(1, 1);
#endif

    const char *vendor   = (const char*)glGetString(GL_VENDOR);
    const char *rendererName = (const char*)glGetString(GL_RENDERER);
    const char *version  = (const char*)glGetString(GL_VERSION);

    retro::info("OpenGL version: {}", version);
    retro::info("OpenGL vendor: {}", vendor);
    retro::info("OpenGL renderer: {}", rendererName);

    uintptr_t fbo = glsm_get_current_framebuffer();
    retro_assert(glIsFramebuffer(fbo) == GL_TRUE);
    GLenum status = glCheckFramebufferStatus(GL_FRAMEBUFFER);
    retro::debug("Current OpenGL framebuffer: id={}, status={}", fbo, static_cast<FormattedGLEnum>(status));

    // Initialize global OpenGL resources (e.g. VAOs) and get config info (e.g. limits)
    retro::debug("Setting up GL state");
    glsm_ctl(GLSM_CTL_STATE_SETUP, nullptr);
    retro::debug("Set up GL state");

    // Start using global OpenGL structures
    {
        TracyGpuZone("GLSM_CTL_STATE_BIND");
        retro::debug("Binding GL state");
        glsm_ctl(GLSM_CTL_STATE_BIND, nullptr);
        retro::debug("Bound GL state");
    }

    // HACK: Makes the core resilient to context loss by cleaning up the stale OpenGL renderer
    // (The "correct" way to do this would be to add a Reinitialize() method to GLRenderer
    // that recreates all resources)
    nds.GPU.GPU3D.SetCurrentRenderer(std::make_unique<melonDS::SoftRenderer>());
    auto renderer = melonDS::GLRenderer::New();
    if (!renderer) {
        retro::error("Failed to initialize OpenGL renderer!");
        throw opengl_not_initialized_exception();
    }
    retro::debug("Constructed OpenGL renderer");
    renderer->SetRenderSettings(config.BetterPolygonSplitting(), config.ScaleFactor());
    retro::debug("Applied OpenGL renderer settings");
    nds.GPU.SetRenderer3D(std::move(renderer));
    retro::debug("Installed OpenGL renderer");

    SetUpCoreOpenGlState(config);
    retro::debug("Initialized core OpenGL state");
    _contextInitialized = true;

    // Stop using OpenGL structures
    glsm_ctl(GLSM_CTL_STATE_UNBIND, nullptr); // Always succeeds
    retro::debug("Unbound GL state");

#ifdef HAVE_TRACY
    if (tracy::ProfilerAvailable()) {
        // If we're using Tracy...
        retro::debug("Using Tracy, will capture OpenGL calls");
        _tracyCapture.emplace(_openGlDebugAvailable); // ...then get ready to capture OpenGL calls
    }
#endif

    retro::debug("OpenGL context reset successfully.");
}

#ifdef MANIC_OWN_GL_CONTEXT
// Pixel buffers: the frame is read back with glReadPixels(GL_RGBA) as a software frame in
// XRGB8888's byte order (B, G, R, X: melonDS's pixels are already in it), so the shader keeps
// them as they are (MANIC_READBACK). Shared frames store B, G, R, A themselves (BGRA, like an
// IOSurface), so the shader writes what it writes for the frontend. The picture itself is drawn
// exactly as for the frontend (bottom up); it's flipped with a 1:1 copy, which picks the same
// pixels. (Flipping in the vertex shader changed which of two source pixels a 2x-4x picture's
// nearest sampling picks on the edges between them: ~1% of pixels differed in the Linux test.)
#define OWN_CONTEXT_SHADER_DEFINES (_ownShared ? "" : "#define MANIC_READBACK 1\n")
#else
#define OWN_CONTEXT_SHADER_DEFINES ""
#endif

// Sets up OpenGL resources specific to melonDS
void MelonDsDs::OpenGLRenderState::SetUpCoreOpenGlState(const CoreConfig& config) {
    ZoneScopedN(TracyFunction);
    TracyGpuZone(TracyFunction);
    retro::debug(TracyFunction);

    {
        ZoneScopedN("gl_check_capability");
        _openGlDebugAvailable = gl_check_capability(GL_CAPS_DEBUG);
    }
    if (_openGlDebugAvailable) {
        retro::debug("OpenGL debugging extensions are available");
    }

    // TODO: Check gl_check_capability for GL_CAPS_VAO and GL_CAPS_FBO

    // The shader files have no #version line; kShaderHeader picks desktop GLSL or GLSL ES.
    bool shaderCompiled = melonDS::OpenGL::CompileVertexFragmentProgram(
        _screenProgram,
        std::string(kShaderHeader) + OWN_CONTEXT_SHADER_DEFINES + embedded_melondsds_vertex_shader,
        std::string(kShaderHeader) + OWN_CONTEXT_SHADER_DEFINES + embedded_melondsds_fragment_shader,
        SHADER_PROGRAM_NAME,
        {
            {"vPosition", 0},
            {"vTexcoord", 1},
        },
        {
            {"oColor", 0},
        }
    );

    if (!shaderCompiled)
        throw shader_compilation_failed_exception("Failed to compile and link melonDS DS screen shader program.");

    LabelObject(_openGlDebugAvailable, GL_PROGRAM, _screenProgram, SHADER_PROGRAM_NAME);

    GLuint uConfigBlockIndex = glGetUniformBlockIndex(_screenProgram, "uConfig");
    glUniformBlockBinding(_screenProgram, uConfigBlockIndex, 16); // TODO: Where does 16 come from? It's not a size.

    glUseProgram(_screenProgram);
    GLuint uni_id = glGetUniformLocation(_screenProgram, "ScreenTex");
    glUniform1i(uni_id, 0);

    memset(&GL_ShaderConfig, 0, sizeof(GL_ShaderConfig));

    glGenBuffers(1, &ubo);
    glBindBuffer(GL_UNIFORM_BUFFER, ubo);
    LabelObject(_openGlDebugAvailable, GL_BUFFER, ubo, "melonDS DS Shader Config UBO");
    glBufferData(GL_UNIFORM_BUFFER, sizeof(GL_ShaderConfig), &GL_ShaderConfig, GL_STATIC_DRAW);
    glBindBufferBase(GL_UNIFORM_BUFFER, 16, ubo);

    glGenBuffers(1, &vbo);
    glBindBuffer(GL_ARRAY_BUFFER, vbo);
    LabelObject(_openGlDebugAvailable, GL_BUFFER, vbo, "melonDS DS Screen Vertex Buffer");
    glBufferData(GL_ARRAY_BUFFER, sizeof(screen_vertices), nullptr, GL_STATIC_DRAW);

    glGenVertexArrays(1, &vao);
    glBindVertexArray(vao);
    LabelObject(_openGlDebugAvailable, GL_VERTEX_ARRAY, vao, "melonDS DS Screen VAO");
    glEnableVertexAttribArray(0); // position
    glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 4 * 4, (void *) nullptr);
    glEnableVertexAttribArray(1); // texcoord
    glVertexAttribPointer(1, 2, GL_FLOAT, GL_FALSE, 4 * 4, (void *) (2 * 4));

    glGenTextures(1, &screen_framebuffer_texture);
    glActiveTexture(GL_TEXTURE0);
    glBindTexture(GL_TEXTURE_2D, screen_framebuffer_texture);
    LabelObject(_openGlDebugAvailable, GL_TEXTURE, screen_framebuffer_texture, "melonDS DS Screen Texture");
    // Integer textures can't be filtered (a linear filter makes them incomplete).
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8UI, NDS_SCREEN_WIDTH * 3 + 1, NDS_SCREEN_HEIGHT * 2, 0, GL_RGBA_INTEGER, GL_UNSIGNED_BYTE, nullptr);

    _needsRefresh = true;
}

void MelonDsDs::OpenGLRenderState::Render(
    melonDS::NDS& nds,
    const InputState& input,
    const CoreConfig& config,
    const ScreenLayoutData& screenLayout
) noexcept {
    ZoneScopedN(TracyFunction);
    TracyGpuZone(TracyFunction);
    retro_assert(nds.GetRenderer3D().Accelerated);

#ifdef MANIC_OWN_GL_CONTEXT
    OwnGl::MakeCurrent();
#endif
    glsm_ctl(GLSM_CTL_STATE_BIND, nullptr);

#ifdef MANIC_OWN_GL_CONTEXT
    EnsureOwnTarget(screenLayout.BufferWidth(), screenLayout.BufferHeight());
#endif
    GLuint current_fbo = glsm_get_current_framebuffer();
    // Tell OpenGL that we want to draw to (and read from) the screen framebuffer
    glBindFramebuffer(GL_FRAMEBUFFER, current_fbo);

    melonDS::GLRenderer& renderer = static_cast<melonDS::GLRenderer&>(nds.GetRenderer3D());

    if (renderer.GetBetterPolygons() != config.BetterPolygonSplitting() || renderer.GetScaleFactor() != config.ScaleFactor())
        // If any of the OpenGL renderer's settings have changed...
        _needsRefresh = true;

    if (_needsRefresh) {
        InitFrameState(nds, config, screenLayout);
        _needsRefresh = false;
        // InitFrameState -> GLRenderer::SetRenderSettings leaves framebuffer 0 bound.
        // Rebind the frontend's, or this frame is drawn into framebuffer 0, which doesn't
        // exist on iOS (GL error and a blank frame on every resolution change).
        glBindFramebuffer(GL_FRAMEBUFFER, current_fbo);
    }

    if (!nds.IsLidClosed() && input.CursorVisible()) {
        float cursorSize = config.CursorSize();
        ivec2 touch = input.TouchPosition();
        GL_ShaderConfig.cursorPos[0] = ((float) touch.x - cursorSize) / NDS_SCREEN_WIDTH;
        GL_ShaderConfig.cursorPos[1] = (((float) touch.y - cursorSize) / (NDS_SCREEN_WIDTH * 1.5f)) + 0.5f;
        GL_ShaderConfig.cursorPos[2] = ((float) touch.x + cursorSize) / NDS_SCREEN_WIDTH;
        GL_ShaderConfig.cursorPos[3] = (((float) touch.y + cursorSize) / ((float) NDS_SCREEN_WIDTH * 1.5f)) + 0.5f;
        GL_ShaderConfig.cursorVisible = 1;
    } else {
        GL_ShaderConfig.cursorVisible = 0;
    }

    // Respecify rather than map: no glMapBuffer on OpenGL ES, and no stall on a buffer in use.
    glBindBuffer(GL_UNIFORM_BUFFER, ubo);
    glBufferData(GL_UNIFORM_BUFFER, sizeof(GL_ShaderConfig), &GL_ShaderConfig, GL_STREAM_DRAW);

    glUseProgram(_screenProgram);

    glDisable(GL_DEPTH_TEST);
    glDisable(GL_STENCIL_TEST);
    glDisable(GL_BLEND);

    glViewport(0, 0, screenLayout.BufferWidth(), screenLayout.BufferHeight());

    // Clear the whole output every frame, like the software renderer does. Areas outside the
    // screens would otherwise keep stale pixels after a layout change (the frontend may also
    // rotate between several framebuffers), and on tile-based GPUs (every iPhone/iPad) a full
    // clear also saves loading the previous frame's contents from memory.
    glDisable(GL_SCISSOR_TEST);
    glColorMask(GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE);
    glDepthMask(GL_TRUE);
    glClearColor(0, 0, 0, 0);
    glClear(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT);

    glActiveTexture(GL_TEXTURE0);

    renderer.BindOutputTexture(nds.GPU.FrontBuffer);

    // Set the filtering mode for the active texture
    // For simplicity, we'll just use the same filter for both minification and magnification
    GLint filter = config.ScreenFilter() == ScreenFilter::Linear ? GL_LINEAR : GL_NEAREST;
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, filter);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, filter);

    glBindBuffer(GL_ARRAY_BUFFER, vbo);
    glBindVertexArray(vao);
    if (nds.IsLidClosed()) [[unlikely]] {
        // If the emulated lid is closed, just draw a blank
        // so that there's no annoying flickering with some games
        glClearColor(0, 0, 0, 0);
        glClear(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT);
    }
    else {
        glDrawArrays(GL_TRIANGLES, 0, vertexCount);
    }

#ifdef MANIC_OWN_GL_CONTEXT
    // Hand the frontend the frame before this one (see opengl.hpp)
    if (_ownShared)
        PresentSharedFrame(screenLayout.BufferWidth(), screenLayout.BufferHeight());
    else
        ReadBackAndPresent(screenLayout.BufferWidth(), screenLayout.BufferHeight());
#else
    glFlush();
#endif

    // Hand the frontend a clean state. glsm only resets what went through its wrappers, and
    // the renderer calls OpenGL directly. On OpenGL ES a leftover vertex array or buffer
    // binding breaks the frontend's own drawing (client-side arrays need VAO 0), and a
    // leftover pixel buffer breaks its screenshots (save-state thumbnails).
    glBindVertexArray(0);
    glBindBuffer(GL_ARRAY_BUFFER, 0);
    glBindBuffer(GL_PIXEL_PACK_BUFFER, 0);
    glBindBuffer(GL_PIXEL_UNPACK_BUFFER, 0);
    glBindBuffer(GL_UNIFORM_BUFFER, 0);
    glUseProgram(0);
    glDisable(GL_BLEND);
    glDisable(GL_DEPTH_TEST);
    glDisable(GL_STENCIL_TEST);
    glDisable(GL_SCISSOR_TEST);
    glColorMask(GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE);
    glDepthMask(GL_TRUE);
    glStencilMask(0xFF);
    glActiveTexture(GL_TEXTURE0);

    glsm_ctl(GLSM_CTL_STATE_UNBIND, nullptr);

#ifdef HAVE_TRACY
    if (_tracyCapture) {
        // TODO: Expose the FBO that the emulator's GLRenderer uses for rendering, then pass it here
        _tracyCapture->CaptureFrame(current_fbo, config.ScaleFactor());
    }
#endif

#ifndef MANIC_OWN_GL_CONTEXT
    retro::video_refresh(
        RETRO_HW_FRAME_BUFFER_VALID,
        screenLayout.BufferWidth(),
        screenLayout.BufferHeight(),
        0
    );
#endif
    TracyGpuCollect;
}

#ifdef MANIC_OWN_GL_CONTEXT
void MelonDsDs::OpenGLRenderState::EnsureOwnTarget(unsigned width, unsigned height) noexcept {
    if (width == 0 || height == 0)
        return;
    if (!_ownRenderbuffer)
        glGenRenderbuffers(1, &_ownRenderbuffer);
    if (_ownShared) {
        if (width == _ownTargetWidth && height == _ownTargetHeight)
            return;
        glBindRenderbuffer(GL_RENDERBUFFER, _ownRenderbuffer);
        glRenderbufferStorage(GL_RENDERBUFFER, GL_RGBA8, width, height);
        glBindRenderbuffer(GL_RENDERBUFFER, 0);
        glBindFramebuffer(GL_FRAMEBUFFER, s_ownFbo);
        glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_RENDERBUFFER, _ownRenderbuffer);
        GLenum status = glCheckFramebufferStatus(GL_FRAMEBUFFER);
        if (status != GL_FRAMEBUFFER_COMPLETE)
            retro::error("The core's own framebuffer ({}x{}) is incomplete: {}", width, height, static_cast<FormattedGLEnum>(status));
        bool ioSurface = false;
        for (OwnFrame& frame : _ownFrames) {
            DeleteOwnFrame(frame);
            CreateOwnFrame(frame, width, height);
            ioSurface = frame.pixelBuffer != nullptr;
        }
        _ownFrameNext = 0;
        _ownCheckBlit = ioSurface;
        if (width > 1 || height > 1)
            retro::info("Frames for the frontend: {}x{}, {}", width, height,
                ioSurface ? "shared with the CPU (IOSurface), no read-back" : "textures read back when handed over");
        glBindFramebuffer(GL_FRAMEBUFFER, s_ownFbo);
        _ownTargetWidth = width;
        _ownTargetHeight = height;
        return;
    }
    if (!_ownFlipRenderbuffer)
        glGenRenderbuffers(1, &_ownFlipRenderbuffer);
    if (!_ownFlipFbo)
        glGenFramebuffers(1, &_ownFlipFbo);
    if (!_ownPbo[0])
        glGenBuffers(2, _ownPbo);
    if (width == _ownTargetWidth && height == _ownTargetHeight)
        return;
    glBindRenderbuffer(GL_RENDERBUFFER, _ownRenderbuffer);
    glRenderbufferStorage(GL_RENDERBUFFER, GL_RGBA8, width, height);
    glBindRenderbuffer(GL_RENDERBUFFER, 0);
    glBindFramebuffer(GL_FRAMEBUFFER, s_ownFbo);
    glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_RENDERBUFFER, _ownRenderbuffer);
    GLenum status = glCheckFramebufferStatus(GL_FRAMEBUFFER);
    if (status != GL_FRAMEBUFFER_COMPLETE)
        retro::error("The core's own framebuffer ({}x{}) is incomplete: {}", width, height, static_cast<FormattedGLEnum>(status));
    glBindRenderbuffer(GL_RENDERBUFFER, _ownFlipRenderbuffer);
    glRenderbufferStorage(GL_RENDERBUFFER, GL_RGBA8, width, height);
    glBindRenderbuffer(GL_RENDERBUFFER, 0);
    glBindFramebuffer(GL_FRAMEBUFFER, _ownFlipFbo);
    glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_RENDERBUFFER, _ownFlipRenderbuffer);
    status = glCheckFramebufferStatus(GL_FRAMEBUFFER);
    if (status != GL_FRAMEBUFFER_COMPLETE)
        retro::error("The core's flip framebuffer ({}x{}) is incomplete: {}", width, height, static_cast<FormattedGLEnum>(status));
    glBindFramebuffer(GL_FRAMEBUFFER, s_ownFbo);
    for (int i = 0; i < 2; i++) {
        glBindBuffer(GL_PIXEL_PACK_BUFFER, _ownPbo[i]);
        glBufferData(GL_PIXEL_PACK_BUFFER, (GLsizeiptr)width * height * 4, nullptr, GL_STREAM_READ);
        _ownPboWidth[i] = _ownPboHeight[i] = 0; // nothing read into it at this size yet
    }
    glBindBuffer(GL_PIXEL_PACK_BUFFER, 0);
    _ownTargetWidth = width;
    _ownTargetHeight = height;
}

void MelonDsDs::OpenGLRenderState::ReadBackAndPresent(unsigned width, unsigned height) noexcept {
    const unsigned cur = _ownPboNext, prev = cur ^ 1u;
    const auto issueStart = ManicTiming::Clock::now();
    // Flip it top-down (row 0 = the picture's top, as a software frame), 1:1, then read that
    glDisable(GL_SCISSOR_TEST);
    glBindFramebuffer(GL_READ_FRAMEBUFFER, s_ownFbo);
    glBindFramebuffer(GL_DRAW_FRAMEBUFFER, _ownFlipFbo);
    glBlitFramebuffer(0, 0, width, height, 0, height, width, 0, GL_COLOR_BUFFER_BIT, GL_NEAREST);
    glBindFramebuffer(GL_READ_FRAMEBUFFER, _ownFlipFbo);
    glPixelStorei(GL_PACK_ALIGNMENT, 4);
    glBindBuffer(GL_PIXEL_PACK_BUFFER, _ownPbo[cur]);
    glReadPixels(0, 0, width, height, GL_RGBA, GL_UNSIGNED_BYTE, nullptr);
    _ownPboWidth[cur] = width;
    _ownPboHeight[cur] = height;
    glFlush(); // start the copy now; it's mapped at the next frame
    ManicTiming::Current.readIssue += ManicTiming::Since(issueStart);

    // Last frame's copy is done by now (a whole frame later), so mapping it doesn't wait.
    // Right after a size change there is none yet: hand over this frame's (that one waits).
    const unsigned show = (_ownPboWidth[prev] == width && _ownPboHeight[prev] == height) ? prev : cur;
    glBindBuffer(GL_PIXEL_PACK_BUFFER, _ownPbo[show]);
    const auto mapStart = ManicTiming::Clock::now();
    const void* pixels = glMapBufferRange(GL_PIXEL_PACK_BUFFER, 0, (GLsizeiptr)width * height * 4, GL_MAP_READ_BIT);
    const long long mapNs = ManicTiming::Since(mapStart);
    ManicTiming::Current.readMap += mapNs;
    if (mapNs > ManicTiming::Current.readMapMax)
        ManicTiming::Current.readMapMax = mapNs;
    if (pixels) {
        // The frontend copies the frame during this call (it's a software frame)
        const auto handStart = ManicTiming::Clock::now();
        retro::video_refresh(pixels, width, height, (size_t)width * 4);
        ManicTiming::Current.handOver += ManicTiming::Since(handStart);
        glUnmapBuffer(GL_PIXEL_PACK_BUFFER);
    } else {
        retro::video_refresh(nullptr, width, height, (size_t)width * 4); // show the last one again
    }
    glBindBuffer(GL_PIXEL_PACK_BUFFER, 0);
    _ownPboNext = prev;
}

bool MelonDsDs::OpenGLRenderState::CreateOwnFrame(OwnFrame& frame, unsigned width, unsigned height) noexcept {
    frame.width = width;
    frame.height = height;
    frame.drawn = false;
    glGenFramebuffers(1, &frame.fbo);
#if defined(__APPLE__)
    if (!s_ioSurfaceFailed && !s_textureCache) {
        CVReturn made = CVOpenGLESTextureCacheCreate(kCFAllocatorDefault, nullptr,
            static_cast<CVEAGLContext>(OwnGl::NativeContext()), nullptr, &s_textureCache);
        if (made != kCVReturnSuccess || !s_textureCache) {
            retro::error("CoreVideo texture cache failed ({}); reading frames back instead", static_cast<int>(made));
            s_textureCache = nullptr;
            s_ioSurfaceFailed = true;
        }
    }
    if (!s_ioSurfaceFailed) {
        CFDictionaryRef none = CFDictionaryCreate(kCFAllocatorDefault, nullptr, nullptr, 0,
            &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        const void* keys[] = {kCVPixelBufferIOSurfacePropertiesKey, kCVPixelBufferOpenGLESCompatibilityKey};
        const void* values[] = {none, kCFBooleanTrue};
        CFDictionaryRef attributes = CFDictionaryCreate(kCFAllocatorDefault, keys, values, 2,
            &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        CVPixelBufferRef pixelBuffer = nullptr;
        CVReturn made = CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
            attributes, &pixelBuffer);
        CFRelease(attributes);
        CFRelease(none);
        CVOpenGLESTextureRef texture = nullptr;
        if (made == kCVReturnSuccess) {
            made = CVOpenGLESTextureCacheCreateTextureFromImage(kCFAllocatorDefault, s_textureCache, pixelBuffer,
                nullptr, GL_TEXTURE_2D, GL_RGBA, (GLsizei)width, (GLsizei)height, GL_BGRA_EXT, GL_UNSIGNED_BYTE, 0, &texture);
        }
        if (made == kCVReturnSuccess && texture) {
            frame.pixelBuffer = pixelBuffer;
            frame.cvTexture = texture;
            frame.texture = CVOpenGLESTextureGetName(texture);
            glBindTexture(CVOpenGLESTextureGetTarget(texture), frame.texture);
            glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
            glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
            glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
            glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
            glBindTexture(GL_TEXTURE_2D, 0);
            glBindFramebuffer(GL_FRAMEBUFFER, frame.fbo);
            glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, frame.texture, 0);
            if (glCheckFramebufferStatus(GL_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE) {
                frame.pitch = CVPixelBufferGetBytesPerRow(pixelBuffer);
                return true;
            }
            retro::error("An IOSurface frame can't be drawn into; reading frames back instead");
            glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, 0, 0);
            CFRelease(texture);
            frame.cvTexture = nullptr;
            frame.texture = 0;
            frame.pixelBuffer = nullptr;
        } else {
            retro::error("Couldn't make an IOSurface frame ({}); reading frames back instead", static_cast<int>(made));
            if (texture)
                CFRelease(texture);
        }
        if (pixelBuffer)
            CVPixelBufferRelease(pixelBuffer);
        s_ioSurfaceFailed = true;
    }
#endif
    // A plain texture, read back when handed over. Rows padded to 64 bytes, as an IOSurface's
    // can be, so the tests cover a pitch other than width x 4.
    glGenTextures(1, &frame.texture);
    glBindTexture(GL_TEXTURE_2D, frame.texture);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, (GLsizei)width, (GLsizei)height, 0, GL_RGBA, GL_UNSIGNED_BYTE, nullptr);
    glBindTexture(GL_TEXTURE_2D, 0);
    glBindFramebuffer(GL_FRAMEBUFFER, frame.fbo);
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, frame.texture, 0);
    GLenum status = glCheckFramebufferStatus(GL_FRAMEBUFFER);
    if (status != GL_FRAMEBUFFER_COMPLETE)
        retro::error("A frame for the frontend ({}x{}) is incomplete: {}", width, height, static_cast<FormattedGLEnum>(status));
    frame.pitch = ((size_t)width * 4 + 63) & ~(size_t)63;
    frame.copy.assign(frame.pitch * height, 0);
    return status == GL_FRAMEBUFFER_COMPLETE;
}

void MelonDsDs::OpenGLRenderState::DeleteOwnFrame(OwnFrame& frame) noexcept {
    if (frame.fence)
        glDeleteSync(frame.fence);
    if (frame.fbo)
        glDeleteFramebuffers(1, &frame.fbo);
#if defined(__APPLE__)
    if (frame.cvTexture) {
        CFRelease(static_cast<CVOpenGLESTextureRef>(frame.cvTexture));
        frame.texture = 0; // CoreVideo's
    }
    if (frame.pixelBuffer)
        CVPixelBufferRelease(static_cast<CVPixelBufferRef>(frame.pixelBuffer));
#endif
    if (frame.texture)
        glDeleteTextures(1, &frame.texture);
    frame = OwnFrame {};
}

const void* MelonDsDs::OpenGLRenderState::LockOwnFrame(OwnFrame& frame, size_t& pitch) noexcept {
#if defined(__APPLE__)
    if (frame.pixelBuffer) {
        CVPixelBufferRef pixelBuffer = static_cast<CVPixelBufferRef>(frame.pixelBuffer);
        if (CVPixelBufferLockBaseAddress(pixelBuffer, kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess)
            return nullptr;
        pitch = CVPixelBufferGetBytesPerRow(pixelBuffer);
        return CVPixelBufferGetBaseAddress(pixelBuffer);
    }
#endif
    if (frame.copy.empty())
        return nullptr;
    // Read it back, then put it in a BGRA texture's byte order (what an IOSurface frame holds)
    glBindBuffer(GL_PIXEL_PACK_BUFFER, 0);
    glBindFramebuffer(GL_READ_FRAMEBUFFER, frame.fbo);
    glPixelStorei(GL_PACK_ALIGNMENT, 4);
    glPixelStorei(GL_PACK_ROW_LENGTH, (GLint)(frame.pitch / 4));
    glReadPixels(0, 0, (GLsizei)frame.width, (GLsizei)frame.height, GL_RGBA, GL_UNSIGNED_BYTE, frame.copy.data());
    glPixelStorei(GL_PACK_ROW_LENGTH, 0);
    for (unsigned y = 0; y < frame.height; y++) {
        uint8_t* row = frame.copy.data() + y * frame.pitch;
        for (unsigned x = 0; x < frame.width; x++)
            std::swap(row[x * 4], row[x * 4 + 2]);
    }
    pitch = frame.pitch;
    return frame.copy.data();
}

void MelonDsDs::OpenGLRenderState::UnlockOwnFrame(OwnFrame& frame) noexcept {
#if defined(__APPLE__)
    if (frame.pixelBuffer)
        CVPixelBufferUnlockBaseAddress(static_cast<CVPixelBufferRef>(frame.pixelBuffer), kCVPixelBufferLock_ReadOnly);
#endif
    (void)frame;
}

void MelonDsDs::OpenGLRenderState::PresentSharedFrame(unsigned width, unsigned height) noexcept {
    const unsigned cur = _ownFrameNext, prev = cur ^ 1u;
    OwnFrame& now = _ownFrames[cur];
    const auto issueStart = ManicTiming::Clock::now();
#if defined(__APPLE__)
    if (_ownCheckBlit)
        while (glGetError() != GL_NO_ERROR) {} // so the check below only sees the copy's
#endif
    // Flip it top-down (row 0 = the picture's top, as a software frame), 1:1, into this frame
    glDisable(GL_SCISSOR_TEST);
    glBindFramebuffer(GL_READ_FRAMEBUFFER, s_ownFbo);
    glBindFramebuffer(GL_DRAW_FRAMEBUFFER, now.fbo);
    glBlitFramebuffer(0, 0, width, height, 0, height, width, 0, GL_COLOR_BUFFER_BIT, GL_NEAREST);
#if defined(__APPLE__)
    if (_ownCheckBlit) {
        _ownCheckBlit = false;
        GLenum error = glGetError();
        if (error != GL_NO_ERROR) {
            // Can't copy into an IOSurface texture here: plain textures from the next frame on
            retro::error("Copying into an IOSurface frame failed ({}); reading frames back instead", static_cast<FormattedGLEnum>(error));
            s_ioSurfaceFailed = true;
            _ownTargetWidth = _ownTargetHeight = 0; // EnsureOwnTarget makes new frames
        }
    }
#endif
    if (now.fence)
        glDeleteSync(now.fence);
    now.fence = glFenceSync(GL_SYNC_GPU_COMMANDS_COMPLETE, 0);
    now.drawn = true;
    glFlush(); // the copy starts now; it's handed over at the next frame
    ManicTiming::Current.readIssue += ManicTiming::Since(issueStart);

    // Last frame's is done by now (a whole frame later), so its fence has passed. Right after
    // a size change there is none yet: hand over this frame's (that one waits for the GPU).
    OwnFrame& show = _ownFrames[prev].drawn ? _ownFrames[prev] : now;
    const auto mapStart = ManicTiming::Clock::now();
    if (show.fence) {
        glClientWaitSync(show.fence, GL_SYNC_FLUSH_COMMANDS_BIT, 100'000'000); // at most 100 ms
        glDeleteSync(show.fence);
        show.fence = nullptr;
    }
    size_t pitch = 0;
    const void* pixels = LockOwnFrame(show, pitch);
    const long long mapNs = ManicTiming::Since(mapStart);
    ManicTiming::Current.readMap += mapNs;
    if (mapNs > ManicTiming::Current.readMapMax)
        ManicTiming::Current.readMapMax = mapNs;
    if (pixels) {
        // The frontend copies the frame during this call (it's a software frame)
        const auto handStart = ManicTiming::Clock::now();
        retro::video_refresh(pixels, width, height, pitch);
        ManicTiming::Current.handOver += ManicTiming::Since(handStart);
        UnlockOwnFrame(show);
    } else {
        retro::video_refresh(nullptr, width, height, pitch); // show the last one again
    }
    _ownFrameNext = prev;
}

void MelonDsDs::OpenGLRenderState::DeleteOwnTarget() noexcept {
    for (OwnFrame& frame : _ownFrames)
        DeleteOwnFrame(frame);
#if defined(__APPLE__)
    if (s_textureCache) {
        CFRelease(s_textureCache);
        s_textureCache = nullptr;
    }
#endif
    if (_ownPbo[0])
        glDeleteBuffers(2, _ownPbo);
    if (_ownRenderbuffer)
        glDeleteRenderbuffers(1, &_ownRenderbuffer);
    if (_ownFlipRenderbuffer)
        glDeleteRenderbuffers(1, &_ownFlipRenderbuffer);
    if (_ownFlipFbo)
        glDeleteFramebuffers(1, &_ownFlipFbo);
    _ownFlipRenderbuffer = _ownFlipFbo = 0;
    if (s_ownFbo)
        glDeleteFramebuffers(1, &s_ownFbo);
    _ownPbo[0] = _ownPbo[1] = 0;
    _ownRenderbuffer = 0;
    s_ownFbo = 0;
    _ownTargetWidth = _ownTargetHeight = 0;
}
#endif

void MelonDsDs::OpenGLRenderState::ContextDestroyed() {
    ZoneScopedN(TracyFunction);
//    TracyGpuZone(TracyFunction);
    retro::debug(TracyFunction);
    glsm_ctl(GLSM_CTL_STATE_CONTEXT_DESTROY, nullptr);
    _openGlDebugAvailable = false;
    _needsRefresh = false;
    _contextInitialized = false;
    _screenProgram = 0;
    screen_framebuffer_texture = 0;
    screen_vertices = {};
    vertexCount = 0;
    vao = 0;
    vbo = 0;
    GL_ShaderConfig = {};
    ubo = 0;
    // TODO: Delete these objects, since the context hasn't been destroyed yet
    // (just in case it's not really destroyed afterwards)

#ifdef HAVE_TRACY
    _tracyCapture = std::nullopt;
#endif
}

void MelonDsDs::OpenGLRenderState::InitFrameState(melonDS::NDS& nds, const CoreConfig& config, const ScreenLayoutData& screenLayout) noexcept {
    ZoneScopedN(TracyFunction);
    TracyGpuZone(TracyFunction);
    retro_assert(nds.GPU.GetRenderer3D().Accelerated);

    glClearColor(0, 0, 0, 0);
    glClear(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT);
    melonDS::GLRenderer& renderer = static_cast<melonDS::GLRenderer&>(nds.GPU.GetRenderer3D());
    renderer.SetRenderSettings(config.BetterPolygonSplitting(), config.ScaleFactor());

    GL_ShaderConfig.uScreenSize = screenLayout.BufferSize();
    GL_ShaderConfig.u3DScale = screenLayout.Scale();
    GL_ShaderConfig.cursorPos = vec4(-1);

    // Respecify rather than map: no glMapBuffer on OpenGL ES, and no stall on a buffer in use.
    glBindBuffer(GL_UNIFORM_BUFFER, ubo);
    glBufferData(GL_UNIFORM_BUFFER, sizeof(GL_ShaderConfig), &GL_ShaderConfig, GL_STREAM_DRAW);

    InitVertices(screenLayout);

    glBindBuffer(GL_ARRAY_BUFFER, vbo);
    glBufferSubData(GL_ARRAY_BUFFER, 0, sizeof(screen_vertices), screen_vertices.data());
}

void MelonDsDs::OpenGLRenderState::InitVertices(const ScreenLayoutData& screenLayout) noexcept {
    ZoneScopedN(TracyFunction);
    ScreenLayout layout = screenLayout.Layout();
    HybridSideScreenDisplay hybridSideScreenDisplay = screenLayout.HybridSmallScreenLayout();
    vertexCount = GetVertexCount(layout, hybridSideScreenDisplay);

    const array<vec2, 12>& transformedPoints = screenLayout.TransformedScreenPoints();
    array<unsigned, 18> indexes = GetPositionIndexes(layout);

    // melonDS's OpenGL renderer draws both screens into a single texture,
    // the top being laid above the bottom without any gap.

    switch (layout) {
        case ScreenLayout::TurnRight:
        case ScreenLayout::TurnLeft:
        case ScreenLayout::UpsideDown:
        case ScreenLayout::TopBottom:
        case ScreenLayout::LeftRight:
        case ScreenLayout::Custom:
            // Custom layout (the one Manic uses): each screen is drawn into its own rect, given in
            // output pixels. A screen with a zero-sized rect (single-screen mode) is a degenerate
            // quad and draws nothing, the same as the software renderer's CopyScaled.
            for (unsigned i = 0; i < VERTEXES_PER_SCREEN; ++i) {
                // Top screen
                screen_vertices[i] = {
                    .position = transformedPoints[indexes[i]],
                    .texcoord = TOP_SCREEN_TEXCOORDS[i],
                };

                // Touch screen
                screen_vertices[i + VERTEXES_PER_SCREEN] = {
                    .position = transformedPoints[indexes[i + VERTEXES_PER_SCREEN]],
                    .texcoord = BOTTOM_SCREEN_TEXCOORDS[i],
                };
            }
            break;
        case ScreenLayout::BottomTop:
        case ScreenLayout::RightLeft:
            for (unsigned i = 0; i < VERTEXES_PER_SCREEN; ++i) {
                // Top screen
                screen_vertices[i] = {
                    .position = transformedPoints[indexes[i]],
                    .texcoord = BOTTOM_SCREEN_TEXCOORDS[i],
                };

                // Touch screen
                screen_vertices[i + VERTEXES_PER_SCREEN] = {
                    .position = transformedPoints[indexes[i + VERTEXES_PER_SCREEN]],
                    .texcoord = TOP_SCREEN_TEXCOORDS[i],
                };
            }
            break;
        case ScreenLayout::TopOnly:
            for (unsigned i = 0; i < VERTEXES_PER_SCREEN; ++i) {
                screen_vertices[i] = {
                    .position = transformedPoints[indexes[i]],
                    .texcoord = TOP_SCREEN_TEXCOORDS[i],
                };
            }
            break;
        case ScreenLayout::BottomOnly:
            for (unsigned i = 0; i < VERTEXES_PER_SCREEN; ++i) {
                screen_vertices[i] = {
                    .position = transformedPoints[indexes[i]],
                    .texcoord = BOTTOM_SCREEN_TEXCOORDS[i],
                };
            }
            break;
        case ScreenLayout::HybridTop:
        case ScreenLayout::FlippedHybridTop:
            for (unsigned i = 0; i < VERTEXES_PER_SCREEN; ++i) {
                // Hybrid screen
                screen_vertices[i] = {
                    .position = transformedPoints[indexes[i]],
                    .texcoord = TOP_SCREEN_TEXCOORDS[i],
                };

                // Bottom screen
                screen_vertices[i + VERTEXES_PER_SCREEN] = {
                    .position = transformedPoints[indexes[i + VERTEXES_PER_SCREEN]],
                    .texcoord = BOTTOM_SCREEN_TEXCOORDS[i],
                };

                // Top screen
                screen_vertices[i + 2*VERTEXES_PER_SCREEN] = {
                    .position = transformedPoints[indexes[i + 2*VERTEXES_PER_SCREEN]],
                    .texcoord = TOP_SCREEN_TEXCOORDS[i],
                };
                // (Won't be rendered if hybridSideScreenDisplay == HybridSideScreenDisplay::One)
            }
            break;
        case ScreenLayout::HybridBottom:
        case ScreenLayout::FlippedHybridBottom:
            for (unsigned i = 0; i < VERTEXES_PER_SCREEN; ++i) {
                // Hybrid screen
                screen_vertices[i] = {
                    .position = transformedPoints[indexes[i]],
                    .texcoord = BOTTOM_SCREEN_TEXCOORDS[i],
                };

                // Top screen
                screen_vertices[i + VERTEXES_PER_SCREEN] = {
                    .position = transformedPoints[indexes[i + VERTEXES_PER_SCREEN]],
                    .texcoord = TOP_SCREEN_TEXCOORDS[i],
                };

                // Bottom screen
                screen_vertices[i + 2*VERTEXES_PER_SCREEN] = {
                    .position = transformedPoints[indexes[i + 2*VERTEXES_PER_SCREEN]],
                    .texcoord = BOTTOM_SCREEN_TEXCOORDS[i],
                };
                // (Won't be rendered if hybridSideScreenDisplay == HybridSideScreenDisplay::One)
            }
            break;
    }
}
