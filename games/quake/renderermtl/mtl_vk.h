#pragma once

#include <stdint.h>
#include "tr_common.h"

#define VK_NULL_HANDLE ((void *)0)

typedef uint32_t VkBool32;
typedef uint64_t VkDeviceSize;

typedef void *VkDevice;
typedef void *VkBuffer;
typedef void *VkImage;
typedef void *VkImageView;
typedef void *VkDescriptorSet;
typedef void *VkSampler;
typedef void *VkPipeline;

typedef struct {
	int32_t x;
	int32_t y;
} VkOffset2D;

typedef struct {
	uint32_t width;
	uint32_t height;
} VkExtent2D;

typedef struct {
	VkOffset2D offset;
	VkExtent2D extent;
} VkRect2D;

typedef enum {
	VK_FORMAT_UNDEFINED = 0,
	VK_FORMAT_B4G4R4A4_UNORM_PACK16 = 3,
	VK_FORMAT_A1R5G5B5_UNORM_PACK16 = 8,
	VK_FORMAT_R8G8B8_UNORM = 23,
	VK_FORMAT_R8G8B8A8_UNORM = 37,
	VK_FORMAT_B8G8R8A8_UNORM = 44,
	VK_FORMAT_R16G16B16A16_SFLOAT = 97,
	VK_FORMAT_D32_SFLOAT = 126,
	VK_FORMAT_D24_UNORM_S8_UINT = 129,
	VK_FORMAT_D32_SFLOAT_S8_UINT = 130
} VkFormat;

typedef enum {
	VK_SAMPLER_ADDRESS_MODE_REPEAT = 0,
	VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE = 2,
	VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_BORDER = 3
} VkSamplerAddressMode;

typedef struct {
	VkFormat format;
} VkSurfaceFormatKHR;

#define MAX_SWAPCHAIN_IMAGES 8
#define MIN_SWAPCHAIN_IMAGES_IMM 3
#define MIN_SWAPCHAIN_IMAGES_FIFO 3
#define MIN_SWAPCHAIN_IMAGES_FIFO_0 4
#define MIN_SWAPCHAIN_IMAGES_MAILBOX 3

#define MAX_VK_SAMPLERS 32
#define MAX_VK_PIPELINES ((1024 + 128) * 2)

#define VERTEX_BUFFER_SIZE     (4 * 1024 * 1024)
#define VERTEX_BUFFER_SIZE_HI  (8 * 1024 * 1024)

#define STAGING_BUFFER_SIZE    (2 * 1024 * 1024)
#define STAGING_BUFFER_SIZE_HI (24 * 1024 * 1024)

#define IMAGE_CHUNK_SIZE (32 * 1024 * 1024)
#define MAX_IMAGE_CHUNKS 56

#define NUM_COMMAND_BUFFERS 2

#define USE_REVERSED_DEPTH

#define VK_NUM_BLOOM_PASSES 4
#define VK_BLOOM_RECTS 256

#define MAX_ATTACHMENTS_IN_POOL (8 + VK_NUM_BLOOM_PASSES * 2)

#define VK_DESC_STORAGE      0
#define VK_DESC_UNIFORM      0
#define VK_DESC_TEXTURE0     1
#define VK_DESC_TEXTURE1     2
#define VK_DESC_TEXTURE2     3
#define VK_DESC_FOG_COLLAPSE 4
#define VK_DESC_COUNT        5

#define VK_DESC_TEXTURE_BASE VK_DESC_TEXTURE0
#define VK_DESC_FOG_ONLY     VK_DESC_TEXTURE1
#define VK_DESC_FOG_DLIGHT   VK_DESC_TEXTURE1

#define TESS_XYZ   (1)
#define TESS_RGBA0 (2)
#define TESS_RGBA1 (4)
#define TESS_RGBA2 (8)
#define TESS_ST0   (16)
#define TESS_ST1   (32)
#define TESS_ST2   (64)
#define TESS_NNN   (128)
#define TESS_VPOS  (256)
#define TESS_ENV   (512)
#define TESS_ENT0  (1024)
#define TESS_ENT1  (2048)
#define TESS_ENT2  (4096)

typedef enum {
	TYPE_COLOR_BLACK,
	TYPE_COLOR_WHITE,
	TYPE_COLOR_GREEN,
	TYPE_COLOR_RED,
	TYPE_FOG_ONLY,
	TYPE_DOT,

	TYPE_SIGNLE_TEXTURE_LIGHTING,
	TYPE_SIGNLE_TEXTURE_LIGHTING_LINEAR,

	TYPE_SIGNLE_TEXTURE_DF,

	TYPE_GENERIC_BEGIN,
	TYPE_SIGNLE_TEXTURE = TYPE_GENERIC_BEGIN,
	TYPE_SIGNLE_TEXTURE_ENV,

	TYPE_SIGNLE_TEXTURE_IDENTITY,
	TYPE_SIGNLE_TEXTURE_IDENTITY_ENV,

	TYPE_SIGNLE_TEXTURE_FIXED_COLOR,
	TYPE_SIGNLE_TEXTURE_FIXED_COLOR_ENV,

	TYPE_SIGNLE_TEXTURE_ENT_COLOR,
	TYPE_SIGNLE_TEXTURE_ENT_COLOR_ENV,

	TYPE_MULTI_TEXTURE_ADD2_IDENTITY,
	TYPE_MULTI_TEXTURE_ADD2_IDENTITY_ENV,
	TYPE_MULTI_TEXTURE_MUL2_IDENTITY,
	TYPE_MULTI_TEXTURE_MUL2_IDENTITY_ENV,

	TYPE_MULTI_TEXTURE_ADD2_FIXED_COLOR,
	TYPE_MULTI_TEXTURE_ADD2_FIXED_COLOR_ENV,
	TYPE_MULTI_TEXTURE_MUL2_FIXED_COLOR,
	TYPE_MULTI_TEXTURE_MUL2_FIXED_COLOR_ENV,

	TYPE_MULTI_TEXTURE_MUL2,
	TYPE_MULTI_TEXTURE_MUL2_ENV,
	TYPE_MULTI_TEXTURE_ADD2_1_1,
	TYPE_MULTI_TEXTURE_ADD2_1_1_ENV,
	TYPE_MULTI_TEXTURE_ADD2,
	TYPE_MULTI_TEXTURE_ADD2_ENV,

	TYPE_MULTI_TEXTURE_MUL3,
	TYPE_MULTI_TEXTURE_MUL3_ENV,
	TYPE_MULTI_TEXTURE_ADD3_1_1,
	TYPE_MULTI_TEXTURE_ADD3_1_1_ENV,
	TYPE_MULTI_TEXTURE_ADD3,
	TYPE_MULTI_TEXTURE_ADD3_ENV,

	TYPE_BLEND2_ADD,
	TYPE_BLEND2_ADD_ENV,
	TYPE_BLEND2_MUL,
	TYPE_BLEND2_MUL_ENV,
	TYPE_BLEND2_ALPHA,
	TYPE_BLEND2_ALPHA_ENV,
	TYPE_BLEND2_ONE_MINUS_ALPHA,
	TYPE_BLEND2_ONE_MINUS_ALPHA_ENV,
	TYPE_BLEND2_MIX_ALPHA,
	TYPE_BLEND2_MIX_ALPHA_ENV,

	TYPE_BLEND2_MIX_ONE_MINUS_ALPHA,
	TYPE_BLEND2_MIX_ONE_MINUS_ALPHA_ENV,

	TYPE_BLEND2_DST_COLOR_SRC_ALPHA,
	TYPE_BLEND2_DST_COLOR_SRC_ALPHA_ENV,

	TYPE_BLEND3_ADD,
	TYPE_BLEND3_ADD_ENV,
	TYPE_BLEND3_MUL,
	TYPE_BLEND3_MUL_ENV,
	TYPE_BLEND3_ALPHA,
	TYPE_BLEND3_ALPHA_ENV,
	TYPE_BLEND3_ONE_MINUS_ALPHA,
	TYPE_BLEND3_ONE_MINUS_ALPHA_ENV,
	TYPE_BLEND3_MIX_ALPHA,
	TYPE_BLEND3_MIX_ALPHA_ENV,
	TYPE_BLEND3_MIX_ONE_MINUS_ALPHA,
	TYPE_BLEND3_MIX_ONE_MINUS_ALPHA_ENV,

	TYPE_BLEND3_DST_COLOR_SRC_ALPHA,
	TYPE_BLEND3_DST_COLOR_SRC_ALPHA_ENV,

	TYPE_GENERIC_END = TYPE_BLEND3_MIX_ONE_MINUS_ALPHA_ENV
} Vk_Shader_Type;

typedef enum {
	SHADOW_DISABLED,
	SHADOW_EDGES,
	SHADOW_FS_QUAD
} Vk_Shadow_Phase;

typedef enum {
	TRIANGLE_LIST = 0,
	TRIANGLE_STRIP,
	LINE_LIST,
	POINT_LIST
} Vk_Primitive_Topology;

typedef enum {
	DEPTH_RANGE_NORMAL,
	DEPTH_RANGE_ZERO,
	DEPTH_RANGE_ONE,
	DEPTH_RANGE_WEAPON,
	DEPTH_RANGE_COUNT
} Vk_Depth_Range;

typedef struct {
	VkSamplerAddressMode address_mode;
	int gl_mag_filter;
	int gl_min_filter;
	qboolean max_lod_1_0;
	qboolean noAnisotropy;
	qboolean ui;
} Vk_Sampler_Def;

typedef enum {
	RENDER_PASS_MAIN = 0,
	RENDER_PASS_SCREENMAP,
	RENDER_PASS_POST_BLOOM,
	RENDER_PASS_COUNT
} renderPass_t;

typedef struct {
	Vk_Shader_Type shader_type;
	unsigned int state_bits;
	cullType_t face_culling;
	qboolean polygon_offset;
	qboolean mirror;
	Vk_Shadow_Phase shadow_phase;
	Vk_Primitive_Topology primitives;
	int line_width;
	int fog_stage;
	int abs_light;
	int allow_discard;
	int acff;
	struct {
		byte rgb;
		byte alpha;
	} color;
} Vk_Pipeline_Def;

typedef struct vkUniform_s {
	vec4_t eyePos;
	union {
		struct {
			vec4_t pos;
			vec4_t color;
			vec4_t vector;
		} light;
		struct {
			vec4_t color[3];
		} ent;
	};
	vec4_t fogDistanceVector;
	vec4_t fogDepthVector;
	vec4_t fogEyeT;
	vec4_t fogColor;
} vkUniform_t;

typedef struct vk_tess_s {
	qboolean waitForFence;
	VkBuffer vertex_buffer;
	byte *vertex_buffer_ptr;
	uint32_t vertex_buffer_offset;
	VkDescriptorSet uniform_descriptor;
	uint32_t uniform_read_offset;
	Vk_Depth_Range depth_range;
} vk_tess_t;

typedef struct {
	VkDevice device;
	VkSurfaceFormatKHR present_format;

	struct {
		VkDescriptorSet color_descriptor;
	} screenMap;

	struct {
		VkImage image;
	} capture;

	vk_tess_t *cmd;

	struct {
		byte *buffer_ptr;
	} storage;

	uint32_t uniform_item_size;
	uint32_t uniform_alignment;
	uint32_t storage_alignment;

	struct {
		VkBuffer vertex_buffer;
	} vbo;

	VkDeviceSize geometry_buffer_size;

	struct {
		VkDeviceSize vertex_buffer_max;
		uint32_t push_size_max;
	} stats;

	uint32_t pipelines_count;
	uint32_t pipelines_world_base;
	int32_t pipeline_create_count;

	uint32_t skybox_pipeline;

	uint32_t shadow_volume_pipelines[2][2];
	uint32_t shadow_finish_pipeline;

	uint32_t fog_pipelines[2][3][2];

#ifdef USE_LEGACY_DLIGHTS
	uint32_t dlight_pipelines[2][3][2];
#endif

#ifdef USE_PMLIGHT
	uint32_t dlight_pipelines_x[3][2][2][2];
	uint32_t dlight1_pipelines_x[3][2][2][2];
#endif

	uint32_t tris_debug_pipeline;
	uint32_t tris_mirror_debug_pipeline;
	uint32_t tris_debug_green_pipeline;
	uint32_t tris_mirror_debug_green_pipeline;
	uint32_t tris_debug_red_pipeline;
	uint32_t tris_mirror_debug_red_pipeline;

	uint32_t normals_debug_pipeline;
	uint32_t surface_debug_pipeline_solid;
	uint32_t surface_debug_pipeline_outline;
	uint32_t images_debug_pipeline;
	uint32_t images_debug_pipeline2;
	uint32_t surface_beam_pipeline;
	uint32_t surface_axis_pipeline;
	uint32_t dot_pipeline;

	VkRect2D bloomRects[2][VK_BLOOM_RECTS];
	uint32_t bloomRectCount[2];
	qboolean bloomRectsReady;

	qboolean active;
	qboolean fragmentStores;

	VkFormat color_format;
	VkFormat capture_format;
	VkFormat depth_format;

	qboolean clearAttachment;
	qboolean fboActive;
	qboolean offscreenRender;

	renderPass_t renderPassIndex;
	uint32_t maxBoundDescriptorSets;

	struct {
		int filter_min;
		int filter_max;
	} samplers;

	char driverNote[200];
} Vk_Instance;

typedef struct {
	int num_image_chunks;
	int dirty_depth_attachment;
	float modelview_transform[16];
} Vk_World;

#define VKimp_Init     MTLimp_Init
#define VKimp_Shutdown MTLimp_Shutdown
#define VKimp_Probe    MTLimp_Probe

#define vk                mtl_state
#define vk_world          mtl_world
#define VkInfo_f          MtlInfo_f
#define VK_LightingPass   MTL_LightingPass
#define VK_PushUniform    MTL_PushUniform
#define VK_SetFogParams   MTL_SetFogParams
#define VK_SetLightParams MTL_SetLightParams
#define vk_ortho          mtl_ortho

#define vk_initialize                     mtl_initialize
#define vk_init_descriptors               mtl_init_descriptors
#define vk_shutdown                       mtl_shutdown
#define vk_release_resources              mtl_release_resources
#define vk_wait_idle                      mtl_wait_idle
#define vk_flush_upload_batch             mtl_flush_upload_batch
#define vk_set_upload_batch               mtl_set_upload_batch
#define vk_queue_wait_idle                mtl_queue_wait_idle
#define vk_create_image                   mtl_create_image
#define vk_upload_image_data              mtl_upload_image_data
#define vk_can_upload_in_frame            mtl_can_upload_in_frame
#define vk_upload_alpha_in_frame          mtl_upload_alpha_in_frame
#define vk_upload_video_in_frame          mtl_upload_video_in_frame
#define vk_update_descriptor_set          mtl_update_descriptor_set
#define vk_destroy_image_resources        mtl_destroy_image_resources
#define vk_update_attachment_descriptors  mtl_update_attachment_descriptors
#define vk_destroy_samplers               mtl_destroy_samplers
#define vk_find_pipeline_ext              mtl_find_pipeline_ext
#define vk_get_pipeline_def               mtl_get_pipeline_def
#define vk_create_post_process_pipeline   mtl_create_post_process_pipeline
#define vk_create_pipelines               mtl_create_pipelines
#define vk_clear_color                    mtl_clear_color
#define vk_clear_depth                    mtl_clear_depth
#define vk_window_resized                 mtl_window_resized
#define vk_swapchain_ready                mtl_swapchain_ready
#define vk_begin_frame                    mtl_begin_frame
#define vk_end_frame                      mtl_end_frame
#define vk_present_frame                  mtl_present_frame
#define vk_end_render_pass                mtl_end_render_pass
#define vk_begin_main_render_pass         mtl_begin_main_render_pass
#define vk_ql_bloom                       mtl_ql_bloom
#define vk_bloom_wanted                   mtl_bloom_wanted
#define vk_low_latency_input              mtl_low_latency_input
#define vk_low_latency_flash              mtl_low_latency_flash
#define vk_bind_pipeline                  mtl_bind_pipeline
#define vk_bind_index                     mtl_bind_index
#define vk_bind_index_ext                 mtl_bind_index_ext
#define vk_bind_geometry                  mtl_bind_geometry
#define vk_bind_lighting                  mtl_bind_lighting
#define vk_draw_geometry                  mtl_draw_geometry
#define vk_draw_dot                       mtl_draw_dot
#define vk_read_pixels                    mtl_read_pixels
#define vk_bloom                          mtl_bloom
#define vk_alloc_vbo                      mtl_alloc_vbo
#define vk_update_mvp                     mtl_update_mvp
#define vk_tess_index                     mtl_tess_index
#define vk_bind_index_buffer              mtl_bind_index_buffer
#define vk_draw_indexed                   mtl_draw_indexed
#define vk_reset_descriptor               mtl_reset_descriptor
#define vk_update_descriptor              mtl_update_descriptor
#define vk_update_descriptor_offset       mtl_update_descriptor_offset
#define vk_update_post_process_pipelines  mtl_update_post_process_pipelines
#define vk_format_string                  mtl_format_string

void     VKimp_Init( glconfig_t *config );
void     VKimp_Shutdown( qboolean unloadDLL );
qboolean VKimp_Probe( char *reason, int reasonSize );
void    *MTLimp_GetLayer( void );

void     vk_initialize( void );
void     vk_init_descriptors( void );
void     vk_shutdown( refShutdownCode_t code );
void     vk_release_resources( void );

void     vk_wait_idle( void );
void     vk_flush_upload_batch( void );
void     vk_set_upload_batch( qboolean enable );
void     vk_queue_wait_idle( void );

void     vk_create_image( image_t *image, int width, int height, int mip_levels );
void     vk_upload_image_data( image_t *image, int x, int y, int width, int height, int miplevels, byte *pixels, int size, qboolean update );
qboolean vk_can_upload_in_frame( const image_t *image );
void     vk_upload_alpha_in_frame( image_t *image, int x, int y, int width, int height, const byte *alpha );
qboolean vk_upload_video_in_frame( image_t *image, int width, int height, const byte *pixels );
void     vk_update_descriptor_set( image_t *image, qboolean mipmap );
void     vk_destroy_image_resources( VkImage *image, VkImageView *imageView );
void     vk_update_attachment_descriptors( void );
void     vk_destroy_samplers( void );

uint32_t vk_find_pipeline_ext( uint32_t base, const Vk_Pipeline_Def *def, qboolean use );
void     vk_get_pipeline_def( uint32_t pipeline, Vk_Pipeline_Def *def );

void     vk_create_post_process_pipeline( int program_index, uint32_t width, uint32_t height );
void     vk_create_pipelines( void );

void     vk_clear_color( const vec4_t color );
void     vk_clear_depth( qboolean clear_stencil );
void     vk_window_resized( void );
qboolean vk_swapchain_ready( void );
void     vk_begin_frame( void );
void     vk_end_frame( void );
void     vk_present_frame( void );

void     vk_end_render_pass( void );
void     vk_begin_main_render_pass( void );
qboolean vk_ql_bloom( void );
qboolean vk_bloom_wanted( void );
void     vk_low_latency_input( void );
void     vk_low_latency_flash( void );

void     vk_bind_pipeline( uint32_t pipeline );
void     vk_bind_index( void );
void     vk_bind_index_ext( const int numIndexes, const uint32_t *indexes );
void     vk_bind_geometry( uint32_t flags );
void     vk_bind_lighting( int stage, int bundle );
void     vk_draw_geometry( Vk_Depth_Range depth_range, qboolean indexed );
void     vk_draw_dot( uint32_t storage_offset );

void     vk_read_pixels( byte *buffer, uint32_t width, uint32_t height );
qboolean vk_bloom( void );

qboolean vk_alloc_vbo( const byte *vbo_data, int vbo_size );
void     vk_update_mvp( const float *m );

uint32_t vk_tess_index( uint32_t numIndexes, const void *src );
void     vk_bind_index_buffer( VkBuffer buffer, uint32_t offset );
#ifdef USE_VBO
void     vk_draw_indexed( uint32_t indexCount, uint32_t firstIndex );
#endif
void     vk_reset_descriptor( int index );
void     vk_update_descriptor( int index, VkDescriptorSet descriptor );
void     vk_update_descriptor_offset( int index, uint32_t offset );

void     vk_update_post_process_pipelines( void );
const char *vk_format_string( VkFormat format );

void     VBO_PrepareQueues( void );
void     VBO_RenderIBOItems( void );
void     VBO_ClearQueue( void );

extern Vk_Instance vk;
extern Vk_World    vk_world;
