#version 130

/*
    FSR 1 (AMD FidelityFX Super Resolution 1.0), pass 2 of 2: RCAS, the sharpening.
    Manic EMU QoL build. The math is AMD's (ffx_fsr1.h, 32-bit path), with exact division in
    place of AMD's fast approximations. Reads whole texels, clamped to the picture: RetroArch's OpenGL driver keeps
    pictures in bigger (power-of-two) textures, so the texture's edge isn't the picture's.
    Twin: ../../../slang/upscale/shaders/fsr-rcas.slang. The FSR functions (between the "----" lines) must stay identical in both.

    Copyright (c) 2021 Advanced Micro Devices, Inc. All rights reserved.
    Permission is hereby granted, free of charge, to any person obtaining a copy
    of this software and associated documentation files (the "Software"), to deal
    in the Software without restriction, including without limitation the rights
    to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
    copies of the Software, and to permit persons to whom the Software is
    furnished to do so, subject to the following conditions:
    The above copyright notice and this permission notice shall be included in
    all copies or substantial portions of the Software.
    THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
    IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
    FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
    AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
    LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
    OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
    THE SOFTWARE.
*/

#pragma parameter FSR_SHARPENING "FSR Sharpening (lower = sharper)" 0.2 0.0 2.0 0.1

#if defined(VERTEX)

in vec4 VertexCoord;
in vec4 TexCoord;
out vec4 TEX0;
uniform mat4 MVPMatrix;

void main()
{
    gl_Position = MVPMatrix * VertexCoord;
    TEX0 = TexCoord;
}

#elif defined(FRAGMENT)

#ifdef GL_ES
precision highp float;
precision highp int;
#endif

in vec4 TEX0;
out vec4 FragColor;
uniform sampler2D Texture;
uniform vec2 TextureSize;
uniform vec2 InputSize;

#ifdef PARAMETER_UNIFORM
uniform float FSR_SHARPENING;
#else
#define FSR_SHARPENING 0.2
#endif

// A texel of the picture (InputSize), clamped to its edges.
vec3 fsrFetch(ivec2 p)
{
    return texelFetch(Texture, clamp(p, ivec2(0), ivec2(InputSize) - 1), 0).rgb;
}

// ---- FSR 1 RCAS: the same text in the slang and GLSL versions of this file ----
#define FSR_RCAS_LIMIT (0.25 - (1.0 / 16.0))
#define FSR_RCAS_NONE (-1.0e30)

// sp: the pixel (the input is the upscaled picture, same size as the output).
// con: exp2(-sharpness) (AMD's FsrRcasCon).
vec3 fsrRcas(ivec2 sp, float con)
{
    // 3x3 cross:
    //    b
    //  d e f
    //    h
    vec3 b = fsrFetch(sp + ivec2( 0, -1));
    vec3 d = fsrFetch(sp + ivec2(-1,  0));
    vec3 e = fsrFetch(sp);
    vec3 f = fsrFetch(sp + ivec2( 1,  0));
    vec3 h = fsrFetch(sp + ivec2( 0,  1));
    // Min and max of the ring.
    vec3 mn4 = min(min(b, d), min(f, h));
    vec3 mx4 = max(max(b, d), max(f, h));
    // Limits that keep the result inside {0, 1}. AMD divides without guards: a black ring
    // (mx4 = 0) or a white one (mn4 = 1) gives 0/0 in that channel, which max() then drops.
    // The same is done explicitly here: such a limit is left out (FSR_RCAS_NONE).
    vec3 dMin = 4.0 * mx4;
    vec3 dMax = 4.0 * mn4 - 4.0;
    bvec3 noMin = lessThanEqual(dMin, vec3(0.0));
    bvec3 noMax = equal(dMax, vec3(0.0));
    vec3 hitMin = min(mn4, e) / mix(dMin, vec3(1.0), noMin);
    vec3 hitMax = (1.0 - max(mx4, e)) / mix(dMax, vec3(-1.0), noMax);
    vec3 lobeRGB = max(mix(-hitMin, vec3(FSR_RCAS_NONE), noMin),
                       mix(hitMax, vec3(FSR_RCAS_NONE), noMax));
    float lobe = max(lobeRGB.r, max(lobeRGB.g, lobeRGB.b));
    lobe = lobe <= FSR_RCAS_NONE ? 0.0 : max(-FSR_RCAS_LIMIT, min(lobe, 0.0)) * con;
    // Resolve.
    return (lobe * b + lobe * d + lobe * h + lobe * f + e) / (4.0 * lobe + 1.0);
}
// ---- end of FSR 1 RCAS ----

void main()
{
    // Same size as the input: the texel under the pixel.
    FragColor = vec4(fsrRcas(ivec2(floor(TEX0.xy * TextureSize)), exp2(-FSR_SHARPENING)), 1.0);
}

#endif
