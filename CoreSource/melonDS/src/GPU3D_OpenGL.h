/*
    Copyright 2016-2024 melonDS team

    This file is part of melonDS.

    melonDS is free software: you can redistribute it and/or modify it under
    the terms of the GNU General Public License as published by the Free
    Software Foundation, either version 3 of the License, or (at your option)
    any later version.

    melonDS is distributed in the hope that it will be useful, but WITHOUT ANY
    WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS
    FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.

    You should have received a copy of the GNU General Public License along
    with melonDS. If not, see http://www.gnu.org/licenses/.
*/

#pragma once

#ifdef OGLRENDERER_ENABLED
#include <vector>
#include "GPU3D.h"
#include "GPU_OpenGL.h"
#include "OpenGLSupport.h"

namespace melonDS
{
class GPU;

class GLRenderer : public Renderer3D
{
public:
    ~GLRenderer() override;
    void Reset(GPU& gpu) override;

    void SetRenderSettings(bool betterpolygons, int scale) noexcept;
    void SetBetterPolygons(bool betterpolygons) noexcept;
    void SetScaleFactor(int scale) noexcept;
    [[nodiscard]] bool GetBetterPolygons() const noexcept { return BetterPolygons; }
    [[nodiscard]] int GetScaleFactor() const noexcept { return ScaleFactor; }

    void VCount144(GPU& gpu) override {};
    void RenderFrame(GPU& gpu) override;
    void Stop(const GPU& gpu) override;
    u32* GetLine(int line) override;

    // Manic QoL build: time GetLine spent waiting for the 3D frame (its buffer map), in
    // nanoseconds, and how often; melonDS DS logs and clears them (game log timing line)
    static inline long long ManicCaptureWaitNs = 0;
    static inline unsigned ManicCaptureWaits = 0;

    void SetupAccelFrame() override;
    void PrepareCaptureFrame() override;
    void Blit(const GPU& gpu) override;

    void BindOutputTexture(int buffer) override;

    static std::unique_ptr<GLRenderer> New() noexcept;
private:
    // Used by New()
    GLRenderer(GLCompositor&& compositor) noexcept;

    // GL version requirements
    // * texelFetch: 3.0 (GLSL 1.30)     (3.2/1.50 for MS)
    // * UBO: 3.1

    struct RendererPolygon
    {
        Polygon* PolyData;

        u32 NumIndices;
        u32 IndicesOffset;
        GLuint PrimType;

        u32 NumEdgeIndices;
        u32 EdgeIndicesOffset;

        u32 RenderKey;
    };

    GLCompositor CurGLCompositor;
    RendererPolygon PolygonList[2048] {};

    bool BuildRenderShader(u32 flags, const std::string& vs, const std::string& fs);
    void UseRenderShader(u32 flags);
    void SetupPolygon(RendererPolygon* rp, Polygon* polygon) const;
    u32* SetupVertex(const Polygon* poly, int vid, const Vertex* vtx, u32 vtxattr, u32* vptr) const;
    u32* SetupVertexAt(const Polygon* poly, int vid, const Vertex* vtx, u32 vtxattr, u32* vptr, u32 x, u32 y) const;
    void BuildPolygons(RendererPolygon* polygons, int npolys);
    // Builds the edge-marking bands: a strip 1 DS pixel wide along the inside of every opaque
    // polygon's outline (see the final pass).
    void BuildEdgeBands(int npolys);
    int RenderSinglePolygon(int i) const;
    int RenderPolygonBatch(int i) const;
    int RenderPolygonEdgeBatch(int i) const;
    void RenderSceneChunk(const GPU3D& gpu3d, int y, int h);

    // Enables or disables each render target for the following draws. This is how the
    // renderer masks writes per target; OpenGL ES 3.0 has no glColorMaski.
    void SetDrawBuffers(bool color, bool polyID, bool edge, bool fog);
    // Uploads the texture and palette VRAM that changed since the last frame.
    void UploadTextureVRAM(GPU& gpu);
    // Draws every shader with every blend/target state it's used with, offscreen, so that
    // drivers that finish compiling pipelines on first draw (Apple's) do it at boot
    // instead of the first time a game uses an effect.
    void WarmUpPipelines();

    enum
    {
        RenderFlag_WBuffer     = 0x01,
        RenderFlag_Trans       = 0x02,
        RenderFlag_ShadowMask  = 0x04,
        RenderFlag_Edge        = 0x08,
    };


    GLuint ClearShaderPlain {};

    GLuint RenderShader[16] {};
    GLuint CurShaderID = -1;

    GLuint FinalPassEdgeShader {};
    GLuint FinalPassFogShader {};
    GLint FinalPassEdgeClearPolyIDLoc = -1;
    GLint FinalPassEdgeClearDepthLoc = -1;

    // std140 compliant structure
    struct
    {
        float uScreenSize[2];       // vec2       0 / 2
        u32 uDispCnt;               // int        2 / 1
        u32 __pad0;
        float uToonColors[32][4];   // vec4[32]   4 / 128
        float uEdgeColors[8][4];    // vec4[8]    132 / 32
        float uFogColor[4];         // vec4       164 / 4
        float uFogDensity[34][4];   // float[34]  168 / 136
        u32 uFogOffset;             // int        304 / 1
        u32 uFogShift;              // int        305 / 1
        u32 _pad1[2];               // int        306 / 2
    } ShaderConfig {};

    GLuint ShaderConfigUBO {};
    int NumFinalPolys {}, NumOpaqueFinalPolys {};

    GLuint ClearVertexBufferID = 0, ClearVertexArrayID {};
    GLint ClearUniformLoc[4] {};

    // vertex buffer
    // * XYZW: 4x16bit
    // * RGBA: 4x8bit
    // * ST: 2x16bit
    // * polygon data: 3x32bit (polygon/texture attributes)
    //
    // polygon attributes:
    // * bit4-7, 11, 14-15, 24-29: POLYGON_ATTR
    // * bit16-20: Z shift
    // * bit8: front-facing (?)
    // * bit9: W-buffering (?)

    GLuint VertexBufferID {};
    u32 VertexBuffer[10240 * 7] {};
    u32 NumVertices {};

    GLuint VertexArrayID {};
    GLuint IndexBufferID {};
    u16 IndexBuffer[2048 * 40] {};
    u32 NumIndices {}, NumEdgeIndices {};

    const u32 EdgeIndicesOffset = 2048 * 30;

    GLuint TexMemID {};
    GLuint TexPalMemID {};

    // edge-marking bands (same vertex layout as VertexBuffer, drawn as plain triangles)
    GLuint EdgeBandBufferID {}, EdgeBandArrayID {};
    std::vector<u32> EdgeBandVertices;
    u32 NumEdgeBandVertices {};

    int ScaleFactor {};
    bool BetterPolygons {};
    int ScreenW {}, ScreenH {};

    // Attribute buffers (all R8, one value per pixel):
    // opaque polygon ID (for edge marking), edge-marking candidate flag, fog flag.
    GLuint ColorBufferTex {}, DepthBufferTex {};
    GLuint PolyIDBufferTex {}, EdgeBufferTex {}, FogBufferTex {};
    GLuint DownScaleBufferTex {};
    GLuint PixelbufferID {};

    // MainFramebuffer has every target; FinalPassFramebuffer only has the color buffer,
    // so the fog/edge passes can sample depth and attributes without a feedback loop.
    GLuint MainFramebuffer {}, FinalPassFramebuffer {}, DownscaleFramebuffer {};
    u32 CurDrawBufferMask = ~0u;
    bool TextureVRAMNeedsFullUpload = true;
    bool PipelinesWarmedUp = false;
    u32 Framebuffer[256*192] {};
};
}
#endif