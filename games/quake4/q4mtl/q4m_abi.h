// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#ifndef __Q4M_ABI_H__
#define __Q4M_ABI_H__

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
	Q4M_PIXFMT_UNKNOWN = 0,
	Q4M_PIXFMT_RGBA8,
	Q4M_PIXFMT_BGRA8,
	Q4M_PIXFMT_SRGBA8,
	Q4M_PIXFMT_RGBA16F,
	Q4M_PIXFMT_B5G6R5,
	Q4M_PIXFMT_R8,
	Q4M_PIXFMT_RG8,
	Q4M_PIXFMT_R16,
	Q4M_PIXFMT_RG16,
	Q4M_PIXFMT_BC1_RGBA,
	Q4M_PIXFMT_BC3_RGBA,
	Q4M_PIXFMT_BC7_RGBA,
	Q4M_PIXFMT_BC6H_UFLOAT,
	Q4M_PIXFMT_BC6H_SFLOAT,
	Q4M_PIXFMT_ETC2_RGB8,
	Q4M_PIXFMT_ETC2_RGBA8,
	Q4M_PIXFMT_EAC_RG11,
	Q4M_PIXFMT_DEPTH32F,
	Q4M_PIXFMT_DEPTH32F_STENCIL8,
	Q4M_PIXFMT_COUNT
} q4m_pixfmt_t;

typedef enum {
	Q4M_SWIZZLE_ZERO  = 0,
	Q4M_SWIZZLE_ONE   = 1,
	Q4M_SWIZZLE_RED   = 2,
	Q4M_SWIZZLE_GREEN = 3,
	Q4M_SWIZZLE_BLUE  = 4,
	Q4M_SWIZZLE_ALPHA = 5
} q4m_swizzle_ch_t;

typedef struct {
	uint8_t r;
	uint8_t g;
	uint8_t b;
	uint8_t a;
} q4m_swizzle_t;

typedef enum {
	Q4M_TEXTYPE_2D       = 0,
	Q4M_TEXTYPE_CUBE     = 1,
	Q4M_TEXTYPE_2D_ARRAY = 2,
	Q4M_TEXTYPE_3D       = 3
} q4m_tex_type_t;

typedef struct {
	uint8_t min_linear;
	uint8_t mag_linear;
	uint8_t mip_mode;
	uint8_t address_mode;
	uint8_t max_anisotropy;
	uint8_t pad[3];
} q4m_sampler_desc_t;

enum {
	Q4M_MIP_NONE    = 0,
	Q4M_MIP_NEAREST = 1,
	Q4M_MIP_LINEAR  = 2
};

enum {
	Q4M_ADDR_REPEAT       = 0,
	Q4M_ADDR_CLAMP        = 1,
	Q4M_ADDR_CLAMP_ZERO   = 2,
	Q4M_ADDR_CLAMP_ALPHA0 = 3
};

typedef struct {
	q4m_pixfmt_t       pixel_format;
	q4m_tex_type_t     tex_type;
	q4m_swizzle_t      swizzle;
	uint32_t           width;
	uint32_t           height;
	uint32_t           depth;
	uint32_t           mip_levels;
	uint32_t           samples;
	uint8_t            is_dynamic;
	uint8_t            is_render_target;
	uint8_t            block_dim;
	uint8_t            bytes_per_block;
	q4m_sampler_desc_t sampler;
	const char        *debug_name;
} q4m_image_desc_t;

typedef struct {
	uint32_t    mip_level;
	uint32_t    x;
	uint32_t    y;
	uint32_t    z;
	uint32_t    width;
	uint32_t    height;
	uint32_t    copy_width;
	uint32_t    copy_height;
	uint32_t    bytes_per_row;
	uint32_t    bytes_per_image;
	uint32_t    total_bytes;
	uint8_t     is_compressed;
	uint8_t     pad[3];
	const void *data;
} q4m_image_upload_t;

typedef struct q4m_cmd_list_s q4m_cmd_list_t;

bool Q4M_Backend_SelfTest( char *outSummary, int summaryLength );
bool Q4M_Backend_FillCatalog( char *outId, int idSize, char *outName, int nameSize );
bool Q4M_Backend_Init( void *rawMetalLayer, int width, int height, int samples, int ringMegs,
                       bool offscreen, char *outReason, int reasonLength );
void Q4M_Backend_Shutdown( void );
void Q4M_Backend_Resize( int width, int height );
void Q4M_Backend_SetSamples( int samples );
typedef struct {
	int frame;
	unsigned int generation;
	uint64_t microseconds;
} q4m_gpu_sample_t;

bool Q4M_Backend_PollTiming( q4m_gpu_sample_t *sample );
bool Q4M_Backend_TestTiming( void );
unsigned int Q4M_GpuFrameTiming_Generation( void );
int  Q4M_Backend_GetSamples( void );
void Q4M_Backend_WaitIdle( void );
void Q4M_Backend_RecordRestart( void );
const char *Q4M_Backend_RendererString( void );
int  Q4M_Backend_RecommendedVideoMemoryMB( void );

bool Q4M_Backend_BeginFrame( int frameCount );
void *Q4M_Backend_AllocDynamic( size_t bytes, size_t alignment, uint32_t *outOffset );
uint32_t Q4M_Backend_AllocStaticBuffer( const void *data, size_t bytes, bool isIndex );
void Q4M_Backend_FreeStaticBuffer( uint32_t handle );

bool Q4M_Backend_ImageAlloc( unsigned int handle, const q4m_image_desc_t *desc );
bool Q4M_Backend_ImageUpload( unsigned int handle, const q4m_image_upload_t *upload );
bool Q4M_Backend_ImageStageUpload( unsigned int handle, const q4m_image_upload_t *upload, uint32_t *outStagingOffset );
void Q4M_Backend_ImageSetSampler( unsigned int handle, const q4m_sampler_desc_t *sampler );
void Q4M_Backend_ImagePurge( unsigned int handle );
bool Q4M_Backend_ImageReadPixelsRGBA8( unsigned int handle, int width, int height, bool flipY, void *outPixels );
bool Q4M_Backend_ImageReadLevelBytes( unsigned int handle, int level, int sliceCount,
                                      int width, int height, size_t expectedBytes, void *outBytes );
void Q4M_Backend_FlushUploads( void );
void Q4M_Backend_WaitUploads( void );

void Q4M_Backend_EndFrame( const q4m_cmd_list_t *list, int swapInterval );
bool Q4M_Backend_ReadPixels( const q4m_cmd_list_t *pendingList, int x, int y, int width, int height,
                             void *pixels, int components, bool takingScreenshot );

bool Q4M_DebugEnabled( void );
bool Q4M_OffscreenEnabled( void );
bool Q4M_OffscreenSize( int *outWidth, int *outHeight );
bool Q4M_MemorylessDepthEnabled( void );
bool Q4M_InplaceGammaEnabled( void );
uint64_t Q4M_Programs_GetSkipCount( void );
int  Q4M_StatsInterval( void );
void Q4M_LogPrintf( const char *fmt, ... ) __attribute__((format(printf, 1, 2)));
void Q4M_LogWarning( const char *fmt, ... ) __attribute__((format(printf, 1, 2)));
void Q4M_LogFatal( const char *fmt, ... ) __attribute__((format(printf, 1, 2)));

#ifdef __cplusplus
}
#endif

#endif /* !__Q4M_ABI_H__ */
