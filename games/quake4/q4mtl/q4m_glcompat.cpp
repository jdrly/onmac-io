// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#ifdef OPENQ4_RENDERER_MTL_MODULE

#include "../../idlib/precompiled.h"

#include "../tr_local.h"
#include "q4m_backend.h"
#include "q4m_cmd.h"

#include <cstring>
#include <vector>

#ifndef OPENQ4_NO_GL_HEADERS
#error "q4m_glcompat.cpp requires OPENQ4_NO_GL_HEADERS so gl* renames to q4m_gl*"
#endif

static bool q4m_readPixelsFailed = false;

bool Q4M_GLStubs_ConsumeReadPixelsFailure( void ) {
	const bool failed = q4m_readPixelsFailed;
	q4m_readPixelsFailed = false;
	return failed;
}

static const int Q4M_DBG_MAT_STACK = 8;
static const int Q4M_DBG_ATTRIB_STACK = 4;

struct q4mDbgState_t {
	int               stateBits;
	int               cullType;
	bool              depthTest;
	bool              scissorTest;
	bool              texture2D;
	bool              polyOffsetLine;
	float             polyOffsetFactor;
	float             polyOffsetUnits;
	q4mDebugStencil_t stencil;
	float             depthNear;
	float             depthFar;
	int               viewport[4];
	int               scissor[4];
	float             pointSize;
	float             color[4];
	float             st[2];
};

struct q4mDbgCtx_t {
	bool                       active;
	bool                       inBegin;
	const viewDef_t           *viewDef;
	GLenum                     primitive;
	GLenum                     matrixMode;
	float                      mv[Q4M_DBG_MAT_STACK][16];
	float                      proj[Q4M_DBG_MAT_STACK][16];
	int                        mvDepth;
	int                        projDepth;
	q4mDbgState_t              st;
	q4mDbgState_t              attribStack[Q4M_DBG_ATTRIB_STACK];
	int                        attribDepth;
	std::vector<Q4MDebugVert>  verts;
	const byte                *vPtr;
	int                        vSize;
	int                        vStride;
	unsigned int               boundTex;
	float                      rasterPos[2];
	float                      clearColor[4];
	int                        clearStencil;
};

static q4mDbgCtx_t s_dbg;

static const float kIdentity[16] = {
	1, 0, 0, 0,
	0, 1, 0, 0,
	0, 0, 1, 0,
	0, 0, 0, 1
};

static float *Q4M_DbgCurMat( void ) {
	return s_dbg.matrixMode == GL_PROJECTION
		? s_dbg.proj[ s_dbg.projDepth ]
		: s_dbg.mv[ s_dbg.mvDepth ];
}

static void Q4M_DbgPushVertex( float x, float y, float z, float w ) {
	Q4MDebugVert v;
	v.position.x = x;
	v.position.y = y;
	v.position.z = z;
	v.position.w = w;
	v.color.x = s_dbg.st.color[0];
	v.color.y = s_dbg.st.color[1];
	v.color.z = s_dbg.st.color[2];
	v.color.w = s_dbg.st.color[3];
	v.st.x = s_dbg.st.st[0];
	v.st.y = s_dbg.st.st[1];
	v.pad.x = 0.0f;
	v.pad.y = 0.0f;
	s_dbg.verts.push_back( v );
}

static void Q4M_DbgFlushPrimitive( GLenum mode, const Q4MDebugVert *src, size_t count ) {
	if ( !s_dbg.active || src == NULL || count == 0u ) {
		return;
	}
	float mvp[16];
	myGlMultMatrix( s_dbg.mv[ s_dbg.mvDepth ], s_dbg.proj[ s_dbg.projDepth ], mvp );

	std::vector<Q4MDebugVert> assembled;
	q4m_prim_t prim = Q4M_PRIM_TRIANGLES;

	switch ( mode ) {
		case GL_POINTS:
			prim = Q4M_PRIM_POINTS;
			assembled.assign( src, src + count );
			break;
		case GL_LINES:
			prim = Q4M_PRIM_LINES;
			if ( count >= 2u ) {
				assembled.assign( src, src + ( count & ~size_t(1) ) );
			}
			break;
		case 0x0003u: /* LINE_STRIP */
			prim = Q4M_PRIM_LINES;
			for ( size_t i = 0; i + 1u < count; ++i ) {
				assembled.push_back( src[i] );
				assembled.push_back( src[i + 1u] );
			}
			break;
		case GL_LINE_LOOP:
			prim = Q4M_PRIM_LINES;
			if ( count >= 2u ) {
				for ( size_t i = 0; i + 1u < count; ++i ) {
					assembled.push_back( src[i] );
					assembled.push_back( src[i + 1u] );
				}
				assembled.push_back( src[count - 1u] );
				assembled.push_back( src[0] );
			}
			break;
		case GL_TRIANGLES:
			prim = Q4M_PRIM_TRIANGLES;
			if ( count >= 3u ) {
				assembled.assign( src, src + ( count - ( count % 3u ) ) );
			}
			break;
		case GL_TRIANGLE_STRIP:
			prim = Q4M_PRIM_TRIANGLES;
			for ( size_t i = 0; i + 2u < count; ++i ) {
				if ( ( i & 1u ) == 0u ) {
					assembled.push_back( src[i] );
					assembled.push_back( src[i + 1u] );
					assembled.push_back( src[i + 2u] );
				} else {
					assembled.push_back( src[i + 1u] );
					assembled.push_back( src[i] );
					assembled.push_back( src[i + 2u] );
				}
			}
			break;
		case 0x0006u: /* TRIANGLE_FAN */
		case GL_POLYGON:
			prim = Q4M_PRIM_TRIANGLES;
			for ( size_t i = 1u; i + 1u < count; ++i ) {
				assembled.push_back( src[0] );
				assembled.push_back( src[i] );
				assembled.push_back( src[i + 1u] );
			}
			break;
		case GL_QUADS:
			prim = Q4M_PRIM_TRIANGLES;
			for ( size_t i = 0; i + 3u < count; i += 4u ) {
				assembled.push_back( src[i + 0u] );
				assembled.push_back( src[i + 1u] );
				assembled.push_back( src[i + 2u] );
				assembled.push_back( src[i + 0u] );
				assembled.push_back( src[i + 2u] );
				assembled.push_back( src[i + 3u] );
			}
			break;
		case 0x0008u: /* QUAD_STRIP */
			prim = Q4M_PRIM_TRIANGLES;
			for ( size_t i = 0; i + 3u < count; i += 2u ) {
				assembled.push_back( src[i + 0u] );
				assembled.push_back( src[i + 1u] );
				assembled.push_back( src[i + 2u] );
				assembled.push_back( src[i + 2u] );
				assembled.push_back( src[i + 1u] );
				assembled.push_back( src[i + 3u] );
			}
			break;
		default:
			return;
	}

	if ( assembled.empty() ) {
		return;
	}
	const unsigned int tex = s_dbg.st.texture2D ? s_dbg.boundTex : 0u;
	Q4M_CmdList_EmitDebugDraw(
		prim,
		assembled.data(),
		static_cast<uint32_t>( assembled.size() ),
		mvp,
		s_dbg.st.pointSize,
		tex,
		s_dbg.st.stateBits,
		s_dbg.st.cullType,
		s_dbg.st.depthTest,
		s_dbg.st.scissorTest,
		s_dbg.st.scissor,
		s_dbg.st.viewport,
		s_dbg.st.depthNear,
		s_dbg.st.depthFar,
		s_dbg.st.polyOffsetLine,
		s_dbg.st.polyOffsetUnits,
		s_dbg.st.polyOffsetFactor,
		&s_dbg.st.stencil );
}

void Q4M_DebugGL_BeginView( const viewDef_t *viewDef ) {
	s_dbg.active = true;
	s_dbg.inBegin = false;
	s_dbg.viewDef = viewDef;
	s_dbg.verts.clear();
	s_dbg.matrixMode = GL_MODELVIEW;
	s_dbg.mvDepth = 0;
	s_dbg.projDepth = 0;
	s_dbg.attribDepth = 0;
	std::memcpy( s_dbg.mv[0], viewDef != NULL ? viewDef->worldSpace.modelViewMatrix : kIdentity, sizeof( kIdentity ) );
	std::memcpy( s_dbg.proj[0], viewDef != NULL ? viewDef->projectionMatrix : kIdentity, sizeof( kIdentity ) );
	std::memset( &s_dbg.st, 0, sizeof( s_dbg.st ) );
	s_dbg.st.stateBits = GLS_SRCBLEND_ONE | GLS_DSTBLEND_ZERO;
	s_dbg.st.cullType = CT_TWO_SIDED;
	s_dbg.st.depthTest = true;
	s_dbg.st.stencil.enabled = false;
	s_dbg.st.stencil.func = GL_ALWAYS;
	s_dbg.st.stencil.failOp = GL_KEEP;
	s_dbg.st.stencil.zfailOp = GL_KEEP;
	s_dbg.st.stencil.zpassOp = GL_KEEP;
	s_dbg.st.stencil.ref = 0u;
	s_dbg.st.depthNear = 0.0f;
	s_dbg.st.depthFar = 1.0f;
	s_dbg.st.pointSize = 1.0f;
	s_dbg.st.color[0] = s_dbg.st.color[1] = s_dbg.st.color[2] = s_dbg.st.color[3] = 1.0f;
	s_dbg.clearStencil = 0;
	if ( viewDef != NULL ) {
		s_dbg.st.viewport[0] = viewDef->viewport.x1;
		s_dbg.st.viewport[1] = viewDef->viewport.y1;
		s_dbg.st.viewport[2] = viewDef->viewport.x2 - viewDef->viewport.x1 + 1;
		s_dbg.st.viewport[3] = viewDef->viewport.y2 - viewDef->viewport.y1 + 1;
		s_dbg.st.scissor[0] = viewDef->viewport.x1 + viewDef->scissor.x1;
		s_dbg.st.scissor[1] = viewDef->viewport.y1 + viewDef->scissor.y1;
		s_dbg.st.scissor[2] = viewDef->scissor.x2 - viewDef->scissor.x1 + 1;
		s_dbg.st.scissor[3] = viewDef->scissor.y2 - viewDef->scissor.y1 + 1;
	}
	s_dbg.boundTex = 0u;
	s_dbg.vPtr = NULL;
	s_dbg.vSize = 3;
	s_dbg.vStride = 0;
}

void Q4M_DebugGL_EndView( void ) {
	s_dbg.active = false;
	s_dbg.inBegin = false;
	s_dbg.verts.clear();
}

void Q4M_DebugGL_State( int stateBits ) {
	s_dbg.st.stateBits = stateBits;
}

void Q4M_DebugGL_Cull( int cullType ) {
	s_dbg.st.cullType = cullType;
}

void Q4M_DebugGL_BindImage( idImage *image ) {
	if ( image != NULL && image->IsLoaded() ) {
		s_dbg.boundTex = image->GetDeviceHandle();
	} else {
		s_dbg.boundTex = 0u;
	}
}

extern "C" {

void glArrayElement( GLint idx ) {
	if ( !s_dbg.active || !s_dbg.inBegin || s_dbg.vPtr == NULL || idx < 0 ) {
		return;
	}
	const int stride = s_dbg.vStride > 0 ? s_dbg.vStride : ( s_dbg.vSize * static_cast<int>( sizeof( float ) ) );
	const float *p = reinterpret_cast<const float *>( s_dbg.vPtr + static_cast<size_t>( idx ) * static_cast<size_t>( stride ) );
	const float z = s_dbg.vSize >= 3 ? p[2] : 0.0f;
	const float w = s_dbg.vSize >= 4 ? p[3] : 1.0f;
	Q4M_DbgPushVertex( p[0], p[1], z, w );
}

void glBegin( GLenum mode ) {
	if ( !s_dbg.active ) {
		return;
	}
	s_dbg.inBegin = true;
	s_dbg.primitive = mode;
	s_dbg.verts.clear();
}

void glBindTexture( GLenum target, GLuint texture ) {
	if ( target == GL_TEXTURE_2D ) {
		s_dbg.boundTex = texture;
	}
}

void glClear( GLbitfield mask ) {
	if ( !s_dbg.active ) {
		return;
	}
	const bool clrColor = ( mask & GL_COLOR_BUFFER_BIT ) != 0;
	const bool clrDepth = ( mask & GL_DEPTH_BUFFER_BIT ) != 0;
	const bool clrStencil = ( mask & GL_STENCIL_BUFFER_BIT ) != 0;
	if ( clrColor || clrDepth ) {
		Q4M_CmdList_ClearRenderTarget( clrColor, clrDepth, 1.0f, s_dbg.clearColor );
	}
	if ( clrStencil ) {
		Q4M_CmdList_ClearStencilInSegment( s_dbg.viewDef, static_cast<uint16_t>( s_dbg.clearStencil & 0xff ) );
	}
}

void glClearColor( GLclampf r, GLclampf g, GLclampf b, GLclampf a ) {
	s_dbg.clearColor[0] = r;
	s_dbg.clearColor[1] = g;
	s_dbg.clearColor[2] = b;
	s_dbg.clearColor[3] = a;
}

void glClearStencil( GLint s ) {
	s_dbg.clearStencil = s;
}

void glColor3f( GLfloat r, GLfloat g, GLfloat b ) {
	s_dbg.st.color[0] = r; s_dbg.st.color[1] = g; s_dbg.st.color[2] = b; s_dbg.st.color[3] = 1.0f;
}

void glColor3fv( const GLfloat *v ) {
	if ( v != NULL ) {
		glColor3f( v[0], v[1], v[2] );
	}
}

void glColor4f( GLfloat r, GLfloat g, GLfloat b, GLfloat a ) {
	s_dbg.st.color[0] = r; s_dbg.st.color[1] = g; s_dbg.st.color[2] = b; s_dbg.st.color[3] = a;
}

void glColor4fv( const GLfloat *v ) {
	if ( v != NULL ) {
		glColor4f( v[0], v[1], v[2], v[3] );
	}
}

void glColor4ubv( const GLubyte *v ) {
	if ( v != NULL ) {
		glColor4f( v[0] / 255.0f, v[1] / 255.0f, v[2] / 255.0f, v[3] / 255.0f );
	}
}

void glColorMask( GLboolean r, GLboolean g, GLboolean b, GLboolean a ) {
	int bits = s_dbg.st.stateBits & ~( GLS_REDMASK | GLS_GREENMASK | GLS_BLUEMASK | GLS_ALPHAMASK );
	if ( !r ) bits |= GLS_REDMASK;
	if ( !g ) bits |= GLS_GREENMASK;
	if ( !b ) bits |= GLS_BLUEMASK;
	if ( !a ) bits |= GLS_ALPHAMASK;
	s_dbg.st.stateBits = bits;
}

void glCopyTexImage2D( GLenum, GLint, GLenum, GLint, GLint, GLsizei, GLsizei, GLint ) {}
void glCopyTexSubImage2D( GLenum, GLint, GLint, GLint, GLint, GLint, GLsizei, GLsizei ) {}
void glDeleteTextures( GLsizei, const GLuint * ) {}

void glDepthMask( GLboolean flag ) {
	if ( flag ) {
		s_dbg.st.stateBits &= ~GLS_DEPTHMASK;
	} else {
		s_dbg.st.stateBits |= GLS_DEPTHMASK;
	}
}

void glDepthRange( GLclampd zNear, GLclampd zFar ) {
	s_dbg.st.depthNear = static_cast<float>( zNear );
	s_dbg.st.depthFar = static_cast<float>( zFar );
}

void glDisable( GLenum cap ) {
	if ( cap == GL_DEPTH_TEST ) s_dbg.st.depthTest = false;
	else if ( cap == GL_SCISSOR_TEST ) s_dbg.st.scissorTest = false;
	else if ( cap == GL_TEXTURE_2D ) s_dbg.st.texture2D = false;
	else if ( cap == GL_CULL_FACE ) s_dbg.st.cullType = CT_TWO_SIDED;
	else if ( cap == GL_STENCIL_TEST ) s_dbg.st.stencil.enabled = false;
	else if ( cap == GL_POLYGON_OFFSET_LINE || cap == GL_POLYGON_OFFSET_FILL ) s_dbg.st.polyOffsetLine = false;
}

void glDisableClientState( GLenum ) {}

void glDrawArrays( GLenum mode, GLint first, GLsizei count ) {
	if ( !s_dbg.active || s_dbg.vPtr == NULL || first < 0 || count <= 0 ) {
		return;
	}
	const int stride = s_dbg.vStride > 0 ? s_dbg.vStride : ( s_dbg.vSize * static_cast<int>( sizeof( float ) ) );
	std::vector<Q4MDebugVert> tmp;
	tmp.reserve( static_cast<size_t>( count ) );
	for ( GLsizei i = 0; i < count; ++i ) {
		const float *p = reinterpret_cast<const float *>(
			s_dbg.vPtr + static_cast<size_t>( first + i ) * static_cast<size_t>( stride ) );
		Q4MDebugVert v;
		v.position.x = p[0];
		v.position.y = p[1];
		v.position.z = s_dbg.vSize >= 3 ? p[2] : 0.0f;
		v.position.w = s_dbg.vSize >= 4 ? p[3] : 1.0f;
		v.color.x = s_dbg.st.color[0];
		v.color.y = s_dbg.st.color[1];
		v.color.z = s_dbg.st.color[2];
		v.color.w = s_dbg.st.color[3];
		v.st.x = s_dbg.st.st[0];
		v.st.y = s_dbg.st.st[1];
		v.pad.x = v.pad.y = 0.0f;
		tmp.push_back( v );
	}
	Q4M_DbgFlushPrimitive( mode, tmp.data(), tmp.size() );
}

void glDrawBuffer( GLenum ) {}

void glDrawElements( GLenum mode, GLsizei count, GLenum type, const GLvoid *indices ) {
	if ( !s_dbg.active || s_dbg.vPtr == NULL || indices == NULL || count <= 0 ) {
		return;
	}
	const int stride = s_dbg.vStride > 0 ? s_dbg.vStride : ( s_dbg.vSize * static_cast<int>( sizeof( float ) ) );
	std::vector<Q4MDebugVert> tmp;
	tmp.reserve( static_cast<size_t>( count ) );
	for ( GLsizei i = 0; i < count; ++i ) {
		uint32_t idx = 0u;
		if ( type == GL_UNSIGNED_INT ) {
			idx = reinterpret_cast<const uint32_t *>( indices )[i];
		} else if ( type == GL_UNSIGNED_SHORT ) {
			idx = reinterpret_cast<const uint16_t *>( indices )[i];
		} else {
			return;
		}
		const float *p = reinterpret_cast<const float *>( s_dbg.vPtr + static_cast<size_t>( idx ) * static_cast<size_t>( stride ) );
		Q4MDebugVert v;
		v.position.x = p[0];
		v.position.y = p[1];
		v.position.z = s_dbg.vSize >= 3 ? p[2] : 0.0f;
		v.position.w = s_dbg.vSize >= 4 ? p[3] : 1.0f;
		v.color.x = s_dbg.st.color[0];
		v.color.y = s_dbg.st.color[1];
		v.color.z = s_dbg.st.color[2];
		v.color.w = s_dbg.st.color[3];
		v.st.x = s_dbg.st.st[0];
		v.st.y = s_dbg.st.st[1];
		v.pad.x = v.pad.y = 0.0f;
		tmp.push_back( v );
	}
	Q4M_DbgFlushPrimitive( mode, tmp.data(), tmp.size() );
}

void glDrawPixels( GLsizei, GLsizei, GLenum, GLenum, const GLvoid * ) {}

void glEnable( GLenum cap ) {
	if ( cap == GL_DEPTH_TEST ) s_dbg.st.depthTest = true;
	else if ( cap == GL_SCISSOR_TEST ) s_dbg.st.scissorTest = true;
	else if ( cap == GL_TEXTURE_2D ) s_dbg.st.texture2D = true;
	else if ( cap == GL_STENCIL_TEST ) s_dbg.st.stencil.enabled = true;
	else if ( cap == GL_POLYGON_OFFSET_LINE || cap == GL_POLYGON_OFFSET_FILL ) s_dbg.st.polyOffsetLine = true;
}

void glEnd( void ) {
	if ( !s_dbg.active || !s_dbg.inBegin ) {
		return;
	}
	s_dbg.inBegin = false;
	if ( !s_dbg.verts.empty() ) {
		Q4M_DbgFlushPrimitive( s_dbg.primitive, s_dbg.verts.data(), s_dbg.verts.size() );
		s_dbg.verts.clear();
	}
}

void glFinish( void ) {
	Q4M_Backend_WaitIdle();
}

void glFlush( void ) {}
void glGenTextures( GLsizei, GLuint * ) {}
void glGetBooleanv( GLenum, GLboolean * ) {}
GLenum glGetError( void ) { return 0; }
void glGetFloatv( GLenum, GLfloat * ) {}

void glGetIntegerv( GLenum pname, GLint *params ) {
	if ( params == NULL ) {
		return;
	}
	switch ( pname ) {
		case GL_MAX_TEXTURE_SIZE: *params = 16384; break;
		case GL_MAX_TEXTURE_UNITS_ARB: *params = 8; break;
		default: *params = 0; break;
	}
}

const GLubyte *glGetString( GLenum ) { return reinterpret_cast<const GLubyte *>( "" ); }
void glGetTexLevelParameteriv( GLenum, GLint, GLenum, GLint * ) {}
GLboolean glIsEnabled( GLenum ) { return GL_FALSE; }
void glLineWidth( GLfloat ) {}

void glLoadIdentity( void ) {
	std::memcpy( Q4M_DbgCurMat(), kIdentity, sizeof( kIdentity ) );
}

void glLoadMatrixf( const GLfloat *m ) {
	if ( m != NULL ) {
		std::memcpy( Q4M_DbgCurMat(), m, sizeof( kIdentity ) );
	}
}

void glMatrixMode( GLenum mode ) {
	s_dbg.matrixMode = mode;
}

void glOrtho( GLdouble left, GLdouble right, GLdouble bottom, GLdouble top, GLdouble zNear, GLdouble zFar ) {
	const double rl = right - left;
	const double tb = top - bottom;
	const double fn = zFar - zNear;
	if ( rl == 0.0 || tb == 0.0 || fn == 0.0 ) {
		return;
	}
	float ortho[16];
	std::memset( ortho, 0, sizeof( ortho ) );
	ortho[0]  = static_cast<float>( 2.0 / rl );
	ortho[5]  = static_cast<float>( 2.0 / tb );
	ortho[10] = static_cast<float>( -2.0 / fn );
	ortho[12] = static_cast<float>( -( right + left ) / rl );
	ortho[13] = static_cast<float>( -( top + bottom ) / tb );
	ortho[14] = static_cast<float>( -( zFar + zNear ) / fn );
	ortho[15] = 1.0f;
	float *cur = Q4M_DbgCurMat();
	float out[16];
	myGlMultMatrix( ortho, cur, out );
	std::memcpy( cur, out, sizeof( out ) );
}

void glPixelStorei( GLenum, GLint ) {}

void glPointSize( GLfloat size ) {
	s_dbg.st.pointSize = size > 1.0f ? size : 1.0f;
}

void glPolygonMode( GLenum, GLenum mode ) {
	if ( mode == 0x1B01u ) {
		s_dbg.st.stateBits |= GLS_POLYMODE_LINE;
	} else {
		s_dbg.st.stateBits &= ~GLS_POLYMODE_LINE;
	}
}

void glPolygonOffset( GLfloat factor, GLfloat units ) {
	s_dbg.st.polyOffsetFactor = factor;
	s_dbg.st.polyOffsetUnits = units;
}

void glPopAttrib( void ) {
	if ( s_dbg.attribDepth > 0 ) {
		s_dbg.st = s_dbg.attribStack[ --s_dbg.attribDepth ];
	}
}

void glPopMatrix( void ) {
	if ( s_dbg.matrixMode == GL_PROJECTION ) {
		if ( s_dbg.projDepth > 0 ) s_dbg.projDepth--;
	} else {
		if ( s_dbg.mvDepth > 0 ) s_dbg.mvDepth--;
	}
}

void glPushAttrib( GLbitfield ) {
	if ( s_dbg.attribDepth < Q4M_DBG_ATTRIB_STACK ) {
		s_dbg.attribStack[ s_dbg.attribDepth++ ] = s_dbg.st;
	}
}

void glPushMatrix( void ) {
	if ( s_dbg.matrixMode == GL_PROJECTION ) {
		if ( s_dbg.projDepth + 1 < Q4M_DBG_MAT_STACK ) {
			std::memcpy( s_dbg.proj[ s_dbg.projDepth + 1 ], s_dbg.proj[ s_dbg.projDepth ], sizeof( kIdentity ) );
			s_dbg.projDepth++;
		}
	} else {
		if ( s_dbg.mvDepth + 1 < Q4M_DBG_MAT_STACK ) {
			std::memcpy( s_dbg.mv[ s_dbg.mvDepth + 1 ], s_dbg.mv[ s_dbg.mvDepth ], sizeof( kIdentity ) );
			s_dbg.mvDepth++;
		}
	}
}

void glRasterPos2f( GLfloat x, GLfloat y ) {
	s_dbg.rasterPos[0] = x;
	s_dbg.rasterPos[1] = y;
}

void glReadBuffer( GLenum ) {}

void glReadPixels( GLint x, GLint y, GLsizei width, GLsizei height, GLenum format, GLenum type, GLvoid *pixels ) {
	if ( ( format == GL_RGB || format == GL_RGBA ) && type == GL_UNSIGNED_BYTE ) {
		if ( !Q4M_CmdList_ReadPixels( x, y, width, height, pixels, format == GL_RGBA ? 4 : 3 ) ) {
			q4m_readPixelsFailed = true;
		}
		return;
	}
	q4m_readPixelsFailed = true;
}

void glScissor( GLint x, GLint y, GLsizei w, GLsizei h ) {
	s_dbg.st.scissor[0] = x;
	s_dbg.st.scissor[1] = y;
	s_dbg.st.scissor[2] = w;
	s_dbg.st.scissor[3] = h;
}

void glStencilFunc( GLenum func, GLint ref, GLuint mask ) {
	(void)mask;
	s_dbg.st.stencil.func = func;
	s_dbg.st.stencil.ref = static_cast<unsigned int>( ref & 0xff );
}

void glStencilOp( GLenum fail, GLenum zfail, GLenum zpass ) {
	s_dbg.st.stencil.failOp = fail;
	s_dbg.st.stencil.zfailOp = zfail;
	s_dbg.st.stencil.zpassOp = zpass;
}

void glTexCoord2f( GLfloat s, GLfloat t ) {
	s_dbg.st.st[0] = s;
	s_dbg.st.st[1] = t;
}

void glTexImage2D( GLenum, GLint, GLint, GLsizei, GLsizei, GLint, GLenum, GLenum, const GLvoid * ) {}
void glTexParameterf( GLenum, GLenum, GLfloat ) {}
void glTexParameteri( GLenum, GLenum, GLint ) {}
void glTexSubImage2D( GLenum, GLint, GLint, GLint, GLsizei, GLsizei, GLenum, GLenum, const GLvoid * ) {}

void glVertex2f( GLfloat x, GLfloat y ) {
	if ( s_dbg.active && s_dbg.inBegin ) {
		Q4M_DbgPushVertex( x, y, 0.0f, 1.0f );
	}
}

void glVertex3f( GLfloat x, GLfloat y, GLfloat z ) {
	if ( s_dbg.active && s_dbg.inBegin ) {
		Q4M_DbgPushVertex( x, y, z, 1.0f );
	}
}

void glVertex3fv( const GLfloat *v ) {
	if ( s_dbg.active && s_dbg.inBegin && v != NULL ) {
		Q4M_DbgPushVertex( v[0], v[1], v[2], 1.0f );
	}
}

void glVertexPointer( GLint size, GLenum type, GLsizei stride, const GLvoid *pointer ) {
	if ( type != GL_FLOAT ) {
		s_dbg.vPtr = NULL;
		return;
	}
	s_dbg.vSize = size;
	s_dbg.vStride = stride;
	s_dbg.vPtr = static_cast<const byte *>( pointer );
}

void glViewport( GLint x, GLint y, GLsizei w, GLsizei h ) {
	s_dbg.st.viewport[0] = x;
	s_dbg.st.viewport[1] = y;
	s_dbg.st.viewport[2] = w;
	s_dbg.st.viewport[3] = h;
}

} /* extern "C" */

bool QGL_Init( const char *dllname ) {
	(void)dllname;
	return true;
}

void QGL_Shutdown( void ) {
}

#endif /* OPENQ4_RENDERER_MTL_MODULE */
