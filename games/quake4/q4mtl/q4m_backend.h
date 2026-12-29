// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#ifndef __Q4M_BACKEND_H__
#define __Q4M_BACKEND_H__

#include <cstdint>
#include "../RenderModuleAPI.h"
#include "../tr_local.h"
#include "q4m_abi.h"
#include "q4m_cmd.h"

struct renderDeviceCatalog_t;

void Q4M_ModuleBindServices( const renderModuleServices_t *services );
const renderModuleDiagnostics_t *Q4M_GetModuleDiagnostics( void );
void Q4M_Bringup_Shutdown( void );
bool Q4M_PrepareStartupDevice( char *outReason, int reasonLength );
bool Q4M_Device_QueryCatalog( renderDeviceCatalog_t *catalog );
int  Q4M_GetRingMegsSetting( void );

bool Q4M_InitRenderDevice( void );
void Q4M_ShutdownRenderDevice( void );

bool Q4M_Image_HasDroppedLevels( unsigned int handle );
bool Q4M_Image_IsAllocated( unsigned int handle );
bool Q4M_Image_IsDynamic( unsigned int handle );
bool Q4M_Image_GetSampleFlipY( unsigned int handle );
void Q4M_Image_SetSampleFlipY( unsigned int handle, bool flipY );
q4m_pixfmt_t Q4M_Image_GetPixelFormat( unsigned int handle );
int  Q4M_Image_GetWidth( unsigned int handle );
int  Q4M_Image_GetHeight( unsigned int handle );
int  Q4M_Image_GetResidentCount( void );
uint64_t Q4M_Image_GetUnknownFormatCount( void );
uint64_t Q4M_Image_GetUploadMismatchCount( void );
uint64_t Q4M_Image_GetTotalUploadedBytes( void );
bool Q4M_Image_EnsureCopyTarget( idImage *image, int width, int height, q4m_pixfmt_t srcFmt, bool isCube, bool copyDepth );
void Q4M_Image_FlushDeferredPurges( void );
void Q4M_Image_ShutdownAll( void );

struct q4mDebugStencil_t {
	bool             enabled;
	unsigned int     func;
	unsigned int     failOp;
	unsigned int     zfailOp;
	unsigned int     zpassOp;
	unsigned int     ref;
};

void Q4M_CmdList_Init( void );
void Q4M_CmdList_Shutdown( void );
void Q4M_CmdList_BeginFrame( int frameCount );
void Q4M_CmdList_SetRenderTarget( const idRenderTexture *rt, int cubeFace = 0 );
const idRenderTexture *Q4M_CmdList_ActiveRenderTexture( void );
void Q4M_CmdList_ClearRenderTarget( bool clearColor, bool clearDepth, float depthValue, const float colorValue[4] );
void Q4M_CmdList_ClearStencilInSegment( const viewDef_t *viewDef, uint16_t stencilValue );
void Q4M_CmdList_DrawView( const viewDef_t *viewDef, bool is3D );
void Q4M_CmdList_CopyRender( idImage *image, int x, int y, int width, int height, int cubeFace, bool copyDepth );
void Q4M_CmdList_ResolveMSAA( const resolveRenderTargetCommand_t *cmd );
void Q4M_CmdList_PresentScaledScene( const presentScaledSceneCommand_t *cmd );
void Q4M_CmdList_LatchColorMapping( void );
bool Q4M_CmdList_TryHoistDynamicUpload( unsigned int handle, const q4m_image_upload_t *upload );
bool Q4M_CmdList_IsFrameOpen( void );
bool Q4M_CmdList_EmitDebugDraw( q4m_prim_t prim, const Q4MDebugVert *verts, uint32_t vertCount,
                                const float mvp[16], float pointSize, unsigned int texHandle,
                                int stateBits, int cullType, bool depthTest, bool scissorEnable,
                                const int scissorRect[4], const int viewportRect[4],
                                float depthNear, float depthFar,
                                bool polyOffsetEnable, float polyOffsetUnits, float polyOffsetFactor,
                                const q4mDebugStencil_t *stencil );
const q4m_cmd_list_t *Q4M_CmdList_Current( void );
void Q4M_CmdList_EndFrame( int swapInterval );
void Q4M_CmdList_MarkScreenshotSwap( void );
void Q4M_CmdList_RecordUnknownBlend( int stateBits );
bool Q4M_CmdList_ReadPixels( int x, int y, int width, int height, void *pixels, int components );
void Q4M_RegisterCommands( void );
void Q4M_RegisterTestSceneCommand( void );
void Q4M_ShutdownTestScene( void );

void Q4M_FixupClipSpaceZ( float dst[16], const float src[16] );
void Q4M_BuildSurfMVP( const viewDef_t *viewDef, const drawSurf_t *drawSurf, float outMvp[16] );
q4m_cull_t Q4M_ResolveCull( int cullType, bool isMirror );
bool Q4M_SurfaceMirrored( const drawSurf_t *drawSurf );
bool Q4M_BindTriGeometry( const srfTriangles_t *tri, uint32_t &outVbOff, uint32_t &outIbOff, uint8_t &outFlags );
bool Q4M_BindShadowGeometry( const srfTriangles_t *tri, uint32_t &outVbOff, uint32_t &outIbOff, uint8_t &outFlags );
void Q4M_EmitViewport( int vpX, int vpYGL, int vpW, int vpH, int fbH, float minZ, float maxZ );
void Q4M_EmitScissor( int xGL, int yGL, int w, int h, int fbW, int fbH );
void Q4M_EmitRectScissor( const viewDef_t *viewDef, const idScreenRect &sr, int fbW, int fbH );
void Q4M_EmitSurfScissor( const viewDef_t *viewDef, const drawSurf_t *drawSurf, int fbW, int fbH );
void Q4M_EmitDepthBias( float depthBias, float slopeScale );
void Q4M_EmitStencilClearQuad( const viewDef_t *viewDef, const idScreenRect &rect, int fbW, int fbH,
                               uint16_t stencilValue, uint16_t lightId );
bool Q4M_EmitDrawCmd( const q4m_cmd_t &cmd, q4m_pso_key_t psoKey );
void Q4M_GetActiveTargetInfo( uint32_t &outW, uint32_t &outH, uint8_t &outColorFmt,
                              uint8_t &outHasDepth, uint8_t &outSamples );
bool Q4M_StaticGeo_WantInteractionIndexes( void );
void Q4M_Interactions_DrawLights( const viewDef_t *viewDef );
void Q4M_Fog_DrawAllLights( const viewDef_t *viewDef );
bool Q4M_SoftParticleStageSupported( const drawSurf_t *surf, const shaderStage_t *pStage );

void Q4M_DebugGL_BeginView( const viewDef_t *viewDef );
void Q4M_DebugGL_EndView( void );
void Q4M_DebugGL_State( int stateBits );
void Q4M_DebugGL_Cull( int cullType );
void Q4M_DebugGL_BindImage( idImage *image );

bool Q4M_Device_DrawableSize( int &width, int &height );
void Q4M_Device_FlushUploadBatch( void );
void Q4M_Device_WaitUploadBatch( void );
void Q4M_Device_WaitIdleForTiming( void );
int  Q4M_PostProcess_SceneSamples( void );
bool Q4M_StaticGeo_InteractionIndexesWanted( void );
void Q4M_GpuFrameTiming_Shutdown( void );
bool Q4M_GpuFrameTiming_Available( void );
bool Q4M_GpuFrameTiming_RunSelfTest( void );
bool Q4M_GLStubs_ConsumeReadPixelsFailure( void );

#endif
