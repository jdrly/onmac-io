// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#ifdef OPENQ4_RENDERER_MTL_MODULE

#include "../../idlib/precompiled.h"

#include "../RenderModuleAPI.h"
#include "../RendererDeviceCatalog.h"
#include "q4m_backend.h"

#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <cstring>

static const renderModuleServices_t *q4m_services = NULL;

idCVar r_q4mRingMegs( "r_q4mRingMegs", "16", CVAR_RENDERER | CVAR_ARCHIVE | CVAR_INTEGER,
	"Metal per-slot dynamic vertex/index/uniform ring size in megabytes (4..128)", 4, 128 );

int Q4M_GetRingMegsSetting( void ) {
	int megs = r_q4mRingMegs.GetInteger();
	if ( megs < 4 ) megs = 4;
	if ( megs > 128 ) megs = 128;
	return megs;
}

bool Q4M_DebugEnabled( void ) {
	static int cached = -1;
	if ( cached < 0 ) {
		const char *val = getenv( "Q4M_DEBUG" );
		cached = ( val != NULL && val[ 0 ] != '\0' && strcmp( val, "0" ) != 0 ) ? 1 : 0;
	}
	return cached != 0;
}

bool Q4M_OffscreenEnabled( void ) {
	static int cached = -1;
	if ( cached < 0 ) {
		const char *off = getenv( "Q4M_OFFSCREEN" );
		const char *drv = getenv( "SDL_VIDEODRIVER" );
		const bool forceOff = ( off != NULL && off[ 0 ] != '\0' && strcmp( off, "0" ) != 0 )
			|| ( drv != NULL && idStr::Icmp( drv, "dummy" ) == 0 );
		cached = forceOff ? 1 : 0;
	}
	return cached != 0;
}

bool Q4M_OffscreenSize( int *outWidth, int *outHeight ) {
	static int cached = -1;
	static int cachedW = 0;
	static int cachedH = 0;
	if ( cached < 0 ) {
		cached = 0;
		const char *off = getenv( "Q4M_OFFSCREEN" );
		if ( off != NULL ) {
			int w = 0;
			int h = 0;
			char tail = '\0';
			if ( sscanf( off, "%d%*1[xX]%d%c", &w, &h, &tail ) == 2
					&& w >= 64 && w <= 8192 && h >= 64 && h <= 8192 ) {
				cachedW = w;
				cachedH = h;
				cached = 1;
			}
		}
	}
	if ( cached != 1 ) {
		return false;
	}
	if ( outWidth != NULL ) *outWidth = cachedW;
	if ( outHeight != NULL ) *outHeight = cachedH;
	return true;
}

bool Q4M_MemorylessDepthEnabled( void ) {
	static int cached = -1;
	if ( cached < 0 ) {
		const char *val = getenv( "Q4M_MEMORYLESS_DEPTH" );
		cached = ( val != NULL && val[ 0 ] != '\0' && strcmp( val, "0" ) == 0 ) ? 0 : 1;
	}
	return cached != 0;
}

bool Q4M_InplaceGammaEnabled( void ) {
	const char *val = getenv( "Q4M_INPLACE_GAMMA" );
	return !( val != NULL && val[ 0 ] != '\0' && strcmp( val, "0" ) == 0 );
}

int Q4M_StatsInterval( void ) {
	static int cached = -2;
	if ( cached == -2 ) {
		const char *val = getenv( "Q4M_STATS" );
		if ( val == NULL || val[ 0 ] == '\0' ) {
			cached = 0;
		} else {
			int parsed = atoi( val );
			cached = parsed > 0 ? parsed : 0;
		}
	}
	return cached;
}

void Q4M_LogPrintf( const char *fmt, ... ) {
	char buf[ 2048 ];
	va_list args;
	va_start( args, fmt );
	idStr::vsnPrintf( buf, sizeof( buf ), fmt, args );
	va_end( args );

	if ( common != NULL ) {
		common->Printf( "%s", buf );
	} else if ( q4m_services != NULL && q4m_services->Printf != NULL ) {
		q4m_services->Printf( "%s", buf );
	} else {
		fputs( buf, stdout );
		fflush( stdout );
	}
}

void Q4M_LogWarning( const char *fmt, ... ) {
	char buf[ 2048 ];
	va_list args;
	va_start( args, fmt );
	idStr::vsnPrintf( buf, sizeof( buf ), fmt, args );
	va_end( args );

	if ( common != NULL ) {
		common->Warning( "%s", buf );
	} else if ( q4m_services != NULL && q4m_services->Warning != NULL ) {
		q4m_services->Warning( "%s", buf );
	} else {
		fputs( buf, stderr );
		fputc( '\n', stderr );
		fflush( stderr );
	}
}

void Q4M_LogFatal( const char *fmt, ... ) {
	char buf[ 2048 ];
	va_list args;
	va_start( args, fmt );
	idStr::vsnPrintf( buf, sizeof( buf ), fmt, args );
	va_end( args );

	if ( common != NULL ) {
		common->FatalError( "%s", buf );
	} else if ( q4m_services != NULL && q4m_services->Error != NULL ) {
		q4m_services->Error( "%s", buf );
	} else {
		fputs( buf, stderr );
		fputc( '\n', stderr );
		fflush( stderr );
		abort();
	}
}

static bool Q4M_RunProbe( bool verbose ) {
	char summary[ 256 ];
	summary[ 0 ] = '\0';
	const bool ok = Q4M_Backend_SelfTest( summary, sizeof( summary ) );
	if ( verbose && q4m_services != NULL && q4m_services->Printf != NULL ) {
		q4m_services->Printf( "q4m probe: %s (%s)\n", ok ? "ready" : "failed", summary );
	}
	return ok;
}

static bool Q4M_RunDeviceSelfTest( char *outSummary, int summaryLength ) {
	return Q4M_Backend_SelfTest( outSummary, summaryLength );
}

static const renderModuleDiagnostics_t q4m_moduleDiagnostics = {
	Q4M_RunProbe,
	Q4M_RunDeviceSelfTest,
};

const renderModuleDiagnostics_t *Q4M_GetModuleDiagnostics( void ) {
	return &q4m_moduleDiagnostics;
}

void Q4M_ModuleBindServices( const renderModuleServices_t *services ) {
	q4m_services = services;
}

void Q4M_Bringup_Shutdown( void ) {
	Q4M_ShutdownRenderDevice();
	q4m_services = NULL;
}

bool Q4M_Device_QueryCatalog( renderDeviceCatalog_t *catalog ) {
	if ( catalog == NULL ) {
		return false;
	}
	memset( catalog, 0, sizeof( *catalog ) );
	char id[ sizeof( catalog->activeId ) ];
	char name[ sizeof( catalog->devices[ 0 ].name ) ];
	id[ 0 ] = '\0';
	name[ 0 ] = '\0';
	if ( !Q4M_Backend_FillCatalog( id, sizeof( id ), name, sizeof( name ) ) ) {
		return false;
	}
	catalog->count = 1;
	idStr::Copynz( catalog->activeId, id, sizeof( catalog->activeId ) );
	idStr::Copynz( catalog->devices[ 0 ].id, id, sizeof( catalog->devices[ 0 ].id ) );
	idStr::Copynz( catalog->devices[ 0 ].name, name, sizeof( catalog->devices[ 0 ].name ) );
	catalog->devices[ 0 ].usable = true;
	catalog->devices[ 0 ].preferred = true;
	return true;
}

#endif /* OPENQ4_RENDERER_MTL_MODULE */
