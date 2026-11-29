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

#ifndef OPENGLSUPPORT_H
#define OPENGLSUPPORT_H

#include <stdio.h>
#include <string.h>

#include "Platform.h"
#include "PlatformOGL.h"

// OpenGL flavor. Desktop builds target OpenGL 3.1 (GLSL 1.40); mobile builds (iOS, Android)
// target OpenGL ES 3.0 (GLSL ES 3.00). Only core ES 3.0 functionality is used on ES:
// no extensions, so the renderer works on every ES 3.0 driver, including Apple's.
#if defined(HAVE_OPENGLES) && !defined(MELONDS_GLES)
#define MELONDS_GLES 1
#endif

// Prepended to every shader. Shaders declare fragment outputs with OUT(n), which becomes an
// explicit output location on GLSL ES (it has no glBindFragDataLocation) and a plain `out`
// on desktop GLSL 1.40 (which binds outputs with glBindFragDataLocation instead).
// All sampler types used anywhere get an explicit precision: GLSL ES has no default
// precision for integer samplers, and int defaults to mediump (16 bits) in fragment shaders,
// which is too small for the packed polygon attributes.
#ifdef MELONDS_GLES
#define kShaderHeader "#version 300 es\n" \
    "precision highp float;\n" \
    "precision highp int;\n" \
    "precision highp sampler2D;\n" \
    "precision highp usampler2D;\n" \
    "#define OUT(n) layout(location = n) out\n"
#else
#define kShaderHeader "#version 140\n" \
    "#define OUT(n) out\n"
#endif

namespace melonDS::OpenGL
{

void LoadShaderCache();
void SaveShaderCache();

struct AttributeTarget
{
    const char* Name;
    u32 Location;
};


bool CompileVertexFragmentProgram(GLuint& result,
    const std::string& vs, const std::string& fs,
    const std::string& name,
    const std::initializer_list<AttributeTarget>& vertexInAttrs,
    const std::initializer_list<AttributeTarget>& fragmentOutAttrs);

bool CompileComputeProgram(GLuint& result, const std::string& source, const std::string& name);

// Replaces `tex` with a new texture of the new size, with the old contents scaled into it
// (linear filtering), so a resolution change shows the previous frame instead of a blank one.
// The new texture uses nearest filtering and clamp-to-edge, like every render target here.
// If oldW/oldH is 0 the texture is just (re)allocated. Leaves framebuffer 0 bound.
void ResizeTextureKeepingContents(GLuint& tex, int oldW, int oldH, int newW, int newH,
    GLenum internalFormat, GLenum format, GLenum type);

}

#endif // OPENGLSUPPORT_H
