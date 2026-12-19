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


#ifndef MELONDSDS_RENDER_OPENGL_HPP
#define MELONDSDS_RENDER_OPENGL_HPP

#include <array>
#include <cstddef>
#include <memory>
#include <optional>
#include <vector>

#include "render.hpp"

#include "PlatformOGLPrivate.h"
#include <glm/vec2.hpp>
#include <glm/vec4.hpp>

#ifdef HAVE_TRACY
#include "tracy.hpp"
#include "tracy/opengl.hpp"
#endif

namespace MelonDsDs {
    using glm::vec2;
    using glm::vec4;

    class OpenGLRenderState final : public RenderState {
    public:
        static std::unique_ptr<OpenGLRenderState> New() noexcept;
        OpenGLRenderState();
        ~OpenGLRenderState() noexcept override;
        OpenGLRenderState(const OpenGLRenderState&) = delete;
        OpenGLRenderState(OpenGLRenderState&&) = delete;
        OpenGLRenderState& operator=(const OpenGLRenderState&) = delete;
        OpenGLRenderState& operator=(OpenGLRenderState&&) = delete;
        [[nodiscard]] bool Ready() const noexcept override { return _contextInitialized; }
        void Render(
            melonDS::NDS& nds,
            const InputState& input,
            const CoreConfig& config,
            const ScreenLayoutData& screenLayout
        ) noexcept override;
        // Requests that the OpenGL context be refreshed.
        void RequestRefresh() noexcept override {
            _needsRefresh = true;
        }

        void ContextReset(melonDS::NDS& nds, const CoreConfig& config);
        void ContextDestroyed();
#ifdef MANIC_OWN_GL_CONTEXT
        // The core's own context (render/own_context.hpp) is made in the constructor; nothing
        // calls ContextReset for it, so the core does before its first frame (CoreState::Run).
        [[nodiscard]] bool NeedsOwnContextReset() const noexcept { return !_contextInitialized; }
#endif
    private:
        struct Vertex {
            vec2 position;
            vec2 texcoord;
        };

        static_assert(sizeof(Vertex) == sizeof(vec2::value_type) * 4);

        void SetUpCoreOpenGlState(const CoreConfig& config);
        void InitFrameState(melonDS::NDS& nds, const CoreConfig& config, const ScreenLayoutData& screenLayout) noexcept;
        void InitVertices(const ScreenLayoutData& screenLayout) noexcept;
        bool _openGlDebugAvailable = false;
        bool _needsRefresh = true;
        bool _contextInitialized = false;
        GLuint _screenProgram = 0;
        GLuint screen_framebuffer_texture = 0;
        std::array<Vertex, 18> screen_vertices {};
        unsigned vertexCount = 0;
        GLuint vao = 0;
        GLuint vbo = 0;

        // Must match the std140 layout of uConfig in glsl/melondsds.vert/.frag.
        // A GLSL bool is 4 bytes in std140, and the block is padded to 16 bytes; a buffer
        // smaller than the block is undefined behavior on OpenGL ES.
        struct ShaderConfig {
            vec2 uScreenSize;        // offset 0
            uint32_t u3DScale;       // offset 8
            uint32_t uFilterMode;    // offset 12
            vec4 cursorPos;          // offset 16
            uint32_t cursorVisible;  // offset 32 (bool)
            uint32_t _pad[3];        // offset 36
        };
        static_assert(sizeof(ShaderConfig) == 48);
        static_assert(offsetof(ShaderConfig, cursorPos) == 16);
        static_assert(offsetof(ShaderConfig, cursorVisible) == 32);
        ShaderConfig GL_ShaderConfig {};

        GLuint ubo = 0;
#ifdef MANIC_OWN_GL_CONTEXT
        // The frame is drawn into _ownFbo (one renderbuffer, resized with the layout; the
        // framebuffer object stays the same, since glsm keeps its name) and read back
        // through two pixel buffers: this frame's goes into one while last frame's, in the
        // other, is handed to the frontend.
        void EnsureOwnTarget(unsigned width, unsigned height) noexcept;
        void ReadBackAndPresent(unsigned width, unsigned height) noexcept;
        void DeleteOwnTarget() noexcept;
        GLuint _ownRenderbuffer = 0;
        GLuint _ownFlipFbo = 0;          // the picture flipped top-down (a 1:1 blit), read back
        GLuint _ownFlipRenderbuffer = 0;
        GLuint _ownPbo[2] = {0, 0};
        unsigned _ownPboWidth[2] = {0, 0};
        unsigned _ownPboHeight[2] = {0, 0};
        unsigned _ownTargetWidth = 0;
        unsigned _ownTargetHeight = 0;
        unsigned _ownPboNext = 0; // the pixel buffer this frame is read into

        // Shared frames (iOS; the Linux tests with MELONDSDS_TEST_SHARED_FRAMES=1): no
        // glReadPixels, which on iOS waits for everything the GPU has queued (20-35 ms a frame
        // at DS 3x on an iPhone 17 Pro, owner's game log, Dec 19). The picture is flipped into
        // one of two frames, a fence is set, and last frame's is handed over once its fence has
        // passed. On iOS a frame is a texture over an IOSurface (CoreVideo), which the CPU
        // reads directly; elsewhere, or if that fails, a plain texture read back when handed
        // over. Either way the bytes are B, G, R, X (XRGB8888) with rows top-down.
        struct OwnFrame {
            GLuint fbo = 0;
            GLuint texture = 0;          // ours, or CoreVideo's (then not deleted by us)
            void* pixelBuffer = nullptr; // CVPixelBufferRef
            void* cvTexture = nullptr;   // CVOpenGLESTextureRef
            GLsync fence = nullptr;
            unsigned width = 0, height = 0;
            size_t pitch = 0;
            bool drawn = false;
            std::vector<uint8_t> copy;   // plain textures: read back into this
        };
        bool CreateOwnFrame(OwnFrame& frame, unsigned width, unsigned height) noexcept;
        void DeleteOwnFrame(OwnFrame& frame) noexcept;
        const void* LockOwnFrame(OwnFrame& frame, size_t& pitch) noexcept;
        void UnlockOwnFrame(OwnFrame& frame) noexcept;
        void PresentSharedFrame(unsigned width, unsigned height) noexcept;
        OwnFrame _ownFrames[2];
        unsigned _ownFrameNext = 0;
        bool _ownShared = false;      // shared frames (else the pixel buffers above)
        bool _ownCheckBlit = false;   // check the first copy into new IOSurface frames
#endif

#ifdef HAVE_TRACY
        std::optional<OpenGlTracyCapture> _tracyCapture;
#endif
    };
}

#endif // MELONDSDS_RENDER_OPENGL_HPP
