// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#ifdef OPENQ4_RENDERER_MTL_MODULE

#include "../../idlib/precompiled.h"

#include "../tr_local.h"
#include "../RenderModuleAPI.h"
#include "../DisplayPresentation.h"
#include "../RendererMetrics.h"
#include "q4m_backend.h"

#include <cstring>

bool R_GetInitialWindowSize( bool fullScreen, int *width, int *height );

static const renderWindowServices_t *q4m_windowServices = NULL;
static void *q4m_metalView = NULL;
static bool q4m_deviceInitialized = false;
static bool q4m_hasInitializedOnce = false;
static int q4m_drawableWidth = 1280;
static int q4m_drawableHeight = 720;
static int q4m_lastRequestedSamples = 1;

static int Q4M_ResolveSwapInterval( void ) {
	if ( R_IsRecoverableRendererRestart() ) {
		const renderWindowRequest_t *request = R_GetRecoverableWindowRequest();
		if ( request != NULL && request->swapInterval >= 0 ) {
			return request->swapInterval > 0 ? 1 : 0;
		}
	}
	return r_swapInterval.GetInteger() > 0 ? 1 : 0;
}

static bool Q4M_ApplyRequestedScreenParms( const renderWindowParms_t &parms ) {
	if ( !R_IsRecoverableRendererRestart() ) {
		return q4m_windowServices->ApplyScreenParms( &parms );
	}
	const renderWindowRequest_t *request = R_GetRecoverableWindowRequest();
	renderWindowState_t observed;
	memset( &observed, 0, sizeof( observed ) );
	char error[ 512 ] = {};
	if ( request == NULL
			|| q4m_windowServices->ApplyScreenParmsStrict == NULL
			|| !q4m_windowServices->ApplyScreenParmsStrict( request, &observed, error, sizeof( error ) ) ) {
		Q4M_LogWarning( "q4m: strict screen parameter application failed: %s", error );
		R_DisplayPresentationFailed( RDP_SCREEN_FAILED );
		return false;
	}
	return true;
}

static void Q4M_ApplyOffscreenWindowInfo( renderModuleWindowInfo_t &info ) {
	int offW = 0;
	int offH = 0;
	if ( Q4M_OffscreenSize( &offW, &offH ) ) {
		info.pixelWidth = offW;
		info.pixelHeight = offH;
		info.uiViewportX = 0;
		info.uiViewportY = 0;
		info.uiViewportWidth = offW;
		info.uiViewportHeight = offH;
	}
}

static void Q4M_FillGLConfig( const renderModuleWindowInfo_t &windowInfo, bool fullScreen ) {
	static const char vendorString[] = "Apple Inc.";
#ifdef Q4M_BACKEND_NULL
	static const char versionString[] = "Metal 3 (null)";
#else
	static const char versionString[] = "Metal 3";
#endif

	glConfig.renderer_string = Q4M_Backend_RendererString();
	glConfig.vendor_string = vendorString;
	glConfig.version_string = versionString;
	glConfig.extensions_string = "";
	glConfig.wgl_extensions_string = "";
	glConfig.gpuClass = RendererGpuClass::Integrated;
	glConfig.dedicatedVideoMemoryMB = Q4M_Backend_RecommendedVideoMemoryMB();

	glConfig.maxTextureSize = 16384;
	glConfig.maxTextureUnits = 8;
	glConfig.maxTextureCoords = 8;
	glConfig.maxTextureImageUnits = 16;

	glConfig.colorBits = 32;
	glConfig.depthBits = 24;
	glConfig.stencilBits = 8;

	q4m_drawableWidth = windowInfo.pixelWidth > 0 ? windowInfo.pixelWidth : 1280;
	q4m_drawableHeight = windowInfo.pixelHeight > 0 ? windowInfo.pixelHeight : 720;
	glConfig.vidWidth = q4m_drawableWidth;
	glConfig.vidHeight = q4m_drawableHeight;
	glConfig.uiViewportX = windowInfo.uiViewportX;
	glConfig.uiViewportY = windowInfo.uiViewportY;
	glConfig.uiViewportWidth = windowInfo.uiViewportWidth > 0 ? windowInfo.uiViewportWidth : q4m_drawableWidth;
	glConfig.uiViewportHeight = windowInfo.uiViewportHeight > 0 ? windowInfo.uiViewportHeight : q4m_drawableHeight;
	glConfig.isFullscreen = fullScreen;

	glConfig.allowARB2Path = true;
	glConfig.textureNonPowerOfTwoAvailable = true;
	glConfig.textureCompressionAvailable = true;
	glConfig.bptcTextureCompressionAvailable = r_useBPTC.GetBool();
	glConfig.cubeMapAvailable = true;

	R_PublishCompressionCapsToImageTools();
}

static void Q4M_CleanupFailedStartup( bool reusedPreserved ) {
	if ( !reusedPreserved && q4m_metalView != NULL && q4m_windowServices != NULL && q4m_windowServices->DestroyMetalView != NULL ) {
		q4m_windowServices->DestroyMetalView( q4m_metalView );
	}
	q4m_metalView = NULL;
	if ( !reusedPreserved && q4m_windowServices != NULL && q4m_windowServices->DestroyAttemptWindow != NULL ) {
		q4m_windowServices->DestroyAttemptWindow();
	}
}

bool Q4M_PrepareStartupDevice( char *outReason, int reasonLength ) {
	if ( outReason != NULL && reasonLength > 0 ) {
		outReason[ 0 ] = '\0';
	}
	if ( q4m_deviceInitialized ) {
		return true;
	}

	q4m_windowServices = Sys_GetRenderWindowServices();
	if ( q4m_windowServices == NULL ) {
		R_DisplayPresentationFailed( RDP_INIT_FAILED );
		if ( outReason != NULL && reasonLength > 0 ) {
			idStr::Copynz( outReason, "q4m: no window services on this platform backend", reasonLength );
		}
		return false;
	}
	if ( !q4m_windowServices->PrepareWindowSystem() ) {
		R_DisplayPresentationFailed( RDP_INIT_FAILED );
		if ( outReason != NULL && reasonLength > 0 ) {
			idStr::Copynz( outReason, "q4m: window system preparation failed", reasonLength );
		}
		return false;
	}

	glimpParms_t parms;
	memset( &parms, 0, sizeof( parms ) );
	parms.hiddenWindow = r_hiddenWindow.GetBool();
	parms.fullScreen = !parms.hiddenWindow && r_fullscreen.GetBool() && !R_ForceWindowForRendererRestart();
	if ( !R_GetInitialWindowSize( parms.fullScreen, &parms.width, &parms.height ) ) {
		parms.width = 1280;
		parms.height = 720;
	}
	parms.borderless = !parms.hiddenWindow && !parms.fullScreen && r_borderless.GetBool();
	parms.displayHz = r_displayRefresh.GetInteger();

	renderWindowParms_t windowParms;
	memset( &windowParms, 0, sizeof( windowParms ) );
	windowParms.width = parms.width;
	windowParms.height = parms.height;
	windowParms.fullScreen = parms.fullScreen;
	windowParms.borderless = parms.borderless;
	windowParms.hiddenWindow = parms.hiddenWindow;
	windowParms.displayHz = parms.displayHz;

	if ( R_IsRecoverableRendererRestart() ) {
		const renderWindowRequest_t *request = R_GetRecoverableWindowRequest();
		if ( request == NULL || request->parms.multiSamples < 0 || request->parms.multiSamples > 4 || request->parms.stereo ) {
			R_DisplayPresentationFailed( RDP_INIT_FAILED );
			if ( outReason != NULL && reasonLength > 0 ) {
				idStr::Copynz( outReason, "q4m: strict framebuffer request is unsupported", reasonLength );
			}
			return false;
		}
		windowParms = request->parms;
	}

	renderFramebufferDesc_t desc;
	memset( &desc, 0, sizeof( desc ) );
	desc.surfaceKind = RENDER_SURFACE_METAL;
	desc.redBits = 8;
	desc.greenBits = 8;
	desc.blueBits = 8;
	desc.alphaBits = 8;
	desc.depthBits = 24;
	desc.stencilBits = 8;
	desc.doubleBuffer = true;

	renderModuleWindowInfo_t windowInfo;
	memset( &windowInfo, 0, sizeof( windowInfo ) );
	bool reusedPreserved = false;
	if ( !q4m_windowServices->CreateWindowForFramebuffer( &desc, &windowParms, &windowInfo, &reusedPreserved ) ) {
		R_DisplayPresentationFailed( RDP_INIT_FAILED );
		if ( outReason != NULL && reasonLength > 0 ) {
			idStr::Copynz( outReason, "q4m: window creation failed", reasonLength );
		}
		return false;
	}

	const bool offscreen = Q4M_OffscreenEnabled();
	void *metalLayer = NULL;
#ifndef Q4M_BACKEND_NULL
	if ( !offscreen ) {
		if ( q4m_windowServices->CreateMetalView == NULL
				|| !q4m_windowServices->CreateMetalView( &q4m_metalView, &metalLayer )
				|| metalLayer == NULL ) {
			Q4M_CleanupFailedStartup( reusedPreserved );
			R_DisplayPresentationFailed( RDP_INIT_FAILED );
			if ( outReason != NULL && reasonLength > 0 ) {
				idStr::Copynz( outReason, "q4m: CreateMetalView failed on Metal window", reasonLength );
			}
			return false;
		}
	}
#endif

	if ( !Q4M_ApplyRequestedScreenParms( windowParms ) ) {
		Q4M_CleanupFailedStartup( reusedPreserved );
		R_DisplayPresentationFailed( RDP_SCREEN_FAILED );
		if ( outReason != NULL && reasonLength > 0 ) {
			idStr::Copynz( outReason, "q4m: screen parameter application failed", reasonLength );
		}
		return false;
	}
	q4m_windowServices->RefreshNativeWindowHandles( &windowInfo );
	Q4M_ApplyOffscreenWindowInfo( windowInfo );

	const int pixelW = windowInfo.pixelWidth > 0 ? windowInfo.pixelWidth : ( windowParms.width > 0 ? windowParms.width : 1280 );
	const int pixelH = windowInfo.pixelHeight > 0 ? windowInfo.pixelHeight : ( windowParms.height > 0 ? windowParms.height : 720 );
	const int requestedSamples = r_multiSamples.GetInteger() > 1 ? r_multiSamples.GetInteger() : 1;
	q4m_lastRequestedSamples = requestedSamples;
	const int ringMegs = Q4M_GetRingMegsSetting();
	if ( !Q4M_Backend_Init( metalLayer, pixelW, pixelH, requestedSamples, ringMegs, offscreen, outReason, reasonLength ) ) {
		Q4M_CleanupFailedStartup( reusedPreserved );
		R_DisplayPresentationFailed( RDP_INIT_FAILED );
		return false;
	}
	Q4M_CmdList_Init();

	if ( q4m_hasInitializedOnce ) {
		Q4M_Backend_RecordRestart();
	}
	q4m_hasInitializedOnce = true;

	Q4M_FillGLConfig( windowInfo, windowParms.fullScreen );
	q4m_deviceInitialized = true;
	R_DisplayPresentationBeginDevice();
	const int activeSamples = Q4M_Backend_GetSamples() > 1 ? Q4M_Backend_GetSamples() : 0;
	R_DisplayPresentationParameters( activeSamples, Q4M_ResolveSwapInterval(), -1, RDP_PARAMETER_SAMPLES | RDP_PARAMETER_SWAP_INTERVAL );
	R_DisplayPresentationReady();
	return true;
}

bool Q4M_InitRenderDevice( void ) {
	char reason[ 256 ];
	if ( !Q4M_PrepareStartupDevice( reason, sizeof( reason ) ) ) {
		Q4M_LogWarning( "%s", reason );
		return false;
	}
	renderModuleWindowInfo_t windowInfo;
	memset( &windowInfo, 0, sizeof( windowInfo ) );
	if ( q4m_windowServices != NULL && q4m_windowServices->RefreshNativeWindowHandles != NULL ) {
		q4m_windowServices->RefreshNativeWindowHandles( &windowInfo );
		Q4M_ApplyOffscreenWindowInfo( windowInfo );
		Q4M_FillGLConfig( windowInfo, glConfig.isFullscreen );
	}
	glConfig.isInitialized = true;
	Q4M_RegisterCommands();
	if ( q4m_windowServices != NULL && q4m_windowServices->NotifyWindowReady != NULL ) {
		q4m_windowServices->NotifyWindowReady();
	}
	Sys_InitInput();
	if ( Q4M_DebugEnabled() ) {
		Q4M_LogPrintf( "q4m: renderer initialized (%s, %dx%d)\n",
			glConfig.renderer_string, glConfig.vidWidth, glConfig.vidHeight );
	}
	return true;
}

void Q4M_ShutdownRenderDevice( void ) {
	Q4M_ShutdownTestScene();
	R_RendererMetrics_ShutdownGpuTimers();
	Q4M_CmdList_Shutdown();
	Q4M_Image_ShutdownAll();
	Q4M_Backend_Shutdown();
	if ( !q4m_deviceInitialized && q4m_metalView == NULL ) {
		return;
	}
	memset( static_cast<void *>( &backEnd ), 0, sizeof( backEnd ) );
	if ( q4m_windowServices != NULL ) {
		q4m_windowServices->BeginWindowTeardown();
		if ( q4m_metalView != NULL && q4m_windowServices->DestroyMetalView != NULL ) {
			q4m_windowServices->DestroyMetalView( q4m_metalView );
			q4m_metalView = NULL;
		}
		q4m_windowServices->FinishWindowTeardown();
	} else {
		q4m_metalView = NULL;
	}
	q4m_deviceInitialized = false;
	glConfig.isInitialized = false;
	R_DisplayPresentationShutdown();
}

bool Q4M_Device_DrawableSize( int &width, int &height ) {
	if ( !q4m_deviceInitialized ) {
		return false;
	}
	width = q4m_drawableWidth;
	height = q4m_drawableHeight;
	return true;
}

bool GLimp_Init( glimpParms_t parms ) {
	(void)parms;
	return Q4M_InitRenderDevice();
}

void GLimp_Shutdown( void ) {
	Q4M_ShutdownRenderDevice();
}

bool GLimp_SetScreenParms( glimpParms_t parms ) {
	if ( q4m_windowServices == NULL ) {
		R_DisplayPresentationFailed( RDP_SCREEN_FAILED );
		return false;
	}
	renderWindowParms_t windowParms;
	memset( &windowParms, 0, sizeof( windowParms ) );
	windowParms.width = parms.width;
	windowParms.height = parms.height;
	windowParms.fullScreen = parms.fullScreen;
	windowParms.borderless = parms.borderless;
	windowParms.hiddenWindow = parms.hiddenWindow;
	windowParms.displayHz = parms.displayHz;
	if ( R_IsRecoverableRendererRestart() ) {
		const renderWindowRequest_t *request = R_GetRecoverableWindowRequest();
		if ( request == NULL || request->parms.multiSamples < 0 || request->parms.multiSamples > 4 || request->parms.stereo ) {
			R_DisplayPresentationFailed( RDP_SCREEN_FAILED );
			return false;
		}
		windowParms = request->parms;
	}
	if ( !Q4M_ApplyRequestedScreenParms( windowParms ) ) {
		R_DisplayPresentationFailed( RDP_SCREEN_FAILED );
		return false;
	}
	renderModuleWindowInfo_t info;
	memset( &info, 0, sizeof( info ) );
	q4m_windowServices->RefreshNativeWindowHandles( &info );
	Q4M_ApplyOffscreenWindowInfo( info );
	const int newW = info.pixelWidth > 0 ? info.pixelWidth : q4m_drawableWidth;
	const int newH = info.pixelHeight > 0 ? info.pixelHeight : q4m_drawableHeight;
	if ( newW != q4m_drawableWidth || newH != q4m_drawableHeight ) {
		Q4M_Backend_Resize( newW, newH );
	}
	Q4M_FillGLConfig( info, windowParms.fullScreen );
	R_DisplayPresentationBeginDevice();
	const int activeSamples = Q4M_Backend_GetSamples() > 1 ? Q4M_Backend_GetSamples() : 0;
	R_DisplayPresentationParameters( activeSamples, Q4M_ResolveSwapInterval(), -1, RDP_PARAMETER_SAMPLES | RDP_PARAMETER_SWAP_INTERVAL );
	R_DisplayPresentationReady();
	return true;
}

void GLimp_SwapBuffers( void ) {
	if ( q4m_windowServices != NULL && q4m_windowServices->RefreshNativeWindowHandles != NULL ) {
		renderModuleWindowInfo_t info;
		memset( &info, 0, sizeof( info ) );
		q4m_windowServices->RefreshNativeWindowHandles( &info );
		Q4M_ApplyOffscreenWindowInfo( info );
		if ( info.pixelWidth > 0 && info.pixelHeight > 0 ) {
			const bool resized = ( info.pixelWidth != q4m_drawableWidth || info.pixelHeight != q4m_drawableHeight );
			q4m_drawableWidth = info.pixelWidth;
			q4m_drawableHeight = info.pixelHeight;
			glConfig.vidWidth = q4m_drawableWidth;
			glConfig.vidHeight = q4m_drawableHeight;
			if ( resized ) {
				Q4M_Backend_Resize( q4m_drawableWidth, q4m_drawableHeight );
			}
		}
		glConfig.uiViewportX = info.uiViewportX;
		glConfig.uiViewportY = info.uiViewportY;
		glConfig.uiViewportWidth = info.uiViewportWidth > 0 ? info.uiViewportWidth : q4m_drawableWidth;
		glConfig.uiViewportHeight = info.uiViewportHeight > 0 ? info.uiViewportHeight : q4m_drawableHeight;
	}
	const int desiredSamples = r_multiSamples.GetInteger() > 1 ? r_multiSamples.GetInteger() : 1;
	if ( desiredSamples != q4m_lastRequestedSamples ) {
		q4m_lastRequestedSamples = desiredSamples;
		Q4M_Backend_SetSamples( desiredSamples );
	}
	Q4M_CmdList_EndFrame( Q4M_ResolveSwapInterval() );
	R_DisplayPresentationSubmitted();
	R_DisplayPresentationPresented();
}

void GLimp_ActivateContext( void ) {
}

void GLimp_DeactivateContext( void ) {
}

bool GLimp_EnsureActiveContext( const char *operation ) {
	(void)operation;
	return q4m_deviceInitialized;
}

void *GLimp_ExtensionPointer( const char *name ) {
	(void)name;
	return NULL;
}

void GLimp_SetGamma( unsigned short red[256], unsigned short green[256], unsigned short blue[256] ) {
	(void)red;
	(void)green;
	(void)blue;
}

bool GLimp_UseNativeGammaRamps( void ) {
	return false;
}

void GLimp_EnableLogging( bool enable ) {
	(void)enable;
}

void GLimp_PreserveWindowOnShutdown( bool preserve ) {
	(void)preserve;
}

void GLimp_WakeBackEnd( void *data ) {
	(void)data;
}

void GLimp_FrontEndSleep( void ) {
}

void *GLimp_BackEndSleep( void ) {
	return NULL;
}

bool GLimp_SpawnRenderThread( void ( *function )( void ) ) {
	(void)function;
	return false;
}

#endif /* OPENQ4_RENDERER_MTL_MODULE */
