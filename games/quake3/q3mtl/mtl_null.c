#include "tr_local.h"
#include "mtl_shaders.h"

#include <math.h>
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
	uint64_t pso_after_frame1;
	uint64_t clears;
	uint64_t bloom_calls;
	uint64_t flare_dots;
	uint64_t sky_draws;
	uint64_t merged_lightmaps;
	uint64_t merged_lm_uploads;
	uint64_t fog_draws;
	uint64_t dlight_legacy_draws;
	uint64_t dlight_pm_draws;
	uint64_t portal_draws;
	uint64_t screenmap_passes;
	uint64_t shadow_volume_draws;
	uint64_t shadow_finish_draws;
	uint64_t cinematic_uploads;
	uint64_t wireframe_draws;
	uint64_t readbacks;
	uint64_t present_pass;
	uint64_t present_bypass;
	uint64_t present_inplace;
	uint64_t present_color_allocs;
	uint64_t render_encoders;
} mtl_null_stats_t;

static vk_tess_t        s_tess[NUM_COMMAND_BUFFERS];
static byte            *s_geom_buf[NUM_COMMAND_BUFFERS];
static byte            *s_storage_buf;
static Vk_Pipeline_Def  s_pipelines[MAX_VK_PIPELINES];
static uintptr_t        s_next_image_id = 1;
static uintptr_t        s_next_desc_id = 1;
static uint32_t         s_frame_depth = 0;
static int              s_cmd_index = 0;
static uint32_t         s_current_pipeline = 0;
static qboolean         s_current_pipeline_valid = qfalse;
static qboolean         s_color_drawn = qfalse;
static qboolean         s_screenmap_drawn = qfalse;
static qboolean         s_encoder_open = qfalse;
static qboolean         s_encoder_is_screenmap = qfalse;
static qboolean         s_force_present_pass = qfalse;
static qboolean         s_inplace_gamma_enabled = qtrue;
static qboolean         s_present_color_allocated[NUM_COMMAND_BUFFERS];
static mtl_null_stats_t s_stats;

static int              s_live_geom_buffers = 0;
static int              s_live_storage_buffers = 0;
static int              s_live_images = 0;
static int              s_live_vbos = 0;
static uint64_t         s_init_count = 0;

static void mtl_null_free_buffers( void ) {
	int i;

	for ( i = 0; i < NUM_COMMAND_BUFFERS; i++ ) {
		if ( s_geom_buf[i] ) {
			free( s_geom_buf[i] );
			s_geom_buf[i] = NULL;
			if ( s_live_geom_buffers > 0 ) {
				s_live_geom_buffers--;
			}
		}
		s_present_color_allocated[i] = qfalse;
		Com_Memset( &s_tess[i], 0, sizeof( s_tess[i] ) );
	}
	if ( s_storage_buf ) {
		free( s_storage_buf );
		s_storage_buf = NULL;
		if ( s_live_storage_buffers > 0 ) {
			s_live_storage_buffers--;
		}
	}
	vk.storage.buffer_ptr = NULL;
	s_live_vbos = 0;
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
	if ( s_stats.frames >= 1 && s_frame_depth > 0 ) {
		s_stats.pso_after_frame1++;
	}
	return index;
}

static qboolean mtl_null_find_screenmap_drawsurfs( void ) {
	const void *curCmd;
	const drawBufferCommand_t *db_cmd;
	const drawSurfsCommand_t *ds_cmd;

	if ( !backEndData ) {
		return qfalse;
	}
	curCmd = &backEndData->commands.cmds;
	for ( ;; ) {
		curCmd = PADP( curCmd, sizeof( void * ) );
		switch ( *(const int *)curCmd ) {
			case RC_DRAW_BUFFER:
				db_cmd = (const drawBufferCommand_t *)curCmd;
				curCmd = (const void *)( db_cmd + 1 );
				break;
			case RC_DRAW_SURFS:
				ds_cmd = (const drawSurfsCommand_t *)curCmd;
				return ds_cmd->refdef.needScreenMap;
			default:
				return qfalse;
		}
	}
}

static void mtl_null_ensure_encoder( void ) {
	qboolean is_screenmap;

	if ( s_encoder_open ) {
		return;
	}
	is_screenmap = ( vk.renderPassIndex == RENDER_PASS_SCREENMAP ) ? qtrue : qfalse;
	s_encoder_open = qtrue;
	s_encoder_is_screenmap = is_screenmap;
	s_stats.render_encoders++;
	if ( is_screenmap ) {
		if ( !s_screenmap_drawn ) {
			s_stats.screenmap_passes++;
		}
		s_screenmap_drawn = qtrue;
	} else {
		s_color_drawn = qtrue;
	}
}

static void mtl_null_end_encoder( void ) {
	s_encoder_open = qfalse;
	s_encoder_is_screenmap = qfalse;
}

static qboolean mtl_null_present_pass_needed( void ) {
	float gamma_val;
	float ob_scale;
	float grey;
	int dither;
	int rw, rh, ww, wh;

	if ( r_hdr && r_hdr->integer > 0 ) {
		return qtrue;
	}
	rw = glConfig.vidWidth > 0 ? glConfig.vidWidth : 640;
	rh = glConfig.vidHeight > 0 ? glConfig.vidHeight : 480;
	ww = gls.windowWidth > 0 ? gls.windowWidth : rw;
	wh = gls.windowHeight > 0 ? gls.windowHeight : rh;
	if ( rw != ww || rh != wh ) {
		return qtrue;
	}
	if ( !vk.fboActive ) {
		return qfalse;
	}
	gamma_val = ( r_gamma && r_gamma->value > 0.0f ) ? ( 1.0f / r_gamma->value ) : 1.0f;
	ob_scale = (float)( 1 << tr.overbrightBits );
	grey = r_greyscale ? r_greyscale->value : 0.0f;
	dither = r_dither ? r_dither->integer : 0;
	if ( fabsf( gamma_val - 1.0f ) > 1e-5f ||
	     fabsf( ob_scale - 1.0f ) > 1e-5f ||
	     fabsf( grey ) > 1e-5f ||
	     dither != 0 ) {
		return qtrue;
	}
	return qfalse;
}

static qboolean mtl_null_present_inplace_ok( void ) {
	int rw, rh, ww, wh;

	if ( !s_inplace_gamma_enabled || !vk.fboActive ) {
		return qfalse;
	}
	if ( r_hdr && r_hdr->integer > 0 ) {
		return qfalse;
	}
	rw = glConfig.vidWidth > 0 ? glConfig.vidWidth : 640;
	rh = glConfig.vidHeight > 0 ? glConfig.vidHeight : 480;
	ww = gls.windowWidth > 0 ? gls.windowWidth : rw;
	wh = gls.windowHeight > 0 ? gls.windowHeight : rh;
	if ( rw != ww || rh != wh ) {
		return qfalse;
	}
	if ( r_renderScale && ( r_renderScale->integer == 2 || r_renderScale->integer == 4 ) ) {
		return qfalse;
	}
	return qtrue;
}

static void mtl_null_count_pipeline_draw( void ) {
	const Vk_Pipeline_Def *def;

	if ( !s_current_pipeline_valid || s_current_pipeline >= vk.pipelines_count ) {
		return;
	}
	def = &s_pipelines[s_current_pipeline];

	if ( !backEnd.projection2D && backEnd.viewParms.portalView != PV_NONE ) {
		s_stats.portal_draws++;
	}
	if ( def->shadow_phase == SHADOW_EDGES ) {
		s_stats.shadow_volume_draws++;
	} else if ( def->shadow_phase == SHADOW_FS_QUAD ) {
		s_stats.shadow_finish_draws++;
	}
	if ( ( def->state_bits & GLS_POLYMODE_LINE ) != 0 ) {
		s_stats.wireframe_draws++;
	}
	if ( s_current_pipeline == vk.skybox_pipeline ||
	     ( vk.cmd && vk.cmd->depth_range == DEPTH_RANGE_ONE ) ) {
		s_stats.sky_draws++;
	}
	if ( def->shader_type == TYPE_FOG_ONLY || def->fog_stage != 0 ) {
		s_stats.fog_draws++;
	}
	if ( def->shader_type == TYPE_SIGNLE_TEXTURE_LIGHTING ||
	     def->shader_type == TYPE_SIGNLE_TEXTURE_LIGHTING_LINEAR ) {
		s_stats.dlight_pm_draws++;
	}
#ifdef USE_LEGACY_DLIGHTS
	else if ( def->shader_type == TYPE_SIGNLE_TEXTURE &&
	          ( def->state_bits & GLS_DEPTHFUNC_EQUAL ) &&
	          ( ( def->state_bits & ( GLS_SRCBLEND_BITS | GLS_DSTBLEND_BITS ) ) == ( GLS_SRCBLEND_DST_COLOR | GLS_DSTBLEND_ONE ) ||
	            ( def->state_bits & ( GLS_SRCBLEND_BITS | GLS_DSTBLEND_BITS ) ) == ( GLS_SRCBLEND_ONE | GLS_DSTBLEND_ONE ) ) ) {
		int i, j, k;
		for ( i = 0; i < 2; i++ ) {
			for ( j = 0; j < 3; j++ ) {
				for ( k = 0; k < 2; k++ ) {
					if ( s_current_pipeline == vk.dlight_pipelines[i][j][k] ) {
						s_stats.dlight_legacy_draws++;
						return;
					}
				}
			}
		}
	}
#endif
}

void vk_initialize( void ) {
	int i;
	void *rawLayer;
	const char *forcePresEnv;
	const char *inplaceEnv;

	mtl_null_free_buffers();

	Com_Memset( &vk, 0, sizeof( vk ) );
	Com_Memset( &vk_world, 0, sizeof( vk_world ) );
	Com_Memset( &s_stats, 0, sizeof( s_stats ) );
	Com_Memset( s_pipelines, 0, sizeof( s_pipelines ) );
	s_next_image_id = 1;
	s_next_desc_id = 1;
	s_frame_depth = 0;
	s_cmd_index = 0;
	s_current_pipeline = 0;
	s_current_pipeline_valid = qfalse;
	s_color_drawn = qfalse;
	s_screenmap_drawn = qfalse;
	s_encoder_open = qfalse;
	s_encoder_is_screenmap = qfalse;
	s_init_count++;

	forcePresEnv = getenv( "Q3M_FORCE_PRESENT_PASS" );
	inplaceEnv = getenv( "Q3M_INPLACE_GAMMA" );
	s_force_present_pass = ( forcePresEnv && *forcePresEnv && strcmp( forcePresEnv, "0" ) != 0 ) ? qtrue : qfalse;
	s_inplace_gamma_enabled = ( !inplaceEnv || !*inplaceEnv || strcmp( inplaceEnv, "0" ) != 0 ) ? qtrue : qfalse;

	vk.geometry_buffer_size = VERTEX_BUFFER_SIZE;
	vk.uniform_alignment = 256;
	vk.uniform_item_size = PAD( (uint32_t)sizeof( vkUniform_t ), vk.uniform_alignment );
	vk.storage_alignment = 256;

	for ( i = 0; i < NUM_COMMAND_BUFFERS; i++ ) {
		s_geom_buf[i] = (byte *)calloc( 1, (size_t)vk.geometry_buffer_size );
		if ( !s_geom_buf[i] ) {
			mtl_null_free_buffers();
			ri.Error( ERR_FATAL, "mtl_initialize: failed to allocate geometry scratch buffer" );
		}
		s_live_geom_buffers++;
		s_present_color_allocated[i] = qfalse;
		Com_Memset( &s_tess[i], 0, sizeof( s_tess[i] ) );
		s_tess[i].vertex_buffer = (VkBuffer)(uintptr_t)( i + 1 );
		s_tess[i].vertex_buffer_ptr = s_geom_buf[i];
		s_tess[i].uniform_descriptor = (VkDescriptorSet)(uintptr_t)( i + 1 );
		s_tess[i].depth_range = DEPTH_RANGE_COUNT;
	}

	s_storage_buf = (byte *)calloc( MAX_FLARES, vk.storage_alignment );
	if ( !s_storage_buf ) {
		mtl_null_free_buffers();
		ri.Error( ERR_FATAL, "mtl_initialize: failed to allocate flare storage scratch buffer" );
	}
	s_live_storage_buffers++;
	vk.storage.buffer_ptr = s_storage_buf;

	rawLayer = ri.MTLimp_GetLayer ? ri.MTLimp_GetLayer() : NULL;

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
	vk.fillModeNonSolid = qtrue;
	vk.fragmentStores = qtrue;
	vk.offscreenRender = ( rawLayer == NULL ) ? qtrue : qfalse;
	vk.renderPassIndex = RENDER_PASS_MAIN;
	vk.active = qtrue;

	Q_strncpyz( glConfig.vendor_string, "q3mtl", sizeof( glConfig.vendor_string ) );
	Q_strncpyz( glConfig.renderer_string, "q3mtl-null (Metal scaffold)", sizeof( glConfig.renderer_string ) );
	Q_strncpyz( glConfig.version_string, "Metal-null 0.1", sizeof( glConfig.version_string ) );
	Q_strncpyz( glConfig.extensions_string, "MTL_null_scaffold", sizeof( glConfig.extensions_string ) );
	glConfig.maxTextureSize = MAX_TEXTURE_SIZE;
	glConfig.numTextureUnits = MAX_TEXTURE_UNITS;
	glConfig.textureCompression = TC_NONE;
	glConfig.textureEnvAddAvailable = qtrue;

	Com_sprintf( vk.driverNote, sizeof( vk.driverNote ),
		"q3mtl: null recording backend active (layer=%s, shaders=%u)\n",
		rawLayer ? "present" : "offscreen",
		(unsigned int)mtl_shader_variant_count() );
}

void vk_init_descriptors( void ) {
	if ( !vk.screenMap.color_descriptor ) {
		vk.screenMap.color_descriptor = (VkDescriptorSet)(uintptr_t)0x200;
	}
}

void vk_shutdown( refShutdownCode_t code ) {
	qboolean was_active = vk.active;
	uint32_t pipes_count = vk.pipelines_count;
	int pre_free_vbos = s_live_vbos;
	int leaks;
	int msaa_samples = ( r_ext_multisample && r_ext_multisample->integer > 0 ) ? r_ext_multisample->integer : 0;

	(void)code;
	mtl_null_end_encoder();
	mtl_null_free_buffers();
	vk.cmd = NULL;
	vk.device = VK_NULL_HANDLE;
	vk.active = qfalse;
	s_current_pipeline = 0;
	s_current_pipeline_valid = qfalse;

	leaks = s_live_geom_buffers + s_live_storage_buffers + s_live_images + pre_free_vbos;

	if ( was_active ) {
		const char *debugEnv = getenv( "Q3M_DEBUG" );
		const char *statsEnv = getenv( "Q3M_STATS" );
		qboolean verbose = ( ( debugEnv && *debugEnv && strcmp( debugEnv, "0" ) != 0 ) ||
		                     ( statsEnv && *statsEnv && atoi( statsEnv ) > 0 ) ) ? qtrue : qfalse;

		ri.Printf( verbose ? PRINT_ALL : PRINT_DEVELOPER,
			"q3mtl-null shutdown: frames=%llu draws=%llu indexed=%llu images=%llu uploads=%llu "
			"vbos=%llu pipelines=%u pso_after_frame1=%llu blooms=%llu flares=%llu "
			"sky_draws=%llu merged_lightmaps=%llu merged_lm_uploads=%llu overbright_bits=%d "
			"fog_draws=%llu dlight_legacy_draws=%llu dlight_pm_draws=%llu "
			"portal_draws=%llu screenmap_passes=%llu shadow_volume_draws=%llu shadow_finish_draws=%llu "
			"stencil_bits=%d cinematic_uploads=%llu wireframe_draws=%llu msaa_samples=%d readbacks=%llu "
			"present_pass=%llu present_bypass=%llu present_inplace=%llu present_color_allocs=%llu "
			"render_encoders=%llu restarts=%llu live_geom=%d live_storage=%d live_images=%d live_vbos=%d leaks=%d\n",
			(unsigned long long)s_stats.frames,
			(unsigned long long)s_stats.draws,
			(unsigned long long)s_stats.indexed_draws,
			(unsigned long long)s_stats.images_created,
			(unsigned long long)s_stats.image_uploads,
			(unsigned long long)s_stats.vbo_allocs,
			pipes_count,
			(unsigned long long)s_stats.pso_after_frame1,
			(unsigned long long)s_stats.bloom_calls,
			(unsigned long long)s_stats.flare_dots,
			(unsigned long long)s_stats.sky_draws,
			(unsigned long long)s_stats.merged_lightmaps,
			(unsigned long long)s_stats.merged_lm_uploads,
			tr.overbrightBits,
			(unsigned long long)s_stats.fog_draws,
			(unsigned long long)s_stats.dlight_legacy_draws,
			(unsigned long long)s_stats.dlight_pm_draws,
			(unsigned long long)s_stats.portal_draws,
			(unsigned long long)s_stats.screenmap_passes,
			(unsigned long long)s_stats.shadow_volume_draws,
			(unsigned long long)s_stats.shadow_finish_draws,
			glConfig.stencilBits,
			(unsigned long long)s_stats.cinematic_uploads,
			(unsigned long long)s_stats.wireframe_draws,
			msaa_samples,
			(unsigned long long)s_stats.readbacks,
			(unsigned long long)s_stats.present_pass,
			(unsigned long long)s_stats.present_bypass,
			(unsigned long long)s_stats.present_inplace,
			(unsigned long long)s_stats.present_color_allocs,
			(unsigned long long)s_stats.render_encoders,
			(unsigned long long)( s_init_count > 0 ? s_init_count - 1 : 0 ),
			s_live_geom_buffers,
			s_live_storage_buffers,
			s_live_images,
			pre_free_vbos,
			leaks );
	}
}

void vk_release_resources( void ) {
	vk.pipelines_count = vk.pipelines_world_base;
	s_live_vbos = 0;
}

void vk_wait_idle( void ) {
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
	if ( image->handle == VK_NULL_HANDLE ) {
		s_live_images++;
	}
	image->handle = (VkImage)( s_next_image_id++ );
	image->view = (VkImageView)image->handle;
	s_stats.images_created++;
	if ( image->imgName && strncmp( image->imgName, "*mergedLightmap", 15 ) == 0 ) {
		s_stats.merged_lightmaps++;
	}
}

void vk_upload_image_data( image_t *image, int x, int y, int width, int height, int miplevels, byte *pixels, int size, qboolean update ) {
	(void)x;
	(void)y;
	(void)width;
	(void)height;
	(void)miplevels;
	(void)pixels;
	(void)size;
	s_stats.image_uploads++;
	if ( image && image->imgName ) {
		if ( update && strncmp( image->imgName, "*mergedLightmap", 15 ) == 0 ) {
			s_stats.merged_lm_uploads++;
		}
		if ( strncmp( image->imgName, "*scratch", 8 ) == 0 ) {
			s_stats.cinematic_uploads++;
		}
	}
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
	if ( image && *image != VK_NULL_HANDLE ) {
		if ( s_live_images > 0 ) {
			s_live_images--;
		}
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
	unsigned int state_bits;
	Vk_Pipeline_Def def;

	{
		Com_Memset( &def, 0, sizeof( def ) );
		def.shader_type = TYPE_SIGNLE_TEXTURE_FIXED_COLOR;
		def.color.rgb = tr.identityLightByte;
		def.color.alpha = tr.identityLightByte;
		def.face_culling = CT_FRONT_SIDED;
		def.polygon_offset = qfalse;
		def.mirror = qfalse;
		vk.skybox_pipeline = vk_find_pipeline_ext( 0, &def, qtrue );
	}

	{
		cullType_t cull_types[2] = { CT_FRONT_SIDED, CT_BACK_SIDED };
		qboolean mirror_flags[2] = { qfalse, qtrue };
		int i, j;

		Com_Memset( &def, 0, sizeof( def ) );
		def.polygon_offset = qfalse;
		def.state_bits = 0;
		def.shader_type = TYPE_SIGNLE_TEXTURE;
		def.shadow_phase = SHADOW_EDGES;

		for ( i = 0; i < 2; i++ ) {
			def.face_culling = cull_types[i];
			for ( j = 0; j < 2; j++ ) {
				def.mirror = mirror_flags[j];
				vk.shadow_volume_pipelines[i][j] = vk_find_pipeline_ext( 0, &def,
					( r_shadows && r_shadows->integer ) ? qtrue : qfalse );
			}
		}
	}

	{
		Com_Memset( &def, 0, sizeof( def ) );
		def.face_culling = CT_FRONT_SIDED;
		def.polygon_offset = qfalse;
		def.state_bits = GLS_DEPTHMASK_TRUE | GLS_SRCBLEND_DST_COLOR | GLS_DSTBLEND_ZERO;
		def.shader_type = TYPE_SIGNLE_TEXTURE;
		def.mirror = qfalse;
		def.shadow_phase = SHADOW_FS_QUAD;
		def.primitives = TRIANGLE_STRIP;
		vk.shadow_finish_pipeline = vk_find_pipeline_ext( 0, &def,
			( r_shadows && r_shadows->integer ) ? qtrue : qfalse );
	}

	{
		unsigned int fog_state_bits[2] = {
			GLS_SRCBLEND_SRC_ALPHA | GLS_DSTBLEND_ONE_MINUS_SRC_ALPHA | GLS_DEPTHFUNC_EQUAL,
			GLS_SRCBLEND_SRC_ALPHA | GLS_DSTBLEND_ONE_MINUS_SRC_ALPHA
		};
		unsigned int dlight_state_bits[2] = {
			GLS_SRCBLEND_DST_COLOR | GLS_DSTBLEND_ONE | GLS_DEPTHFUNC_EQUAL,
			GLS_SRCBLEND_ONE | GLS_DSTBLEND_ONE | GLS_DEPTHFUNC_EQUAL
		};
		qboolean polygon_offset[2] = { qfalse, qtrue };
		int i, j, k;
#ifdef USE_PMLIGHT
		int l;
#endif

		Com_Memset( &def, 0, sizeof( def ) );
		def.shader_type = TYPE_SIGNLE_TEXTURE;
		def.mirror = qfalse;

		for ( i = 0; i < 2; i++ ) {
			unsigned int fog_state = fog_state_bits[i];
			unsigned int dlight_state = dlight_state_bits[i];

			for ( j = 0; j < 3; j++ ) {
				def.face_culling = (cullType_t)j;

				for ( k = 0; k < 2; k++ ) {
					def.polygon_offset = polygon_offset[k];
#ifdef USE_FOG_ONLY
					def.shader_type = TYPE_FOG_ONLY;
#else
					def.shader_type = TYPE_SIGNLE_TEXTURE;
#endif
					def.state_bits = fog_state;
					vk.fog_pipelines[i][j][k] = vk_find_pipeline_ext( 0, &def, qtrue );

					def.shader_type = TYPE_SIGNLE_TEXTURE;
					def.state_bits = dlight_state;
#ifdef USE_LEGACY_DLIGHTS
#ifdef USE_PMLIGHT
					vk.dlight_pipelines[i][j][k] = vk_find_pipeline_ext( 0, &def,
						( r_dlightMode && r_dlightMode->integer == 0 ) ? qtrue : qfalse );
#else
					vk.dlight_pipelines[i][j][k] = vk_find_pipeline_ext( 0, &def, qtrue );
#endif
#endif
				}
			}
		}

#ifdef USE_PMLIGHT
		def.state_bits = GLS_SRCBLEND_ONE | GLS_DSTBLEND_ONE | GLS_DEPTHFUNC_EQUAL;
		for ( i = 0; i < 3; i++ ) {
			def.face_culling = (cullType_t)i;
			for ( j = 0; j < 2; j++ ) {
				def.polygon_offset = polygon_offset[j];
				for ( k = 0; k < 2; k++ ) {
					def.fog_stage = k;
					for ( l = 0; l < 2; l++ ) {
						def.abs_light = l;
						def.shader_type = TYPE_SIGNLE_TEXTURE_LIGHTING;
						vk.dlight_pipelines_x[i][j][k][l] = vk_find_pipeline_ext( 0, &def, qfalse );
						def.shader_type = TYPE_SIGNLE_TEXTURE_LIGHTING_LINEAR;
						vk.dlight1_pipelines_x[i][j][k][l] = vk_find_pipeline_ext( 0, &def, qfalse );
					}
				}
			}
		}
#endif
	}

	{
		Com_Memset( &def, 0, sizeof( def ) );
		def.state_bits = GLS_SRCBLEND_ONE | GLS_DSTBLEND_ONE;
		def.face_culling = CT_FRONT_SIDED;
		def.primitives = TRIANGLE_STRIP;
		vk.surface_beam_pipeline = vk_find_pipeline_ext( 0, &def, qfalse );
	}

	{
		Com_Memset( &def, 0, sizeof( def ) );
		def.state_bits = GLS_DEFAULT;
		def.shader_type = TYPE_SIGNLE_TEXTURE;
		def.face_culling = CT_TWO_SIDED;
		def.primitives = LINE_LIST;
		vk.surface_axis_pipeline = vk_find_pipeline_ext( 0, &def, qfalse );
	}

	{
		Com_Memset( &def, 0, sizeof( def ) );
		def.face_culling = CT_TWO_SIDED;
		def.shader_type = TYPE_DOT;
		def.primitives = POINT_LIST;
		vk.dot_pipeline = vk_find_pipeline_ext( 0, &def, qtrue );
	}

	state_bits = GLS_POLYMODE_LINE | GLS_DEPTHMASK_TRUE;
	{
		Com_Memset( &def, 0, sizeof( def ) );
		def.state_bits = state_bits;
		def.shader_type = TYPE_COLOR_WHITE;
		def.face_culling = CT_FRONT_SIDED;
		vk.tris_debug_pipeline = vk_find_pipeline_ext( 0, &def, qfalse );
	}
	{
		Com_Memset( &def, 0, sizeof( def ) );
		def.state_bits = state_bits;
		def.shader_type = TYPE_COLOR_WHITE;
		def.face_culling = CT_BACK_SIDED;
		vk.tris_mirror_debug_pipeline = vk_find_pipeline_ext( 0, &def, qfalse );
	}
	{
		Com_Memset( &def, 0, sizeof( def ) );
		def.state_bits = state_bits;
		def.shader_type = TYPE_COLOR_GREEN;
		def.face_culling = CT_FRONT_SIDED;
		vk.tris_debug_green_pipeline = vk_find_pipeline_ext( 0, &def, qfalse );
	}
	{
		Com_Memset( &def, 0, sizeof( def ) );
		def.state_bits = state_bits;
		def.shader_type = TYPE_COLOR_GREEN;
		def.face_culling = CT_BACK_SIDED;
		vk.tris_mirror_debug_green_pipeline = vk_find_pipeline_ext( 0, &def, qfalse );
	}
	{
		Com_Memset( &def, 0, sizeof( def ) );
		def.state_bits = state_bits;
		def.shader_type = TYPE_COLOR_RED;
		def.face_culling = CT_FRONT_SIDED;
		vk.tris_debug_red_pipeline = vk_find_pipeline_ext( 0, &def, qfalse );
	}
	{
		Com_Memset( &def, 0, sizeof( def ) );
		def.state_bits = state_bits;
		def.shader_type = TYPE_COLOR_RED;
		def.face_culling = CT_BACK_SIDED;
		vk.tris_mirror_debug_red_pipeline = vk_find_pipeline_ext( 0, &def, qfalse );
	}

	{
		Com_Memset( &def, 0, sizeof( def ) );
		def.state_bits = GLS_DEPTHMASK_TRUE;
		def.shader_type = TYPE_SIGNLE_TEXTURE;
		def.primitives = LINE_LIST;
		vk.normals_debug_pipeline = vk_find_pipeline_ext( 0, &def, qfalse );
	}

	{
		Com_Memset( &def, 0, sizeof( def ) );
		def.state_bits = GLS_DEPTHMASK_TRUE | GLS_SRCBLEND_ONE | GLS_DSTBLEND_ONE;
		def.shader_type = TYPE_SIGNLE_TEXTURE;
		vk.surface_debug_pipeline_solid = vk_find_pipeline_ext( 0, &def, qfalse );
	}
	{
		Com_Memset( &def, 0, sizeof( def ) );
		def.state_bits = GLS_POLYMODE_LINE | GLS_DEPTHMASK_TRUE | GLS_SRCBLEND_ONE | GLS_DSTBLEND_ONE;
		def.shader_type = TYPE_SIGNLE_TEXTURE;
		def.primitives = LINE_LIST;
		vk.surface_debug_pipeline_outline = vk_find_pipeline_ext( 0, &def, qfalse );
	}

	{
		Com_Memset( &def, 0, sizeof( def ) );
		def.state_bits = GLS_DEPTHTEST_DISABLE | GLS_SRCBLEND_SRC_ALPHA | GLS_DSTBLEND_ONE_MINUS_SRC_ALPHA;
		def.shader_type = TYPE_SIGNLE_TEXTURE;
		def.primitives = TRIANGLE_STRIP;
		vk.images_debug_pipeline = vk_find_pipeline_ext( 0, &def, qfalse );

		def.state_bits = GLS_DEPTHTEST_DISABLE;
		def.shader_type = TYPE_COLOR_BLACK;
		def.primitives = TRIANGLE_STRIP;
		vk.images_debug_pipeline2 = vk_find_pipeline_ext( 0, &def, qfalse );
	}

	vk.pipelines_world_base = vk.pipelines_count;
}

void vk_clear_color( const vec4_t color ) {
	(void)color;
	s_stats.clears++;
	if ( s_encoder_open ) {
		mtl_null_end_encoder();
	}
}

void vk_clear_depth( qboolean clear_stencil ) {
	(void)clear_stencil;
	if ( vk_world.dirty_depth_attachment == 0 ) {
		return;
	}
	vk_world.dirty_depth_attachment = 0;
	s_stats.clears++;
	if ( s_encoder_open ) {
		mtl_null_end_encoder();
	}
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
	s_color_drawn = qfalse;
	s_screenmap_drawn = qfalse;
	s_encoder_open = qfalse;
	s_encoder_is_screenmap = qfalse;
	vk_world.dirty_depth_attachment = 0;
	backEnd.screenMapDone = qfalse;

	if ( mtl_null_find_screenmap_drawsurfs() ) {
		vk.renderPassIndex = RENDER_PASS_SCREENMAP;
	} else {
		vk.renderPassIndex = RENDER_PASS_MAIN;
	}
}

void vk_end_frame( void ) {
	qboolean want_capture;
	qboolean want_present;
	qboolean need_present_pass;
	qboolean did_inplace_gamma = qfalse;

	if ( s_frame_depth == 0 ) {
		return;
	}
	if ( --s_frame_depth > 0 ) {
		return;
	}
	if ( vk.cmd && vk.cmd->vertex_buffer_offset > vk.stats.vertex_buffer_max ) {
		vk.stats.vertex_buffer_max = vk.cmd->vertex_buffer_offset;
	}

	if ( vk.fboActive && r_bloom && r_bloom->integer ) {
		vk_bloom();
	}

	if ( s_encoder_is_screenmap ) {
		mtl_null_end_encoder();
		vk.renderPassIndex = RENDER_PASS_MAIN;
	} else if ( vk.renderPassIndex == RENDER_PASS_SCREENMAP ) {
		vk.renderPassIndex = RENDER_PASS_MAIN;
	}

	if ( !s_color_drawn ) {
		mtl_null_ensure_encoder();
	}

	want_capture = ( vk.fboActive && backEnd.screenshotMask ) ? qtrue : qfalse;
	want_present = ( !vk.offscreenRender || s_force_present_pass ) ? qtrue : qfalse;
	need_present_pass = want_present ? mtl_null_present_pass_needed() : qfalse;

	if ( need_present_pass && mtl_null_present_inplace_ok() ) {
		mtl_null_ensure_encoder();
		s_stats.present_inplace++;
		did_inplace_gamma = qtrue;
	}

	mtl_null_end_encoder();

	if ( want_capture && !did_inplace_gamma ) {
		s_stats.render_encoders++;
	}

	if ( want_present ) {
		if ( !did_inplace_gamma ) {
			if ( need_present_pass ) {
				if ( !s_present_color_allocated[s_cmd_index] ) {
					s_present_color_allocated[s_cmd_index] = qtrue;
					s_stats.present_color_allocs++;
				}
				s_stats.render_encoders++;
				s_stats.present_pass++;
			} else {
				s_stats.present_bypass++;
			}
		}
	}

	s_stats.frames++;
	vk.renderPassIndex = RENDER_PASS_MAIN;
}

void vk_present_frame( void ) {
	s_cmd_index = ( s_cmd_index + 1 ) % NUM_COMMAND_BUFFERS;
	vk.cmd = &s_tess[s_cmd_index];
	if ( ri.GLimp_EndFrame ) {
		ri.GLimp_EndFrame();
	}
}

void vk_end_render_pass( void ) {
	mtl_null_end_encoder();
}

void vk_begin_main_render_pass( void ) {
	if ( vk.renderPassIndex == RENDER_PASS_SCREENMAP && !s_screenmap_drawn ) {
		mtl_null_ensure_encoder();
	}
	mtl_null_end_encoder();
	vk.renderPassIndex = RENDER_PASS_MAIN;
	vk_world.dirty_depth_attachment = 0;
}

void vk_bind_pipeline( uint32_t pipeline ) {
	if ( pipeline >= vk.pipelines_count ) {
		return;
	}
	s_current_pipeline = pipeline;
	s_current_pipeline_valid = qtrue;
	vk_world.dirty_depth_attachment |= ( s_pipelines[pipeline].state_bits & GLS_DEPTHMASK_TRUE );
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
	mtl_null_ensure_encoder();
	s_stats.draws++;
	mtl_null_count_pipeline_draw();
}

void vk_draw_dot( uint32_t storage_offset ) {
	(void)storage_offset;
	mtl_null_ensure_encoder();
	s_stats.flare_dots++;
	s_stats.draws++;
}

void vk_read_pixels( byte *buffer, uint32_t width, uint32_t height ) {
	s_stats.readbacks++;
	if ( buffer && width > 0 && height > 0 ) {
		Com_Memset( buffer, 0, (size_t)width * (size_t)height * 3 );
	}
}

qboolean vk_bloom( void ) {
	if ( !vk.fboActive || vk.renderPassIndex == RENDER_PASS_SCREENMAP || !backEnd.doneSurfaces || backEnd.doneBloom ) {
		return qfalse;
	}
	mtl_null_end_encoder();
	s_stats.render_encoders += ( 1u + VK_NUM_BLOOM_PASSES * 2u );
	vk.renderPassIndex = RENDER_PASS_POST_BLOOM;
	mtl_null_ensure_encoder();
	s_stats.bloom_calls++;
	backEnd.doneBloom = qtrue;
	return qtrue;
}

qboolean vk_alloc_vbo( const byte *vbo_data, int vbo_size ) {
	(void)vbo_data;
	if ( vbo_size <= 0 ) {
		return qfalse;
	}
	s_stats.vbo_allocs++;
	s_live_vbos = 1;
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
	mtl_null_ensure_encoder();
	s_stats.draws++;
	s_stats.indexed_draws++;
	mtl_null_count_pipeline_draw();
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
