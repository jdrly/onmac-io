#include "tr_local.h"
#include "mtl_shaders.h"

#include <stdlib.h>
#include <string.h>

typedef struct {
	uint64_t frames;
	uint64_t draws;
	uint64_t indexed_draws;
	uint64_t images_created;
	uint64_t image_uploads;
	uint64_t vbo_allocs;
	uint64_t pipelines_found;
	uint64_t pipelines_created;
	uint64_t clears;
	uint64_t bloom_calls;
	uint64_t flare_dots;
} mtl_null_stats_t;

static vk_tess_t        s_tess[NUM_COMMAND_BUFFERS];
static byte            *s_geom_buf[NUM_COMMAND_BUFFERS];
static byte            *s_storage_buf;
static Vk_Pipeline_Def  s_pipelines[MAX_VK_PIPELINES];
static uintptr_t        s_next_image_id = 1;
static uintptr_t        s_next_desc_id = 1;
static uint32_t         s_frame_depth = 0;
static int              s_cmd_index = 0;
static mtl_null_stats_t s_stats;

static void mtl_null_free_buffers( void ) {
	int i;

	for ( i = 0; i < NUM_COMMAND_BUFFERS; i++ ) {
		free( s_geom_buf[i] );
		s_geom_buf[i] = NULL;
		Com_Memset( &s_tess[i], 0, sizeof( s_tess[i] ) );
	}
	free( s_storage_buf );
	s_storage_buf = NULL;
	vk.storage.buffer_ptr = NULL;
}

static uint32_t mtl_null_alloc_pipeline( const Vk_Pipeline_Def *def ) {
	uint32_t index;

	if ( vk.pipelines_count >= MAX_VK_PIPELINES ) {
		return 0;
	}

	index = vk.pipelines_count++;
	Com_Memcpy( &s_pipelines[index], def, sizeof( *def ) );
	vk.pipeline_create_count++;
	s_stats.pipelines_created++;
	return index;
}

void vk_initialize( void ) {
	int i;

	Com_Memset( &vk, 0, sizeof( vk ) );
	Com_Memset( &vk_world, 0, sizeof( vk_world ) );
	Com_Memset( &s_stats, 0, sizeof( s_stats ) );
	Com_Memset( s_pipelines, 0, sizeof( s_pipelines ) );
	s_next_image_id = 1;
	s_next_desc_id = 1;
	s_frame_depth = 0;
	s_cmd_index = 0;

	vk.geometry_buffer_size = VERTEX_BUFFER_SIZE;
	vk.uniform_alignment = 256;
	vk.uniform_item_size = PAD( (uint32_t)sizeof( vkUniform_t ), vk.uniform_alignment );
	vk.storage_alignment = 256;

	for ( i = 0; i < NUM_COMMAND_BUFFERS; i++ ) {
		free( s_geom_buf[i] );
		s_geom_buf[i] = (byte *)calloc( 1, (size_t)vk.geometry_buffer_size );
		if ( !s_geom_buf[i] ) {
			mtl_null_free_buffers();
			ri.Error( ERR_FATAL, "mtl_initialize: failed to allocate geometry scratch buffer" );
		}
		Com_Memset( &s_tess[i], 0, sizeof( s_tess[i] ) );
		s_tess[i].vertex_buffer = (VkBuffer)(uintptr_t)( i + 1 );
		s_tess[i].vertex_buffer_ptr = s_geom_buf[i];
		s_tess[i].uniform_descriptor = (VkDescriptorSet)(uintptr_t)( i + 1 );
		s_tess[i].depth_range = DEPTH_RANGE_COUNT;
	}

	free( s_storage_buf );
	s_storage_buf = (byte *)calloc( MAX_FLARES, vk.storage_alignment );
	if ( !s_storage_buf ) {
		mtl_null_free_buffers();
		ri.Error( ERR_FATAL, "mtl_initialize: failed to allocate flare storage scratch buffer" );
	}
	vk.storage.buffer_ptr = s_storage_buf;

	vk.cmd = &s_tess[0];
	vk.device = (VkDevice)(uintptr_t)1;
	vk.vbo.vertex_buffer = (VkBuffer)(uintptr_t)0x100;
	vk.screenMap.color_descriptor = (VkDescriptorSet)(uintptr_t)0x200;

	vk.present_format.format = VK_FORMAT_B8G8R8A8_UNORM;
	vk.color_format = VK_FORMAT_B8G8R8A8_UNORM;
	vk.capture_format = VK_FORMAT_B8G8R8A8_UNORM;
	vk.depth_format = VK_FORMAT_D32_SFLOAT_S8_UINT;

	vk.maxBoundDescriptorSets = 8;
	vk.clearAttachment = qtrue;
	vk.fboActive = qtrue;
	vk.fragmentStores = qtrue;
	vk.offscreenRender = ( MTLimp_GetLayer() == NULL ) ? qtrue : qfalse;
	vk.renderPassIndex = RENDER_PASS_MAIN;
	vk.active = qtrue;

	Q_strncpyz( glConfig.vendor_string, "renderermtl", sizeof( glConfig.vendor_string ) );
	Q_strncpyz( glConfig.renderer_string, "renderermtl-null (Metal scaffold)", sizeof( glConfig.renderer_string ) );
	Q_strncpyz( glConfig.version_string, "Metal-null 0.1", sizeof( glConfig.version_string ) );
	Q_strncpyz( glConfig.extensions_string, "MTL_null_scaffold", sizeof( glConfig.extensions_string ) );
	glConfig.maxTextureSize = MAX_TEXTURE_SIZE;
	glConfig.numTextureUnits = MAX_TEXTURE_UNITS;
	glConfig.textureCompression = TC_NONE;
	glConfig.textureEnvAddAvailable = qtrue;

	ri.Cvar_Set( "r_gl_vendor", glConfig.vendor_string );
	ri.Cvar_Set( "r_gl_renderer", glConfig.renderer_string );

	Com_sprintf( vk.driverNote, sizeof( vk.driverNote ),
		"renderermtl: null recording backend active (layer=%s, shaders=%u)\n",
		MTLimp_GetLayer() ? "present" : "offscreen",
		(unsigned int)mtl_shader_variant_count() );
}

void vk_init_descriptors( void ) {
	if ( !vk.screenMap.color_descriptor ) {
		vk.screenMap.color_descriptor = (VkDescriptorSet)(uintptr_t)0x200;
	}
}

void vk_shutdown( refShutdownCode_t code ) {
	(void)code;
	if ( vk.active ) {
		ri.Printf( PRINT_ALL,
			"renderermtl-null shutdown: frames=%llu draws=%llu indexed=%llu images=%llu uploads=%llu vbos=%llu pipelines=%u blooms=%llu flares=%llu\n",
			(unsigned long long)s_stats.frames,
			(unsigned long long)s_stats.draws,
			(unsigned long long)s_stats.indexed_draws,
			(unsigned long long)s_stats.images_created,
			(unsigned long long)s_stats.image_uploads,
			(unsigned long long)s_stats.vbo_allocs,
			vk.pipelines_count,
			(unsigned long long)s_stats.bloom_calls,
			(unsigned long long)s_stats.flare_dots );
	}
	mtl_null_free_buffers();
	vk.cmd = NULL;
	vk.device = VK_NULL_HANDLE;
	vk.active = qfalse;
}

void vk_release_resources( void ) {
	vk.pipelines_count = vk.pipelines_world_base;
}

void vk_wait_idle( void ) {
}

void vk_flush_upload_batch( void ) {
}

void vk_set_upload_batch( qboolean enable ) {
	(void)enable;
}

void vk_queue_wait_idle( void ) {
}

void vk_create_image( image_t *image, int width, int height, int mip_levels ) {
	(void)width;
	(void)height;
	(void)mip_levels;
	if ( !image ) {
		return;
	}
	image->handle = (VkImage)( s_next_image_id++ );
	image->view = (VkImageView)image->handle;
	s_stats.images_created++;
}

void vk_upload_image_data( image_t *image, int x, int y, int width, int height, int miplevels, byte *pixels, int size, qboolean update ) {
	(void)image;
	(void)x;
	(void)y;
	(void)width;
	(void)height;
	(void)miplevels;
	(void)pixels;
	(void)size;
	(void)update;
	s_stats.image_uploads++;
}

qboolean vk_can_upload_in_frame( const image_t *image ) {
	if ( !image || image->handle == VK_NULL_HANDLE ) {
		return qfalse;
	}
	return ( image->internalFormat == VK_FORMAT_R8G8B8A8_UNORM ||
	         image->internalFormat == VK_FORMAT_B8G8R8A8_UNORM ) ? qtrue : qfalse;
}

void vk_upload_alpha_in_frame( image_t *image, int x, int y, int width, int height, const byte *alpha ) {
	(void)image;
	(void)x;
	(void)y;
	(void)width;
	(void)height;
	(void)alpha;
	s_stats.image_uploads++;
}

qboolean vk_upload_video_in_frame( image_t *image, int width, int height, const byte *pixels ) {
	(void)pixels;
	if ( !vk_can_upload_in_frame( image ) || width != image->width || height != image->height ) {
		return qfalse;
	}
	s_stats.image_uploads++;
	return qtrue;
}

void vk_update_descriptor_set( image_t *image, qboolean mipmap ) {
	(void)mipmap;
	if ( !image ) {
		return;
	}
	if ( image->descriptor == VK_NULL_HANDLE ) {
		image->descriptor = (VkDescriptorSet)( s_next_desc_id++ );
	}
}

void vk_destroy_image_resources( VkImage *image, VkImageView *imageView ) {
	if ( image ) {
		*image = VK_NULL_HANDLE;
	}
	if ( imageView ) {
		*imageView = VK_NULL_HANDLE;
	}
}

void vk_update_attachment_descriptors( void ) {
}

void vk_destroy_samplers( void ) {
}

uint32_t vk_find_pipeline_ext( uint32_t base, const Vk_Pipeline_Def *def, qboolean use ) {
	uint32_t index;

	(void)use;
	if ( !def ) {
		return 0;
	}
	s_stats.pipelines_found++;

	for ( index = base; index < vk.pipelines_count; index++ ) {
		if ( memcmp( &s_pipelines[index], def, sizeof( *def ) ) == 0 ) {
			return index;
		}
	}

	return mtl_null_alloc_pipeline( def );
}

void vk_get_pipeline_def( uint32_t pipeline, Vk_Pipeline_Def *def ) {
	if ( !def ) {
		return;
	}
	if ( pipeline >= vk.pipelines_count ) {
		Com_Memset( def, 0, sizeof( *def ) );
	} else {
		Com_Memcpy( def, &s_pipelines[pipeline], sizeof( *def ) );
	}
}

void vk_create_post_process_pipeline( int program_index, uint32_t width, uint32_t height ) {
	(void)program_index;
	(void)width;
	(void)height;
}

void vk_create_pipelines( void ) {
	Vk_Pipeline_Def def;

	Com_Memset( &def, 0, sizeof( def ) );
	if ( vk.pipelines_count == 0 ) {
		def.shader_type = TYPE_SIGNLE_TEXTURE;
		vk.skybox_pipeline = mtl_null_alloc_pipeline( &def );
	}
	vk.pipelines_world_base = vk.pipelines_count;
}

void vk_clear_color( const vec4_t color ) {
	(void)color;
	s_stats.clears++;
}

void vk_clear_depth( qboolean clear_stencil ) {
	(void)clear_stencil;
	s_stats.clears++;
}

void vk_window_resized( void ) {
}

qboolean vk_swapchain_ready( void ) {
	return vk.active ? qtrue : qfalse;
}

void vk_begin_frame( void ) {
	if ( s_frame_depth++ > 0 ) {
		return;
	}
	vk.cmd = &s_tess[s_cmd_index];
	vk.cmd->vertex_buffer_offset = 0;
	vk.cmd->uniform_read_offset = 0;
	vk.cmd->depth_range = DEPTH_RANGE_COUNT;
	vk.cmd->waitForFence = qtrue;
}

void vk_end_frame( void ) {
	if ( s_frame_depth == 0 ) {
		return;
	}
	if ( --s_frame_depth > 0 ) {
		return;
	}
	if ( vk.cmd && vk.cmd->vertex_buffer_offset > vk.stats.vertex_buffer_max ) {
		vk.stats.vertex_buffer_max = vk.cmd->vertex_buffer_offset;
	}
	s_stats.frames++;
}

void vk_present_frame( void ) {
	s_cmd_index = ( s_cmd_index + 1 ) % NUM_COMMAND_BUFFERS;
	vk.cmd = &s_tess[s_cmd_index];
	GLimp_EndFrame();
}

void vk_end_render_pass( void ) {
}

void vk_begin_main_render_pass( void ) {
	vk.renderPassIndex = RENDER_PASS_MAIN;
}

qboolean vk_ql_bloom( void ) {
	if ( !vk.fboActive || vk.renderPassIndex == RENDER_PASS_SCREENMAP ) {
		return qfalse;
	}
	s_stats.bloom_calls++;
	backEnd.doneBloom = qtrue;
	return qtrue;
}

qboolean vk_bloom_wanted( void ) {
	if ( !vk.fboActive ) {
		return qfalse;
	}
	if ( r_bloom && r_bloom->integer ) {
		return qtrue;
	}
	if ( r_enablePostProcess && r_enablePostProcess->integer &&
	     r_enableBloom && r_enableBloom->integer ) {
		return qtrue;
	}
	return qfalse;
}

void vk_low_latency_input( void ) {
}

void vk_low_latency_flash( void ) {
}

void vk_bind_pipeline( uint32_t pipeline ) {
	(void)pipeline;
}

void vk_bind_index( void ) {
}

void vk_bind_index_ext( const int numIndexes, const uint32_t *indexes ) {
	(void)numIndexes;
	(void)indexes;
}

void vk_bind_geometry( uint32_t flags ) {
	(void)flags;
}

void vk_bind_lighting( int stage, int bundle ) {
	(void)stage;
	(void)bundle;
}

void vk_draw_geometry( Vk_Depth_Range depth_range, qboolean indexed ) {
	if ( vk.cmd ) {
		vk.cmd->depth_range = depth_range;
	}
#ifdef USE_VBO
	if ( tess.vboIndex ) {
		VBO_RenderIBOItems();
		return;
	}
#endif
	(void)indexed;
	s_stats.draws++;
}

void vk_draw_dot( uint32_t storage_offset ) {
	(void)storage_offset;
	s_stats.flare_dots++;
	s_stats.draws++;
}

void vk_read_pixels( byte *buffer, uint32_t width, uint32_t height ) {
	if ( buffer && width > 0 && height > 0 ) {
		Com_Memset( buffer, 0, (size_t)width * (size_t)height * 4 );
	}
}

qboolean vk_bloom( void ) {
	return vk_ql_bloom();
}

qboolean vk_alloc_vbo( const byte *vbo_data, int vbo_size ) {
	(void)vbo_data;
	if ( vbo_size <= 0 ) {
		return qfalse;
	}
	s_stats.vbo_allocs++;
	return qtrue;
}

void vk_update_mvp( const float *m ) {
	(void)m;
}

uint32_t vk_tess_index( uint32_t numIndexes, const void *src ) {
	uint32_t offset;
	uint32_t size;

	if ( !vk.cmd || !vk.cmd->vertex_buffer_ptr ) {
		return ~0U;
	}
	offset = vk.cmd->vertex_buffer_offset;
	size = numIndexes * (uint32_t)sizeof( tess.indexes[0] );
	if ( offset + size > vk.geometry_buffer_size ) {
		return ~0U;
	}
	if ( src && size > 0 ) {
		Com_Memcpy( vk.cmd->vertex_buffer_ptr + offset, src, size );
	}
	vk.cmd->vertex_buffer_offset = offset + size;
	return offset;
}

void vk_bind_index_buffer( VkBuffer buffer, uint32_t offset ) {
	(void)buffer;
	(void)offset;
}

#ifdef USE_VBO
void vk_draw_indexed( uint32_t indexCount, uint32_t firstIndex ) {
	(void)indexCount;
	(void)firstIndex;
	s_stats.indexed_draws++;
}
#endif

void vk_reset_descriptor( int index ) {
	(void)index;
}

void vk_update_descriptor( int index, VkDescriptorSet descriptor ) {
	(void)index;
	(void)descriptor;
}

void vk_update_descriptor_offset( int index, uint32_t offset ) {
	(void)index;
	(void)offset;
}

void vk_update_post_process_pipelines( void ) {
}

const char *vk_format_string( VkFormat format ) {
	switch ( format ) {
		case VK_FORMAT_B8G8R8A8_UNORM:        return "BGRA8_UNORM";
		case VK_FORMAT_R8G8B8A8_UNORM:        return "RGBA8_UNORM";
		case VK_FORMAT_R8G8B8_UNORM:          return "RGB8_UNORM";
		case VK_FORMAT_B4G4R4A4_UNORM_PACK16: return "BGRA4_UNORM";
		case VK_FORMAT_A1R5G5B5_UNORM_PACK16: return "A1RGB5_UNORM";
		case VK_FORMAT_R16G16B16A16_SFLOAT:   return "RGBA16_SFLOAT";
		case VK_FORMAT_D32_SFLOAT:            return "D32_SFLOAT";
		case VK_FORMAT_D24_UNORM_S8_UINT:     return "D24_UNORM_S8_UINT";
		case VK_FORMAT_D32_SFLOAT_S8_UINT:    return "D32_SFLOAT_S8_UINT";
		default:                              return "UNDEFINED";
	}
}
