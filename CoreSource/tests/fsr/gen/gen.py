# Writes the FSR look (both kinds, GLSL and slang) from the shared FSR functions in
# core_easu.glsl and core_rcas.glsl, so the twins stay identical.
# usage: python3 gen.py <System.core/Libretro/shaders/default>
import os, sys
out = sys.argv[1]
here = os.path.dirname(os.path.abspath(__file__))
core_easu = open(os.path.join(here, 'core_easu.glsl')).read().rstrip('\n')
core_rcas = open(os.path.join(here, 'core_rcas.glsl')).read().rstrip('\n')

LICENSE = """    Copyright (c) 2021 Advanced Micro Devices, Inc. All rights reserved.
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
    THE SOFTWARE."""

def header(kind, pass_desc, twin):
    if kind == 'glsl':
        reads = ("Reads whole texels, clamped to the picture: RetroArch's OpenGL driver keeps\n"
                 "    pictures in bigger (power-of-two) textures, so the texture's edge isn't the picture's.")
    else:
        reads = "Reads whole texels, clamped to the picture's edge."
    return f"""/*
    FSR 1 (AMD FidelityFX Super Resolution 1.0), {pass_desc}
    Manic EMU QoL build. The math is AMD's (ffx_fsr1.h, 32-bit path), with exact division in
    place of AMD's fast approximations. {reads}
    Twin: {twin}. The FSR functions (between the "----" lines) must stay identical in both.

{LICENSE}
*/
"""

SHARP = '#pragma parameter FSR_SHARPENING "FSR Sharpening (lower = sharper)" 0.2 0.0 2.0 0.1'

def glsl(name, pass_desc, twin, core, params, main_body):
    p = '\n' + SHARP + '\n' if params else ''
    outsz = 'uniform vec2 OutputSize;\n' if name == 'easu' else ''
    unif = ''
    if params:
        unif = """
#ifdef PARAMETER_UNIFORM
uniform float FSR_SHARPENING;
#else
#define FSR_SHARPENING 0.2
#endif
"""
    return f"""#version 130

{header('glsl', pass_desc, twin)}{p}
#if defined(VERTEX)

in vec4 VertexCoord;
in vec4 TexCoord;
out vec4 TEX0;
uniform mat4 MVPMatrix;

void main()
{{
    gl_Position = MVPMatrix * VertexCoord;
    TEX0 = TexCoord;
}}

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
{outsz}{unif}
// A texel of the picture (InputSize), clamped to its edges.
vec3 fsrFetch(ivec2 p)
{{
    return texelFetch(Texture, clamp(p, ivec2(0), ivec2(InputSize) - 1), 0).rgb;
}}

{core}

void main()
{{
{main_body}
}}

#endif
"""

def slang(name, pass_desc, twin, core, params, main_body):
    p = '\n' + SHARP + '\n' if params else ''
    extra = '\n    float FSR_SHARPENING;' if params else '\n    vec4 OutputSize;'
    return f"""#version 450

{header('slang', pass_desc, twin)}{p}
layout(push_constant) uniform Push
{{
    vec4 SourceSize;{extra}
}} params;

layout(std140, set = 0, binding = 0) uniform UBO
{{
    mat4 MVP;
}} global;

#pragma stage vertex
layout(location = 0) in vec4 Position;
layout(location = 1) in vec2 TexCoord;
layout(location = 0) out vec2 vTexCoord;

void main()
{{
    gl_Position = global.MVP * Position;
    vTexCoord = TexCoord;
}}

#pragma stage fragment
layout(location = 0) in vec2 vTexCoord;
layout(location = 0) out vec4 FragColor;
layout(set = 0, binding = 2) uniform sampler2D Source;

// A texel of the picture, clamped to its edges.
vec3 fsrFetch(ivec2 p)
{{
    return texelFetch(Source, clamp(p, ivec2(0), ivec2(params.SourceSize.xy) - 1), 0).rgb;
}}

{core}

void main()
{{
{main_body}
}}
"""

files = {
 'glsl/upscale/shaders/fsr-easu.glsl': glsl('easu', 'pass 1 of 2: EASU, the edge-adaptive upscale.',
     '../../../slang/upscale/shaders/fsr-easu.slang', core_easu, False,
     '    // The output pixel: TEX0 runs over the picture (in texture coordinates) and is at the\n'
     '    // pixel\'s centre, half a pixel from its edges.\n'
     '    ivec2 op = ivec2(floor(TEX0.xy * TextureSize / InputSize * OutputSize));\n'
     '    FragColor = vec4(fsrEasu(op, ivec2(InputSize), ivec2(OutputSize)), 1.0);'),
 'glsl/upscale/shaders/fsr-rcas.glsl': glsl('rcas', 'pass 2 of 2: RCAS, the sharpening.',
     '../../../slang/upscale/shaders/fsr-rcas.slang', core_rcas, True,
     '    // Same size as the input: the texel under the pixel.\n'
     '    FragColor = vec4(fsrRcas(ivec2(floor(TEX0.xy * TextureSize)), exp2(-FSR_SHARPENING)), 1.0);'),
 'slang/upscale/shaders/fsr-easu.slang': slang('easu', 'pass 1 of 2: EASU, the edge-adaptive upscale.',
     '../../../glsl/upscale/shaders/fsr-easu.glsl', core_easu, False,
     '    // The output pixel (vTexCoord is at its centre).\n'
     '    ivec2 op = ivec2(floor(vTexCoord * params.OutputSize.xy));\n'
     '    FragColor = vec4(fsrEasu(op, ivec2(params.SourceSize.xy), ivec2(params.OutputSize.xy)), 1.0);'),
 'slang/upscale/shaders/fsr-rcas.slang': slang('rcas', 'pass 2 of 2: RCAS, the sharpening.',
     '../../../glsl/upscale/shaders/fsr-rcas.glsl', core_rcas, True,
     '    // Same size as the input: the texel under the pixel.\n'
     '    FragColor = vec4(fsrRcas(ivec2(floor(vTexCoord * params.SourceSize.xy)), exp2(-params.FSR_SHARPENING)), 1.0);'),
 'slang/upscale/FSR.slangp': """shaders = 2

shader0 = shaders/fsr-easu.slang
filter_linear0 = false
wrap_mode0 = clamp_to_edge
scale_type0 = viewport
scale0 = 1.0

shader1 = shaders/fsr-rcas.slang
filter_linear1 = false
wrap_mode1 = clamp_to_edge

parameters = "FSR_SHARPENING"
FSR_SHARPENING = "0.200000"
""",
 'glsl/upscale/FSR.glslp': """shaders = 2

shader0 = shaders/fsr-easu.glsl
filter_linear0 = false
wrap_mode0 = clamp_to_edge
scale_type0 = viewport
scale0 = 1.0

shader1 = shaders/fsr-rcas.glsl
filter_linear1 = false
wrap_mode1 = clamp_to_edge

parameters = "FSR_SHARPENING"
FSR_SHARPENING = "0.200000"
""",
}
for rel, text in files.items():
    path = os.path.join(out, rel)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'w') as fh:
        fh.write(text)
    print(rel, len(text))
