/*
 * q1mtl_gltypes.h - Plain-C GL scalar typedefs for ezQuake shared headers under RENDERER_OPTION_METAL.
 * License: GPL-2.0-or-later
 */

#ifndef Q1MTL_GLTYPES_H
#define Q1MTL_GLTYPES_H

typedef char           GLchar;
typedef unsigned int   GLenum;
typedef unsigned char  GLboolean;
typedef int            GLint;
typedef unsigned int   GLuint;
typedef int            GLsizei;
typedef float          GLfloat;
typedef void           GLvoid;

#ifndef APIENTRY
#define APIENTRY
#endif

#ifndef GL_NO_ERROR
#define GL_NO_ERROR         0
#endif

#ifndef GL_UNSIGNED_BYTE
#define GL_UNSIGNED_BYTE    0x1401
#endif

#ifndef GL_FLOAT
#define GL_FLOAT            0x1406
#endif

#ifndef GL_RGBA
#define GL_RGBA             0x1908
#endif

#endif
