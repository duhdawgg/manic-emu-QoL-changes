#version 130

/*
    FSR 1 (AMD FidelityFX Super Resolution 1.0), pass 1 of 2: EASU, the edge-adaptive upscale.
    Manic EMU QoL build. The math is AMD's (ffx_fsr1.h, 32-bit path), with exact division in
    place of AMD's fast approximations. Reads whole texels, clamped to the picture: RetroArch's OpenGL driver keeps
    pictures in bigger (power-of-two) textures, so the texture's edge isn't the picture's.
    Twin: ../../../slang/upscale/shaders/fsr-easu.slang. The FSR functions (between the "----" lines) must stay identical in both.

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
uniform vec2 OutputSize;

// A texel of the picture (InputSize), clamped to its edges.
vec3 fsrFetch(ivec2 p)
{
    return texelFetch(Texture, clamp(p, ivec2(0), ivec2(InputSize) - 1), 0).rgb;
}

// ---- FSR 1 EASU: the same text in the slang and GLSL versions of this file ----
float fsrLuma(vec3 c) { return c.b * 0.5 + (c.r * 0.5 + c.g); }

// Accumulates the gradient direction and edge length of one of the four input texels around
// the output pixel (AMD's FsrEasuSetF). AMD multiplies by an approximate reciprocal of lenX,
// which is 0 only when dirX is 0 too: the result is then 0, as here.
void fsrEasuSet(inout vec2 dir, inout float len, float w,
                float lA, float lB, float lC, float lD, float lE)
{
    float lenX = max(abs(lD - lC), abs(lC - lB));
    float dirX = lD - lB;
    dir.x += dirX * w;
    lenX = clamp(abs(dirX) / max(lenX, 1.0e-30), 0.0, 1.0);
    lenX *= lenX;
    len += lenX * w;
    float lenY = max(abs(lE - lC), abs(lC - lA));
    float dirY = lE - lA;
    dir.y += dirY * w;
    lenY = clamp(abs(dirY) / max(lenY, 1.0e-30), 0.0, 1.0);
    lenY *= lenY;
    len += lenY * w;
}

// One tap of the kernel (AMD's FsrEasuTapF): a windowed approximation of Lanczos 2, stretched
// along the edge.
void fsrEasuTap(inout vec3 aC, inout float aW, vec2 off, vec2 dir, vec2 len,
                float lob, float clp, vec3 c)
{
    vec2 v;
    v.x = off.x * dir.x + off.y * dir.y;
    v.y = off.x * (-dir.y) + off.y * dir.x;
    v *= len;
    float d2 = min(v.x * v.x + v.y * v.y, clp);
    float wB = (2.0 / 5.0) * d2 - 1.0;
    float wA = lob * d2 - 1.0;
    wB *= wB;
    wA *= wA;
    wB = (25.0 / 16.0) * wB - (25.0 / 16.0 - 1.0);
    float w = wB * wA;
    aC += c * w;
    aW += w;
}

// op: the output pixel. Its centre in input texels, minus 0.5, is (op + 0.5) * inSize / outSize
// - 0.5 (AMD's FsrEasuCon). It is worked out with whole numbers, so texel 'f' (sp) and the
// fraction (pp) are exact: in floating point, a centre that falls exactly on a texel (at 3x,
// every third pixel) can round to either side, and the other side uses a different 12-tap
// pattern, which shows at edges.
// The 12 taps:
//    b c
//  e f g h
//  i j k l
//    n o
vec3 fsrEasu(ivec2 op, ivec2 inSize, ivec2 outSize)
{
    ivec2 den = 2 * outSize;
    ivec2 num = (2 * op + 1) * inSize - outSize + den; // + den: never negative
    ivec2 sp = num / den - 1;
    vec2 pp = vec2(num - (sp + 1) * den) / vec2(den);
    vec3 b = fsrFetch(sp + ivec2( 0, -1));
    vec3 c = fsrFetch(sp + ivec2( 1, -1));
    vec3 e = fsrFetch(sp + ivec2(-1,  0));
    vec3 f = fsrFetch(sp);
    vec3 g = fsrFetch(sp + ivec2( 1,  0));
    vec3 h = fsrFetch(sp + ivec2( 2,  0));
    vec3 i = fsrFetch(sp + ivec2(-1,  1));
    vec3 j = fsrFetch(sp + ivec2( 0,  1));
    vec3 k = fsrFetch(sp + ivec2( 1,  1));
    vec3 l = fsrFetch(sp + ivec2( 2,  1));
    vec3 n = fsrFetch(sp + ivec2( 0,  2));
    vec3 o = fsrFetch(sp + ivec2( 1,  2));
    float bL = fsrLuma(b);
    float cL = fsrLuma(c);
    float eL = fsrLuma(e);
    float fL = fsrLuma(f);
    float gL = fsrLuma(g);
    float hL = fsrLuma(h);
    float iL = fsrLuma(i);
    float jL = fsrLuma(j);
    float kL = fsrLuma(k);
    float lL = fsrLuma(l);
    float nL = fsrLuma(n);
    float oL = fsrLuma(o);

    // Direction and length, bilinearly weighted over the 4 texels around the pixel.
    vec2 dir = vec2(0.0);
    float len = 0.0;
    fsrEasuSet(dir, len, (1.0 - pp.x) * (1.0 - pp.y), bL, eL, fL, gL, jL);
    fsrEasuSet(dir, len, pp.x * (1.0 - pp.y), cL, fL, gL, hL, kL);
    fsrEasuSet(dir, len, (1.0 - pp.x) * pp.y, fL, iL, jL, kL, nL);
    fsrEasuSet(dir, len, pp.x * pp.y, gL, jL, kL, lL, oL);

    // Normalize the direction (a flat area gets {1, 0}).
    vec2 dir2 = dir * dir;
    float dirR = dir2.x + dir2.y;
    bool zro = dirR < (1.0 / 32768.0);
    dirR = zro ? 1.0 : inversesqrt(dirR);
    dir.x = zro ? 1.0 : dir.x;
    dir *= dirR;
    // Length from {0 to 2} to {0 to 1}, shaped with a square.
    len = len * 0.5;
    len *= len;
    // Stretch the kernel from 1.0 (horizontal or vertical) to sqrt(2.0) (diagonal) along edges.
    float stretch = (dir.x * dir.x + dir.y * dir.y) / max(abs(dir.x), abs(dir.y));
    vec2 len2 = vec2(1.0 + (stretch - 1.0) * len, 1.0 - 0.5 * len);
    // The negative lobe and the window end (distance^2) move with the amount of edge.
    float lob = 0.5 + ((1.0 / 4.0 - 0.04) - 0.5) * len;
    float clp = 1.0 / lob;

    // Accumulate, then clamp to the 4 nearest texels (no ringing).
    vec3 min4 = min(min(f, g), min(j, k));
    vec3 max4 = max(max(f, g), max(j, k));
    vec3 aC = vec3(0.0);
    float aW = 0.0;
    fsrEasuTap(aC, aW, vec2( 0.0, -1.0) - pp, dir, len2, lob, clp, b);
    fsrEasuTap(aC, aW, vec2( 1.0, -1.0) - pp, dir, len2, lob, clp, c);
    fsrEasuTap(aC, aW, vec2(-1.0,  1.0) - pp, dir, len2, lob, clp, i);
    fsrEasuTap(aC, aW, vec2( 0.0,  1.0) - pp, dir, len2, lob, clp, j);
    fsrEasuTap(aC, aW, vec2( 0.0,  0.0) - pp, dir, len2, lob, clp, f);
    fsrEasuTap(aC, aW, vec2(-1.0,  0.0) - pp, dir, len2, lob, clp, e);
    fsrEasuTap(aC, aW, vec2( 1.0,  1.0) - pp, dir, len2, lob, clp, k);
    fsrEasuTap(aC, aW, vec2( 2.0,  1.0) - pp, dir, len2, lob, clp, l);
    fsrEasuTap(aC, aW, vec2( 2.0,  0.0) - pp, dir, len2, lob, clp, h);
    fsrEasuTap(aC, aW, vec2( 1.0,  0.0) - pp, dir, len2, lob, clp, g);
    fsrEasuTap(aC, aW, vec2( 1.0,  2.0) - pp, dir, len2, lob, clp, o);
    fsrEasuTap(aC, aW, vec2( 0.0,  2.0) - pp, dir, len2, lob, clp, n);
    return min(max4, max(min4, aC / aW));
}
// ---- end of FSR 1 EASU ----

void main()
{
    // The output pixel: TEX0 runs over the picture (in texture coordinates) and is at the
    // pixel's centre, half a pixel from its edges.
    ivec2 op = ivec2(floor(TEX0.xy * TextureSize / InputSize * OutputSize));
    FragColor = vec4(fsrEasu(op, ivec2(InputSize), ivec2(OutputSize)), 1.0);
}

#endif
