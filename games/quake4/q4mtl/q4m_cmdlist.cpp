// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#ifdef OPENQ4_RENDERER_MTL_MODULE

#include "../../idlib/precompiled.h"

#include "../tr_local.h"
#include "../RendererContracts.h"
#include "q4m_backend.h"
#include "q4m_cmd.h"
#include "q4m_programs.h"
#include "q4m_state.h"
#include "q4m_variants.h"

#include <cstdlib>
#include <cstring>
#include <unordered_map>

static_assert( sizeof( idDrawVert ) == Q4M_DRAWVERT_STRIDE, "idDrawVert stride must match Q4M_DRAWVERT_STRIDE" );
static_assert( offsetof( idDrawVert, xyz ) == Q4M_DRAWVERT_OFF_XYZ, "idDrawVert.xyz offset mismatch" );
static_assert( offsetof( idDrawVert, color ) == Q4M_DRAWVERT_OFF_COLOR, "idDrawVert.color offset mismatch" );
static_assert( offsetof( idDrawVert, normal ) == Q4M_DRAWVERT_OFF_NORMAL, "idDrawVert.normal offset mismatch" );
static_assert( offsetof( idDrawVert, st ) == Q4M_DRAWVERT_OFF_ST, "idDrawVert.st offset mismatch" );
static_assert( sizeof( shadowCache_t ) == Q4M_SHADOWVERT_STRIDE, "shadowCache_t stride must match Q4M_SHADOWVERT_STRIDE" );

extern idCVar r_useScissor;
extern idCVar r_skipDynamicTextures;
extern idCVar r_skipAmbient;
extern idCVar r_skipNewAmbient;
extern idCVar r_skipDecals;
extern idCVar r_skipPostProcess;
extern idCVar r_gamma;
extern idCVar r_brightness;
extern idCVar r_softParticleFadeDistance;
extern idCVar r_offsetFactor;
extern idCVar r_offsetUnits;

static const unsigned int Q4M_TEX_TRACK_MAX = 4096u;
static const size_t Q4M_STATIC_GEO_MAX_ENTRIES = 2048u;
static const size_t Q4M_STATIC_GEO_MAX_BYTES = 64u * 1024u * 1024u;

struct q4mStaticGeoEntry_t {
	uint32_t    serial;
	const void *listPtr;
	int         listBytes;
	uint32_t    handle;
	size_t      bytes;
	int         firstSeenFrame;
	int         lastUsedFrame;
};

static std::unordered_map<uint64_t, q4mStaticGeoEntry_t> s_staticGeo;
static size_t s_staticGeoResidentCount = 0u;
static size_t s_staticGeoResidentBytes = 0u;
static bool s_staticGeoActive = false;

static void Q4M_StaticGeo_Shutdown( void ) {
	for ( auto &kv : s_staticGeo ) {
		if ( kv.second.handle != 0u ) {
			Q4M_Backend_FreeStaticBuffer( kv.second.handle );
			kv.second.handle = 0u;
		}
	}
	s_staticGeo.clear();
	s_staticGeoResidentCount = 0u;
	s_staticGeoResidentBytes = 0u;
	s_staticGeoActive = false;
}

static void Q4M_StaticGeo_EvictStale( int curFrame ) {
	if ( s_staticGeo.size() <= 1536u
			&& s_staticGeoResidentBytes < ( Q4M_STATIC_GEO_MAX_BYTES * 3u ) / 4u ) {
		return;
	}
	for ( auto it = s_staticGeo.begin(); it != s_staticGeo.end(); ) {
		if ( curFrame - it->second.lastUsedFrame > 120 ) {
			if ( it->second.handle != 0u ) {
				Q4M_Backend_FreeStaticBuffer( it->second.handle );
				if ( s_staticGeoResidentCount > 0u ) s_staticGeoResidentCount--;
				if ( s_staticGeoResidentBytes >= it->second.bytes ) s_staticGeoResidentBytes -= it->second.bytes;
			}
			it = s_staticGeo.erase( it );
		} else {
			++it;
		}
	}
}

bool Q4M_StaticGeo_WantInteractionIndexes( void ) {
	return s_staticGeoActive;
}

struct q4mTargetDesc_t {
	uint32_t colorHandle;
	uint32_t colorHandles[ Q4M_MAX_COLOR_ATTACHMENTS ];
	uint32_t depthHandle;
	uint32_t width;
	uint32_t height;
	uint8_t  colorCount;
	uint8_t  cubeFace;
	uint8_t  colorFormat;
	uint8_t  hasDepth;
	uint8_t  samples;
	uint8_t  premultiplied;
};

static q4m_cmd_list_t s_cmdList;
static bool s_nativeOverlay;
static q4mTargetDesc_t s_activeTarget;
static const idRenderTexture *s_activeRenderTexture = NULL;
static uint8_t s_segTexUsed[ Q4M_TEX_TRACK_MAX ];
static idCinematic *s_lastCinematic = NULL;
static uint64_t s_lastCinematicSerial = 0;
static uint64_t s_lastCinematicStorageGen = 0;
static bool s_in3DView = false;
static uint16_t s_curViewId = 0u;
static uint16_t s_nextViewId = 1u;
static uint32_t s_curViewFirstSeg = 0u;
static uint8_t s_curViewDepthPersistent = 0u;
static uint8_t s_curViewFlags = 0u;
static uint32_t s_viewportCmd, s_scissorCmd, s_depthBiasCmd;
static bool s_depthDirtySinceCapture = true;
static bool s_colorDirtySinceCapture = true;
static bool s_capturedRenderPartial = false;

void Q4M_FixupClipSpaceZ( float dst[16], const float src[16] ) {
	std::memcpy( dst, src, sizeof( float ) * 16 );
	for ( int col = 0; col < 4; ++col ) {
		const int z = col * 4 + 2;
		const int w = col * 4 + 3;
		dst[z] = 0.5f * ( src[z] + src[w] );
	}
}

void Q4M_BuildSurfMVP( const viewDef_t *viewDef, const drawSurf_t *drawSurf, float outMvp[16] ) {
	float proj[16];
	R_GetDepthHackProjectionMatrix( viewDef, drawSurf->space->weaponDepthHack, drawSurf->space->modelDepthHack, proj );
	float mvpGL[16];
	myGlMultMatrix( drawSurf->space->modelViewMatrix, proj, mvpGL );
	Q4M_FixupClipSpaceZ( outMvp, mvpGL );
}

q4m_cull_t Q4M_ResolveCull( int cullType, bool isMirror ) {
	if ( cullType == CT_TWO_SIDED ) {
		return Q4M_CULL_NONE;
	}
	if ( cullType == CT_BACK_SIDED ) {
		return isMirror ? Q4M_CULL_FRONT : Q4M_CULL_BACK;
	}
	return isMirror ? Q4M_CULL_BACK : Q4M_CULL_FRONT;
}

bool Q4M_SurfaceMirrored( const drawSurf_t *drawSurf ) {
	if ( drawSurf == NULL || drawSurf->space == NULL ) {
		return false;
	}
	return R_SpaceWindsReflected( drawSurf->space );
}

static q4mTargetDesc_t Q4M_DefaultTargetDesc( void ) {
	q4mTargetDesc_t t;
	std::memset( &t, 0, sizeof( t ) );
	t.colorHandle = 0;
	t.colorCount = 0u;
	t.cubeFace = 0u;
	t.depthHandle = 0;
	t.width = glConfig.vidWidth > 0 ? static_cast<uint32_t>( glConfig.vidWidth ) : 1280u;
	t.height = glConfig.vidHeight > 0 ? static_cast<uint32_t>( glConfig.vidHeight ) : 720u;
	t.colorFormat = static_cast<uint8_t>( Q4M_COLOR_FMT_BGRA8 );
	t.hasDepth = 1u;
	const int samples = s_nativeOverlay ? 1 : Q4M_Backend_GetSamples();
	t.samples = samples > 1 ? static_cast<uint8_t>( samples ) : 1u;
	t.premultiplied = R_PremultipliedDefaultTargetBound() ? 1u : 0u;
	return t;
}

static q4mTargetDesc_t Q4M_RenderTextureTargetDesc( const idRenderTexture *rt, int cubeFace ) {
	if ( rt == NULL ) {
		return Q4M_DefaultTargetDesc();
	}
	q4mTargetDesc_t t;
	std::memset( &t, 0, sizeof( t ) );
	const int numColors = rt->GetNumColorImages();
	const int clampedColors = numColors > static_cast<int>( Q4M_MAX_COLOR_ATTACHMENTS )
		? static_cast<int>( Q4M_MAX_COLOR_ATTACHMENTS ) : numColors;
	idImage *primaryColor = NULL;
	for ( int i = 0; i < clampedColors; ++i ) {
		idImage *cImg = rt->GetColorImage( i );
		if ( cImg != NULL && !cImg->IsLoaded() ) {
			cImg->AllocImage( cImg->GetOpts(), cImg->GetFilter(), cImg->GetRepeat() );
		}
		if ( cImg != NULL && cImg->IsLoaded() ) {
			t.colorHandles[ t.colorCount++ ] = cImg->GetDeviceHandle();
			if ( primaryColor == NULL ) {
				primaryColor = cImg;
			}
		}
	}
	idImage *depthImg = rt->GetDepthImage();
	if ( depthImg != NULL && !depthImg->IsLoaded() ) {
		depthImg->AllocImage( depthImg->GetOpts(), depthImg->GetFilter(), depthImg->GetRepeat() );
	}
	t.colorHandle = t.colorCount > 0u ? t.colorHandles[ 0 ] : 0u;
	t.depthHandle = ( depthImg != NULL && depthImg->IsLoaded() ) ? depthImg->GetDeviceHandle() : 0u;
	t.cubeFace = ( cubeFace >= 0 && cubeFace < 6 ) ? static_cast<uint8_t>( cubeFace ) : 0u;
	const int w = rt->GetWidth();
	const int h = rt->GetHeight();
	t.width = w > 0 ? static_cast<uint32_t>( w ) : 1u;
	t.height = h > 0 ? static_cast<uint32_t>( h ) : 1u;
	t.hasDepth = ( t.depthHandle != 0u ) ? 1u : 0u;
	t.samples = 1u;
	if ( primaryColor != NULL ) {
		const q4m_pixfmt_t pf = Q4M_Image_GetPixelFormat( t.colorHandle );
		if ( pf == Q4M_PIXFMT_RGBA16F ) {
			t.colorFormat = static_cast<uint8_t>( Q4M_COLOR_FMT_RGBA16F );
		} else {
			t.colorFormat = static_cast<uint8_t>( Q4M_COLOR_FMT_RGBA8 );
		}
		if ( primaryColor->GetOpts().numMSAASamples > 1 ) {
			t.samples = static_cast<uint8_t>( primaryColor->GetOpts().numMSAASamples );
		}
	} else {
		t.colorFormat = static_cast<uint8_t>( Q4M_COLOR_FMT_RGBA8 );
	}
	t.premultiplied = 0u;
	return t;
}

static bool Q4M_TargetEqual( const q4mTargetDesc_t &a, const q4mTargetDesc_t &b ) {
	if ( a.colorHandle != b.colorHandle
			|| a.colorCount != b.colorCount
			|| a.cubeFace != b.cubeFace
			|| a.depthHandle != b.depthHandle
			|| a.width != b.width
			|| a.height != b.height
			|| a.colorFormat != b.colorFormat
			|| a.hasDepth != b.hasDepth
			|| a.samples != b.samples ) {
		return false;
	}
	for ( uint8_t i = 0u; i < a.colorCount; ++i ) {
		if ( a.colorHandles[ i ] != b.colorHandles[ i ] ) {
			return false;
		}
	}
	return true;
}

static void Q4M_MarkViewDepthPersistent( uint16_t viewId, uint8_t reasonFlag ) {
	if ( viewId == 0u ) {
		if ( s_cmdList.seg_count > 0u ) {
			q4m_segment_t *seg = &s_cmdList.segments[ s_cmdList.seg_count - 1u ];
			seg->depth_persistent = 1u;
			seg->view_flags |= reasonFlag;
		}
		return;
	}
	for ( uint32_t i = 0u; i < s_cmdList.seg_count; ++i ) {
		if ( s_cmdList.segments[ i ].view_id == viewId ) {
			s_cmdList.segments[ i ].depth_persistent = 1u;
			s_cmdList.segments[ i ].view_flags |= reasonFlag;
		}
	}
	if ( s_in3DView && viewId == s_curViewId ) {
		s_curViewDepthPersistent = 1u;
		s_curViewFlags |= reasonFlag;
	}
}

static void Q4M_FinalizeViewCounters( void ) {
	s_cmdList.depth_persistent_views = 0u;
	s_cmdList.depth_memoryless_views = 0u;
	uint16_t seenIds[ 64 ];
	uint8_t seenPersist[ 64 ];
	uint32_t seenCount = 0u;
	for ( uint32_t i = 0u; i < s_cmdList.seg_count; ++i ) {
		const q4m_segment_t &seg = s_cmdList.segments[ i ];
		if ( seg.view_id == 0u ) {
			continue;
		}
		uint32_t idx = seenCount;
		for ( uint32_t j = 0u; j < seenCount; ++j ) {
			if ( seenIds[ j ] == seg.view_id ) {
				idx = j;
				break;
			}
		}
		if ( idx == seenCount ) {
			if ( seenCount < 64u ) {
				seenIds[ seenCount ] = seg.view_id;
				seenPersist[ seenCount ] = seg.depth_persistent;
				seenCount++;
			}
		} else if ( seg.depth_persistent != 0u ) {
			seenPersist[ idx ] = 1u;
		}
	}
	for ( uint32_t j = 0u; j < seenCount; ++j ) {
		if ( seenPersist[ j ] != 0u ) {
			s_cmdList.depth_persistent_views++;
		} else {
			s_cmdList.depth_memoryless_views++;
		}
	}
}

static q4m_segment_t *Q4M_OpenSegment( const q4mTargetDesc_t &target, const char *reason ) {
	if ( s_in3DView && s_cmdList.seg_count > s_curViewFirstSeg ) {
		Q4M_MarkViewDepthPersistent( s_curViewId, static_cast<uint8_t>( Q4M_VIEW_FLAG_ENCODER_SPLIT ) );
	}
	if ( s_cmdList.seg_count == s_cmdList.seg_cap ) {
		const uint32_t nextCap = s_cmdList.seg_cap == 0u ? 16u : s_cmdList.seg_cap * 2u;
		q4m_segment_t *grown = static_cast<q4m_segment_t *>(
			std::realloc( s_cmdList.segments, static_cast<size_t>( nextCap ) * sizeof( q4m_segment_t ) ) );
		if ( grown == NULL ) {
			s_cmdList.validation_errors++;
			return NULL;
		}
		s_cmdList.segments = grown;
		s_cmdList.seg_cap = nextCap;
	}
	q4m_segment_t *seg = &s_cmdList.segments[ s_cmdList.seg_count++ ];
	std::memset( seg, 0, sizeof( *seg ) );
	static const bool profile = getenv( "Q4M_PROFILE" ) != NULL;
	if ( profile ) {
		const idImage *image = s_activeRenderTexture && s_activeRenderTexture->GetNumColorImages() ?
			s_activeRenderTexture->GetColorImage( 0 ) : NULL;
		fprintf( stderr, "q4mp segment frame=%d reason=%s target=%s handle=%u size=%ux%u\n",
			s_cmdList.frame_count, reason, image ? image->GetName() : "main", target.colorHandle, target.width, target.height );
	}
	seg->cmd_first = s_cmdList.cmd_count;
	seg->cmd_count = 0u;
	seg->color_handle = target.colorHandle;
	for ( uint32_t i = 0u; i < Q4M_MAX_COLOR_ATTACHMENTS; ++i ) {
		seg->color_handles[ i ] = target.colorHandles[ i ];
	}
	seg->color_count = target.colorCount;
	seg->cube_face = target.cubeFace;
	seg->depth_handle = target.depthHandle;
	seg->width = target.width;
	seg->height = target.height;
	seg->color_format = target.colorFormat;
	seg->has_depth = target.hasDepth;
	seg->samples = target.samples;
	seg->premultiplied = target.premultiplied;
	seg->clear_depth = 1.0f;
	seg->clear_stencil = 0u;
	if ( s_in3DView ) {
		seg->view_id = s_curViewId;
		seg->depth_persistent = s_curViewDepthPersistent;
		seg->view_flags = s_curViewFlags;
	} else {
		seg->view_id = 0u;
		seg->depth_persistent = ( target.depthHandle != 0u || !Q4M_MemorylessDepthEnabled() ) ? 1u : 0u;
		seg->view_flags = 0u;
	}
	s_viewportCmd = s_scissorCmd = s_depthBiasCmd = Q4M_OFFSET_NONE;
	std::memset( s_segTexUsed, 0, sizeof( s_segTexUsed ) );
	if ( s_cmdList.seg_count > 1u ) {
		s_cmdList.segment_splits++;
	}
	return seg;
}

static q4m_segment_t *Q4M_CurrentSegment( void ) {
	if ( s_cmdList.seg_count == 0u ) {
		return Q4M_OpenSegment( s_activeTarget, "begin" );
	}
	return &s_cmdList.segments[ s_cmdList.seg_count - 1u ];
}

static q4m_cmd_t *Q4M_AppendCmd( void ) {
	q4m_segment_t *seg = Q4M_CurrentSegment();
	if ( seg == NULL ) {
		return NULL;
	}
	if ( s_cmdList.cmd_count == s_cmdList.cmd_cap ) {
		const uint32_t nextCap = s_cmdList.cmd_cap == 0u ? 256u : s_cmdList.cmd_cap * 2u;
		q4m_cmd_t *grown = static_cast<q4m_cmd_t *>(
			std::realloc( s_cmdList.cmds, static_cast<size_t>( nextCap ) * sizeof( q4m_cmd_t ) ) );
		if ( grown == NULL ) {
			s_cmdList.validation_errors++;
			return NULL;
		}
		s_cmdList.cmds = grown;
		s_cmdList.cmd_cap = nextCap;
	}
	q4m_cmd_t *cmd = &s_cmdList.cmds[ s_cmdList.cmd_count++ ];
	std::memset( cmd, 0, sizeof( *cmd ) );
	seg->cmd_count++;
	return cmd;
}

static q4m_cmd_t *Q4M_AppendUploadCmd( void ) {
	if ( s_cmdList.upload_count == s_cmdList.upload_cap ) {
		const uint32_t nextCap = s_cmdList.upload_cap == 0u ? 32u : s_cmdList.upload_cap * 2u;
		q4m_cmd_t *grown = static_cast<q4m_cmd_t *>(
			std::realloc( s_cmdList.uploads, static_cast<size_t>( nextCap ) * sizeof( q4m_cmd_t ) ) );
		if ( grown == NULL ) {
			s_cmdList.validation_errors++;
			return NULL;
		}
		s_cmdList.uploads = grown;
		s_cmdList.upload_cap = nextCap;
	}
	q4m_cmd_t *cmd = &s_cmdList.uploads[ s_cmdList.upload_count++ ];
	std::memset( cmd, 0, sizeof( *cmd ) );
	cmd->op = static_cast<uint8_t>( Q4M_CMD_UPLOAD_TEX );
	return cmd;
}

static void Q4M_ResetListStorage( void ) {
	s_cmdList.cmd_count = 0u;
	s_cmdList.upload_count = 0u;
	s_cmdList.seg_count = 0u;
	s_cmdList.views_2d = 0u;
	s_cmdList.views_3d = 0u;
	s_cmdList.surfs_seen = 0u;
	s_cmdList.draws_2d = 0u;
	s_cmdList.draws_depth = 0u;
	s_cmdList.draws_shadow = 0u;
	s_cmdList.draws_interaction = 0u;
	s_cmdList.draws_ambient = 0u;
	s_cmdList.draws_fog = 0u;
	s_cmdList.draws_blendlight = 0u;
	s_cmdList.draws_soft_particle = 0u;
	s_cmdList.draws_material = 0u;
	s_cmdList.draws_post_scale = 0u;
	s_cmdList.draws_player_vis = 0u;
	s_cmdList.unknown_blends = 0u;
	s_cmdList.draws_debug = 0u;
	s_cmdList.copies_color = 0u;
	s_cmdList.copies_depth = 0u;
	s_cmdList.subviews = 0u;
	s_cmdList.depth_persistent_views = 0u;
	s_cmdList.depth_memoryless_views = 0u;
	s_cmdList.static_geo_hits = 0u;
	s_cmdList.static_geo_misses = 0u;
	s_cmdList.hoisted_uploads = 0u;
	s_cmdList.segment_splits = 0u;
	s_cmdList.validation_errors = 0u;
	s_cmdList.frame_open = false;
	s_cmdList.buffer_set = false;
	s_cmdList.swap_seen = false;
	s_cmdList.color_map_apply = false;
	s_cmdList.color_map_brightness = 1.0f;
	s_cmdList.color_map_gamma = 1.0f;
	s_cmdList.color_map_overbright = 1.0f;
	s_in3DView = false;
	s_curViewId = 0u;
	s_nextViewId = 1u;
	s_curViewFirstSeg = 0u;
	s_curViewDepthPersistent = 0u;
	s_curViewFlags = 0u;
	s_depthDirtySinceCapture = true;
	s_colorDirtySinceCapture = true;
	s_capturedRenderPartial = false;
	std::memset( s_segTexUsed, 0, sizeof( s_segTexUsed ) );
}

void Q4M_CmdList_Init( void ) {
	Q4M_StaticGeo_Shutdown();
	Q4M_Programs_Init();
	s_staticGeoActive = true;
	std::memset( &s_cmdList, 0, sizeof( s_cmdList ) );
	s_activeTarget = Q4M_DefaultTargetDesc();
	s_activeRenderTexture = NULL;
	s_lastCinematic = NULL;
	s_lastCinematicSerial = 0;
	s_lastCinematicStorageGen = 0;
	s_in3DView = false;
	s_curViewId = 0u;
	s_nextViewId = 1u;
	s_curViewFirstSeg = 0u;
	s_curViewDepthPersistent = 0u;
	s_curViewFlags = 0u;
}

void Q4M_CmdList_Shutdown( void ) {
	Q4M_Programs_Shutdown();
	Q4M_StaticGeo_Shutdown();
	std::free( s_cmdList.cmds );
	std::free( s_cmdList.uploads );
	std::free( s_cmdList.segments );
	std::memset( &s_cmdList, 0, sizeof( s_cmdList ) );
	s_activeRenderTexture = NULL;
	s_lastCinematic = NULL;
	s_lastCinematicSerial = 0;
	s_lastCinematicStorageGen = 0;
	s_in3DView = false;
	s_curViewId = 0u;
	s_nextViewId = 1u;
	s_curViewFirstSeg = 0u;
	s_curViewDepthPersistent = 0u;
	s_curViewFlags = 0u;
}

bool Q4M_CmdList_IsFrameOpen( void ) {
	return s_cmdList.frame_open;
}

const q4m_cmd_list_t *Q4M_CmdList_Current( void ) {
	return &s_cmdList;
}

void Q4M_CmdList_BeginFrame( int frameCount ) {
	if ( s_cmdList.frame_open ) {
		s_cmdList.buffer_set = true;
		return;
	}
	Q4M_ResetListStorage();
	s_nativeOverlay = false;
	s_cmdList.frame_count = frameCount;
	Q4M_StaticGeo_EvictStale( frameCount );
	s_cmdList.frame_open = Q4M_Backend_BeginFrame( frameCount );
	s_cmdList.buffer_set = true;
	s_activeRenderTexture = NULL;
	backEnd.renderTexture = NULL;
	s_activeTarget = Q4M_DefaultTargetDesc();
	q4m_segment_t *seg = Q4M_OpenSegment( s_activeTarget, "begin" );
	if ( seg != NULL ) {
		seg->clear_mask = static_cast<uint8_t>( Q4M_CLEAR_COLOR | Q4M_CLEAR_DEPTH | Q4M_CLEAR_STENCIL );
		seg->clear_rgba[0] = 0.0f;
		seg->clear_rgba[1] = 0.0f;
		seg->clear_rgba[2] = 0.0f;
		seg->clear_rgba[3] = 1.0f;
		seg->clear_depth = 1.0f;
		seg->clear_stencil = 0u;
	}
}

static bool Q4M_EnsureFrameOpen( void ) {
	if ( !s_cmdList.frame_open ) {
		Q4M_CmdList_BeginFrame( backEnd.frameCount );
	}
	return s_cmdList.frame_open;
}

const idRenderTexture *Q4M_CmdList_ActiveRenderTexture( void ) {
	return s_activeRenderTexture;
}

void Q4M_CmdList_SetRenderTarget( const idRenderTexture *rt, int cubeFace ) {
	if ( rt == NULL && !s_cmdList.frame_open ) {
		s_activeRenderTexture = NULL;
		backEnd.renderTexture = NULL;
		return;
	}
	if ( !Q4M_EnsureFrameOpen() ) {
		return;
	}
	s_activeRenderTexture = rt;
	backEnd.renderTexture = const_cast<idRenderTexture *>( rt );
	const q4mTargetDesc_t next = Q4M_RenderTextureTargetDesc( rt, cubeFace );
	if ( Q4M_TargetEqual( next, s_activeTarget ) && s_cmdList.seg_count > 0u ) {
		s_activeTarget.premultiplied = next.premultiplied;
		return;
	}
	s_activeTarget = next;
	s_depthDirtySinceCapture = true;
	s_colorDirtySinceCapture = true;
	s_capturedRenderPartial = false;
	backEnd.currentRenderCopied = false;
	backEnd.currentDepthCopied = false;
	Q4M_OpenSegment( s_activeTarget, "target" );
}

void Q4M_CmdList_ClearRenderTarget( bool clearColor, bool clearDepth, float depthValue, const float colorValue[4] ) {
	if ( !clearColor && !clearDepth ) {
		return;
	}
	if ( !Q4M_EnsureFrameOpen() ) {
		return;
	}
	q4m_segment_t *seg = Q4M_CurrentSegment();
	if ( seg == NULL ) {
		return;
	}
	if ( seg->has_draws ) {
		seg = Q4M_OpenSegment( s_activeTarget, "clear" );
		if ( seg == NULL ) {
			return;
		}
	}
	if ( clearColor ) {
		seg->clear_mask |= static_cast<uint8_t>( Q4M_CLEAR_COLOR );
		seg->clear_rgba[0] = colorValue[0];
		seg->clear_rgba[1] = colorValue[1];
		seg->clear_rgba[2] = colorValue[2];
		seg->clear_rgba[3] = colorValue[3];
		if ( seg->color_handle != 0u ) {
			Q4M_Image_SetSampleFlipY( seg->color_handle, true );
		}
		s_colorDirtySinceCapture = true;
	}
	if ( clearDepth && seg->has_depth ) {
		seg->clear_mask |= static_cast<uint8_t>( Q4M_CLEAR_DEPTH | Q4M_CLEAR_STENCIL );
		seg->clear_depth = depthValue;
		seg->clear_stencil = 128u;
		s_depthDirtySinceCapture = true;
	}
}

static bool Q4M_SegmentHasUploads( uint32_t segIdx ) {
	for ( uint32_t i = 0u; i < s_cmdList.upload_count; ++i ) {
		if ( s_cmdList.uploads[ i ].u.upload.seg_index == segIdx ) {
			return true;
		}
	}
	return false;
}

static bool Q4M_SegmentsSameTarget( const q4m_segment_t &a, const q4m_segment_t &b ) {
	return a.color_handle == b.color_handle
		&& a.depth_handle == b.depth_handle
		&& a.cube_face == b.cube_face
		&& a.samples == b.samples
		&& a.width == b.width
		&& a.height == b.height;
}

static void Q4M_CmdList_CopyRenderRect( idImage *image, int dstAllocW, int dstAllocH,
                                        int srcX, int srcY, int dstX, int dstY,
                                        int width, int height, int cubeFace, bool copyDepth ) {
	if ( image == NULL || width <= 0 || height <= 0 || dstAllocW <= 0 || dstAllocH <= 0 ) {
		return;
	}
	if ( !Q4M_EnsureFrameOpen() ) {
		return;
	}
	const int fbW = static_cast<int>( s_activeTarget.width );
	const int fbH = static_cast<int>( s_activeTarget.height );
	if ( fbW <= 0 || fbH <= 0 ) {
		return;
	}
	int x0 = srcX;
	int y0 = srcY;
	int dx0 = dstX;
	int dy0 = dstY;
	int w = width;
	int h = height;
	if ( x0 < 0 ) { w += x0; dx0 -= x0; x0 = 0; }
	if ( y0 < 0 ) { h += y0; dy0 -= y0; y0 = 0; }
	if ( dx0 < 0 ) { w += dx0; x0 -= dx0; dx0 = 0; }
	if ( dy0 < 0 ) { h += dy0; y0 -= dy0; dy0 = 0; }
	if ( x0 + w > fbW ) w = fbW - x0;
	if ( y0 + h > fbH ) h = fbH - y0;
	if ( dx0 + w > dstAllocW ) w = dstAllocW - dx0;
	if ( dy0 + h > dstAllocH ) h = dstAllocH - dy0;
	if ( w <= 0 || h <= 0 ) {
		return;
	}

	const bool isCube = ( image->GetOpts().textureType == TT_CUBIC );
	if ( copyDepth ) {
		if ( s_activeTarget.hasDepth == 0u || isCube || cubeFace != 0 ) {
			s_cmdList.validation_errors++;
			return;
		}
		if ( s_activeTarget.depthHandle != 0u && image->IsLoaded()
				&& image->GetDeviceHandle() == s_activeTarget.depthHandle ) {
			return;
		}
	} else {
		if ( ( isCube && ( cubeFace < 0 || cubeFace >= 6 ) ) || ( !isCube && cubeFace != 0 ) ) {
			s_cmdList.validation_errors++;
			return;
		}
		if ( s_activeTarget.colorHandle != 0u && image->IsLoaded()
				&& image->GetDeviceHandle() == s_activeTarget.colorHandle ) {
			return;
		}
	}

	const q4m_pixfmt_t srcFmt = copyDepth
		? ( ( s_activeTarget.depthHandle == 0u )
			? Q4M_PIXFMT_DEPTH32F_STENCIL8
			: Q4M_Image_GetPixelFormat( s_activeTarget.depthHandle ) )
		: ( ( s_activeTarget.colorHandle == 0u )
			? Q4M_PIXFMT_BGRA8
			: Q4M_Image_GetPixelFormat( s_activeTarget.colorHandle ) );
	if ( !Q4M_Image_EnsureCopyTarget( image, dstAllocW, dstAllocH, srcFmt, isCube, copyDepth ) ) {
		s_cmdList.validation_errors++;
		return;
	}
	const unsigned int dstHandle = image->GetDeviceHandle();
	if ( !Q4M_Image_IsAllocated( dstHandle ) ) {
		s_cmdList.validation_errors++;
		return;
	}
	q4m_segment_t *seg = Q4M_CurrentSegment();
	if ( seg == NULL ) {
		return;
	}

	q4m_seg_copy_t cp;
	std::memset( &cp, 0, sizeof( cp ) );
	cp.is_depth   = copyDepth ? 1u : 0u;
	cp.dst_handle = dstHandle;
	cp.src_x      = x0;
	cp.src_y      = y0;
	cp.dst_x      = dx0;
	cp.dst_y      = dy0;
	cp.width      = w;
	cp.height     = h;
	cp.cube_face  = isCube ? cubeFace : -1;

	const uint8_t reason = copyDepth
		? static_cast<uint8_t>( Q4M_VIEW_FLAG_COPY_RENDER | Q4M_VIEW_FLAG_CURRENT_DEPTH )
		: static_cast<uint8_t>( Q4M_VIEW_FLAG_COPY_RENDER );

	bool coalesced = false;
	const uint32_t curIdx = s_cmdList.seg_count - 1u;
	if ( curIdx > 0u && seg->has_draws == 0u && seg->clear_mask == 0u && seg->copy_count == 0u
			&& !Q4M_SegmentHasUploads( curIdx ) ) {
		q4m_segment_t *prev = &s_cmdList.segments[ curIdx - 1u ];
		if ( Q4M_SegmentsSameTarget( *prev, *seg ) && prev->copy_count < Q4M_MAX_SEG_COPIES ) {
			bool sameKind = false;
			for ( uint8_t i = 0u; i < prev->copy_count; ++i ) {
				if ( prev->copies[ i ].is_depth == cp.is_depth ) {
					sameKind = true;
					break;
				}
			}
			if ( !sameKind ) {
				prev->copies[ prev->copy_count++ ] = cp;
				Q4M_MarkViewDepthPersistent( prev->view_id, reason );
				coalesced = true;
			}
		}
	}

	if ( !coalesced ) {
		if ( seg->copy_count >= Q4M_MAX_SEG_COPIES ) {
			seg = Q4M_OpenSegment( s_activeTarget, "copyFull" );
			if ( seg == NULL ) {
				return;
			}
		}
		seg->copies[ seg->copy_count++ ] = cp;
		Q4M_MarkViewDepthPersistent( seg->view_id, reason );
	}

	if ( copyDepth ) {
		s_cmdList.copies_depth++;
	} else {
		s_cmdList.copies_color++;
	}
	Q4M_Image_SetSampleFlipY( dstHandle, !copyDepth );
	if ( !coalesced ) {
		Q4M_OpenSegment( s_activeTarget, "copy" );
	}
}

void Q4M_CmdList_CopyRender( idImage *image, int x, int y, int width, int height, int cubeFace, bool copyDepth ) {
	if ( image == NULL || width <= 0 || height <= 0 ) {
		return;
	}
	const int fbW = static_cast<int>( s_activeTarget.width );
	const int fbH = static_cast<int>( s_activeTarget.height );
	int x0 = x < 0 ? 0 : x;
	int y0 = y < 0 ? 0 : y;
	int x1 = ( x + width > fbW ) ? fbW : ( x + width );
	int y1 = ( y + height > fbH ) ? fbH : ( y + height );
	const int clampedW = x1 - x0;
	const int clampedH = y1 - y0;
	if ( clampedW <= 0 || clampedH <= 0 ) {
		return;
	}
	Q4M_CmdList_CopyRenderRect( image, clampedW, clampedH, x0, y0, 0, 0, clampedW, clampedH, cubeFace, copyDepth );
}

bool Q4M_CmdList_TryHoistDynamicUpload( unsigned int handle, const q4m_image_upload_t *upload ) {
	if ( !s_cmdList.frame_open || upload == NULL || !Q4M_Image_IsAllocated( handle ) ) {
		return false;
	}
	uint32_t stagingOff = 0u;
	if ( !Q4M_Backend_ImageStageUpload( handle, upload, &stagingOff ) ) {
		return false;
	}
	q4m_segment_t *seg = Q4M_CurrentSegment();
	if ( seg == NULL ) {
		return false;
	}
	if ( handle < Q4M_TEX_TRACK_MAX && s_segTexUsed[ handle ] != 0u ) {
		const uint32_t state[] = { s_viewportCmd, s_scissorCmd, s_depthBiasCmd };
		if ( !Q4M_OpenSegment( s_activeTarget, "upload" ) ) {
			return false;
		}
		uint32_t *indices[] = { &s_viewportCmd, &s_scissorCmd, &s_depthBiasCmd };
		for ( int i = 0; i < 3; ++i ) {
			if ( state[i] != Q4M_OFFSET_NONE ) {
				q4m_cmd_t *copy = Q4M_AppendCmd();
				if ( !copy ) {
					return false;
				}
				*copy = s_cmdList.cmds[ state[i] ];
				*indices[i] = s_cmdList.cmd_count - 1u;
			}
		}
	}
	q4m_cmd_t *cmd = Q4M_AppendUploadCmd();
	if ( cmd == NULL ) {
		return false;
	}
	cmd->u.upload.seg_index       = s_cmdList.seg_count - 1u;
	cmd->u.upload.image_handle    = handle;
	cmd->u.upload.staging_offset  = stagingOff;
	cmd->u.upload.bytes_per_row   = upload->bytes_per_row;
	cmd->u.upload.bytes_per_image = upload->bytes_per_image;
	cmd->u.upload.x               = upload->x;
	cmd->u.upload.y               = upload->y;
	cmd->u.upload.z               = upload->z;
	cmd->u.upload.copy_width      = upload->copy_width;
	cmd->u.upload.copy_height     = upload->copy_height;
	cmd->u.upload.mip_level       = upload->mip_level;
	cmd->u.upload.total_bytes     = upload->total_bytes;
	s_cmdList.hoisted_uploads++;
	return true;
}

static uint32_t Q4M_VertexColorMode( stageVertexColor_t vc ) {
	if ( vc == SVC_MODULATE ) {
		return Q4M_VC_MODULATE;
	}
	if ( vc == SVC_INVERSE_MODULATE ) {
		return Q4M_VC_INVERSE;
	}
	return Q4M_VC_NONE;
}

static uint32_t Q4M_AlphaTestMode( const shaderStage_t *stage ) {
	if ( stage == NULL || !stage->hasAlphaTest ) {
		return Q4M_AT_OFF;
	}
	if ( stage->alphaTestMode == GL_LESS ) {
		return Q4M_AT_LESS;
	}
	if ( stage->alphaTestMode == GL_EQUAL ) {
		return Q4M_AT_EQUAL;
	}
	return Q4M_AT_GREATER;
}

static void Q4M_RecordPsoKey( q4m_pso_key_t key ) {
	if ( !q4m_keylog_record( key ) ) {
		s_cmdList.validation_errors++;
		if ( Q4M_DebugEnabled() ) {
			char buf[256];
			q4m_pso_key_format( key, buf, sizeof( buf ) );
			Q4M_LogWarning( "q4m: PSO key absent from manifest: %s", buf );
		}
	}
}

void Q4M_EmitViewport( int vpX, int vpYGL, int vpW, int vpH, int fbH, float minZ, float maxZ ) {
	if ( vpW <= 0 || vpH <= 0 ) {
		return;
	}
	q4m_cmd_t *cmd = Q4M_AppendCmd();
	if ( cmd == NULL ) {
		return;
	}
	s_viewportCmd = s_cmdList.cmd_count - 1u;
	cmd->op = static_cast<uint8_t>( Q4M_CMD_VIEWPORT );
	cmd->u.viewport.x     = static_cast<float>( vpX );
	cmd->u.viewport.y     = static_cast<float>( fbH - vpYGL - vpH );
	cmd->u.viewport.w     = static_cast<float>( vpW );
	cmd->u.viewport.h     = static_cast<float>( vpH );
	cmd->u.viewport.min_z = minZ;
	cmd->u.viewport.max_z = maxZ;
}

void Q4M_EmitScissor( int xGL, int yGL, int w, int h, int fbW, int fbH ) {
	int x0 = xGL;
	int y0 = fbH - yGL - h;
	int x1 = x0 + w;
	int y1 = y0 + h;
	if ( x0 < 0 ) x0 = 0;
	if ( y0 < 0 ) y0 = 0;
	if ( x1 > fbW ) x1 = fbW;
	if ( y1 > fbH ) y1 = fbH;
	if ( x1 < x0 ) x1 = x0;
	if ( y1 < y0 ) y1 = y0;
	q4m_cmd_t *cmd = Q4M_AppendCmd();
	if ( cmd == NULL ) {
		return;
	}
	s_scissorCmd = s_cmdList.cmd_count - 1u;
	cmd->op = static_cast<uint8_t>( Q4M_CMD_SCISSOR );
	cmd->u.scissor.x = x0;
	cmd->u.scissor.y = y0;
	cmd->u.scissor.w = x1 - x0;
	cmd->u.scissor.h = y1 - y0;
}

void Q4M_EmitSurfScissor( const viewDef_t *viewDef, const drawSurf_t *drawSurf, int fbW, int fbH ) {
	const idScreenRect &sr = ( r_useScissor.GetBool() && !drawSurf->scissorRect.IsEmpty() )
		? drawSurf->scissorRect : viewDef->scissor;
	Q4M_EmitRectScissor( viewDef, sr, fbW, fbH );
}

void Q4M_EmitRectScissor( const viewDef_t *viewDef, const idScreenRect &sr, int fbW, int fbH ) {
	int xGL = viewDef->viewport.x1;
	int yGL = viewDef->viewport.y1;
	int w = viewDef->viewport.x2 - viewDef->viewport.x1 + 1;
	int h = viewDef->viewport.y2 - viewDef->viewport.y1 + 1;
	if ( !sr.IsEmpty() ) {
		xGL = viewDef->viewport.x1 + sr.x1;
		yGL = viewDef->viewport.y1 + sr.y1;
		w = sr.x2 - sr.x1 + 1;
		h = sr.y2 - sr.y1 + 1;
	}
	Q4M_EmitScissor( xGL, yGL, w, h, fbW, fbH );
}

void Q4M_EmitDepthBias( float depthBias, float slopeScale ) {
	q4m_cmd_t *cmd = Q4M_AppendCmd();
	if ( cmd == NULL ) {
		return;
	}
	s_depthBiasCmd = s_cmdList.cmd_count - 1u;
	cmd->op = static_cast<uint8_t>( Q4M_CMD_DEPTH_BIAS );
	cmd->u.depth_bias.depth_bias  = depthBias;
	cmd->u.depth_bias.slope_scale = slopeScale;
	cmd->u.depth_bias.clamp       = 0.0f;
}

void Q4M_GetActiveTargetInfo( uint32_t &outW, uint32_t &outH, uint8_t &outColorFmt,
                              uint8_t &outHasDepth, uint8_t &outSamples ) {
	outW = s_activeTarget.width;
	outH = s_activeTarget.height;
	outColorFmt = s_activeTarget.colorFormat;
	outHasDepth = s_activeTarget.hasDepth;
	q4m_segment_t *seg = Q4M_CurrentSegment();
	outSamples = ( seg != NULL && seg->samples > 1u ) ? seg->samples : 1u;
}

bool Q4M_EmitDrawCmd( const q4m_cmd_t &inCmd, q4m_pso_key_t psoKey ) {
	q4m_segment_t *seg = Q4M_CurrentSegment();
	if ( seg == NULL ) {
		return false;
	}
	Q4M_RecordPsoKey( psoKey );
	q4m_cmd_t *cmd = Q4M_AppendCmd();
	if ( cmd == NULL ) {
		return false;
	}
	*cmd = inCmd;
	cmd->pso_key = q4m_pso_key_pack( psoKey );
	seg->has_draws = 1u;
	if ( psoKey.colorMask != 0u ) {
		s_colorDirtySinceCapture = true;
	}
	if ( q4m_dss_key_unpack( cmd->dss_key ).depthWrite != 0u ) {
		s_depthDirtySinceCapture = true;
	}
	if ( seg->color_handle != 0u ) {
		Q4M_Image_SetSampleFlipY( seg->color_handle, true );
	}
	for ( int t = 0; t < 6; ++t ) {
		const uint16_t th = cmd->u.draw.tex[ t ];
		if ( th != 0u && th < Q4M_TEX_TRACK_MAX ) {
			s_segTexUsed[ th ] = 1u;
		}
	}
	switch ( static_cast<q4m_pass_kind_t>( cmd->u.draw.pass_tag ) ) {
		case Q4M_PASS_2D:            s_cmdList.draws_2d++; break;
		case Q4M_PASS_DEPTH:         s_cmdList.draws_depth++; break;
		case Q4M_PASS_SHADOW_VOL:    s_cmdList.draws_shadow++; break;
		case Q4M_PASS_INTERACTION:   s_cmdList.draws_interaction++; break;
		case Q4M_PASS_AMBIENT:       s_cmdList.draws_ambient++; break;
		case Q4M_PASS_FOG:           s_cmdList.draws_fog++; break;
		case Q4M_PASS_BLENDLIGHT:    s_cmdList.draws_blendlight++; break;
		case Q4M_PASS_SOFT_PARTICLE: s_cmdList.draws_soft_particle++; break;
		case Q4M_PASS_MATERIAL:      s_cmdList.draws_material++; break;
		case Q4M_PASS_POST_SCALE:    s_cmdList.draws_post_scale++; break;
		case Q4M_PASS_PLAYER_VIS:    s_cmdList.draws_player_vis++; break;
		case Q4M_PASS_DEBUG:         s_cmdList.draws_debug++; break;
		default: break;
	}
	return true;
}

void Q4M_EmitStencilClearQuad( const viewDef_t *viewDef, const idScreenRect &rect, int fbW, int fbH,
                               uint16_t stencilValue, uint16_t lightId ) {
	if ( viewDef == NULL || s_activeTarget.hasDepth == 0u || rect.IsEmpty() ) {
		return;
	}
	const int scX = viewDef->viewport.x1 + rect.x1;
	const int scY = viewDef->viewport.y1 + rect.y1;
	const int scW = rect.x2 - rect.x1 + 1;
	const int scH = rect.y2 - rect.y1 + 1;
	if ( scW <= 0 || scH <= 0 ) {
		return;
	}

	Q4M_EmitScissor( scX, scY, scW, scH, fbW, fbH );

	static const float kFullScreenTri[ 12 ] = {
		-1.0f, -1.0f, 0.0f, 1.0f,
		 3.0f, -1.0f, 0.0f, 1.0f,
		-1.0f,  3.0f, 0.0f, 1.0f
	};
	uint32_t vbOff = 0u;
	void *vDst = Q4M_Backend_AllocDynamic( sizeof( kFullScreenTri ), 16u, &vbOff );
	if ( vDst == NULL ) {
		s_cmdList.validation_errors++;
		return;
	}
	std::memcpy( vDst, kFullScreenTri, sizeof( kFullScreenTri ) );

	Q4MDraw drawData;
	std::memset( &drawData, 0, sizeof( drawData ) );
	drawData.mvp.cols[0].x = 1.0f;
	drawData.mvp.cols[1].y = 1.0f;
	drawData.mvp.cols[2].z = 1.0f;
	drawData.mvp.cols[3].w = 1.0f;

	uint32_t uboOff = 0u;
	void *uboDst = Q4M_Backend_AllocDynamic( sizeof( Q4MDraw ), 16u, &uboOff );
	if ( uboDst == NULL ) {
		s_cmdList.validation_errors++;
		return;
	}
	std::memcpy( uboDst, &drawData, sizeof( Q4MDraw ) );

	q4m_segment_t *seg = Q4M_CurrentSegment();
	const uint32_t effSamples = ( seg != NULL && seg->samples > 1u ) ? seg->samples : 1u;

	q4m_pso_key_t key;
	std::memset( &key, 0, sizeof( key ) );
	key.vs          = Q4M_VS_SHADOW;
	key.fs          = Q4M_FS_NONE;
	key.layout      = Q4M_LAYOUT_SHADOW;
	key.blend       = Q4M_BLEND_OPAQUE;
	key.colorMask   = 0x0u;
	key.colorFormat = s_activeTarget.colorFormat;
	key.depthFormat = Q4M_DEPTH_FMT_D32S8;
	key.samples     = effSamples;

	q4m_dss_key_t dss;
	std::memset( &dss, 0, sizeof( dss ) );
	dss.depthTest        = 0u;
	dss.depthWrite       = 0u;
	dss.depthFunc        = Q4M_CMP_ALWAYS;
	dss.stencilTest      = 1u;
	dss.stencilFunc      = Q4M_CMP_ALWAYS;
	dss.stencilFail      = Q4M_STENCIL_KEEP;
	dss.stencilDepthFail = Q4M_STENCIL_KEEP;
	dss.stencilPass      = Q4M_STENCIL_REPLACE;

	q4m_cmd_t cmd;
	std::memset( &cmd, 0, sizeof( cmd ) );
	cmd.op                      = static_cast<uint8_t>( Q4M_CMD_DRAW_ARRAYS );
	cmd.prim                    = static_cast<uint8_t>( Q4M_PRIM_TRIANGLES );
	cmd.raster                  = Q4M_RASTER_PACK( Q4M_CULL_NONE, true, false, false );
	cmd.flags                   = 0u;
	cmd.dss_key                 = q4m_dss_key_pack( dss );
	cmd.u.draw.vb_offset        = vbOff;
	cmd.u.draw.aux_offset       = Q4M_OFFSET_NONE;
	cmd.u.draw.ib_offset        = Q4M_OFFSET_NONE;
	cmd.u.draw.count            = 3u;
	cmd.u.draw.ubo_draw_offset  = uboOff;
	cmd.u.draw.ubo_stage_offset = Q4M_OFFSET_NONE;
	cmd.u.draw.stencil_ref      = stencilValue;
	cmd.u.draw.light_id         = lightId;
	cmd.u.draw.pass_tag         = static_cast<uint32_t>( Q4M_PASS_STENCIL_CLEAR );

	Q4M_EmitDrawCmd( cmd, key );
}

void Q4M_CmdList_ClearStencilInSegment( const viewDef_t *viewDef, uint16_t stencilValue ) {
	if ( viewDef == NULL || !Q4M_EnsureFrameOpen() ) {
		return;
	}
	const int fbW = static_cast<int>( s_activeTarget.width );
	const int fbH = static_cast<int>( s_activeTarget.height );
	const int vpX = viewDef->viewport.x1;
	const int vpYGL = viewDef->viewport.y1;
	const int vpW = viewDef->viewport.x2 - viewDef->viewport.x1 + 1;
	const int vpH = viewDef->viewport.y2 - viewDef->viewport.y1 + 1;
	Q4M_EmitViewport( vpX, vpYGL, vpW, vpH, fbH, 0.0f, 1.0f );
	Q4M_EmitStencilClearQuad( viewDef, viewDef->scissor, fbW, fbH, stencilValue, 0u );
}

static uint32_t Q4M_StaticGeo_StreamLookup( const vertCache_t *cache, const void *listPtr,
                                            int listBytes, size_t requiredBytes, bool isIndex ) {
	if ( !s_staticGeoActive || cache == NULL || cache->serial == 0 ) {
		return 0u;
	}
	const vertCache_t *keyCache = ( cache->tag == TAG_USED ) ? cache : cache->snapshotSource;
	if ( keyCache == NULL ) {
		return 0u;
	}
	const bool isIndexList = ( listPtr != NULL );
	const uint64_t mapKey = ( static_cast<uint64_t>( reinterpret_cast<uintptr_t>( keyCache ) ) & ~1ull )
		| ( isIndexList ? 1ull : 0ull );

	auto it = s_staticGeo.find( mapKey );
	if ( it == s_staticGeo.end() ) {
		if ( s_staticGeo.size() >= Q4M_STATIC_GEO_MAX_ENTRIES ) {
			return 0u;
		}
		q4mStaticGeoEntry_t e;
		e.serial         = static_cast<uint32_t>( cache->serial );
		e.listPtr        = listPtr;
		e.listBytes      = listBytes;
		e.handle         = 0u;
		e.bytes          = 0u;
		e.firstSeenFrame = s_cmdList.frame_count;
		e.lastUsedFrame  = s_cmdList.frame_count;
		s_staticGeo.emplace( mapKey, e );
		return 0u;
	}

	q4mStaticGeoEntry_t &entry = it->second;
	if ( entry.serial != static_cast<uint32_t>( cache->serial )
			|| entry.listPtr != listPtr || entry.listBytes != listBytes ) {
		if ( entry.handle != 0u ) {
			Q4M_Backend_FreeStaticBuffer( entry.handle );
			if ( s_staticGeoResidentCount > 0u ) s_staticGeoResidentCount--;
			if ( s_staticGeoResidentBytes >= entry.bytes ) s_staticGeoResidentBytes -= entry.bytes;
			entry.handle = 0u;
			entry.bytes = 0u;
		}
		entry.serial         = static_cast<uint32_t>( cache->serial );
		entry.listPtr        = listPtr;
		entry.listBytes      = listBytes;
		entry.firstSeenFrame = s_cmdList.frame_count;
		entry.lastUsedFrame  = s_cmdList.frame_count;
		return 0u;
	}

	entry.lastUsedFrame = s_cmdList.frame_count;
	if ( entry.handle == 0u ) {
		if ( s_cmdList.frame_count - entry.firstSeenFrame < 1 ) {
			return 0u;
		}
		const size_t totalBytes = isIndexList ? static_cast<size_t>( listBytes ) : static_cast<size_t>( cache->size );
		if ( totalBytes < requiredBytes || totalBytes == 0u
				|| s_staticGeoResidentCount >= Q4M_STATIC_GEO_MAX_ENTRIES
				|| s_staticGeoResidentBytes + totalBytes > Q4M_STATIC_GEO_MAX_BYTES ) {
			return 0u;
		}
		const void *src = isIndexList ? listPtr
			: vertexCache.Position( const_cast<vertCache_t *>( cache ) );
		if ( src == NULL ) {
			return 0u;
		}
		const uint32_t h = Q4M_Backend_AllocStaticBuffer( src, totalBytes, isIndex );
		if ( h == 0u ) {
			return 0u;
		}
		entry.handle = h;
		entry.bytes  = totalBytes;
		s_staticGeoResidentCount++;
		s_staticGeoResidentBytes += totalBytes;
	}
	if ( requiredBytes > entry.bytes ) {
		return 0u;
	}
	return entry.handle;
}

struct DynamicStream {
	const void *source;
	size_t bytes;
	uint32_t offset;
};
static DynamicStream s_streams[2][1024];
static bool s_walkLights;

static bool Q4M_Stream( const void *src, size_t bytes, bool index, uint32_t &offset ) {
	const uintptr_t key = reinterpret_cast<uintptr_t>( src );
	DynamicStream &entry = s_streams[index][( ( key >> 4 ) ^ ( key >> 14 ) ) & 1023u];
	if ( s_walkLights && entry.source == src && entry.bytes == bytes ) {
		offset = entry.offset;
		return true;
	}
	void *dst = Q4M_Backend_AllocDynamic( bytes, index ? 4u : 64u, &offset );
	if ( !dst ) {
		s_cmdList.validation_errors++;
		return false;
	}
	std::memcpy( dst, src, bytes );
	s_cmdList.static_geo_misses++;
	if ( s_walkLights ) entry = { src, bytes, offset };
	return true;
}

bool Q4M_BindTriGeometry( const srfTriangles_t *tri, uint32_t &outVbOff, uint32_t &outIbOff, uint8_t &outFlags ) {
	outFlags = 0u;
	if ( tri == NULL || tri->numVerts <= 0 || tri->numIndexes < 3 ) {
		return false;
	}
	const size_t vBytes = static_cast<size_t>( tri->numVerts ) * sizeof( idDrawVert );
	const size_t iBytes = static_cast<size_t>( tri->numIndexes ) * sizeof( glIndex_t );

	uint32_t staticVb = 0u;
	if ( tri->ambientCache != NULL ) {
		staticVb = Q4M_StaticGeo_StreamLookup( tri->ambientCache, NULL, 0, vBytes, false );
	}
	if ( staticVb != 0u ) {
		outVbOff = staticVb;
		outFlags |= static_cast<uint8_t>( Q4M_DRAW_FLAG_VB_STATIC );
		s_cmdList.static_geo_hits++;
	} else {
		const idDrawVert *verts = tri->ambientCache != NULL
			? static_cast<const idDrawVert *>( vertexCache.Position( tri->ambientCache ) )
			: tri->verts;
		if ( verts == NULL ) {
			return false;
		}
		if ( !Q4M_Stream( verts, vBytes, false, outVbOff ) ) return false;
	}

	uint32_t staticIb = 0u;
	if ( tri->indexCache != NULL && tri->indexCache->user == &tri->indexCache
			&& tri->indexCache->indexBuffer && tri->indexCache->virtMem != NULL
			&& static_cast<size_t>( tri->indexCache->size ) == iBytes ) {
		staticIb = Q4M_StaticGeo_StreamLookup( tri->indexCache, NULL, 0, iBytes, true );
	} else if ( staticVb != 0u && tri->indexes != NULL && tri->ambientCache != NULL
			&& tri->ambientCache->user == &tri->ambientCache ) {
		staticIb = Q4M_StaticGeo_StreamLookup( tri->ambientCache, tri->indexes, static_cast<int>( iBytes ), iBytes, true );
	}

	if ( staticIb != 0u ) {
		outIbOff = staticIb;
		outFlags |= static_cast<uint8_t>( Q4M_DRAW_FLAG_IB_STATIC );
		s_cmdList.static_geo_hits++;
	} else {
		const glIndex_t *indexes = tri->indexes;
		if ( indexes == NULL && tri->indexCache != NULL ) {
			indexes = static_cast<const glIndex_t *>( vertexCache.Position( tri->indexCache ) );
		}
		if ( indexes == NULL ) {
			return false;
		}
		if ( !Q4M_Stream( indexes, iBytes, true, outIbOff ) ) return false;
	}
	return true;
}

bool Q4M_BindShadowGeometry( const srfTriangles_t *tri, uint32_t &outVbOff, uint32_t &outIbOff, uint8_t &outFlags ) {
	outFlags = 0u;
	if ( tri == NULL || tri->numVerts <= 0 || tri->numIndexes < 3 || tri->shadowCache == NULL || tri->indexes == NULL ) {
		return false;
	}
	const size_t vBytes = static_cast<size_t>( tri->numVerts ) * sizeof( shadowCache_t );
	const size_t iBytes = static_cast<size_t>( tri->numIndexes ) * sizeof( glIndex_t );

	const uint32_t staticVb = Q4M_StaticGeo_StreamLookup( tri->shadowCache, NULL, 0, vBytes, false );
	if ( staticVb != 0u ) {
		outVbOff = staticVb;
		outFlags |= static_cast<uint8_t>( Q4M_DRAW_FLAG_VB_STATIC );
		s_cmdList.static_geo_hits++;
	} else {
		const void *verts = vertexCache.Position( tri->shadowCache );
		if ( verts == NULL ) {
			return false;
		}
		void *vDst = Q4M_Backend_AllocDynamic( vBytes, 16u, &outVbOff );
		if ( vDst == NULL ) {
			s_cmdList.validation_errors++;
			return false;
		}
		std::memcpy( vDst, verts, vBytes );
		s_cmdList.static_geo_misses++;
	}

	uint32_t staticIb = 0u;
	if ( tri->shadowVertexes != NULL && tri->shadowCache->user == &tri->shadowCache ) {
		staticIb = Q4M_StaticGeo_StreamLookup( tri->shadowCache, tri->indexes, static_cast<int>( iBytes ), iBytes, true );
	} else if ( tri->indexCache != NULL && tri->indexCache->user == &tri->indexCache
			&& tri->indexCache->indexBuffer && tri->indexCache->virtMem != NULL
			&& static_cast<size_t>( tri->indexCache->size ) == iBytes ) {
		staticIb = Q4M_StaticGeo_StreamLookup( tri->indexCache, NULL, 0, iBytes, true );
	}
	if ( staticIb != 0u ) {
		outIbOff = staticIb;
		outFlags |= static_cast<uint8_t>( Q4M_DRAW_FLAG_IB_STATIC );
		s_cmdList.static_geo_hits++;
	} else {
		void *iDst = Q4M_Backend_AllocDynamic( iBytes, 4u, &outIbOff );
		if ( iDst == NULL ) {
			s_cmdList.validation_errors++;
			return false;
		}
		std::memcpy( iDst, tri->indexes, iBytes );
		s_cmdList.static_geo_misses++;
	}
	return true;
}

static void Q4M_FillTexMatrix( const shaderStage_t *stage, const float *regs, bool flipY, Q4MDraw &draw ) {
	draw.b.x = 1.0f; draw.b.y = 0.0f; draw.b.z = 0.0f; draw.b.w = 0.0f;
	draw.c.x = 0.0f; draw.c.y = 1.0f; draw.c.z = 0.0f; draw.c.w = 0.0f;
	draw.d.w = 0.0f;
	if ( stage != NULL && stage->texture.hasMatrix && regs != NULL ) {
		float mat[16];
		RB_GetShaderTextureMatrix( regs, &stage->texture, mat );
		draw.b.x = mat[0];
		draw.b.y = mat[4];
		draw.b.w = mat[12];
		draw.c.x = mat[1];
		draw.c.y = mat[5];
		draw.c.w = mat[13];
		draw.d.w = 1.0f;
	}
	if ( flipY ) {
		draw.c.x = -draw.c.x;
		draw.c.y = -draw.c.y;
		draw.c.z = -draw.c.z;
		draw.c.w = 1.0f - draw.c.w;
		draw.d.w = 1.0f;
	}
}

static bool Q4M_UploadSurfaceGeometry( const srfTriangles_t *tri, uint32_t &outVbOff, uint32_t &outIbOff ) {
	if ( tri == NULL || tri->numVerts <= 0 || tri->numIndexes < 3 ) {
		return false;
	}
	const idDrawVert *verts = NULL;
	if ( tri->ambientCache != NULL ) {
		verts = static_cast<const idDrawVert *>( vertexCache.Position( tri->ambientCache ) );
	} else {
		verts = tri->verts;
	}
	if ( verts == NULL ) {
		return false;
	}
	const glIndex_t *indexes = tri->indexes;
	if ( indexes == NULL && tri->indexCache != NULL ) {
		indexes = static_cast<const glIndex_t *>( vertexCache.Position( tri->indexCache ) );
	}
	if ( indexes == NULL ) {
		return false;
	}

	const size_t vBytes = static_cast<size_t>( tri->numVerts ) * sizeof( idDrawVert );
	const size_t iBytes = static_cast<size_t>( tri->numIndexes ) * sizeof( glIndex_t );
	void *vDst = Q4M_Backend_AllocDynamic( vBytes, 64u, &outVbOff );
	void *iDst = Q4M_Backend_AllocDynamic( iBytes, 4u, &outIbOff );
	if ( vDst == NULL || iDst == NULL ) {
		s_cmdList.validation_errors++;
		if ( Q4M_DebugEnabled() ) {
			Q4M_LogWarning( "q4m: dynamic ring overflow uploading 2D surface geometry (%zu + %zu bytes)", vBytes, iBytes );
		}
		return false;
	}
	std::memcpy( vDst, verts, vBytes );
	std::memcpy( iDst, indexes, iBytes );
	return true;
}

static idImage *Q4M_ResolveStageImage( const viewDef_t *viewDef, const shaderStage_t *stage ) {
	if ( stage == NULL ) {
		return NULL;
	}
	if ( stage->texture.cinematic != NULL ) {
		if ( r_skipDynamicTextures.GetBool() ) {
			return globalImages != NULL ? globalImages->defaultImage : NULL;
		}
		const int cinTime = static_cast<int>( 1000.0f * ( viewDef->floatTime + viewDef->renderView.shaderParms[11] ) );
		cinData_t cin = stage->texture.cinematic->ImageForTime( cinTime );
		if ( cin.image != NULL && globalImages != NULL && globalImages->cinematicImage != NULL ) {
			idImage *cinImage = globalImages->cinematicImage;
			const bool sameFrame = cin.frameSerial != 0
				&& stage->texture.cinematic == s_lastCinematic
				&& static_cast<uint64_t>( cin.frameSerial ) == s_lastCinematicSerial
				&& cinImage->IsLoaded()
				&& cinImage->GetStorageGeneration() == s_lastCinematicStorageGen
				&& cinImage->GetOpts().textureType == TT_2D
				&& cin.imageHeight != cin.imageWidth * 6;
			if ( !sameFrame ) {
				cinImage->UploadScratch( cin.image, cin.imageWidth, cin.imageHeight );
				s_lastCinematic = stage->texture.cinematic;
				s_lastCinematicSerial = cin.frameSerial;
				s_lastCinematicStorageGen = cinImage->GetStorageGeneration();
			}
			return cinImage;
		}
		return globalImages != NULL ? globalImages->blackImage : NULL;
	}
	return stage->texture.image;
}

static bool Q4M_StageUsesCurrentRender( const shaderStage_t *stage );
static bool Q4M_StageUsesCurrentDepth( const shaderStage_t *stage );
static bool Q4M_CaptureCurrentRender( const viewDef_t *viewDef, int subX = -1, int subY = -1, int subW = 0, int subH = 0 );
static bool Q4M_CaptureCurrentDepth( const viewDef_t *viewDef );

static void Q4M_Draw2DView( const viewDef_t *viewDef ) {
	if ( viewDef == NULL ) {
		return;
	}
	backEnd.viewDef = const_cast<viewDef_t *>( viewDef );
	backEnd.currentRenderCopied = false;
	backEnd.currentDepthCopied = false;
	s_depthDirtySinceCapture = true;
	s_colorDirtySinceCapture = true;
	s_capturedRenderPartial = false;
	if ( viewDef->drawSurfs == NULL || viewDef->numDrawSurfs <= 0 ) {
		return;
	}

	const int fbW = static_cast<int>( s_activeTarget.width );
	const int fbH = static_cast<int>( s_activeTarget.height );
	const int vpX = viewDef->viewport.x1;
	const int vpYGL = viewDef->viewport.y1;
	const int vpW = viewDef->viewport.x2 - viewDef->viewport.x1 + 1;
	const int vpH = viewDef->viewport.y2 - viewDef->viewport.y1 + 1;
	if ( vpW <= 0 || vpH <= 0 ) {
		return;
	}

	Q4M_EmitViewport( vpX, vpYGL, vpW, vpH, fbH, 0.0f, 1.0f );

	float mvp[16];
	Q4M_FixupClipSpaceZ( mvp, viewDef->projectionMatrix );
	const uint32_t dss2d = q4m_dss_key_pack( q4m_state_dss_2d() );
	const uint8_t raster2d = Q4M_RASTER_PACK( Q4M_CULL_NONE, false, false, false );
	const uint8_t indexFlags = sizeof( glIndex_t ) == 4u ? static_cast<uint8_t>( Q4M_DRAW_FLAG_INDEX_U32 ) : 0u;

	for ( int surfIdx = 0; surfIdx < viewDef->numDrawSurfs; ++surfIdx ) {
		const drawSurf_t *drawSurf = viewDef->drawSurfs[ surfIdx ];
		if ( drawSurf == NULL || drawSurf->geo == NULL ) {
			continue;
		}
		s_cmdList.surfs_seen++;
		const srfTriangles_t *tri = drawSurf->geo;
		if ( tri->numIndexes < 3 ) {
			s_cmdList.validation_errors++;
			if ( Q4M_DebugEnabled() ) {
				Q4M_LogWarning( "q4m: 2D drawSurf %d has numIndexes=%d (< 3)", surfIdx, tri->numIndexes );
			}
			continue;
		}
		const idMaterial *shader = drawSurf->material;
		if ( shader == NULL || !shader->HasAmbient() || shader->IsPortalSky() ) {
			continue;
		}

		uint32_t vbOff = 0u;
		uint32_t ibOff = 0u;
		bool geoUploaded = false;
		bool scissorEmitted = false;
		const float *regs = drawSurf->shaderRegisters;
		const int numStages = shader->GetNumStages();

		for ( int s = 0; s < numStages; ++s ) {
			const shaderStage_t *stage = shader->GetStage( s );
			if ( stage == NULL ) {
				continue;
			}
			if ( regs != NULL && regs[ stage->conditionRegister ] == 0.0f ) {
				continue;
			}
			if ( stage->lighting != SL_AMBIENT ) {
				continue;
			}
			const int blendBits = stage->drawStateBits & ( GLS_SRCBLEND_BITS | GLS_DSTBLEND_BITS );
			if ( blendBits == ( GLS_SRCBLEND_ZERO | GLS_DSTBLEND_ONE ) ) {
				continue;
			}
			if ( stage->texture.dynamic == DI_REFLECTION_RENDER
					|| stage->texture.dynamic == DI_REFRACTION_RENDER ) {
				continue;
			}
			if ( stage->newStage != NULL ) {
				const uint32_t segBefore = s_cmdList.seg_count;
				if ( Q4M_StageUsesCurrentRender( stage ) && !backEnd.currentRenderCopied ) {
					Q4M_CaptureCurrentRender( viewDef );
				}
				if ( Q4M_StageUsesCurrentDepth( stage ) && !backEnd.currentDepthCopied ) {
					Q4M_CaptureCurrentDepth( viewDef );
				}
				if ( s_cmdList.seg_count != segBefore ) {
					Q4M_EmitViewport( vpX, vpYGL, vpW, vpH, fbH, 0.0f, 1.0f );
					scissorEmitted = false;
				}
				if ( !geoUploaded ) {
					if ( !Q4M_UploadSurfaceGeometry( tri, vbOff, ibOff ) ) {
						break;
					}
					geoUploaded = true;
				}
				if ( !scissorEmitted ) {
					Q4M_EmitSurfScissor( viewDef, drawSurf, fbW, fbH );
					scissorEmitted = true;
				}
				Q4M_Programs_DrawStage( viewDef, drawSurf, stage, s, mvp, vbOff, ibOff, 0u,
					false, Q4M_CULL_NONE, false, false, fbW, fbH );
				continue;
			}

			float color[4] = { 1.0f, 1.0f, 1.0f, 1.0f };
			if ( regs != NULL ) {
				color[0] = idMath::ClampFloat( 0.0f, 1.0f, regs[ stage->color.registers[0] ] );
				color[1] = idMath::ClampFloat( 0.0f, 1.0f, regs[ stage->color.registers[1] ] );
				color[2] = idMath::ClampFloat( 0.0f, 1.0f, regs[ stage->color.registers[2] ] );
				color[3] = idMath::ClampFloat( 0.0f, 1.0f, regs[ stage->color.registers[3] ] );
			}
			if ( color[0] <= 0.0f && color[1] <= 0.0f && color[2] <= 0.0f
					&& blendBits == ( GLS_SRCBLEND_ONE | GLS_DSTBLEND_ONE ) ) {
				continue;
			}
			if ( color[3] <= 0.0f
					&& blendBits == ( GLS_SRCBLEND_SRC_ALPHA | GLS_DSTBLEND_ONE_MINUS_SRC_ALPHA ) ) {
				continue;
			}

			idImage *stageImage = Q4M_ResolveStageImage( viewDef, stage );
			if ( stageImage == NULL ) {
				continue;
			}
			if ( !stageImage->IsLoaded() ) {
				stageImage->ActuallyLoadImage( true );
			}
			if ( !stageImage->IsLoaded() ) {
				if ( globalImages != NULL && globalImages->defaultImage != NULL && globalImages->defaultImage->IsLoaded() ) {
					stageImage = globalImages->defaultImage;
				} else {
					continue;
				}
			}
			const unsigned int texHandle = stageImage->GetDeviceHandle();
			if ( !Q4M_Image_IsAllocated( texHandle ) ) {
				s_cmdList.validation_errors++;
				continue;
			}

			if ( !geoUploaded ) {
				if ( !Q4M_UploadSurfaceGeometry( tri, vbOff, ibOff ) ) {
					break;
				}
				geoUploaded = true;
			}
			if ( !scissorEmitted ) {
				Q4M_EmitSurfScissor( viewDef, drawSurf, fbW, fbH );
				scissorEmitted = true;
			}

			uint32_t auxOff = Q4M_OFFSET_NONE;
			bool hasAuxColor = false;
			if ( drawSurf->decalColorCache != NULL
					&& s < drawSurf->decalColorStageCount
					&& drawSurf->decalColorStride >= tri->numVerts * 4
					&& stage->vertexColor != SVC_IGNORE ) {
				const byte *colorData = static_cast<const byte *>( vertexCache.Position( drawSurf->decalColorCache ) );
				if ( colorData != NULL ) {
					const size_t cBytes = static_cast<size_t>( tri->numVerts ) * 4u;
					void *cDst = Q4M_Backend_AllocDynamic( cBytes, 4u, &auxOff );
					if ( cDst != NULL ) {
						std::memcpy( cDst, colorData + drawSurf->decalColorOffset + s * drawSurf->decalColorStride, cBytes );
						hasAuxColor = true;
					}
				}
			}

			Q4MDraw drawData;
			std::memset( &drawData, 0, sizeof( drawData ) );
			std::memcpy( &drawData.mvp, mvp, sizeof( mvp ) );
			if ( hasAuxColor ) {
				drawData.a.x = 1.0f; drawData.a.y = 1.0f; drawData.a.z = 1.0f; drawData.a.w = 1.0f;
			} else {
				drawData.a.x = color[0];
				drawData.a.y = color[1];
				drawData.a.z = color[2];
				drawData.a.w = color[3];
			}
			const bool flipY = Q4M_Image_GetSampleFlipY( texHandle );
			Q4M_FillTexMatrix( stage, regs, flipY, drawData );
			drawData.d.z = ( stage->hasAlphaTest && regs != NULL ) ? regs[ stage->alphaTestRegister ] : 0.0f;

			uint32_t uboOff = 0u;
			void *uboDst = Q4M_Backend_AllocDynamic( sizeof( Q4MDraw ), 16u, &uboOff );
			if ( uboDst == NULL ) {
				s_cmdList.validation_errors++;
				continue;
			}
			std::memcpy( uboDst, &drawData, sizeof( Q4MDraw ) );

			q4m_blend_t blend = q4m_state_blend_from_gls( stage->drawStateBits, s_activeTarget.premultiplied != 0u );
			if ( blend == Q4M_BLEND_UNKNOWN ) {
				Q4M_CmdList_RecordUnknownBlend( stage->drawStateBits );
				blend = Q4M_BLEND_ALPHA;
			}
			uint8_t cmask = q4m_state_color_mask_from_gls( stage->drawStateBits );
			if ( cmask == 0u ) {
				continue;
			}

			q4m_segment_t *seg = Q4M_CurrentSegment();
			if ( seg == NULL ) {
				continue;
			}
			const uint32_t effSamples = seg->samples > 1u ? seg->samples : 1u;

			q4m_pso_key_t key;
			std::memset( &key, 0, sizeof( key ) );
			key.vs          = Q4M_VS_GUI;
			key.fs          = Q4M_FS_GUI;
			key.layout      = hasAuxColor ? Q4M_LAYOUT_DRAWVERT_GUI_COLOR : Q4M_LAYOUT_DRAWVERT;
			key.alphaTest   = Q4M_AlphaTestMode( stage );
			key.vertexColor = Q4M_VertexColorMode( stage->vertexColor );
			key.blend       = static_cast<uint32_t>( blend );
			key.colorMask   = cmask;
			key.colorFormat = s_activeTarget.colorFormat;
			key.depthFormat = s_activeTarget.hasDepth ? Q4M_DEPTH_FMT_D32S8 : Q4M_DEPTH_FMT_NONE;
			key.samples     = effSamples;
			if ( hasAuxColor && key.alphaTest > Q4M_AT_GREATER ) {
				key.alphaTest = Q4M_AT_GREATER;
			}
			if ( key.colorMask != 0xFu && !q4m_variants_contains_any( key ) ) {
				key.colorMask = 0xFu;
			}
			Q4M_RecordPsoKey( key );

			q4m_cmd_t *cmd = Q4M_AppendCmd();
			if ( cmd == NULL ) {
				continue;
			}
			cmd->op                 = static_cast<uint8_t>( Q4M_CMD_DRAW_INDEXED );
			cmd->prim               = static_cast<uint8_t>( Q4M_PRIM_TRIANGLES );
			cmd->raster             = raster2d;
			cmd->flags              = indexFlags | ( hasAuxColor ? static_cast<uint8_t>( Q4M_DRAW_FLAG_HAS_AUX ) : 0u );
			cmd->dss_key            = dss2d;
			cmd->pso_key            = q4m_pso_key_pack( key );
			cmd->u.draw.vb_offset   = vbOff;
			cmd->u.draw.aux_offset  = auxOff;
			cmd->u.draw.ib_offset   = ibOff;
			cmd->u.draw.count       = static_cast<uint32_t>( tri->numIndexes );
			cmd->u.draw.ubo_draw_offset  = uboOff;
			cmd->u.draw.ubo_stage_offset = Q4M_OFFSET_NONE;
			cmd->u.draw.tex[0]      = static_cast<uint16_t>( texHandle );
			cmd->u.draw.tex[1]      = 0u;
			cmd->u.draw.tex[2]      = 0u;
			cmd->u.draw.tex[3]      = 0u;
			cmd->u.draw.tex[4]      = 0u;
			cmd->u.draw.tex[5]      = 0u;
			cmd->u.draw.pass_tag    = static_cast<uint32_t>( Q4M_PASS_2D );

			seg->has_draws = 1u;
			if ( seg->color_handle != 0u ) {
				Q4M_Image_SetSampleFlipY( seg->color_handle, true );
			}
			if ( texHandle < Q4M_TEX_TRACK_MAX ) {
				s_segTexUsed[ texHandle ] = 1u;
			}
			s_cmdList.draws_2d++;
		}
	}
}

static void Q4M_FillStageTexMatrix( const shaderStage_t *stage, const float *regs, bool flipY, Q4MStage &st ) {
	st.texMatrixS.x = 1.0f; st.texMatrixS.y = 0.0f; st.texMatrixS.z = 0.0f; st.texMatrixS.w = 0.0f;
	st.texMatrixT.x = 0.0f; st.texMatrixT.y = 1.0f; st.texMatrixT.z = 0.0f; st.texMatrixT.w = 0.0f;
	st.stageParams.z = 0.0f;
	if ( stage != NULL && stage->texture.hasMatrix && regs != NULL ) {
		float mat[16];
		RB_GetShaderTextureMatrix( regs, &stage->texture, mat );
		st.texMatrixS.x = mat[0];
		st.texMatrixS.y = mat[4];
		st.texMatrixS.w = mat[12];
		st.texMatrixT.x = mat[1];
		st.texMatrixT.y = mat[5];
		st.texMatrixT.w = mat[13];
		st.stageParams.z = 1.0f;
	}
	if ( flipY ) {
		st.texMatrixT.x = -st.texMatrixT.x;
		st.texMatrixT.y = -st.texMatrixT.y;
		st.texMatrixT.z = -st.texMatrixT.z;
		st.texMatrixT.w = 1.0f - st.texMatrixT.w;
		st.stageParams.z = 1.0f;
	}
}

static bool Q4M_ImageIsCurrentRender( const idImage *image ) {
	if ( image == NULL || globalImages == NULL ) {
		return false;
	}
	if ( image == globalImages->currentRenderImage
			|| image == globalImages->originalCurrentRenderImage ) {
		return true;
	}
	const char *name = image->GetName();
	return name != NULL && name[0] == '_' && idStr::Icmpn( name, "_currentRender", 14 ) == 0;
}

static bool Q4M_ImageIsCurrentDepth( const idImage *image ) {
	if ( image == NULL || globalImages == NULL ) {
		return false;
	}
	if ( image == globalImages->currentDepthImage ) {
		return true;
	}
	const char *name = image->GetName();
	return name != NULL && name[0] == '_' && idStr::Icmpn( name, "_currentDepth", 13 ) == 0;
}

static bool Q4M_StageUsesCurrentRender( const shaderStage_t *stage ) {
	if ( stage == NULL ) {
		return false;
	}
	if ( Q4M_ImageIsCurrentRender( stage->texture.image ) ) {
		return true;
	}
	const newShaderStage_t *newStage = stage->newStage;
	if ( newStage == NULL ) {
		return false;
	}
	for ( int i = 0; i < newStage->numFragmentProgramImages; ++i ) {
		if ( Q4M_ImageIsCurrentRender( newStage->fragmentProgramImages[ i ] ) ) {
			return true;
		}
	}
	for ( int i = 0; i < newStage->numShaderTextures; ++i ) {
		if ( Q4M_ImageIsCurrentRender( newStage->shaderTextureImages[ i ] ) ) {
			return true;
		}
	}
	return false;
}

static bool Q4M_StageUsesCurrentDepth( const shaderStage_t *stage ) {
	if ( stage == NULL ) {
		return false;
	}
	if ( Q4M_ImageIsCurrentDepth( stage->texture.image ) ) {
		return true;
	}
	const newShaderStage_t *newStage = stage->newStage;
	if ( newStage == NULL ) {
		return false;
	}
	for ( int i = 0; i < newStage->numFragmentProgramImages; ++i ) {
		if ( Q4M_ImageIsCurrentDepth( newStage->fragmentProgramImages[ i ] ) ) {
			return true;
		}
	}
	for ( int i = 0; i < newStage->numShaderTextures; ++i ) {
		if ( Q4M_ImageIsCurrentDepth( newStage->shaderTextureImages[ i ] ) ) {
			return true;
		}
	}
	return false;
}

static bool Q4M_ComputeHeatHazeCaptureRect( const viewDef_t *viewDef, int startIdx, int endIdx, int pass,
                                            int &outSubX, int &outSubY, int &outSubW, int &outSubH ) {
	if ( viewDef == NULL || viewDef->drawSurfs == NULL || !r_useScissor.GetBool() ) {
		return false;
	}
	const int vpW = viewDef->viewport.x2 - viewDef->viewport.x1 + 1;
	const int vpH = viewDef->viewport.y2 - viewDef->viewport.y1 + 1;
	if ( vpW <= 0 || vpH <= 0 ) {
		return false;
	}
	int minX = vpW;
	int minY = vpH;
	int maxX = -1;
	int maxY = -1;
	bool anyHaze = false;
	for ( int i = startIdx; i < endIdx; ++i ) {
		const drawSurf_t *surf = viewDef->drawSurfs[ i ];
		if ( surf == NULL || surf->geo == NULL || surf->material == NULL || surf->space == NULL ) {
			continue;
		}
		const idMaterial *shader = surf->material;
		if ( !shader->HasAmbient() || shader->IsPortalSky() || shader->SuppressInSubview() ) {
			continue;
		}
		const float sortVal = shader->GetSort();
		const bool isDecal = ( surf->decalColorCache != NULL )
			|| ( sortVal >= static_cast<float>( SS_DECAL ) && sortVal < static_cast<float>( SS_FAR ) );
		bool inPass = false;
		if ( pass == 0 ) {
			inPass = isDecal ? !r_skipDecals.GetBool() : ( sortVal < static_cast<float>( SS_MEDIUM ) );
		} else if ( pass == 1 ) {
			inPass = !isDecal && sortVal >= static_cast<float>( SS_MEDIUM )
				&& sortVal < static_cast<float>( SS_POST_PROCESS );
		} else {
			inPass = sortVal >= static_cast<float>( SS_POST_PROCESS );
		}
		if ( !inPass ) {
			continue;
		}
		const float *regs = surf->shaderRegisters;
		const int nStages = shader->GetNumStages();
		bool surfUsesRender = false;
		for ( int s = 0; s < nStages; ++s ) {
			const shaderStage_t *st = shader->GetStage( s );
			if ( st == NULL || st->lighting != SL_AMBIENT ) {
				continue;
			}
			if ( regs != NULL && regs[ st->conditionRegister ] == 0.0f ) {
				continue;
			}
			const bool usesRender = Q4M_StageUsesCurrentRender( st ) || st->texture.texgen == TG_GLASSWARP;
			if ( !usesRender ) {
				continue;
			}
			if ( !Q4M_Programs_StageIsHeatHaze( st ) ) {
				return false;
			}
			surfUsesRender = true;
		}
		if ( !surfUsesRender ) {
			continue;
		}
		if ( surf->scissorRect.IsEmpty() ) {
			return false;
		}
		anyHaze = true;
		if ( surf->scissorRect.x1 < minX ) minX = surf->scissorRect.x1;
		if ( surf->scissorRect.y1 < minY ) minY = surf->scissorRect.y1;
		if ( surf->scissorRect.x2 > maxX ) maxX = surf->scissorRect.x2;
		if ( surf->scissorRect.y2 > maxY ) maxY = surf->scissorRect.y2;
	}
	if ( !anyHaze || maxX < minX || maxY < minY ) {
		return false;
	}
	const int marginX = ( vpW * 6 + 99 ) / 100 + 8;
	const int marginY = ( vpH * 6 + 99 ) / 100 + 8;
	int x0 = minX - marginX;
	int y0 = minY - marginY;
	int x1 = maxX + 1 + marginX;
	int y1 = maxY + 1 + marginY;
	if ( x0 < 0 ) x0 = 0;
	if ( y0 < 0 ) y0 = 0;
	if ( x1 > vpW ) x1 = vpW;
	if ( y1 > vpH ) y1 = vpH;
	const int subW = x1 - x0;
	const int subH = y1 - y0;
	if ( subW <= 0 || subH <= 0 ) {
		return false;
	}
	if ( static_cast<int64_t>( subW ) * static_cast<int64_t>( subH ) * 4 >= static_cast<int64_t>( vpW ) * static_cast<int64_t>( vpH ) * 3 ) {
		return false;
	}
	outSubX = x0;
	outSubY = y0;
	outSubW = subW;
	outSubH = subH;
	return true;
}

static bool Q4M_CaptureCurrentRender( const viewDef_t *viewDef, int subX, int subY, int subW, int subH ) {
	if ( globalImages == NULL || globalImages->currentRenderImage == NULL || viewDef == NULL ) {
		return false;
	}
	const int w = viewDef->viewport.x2 - viewDef->viewport.x1 + 1;
	const int h = viewDef->viewport.y2 - viewDef->viewport.y1 + 1;
	if ( w <= 0 || h <= 0 ) {
		return false;
	}
	idImage *sceneImg = globalImages->currentRenderImage;
	if ( s_activeRenderTexture != NULL && s_activeRenderTexture->GetNumColorImages() > 0
			&& s_activeRenderTexture->GetColorImage( 0 ) == sceneImg ) {
		return false;
	}
	const uint64_t before = s_cmdList.copies_color;
	const bool partial = ( subX >= 0 && subY >= 0 && subW > 0 && subH > 0
		&& ( subX > 0 || subY > 0 || subW < w || subH < h ) );
	if ( partial ) {
		Q4M_CmdList_CopyRenderRect( sceneImg, w, h,
			viewDef->viewport.x1 + subX, viewDef->viewport.y1 + subY,
			subX, subY, subW, subH, 0, false );
	} else {
		Q4M_CmdList_CopyRender( sceneImg, viewDef->viewport.x1, viewDef->viewport.y1, w, h, 0, false );
	}
	if ( s_cmdList.copies_color == before ) {
		return false;
	}
	backEnd.currentRenderCopied = true;
	s_colorDirtySinceCapture = false;
	s_capturedRenderPartial = partial;
	return true;
}

static bool Q4M_CaptureCurrentDepth( const viewDef_t *viewDef ) {
	if ( globalImages == NULL || globalImages->currentDepthImage == NULL || viewDef == NULL ) {
		return false;
	}
	const int w = viewDef->viewport.x2 - viewDef->viewport.x1 + 1;
	const int h = viewDef->viewport.y2 - viewDef->viewport.y1 + 1;
	if ( w <= 0 || h <= 0 ) {
		return false;
	}
	idImage *depthImg = globalImages->currentDepthImage;
	if ( s_activeRenderTexture != NULL && s_activeRenderTexture->GetDepthImage() == depthImg ) {
		return false;
	}
	const uint64_t before = s_cmdList.copies_depth;
	Q4M_CmdList_CopyRender( depthImg, viewDef->viewport.x1, viewDef->viewport.y1, w, h, 0, true );
	if ( s_cmdList.copies_depth == before ) {
		return false;
	}
	backEnd.currentDepthCopied = true;
	s_depthDirtySinceCapture = false;
	return true;
}

static bool Q4M_PlanViewDepthPersistence( const viewDef_t *viewDef, uint8_t &outFlags ) {
	outFlags = 0u;
	if ( viewDef == NULL ) {
		return true;
	}
	if ( viewDef->isSubview || viewDef->superView != NULL ) {
		outFlags |= static_cast<uint8_t>( Q4M_VIEW_FLAG_SUBVIEW );
	}
	for ( int i = 0; i < viewDef->numDrawSurfs; ++i ) {
		const drawSurf_t *surf = viewDef->drawSurfs[ i ];
		if ( surf == NULL || surf->material == NULL ) {
			continue;
		}
		const idMaterial *shader = surf->material;
		if ( shader->IsPortalSky() ) {
			outFlags |= static_cast<uint8_t>( Q4M_VIEW_FLAG_PORTAL_SKY );
		}
		if ( shader->GetSort() == static_cast<float>( SS_SUBVIEW ) || shader->HasSubview() ) {
			outFlags |= static_cast<uint8_t>( Q4M_VIEW_FLAG_SUBVIEW );
		}
		if ( !viewDef->obliqueNearPlane && RB_DrawSurfHasSoftParticleStage( surf ) ) {
			outFlags |= static_cast<uint8_t>( Q4M_VIEW_FLAG_SOFT_PARTICLE );
		}
		const int nStages = shader->GetNumStages();
		for ( int s = 0; s < nStages; ++s ) {
			const shaderStage_t *st = shader->GetStage( s );
			if ( st == NULL ) {
				continue;
			}
			if ( Q4M_StageUsesCurrentRender( st ) || st->texture.texgen == TG_GLASSWARP ) {
				outFlags |= static_cast<uint8_t>( Q4M_VIEW_FLAG_COPY_RENDER );
			}
			if ( Q4M_StageUsesCurrentDepth( st )
					|| ( R_HeatHazeDepthRejectCaptures() && Q4M_Programs_StageWantsHeatHazeDepth( st ) ) ) {
				outFlags |= static_cast<uint8_t>( Q4M_VIEW_FLAG_CURRENT_DEPTH );
			}
		}
	}
	if ( !Q4M_MemorylessDepthEnabled() || s_activeTarget.depthHandle != 0u ) {
		return true;
	}
	return outFlags != 0u;
}

static void Q4M_FillDepthBuffer( const viewDef_t *viewDef, int fbW, int fbH ) {
	if ( viewDef == NULL || viewDef->drawSurfs == NULL || viewDef->numDrawSurfs <= 0 || s_activeTarget.hasDepth == 0u ) {
		return;
	}
	const int vpX = viewDef->viewport.x1;
	const int vpYGL = viewDef->viewport.y1;
	const int vpW = viewDef->viewport.x2 - viewDef->viewport.x1 + 1;
	const int vpH = viewDef->viewport.y2 - viewDef->viewport.y1 + 1;
	if ( vpW <= 0 || vpH <= 0 ) {
		return;
	}

	Q4M_EmitViewport( vpX, vpYGL, vpW, vpH, fbH, 0.0f, 1.0f );
	Q4M_EmitDepthBias( 0.0f, 0.0f );

	idImage *whiteImg = globalImages != NULL ? globalImages->whiteImage : NULL;
	if ( whiteImg != NULL && !whiteImg->IsLoaded() ) {
		whiteImg->ActuallyLoadImage( true );
	}
	const unsigned int whiteHandle = ( whiteImg != NULL && whiteImg->IsLoaded() ) ? whiteImg->GetDeviceHandle() : 0u;
	if ( whiteHandle == 0u || !Q4M_Image_IsAllocated( whiteHandle ) ) {
		return;
	}

	q4m_segment_t *seg = Q4M_CurrentSegment();
	const uint32_t effSamples = ( seg != NULL && seg->samples > 1u ) ? seg->samples : 1u;
	const uint8_t indexFlags = sizeof( glIndex_t ) == 4u ? static_cast<uint8_t>( Q4M_DRAW_FLAG_INDEX_U32 ) : 0u;

	q4m_dss_key_t dssDepth;
	std::memset( &dssDepth, 0, sizeof( dssDepth ) );
	dssDepth.depthTest  = 1u;
	dssDepth.depthWrite = 1u;
	dssDepth.depthFunc  = Q4M_CMP_LESS_EQUAL;
	const uint32_t packedDepthDss = q4m_dss_key_pack( dssDepth );

	const viewEntity_t *currentSpace = NULL;
	bool weaponDepthRange = false;
	float mvp[16];
	Q4M_FixupClipSpaceZ( mvp, viewDef->projectionMatrix );

	for ( int i = 0; i < viewDef->numDrawSurfs; ++i ) {
		const drawSurf_t *drawSurf = viewDef->drawSurfs[ i ];
		if ( drawSurf == NULL || drawSurf->geo == NULL || drawSurf->material == NULL || drawSurf->space == NULL ) {
			continue;
		}
		const idMaterial *shader = drawSurf->material;
		const srfTriangles_t *tri = drawSurf->geo;
		if ( !shader->IsDrawn() || shader->Coverage() == MC_TRANSLUCENT || tri->numIndexes < 3 ) {
			continue;
		}
		const float *regs = drawSurf->shaderRegisters;
		const int stageCount = shader->GetNumStages();
		const bool isSubview = ( shader->GetSort() == static_cast<float>( SS_SUBVIEW ) );
		const bool isPortalSky = shader->IsPortalSky();
		const bool preserveColor = isSubview || isPortalSky;
		if ( !preserveColor ) {
			int activeStage = 0;
			for ( ; activeStage < stageCount; ++activeStage ) {
				const shaderStage_t *st = shader->GetStage( activeStage );
				if ( st != NULL && ( regs == NULL || regs[ st->conditionRegister ] != 0.0f ) ) {
					break;
				}
			}
			if ( activeStage == stageCount ) {
				continue;
			}
		}

		uint32_t vbOff = 0u, ibOff = 0u;
		uint8_t geoFlags = 0u;
		if ( !Q4M_BindTriGeometry( tri, vbOff, ibOff, geoFlags ) ) {
			continue;
		}

		Q4M_EmitSurfScissor( viewDef, drawSurf, fbW, fbH );
		if ( drawSurf->space != currentSpace ) {
			currentSpace = drawSurf->space;
			Q4M_BuildSurfMVP( viewDef, drawSurf, mvp );
			const bool wantWeapon = drawSurf->space->weaponDepthHack;
			if ( wantWeapon != weaponDepthRange ) {
				weaponDepthRange = wantWeapon;
				Q4M_EmitViewport( vpX, vpYGL, vpW, vpH, fbH, 0.0f, wantWeapon ? 0.5f : 1.0f );
			}
		}

		const bool matPolyOffset = shader->TestMaterialFlag( MF_POLYGONOFFSET );
		if ( matPolyOffset ) {
			Q4M_EmitDepthBias( r_offsetUnits.GetFloat() * shader->GetPolygonOffset(), r_offsetFactor.GetFloat() );
		}

		const q4m_cull_t cull = Q4M_ResolveCull( shader->GetCullType(), viewDef->isMirror );
		const bool ccw = !Q4M_SurfaceMirrored( drawSurf );
		const q4m_blend_t fillBlend = preserveColor ? Q4M_BLEND_FILTER : Q4M_BLEND_OPAQUE;

		Q4MDraw drawData;
		std::memset( &drawData, 0, sizeof( drawData ) );
		std::memcpy( &drawData.mvp, mvp, sizeof( mvp ) );

		bool drawSolid = ( shader->Coverage() == MC_OPAQUE );
		if ( shader->Coverage() == MC_PERFORATED ) {
			bool didDraw = false;
			for ( int s = 0; s < stageCount; ++s ) {
				const shaderStage_t *pStage = shader->GetStage( s );
				if ( pStage == NULL || !pStage->hasAlphaTest ) {
					continue;
				}
				if ( regs != NULL && regs[ pStage->conditionRegister ] == 0.0f ) {
					continue;
				}
				didDraw = true;
				const float stageAlpha = regs != NULL ? idMath::ClampFloat( 0.0f, 1.0f, regs[ pStage->color.registers[3] ] ) : 1.0f;
				if ( stageAlpha <= 0.0f || pStage->texture.image == NULL || pStage->texture.texgen != TG_EXPLICIT ) {
					continue;
				}
				idImage *img = pStage->texture.image;
				if ( !img->IsLoaded() ) {
					img->ActuallyLoadImage( true );
				}
				if ( !img->IsLoaded() ) {
					continue;
				}
				const unsigned int th = img->GetDeviceHandle();
				if ( !Q4M_Image_IsAllocated( th ) ) {
					continue;
				}

				const bool stPolyOffset = ( pStage->privatePolygonOffset != 0.0f );
				if ( stPolyOffset ) {
					Q4M_EmitDepthBias( r_offsetUnits.GetFloat() * pStage->privatePolygonOffset, r_offsetFactor.GetFloat() );
				}

				Q4MStage stData;
				std::memset( &stData, 0, sizeof( stData ) );
				Q4M_FillStageTexMatrix( pStage, regs, Q4M_Image_GetSampleFlipY( th ), stData );
				stData.stageColor.x = preserveColor ? 1.0f : 0.0f;
				stData.stageColor.y = preserveColor ? 1.0f : 0.0f;
				stData.stageColor.z = preserveColor ? 1.0f : 0.0f;
				stData.stageColor.w = stageAlpha;
				stData.stageParams.x = regs != NULL ? regs[ pStage->alphaTestRegister ] : 0.5f;

				uint32_t uboDrawOff = 0u, uboStageOff = 0u;
				void *dDst = Q4M_Backend_AllocDynamic( sizeof( Q4MDraw ), 16u, &uboDrawOff );
				void *sDst = Q4M_Backend_AllocDynamic( sizeof( Q4MStage ), 16u, &uboStageOff );
				if ( dDst != NULL && sDst != NULL ) {
					std::memcpy( dDst, &drawData, sizeof( Q4MDraw ) );
					std::memcpy( sDst, &stData, sizeof( Q4MStage ) );

					q4m_pso_key_t key;
					std::memset( &key, 0, sizeof( key ) );
					key.vs          = Q4M_VS_STAGE;
					key.fs          = Q4M_FS_STAGE;
					key.layout      = Q4M_LAYOUT_DRAWVERT;
					key.alphaTest   = Q4M_AlphaTestMode( pStage );
					key.vertexColor = Q4M_VC_NONE;
					key.texgen      = Q4M_TEXGEN_EXPLICIT;
					key.blend       = static_cast<uint32_t>( fillBlend );
					key.colorMask   = 0xFu;
					key.colorFormat = s_activeTarget.colorFormat;
					key.depthFormat = Q4M_DEPTH_FMT_D32S8;
					key.samples     = effSamples;

					q4m_cmd_t cmd;
					std::memset( &cmd, 0, sizeof( cmd ) );
					cmd.op                      = static_cast<uint8_t>( Q4M_CMD_DRAW_INDEXED );
					cmd.prim                    = static_cast<uint8_t>( Q4M_PRIM_TRIANGLES );
					cmd.raster                  = Q4M_RASTER_PACK( cull, ccw, false, matPolyOffset || stPolyOffset );
					cmd.flags                   = indexFlags | geoFlags | static_cast<uint8_t>( Q4M_DRAW_FLAG_UBO_STAGE );
					cmd.dss_key                 = packedDepthDss;
					cmd.u.draw.vb_offset        = vbOff;
					cmd.u.draw.aux_offset       = Q4M_OFFSET_NONE;
					cmd.u.draw.ib_offset        = ibOff;
					cmd.u.draw.count            = static_cast<uint32_t>( tri->numIndexes );
					cmd.u.draw.ubo_draw_offset  = uboDrawOff;
					cmd.u.draw.ubo_stage_offset = uboStageOff;
					cmd.u.draw.tex[0]           = static_cast<uint16_t>( th );
					cmd.u.draw.pass_tag         = static_cast<uint32_t>( Q4M_PASS_DEPTH );
					Q4M_EmitDrawCmd( cmd, key );
				}

				if ( stPolyOffset ) {
					if ( matPolyOffset ) {
						Q4M_EmitDepthBias( r_offsetUnits.GetFloat() * shader->GetPolygonOffset(), r_offsetFactor.GetFloat() );
					} else {
						Q4M_EmitDepthBias( 0.0f, 0.0f );
					}
				}
			}
			if ( !didDraw ) {
				drawSolid = true;
			}
		}

		if ( drawSolid ) {
			Q4MStage stData;
			std::memset( &stData, 0, sizeof( stData ) );
			stData.texMatrixS.x = 1.0f;
			stData.texMatrixT.y = 1.0f;
			stData.stageColor.x = preserveColor ? 1.0f : 0.0f;
			stData.stageColor.y = preserveColor ? 1.0f : 0.0f;
			stData.stageColor.z = preserveColor ? 1.0f : 0.0f;
			stData.stageColor.w = 1.0f;

			uint32_t uboDrawOff = 0u, uboStageOff = 0u;
			void *dDst = Q4M_Backend_AllocDynamic( sizeof( Q4MDraw ), 16u, &uboDrawOff );
			void *sDst = Q4M_Backend_AllocDynamic( sizeof( Q4MStage ), 16u, &uboStageOff );
			if ( dDst != NULL && sDst != NULL ) {
				std::memcpy( dDst, &drawData, sizeof( Q4MDraw ) );
				std::memcpy( sDst, &stData, sizeof( Q4MStage ) );

				q4m_pso_key_t key;
				std::memset( &key, 0, sizeof( key ) );
				key.vs          = Q4M_VS_STAGE;
				key.fs          = Q4M_FS_STAGE;
				key.layout      = Q4M_LAYOUT_DRAWVERT;
				key.alphaTest   = Q4M_AT_OFF;
				key.vertexColor = Q4M_VC_NONE;
				key.texgen      = Q4M_TEXGEN_EXPLICIT;
				key.blend       = static_cast<uint32_t>( fillBlend );
				key.colorMask   = 0xFu;
				key.colorFormat = s_activeTarget.colorFormat;
				key.depthFormat = Q4M_DEPTH_FMT_D32S8;
				key.samples     = effSamples;

				q4m_cmd_t cmd;
				std::memset( &cmd, 0, sizeof( cmd ) );
				cmd.op                      = static_cast<uint8_t>( Q4M_CMD_DRAW_INDEXED );
				cmd.prim                    = static_cast<uint8_t>( Q4M_PRIM_TRIANGLES );
				cmd.raster                  = Q4M_RASTER_PACK( cull, ccw, false, matPolyOffset );
				cmd.flags                   = indexFlags | geoFlags | static_cast<uint8_t>( Q4M_DRAW_FLAG_UBO_STAGE );
				cmd.dss_key                 = packedDepthDss;
				cmd.u.draw.vb_offset        = vbOff;
				cmd.u.draw.aux_offset       = Q4M_OFFSET_NONE;
				cmd.u.draw.ib_offset        = ibOff;
				cmd.u.draw.count            = static_cast<uint32_t>( tri->numIndexes );
				cmd.u.draw.ubo_draw_offset  = uboDrawOff;
				cmd.u.draw.ubo_stage_offset = uboStageOff;
				cmd.u.draw.tex[0]           = static_cast<uint16_t>( whiteHandle );
				cmd.u.draw.pass_tag         = static_cast<uint32_t>( Q4M_PASS_DEPTH );
				Q4M_EmitDrawCmd( cmd, key );
			}
		}

		if ( matPolyOffset ) {
			Q4M_EmitDepthBias( 0.0f, 0.0f );
		}
	}

	if ( weaponDepthRange ) {
		Q4M_EmitViewport( vpX, vpYGL, vpW, vpH, fbH, 0.0f, 1.0f );
	}
}

static bool Q4M_PlayerVisSurfaceAllowed( const drawSurf_t *surf ) {
	if ( surf == NULL || surf->space == NULL || surf->space->entityDef == NULL
			|| surf->geo == NULL || surf->material == NULL ) {
		return false;
	}
	if ( ( surf->dsFlags & DSF_BSE_EFFECT ) != 0 || surf->geo->numIndexes < 3 ) {
		return false;
	}
	if ( surf->space->weaponDepthHack || surf->space->modelDepthHack != 0.0f ) {
		return false;
	}
	const idMaterial *shader = surf->material;
	if ( !shader->IsDrawn() || shader->Coverage() == MC_TRANSLUCENT ) {
		return false;
	}
	return !shader->IsPortalSky() && !shader->SuppressInSubview()
		&& shader->GetSort() < static_cast<float>( SS_POST_PROCESS ) && !shader->HasGui();
}

static char Q4M_NormPathLower( char c ) {
	if ( c == '\\' ) {
		return '/';
	}
	if ( c >= 'A' && c <= 'Z' ) {
		return static_cast<char>( c - 'A' + 'a' );
	}
	return c;
}

static bool Q4M_NameContainsNoCase( const char *haystack, const char *needle ) {
	if ( haystack == NULL || needle == NULL || needle[ 0 ] == '\0' ) {
		return false;
	}
	for ( const char *h = haystack; *h != '\0'; ++h ) {
		const char *p = h;
		const char *q = needle;
		while ( *p != '\0' && *q != '\0' && Q4M_NormPathLower( *p ) == Q4M_NormPathLower( *q ) ) {
			++p;
			++q;
		}
		if ( *q == '\0' ) {
			return true;
		}
	}
	return false;
}

static bool Q4M_IsTokenSep( char c ) {
	return c == '\0' || c == '/' || c == '\\' || c == '_' || c == '-' || c == '.' || c == ' ';
}

static bool Q4M_NameHasTokenNoCase( const char *name, const char *token ) {
	if ( name == NULL || token == NULL || token[ 0 ] == '\0' ) {
		return false;
	}
	for ( const char *p = name; *p != '\0'; ++p ) {
		if ( p != name && !Q4M_IsTokenSep( p[ -1 ] ) ) {
			continue;
		}
		const char *a = p;
		const char *b = token;
		while ( *a != '\0' && *b != '\0' && Q4M_NormPathLower( *a ) == Q4M_NormPathLower( *b ) ) {
			++a;
			++b;
		}
		if ( *b == '\0' && Q4M_IsTokenSep( *a ) ) {
			return true;
		}
	}
	return false;
}

static bool Q4M_IsBrightGlowStage( const shaderStage_t *stage, const idImage *image ) {
	if ( stage == NULL || image == NULL || stage->lighting != SL_AMBIENT || stage->newStage != NULL ) {
		return false;
	}
	const int texgen = stage->texture.texgen;
	if ( texgen != TG_EXPLICIT && texgen != TG_POT_CORRECTION ) {
		return false;
	}
	const int blendBits = stage->drawStateBits & ( GLS_SRCBLEND_BITS | GLS_DSTBLEND_BITS );
	if ( blendBits != ( GLS_SRCBLEND_ONE | GLS_DSTBLEND_ONE )
			&& blendBits != ( GLS_SRCBLEND_SRC_ALPHA | GLS_DSTBLEND_ONE ) ) {
		return false;
	}
	const char *imgName = image->GetName();
	return Q4M_NameContainsNoCase( imgName, "_bright_glow" )
		|| Q4M_NameContainsNoCase( imgName, "_glow_pm" );
}

static bool Q4M_IsWeaponSurface( const drawSurf_t *surf ) {
	if ( surf == NULL || surf->material == NULL || surf->space == NULL || surf->space->entityDef == NULL ) {
		return false;
	}
	const char *matName = surf->material->GetName();
	const idRenderModel *model = surf->space->entityDef->parms.hModel;
	const char *modelName = ( model != NULL ) ? model->Name() : NULL;
	return Q4M_NameContainsNoCase( matName, "models/weapons/" )
		|| Q4M_NameContainsNoCase( modelName, "models/weapons/" );
}

static bool Q4M_IsQ4MaxPMSkinSurface( const drawSurf_t *surf ) {
	if ( surf == NULL || surf->material == NULL || surf->space == NULL || surf->space->entityDef == NULL ) {
		return false;
	}
	if ( surf->space->entityDef->parms.shaderParms[ SHADERPARM_DIVERSITY ] < 0.5f ) {
		return false;
	}
	const char *matName = surf->material->GetName();
	return Q4M_NameContainsNoCase( matName, "models/pmskins/" )
		|| Q4M_NameContainsNoCase( matName, "helmet_mp_pm" );
}

static bool Q4M_PlayerVisBrightSkinAllowed( const drawSurf_t *surf, bool hasBrightGlow ) {
	if ( !Q4M_PlayerVisSurfaceAllowed( surf ) ) {
		return false;
	}
	if ( Q4M_IsWeaponSurface( surf ) || Q4M_IsQ4MaxPMSkinSurface( surf ) ) {
		return false;
	}
	const char *matName = surf->material->GetName();
	const idRenderModel *model = surf->space->entityDef->parms.hModel;
	const char *modelName = ( model != NULL ) ? model->Name() : NULL;
	if ( hasBrightGlow ) {
		return true;
	}
	static const char *const kNonArmorTokens[] = {
		"eyes", "eye", "eyeball", "eyelash",
		"teeth", "tooth", "mouth", "tongue",
		"hair", "beard", "face", "flesh", "skin"
	};
	for ( size_t i = 0; i < sizeof( kNonArmorTokens ) / sizeof( kNonArmorTokens[ 0 ] ); ++i ) {
		if ( Q4M_NameHasTokenNoCase( matName, kNonArmorTokens[ i ] ) ) {
			return false;
		}
	}
	const bool isHead = Q4M_NameHasTokenNoCase( matName, "head" )
		|| Q4M_NameHasTokenNoCase( matName, "heads" )
		|| Q4M_NameContainsNoCase( modelName, "/heads/" );
	if ( isHead ) {
		static const char *const kArmorHeadTokens[] = {
			"helmet", "armor", "visor", "strogg", "tt", "cyborg", "bright"
		};
		for ( size_t i = 0; i < sizeof( kArmorHeadTokens ) / sizeof( kArmorHeadTokens[ 0 ] ); ++i ) {
			if ( Q4M_NameHasTokenNoCase( matName, kArmorHeadTokens[ i ] ) ) {
				return true;
			}
		}
		return false;
	}
	return true;
}

static bool Q4M_FindBrightSkinStages( const viewDef_t *viewDef, const drawSurf_t *surf,
                                      const shaderStage_t **outMaskStage, idImage **outMaskImage,
                                      idImage **outDiffuseImage, bool *outIsGlowMask ) {
	if ( surf == NULL || surf->material == NULL ) {
		return false;
	}
	const idMaterial *shader = surf->material;
	const float *regs = surf->shaderRegisters;
	const int numStages = shader->GetNumStages();

	const shaderStage_t *glowStage = NULL;
	idImage *glowImg = NULL;
	const shaderStage_t *diffuseStage = NULL;
	idImage *diffuseImg = NULL;
	const shaderStage_t *opaqueStage = NULL;
	idImage *opaqueImg = NULL;

	for ( int s = 0; s < numStages; ++s ) {
		const shaderStage_t *pStage = shader->GetStage( s );
		if ( pStage == NULL || pStage->newStage != NULL ) {
			continue;
		}
		if ( regs != NULL && regs[ pStage->conditionRegister ] == 0.0f ) {
			continue;
		}
		const int texgen = pStage->texture.texgen;
		if ( texgen != TG_EXPLICIT && texgen != TG_POT_CORRECTION ) {
			continue;
		}
		idImage *img = Q4M_ResolveStageImage( viewDef, pStage );
		if ( img == NULL ) {
			continue;
		}
		if ( glowStage == NULL && Q4M_IsBrightGlowStage( pStage, img ) ) {
			glowStage = pStage;
			glowImg = img;
		} else if ( pStage->lighting == SL_DIFFUSE && diffuseStage == NULL ) {
			diffuseStage = pStage;
			diffuseImg = img;
		} else if ( pStage->lighting == SL_AMBIENT && opaqueStage == NULL
				&& ( pStage->drawStateBits & GLS_COLORMASK ) == 0
				&& ( pStage->drawStateBits & ( GLS_SRCBLEND_BITS | GLS_DSTBLEND_BITS ) ) == 0 ) {
			opaqueStage = pStage;
			opaqueImg = img;
		}
	}

	if ( glowStage != NULL ) {
		*outMaskStage = glowStage;
		*outMaskImage = glowImg;
		*outDiffuseImage = ( diffuseImg != NULL ) ? diffuseImg : ( opaqueImg != NULL ? opaqueImg : glowImg );
		*outIsGlowMask = true;
		return true;
	}
	if ( diffuseStage != NULL ) {
		*outMaskStage = diffuseStage;
		*outMaskImage = diffuseImg;
		*outDiffuseImage = diffuseImg;
		*outIsGlowMask = false;
		return true;
	}
	if ( opaqueStage != NULL ) {
		*outMaskStage = opaqueStage;
		*outMaskImage = opaqueImg;
		*outDiffuseImage = opaqueImg;
		*outIsGlowMask = false;
		return true;
	}
	return false;
}

static void Q4M_Draw3DAmbientPass( const viewDef_t *viewDef, int fbW, int fbH, int pass ) {
	if ( viewDef == NULL || viewDef->drawSurfs == NULL || viewDef->numDrawSurfs <= 0 || r_skipAmbient.GetBool() ) {
		return;
	}
	const int vpX = viewDef->viewport.x1;
	const int vpYGL = viewDef->viewport.y1;
	const int vpW = viewDef->viewport.x2 - viewDef->viewport.x1 + 1;
	const int vpH = viewDef->viewport.y2 - viewDef->viewport.y1 + 1;
	if ( vpW <= 0 || vpH <= 0 ) {
		return;
	}

	int processed = viewDef->numDrawSurfs;
	for ( int i = 0; i < viewDef->numDrawSurfs; ++i ) {
		if ( viewDef->drawSurfs[ i ] != NULL && viewDef->drawSurfs[ i ]->material != NULL
				&& viewDef->drawSurfs[ i ]->material->GetSort() >= static_cast<float>( SS_POST_PROCESS ) ) {
			processed = i;
			break;
		}
	}

	int startIdx = 0;
	int endIdx = processed;
	if ( pass == 2 ) {
		if ( processed >= viewDef->numDrawSurfs || r_skipPostProcess.GetBool() ) {
			return;
		}
		startIdx = processed;
		endIdx = viewDef->numDrawSurfs;
	}

	Q4M_EmitViewport( vpX, vpYGL, vpW, vpH, fbH, 0.0f, 1.0f );
	Q4M_EmitDepthBias( 0.0f, 0.0f );

	q4m_segment_t *seg = Q4M_CurrentSegment();
	uint32_t effSamples = ( seg != NULL && seg->samples > 1u ) ? seg->samples : 1u;
	const uint8_t indexFlags = sizeof( glIndex_t ) == 4u ? static_cast<uint8_t>( Q4M_DRAW_FLAG_INDEX_U32 ) : 0u;

	const viewEntity_t *currentSpace = NULL;
	bool weaponDepthRange = false;
	float mvp[16];
	Q4M_FixupClipSpaceZ( mvp, viewDef->projectionMatrix );

	for ( int surfIdx = startIdx; surfIdx < endIdx; ++surfIdx ) {
		const drawSurf_t *drawSurf = viewDef->drawSurfs[ surfIdx ];
		if ( drawSurf == NULL || drawSurf->geo == NULL || drawSurf->material == NULL || drawSurf->space == NULL ) {
			continue;
		}
		const idMaterial *shader = drawSurf->material;
		if ( !shader->HasAmbient() || shader->IsPortalSky() || shader->SuppressInSubview() ) {
			continue;
		}
		const float sortVal = shader->GetSort();
		const bool isDecal = ( drawSurf->decalColorCache != NULL )
			|| ( sortVal >= static_cast<float>( SS_DECAL ) && sortVal < static_cast<float>( SS_FAR ) );
		bool inPass = false;
		if ( pass == 0 ) {
			inPass = isDecal ? !r_skipDecals.GetBool() : ( sortVal < static_cast<float>( SS_MEDIUM ) );
		} else if ( pass == 1 ) {
			inPass = !isDecal && sortVal >= static_cast<float>( SS_MEDIUM )
				&& sortVal < static_cast<float>( SS_POST_PROCESS );
		} else {
			inPass = sortVal >= static_cast<float>( SS_POST_PROCESS );
		}
		if ( !inPass ) {
			continue;
		}
		const srfTriangles_t *tri = drawSurf->geo;
		if ( tri->numIndexes < 3 ) {
			continue;
		}

		uint32_t vbOff = 0u, ibOff = 0u;
		uint8_t geoFlags = 0u;
		bool geoBound = false;
		bool scissorEmitted = false;
		const float *regs = drawSurf->shaderRegisters;
		const int numStages = shader->GetNumStages();
		const q4m_cull_t cull = Q4M_ResolveCull( shader->GetCullType(), viewDef->isMirror );
		const bool ccw = !Q4M_SurfaceMirrored( drawSurf );
		const bool matPolyOffset = shader->TestMaterialFlag( MF_POLYGONOFFSET );
		bool matBiasSet = false;

		for ( int s = 0; s < numStages; ++s ) {
			const shaderStage_t *pStage = shader->GetStage( s );
			if ( pStage == NULL || pStage->lighting != SL_AMBIENT ) {
				continue;
			}
			if ( regs != NULL && regs[ pStage->conditionRegister ] == 0.0f ) {
				continue;
			}
			const int blendBits = pStage->drawStateBits & ( GLS_SRCBLEND_BITS | GLS_DSTBLEND_BITS );
			if ( blendBits == ( GLS_SRCBLEND_ZERO | GLS_DSTBLEND_ONE ) ) {
				continue;
			}
			if ( pStage->texture.dynamic == DI_REFLECTION_RENDER
					|| pStage->texture.dynamic == DI_REFRACTION_RENDER ) {
				continue;
			}
			if ( pStage->newStage != NULL ) {
				if ( r_skipNewAmbient.GetBool() && sortVal < static_cast<float>( SS_POST_PROCESS ) ) {
					continue;
				}
				const bool wantsCurRender = Q4M_StageUsesCurrentRender( pStage );
				const bool wantsCurDepth = Q4M_StageUsesCurrentDepth( pStage )
					|| ( R_HeatHazeDepthRejectCaptures() && Q4M_Programs_StageWantsHeatHazeDepth( pStage ) );
				const uint32_t segBefore = s_cmdList.seg_count;
				if ( wantsCurRender && !backEnd.currentRenderCopied ) {
					int subX = -1, subY = -1, subW = 0, subH = 0;
					if ( Q4M_Programs_StageIsHeatHaze( pStage )
							&& Q4M_ComputeHeatHazeCaptureRect( viewDef, surfIdx, endIdx, pass, subX, subY, subW, subH ) ) {
						Q4M_CaptureCurrentRender( viewDef, subX, subY, subW, subH );
					} else {
						Q4M_CaptureCurrentRender( viewDef );
					}
				}
				if ( wantsCurDepth && !backEnd.currentDepthCopied ) {
					Q4M_CaptureCurrentDepth( viewDef );
				}
				if ( s_cmdList.seg_count != segBefore ) {
					Q4M_EmitViewport( vpX, vpYGL, vpW, vpH, fbH, 0.0f, weaponDepthRange ? 0.5f : 1.0f );
					Q4M_EmitDepthBias( 0.0f, 0.0f );
					scissorEmitted = false;
					matBiasSet = false;
					seg = Q4M_CurrentSegment();
					effSamples = ( seg != NULL && seg->samples > 1u ) ? seg->samples : 1u;
				}
				if ( !geoBound ) {
					if ( !Q4M_BindTriGeometry( tri, vbOff, ibOff, geoFlags ) ) {
						break;
					}
					geoBound = true;
				}
				if ( !scissorEmitted ) {
					Q4M_EmitSurfScissor( viewDef, drawSurf, fbW, fbH );
					scissorEmitted = true;
				}
				if ( drawSurf->space != currentSpace ) {
					currentSpace = drawSurf->space;
					Q4M_BuildSurfMVP( viewDef, drawSurf, mvp );
					const bool wantWeapon = drawSurf->space->weaponDepthHack;
					if ( wantWeapon != weaponDepthRange ) {
						weaponDepthRange = wantWeapon;
						Q4M_EmitViewport( vpX, vpYGL, vpW, vpH, fbH, 0.0f, wantWeapon ? 0.5f : 1.0f );
					}
				}
				if ( matPolyOffset && !matBiasSet ) {
					Q4M_EmitDepthBias( r_offsetUnits.GetFloat() * shader->GetPolygonOffset(), r_offsetFactor.GetFloat() );
					matBiasSet = true;
				}
				const bool stPolyOffset = ( pStage->privatePolygonOffset != 0.0f );
				if ( stPolyOffset ) {
					Q4M_EmitDepthBias( r_offsetUnits.GetFloat() * pStage->privatePolygonOffset, r_offsetFactor.GetFloat() );
				}
				Q4M_Programs_DrawStage( viewDef, drawSurf, pStage, s, mvp, vbOff, ibOff, geoFlags,
					true, cull, ccw, matPolyOffset || stPolyOffset, fbW, fbH );
				if ( stPolyOffset ) {
					if ( matPolyOffset ) {
						Q4M_EmitDepthBias( r_offsetUnits.GetFloat() * shader->GetPolygonOffset(), r_offsetFactor.GetFloat() );
					} else {
						Q4M_EmitDepthBias( 0.0f, 0.0f );
					}
				}
				continue;
			}

			const int texgen = pStage->texture.texgen;
			const bool skyStage = ( texgen == TG_SKYBOX_CUBE || texgen == TG_WOBBLESKY_CUBE );
			const bool cubeStage = skyStage || texgen == TG_DIFFUSE_CUBE;
			const bool reflectStage = ( texgen == TG_REFLECT_CUBE );
			const bool screenStage = ( texgen == TG_SCREEN || texgen == TG_SCREEN2 );
			const bool glassWarpStage = ( texgen == TG_GLASSWARP );
			const bool explicitStage = ( texgen == TG_EXPLICIT || texgen == TG_POT_CORRECTION );
			if ( !explicitStage && !cubeStage && !reflectStage && !screenStage && !glassWarpStage ) {
				continue;
			}
			if ( skyStage && drawSurf->dynamicTexCoords == NULL ) {
				continue;
			}

			float color[4] = { 1.0f, 1.0f, 1.0f, 1.0f };
			if ( regs != NULL ) {
				color[0] = idMath::ClampFloat( 0.0f, 1.0f, regs[ pStage->color.registers[0] ] );
				color[1] = idMath::ClampFloat( 0.0f, 1.0f, regs[ pStage->color.registers[1] ] );
				color[2] = idMath::ClampFloat( 0.0f, 1.0f, regs[ pStage->color.registers[2] ] );
				color[3] = idMath::ClampFloat( 0.0f, 1.0f, regs[ pStage->color.registers[3] ] );
			}
			if ( color[0] <= 0.0f && color[1] <= 0.0f && color[2] <= 0.0f
					&& blendBits == ( GLS_SRCBLEND_ONE | GLS_DSTBLEND_ONE ) ) {
				continue;
			}
			if ( color[3] <= 0.0f
					&& blendBits == ( GLS_SRCBLEND_SRC_ALPHA | GLS_DSTBLEND_ONE_MINUS_SRC_ALPHA ) ) {
				continue;
			}

			const bool wantsCurrentRender = Q4M_StageUsesCurrentRender( pStage ) || glassWarpStage;
			const bool wantsCurrentDepth = Q4M_StageUsesCurrentDepth( pStage );
			bool softParticle = !viewDef->obliqueNearPlane && drawSurf->decalColorCache == NULL
				&& Q4M_SoftParticleStageSupported( drawSurf, pStage );
			const uint32_t segBeforeCapture = s_cmdList.seg_count;
			if ( wantsCurrentRender && !backEnd.currentRenderCopied ) {
				Q4M_CaptureCurrentRender( viewDef );
			}
			if ( ( wantsCurrentDepth || softParticle ) && !backEnd.currentDepthCopied ) {
				Q4M_CaptureCurrentDepth( viewDef );
			}
			if ( s_cmdList.seg_count != segBeforeCapture ) {
				Q4M_EmitViewport( vpX, vpYGL, vpW, vpH, fbH, 0.0f, weaponDepthRange ? 0.5f : 1.0f );
				Q4M_EmitDepthBias( 0.0f, 0.0f );
				scissorEmitted = false;
				matBiasSet = false;
				seg = Q4M_CurrentSegment();
				effSamples = ( seg != NULL && seg->samples > 1u ) ? seg->samples : 1u;
			}
			unsigned int softDepthHandle = 0u;
			if ( softParticle ) {
				if ( backEnd.currentDepthCopied && globalImages != NULL
						&& globalImages->currentDepthImage != NULL
						&& globalImages->currentDepthImage->IsLoaded() ) {
					const unsigned int dh = globalImages->currentDepthImage->GetDeviceHandle();
					if ( Q4M_Image_IsAllocated( dh ) ) {
						softDepthHandle = dh;
					}
				}
				if ( softDepthHandle == 0u ) {
					softParticle = false;
				}
			}

			idImage *stageImage = Q4M_ResolveStageImage( viewDef, pStage );
			if ( stageImage == NULL ) {
				continue;
			}
			if ( !r_skipPlayerVisibilityEffects.GetBool()
					&& drawSurf->space->entityDef != NULL
					&& drawSurf->space->entityDef->parms.brightSkinColor[ 3 ] > 0.0f
					&& Q4M_IsBrightGlowStage( pStage, stageImage )
					&& Q4M_PlayerVisBrightSkinAllowed( drawSurf, true ) ) {
				continue;
			}
			if ( !stageImage->IsLoaded() ) {
				stageImage->ActuallyLoadImage( true );
			}
			if ( !stageImage->IsLoaded() ) {
				if ( globalImages != NULL && globalImages->defaultImage != NULL && globalImages->defaultImage->IsLoaded() ) {
					stageImage = globalImages->defaultImage;
				} else {
					continue;
				}
			}
			if ( ( cubeStage || reflectStage ) && stageImage->GetOpts().textureType != TT_CUBIC ) {
				continue;
			}
			const unsigned int texHandle = stageImage->GetDeviceHandle();
			if ( !Q4M_Image_IsAllocated( texHandle ) ) {
				s_cmdList.validation_errors++;
				continue;
			}

			if ( !geoBound ) {
				if ( !Q4M_BindTriGeometry( tri, vbOff, ibOff, geoFlags ) ) {
					break;
				}
				geoBound = true;
			}
			if ( !scissorEmitted ) {
				Q4M_EmitSurfScissor( viewDef, drawSurf, fbW, fbH );
				scissorEmitted = true;
			}
			if ( drawSurf->space != currentSpace ) {
				currentSpace = drawSurf->space;
				Q4M_BuildSurfMVP( viewDef, drawSurf, mvp );
				const bool wantWeapon = drawSurf->space->weaponDepthHack;
				if ( wantWeapon != weaponDepthRange ) {
					weaponDepthRange = wantWeapon;
					Q4M_EmitViewport( vpX, vpYGL, vpW, vpH, fbH, 0.0f, wantWeapon ? 0.5f : 1.0f );
				}
			}
			if ( matPolyOffset && !matBiasSet ) {
				Q4M_EmitDepthBias( r_offsetUnits.GetFloat() * shader->GetPolygonOffset(), r_offsetFactor.GetFloat() );
				matBiasSet = true;
			}

			const bool stPolyOffset = ( pStage->privatePolygonOffset != 0.0f );
			if ( stPolyOffset ) {
				Q4M_EmitDepthBias( r_offsetUnits.GetFloat() * pStage->privatePolygonOffset, r_offsetFactor.GetFloat() );
			}

			uint32_t auxOff = Q4M_OFFSET_NONE;
			bool hasAuxColor = false;
			bool hasAuxSkyDir = false;
			if ( skyStage ) {
				const void *dirData = vertexCache.Position( drawSurf->dynamicTexCoords );
				if ( dirData == NULL ) {
					if ( stPolyOffset ) {
						Q4M_EmitDepthBias( matPolyOffset ? r_offsetUnits.GetFloat() * shader->GetPolygonOffset() : 0.0f,
							matPolyOffset ? r_offsetFactor.GetFloat() : 0.0f );
					}
					continue;
				}
				const size_t dirBytes = static_cast<size_t>( tri->numVerts ) * sizeof( idVec3 );
				void *dirDst = Q4M_Backend_AllocDynamic( dirBytes, 16u, &auxOff );
				if ( dirDst == NULL ) {
					if ( stPolyOffset ) {
						Q4M_EmitDepthBias( matPolyOffset ? r_offsetUnits.GetFloat() * shader->GetPolygonOffset() : 0.0f,
							matPolyOffset ? r_offsetFactor.GetFloat() : 0.0f );
					}
					continue;
				}
				std::memcpy( dirDst, dirData, dirBytes );
				hasAuxSkyDir = true;
			} else if ( !cubeStage && !reflectStage && !screenStage
					&& drawSurf->decalColorCache != NULL
					&& s < drawSurf->decalColorStageCount
					&& drawSurf->decalColorStride >= tri->numVerts * 4
					&& pStage->vertexColor != SVC_IGNORE ) {
				const byte *colorData = static_cast<const byte *>( vertexCache.Position( drawSurf->decalColorCache ) );
				if ( colorData != NULL ) {
					const size_t cBytes = static_cast<size_t>( tri->numVerts ) * 4u;
					void *cDst = Q4M_Backend_AllocDynamic( cBytes, 4u, &auxOff );
					if ( cDst != NULL ) {
						std::memcpy( cDst, colorData + drawSurf->decalColorOffset + s * drawSurf->decalColorStride, cBytes );
						hasAuxColor = true;
					}
				}
			}

			q4m_blend_t blend = q4m_state_blend_from_gls( pStage->drawStateBits, false );
			if ( blend == Q4M_BLEND_UNKNOWN ) {
				Q4M_CmdList_RecordUnknownBlend( pStage->drawStateBits );
				blend = Q4M_BLEND_ALPHA;
			}
			uint8_t cmask = q4m_state_color_mask_from_gls( pStage->drawStateBits );
			if ( cmask == 0u ) {
				if ( stPolyOffset ) {
					Q4M_EmitDepthBias( matPolyOffset ? r_offsetUnits.GetFloat() * shader->GetPolygonOffset() : 0.0f,
						matPolyOffset ? r_offsetFactor.GetFloat() : 0.0f );
				}
				continue;
			}

			const q4m_dss_key_t dss = q4m_state_dss_from_gls( pStage->drawStateBits, s_activeTarget.hasDepth != 0u, false );
			const bool useGuiPipeline = !softParticle && ( hasAuxColor
				|| ( explicitStage && ( blend > Q4M_BLEND_PREMUL || cmask != 0xFu ) ) );

			Q4MDraw drawData;
			std::memset( &drawData, 0, sizeof( drawData ) );
			std::memcpy( &drawData.mvp, mvp, sizeof( mvp ) );

			uint32_t uboDrawOff = 0u;
			uint32_t uboStageOff = Q4M_OFFSET_NONE;
			q4m_pso_key_t key;
			std::memset( &key, 0, sizeof( key ) );
			key.colorFormat = s_activeTarget.colorFormat;
			key.depthFormat = s_activeTarget.hasDepth ? Q4M_DEPTH_FMT_D32S8 : Q4M_DEPTH_FMT_NONE;
			key.samples     = effSamples;
			key.colorMask   = cmask;

			uint8_t drawFlags = indexFlags | geoFlags;
			unsigned int glassScratchHandle = 0u;
			if ( glassWarpStage ) {
				idImage *scratchImg = globalImages != NULL ? globalImages->scratchImage2 : NULL;
				if ( scratchImg != NULL && !scratchImg->IsLoaded() ) {
					scratchImg->ActuallyLoadImage( true );
				}
				if ( scratchImg != NULL && scratchImg->IsLoaded() && Q4M_Image_IsAllocated( scratchImg->GetDeviceHandle() ) ) {
					glassScratchHandle = scratchImg->GetDeviceHandle();
				} else if ( globalImages != NULL && globalImages->currentRenderImage != NULL
						&& globalImages->currentRenderImage->IsLoaded()
						&& Q4M_Image_IsAllocated( globalImages->currentRenderImage->GetDeviceHandle() ) ) {
					glassScratchHandle = globalImages->currentRenderImage->GetDeviceHandle();
				} else if ( globalImages != NULL && globalImages->whiteImage != NULL ) {
					if ( !globalImages->whiteImage->IsLoaded() ) {
						globalImages->whiteImage->ActuallyLoadImage( true );
					}
					if ( globalImages->whiteImage->IsLoaded() ) {
						glassScratchHandle = globalImages->whiteImage->GetDeviceHandle();
					}
				}
				if ( glassScratchHandle == 0u ) {
					if ( stPolyOffset ) {
						Q4M_EmitDepthBias( matPolyOffset ? r_offsetUnits.GetFloat() * shader->GetPolygonOffset() : 0.0f,
							matPolyOffset ? r_offsetFactor.GetFloat() : 0.0f );
					}
					continue;
				}
				Q4M_FillTexMatrix( pStage, regs, false, drawData );
				drawData.d.z = ( pStage->hasAlphaTest && regs != NULL ) ? regs[ pStage->alphaTestRegister ] : 0.0f;

				key.vs          = Q4M_VS_GLASSWARP;
				key.fs          = Q4M_FS_GLASSWARP;
				key.layout      = Q4M_LAYOUT_DRAWVERT;
				key.alphaTest   = Q4M_AlphaTestMode( pStage );
				if ( key.alphaTest > Q4M_AT_GREATER ) key.alphaTest = Q4M_AT_GREATER;
				key.blend       = Q4M_BLEND_OPAQUE;
				key.colorMask   = 0xFu;
				key.depthFormat = Q4M_DEPTH_FMT_D32S8;
			} else if ( softParticle ) {
				drawData.a.x = color[0]; drawData.a.y = color[1]; drawData.a.z = color[2]; drawData.a.w = color[3];
				Q4M_FillTexMatrix( pStage, regs, Q4M_Image_GetSampleFlipY( texHandle ), drawData );

				Q4MStage stData;
				std::memset( &stData, 0, sizeof( stData ) );
				const float depthW = static_cast<float>( Max( 1, globalImages->currentDepthImage->GetUploadWidth() ) );
				const float depthH = static_cast<float>( Max( 1, globalImages->currentDepthImage->GetUploadHeight() ) );
				stData.screenParams.x = static_cast<float>( vpX );
				stData.screenParams.y = static_cast<float>( fbH - vpYGL - vpH );
				stData.screenParams.z = 1.0f / depthW;
				stData.screenParams.w = 1.0f / depthH;
				stData.stageParams.x = viewDef->projectionMatrix[ 10 ];
				stData.stageParams.y = viewDef->projectionMatrix[ 14 ];
				stData.stageParams.z = Max( 1.0f, r_softParticleFadeDistance.GetFloat() );
				stData.stageParams.w = ( blend == Q4M_BLEND_ADD ) ? 1.0f : 0.0f;

				void *sDst = Q4M_Backend_AllocDynamic( sizeof( Q4MStage ), 16u, &uboStageOff );
				if ( sDst == NULL ) {
					if ( stPolyOffset ) {
						Q4M_EmitDepthBias( matPolyOffset ? r_offsetUnits.GetFloat() * shader->GetPolygonOffset() : 0.0f,
							matPolyOffset ? r_offsetFactor.GetFloat() : 0.0f );
					}
					continue;
				}
				std::memcpy( sDst, &stData, sizeof( Q4MStage ) );
				drawFlags |= static_cast<uint8_t>( Q4M_DRAW_FLAG_UBO_STAGE );

				key.vs          = Q4M_VS_GUI;
				key.fs          = Q4M_FS_SOFT_PARTICLE;
				key.layout      = Q4M_LAYOUT_DRAWVERT;
				key.alphaTest   = Q4M_AT_OFF;
				key.vertexColor = Q4M_VertexColorMode( pStage->vertexColor );
				key.blend       = ( blend == Q4M_BLEND_ADD ) ? Q4M_BLEND_ADD : Q4M_BLEND_ALPHA;
				key.colorMask   = ( cmask == 0x7u ) ? 0x7u : 0xFu;
				key.depthFormat = Q4M_DEPTH_FMT_D32S8;
			} else if ( useGuiPipeline ) {
				if ( hasAuxColor ) {
					drawData.a.x = 1.0f; drawData.a.y = 1.0f; drawData.a.z = 1.0f; drawData.a.w = 1.0f;
					drawFlags |= static_cast<uint8_t>( Q4M_DRAW_FLAG_HAS_AUX );
				} else {
					drawData.a.x = color[0]; drawData.a.y = color[1]; drawData.a.z = color[2]; drawData.a.w = color[3];
				}
				Q4M_FillTexMatrix( pStage, regs, Q4M_Image_GetSampleFlipY( texHandle ), drawData );
				drawData.d.z = ( pStage->hasAlphaTest && regs != NULL ) ? regs[ pStage->alphaTestRegister ] : 0.0f;

				key.vs          = Q4M_VS_GUI;
				key.fs          = Q4M_FS_GUI;
				key.layout      = hasAuxColor ? Q4M_LAYOUT_DRAWVERT_GUI_COLOR : Q4M_LAYOUT_DRAWVERT;
				key.alphaTest   = Q4M_AlphaTestMode( pStage );
				key.vertexColor = Q4M_VertexColorMode( pStage->vertexColor );
				key.blend       = static_cast<uint32_t>( blend );
				if ( hasAuxColor && key.alphaTest > Q4M_AT_GREATER ) key.alphaTest = Q4M_AT_GREATER;
				if ( key.colorMask != 0xFu && !q4m_variants_contains_any( key ) ) {
					key.colorMask = 0xFu;
				}
			} else {
				Q4MStage stData;
				std::memset( &stData, 0, sizeof( stData ) );
				const bool flipY = ( !cubeStage && !reflectStage ) && Q4M_Image_GetSampleFlipY( texHandle );
				Q4M_FillStageTexMatrix( pStage, regs, flipY, stData );
				stData.stageColor.x = color[0];
				stData.stageColor.y = color[1];
				stData.stageColor.z = color[2];
				stData.stageColor.w = color[3];
				stData.stageParams.x = ( pStage->hasAlphaTest && regs != NULL ) ? regs[ pStage->alphaTestRegister ] : 0.0f;
				if ( reflectStage ) {
					idVec3 localEye;
					R_GlobalPointToLocal( drawSurf->space->modelMatrix, viewDef->renderView.vieworg, localEye );
					stData.texgenOrigin.x = localEye.x;
					stData.texgenOrigin.y = localEye.y;
					stData.texgenOrigin.z = localEye.z;
					stData.texgenOrigin.w = 1.0f;
				}

				void *sDst = Q4M_Backend_AllocDynamic( sizeof( Q4MStage ), 16u, &uboStageOff );
				if ( sDst == NULL ) {
					if ( stPolyOffset ) {
						Q4M_EmitDepthBias( matPolyOffset ? r_offsetUnits.GetFloat() * shader->GetPolygonOffset() : 0.0f,
							matPolyOffset ? r_offsetFactor.GetFloat() : 0.0f );
					}
					continue;
				}
				std::memcpy( sDst, &stData, sizeof( Q4MStage ) );
				drawFlags |= static_cast<uint8_t>( Q4M_DRAW_FLAG_UBO_STAGE );
				if ( hasAuxSkyDir ) {
					drawFlags |= static_cast<uint8_t>( Q4M_DRAW_FLAG_HAS_AUX );
				}

				key.vs          = Q4M_VS_STAGE;
				key.fs          = Q4M_FS_STAGE;
				key.layout      = Q4M_LAYOUT_DRAWVERT;
				key.alphaTest   = Q4M_AlphaTestMode( pStage );
				key.vertexColor = Q4M_VertexColorMode( pStage->vertexColor );
				key.blend       = static_cast<uint32_t>( blend );
				key.colorMask   = 0xFu;
				if ( screenStage ) {
					key.texgen = Q4M_TEXGEN_SCREEN;
					if ( key.alphaTest > Q4M_AT_GREATER ) key.alphaTest = Q4M_AT_GREATER;
					if ( key.blend > Q4M_BLEND_ADD ) key.blend = Q4M_BLEND_ALPHA;
				} else if ( reflectStage ) {
					key.texgen = Q4M_TEXGEN_REFLECT_CUBE;
					key.cube = 1u;
					if ( key.vertexColor == Q4M_VC_INVERSE ) key.vertexColor = Q4M_VC_MODULATE;
					if ( key.alphaTest > Q4M_AT_GREATER ) key.alphaTest = Q4M_AT_GREATER;
					if ( key.blend > Q4M_BLEND_ADD ) key.blend = Q4M_BLEND_ALPHA;
				} else if ( texgen == TG_SKYBOX_CUBE ) {
					key.texgen = Q4M_TEXGEN_SKYBOX;
					key.cube = 1u;
					key.layout = Q4M_LAYOUT_DRAWVERT_SKYDIR;
					key.vertexColor = Q4M_VC_NONE;
					key.alphaTest = Q4M_AT_OFF;
					key.blend = Q4M_BLEND_OPAQUE;
				} else if ( texgen == TG_WOBBLESKY_CUBE ) {
					key.texgen = Q4M_TEXGEN_WOBBLESKY;
					key.cube = 1u;
					key.layout = Q4M_LAYOUT_DRAWVERT_SKYDIR;
					key.vertexColor = Q4M_VC_NONE;
					key.alphaTest = Q4M_AT_OFF;
					key.blend = Q4M_BLEND_OPAQUE;
				} else if ( texgen == TG_DIFFUSE_CUBE ) {
					key.texgen = Q4M_TEXGEN_DIFFUSE_CUBE;
					key.cube = 1u;
					if ( key.vertexColor == Q4M_VC_INVERSE ) key.vertexColor = Q4M_VC_MODULATE;
					key.alphaTest = Q4M_AT_OFF;
					key.blend = ( key.blend == Q4M_BLEND_ADD ) ? Q4M_BLEND_ADD : Q4M_BLEND_OPAQUE;
				} else {
					key.texgen = Q4M_TEXGEN_EXPLICIT;
				}
			}

			void *dDst = Q4M_Backend_AllocDynamic( sizeof( Q4MDraw ), 16u, &uboDrawOff );
			if ( dDst != NULL ) {
				std::memcpy( dDst, &drawData, sizeof( Q4MDraw ) );

				q4m_cmd_t cmd;
				std::memset( &cmd, 0, sizeof( cmd ) );
				cmd.op                      = static_cast<uint8_t>( Q4M_CMD_DRAW_INDEXED );
				cmd.prim                    = static_cast<uint8_t>( Q4M_PRIM_TRIANGLES );
				cmd.raster                  = Q4M_RASTER_PACK( cull, ccw, false, matPolyOffset || stPolyOffset );
				cmd.flags                   = drawFlags;
				cmd.dss_key                 = q4m_dss_key_pack( dss );
				cmd.u.draw.vb_offset        = vbOff;
				cmd.u.draw.aux_offset       = auxOff;
				cmd.u.draw.ib_offset        = ibOff;
				cmd.u.draw.count            = static_cast<uint32_t>( tri->numIndexes );
				cmd.u.draw.ubo_draw_offset  = uboDrawOff;
				cmd.u.draw.ubo_stage_offset = uboStageOff;
				if ( glassWarpStage ) {
					cmd.u.draw.tex[0] = static_cast<uint16_t>( texHandle );
					cmd.u.draw.tex[1] = static_cast<uint16_t>( glassScratchHandle );
					cmd.u.draw.pass_tag = static_cast<uint32_t>( Q4M_PASS_MATERIAL );
				} else if ( softParticle ) {
					cmd.u.draw.tex[0] = static_cast<uint16_t>( texHandle );
					cmd.u.draw.tex[1] = static_cast<uint16_t>( softDepthHandle );
					cmd.u.draw.pass_tag = static_cast<uint32_t>( Q4M_PASS_SOFT_PARTICLE );
				} else if ( key.cube != 0u ) {
					cmd.u.draw.tex[1] = static_cast<uint16_t>( texHandle );
					cmd.u.draw.pass_tag = static_cast<uint32_t>( Q4M_PASS_AMBIENT );
				} else {
					cmd.u.draw.tex[0] = static_cast<uint16_t>( texHandle );
					cmd.u.draw.pass_tag = static_cast<uint32_t>( Q4M_PASS_AMBIENT );
				}
				Q4M_EmitDrawCmd( cmd, key );
			}

			if ( stPolyOffset ) {
				if ( matPolyOffset ) {
					Q4M_EmitDepthBias( r_offsetUnits.GetFloat() * shader->GetPolygonOffset(), r_offsetFactor.GetFloat() );
				} else {
					Q4M_EmitDepthBias( 0.0f, 0.0f );
				}
			}
		}

		if ( matBiasSet ) {
			Q4M_EmitDepthBias( 0.0f, 0.0f );
		}
	}

	if ( weaponDepthRange ) {
		Q4M_EmitViewport( vpX, vpYGL, vpW, vpH, fbH, 0.0f, 1.0f );
	}
}

static const uint16_t Q4M_OUTLINE_STENCIL_REF = 1u;
static const float Q4M_PLAYER_OUTLINE_MIN_WIDTH = 0.5f;
static const float Q4M_PLAYER_OUTLINE_MAX_WIDTH = 6.0f;

static bool Q4M_PlayerVisHasOutline( const renderEntity_t &ent ) {
	return ent.outlineColor[ 3 ] > 0.0f && ent.outlineWidth > 0.0f;
}

static bool Q4M_PlayerVisIsSeeThrough( const renderEntity_t &ent ) {
	return ( ent.outlineFlags & ( REF_OUTLINE_NODEPTH | REF_OUTLINE_THROUGH_WORLD ) ) != 0;
}

static void Q4M_DrawPlayerVisOutlineDraw( const viewDef_t *viewDef, const drawSurf_t *surf,
                                          int vpW, int vpH, uint32_t effSamples, uint8_t indexFlags,
                                          const float color[ 4 ], float width, bool distFade, q4m_cull_t cull,
                                          q4m_pso_key_t key, uint32_t packedDss, uint16_t stencilRef ) {
	uint32_t vbOff = 0u, ibOff = 0u;
	uint8_t geoFlags = 0u;
	if ( !Q4M_BindTriGeometry( surf->geo, vbOff, ibOff, geoFlags ) ) {
		return;
	}
	float mvp[ 16 ];
	Q4M_BuildSurfMVP( viewDef, surf, mvp );

	Q4MDraw drawData;
	std::memset( &drawData, 0, sizeof( drawData ) );
	std::memcpy( &drawData.mvp, mvp, sizeof( mvp ) );
	drawData.a.x = color[ 0 ];
	drawData.a.y = color[ 1 ];
	drawData.a.z = color[ 2 ];
	drawData.a.w = color[ 3 ];
	drawData.b.x = width;
	drawData.b.y = 2.0f / static_cast<float>( Max( 1, vpW ) );
	drawData.b.z = 2.0f / static_cast<float>( Max( 1, vpH ) );
	drawData.b.w = distFade ? 1.0f : 0.0f;

	uint32_t uboOff = 0u;
	void *uboDst = Q4M_Backend_AllocDynamic( sizeof( Q4MDraw ), 16u, &uboOff );
	if ( uboDst == NULL ) {
		s_cmdList.validation_errors++;
		return;
	}
	std::memcpy( uboDst, &drawData, sizeof( Q4MDraw ) );

	key.colorFormat = s_activeTarget.colorFormat;
	key.depthFormat = Q4M_DEPTH_FMT_D32S8;
	key.samples     = effSamples;

	const bool ccw = !Q4M_SurfaceMirrored( surf );
	q4m_cmd_t cmd;
	std::memset( &cmd, 0, sizeof( cmd ) );
	cmd.op                      = static_cast<uint8_t>( Q4M_CMD_DRAW_INDEXED );
	cmd.prim                    = static_cast<uint8_t>( Q4M_PRIM_TRIANGLES );
	cmd.raster                  = Q4M_RASTER_PACK( cull, ccw, false, false );
	cmd.flags                   = indexFlags | geoFlags;
	cmd.dss_key                 = packedDss;
	cmd.u.draw.vb_offset        = vbOff;
	cmd.u.draw.aux_offset       = Q4M_OFFSET_NONE;
	cmd.u.draw.ib_offset        = ibOff;
	cmd.u.draw.count            = static_cast<uint32_t>( surf->geo->numIndexes );
	cmd.u.draw.ubo_draw_offset  = uboOff;
	cmd.u.draw.ubo_stage_offset = Q4M_OFFSET_NONE;
	cmd.u.draw.stencil_ref      = stencilRef;
	cmd.u.draw.pass_tag         = static_cast<uint32_t>( Q4M_PASS_PLAYER_VIS );
	Q4M_EmitDrawCmd( cmd, key );
}

static void Q4M_MaskPlayerVisOutlines( const viewDef_t *viewDef, drawSurf_t *const *surfs, int count,
                                       int vpW, int vpH, uint32_t effSamples, uint8_t indexFlags,
                                       bool seeThroughOnly, const q4m_pso_key_t &key, uint32_t packedDss ) {
	static const float kZeroColor[ 4 ] = { 0.0f, 0.0f, 0.0f, 0.0f };
	for ( int i = 0; i < count; ++i ) {
		const drawSurf_t *surf = surfs[ i ];
		if ( !Q4M_PlayerVisSurfaceAllowed( surf ) ) {
			continue;
		}
		const renderEntity_t &ent = surf->space->entityDef->parms;
		if ( !Q4M_PlayerVisHasOutline( ent ) || ( seeThroughOnly && !Q4M_PlayerVisIsSeeThrough( ent ) ) ) {
			continue;
		}
		Q4M_DrawPlayerVisOutlineDraw( viewDef, surf, vpW, vpH, effSamples, indexFlags,
			kZeroColor, 0.0f, false, Q4M_CULL_NONE, key, packedDss, Q4M_OUTLINE_STENCIL_REF );
	}
}

static void Q4M_DrawPlayerVisOutlineShells( const viewDef_t *viewDef, drawSurf_t *const *surfs, int count,
                                            int vpW, int vpH, uint32_t effSamples, uint8_t indexFlags,
                                            bool seeThrough, float alphaScale,
                                            const q4m_pso_key_t &key, uint32_t packedDss ) {
	for ( int i = 0; i < count; ++i ) {
		const drawSurf_t *surf = surfs[ i ];
		if ( !Q4M_PlayerVisSurfaceAllowed( surf ) ) {
			continue;
		}
		const renderEntity_t &ent = surf->space->entityDef->parms;
		if ( !Q4M_PlayerVisHasOutline( ent ) || Q4M_PlayerVisIsSeeThrough( ent ) != seeThrough ) {
			continue;
		}
		const float color[ 4 ] = { ent.outlineColor[ 0 ], ent.outlineColor[ 1 ], ent.outlineColor[ 2 ],
			idMath::ClampFloat( 0.0f, 1.0f, ent.outlineColor[ 3 ] * alphaScale ) };
		if ( color[ 3 ] <= 0.001f ) {
			continue;
		}
		const float width = idMath::ClampFloat(
			Q4M_PLAYER_OUTLINE_MIN_WIDTH, Q4M_PLAYER_OUTLINE_MAX_WIDTH, ent.outlineWidth );
		Q4M_DrawPlayerVisOutlineDraw( viewDef, surf, vpW, vpH, effSamples, indexFlags,
			color, width, ( ent.outlineFlags & REF_OUTLINE_DIST_FADE ) != 0, Q4M_CULL_NONE, key,
			packedDss, Q4M_OUTLINE_STENCIL_REF );
	}
}

static void Q4M_DrawPlayerVisOutlines( const viewDef_t *viewDef, int processed,
                                       int fbW, int fbH, int vpW, int vpH,
                                       uint32_t effSamples, uint8_t indexFlags,
                                       bool depthTested, bool seeThrough ) {
	idScreenRect clearRect = viewDef->scissor;
	if ( clearRect.IsEmpty() ) {
		clearRect.x1 = 0;
		clearRect.y1 = 0;
		clearRect.x2 = vpW - 1;
		clearRect.y2 = vpH - 1;
	}
	Q4M_EmitStencilClearQuad( viewDef, clearRect, fbW, fbH, 128u, 0u );
	Q4M_EmitRectScissor( viewDef, viewDef->scissor, fbW, fbH );

	q4m_pso_key_t maskKey;
	std::memset( &maskKey, 0, sizeof( maskKey ) );
	maskKey.vs        = Q4M_VS_PLAYER_OUTLINE;
	maskKey.fs        = Q4M_FS_NONE;
	maskKey.layout    = Q4M_LAYOUT_DRAWVERT;
	maskKey.blend     = Q4M_BLEND_OPAQUE;
	maskKey.colorMask = 0x0u;

	q4m_pso_key_t shellKey = maskKey;
	shellKey.fs        = Q4M_FS_PLAYER_OUTLINE;
	shellKey.blend     = Q4M_BLEND_ALPHA;
	shellKey.colorMask = 0x7u;

	q4m_dss_key_t dss;
	std::memset( &dss, 0, sizeof( dss ) );
	dss.depthTest   = 1u;
	dss.depthFunc   = Q4M_CMP_LESS_EQUAL;
	dss.stencilTest = 1u;
	dss.stencilFunc = Q4M_CMP_ALWAYS;
	dss.stencilPass = Q4M_STENCIL_REPLACE;
	const uint32_t maskVisible = q4m_dss_key_pack( dss );
	dss.depthFunc   = Q4M_CMP_ALWAYS;
	const uint32_t maskAll = q4m_dss_key_pack( dss );
	dss.stencilFunc = Q4M_CMP_NOT_EQUAL;
	dss.depthFunc   = Q4M_CMP_LESS_EQUAL;
	const uint32_t shellVisible = q4m_dss_key_pack( dss );
	dss.depthFunc   = Q4M_CMP_GREATER;
	const uint32_t shellOccluded = q4m_dss_key_pack( dss );

	drawSurf_t *const *surfs = viewDef->drawSurfs;
	Q4M_MaskPlayerVisOutlines( viewDef, surfs, processed, vpW, vpH, effSamples, indexFlags,
		false, maskKey, maskVisible );
	if ( depthTested ) {
		Q4M_DrawPlayerVisOutlineShells( viewDef, surfs, processed, vpW, vpH, effSamples, indexFlags,
			false, 1.0f, shellKey, shellVisible );
	}
	if ( !seeThrough ) {
		return;
	}

	drawSurf_t *const *outlineOnly = viewDef->outlineDrawSurfs;
	const int numOutlineOnly = outlineOnly != NULL ? viewDef->numOutlineDrawSurfs : 0;
	Q4M_MaskPlayerVisOutlines( viewDef, surfs, processed, vpW, vpH, effSamples, indexFlags,
		true, maskKey, maskAll );
	Q4M_MaskPlayerVisOutlines( viewDef, outlineOnly, numOutlineOnly, vpW, vpH, effSamples, indexFlags,
		true, maskKey, maskAll );

	const float occludedAlpha = idMath::ClampFloat( RB_PLAYER_OUTLINE_MIN_OCCLUDED_ALPHA,
		RB_PLAYER_OUTLINE_MAX_OCCLUDED_ALPHA, r_playerOutlineOccludedAlpha.GetFloat() );
	for ( int stage = 0; stage < 2; ++stage ) {
		const float alphaScale = stage == 0 ? 1.0f : occludedAlpha;
		const uint32_t packedDss = stage == 0 ? shellVisible : shellOccluded;
		Q4M_DrawPlayerVisOutlineShells( viewDef, surfs, processed, vpW, vpH, effSamples, indexFlags,
			true, alphaScale, shellKey, packedDss );
		Q4M_DrawPlayerVisOutlineShells( viewDef, outlineOnly, numOutlineOnly, vpW, vpH, effSamples, indexFlags,
			true, alphaScale, shellKey, packedDss );
	}
}

static void Q4M_DrawPlayerVisibilityEffects( const viewDef_t *viewDef, int fbW, int fbH ) {
	if ( viewDef == NULL || viewDef->viewEntitys == NULL || viewDef->drawSurfs == NULL
			|| viewDef->numDrawSurfs <= 0 || s_activeTarget.hasDepth == 0u
			|| r_skipPlayerVisibilityEffects.GetBool() ) {
		return;
	}
	int processed = viewDef->numDrawSurfs;
	for ( int i = 0; i < viewDef->numDrawSurfs; ++i ) {
		if ( viewDef->drawSurfs[ i ] != NULL && viewDef->drawSurfs[ i ]->material != NULL
				&& viewDef->drawSurfs[ i ]->material->GetSort() >= static_cast<float>( SS_POST_PROCESS ) ) {
			processed = i;
			break;
		}
	}

	bool hasBrightSkin = false;
	bool hasRimlight = false;
	bool hasOutlineDepth = false;
	bool hasOutlineSeeThrough = false;
	for ( int i = 0; i < processed; ++i ) {
		const drawSurf_t *surf = viewDef->drawSurfs[ i ];
		if ( !Q4M_PlayerVisSurfaceAllowed( surf ) ) {
			continue;
		}
		const renderEntity_t &ent = surf->space->entityDef->parms;
		if ( ent.brightSkinColor[ 3 ] > 0.0f ) {
			hasBrightSkin = true;
		}
		if ( ent.rimlightColor[ 3 ] > 0.0f ) {
			hasRimlight = true;
		}
		if ( Q4M_PlayerVisHasOutline( ent ) ) {
			if ( Q4M_PlayerVisIsSeeThrough( ent ) ) {
				hasOutlineSeeThrough = true;
			} else {
				hasOutlineDepth = true;
			}
		}
	}
	if ( viewDef->outlineDrawSurfs != NULL && viewDef->numOutlineDrawSurfs > 0 ) {
		hasOutlineSeeThrough = true;
	}
	if ( !hasBrightSkin && !hasRimlight && !hasOutlineDepth && !hasOutlineSeeThrough ) {
		return;
	}

	const int vpX = viewDef->viewport.x1;
	const int vpYGL = viewDef->viewport.y1;
	const int vpW = viewDef->viewport.x2 - viewDef->viewport.x1 + 1;
	const int vpH = viewDef->viewport.y2 - viewDef->viewport.y1 + 1;
	if ( vpW <= 0 || vpH <= 0 ) {
		return;
	}

	Q4M_EmitViewport( vpX, vpYGL, vpW, vpH, fbH, 0.0f, 1.0f );
	Q4M_EmitDepthBias( 0.0f, 0.0f );

	q4m_segment_t *seg = Q4M_CurrentSegment();
	uint32_t effSamples = ( seg != NULL && seg->samples > 1u ) ? seg->samples : 1u;
	const uint8_t indexFlags = sizeof( glIndex_t ) == 4u ? static_cast<uint8_t>( Q4M_DRAW_FLAG_INDEX_U32 ) : 0u;

	q4m_dss_key_t dssLe;
	std::memset( &dssLe, 0, sizeof( dssLe ) );
	dssLe.depthTest  = 1u;
	dssLe.depthWrite = 0u;
	dssLe.depthFunc  = Q4M_CMP_LESS_EQUAL;
	const uint32_t packedLe = q4m_dss_key_pack( dssLe );

	if ( hasBrightSkin ) {
		Q4M_EmitRectScissor( viewDef, viewDef->scissor, fbW, fbH );
		q4m_pso_key_t key;
		std::memset( &key, 0, sizeof( key ) );
		key.vs          = Q4M_VS_PLAYER_BRIGHTSKIN;
		key.fs          = Q4M_FS_PLAYER_BRIGHTSKIN;
		key.layout      = Q4M_LAYOUT_DRAWVERT;
		key.blend       = Q4M_BLEND_ALPHA;
		key.colorMask   = 0xFu;
		key.colorFormat = s_activeTarget.colorFormat;
		key.depthFormat = Q4M_DEPTH_FMT_D32S8;
		key.samples     = effSamples;

		const idVec3 &viewOrg = viewDef->renderView.vieworg;
		for ( int i = 0; i < processed; ++i ) {
			const drawSurf_t *surf = viewDef->drawSurfs[ i ];
			if ( !Q4M_PlayerVisSurfaceAllowed( surf ) ) {
				continue;
			}
			const renderEntity_t &ent = surf->space->entityDef->parms;
			if ( ent.brightSkinColor[ 3 ] <= 0.0f ) {
				continue;
			}
			const shaderStage_t *maskStage = NULL;
			idImage *maskImage = NULL;
			idImage *diffuseImage = NULL;
			bool isGlowMask = false;
			if ( !Q4M_FindBrightSkinStages( viewDef, surf, &maskStage, &maskImage, &diffuseImage, &isGlowMask ) ) {
				continue;
			}
			if ( !Q4M_PlayerVisBrightSkinAllowed( surf, isGlowMask ) ) {
				continue;
			}
			const uint32_t segBefore = s_cmdList.seg_count;
			if ( !maskImage->IsLoaded() ) {
				maskImage->ActuallyLoadImage( true );
			}
			if ( diffuseImage != NULL && diffuseImage != maskImage && !diffuseImage->IsLoaded() ) {
				diffuseImage->ActuallyLoadImage( true );
			}
			if ( s_cmdList.seg_count != segBefore ) {
				Q4M_EmitViewport( vpX, vpYGL, vpW, vpH, fbH, 0.0f, 1.0f );
				Q4M_EmitRectScissor( viewDef, viewDef->scissor, fbW, fbH );
				Q4M_EmitDepthBias( 0.0f, 0.0f );
				seg = Q4M_CurrentSegment();
				effSamples = ( seg != NULL && seg->samples > 1u ) ? seg->samples : 1u;
				key.samples = effSamples;
			}
			if ( !maskImage->IsLoaded() || maskImage->GetOpts().textureType != TT_2D ) {
				continue;
			}
			const unsigned int maskHandle = maskImage->GetDeviceHandle();
			if ( !Q4M_Image_IsAllocated( maskHandle ) ) {
				s_cmdList.validation_errors++;
				continue;
			}
			unsigned int diffuseHandle = maskHandle;
			bool hasSeparateDiffuse = false;
			if ( diffuseImage != NULL && diffuseImage != maskImage
					&& diffuseImage->IsLoaded() && diffuseImage->GetOpts().textureType == TT_2D ) {
				const unsigned int dh = diffuseImage->GetDeviceHandle();
				if ( Q4M_Image_IsAllocated( dh ) ) {
					diffuseHandle = dh;
					hasSeparateDiffuse = true;
				}
			}

			uint32_t vbOff = 0u, ibOff = 0u;
			uint8_t geoFlags = 0u;
			if ( !Q4M_BindTriGeometry( surf->geo, vbOff, ibOff, geoFlags ) ) {
				continue;
			}
			float mvp[ 16 ];
			Q4M_BuildSurfMVP( viewDef, surf, mvp );

			Q4MDraw drawData;
			std::memset( &drawData, 0, sizeof( drawData ) );
			std::memcpy( &drawData.mvp, mvp, sizeof( mvp ) );

			const idVec4 &c = ent.brightSkinColor;
			const float *mm = surf->space->modelMatrix;
			Q4MStage stData;
			std::memset( &stData, 0, sizeof( stData ) );
			Q4M_FillStageTexMatrix( maskStage, surf->shaderRegisters, Q4M_Image_GetSampleFlipY( maskHandle ), stData );
			stData.stageColor = { c[ 0 ], c[ 1 ], c[ 2 ], idMath::ClampFloat( 0.0f, 1.0f, c[ 3 ] ) };
			stData.stageParams.x = isGlowMask ? 1.0f : 0.0f;
			stData.stageParams.y = hasSeparateDiffuse ? 1.0f : 0.0f;
			stData.extra[ 0 ] = { mm[ 0 ], mm[ 4 ], mm[ 8 ],  mm[ 12 ] };
			stData.extra[ 1 ] = { mm[ 1 ], mm[ 5 ], mm[ 9 ],  mm[ 13 ] };
			stData.extra[ 2 ] = { mm[ 2 ], mm[ 6 ], mm[ 10 ], mm[ 14 ] };
			stData.extra[ 3 ] = { viewOrg.x, viewOrg.y, viewOrg.z, 1.0f };

			uint32_t uboDrawOff = 0u, uboStageOff = 0u;
			void *dDst = Q4M_Backend_AllocDynamic( sizeof( Q4MDraw ), 16u, &uboDrawOff );
			void *sDst = Q4M_Backend_AllocDynamic( sizeof( Q4MStage ), 16u, &uboStageOff );
			if ( dDst == NULL || sDst == NULL ) {
				s_cmdList.validation_errors++;
				continue;
			}
			std::memcpy( dDst, &drawData, sizeof( Q4MDraw ) );
			std::memcpy( sDst, &stData, sizeof( Q4MStage ) );

			const q4m_cull_t cull = Q4M_ResolveCull( surf->material->GetCullType(), viewDef->isMirror );
			const bool ccw = !Q4M_SurfaceMirrored( surf );

			q4m_cmd_t cmd;
			std::memset( &cmd, 0, sizeof( cmd ) );
			cmd.op                      = static_cast<uint8_t>( Q4M_CMD_DRAW_INDEXED );
			cmd.prim                    = static_cast<uint8_t>( Q4M_PRIM_TRIANGLES );
			cmd.raster                  = Q4M_RASTER_PACK( cull, ccw, false, false );
			cmd.flags                   = indexFlags | geoFlags | static_cast<uint8_t>( Q4M_DRAW_FLAG_UBO_STAGE );
			cmd.dss_key                 = packedLe;
			cmd.u.draw.vb_offset        = vbOff;
			cmd.u.draw.aux_offset       = Q4M_OFFSET_NONE;
			cmd.u.draw.ib_offset        = ibOff;
			cmd.u.draw.count            = static_cast<uint32_t>( surf->geo->numIndexes );
			cmd.u.draw.ubo_draw_offset  = uboDrawOff;
			cmd.u.draw.ubo_stage_offset = uboStageOff;
			cmd.u.draw.tex[ 0 ]         = static_cast<uint16_t>( maskHandle );
			cmd.u.draw.tex[ 1 ]         = static_cast<uint16_t>( diffuseHandle );
			cmd.u.draw.pass_tag         = static_cast<uint32_t>( Q4M_PASS_PLAYER_VIS );
			Q4M_EmitDrawCmd( cmd, key );
		}
	}

	if ( hasRimlight ) {
		Q4M_EmitRectScissor( viewDef, viewDef->scissor, fbW, fbH );
		q4m_pso_key_t key;
		std::memset( &key, 0, sizeof( key ) );
		key.vs          = Q4M_VS_PLAYER_RIMLIGHT;
		key.fs          = Q4M_FS_PLAYER_RIMLIGHT;
		key.layout      = Q4M_LAYOUT_DRAWVERT;
		key.blend       = Q4M_BLEND_PREMUL;
		key.colorMask   = 0x7u;
		key.colorFormat = s_activeTarget.colorFormat;
		key.depthFormat = Q4M_DEPTH_FMT_D32S8;
		key.samples     = effSamples;

		const idVec3 &viewOrg = viewDef->renderView.vieworg;
		const float rimPower = idMath::ClampFloat(
			RB_PLAYER_RIMLIGHT_MIN_POWER, RB_PLAYER_RIMLIGHT_MAX_POWER, r_playerRimlightPower.GetFloat() );
		const float rimFloor = idMath::ClampFloat(
			RB_PLAYER_RIMLIGHT_MIN_FLOOR, RB_PLAYER_RIMLIGHT_MAX_FLOOR, r_playerRimlightFloor.GetFloat() );

		for ( int i = 0; i < processed; ++i ) {
			const drawSurf_t *surf = viewDef->drawSurfs[ i ];
			if ( !Q4M_PlayerVisSurfaceAllowed( surf ) || Q4M_IsWeaponSurface( surf ) ) {
				continue;
			}
			const renderEntity_t &ent = surf->space->entityDef->parms;
			if ( ent.rimlightColor[ 3 ] <= 0.0f ) {
				continue;
			}
			uint32_t vbOff = 0u, ibOff = 0u;
			uint8_t geoFlags = 0u;
			if ( !Q4M_BindTriGeometry( surf->geo, vbOff, ibOff, geoFlags ) ) {
				continue;
			}
			float mvp[ 16 ];
			Q4M_BuildSurfMVP( viewDef, surf, mvp );

			Q4MDraw drawData;
			std::memset( &drawData, 0, sizeof( drawData ) );
			std::memcpy( &drawData.mvp, mvp, sizeof( mvp ) );

			const float *mm = surf->space->modelMatrix;
			Q4MStage stData;
			std::memset( &stData, 0, sizeof( stData ) );
			stData.extra[ 0 ] = { mm[ 0 ], mm[ 4 ], mm[ 8 ],  mm[ 12 ] };
			stData.extra[ 1 ] = { mm[ 1 ], mm[ 5 ], mm[ 9 ],  mm[ 13 ] };
			stData.extra[ 2 ] = { mm[ 2 ], mm[ 6 ], mm[ 10 ], mm[ 14 ] };
			stData.extra[ 3 ] = { viewOrg.x, viewOrg.y, viewOrg.z, 1.0f };
			stData.stageColor = { ent.rimlightColor[ 0 ], ent.rimlightColor[ 1 ], ent.rimlightColor[ 2 ], ent.rimlightColor[ 3 ] };
			stData.stageParams = { rimPower, 1.0f, rimFloor, 0.0f };

			uint32_t uboDrawOff = 0u, uboStageOff = 0u;
			void *dDst = Q4M_Backend_AllocDynamic( sizeof( Q4MDraw ), 16u, &uboDrawOff );
			void *sDst = Q4M_Backend_AllocDynamic( sizeof( Q4MStage ), 16u, &uboStageOff );
			if ( dDst == NULL || sDst == NULL ) {
				s_cmdList.validation_errors++;
				continue;
			}
			std::memcpy( dDst, &drawData, sizeof( Q4MDraw ) );
			std::memcpy( sDst, &stData, sizeof( Q4MStage ) );

			const q4m_cull_t cull = Q4M_ResolveCull( surf->material->GetCullType(), viewDef->isMirror );
			const bool ccw = !Q4M_SurfaceMirrored( surf );

			q4m_cmd_t cmd;
			std::memset( &cmd, 0, sizeof( cmd ) );
			cmd.op                      = static_cast<uint8_t>( Q4M_CMD_DRAW_INDEXED );
			cmd.prim                    = static_cast<uint8_t>( Q4M_PRIM_TRIANGLES );
			cmd.raster                  = Q4M_RASTER_PACK( cull, ccw, false, false );
			cmd.flags                   = indexFlags | geoFlags | static_cast<uint8_t>( Q4M_DRAW_FLAG_UBO_STAGE );
			cmd.dss_key                 = packedLe;
			cmd.u.draw.vb_offset        = vbOff;
			cmd.u.draw.aux_offset       = Q4M_OFFSET_NONE;
			cmd.u.draw.ib_offset        = ibOff;
			cmd.u.draw.count            = static_cast<uint32_t>( surf->geo->numIndexes );
			cmd.u.draw.ubo_draw_offset  = uboDrawOff;
			cmd.u.draw.ubo_stage_offset = uboStageOff;
			cmd.u.draw.pass_tag         = static_cast<uint32_t>( Q4M_PASS_PLAYER_VIS );
			Q4M_EmitDrawCmd( cmd, key );
		}
	}

	if ( hasOutlineDepth || hasOutlineSeeThrough ) {
		Q4M_DrawPlayerVisOutlines( viewDef, processed, fbW, fbH, vpW, vpH, effSamples, indexFlags,
			hasOutlineDepth, hasOutlineSeeThrough );
	}
}

static void Q4M_Draw3DView( const viewDef_t *viewDef ) {
	if ( viewDef == NULL ) {
		return;
	}
	backEnd.viewDef = const_cast<viewDef_t *>( viewDef );
	backEnd.currentRenderCopied = false;
	backEnd.currentDepthCopied = false;
	s_depthDirtySinceCapture = true;
	s_colorDirtySinceCapture = true;
	s_capturedRenderPartial = false;
	if ( viewDef->isSubview ) {
		s_cmdList.subviews++;
	}
	if ( viewDef->drawSurfs == NULL || viewDef->numDrawSurfs <= 0 ) {
		return;
	}
	for ( int i = 0; i < viewDef->numDrawSurfs; ++i ) {
		const drawSurf_t *surf = viewDef->drawSurfs[ i ];
		if ( surf != NULL && surf->geo != NULL ) {
			s_cmdList.surfs_seen++;
			if ( surf->geo->numIndexes < 3 ) {
				s_cmdList.validation_errors++;
			}
		}
	}

	uint8_t viewFlags = 0u;
	const bool depthPersistent = Q4M_PlanViewDepthPersistence( viewDef, viewFlags );
	const uint16_t viewId = s_nextViewId++;
	if ( s_nextViewId == 0u ) {
		s_nextViewId = 1u;
	}

	q4m_segment_t *seg = Q4M_CurrentSegment();
	if ( seg != NULL && ( seg->has_draws || seg->view_id != 0u ) ) {
		seg = Q4M_OpenSegment( s_activeTarget, "view" );
	}
	if ( seg == NULL ) {
		return;
	}

	s_in3DView = true;
	s_curViewId = viewId;
	s_curViewFirstSeg = s_cmdList.seg_count - 1u;
	s_curViewDepthPersistent = depthPersistent ? 1u : 0u;
	s_curViewFlags = viewFlags;

	seg->view_id = s_curViewId;
	seg->depth_persistent = s_curViewDepthPersistent;
	seg->view_flags = s_curViewFlags;
	if ( s_activeTarget.hasDepth != 0u ) {
		seg->clear_mask |= static_cast<uint8_t>( Q4M_CLEAR_DEPTH | Q4M_CLEAR_STENCIL );
		seg->clear_depth = 1.0f;
		seg->clear_stencil = 128u;
	}

	const int fbW = static_cast<int>( s_activeTarget.width );
	const int fbH = static_cast<int>( s_activeTarget.height );

	Q4M_FillDepthBuffer( viewDef, fbW, fbH );
	std::memset( s_streams, 0, sizeof( s_streams ) );
	s_walkLights = true;
	Q4M_Interactions_DrawLights( viewDef );
	s_walkLights = false;
	Q4M_Draw3DAmbientPass( viewDef, fbW, fbH, 0 );
	Q4M_DrawPlayerVisibilityEffects( viewDef, fbW, fbH );
	Q4M_Fog_DrawAllLights( viewDef );
	const int lastPass = r_skipPostProcess.GetBool() ? 1 : 2;
	for ( int pass = 1; pass <= lastPass; ++pass ) {
		if ( s_colorDirtySinceCapture || s_capturedRenderPartial ) {
			backEnd.currentRenderCopied = false;
		}
		if ( s_depthDirtySinceCapture ) {
			backEnd.currentDepthCopied = false;
		}
		Q4M_Draw3DAmbientPass( viewDef, fbW, fbH, pass );
	}

	Q4M_DebugGL_BeginView( viewDef );
	RB_RenderDebugTools( viewDef->drawSurfs, viewDef->numDrawSurfs );
	Q4M_DebugGL_EndView();

	s_in3DView = false;
	s_curViewId = 0u;
}

void Q4M_CmdList_DrawView( const viewDef_t *viewDef, bool is3D ) {
	if ( !s_cmdList.buffer_set ) {
		s_cmdList.validation_errors++;
		if ( Q4M_DebugEnabled() ) {
			Q4M_LogWarning( "q4m: DRAW_VIEW without preceding SET_BUFFER" );
		}
	}
	if ( !Q4M_EnsureFrameOpen() ) {
		return;
	}
	if ( is3D ) {
		s_cmdList.views_3d++;
		Q4M_Draw3DView( viewDef );
	} else {
		s_cmdList.views_2d++;
		Q4M_Draw2DView( viewDef );
	}
}

bool Q4M_CmdList_EmitDebugDraw( q4m_prim_t prim, const Q4MDebugVert *verts, uint32_t vertCount,
                                const float mvp[16], float pointSize, unsigned int texHandle,
                                int stateBits, int cullType, bool depthTest, bool scissorEnable,
                                const int scissorRect[4], const int viewportRect[4],
                                float depthNear, float depthFar,
                                bool polyOffsetEnable, float polyOffsetUnits, float polyOffsetFactor,
                                const q4mDebugStencil_t *stencil ) {
	if ( verts == NULL || vertCount == 0u || !Q4M_EnsureFrameOpen() ) {
		return false;
	}
	const int fbW = static_cast<int>( s_activeTarget.width );
	const int fbH = static_cast<int>( s_activeTarget.height );
	if ( viewportRect != NULL && viewportRect[2] > 0 && viewportRect[3] > 0 ) {
		Q4M_EmitViewport( viewportRect[0], viewportRect[1], viewportRect[2], viewportRect[3],
			fbH, depthNear, depthFar );
	}
	if ( scissorEnable && scissorRect != NULL ) {
		Q4M_EmitScissor( scissorRect[0], scissorRect[1], scissorRect[2], scissorRect[3], fbW, fbH );
	} else {
		Q4M_EmitScissor( 0, 0, fbW, fbH, fbW, fbH );
	}
	if ( polyOffsetEnable ) {
		Q4M_EmitDepthBias( polyOffsetUnits, polyOffsetFactor );
	}

	const size_t vBytes = static_cast<size_t>( vertCount ) * sizeof( Q4MDebugVert );
	uint32_t vbOff = 0u;
	void *vDst = Q4M_Backend_AllocDynamic( vBytes, 16u, &vbOff );
	if ( vDst == NULL ) {
		s_cmdList.validation_errors++;
		if ( polyOffsetEnable ) Q4M_EmitDepthBias( 0.0f, 0.0f );
		return false;
	}
	std::memcpy( vDst, verts, vBytes );

	Q4MDraw drawData;
	std::memset( &drawData, 0, sizeof( drawData ) );
	float fixedMvp[16];
	Q4M_FixupClipSpaceZ( fixedMvp, mvp );
	std::memcpy( &drawData.mvp, fixedMvp, sizeof( fixedMvp ) );
	drawData.a.x = pointSize > 1.0f ? pointSize : 1.0f;

	uint32_t uboOff = 0u;
	void *uboDst = Q4M_Backend_AllocDynamic( sizeof( Q4MDraw ), 16u, &uboOff );
	if ( uboDst == NULL ) {
		s_cmdList.validation_errors++;
		if ( polyOffsetEnable ) Q4M_EmitDepthBias( 0.0f, 0.0f );
		return false;
	}
	std::memcpy( uboDst, &drawData, sizeof( Q4MDraw ) );

	const bool useTex = ( texHandle != 0u && Q4M_Image_IsAllocated( texHandle ) );
	const q4m_blend_t rawBlend = q4m_state_blend_from_gls( stateBits, false );
	const q4m_blend_t debugBlend = ( rawBlend == Q4M_BLEND_OPAQUE ) ? Q4M_BLEND_OPAQUE : Q4M_BLEND_ALPHA;

	q4m_segment_t *seg = Q4M_CurrentSegment();
	if ( seg == NULL ) {
		if ( polyOffsetEnable ) Q4M_EmitDepthBias( 0.0f, 0.0f );
		return false;
	}
	const uint32_t effSamples = seg->samples > 1u ? seg->samples : 1u;

	q4m_pso_key_t key;
	std::memset( &key, 0, sizeof( key ) );
	key.vs          = Q4M_VS_DEBUG;
	key.fs          = useTex ? Q4M_FS_DEBUG_TEX : Q4M_FS_DEBUG;
	key.layout      = Q4M_LAYOUT_DEBUG;
	key.blend       = static_cast<uint32_t>( debugBlend );
	key.colorMask   = 0xFu;
	key.colorFormat = s_activeTarget.colorFormat;
	key.depthFormat = s_activeTarget.hasDepth ? Q4M_DEPTH_FMT_D32S8 : Q4M_DEPTH_FMT_NONE;
	key.samples     = effSamples;

	const bool isMirror = ( backEnd.viewDef != NULL && backEnd.viewDef->isMirror );
	const q4m_cull_t cull = Q4M_ResolveCull( cullType, isMirror );
	const bool polyLine = ( stateBits & GLS_POLYMODE_LINE ) != 0;
	const uint8_t raster = Q4M_RASTER_PACK( cull, true, polyLine, polyOffsetEnable );

	const bool stencilOn = ( stencil != NULL && stencil->enabled && s_activeTarget.hasDepth != 0u );
	q4m_dss_key_t dss = q4m_state_dss_from_gls( stateBits, depthTest && s_activeTarget.hasDepth != 0u, stencilOn );
	uint16_t stencilRef = 0u;
	if ( stencilOn ) {
		dss.stencilFunc      = static_cast<uint32_t>( q4m_state_compare_from_gl( stencil->func ) );
		dss.stencilFail      = static_cast<uint32_t>( q4m_state_stencil_op_from_gl( stencil->failOp ) );
		dss.stencilDepthFail = static_cast<uint32_t>( q4m_state_stencil_op_from_gl( stencil->zfailOp ) );
		dss.stencilPass      = static_cast<uint32_t>( q4m_state_stencil_op_from_gl( stencil->zpassOp ) );
		stencilRef           = static_cast<uint16_t>( stencil->ref & 0xffu );
	}

	q4m_cmd_t cmd;
	std::memset( &cmd, 0, sizeof( cmd ) );
	cmd.op                      = static_cast<uint8_t>( Q4M_CMD_DRAW_ARRAYS );
	cmd.prim                    = static_cast<uint8_t>( prim );
	cmd.raster                  = raster;
	cmd.flags                   = 0u;
	cmd.dss_key                 = q4m_dss_key_pack( dss );
	cmd.u.draw.vb_offset        = vbOff;
	cmd.u.draw.aux_offset       = Q4M_OFFSET_NONE;
	cmd.u.draw.ib_offset        = Q4M_OFFSET_NONE;
	cmd.u.draw.count            = vertCount;
	cmd.u.draw.ubo_draw_offset  = uboOff;
	cmd.u.draw.ubo_stage_offset = Q4M_OFFSET_NONE;
	cmd.u.draw.tex[0]           = useTex ? static_cast<uint16_t>( texHandle ) : 0u;
	cmd.u.draw.stencil_ref      = stencilRef;
	cmd.u.draw.pass_tag         = static_cast<uint32_t>( Q4M_PASS_DEBUG );

	const bool ok = Q4M_EmitDrawCmd( cmd, key );
	if ( polyOffsetEnable ) {
		Q4M_EmitDepthBias( 0.0f, 0.0f );
	}
	return ok;
}

void Q4M_CmdList_ResolveMSAA( const resolveRenderTargetCommand_t *cmd ) {
	if ( !cmd->msaaRenderTexture || !cmd->destRenderTexture ) return;
	const auto src = Q4M_RenderTextureTargetDesc( cmd->msaaRenderTexture, 0 );
	const auto dst = Q4M_RenderTextureTargetDesc( cmd->destRenderTexture, 0 );
	if ( src.samples <= 1 || dst.samples != 1 || !src.colorHandle || !dst.colorHandle
			|| src.width != dst.width || src.height != dst.height || src.colorFormat != dst.colorFormat ) return;
	bool last = true;
	for ( uint32_t i = s_cmdList.seg_count; i > 0; --i ) {
		q4m_segment_t &seg = s_cmdList.segments[ i - 1 ];
		if ( seg.color_handle != src.colorHandle || seg.depth_handle != src.depthHandle ) continue;
		if ( seg.final_resolve ) break;
		if ( !seg.has_draws && !seg.clear_mask && !seg.copy_count ) continue;
		seg.final_resolve = last;
		if ( last ) {
			seg.resolve_color = dst.colorHandle;
			if ( cmd->resolveDepth ) seg.resolve_depth = dst.depthHandle;
		}
		for ( uint32_t j = 0; j < seg.copy_count; ++j ) {
			if ( seg.copies[j].is_depth ) seg.resolve_depth = dst.depthHandle;
			else seg.resolve_color = dst.colorHandle;
		}
		last = false;
		Q4M_Image_SetSampleFlipY( dst.colorHandle, true );
		if ( seg.clear_mask & Q4M_CLEAR_COLOR ) break;
	}
}

void Q4M_CmdList_PresentScaledScene( const presentScaledSceneCommand_t *cmd ) {
	if ( cmd == NULL || cmd->sceneColorTarget == NULL
			|| cmd->outputWidth <= 0 || cmd->outputHeight <= 0
			|| cmd->sceneWidth <= 0 || cmd->sceneHeight <= 0 ) {
		return;
	}
	if ( !Q4M_EnsureFrameOpen() ) {
		return;
	}
	idImage *sceneImg = cmd->sceneColorTarget->GetColorImage( 0 );
	if ( sceneImg == NULL ) {
		return;
	}
	if ( !sceneImg->IsLoaded() ) {
		sceneImg->ActuallyLoadImage( true );
	}
	if ( !sceneImg->IsLoaded() ) {
		return;
	}
	const unsigned int sceneHandle = sceneImg->GetDeviceHandle();
	if ( !Q4M_Image_IsAllocated( sceneHandle ) ) {
		s_cmdList.validation_errors++;
		return;
	}

	const int nativeW = glConfig.vidWidth;
	const int nativeH = glConfig.vidHeight;
	const bool upscale = cmd->outputWidth == nativeW && cmd->outputHeight == nativeH
		&& ( cmd->sceneWidth < nativeW || cmd->sceneHeight < nativeH )
		&& cmd->sceneWidth * 2 >= nativeW && cmd->sceneHeight * 2 >= nativeH;
	s_nativeOverlay = upscale;
	Q4M_CmdList_SetRenderTarget( NULL, 0 );
	if ( upscale ) {
		q4m_segment_t *overlay = Q4M_OpenSegment( s_activeTarget, "scale" );
		if ( !overlay ) return;
		overlay->scene_handle = sceneHandle;
		overlay->clear_mask = Q4M_CLEAR_DEPTH | Q4M_CLEAR_STENCIL;
	}
	const int fbW = static_cast<int>( s_activeTarget.width );
	const int fbH = static_cast<int>( s_activeTarget.height );
	Q4M_EmitViewport( 0, 0, cmd->outputWidth, cmd->outputHeight, fbH, 0.0f, 1.0f );
	Q4M_EmitScissor( 0, 0, cmd->outputWidth, cmd->outputHeight, fbW, fbH );

	Q4MDraw drawData;
	std::memset( &drawData, 0, sizeof( drawData ) );
	drawData.a.x = 1.0f / static_cast<float>( Max( 1, cmd->sceneWidth ) );
	drawData.a.y = 1.0f / static_cast<float>( Max( 1, cmd->sceneHeight ) );
	drawData.a.z = ( cmd->mode == 2 ) ? idMath::ClampFloat( 0.0f, 2.0f, cmd->sharpness ) : 0.0f;
	drawData.a.w = static_cast<float>( cmd->mode );
	drawData.b.x = Q4M_Image_GetSampleFlipY( sceneHandle ) ? 0.0f : 1.0f;

	uint32_t uboOff = 0u;
	void *uboDst = Q4M_Backend_AllocDynamic( sizeof( Q4MDraw ), 16u, &uboOff );
	if ( uboDst == NULL ) {
		s_cmdList.validation_errors++;
		return;
	}
	std::memcpy( uboDst, &drawData, sizeof( Q4MDraw ) );

	q4m_segment_t *seg = Q4M_CurrentSegment();
	const uint32_t effSamples = ( seg != NULL && seg->samples > 1u ) ? seg->samples : 1u;

	q4m_pso_key_t key;
	std::memset( &key, 0, sizeof( key ) );
	key.vs          = Q4M_VS_FULLSCREEN;
	key.fs          = Q4M_FS_SCALE;
	key.layout      = Q4M_LAYOUT_NONE;
	key.lowerOrigin = 0u;
	key.blend       = Q4M_BLEND_OPAQUE;
	key.colorMask   = 0xFu;
	key.colorFormat = s_activeTarget.colorFormat;
	key.depthFormat = s_activeTarget.hasDepth ? Q4M_DEPTH_FMT_D32S8 : Q4M_DEPTH_FMT_NONE;
	key.samples     = effSamples;

	q4m_cmd_t drawCmd;
	std::memset( &drawCmd, 0, sizeof( drawCmd ) );
	drawCmd.op                      = static_cast<uint8_t>( Q4M_CMD_DRAW_ARRAYS );
	drawCmd.prim                    = static_cast<uint8_t>( Q4M_PRIM_TRIANGLES );
	drawCmd.raster                  = Q4M_RASTER_PACK( Q4M_CULL_NONE, false, false, false );
	drawCmd.flags                   = 0u;
	drawCmd.dss_key                 = q4m_dss_key_pack( q4m_state_dss_2d() );
	drawCmd.u.draw.vb_offset        = Q4M_OFFSET_NONE;
	drawCmd.u.draw.aux_offset       = Q4M_OFFSET_NONE;
	drawCmd.u.draw.ib_offset        = Q4M_OFFSET_NONE;
	drawCmd.u.draw.count            = 3u;
	drawCmd.u.draw.ubo_draw_offset  = uboOff;
	drawCmd.u.draw.ubo_stage_offset = Q4M_OFFSET_NONE;
	drawCmd.u.draw.tex[ 0 ]         = static_cast<uint16_t>( sceneHandle );
	drawCmd.u.draw.pass_tag         = static_cast<uint32_t>( Q4M_PASS_POST_SCALE );
	Q4M_EmitDrawCmd( drawCmd, key );
}

void Q4M_CmdList_LatchColorMapping( void ) {
	if ( !s_cmdList.frame_open ) {
		return;
	}
	s_cmdList.color_map_apply = true;
	s_cmdList.color_map_brightness = idMath::ClampFloat( 0.0f, 16.0f, r_brightness.GetFloat() );
	s_cmdList.color_map_gamma = Max( r_gamma.GetFloat(), 0.001f );
	s_cmdList.color_map_overbright = 1.0f;
}

void Q4M_CmdList_EndFrame( int swapInterval ) {
	if ( !s_cmdList.frame_open ) {
		Q4M_CmdList_BeginFrame( backEnd.frameCount );
	}
	Q4M_CmdList_LatchColorMapping();
	Q4M_FinalizeViewCounters();
	Q4M_Backend_EndFrame( &s_cmdList, swapInterval );
	Q4M_ResetListStorage();
	Q4M_Image_FlushDeferredPurges();
}

void Q4M_CmdList_MarkScreenshotSwap( void ) {
	s_cmdList.swap_seen = true;
	Q4M_CmdList_LatchColorMapping();
}

void Q4M_CmdList_RecordUnknownBlend( int stateBits ) {
	s_cmdList.unknown_blends++;
	if ( Q4M_DebugEnabled() ) {
		Q4M_LogWarning( "q4m: unknown blend stateBits=0x%x (src=0x%x dst=0x%x)",
			stateBits, stateBits & GLS_SRCBLEND_BITS, stateBits & GLS_DSTBLEND_BITS );
	}
}

bool Q4M_CmdList_ReadPixels( int x, int y, int width, int height, void *pixels, int components ) {
	const bool endOfFrameShot = s_cmdList.swap_seen;
	const bool wasOpen = s_cmdList.frame_open;
	const int savedFrameCount = s_cmdList.frame_count;
	const q4mTargetDesc_t savedTarget = s_activeTarget;
	if ( wasOpen ) {
		Q4M_FinalizeViewCounters();
	}
	const q4m_cmd_list_t *pending = wasOpen ? &s_cmdList : NULL;
	const bool ok = Q4M_Backend_ReadPixels( pending, x, y, width, height, pixels, components, endOfFrameShot );
	if ( wasOpen ) {
		Q4M_ResetListStorage();
		Q4M_Image_FlushDeferredPurges();
		if ( !endOfFrameShot ) {
			s_cmdList.frame_count = savedFrameCount;
			s_cmdList.frame_open = true;
			s_cmdList.buffer_set = true;
			s_activeTarget = savedTarget;
			q4m_segment_t *seg = Q4M_OpenSegment( s_activeTarget, "readback" );
			if ( seg != NULL ) {
				seg->clear_mask = 0u;
			}
		}
	}
	return ok;
}

#endif
