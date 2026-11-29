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

#ifndef MELONDS_DS_GLSYM_PRIVATE_H
#define MELONDS_DS_GLSYM_PRIVATE_H

#if defined(HAVE_OPENGL) || defined(HAVE_OPENGLES)
#include "PlatformOGLPrivate.h"
#endif

#ifdef HAVE_OPENGLES3
typedef double GLdouble;
typedef double GLclampd;
#endif

#ifdef HAVE_OPENGLES
// OpenGL ES has no glBindFragDataLocation, but libretro-common's glsm.c (which includes this
// header through glsym.h) still calls it in rglBindFragDataLocation. Declare it, or compilers
// that reject implicit declarations (Apple clang, GCC 14+) stop at glsm.c; the no-op
// definition is in glsym_private.cpp. Nothing calls rglBindFragDataLocation.
#ifdef __cplusplus
extern "C" {
#endif
void glBindFragDataLocation(GLuint program, GLuint colorNumber, const GLchar* name);
#ifdef __cplusplus
}
#endif
#endif

#endif //MELONDS_DS_GLSYM_PRIVATE_H
