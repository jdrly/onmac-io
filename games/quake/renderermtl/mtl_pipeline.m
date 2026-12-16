#include "mtl_local.h"

extern cvar_t *r_ext_alpha_to_coverage;

static void mtl_add_vertex_attr( MTLVertexDescriptor *vd, uint8_t *mask, NSUInteger attr,
                                 MTLVertexFormat fmt, NSUInteger stride ) {
	if ( mask ) {
		*mask |= (uint8_t)( 1u << attr );
	}
	if ( vd ) {
		NSUInteger buf = MTL_VERTEX_BUFFER_BASE + attr;
		vd.attributes[attr].format = fmt;
		vd.attributes[attr].offset = 0;
		vd.attributes[attr].bufferIndex = buf;
		vd.layouts[buf].stride = stride;
		vd.layouts[buf].stepFunction = MTLVertexStepFunctionPerVertex;
		vd.layouts[buf].stepRate = 1;
	}
}

static BOOL mtl_build_vertex_layout( Vk_Shader_Type shaderType,
                                     MTLVertexDescriptor *vd, uint8_t *outMask ) {
	if ( outMask ) {
		*outMask = 0u;
	}

	switch ( shaderType ) {
		case TYPE_FOG_ONLY:
		case TYPE_DOT:
		case TYPE_COLOR_BLACK:
		case TYPE_COLOR_WHITE:
		case TYPE_COLOR_GREEN:
		case TYPE_COLOR_RED:
			mtl_add_vertex_attr( vd, outMask, 0, MTLVertexFormatFloat3, sizeof( vec4_t ) );
			break;

		case TYPE_SIGNLE_TEXTURE_DF:
		case TYPE_SIGNLE_TEXTURE_IDENTITY:
		case TYPE_SIGNLE_TEXTURE_FIXED_COLOR:
		case TYPE_SIGNLE_TEXTURE_ENT_COLOR:
			mtl_add_vertex_attr( vd, outMask, 0, MTLVertexFormatFloat3, sizeof( vec4_t ) );
			mtl_add_vertex_attr( vd, outMask, 2, MTLVertexFormatFloat2, sizeof( vec2_t ) );
			break;

		case TYPE_SIGNLE_TEXTURE:
			mtl_add_vertex_attr( vd, outMask, 0, MTLVertexFormatFloat3, sizeof( vec4_t ) );
			mtl_add_vertex_attr( vd, outMask, 1, MTLVertexFormatUChar4Normalized, sizeof( color4ub_t ) );
			mtl_add_vertex_attr( vd, outMask, 2, MTLVertexFormatFloat2, sizeof( vec2_t ) );
			break;

		case TYPE_SIGNLE_TEXTURE_ENV:
			mtl_add_vertex_attr( vd, outMask, 0, MTLVertexFormatFloat3, sizeof( vec4_t ) );
			mtl_add_vertex_attr( vd, outMask, 1, MTLVertexFormatUChar4Normalized, sizeof( color4ub_t ) );
			mtl_add_vertex_attr( vd, outMask, 5, MTLVertexFormatFloat3, sizeof( vec4_t ) );
			break;

		case TYPE_SIGNLE_TEXTURE_IDENTITY_ENV:
		case TYPE_SIGNLE_TEXTURE_FIXED_COLOR_ENV:
		case TYPE_SIGNLE_TEXTURE_ENT_COLOR_ENV:
			mtl_add_vertex_attr( vd, outMask, 0, MTLVertexFormatFloat3, sizeof( vec4_t ) );
			mtl_add_vertex_attr( vd, outMask, 5, MTLVertexFormatFloat3, sizeof( vec4_t ) );
			break;

		case TYPE_SIGNLE_TEXTURE_LIGHTING:
		case TYPE_SIGNLE_TEXTURE_LIGHTING_LINEAR:
			mtl_add_vertex_attr( vd, outMask, 0, MTLVertexFormatFloat3, sizeof( vec4_t ) );
			mtl_add_vertex_attr( vd, outMask, 1, MTLVertexFormatFloat2, sizeof( vec2_t ) );
			mtl_add_vertex_attr( vd, outMask, 2, MTLVertexFormatFloat3, sizeof( vec4_t ) );
			break;

		case TYPE_MULTI_TEXTURE_MUL2_IDENTITY:
		case TYPE_MULTI_TEXTURE_ADD2_IDENTITY:
		case TYPE_MULTI_TEXTURE_MUL2_FIXED_COLOR:
		case TYPE_MULTI_TEXTURE_ADD2_FIXED_COLOR:
			mtl_add_vertex_attr( vd, outMask, 0, MTLVertexFormatFloat3, sizeof( vec4_t ) );
			mtl_add_vertex_attr( vd, outMask, 2, MTLVertexFormatFloat2, sizeof( vec2_t ) );
			mtl_add_vertex_attr( vd, outMask, 3, MTLVertexFormatFloat2, sizeof( vec2_t ) );
			break;

		case TYPE_MULTI_TEXTURE_MUL2_IDENTITY_ENV:
		case TYPE_MULTI_TEXTURE_ADD2_IDENTITY_ENV:
		case TYPE_MULTI_TEXTURE_MUL2_FIXED_COLOR_ENV:
		case TYPE_MULTI_TEXTURE_ADD2_FIXED_COLOR_ENV:
			mtl_add_vertex_attr( vd, outMask, 0, MTLVertexFormatFloat3, sizeof( vec4_t ) );
			mtl_add_vertex_attr( vd, outMask, 3, MTLVertexFormatFloat2, sizeof( vec2_t ) );
			mtl_add_vertex_attr( vd, outMask, 5, MTLVertexFormatFloat3, sizeof( vec4_t ) );
			break;

		case TYPE_MULTI_TEXTURE_MUL2:
		case TYPE_MULTI_TEXTURE_ADD2_1_1:
		case TYPE_MULTI_TEXTURE_ADD2:
			mtl_add_vertex_attr( vd, outMask, 0, MTLVertexFormatFloat3, sizeof( vec4_t ) );
			mtl_add_vertex_attr( vd, outMask, 1, MTLVertexFormatUChar4Normalized, sizeof( color4ub_t ) );
			mtl_add_vertex_attr( vd, outMask, 2, MTLVertexFormatFloat2, sizeof( vec2_t ) );
			mtl_add_vertex_attr( vd, outMask, 3, MTLVertexFormatFloat2, sizeof( vec2_t ) );
			break;

		case TYPE_MULTI_TEXTURE_MUL2_ENV:
		case TYPE_MULTI_TEXTURE_ADD2_1_1_ENV:
		case TYPE_MULTI_TEXTURE_ADD2_ENV:
			mtl_add_vertex_attr( vd, outMask, 0, MTLVertexFormatFloat3, sizeof( vec4_t ) );
			mtl_add_vertex_attr( vd, outMask, 1, MTLVertexFormatUChar4Normalized, sizeof( color4ub_t ) );
			mtl_add_vertex_attr( vd, outMask, 3, MTLVertexFormatFloat2, sizeof( vec2_t ) );
			mtl_add_vertex_attr( vd, outMask, 5, MTLVertexFormatFloat3, sizeof( vec4_t ) );
			break;

		case TYPE_MULTI_TEXTURE_MUL3:
		case TYPE_MULTI_TEXTURE_ADD3_1_1:
		case TYPE_MULTI_TEXTURE_ADD3:
			mtl_add_vertex_attr( vd, outMask, 0, MTLVertexFormatFloat3, sizeof( vec4_t ) );
			mtl_add_vertex_attr( vd, outMask, 1, MTLVertexFormatUChar4Normalized, sizeof( color4ub_t ) );
			mtl_add_vertex_attr( vd, outMask, 2, MTLVertexFormatFloat2, sizeof( vec2_t ) );
			mtl_add_vertex_attr( vd, outMask, 3, MTLVertexFormatFloat2, sizeof( vec2_t ) );
			mtl_add_vertex_attr( vd, outMask, 4, MTLVertexFormatFloat2, sizeof( vec2_t ) );
			break;

		case TYPE_MULTI_TEXTURE_MUL3_ENV:
		case TYPE_MULTI_TEXTURE_ADD3_1_1_ENV:
		case TYPE_MULTI_TEXTURE_ADD3_ENV:
			mtl_add_vertex_attr( vd, outMask, 0, MTLVertexFormatFloat3, sizeof( vec4_t ) );
			mtl_add_vertex_attr( vd, outMask, 1, MTLVertexFormatUChar4Normalized, sizeof( color4ub_t ) );
			mtl_add_vertex_attr( vd, outMask, 3, MTLVertexFormatFloat2, sizeof( vec2_t ) );
			mtl_add_vertex_attr( vd, outMask, 4, MTLVertexFormatFloat2, sizeof( vec2_t ) );
			mtl_add_vertex_attr( vd, outMask, 5, MTLVertexFormatFloat3, sizeof( vec4_t ) );
			break;

		case TYPE_BLEND2_ADD:
		case TYPE_BLEND2_MUL:
		case TYPE_BLEND2_ALPHA:
		case TYPE_BLEND2_ONE_MINUS_ALPHA:
		case TYPE_BLEND2_MIX_ALPHA:
		case TYPE_BLEND2_MIX_ONE_MINUS_ALPHA:
		case TYPE_BLEND2_DST_COLOR_SRC_ALPHA:
			mtl_add_vertex_attr( vd, outMask, 0, MTLVertexFormatFloat3, sizeof( vec4_t ) );
			mtl_add_vertex_attr( vd, outMask, 1, MTLVertexFormatUChar4Normalized, sizeof( color4ub_t ) );
			mtl_add_vertex_attr( vd, outMask, 2, MTLVertexFormatFloat2, sizeof( vec2_t ) );
			mtl_add_vertex_attr( vd, outMask, 3, MTLVertexFormatFloat2, sizeof( vec2_t ) );
			mtl_add_vertex_attr( vd, outMask, 6, MTLVertexFormatUChar4Normalized, sizeof( color4ub_t ) );
			break;

		case TYPE_BLEND2_ADD_ENV:
		case TYPE_BLEND2_MUL_ENV:
		case TYPE_BLEND2_ALPHA_ENV:
		case TYPE_BLEND2_ONE_MINUS_ALPHA_ENV:
		case TYPE_BLEND2_MIX_ALPHA_ENV:
		case TYPE_BLEND2_MIX_ONE_MINUS_ALPHA_ENV:
		case TYPE_BLEND2_DST_COLOR_SRC_ALPHA_ENV:
			mtl_add_vertex_attr( vd, outMask, 0, MTLVertexFormatFloat3, sizeof( vec4_t ) );
			mtl_add_vertex_attr( vd, outMask, 1, MTLVertexFormatUChar4Normalized, sizeof( color4ub_t ) );
			mtl_add_vertex_attr( vd, outMask, 3, MTLVertexFormatFloat2, sizeof( vec2_t ) );
			mtl_add_vertex_attr( vd, outMask, 5, MTLVertexFormatFloat3, sizeof( vec4_t ) );
			mtl_add_vertex_attr( vd, outMask, 6, MTLVertexFormatUChar4Normalized, sizeof( color4ub_t ) );
			break;

		case TYPE_BLEND3_ADD:
		case TYPE_BLEND3_MUL:
		case TYPE_BLEND3_ALPHA:
		case TYPE_BLEND3_ONE_MINUS_ALPHA:
		case TYPE_BLEND3_MIX_ALPHA:
		case TYPE_BLEND3_MIX_ONE_MINUS_ALPHA:
		case TYPE_BLEND3_DST_COLOR_SRC_ALPHA:
			mtl_add_vertex_attr( vd, outMask, 0, MTLVertexFormatFloat3, sizeof( vec4_t ) );
			mtl_add_vertex_attr( vd, outMask, 1, MTLVertexFormatUChar4Normalized, sizeof( color4ub_t ) );
			mtl_add_vertex_attr( vd, outMask, 2, MTLVertexFormatFloat2, sizeof( vec2_t ) );
			mtl_add_vertex_attr( vd, outMask, 3, MTLVertexFormatFloat2, sizeof( vec2_t ) );
			mtl_add_vertex_attr( vd, outMask, 4, MTLVertexFormatFloat2, sizeof( vec2_t ) );
			mtl_add_vertex_attr( vd, outMask, 6, MTLVertexFormatUChar4Normalized, sizeof( color4ub_t ) );
			mtl_add_vertex_attr( vd, outMask, 7, MTLVertexFormatUChar4Normalized, sizeof( color4ub_t ) );
			break;

		case TYPE_BLEND3_ADD_ENV:
		case TYPE_BLEND3_MUL_ENV:
		case TYPE_BLEND3_ALPHA_ENV:
		case TYPE_BLEND3_ONE_MINUS_ALPHA_ENV:
		case TYPE_BLEND3_MIX_ALPHA_ENV:
		case TYPE_BLEND3_MIX_ONE_MINUS_ALPHA_ENV:
		case TYPE_BLEND3_DST_COLOR_SRC_ALPHA_ENV:
			mtl_add_vertex_attr( vd, outMask, 0, MTLVertexFormatFloat3, sizeof( vec4_t ) );
			mtl_add_vertex_attr( vd, outMask, 1, MTLVertexFormatUChar4Normalized, sizeof( color4ub_t ) );
			mtl_add_vertex_attr( vd, outMask, 3, MTLVertexFormatFloat2, sizeof( vec2_t ) );
			mtl_add_vertex_attr( vd, outMask, 4, MTLVertexFormatFloat2, sizeof( vec2_t ) );
			mtl_add_vertex_attr( vd, outMask, 5, MTLVertexFormatFloat3, sizeof( vec4_t ) );
			mtl_add_vertex_attr( vd, outMask, 6, MTLVertexFormatUChar4Normalized, sizeof( color4ub_t ) );
			mtl_add_vertex_attr( vd, outMask, 7, MTLVertexFormatUChar4Normalized, sizeof( color4ub_t ) );
			break;

		default:
			return NO;
	}

	return YES;
}

static MTLVertexDescriptor *mtl_vertex_descriptor_for_shader( Vk_Shader_Type shaderType ) {
	MTLVertexDescriptor *vd = [MTLVertexDescriptor vertexDescriptor];
	if ( !mtl_build_vertex_layout( shaderType, vd, NULL ) ) {
		return nil;
	}
	return vd;
}

static void mtl_select_shaders( Vk_Shader_Type shaderType, int fogStage,
                                const char **outVS, const char **outFS ) {
	const mtl_shader_variant_t *vs = NULL;
	const mtl_shader_variant_t *fs = NULL;
	int fog = fogStage ? 1 : 0;

	switch ( shaderType ) {
		case TYPE_SIGNLE_TEXTURE_LIGHTING:
			vs = mtl_shader_light_vert( fog );
			fs = mtl_shader_light_frag( 0, fog );
			break;

		case TYPE_SIGNLE_TEXTURE_LIGHTING_LINEAR:
			vs = mtl_shader_light_vert( fog );
			fs = mtl_shader_light_frag( 1, fog );
			break;

		case TYPE_SIGNLE_TEXTURE_DF:
			vs = mtl_shader_gen_vert_ident( 0, 0, 0 );
			fs = mtl_shader_find( "frag_tx0_df" );
			break;

		case TYPE_SIGNLE_TEXTURE_FIXED_COLOR:
			vs = mtl_shader_gen_vert_fixed( 0, 0, fog );
			fs = mtl_shader_gen_frag_fixed( 0, fog );
			break;

		case TYPE_SIGNLE_TEXTURE_FIXED_COLOR_ENV:
			vs = mtl_shader_gen_vert_fixed( 0, 1, fog );
			fs = mtl_shader_gen_frag_fixed( 0, fog );
			break;

		case TYPE_SIGNLE_TEXTURE_ENT_COLOR:
			vs = mtl_shader_gen_vert_fixed( 0, 0, fog );
			fs = mtl_shader_gen_frag_ent( fog );
			break;

		case TYPE_SIGNLE_TEXTURE_ENT_COLOR_ENV:
			vs = mtl_shader_gen_vert_fixed( 0, 1, fog );
			fs = mtl_shader_gen_frag_ent( fog );
			break;

		case TYPE_SIGNLE_TEXTURE:
			vs = mtl_shader_gen_vert( 0, 0, 0, fog );
			fs = mtl_shader_gen_frag( 0, 0, fog );
			break;

		case TYPE_SIGNLE_TEXTURE_ENV:
			vs = mtl_shader_gen_vert( 0, 0, 1, fog );
			fs = mtl_shader_gen_frag( 0, 0, fog );
			break;

		case TYPE_SIGNLE_TEXTURE_IDENTITY:
			vs = mtl_shader_gen_vert_ident( 0, 0, fog );
			fs = mtl_shader_gen_frag_ident( 0, fog );
			break;

		case TYPE_SIGNLE_TEXTURE_IDENTITY_ENV:
			vs = mtl_shader_gen_vert_ident( 0, 1, fog );
			fs = mtl_shader_gen_frag_ident( 0, fog );
			break;

		case TYPE_MULTI_TEXTURE_ADD2_IDENTITY:
		case TYPE_MULTI_TEXTURE_MUL2_IDENTITY:
			vs = mtl_shader_gen_vert_ident( 1, 0, fog );
			fs = mtl_shader_gen_frag_ident( 1, fog );
			break;

		case TYPE_MULTI_TEXTURE_ADD2_IDENTITY_ENV:
		case TYPE_MULTI_TEXTURE_MUL2_IDENTITY_ENV:
			vs = mtl_shader_gen_vert_ident( 1, 1, fog );
			fs = mtl_shader_gen_frag_ident( 1, fog );
			break;

		case TYPE_MULTI_TEXTURE_ADD2_FIXED_COLOR:
		case TYPE_MULTI_TEXTURE_MUL2_FIXED_COLOR:
			vs = mtl_shader_gen_vert_fixed( 1, 0, fog );
			fs = mtl_shader_gen_frag_fixed( 1, fog );
			break;

		case TYPE_MULTI_TEXTURE_ADD2_FIXED_COLOR_ENV:
		case TYPE_MULTI_TEXTURE_MUL2_FIXED_COLOR_ENV:
			vs = mtl_shader_gen_vert_fixed( 1, 1, fog );
			fs = mtl_shader_gen_frag_fixed( 1, fog );
			break;

		case TYPE_MULTI_TEXTURE_MUL2:
		case TYPE_MULTI_TEXTURE_ADD2_1_1:
		case TYPE_MULTI_TEXTURE_ADD2:
			vs = mtl_shader_gen_vert( 1, 0, 0, fog );
			fs = mtl_shader_gen_frag( 1, 0, fog );
			break;

		case TYPE_MULTI_TEXTURE_MUL2_ENV:
		case TYPE_MULTI_TEXTURE_ADD2_1_1_ENV:
		case TYPE_MULTI_TEXTURE_ADD2_ENV:
			vs = mtl_shader_gen_vert( 1, 0, 1, fog );
			fs = mtl_shader_gen_frag( 1, 0, fog );
			break;

		case TYPE_MULTI_TEXTURE_MUL3:
		case TYPE_MULTI_TEXTURE_ADD3_1_1:
		case TYPE_MULTI_TEXTURE_ADD3:
			vs = mtl_shader_gen_vert( 2, 0, 0, fog );
			fs = mtl_shader_gen_frag( 2, 0, fog );
			break;

		case TYPE_MULTI_TEXTURE_MUL3_ENV:
		case TYPE_MULTI_TEXTURE_ADD3_1_1_ENV:
		case TYPE_MULTI_TEXTURE_ADD3_ENV:
			vs = mtl_shader_gen_vert( 2, 0, 1, fog );
			fs = mtl_shader_gen_frag( 2, 0, fog );
			break;

		case TYPE_BLEND2_ADD:
		case TYPE_BLEND2_MUL:
		case TYPE_BLEND2_ALPHA:
		case TYPE_BLEND2_ONE_MINUS_ALPHA:
		case TYPE_BLEND2_MIX_ALPHA:
		case TYPE_BLEND2_MIX_ONE_MINUS_ALPHA:
		case TYPE_BLEND2_DST_COLOR_SRC_ALPHA:
			vs = mtl_shader_gen_vert( 1, 1, 0, fog );
			fs = mtl_shader_gen_frag( 1, 1, fog );
			break;

		case TYPE_BLEND2_ADD_ENV:
		case TYPE_BLEND2_MUL_ENV:
		case TYPE_BLEND2_ALPHA_ENV:
		case TYPE_BLEND2_ONE_MINUS_ALPHA_ENV:
		case TYPE_BLEND2_MIX_ALPHA_ENV:
		case TYPE_BLEND2_MIX_ONE_MINUS_ALPHA_ENV:
		case TYPE_BLEND2_DST_COLOR_SRC_ALPHA_ENV:
			vs = mtl_shader_gen_vert( 1, 1, 1, fog );
			fs = mtl_shader_gen_frag( 1, 1, fog );
			break;

		case TYPE_BLEND3_ADD:
		case TYPE_BLEND3_MUL:
		case TYPE_BLEND3_ALPHA:
		case TYPE_BLEND3_ONE_MINUS_ALPHA:
		case TYPE_BLEND3_MIX_ALPHA:
		case TYPE_BLEND3_MIX_ONE_MINUS_ALPHA:
		case TYPE_BLEND3_DST_COLOR_SRC_ALPHA:
			vs = mtl_shader_gen_vert( 2, 1, 0, fog );
			fs = mtl_shader_gen_frag( 2, 1, fog );
			break;

		case TYPE_BLEND3_ADD_ENV:
		case TYPE_BLEND3_MUL_ENV:
		case TYPE_BLEND3_ALPHA_ENV:
		case TYPE_BLEND3_ONE_MINUS_ALPHA_ENV:
		case TYPE_BLEND3_MIX_ALPHA_ENV:
		case TYPE_BLEND3_MIX_ONE_MINUS_ALPHA_ENV:
		case TYPE_BLEND3_DST_COLOR_SRC_ALPHA_ENV:
			vs = mtl_shader_gen_vert( 2, 1, 1, fog );
			fs = mtl_shader_gen_frag( 2, 1, fog );
			break;

		case TYPE_COLOR_BLACK:
		case TYPE_COLOR_WHITE:
		case TYPE_COLOR_GREEN:
		case TYPE_COLOR_RED:
			vs = mtl_shader_find( "color_vert_spv" );
			fs = mtl_shader_find( "color_frag_spv" );
			break;

		case TYPE_FOG_ONLY:
			vs = mtl_shader_find( "fog_vert_spv" );
			fs = mtl_shader_find( "fog_frag_spv" );
			break;

		case TYPE_DOT:
			vs = mtl_shader_find( "dot_vert_spv" );
			fs = mtl_shader_find( "dot_frag_spv" );
			break;

		default:
			ri.Error( ERR_DROP, "renderermtl: unknown shader type %i", (int)shaderType );
			break;
	}

	if ( !vs || !fs ) {
		ri.Error( ERR_FATAL, "renderermtl: missing shader variant mapping for type=%i fog=%i",
			(int)shaderType, fog );
	}

	*outVS = vs->name;
	*outFS = fs->name;
}

static MTLBlendFactor mtl_src_blend_factor( unsigned int stateBits ) {
	switch ( stateBits & GLS_SRCBLEND_BITS ) {
		case GLS_SRCBLEND_ZERO:                return MTLBlendFactorZero;
		case GLS_SRCBLEND_ONE:                 return MTLBlendFactorOne;
		case GLS_SRCBLEND_DST_COLOR:           return MTLBlendFactorDestinationColor;
		case GLS_SRCBLEND_ONE_MINUS_DST_COLOR: return MTLBlendFactorOneMinusDestinationColor;
		case GLS_SRCBLEND_SRC_ALPHA:           return MTLBlendFactorSourceAlpha;
		case GLS_SRCBLEND_ONE_MINUS_SRC_ALPHA: return MTLBlendFactorOneMinusSourceAlpha;
		case GLS_SRCBLEND_DST_ALPHA:           return MTLBlendFactorDestinationAlpha;
		case GLS_SRCBLEND_ONE_MINUS_DST_ALPHA: return MTLBlendFactorOneMinusDestinationAlpha;
		case GLS_SRCBLEND_ALPHA_SATURATE:      return MTLBlendFactorSourceAlphaSaturated;
		default:
			ri.Error( ERR_DROP, "renderermtl: invalid src blend state bits 0x%x", stateBits );
			return MTLBlendFactorOne;
	}
}

static MTLBlendFactor mtl_dst_blend_factor( unsigned int stateBits ) {
	switch ( stateBits & GLS_DSTBLEND_BITS ) {
		case GLS_DSTBLEND_ZERO:                return MTLBlendFactorZero;
		case GLS_DSTBLEND_ONE:                 return MTLBlendFactorOne;
		case GLS_DSTBLEND_SRC_COLOR:           return MTLBlendFactorSourceColor;
		case GLS_DSTBLEND_ONE_MINUS_SRC_COLOR: return MTLBlendFactorOneMinusSourceColor;
		case GLS_DSTBLEND_SRC_ALPHA:           return MTLBlendFactorSourceAlpha;
		case GLS_DSTBLEND_ONE_MINUS_SRC_ALPHA: return MTLBlendFactorOneMinusSourceAlpha;
		case GLS_DSTBLEND_DST_ALPHA:           return MTLBlendFactorDestinationAlpha;
		case GLS_DSTBLEND_ONE_MINUS_DST_ALPHA: return MTLBlendFactorOneMinusDestinationAlpha;
		default:
			ri.Error( ERR_DROP, "renderermtl: invalid dst blend state bits 0x%x", stateBits );
			return MTLBlendFactorZero;
	}
}

static BOOL mtl_shader_uses_atest( Vk_Shader_Type st ) {
	switch ( st ) {
		case TYPE_SIGNLE_TEXTURE_LIGHTING:
		case TYPE_SIGNLE_TEXTURE_LIGHTING_LINEAR:
		case TYPE_SIGNLE_TEXTURE_DF:
		case TYPE_SIGNLE_TEXTURE:
		case TYPE_SIGNLE_TEXTURE_ENV:
		case TYPE_SIGNLE_TEXTURE_IDENTITY:
		case TYPE_SIGNLE_TEXTURE_IDENTITY_ENV:
		case TYPE_SIGNLE_TEXTURE_FIXED_COLOR:
		case TYPE_SIGNLE_TEXTURE_FIXED_COLOR_ENV:
		case TYPE_SIGNLE_TEXTURE_ENT_COLOR:
		case TYPE_SIGNLE_TEXTURE_ENT_COLOR_ENV:
			return YES;
		default:
			return NO;
	}
}

static BOOL mtl_shader_uses_fixed_color( Vk_Shader_Type st ) {
	switch ( st ) {
		case TYPE_SIGNLE_TEXTURE_FIXED_COLOR:
		case TYPE_SIGNLE_TEXTURE_FIXED_COLOR_ENV:
		case TYPE_MULTI_TEXTURE_ADD2_FIXED_COLOR:
		case TYPE_MULTI_TEXTURE_ADD2_FIXED_COLOR_ENV:
		case TYPE_MULTI_TEXTURE_MUL2_FIXED_COLOR:
		case TYPE_MULTI_TEXTURE_MUL2_FIXED_COLOR_ENV:
			return YES;
		default:
			return NO;
	}
}

static BOOL mtl_shader_supports_fog_stage( Vk_Shader_Type st ) {
	switch ( st ) {
		case TYPE_FOG_ONLY:
		case TYPE_DOT:
		case TYPE_SIGNLE_TEXTURE_DF:
		case TYPE_COLOR_BLACK:
		case TYPE_COLOR_WHITE:
		case TYPE_COLOR_GREEN:
		case TYPE_COLOR_RED:
			return NO;
		default:
			return YES;
	}
}

static uint8_t mtl_tex_mode_for_shader( Vk_Shader_Type st ) {
	switch ( st ) {
		case TYPE_MULTI_TEXTURE_ADD2_IDENTITY:
		case TYPE_MULTI_TEXTURE_ADD2_IDENTITY_ENV:
		case TYPE_MULTI_TEXTURE_ADD2_FIXED_COLOR:
		case TYPE_MULTI_TEXTURE_ADD2_FIXED_COLOR_ENV:
		case TYPE_MULTI_TEXTURE_ADD2_1_1:
		case TYPE_MULTI_TEXTURE_ADD2_1_1_ENV:
		case TYPE_MULTI_TEXTURE_ADD3_1_1:
		case TYPE_MULTI_TEXTURE_ADD3_1_1_ENV:
			return 1;

		case TYPE_MULTI_TEXTURE_ADD2:
		case TYPE_MULTI_TEXTURE_ADD2_ENV:
		case TYPE_MULTI_TEXTURE_ADD3:
		case TYPE_MULTI_TEXTURE_ADD3_ENV:
		case TYPE_BLEND2_ADD:
		case TYPE_BLEND2_ADD_ENV:
		case TYPE_BLEND3_ADD:
		case TYPE_BLEND3_ADD_ENV:
			return 2;

		case TYPE_BLEND2_ALPHA:
		case TYPE_BLEND2_ALPHA_ENV:
		case TYPE_BLEND3_ALPHA:
		case TYPE_BLEND3_ALPHA_ENV:
			return 3;

		case TYPE_BLEND2_ONE_MINUS_ALPHA:
		case TYPE_BLEND2_ONE_MINUS_ALPHA_ENV:
		case TYPE_BLEND3_ONE_MINUS_ALPHA:
		case TYPE_BLEND3_ONE_MINUS_ALPHA_ENV:
			return 4;

		case TYPE_BLEND2_MIX_ALPHA:
		case TYPE_BLEND2_MIX_ALPHA_ENV:
		case TYPE_BLEND3_MIX_ALPHA:
		case TYPE_BLEND3_MIX_ALPHA_ENV:
			return 5;

		case TYPE_BLEND2_MIX_ONE_MINUS_ALPHA:
		case TYPE_BLEND2_MIX_ONE_MINUS_ALPHA_ENV:
		case TYPE_BLEND3_MIX_ONE_MINUS_ALPHA:
		case TYPE_BLEND3_MIX_ONE_MINUS_ALPHA_ENV:
			return 6;

		case TYPE_BLEND2_DST_COLOR_SRC_ALPHA:
		case TYPE_BLEND2_DST_COLOR_SRC_ALPHA_ENV:
		case TYPE_BLEND3_DST_COLOR_SRC_ALPHA:
		case TYPE_BLEND3_DST_COLOR_SRC_ALPHA_ENV:
			return 7;

		default:
			return 0;
	}
}

static void mtl_build_pso_key( MtlRuntime *m, const Vk_Pipeline_Def *def,
                               renderPass_t pass, MtlPsoKey *key ) {
	unsigned int stateBits = def->state_bits;
	NSUInteger samples = ( pass == RENDER_PASS_SCREENMAP ) ? m->screenMapSamples : m->msaaSamples;

	Com_Memset( key, 0, sizeof( *key ) );

	if ( def->shader_type == TYPE_SIGNLE_TEXTURE_DF ) {
		stateBits |= GLS_DEPTHMASK_TRUE;
	}

	key->shaderType = (uint16_t)def->shader_type;
	key->fogStage = ( def->fog_stage && mtl_shader_supports_fog_stage( def->shader_type ) ) ? 1u : 0u;

	if ( def->shadow_phase == SHADOW_EDGES ||
	     def->shader_type == TYPE_SIGNLE_TEXTURE_DF ||
	     def->shader_type == TYPE_DOT ) {
		key->colorWriteMask = (uint8_t)MTLColorWriteMaskNone;
	} else {
		key->colorWriteMask = (uint8_t)MTLColorWriteMaskAll;
	}

	if ( stateBits & ( GLS_SRCBLEND_BITS | GLS_DSTBLEND_BITS ) ) {
		key->blendEnabled = 1u;
		key->srcBlend = (uint8_t)mtl_src_blend_factor( stateBits );
		key->dstBlend = (uint8_t)mtl_dst_blend_factor( stateBits );

		if ( def->allow_discard && samples > 1 && !( stateBits & GLS_DEPTHMASK_TRUE ) ) {
			if ( key->srcBlend == (uint8_t)MTLBlendFactorSourceAlpha &&
			     key->dstBlend == (uint8_t)MTLBlendFactorOneMinusSourceAlpha ) {
				key->discardMode = 1u;
			} else if ( key->srcBlend == (uint8_t)MTLBlendFactorOne &&
			            key->dstBlend == (uint8_t)MTLBlendFactorOne ) {
				key->discardMode = 2u;
			}
		}
	}

	if ( mtl_shader_uses_atest( def->shader_type ) ) {
		switch ( stateBits & GLS_ATEST_BITS ) {
			case GLS_ATEST_GT_0:  key->atFunc = 1u; break;
			case GLS_ATEST_LT_80: key->atFunc = 2u; break;
			case GLS_ATEST_GE_80: key->atFunc = 3u; break;
			default:              key->atFunc = 0u; break;
		}
	}

	if ( ( def->shader_type == TYPE_SIGNLE_TEXTURE_LIGHTING ||
	       def->shader_type == TYPE_SIGNLE_TEXTURE_LIGHTING_LINEAR ) &&
	     samples > 1 && key->atFunc != 0u &&
	     r_ext_alpha_to_coverage && r_ext_alpha_to_coverage->integer ) {
		key->alphaToCoverage = 1u;
	}

	switch ( def->shader_type ) {
		case TYPE_COLOR_WHITE: key->colorMode = 1u; break;
		case TYPE_COLOR_GREEN: key->colorMode = 2u; break;
		case TYPE_COLOR_RED:   key->colorMode = 3u; break;
		default:               key->colorMode = 0u; break;
	}

	if ( def->shader_type == TYPE_SIGNLE_TEXTURE_LIGHTING ||
	     def->shader_type == TYPE_SIGNLE_TEXTURE_LIGHTING_LINEAR ) {
		key->absLight = def->abs_light ? 1u : 0u;
	}

	key->texMode = mtl_tex_mode_for_shader( def->shader_type );

	if ( mtl_shader_uses_fixed_color( def->shader_type ) ) {
		key->fixedRgb = def->color.rgb;
		key->fixedAlpha = def->color.alpha;
	}

	if ( key->fogStage ) {
		key->acff = (uint8_t)def->acff;
	}

	key->colorPixelFormat = (uint32_t)m->colorFormat;
	key->depthPixelFormat = (uint32_t)m->depthFormat;
	key->stencilPixelFormat = (uint32_t)m->depthFormat;
	key->sampleCount = (uint16_t)( samples > 0 ? samples : 1 );
}

static os_unfair_lock             s_globalPsoLock = OS_UNFAIR_LOCK_INIT;
static id<MTLDevice>              s_globalPsoDevice = nil;
static id<MTLLibrary>             s_globalPsoLib = nil;
static MtlPsoKey                  s_globalPsoKeys[MTL_MAX_PSO_CACHE];
static id<MTLRenderPipelineState> s_globalPsoStates[MTL_MAX_PSO_CACHE];
static uint32_t                   s_globalPsoCount = 0;

static id<MTLRenderPipelineState> mtl_lookup_global_pso( MtlRuntime *m, const MtlPsoKey *key ) {
	uint32_t i;
	id<MTLRenderPipelineState> hit = nil;

	os_unfair_lock_lock( &s_globalPsoLock );
	if ( s_globalPsoDevice == m->device && s_globalPsoLib == m->library ) {
		for ( i = 0; i < s_globalPsoCount; i++ ) {
			if ( memcmp( &s_globalPsoKeys[i], key, sizeof( *key ) ) == 0 ) {
				hit = s_globalPsoStates[i];
				break;
			}
		}
	}
	os_unfair_lock_unlock( &s_globalPsoLock );
	return hit;
}

static void mtl_store_global_pso( MtlRuntime *m, const MtlPsoKey *key, id<MTLRenderPipelineState> pso ) {
	uint32_t i;

	os_unfair_lock_lock( &s_globalPsoLock );
	if ( s_globalPsoDevice != m->device || s_globalPsoLib != m->library ) {
		for ( i = 0; i < s_globalPsoCount; i++ ) {
			s_globalPsoStates[i] = nil;
		}
		s_globalPsoCount = 0;
		s_globalPsoDevice = m->device;
		s_globalPsoLib = m->library;
	}
	for ( i = 0; i < s_globalPsoCount; i++ ) {
		if ( memcmp( &s_globalPsoKeys[i], key, sizeof( *key ) ) == 0 ) {
			os_unfair_lock_unlock( &s_globalPsoLock );
			return;
		}
	}
	if ( s_globalPsoCount < MTL_MAX_PSO_CACHE ) {
		s_globalPsoKeys[s_globalPsoCount] = *key;
		s_globalPsoStates[s_globalPsoCount] = pso;
		s_globalPsoCount++;
	}
	os_unfair_lock_unlock( &s_globalPsoLock );
}

static uint16_t mtl_find_or_create_pso( MtlRuntime *m, const MtlPsoKey *key ) {
	uint32_t i;

	for ( i = 0; i < m->psoCacheCount; i++ ) {
		if ( memcmp( &m->psoCacheKeys[i], key, sizeof( *key ) ) == 0 ) {
			return (uint16_t)i;
		}
	}

	if ( m->psoCacheCount >= MTL_MAX_PSO_CACHE ) {
		ri.Error( ERR_FATAL, "renderermtl: PSO cache full (%u)", (unsigned int)MTL_MAX_PSO_CACHE );
		return MTL_INVALID_CACHE_INDEX;
	}

	{
		uint16_t cachedIdx = MTL_INVALID_CACHE_INDEX;
		@autoreleasepool {
			id<MTLRenderPipelineState> cached = mtl_lookup_global_pso( m, key );
			if ( cached ) {
				uint32_t idx = m->psoCacheCount++;
				m->psoCacheKeys[idx] = *key;
				m->psoCacheStates[idx] = cached;
				vk.pipeline_create_count++;
				m->psoCreatedTotal++;
				cachedIdx = (uint16_t)idx;
			}
		}
		if ( cachedIdx != MTL_INVALID_CACHE_INDEX ) {
			return cachedIdx;
		}
	}

	const char *vsName = NULL;
	const char *fsName = NULL;
	mtl_select_shaders( (Vk_Shader_Type)key->shaderType, (int)key->fogStage, &vsName, &fsName );

	uint16_t resultIdx = MTL_INVALID_CACHE_INDEX;
	@autoreleasepool {
		MTLVertexDescriptor *vd = mtl_vertex_descriptor_for_shader( (Vk_Shader_Type)key->shaderType );
		if ( !vd ) {
			resultIdx = MTL_INVALID_CACHE_INDEX;
		} else {
			int atFunc = (int)key->atFunc;
			float atVal = ( key->atFunc >= 2u ) ? 0.5f : 0.0f;
			float dfVal = 0.85f;
			int a2c = (int)key->alphaToCoverage;
			int colorMode = (int)key->colorMode;
			int absLight = (int)key->absLight;
			int texMode = (int)key->texMode;
			int discardMode = (int)key->discardMode;
			float fixedRgb = (float)key->fixedRgb / 255.0f;
			float fixedAlpha = (float)key->fixedAlpha / 255.0f;
			int acff = (int)key->acff;

			MTLFunctionConstantValues *fc = [MTLFunctionConstantValues new];
			[fc setConstantValue:&atFunc      type:MTLDataTypeInt   atIndex:0];
			[fc setConstantValue:&atVal       type:MTLDataTypeFloat atIndex:1];
			[fc setConstantValue:&dfVal       type:MTLDataTypeFloat atIndex:2];
			[fc setConstantValue:&a2c         type:MTLDataTypeInt   atIndex:3];
			[fc setConstantValue:&colorMode   type:MTLDataTypeInt   atIndex:4];
			[fc setConstantValue:&absLight    type:MTLDataTypeInt   atIndex:5];
			[fc setConstantValue:&texMode     type:MTLDataTypeInt   atIndex:6];
			[fc setConstantValue:&discardMode type:MTLDataTypeInt   atIndex:7];
			[fc setConstantValue:&fixedRgb    type:MTLDataTypeFloat atIndex:8];
			[fc setConstantValue:&fixedAlpha  type:MTLDataTypeFloat atIndex:9];
			[fc setConstantValue:&acff        type:MTLDataTypeInt   atIndex:10];

			NSError *err = nil;
			id<MTLFunction> vs = [m->library newFunctionWithName:@(vsName)];
			id<MTLFunction> fs = [m->library newFunctionWithName:@(fsName) constantValues:fc error:&err];
			if ( !vs || !fs ) {
				ri.Error( ERR_FATAL, "renderermtl: failed loading prebuilt functions (%s, %s): %s",
					vsName, fsName, err ? err.localizedDescription.UTF8String : "nil" );
				return MTL_INVALID_CACHE_INDEX;
			}

			MTLRenderPipelineDescriptor *desc = [MTLRenderPipelineDescriptor new];
			desc.label = [NSString stringWithFormat:@"qlm.pso.%s+%s", vsName, fsName];
			desc.vertexFunction = vs;
			desc.fragmentFunction = fs;
			desc.vertexDescriptor = vd;
			desc.rasterSampleCount = (NSUInteger)key->sampleCount;
			desc.alphaToCoverageEnabled = key->alphaToCoverage ? YES : NO;
			desc.colorAttachments[0].pixelFormat = (MTLPixelFormat)key->colorPixelFormat;
			desc.colorAttachments[0].writeMask = (MTLColorWriteMask)key->colorWriteMask;
			desc.depthAttachmentPixelFormat = (MTLPixelFormat)key->depthPixelFormat;
			desc.stencilAttachmentPixelFormat = (MTLPixelFormat)key->stencilPixelFormat;

			if ( key->blendEnabled ) {
				desc.colorAttachments[0].blendingEnabled = YES;
				desc.colorAttachments[0].sourceRGBBlendFactor = (MTLBlendFactor)key->srcBlend;
				desc.colorAttachments[0].destinationRGBBlendFactor = (MTLBlendFactor)key->dstBlend;
				desc.colorAttachments[0].sourceAlphaBlendFactor = (MTLBlendFactor)key->srcBlend;
				desc.colorAttachments[0].destinationAlphaBlendFactor = (MTLBlendFactor)key->dstBlend;
				desc.colorAttachments[0].rgbBlendOperation = MTLBlendOperationAdd;
				desc.colorAttachments[0].alphaBlendOperation = MTLBlendOperationAdd;
			}

			err = nil;
			id<MTLRenderPipelineState> pso = [m->device newRenderPipelineStateWithDescriptor:desc error:&err];
			if ( !pso ) {
				ri.Error( ERR_FATAL, "renderermtl: newRenderPipelineStateWithDescriptor failed (%s+%s): %s",
					vsName, fsName, err ? err.localizedDescription.UTF8String : "nil" );
				return MTL_INVALID_CACHE_INDEX;
			}

			mtl_store_global_pso( m, key, pso );

			uint32_t idx = m->psoCacheCount++;
			m->psoCacheKeys[idx] = *key;
			m->psoCacheStates[idx] = pso;
			vk.pipeline_create_count++;
			m->psoCreatedTotal++;
			if ( m->framesRendered >= 1 && m->frameDepth > 0 ) {
				m->psoCreatedAfterFrame1++;
				ri.Printf( PRINT_DEVELOPER, "renderermtl: mid-frame PSO creation on frame %llu (%s+%s)\n",
					(unsigned long long)m->framesRendered, vsName, fsName );
			}
			resultIdx = (uint16_t)idx;
		}
	}
	if ( resultIdx == MTL_INVALID_CACHE_INDEX ) {
		ri.Error( ERR_DROP, "renderermtl: invalid shader type %i for vertex layout", (int)key->shaderType );
	}
	return resultIdx;
}

static void mtl_build_dss_key( const Vk_Pipeline_Def *def, MtlDssKey *key ) {
	unsigned int stateBits = def->state_bits;

	Com_Memset( key, 0, sizeof( *key ) );
	if ( def->shader_type == TYPE_SIGNLE_TEXTURE_DF ) {
		stateBits |= GLS_DEPTHMASK_TRUE;
	}

	key->depthTestEnable = ( stateBits & GLS_DEPTHTEST_DISABLE ) ? 0u : 1u;
	key->depthWriteEnable = ( key->depthTestEnable && ( stateBits & GLS_DEPTHMASK_TRUE ) ) ? 1u : 0u;
	key->depthCompareEqual = ( stateBits & GLS_DEPTHFUNC_EQUAL ) ? 1u : 0u;
	key->shadowPhase = (uint8_t)def->shadow_phase;
	key->faceCulling = ( def->shadow_phase == SHADOW_EDGES ) ? (uint8_t)def->face_culling : 0u;
}

static uint16_t mtl_find_or_create_dss( MtlRuntime *m, const MtlDssKey *key ) {
	uint32_t i;

	for ( i = 0; i < m->dssCacheCount; i++ ) {
		if ( memcmp( &m->dssCacheKeys[i], key, sizeof( *key ) ) == 0 ) {
			return (uint16_t)i;
		}
	}

	if ( m->dssCacheCount >= MTL_MAX_DSS_CACHE ) {
		ri.Error( ERR_FATAL, "renderermtl: DepthStencilState cache full (%u)", (unsigned int)MTL_MAX_DSS_CACHE );
		return MTL_INVALID_CACHE_INDEX;
	}

	@autoreleasepool {
		MTLDepthStencilDescriptor *desc = [MTLDepthStencilDescriptor new];
		if ( !key->depthTestEnable ) {
			desc.depthCompareFunction = MTLCompareFunctionAlways;
		} else {
			desc.depthCompareFunction = key->depthCompareEqual
				? MTLCompareFunctionEqual
				: MTLCompareFunctionGreaterEqual;
		}
		desc.depthWriteEnabled = ( key->depthTestEnable && key->depthWriteEnable ) ? YES : NO;

		if ( key->shadowPhase == SHADOW_EDGES ) {
			MTLStencilDescriptor *sd = [MTLStencilDescriptor new];
			sd.stencilFailureOperation = MTLStencilOperationKeep;
			sd.depthFailureOperation = MTLStencilOperationKeep;
			sd.depthStencilPassOperation = ( key->faceCulling == CT_FRONT_SIDED )
				? MTLStencilOperationIncrementClamp
				: MTLStencilOperationDecrementClamp;
			sd.stencilCompareFunction = MTLCompareFunctionAlways;
			sd.readMask = 0xFF;
			sd.writeMask = 0xFF;
			desc.frontFaceStencil = sd;
			desc.backFaceStencil = sd;
		} else if ( key->shadowPhase == SHADOW_FS_QUAD ) {
			MTLStencilDescriptor *sd = [MTLStencilDescriptor new];
			sd.stencilFailureOperation = MTLStencilOperationKeep;
			sd.depthFailureOperation = MTLStencilOperationKeep;
			sd.depthStencilPassOperation = MTLStencilOperationKeep;
			sd.stencilCompareFunction = MTLCompareFunctionNotEqual;
			sd.readMask = 0xFF;
			sd.writeMask = 0xFF;
			desc.frontFaceStencil = sd;
			desc.backFaceStencil = sd;
		}

		id<MTLDepthStencilState> dss = [m->device newDepthStencilStateWithDescriptor:desc];
		if ( !dss ) {
			ri.Error( ERR_FATAL, "renderermtl: newDepthStencilStateWithDescriptor failed" );
			return MTL_INVALID_CACHE_INDEX;
		}

		uint32_t idx = m->dssCacheCount++;
		m->dssCacheKeys[idx] = *key;
		m->dssCacheStates[idx] = dss;
		return (uint16_t)idx;
	}
}

static uint8_t mtl_required_vtx_mask( Vk_Shader_Type shaderType ) {
	uint8_t mask = 0u;
	mtl_build_vertex_layout( shaderType, nil, &mask );
	return mask;
}

static uint8_t mtl_required_tex_mask( Vk_Shader_Type shaderType, int fogStage ) {
	uint8_t fogBit = ( fogStage && mtl_shader_supports_fog_stage( shaderType ) ) ? (1u << 3) : 0u;

	switch ( shaderType ) {
		case TYPE_COLOR_BLACK:
		case TYPE_COLOR_WHITE:
		case TYPE_COLOR_GREEN:
		case TYPE_COLOR_RED:
		case TYPE_DOT:
			return 0u;

		case TYPE_FOG_ONLY:
			return (1u << 1);

		case TYPE_SIGNLE_TEXTURE_LIGHTING:
		case TYPE_SIGNLE_TEXTURE_LIGHTING_LINEAR:
			return (uint8_t)( (1u << 0) | ( fogStage ? (1u << 1) : 0u ) );

		case TYPE_SIGNLE_TEXTURE_DF:
			return (1u << 0);

		case TYPE_SIGNLE_TEXTURE:
		case TYPE_SIGNLE_TEXTURE_ENV:
		case TYPE_SIGNLE_TEXTURE_IDENTITY:
		case TYPE_SIGNLE_TEXTURE_IDENTITY_ENV:
		case TYPE_SIGNLE_TEXTURE_FIXED_COLOR:
		case TYPE_SIGNLE_TEXTURE_FIXED_COLOR_ENV:
		case TYPE_SIGNLE_TEXTURE_ENT_COLOR:
		case TYPE_SIGNLE_TEXTURE_ENT_COLOR_ENV:
			return (uint8_t)( (1u << 0) | fogBit );

		case TYPE_MULTI_TEXTURE_ADD2_IDENTITY:
		case TYPE_MULTI_TEXTURE_ADD2_IDENTITY_ENV:
		case TYPE_MULTI_TEXTURE_MUL2_IDENTITY:
		case TYPE_MULTI_TEXTURE_MUL2_IDENTITY_ENV:
		case TYPE_MULTI_TEXTURE_ADD2_FIXED_COLOR:
		case TYPE_MULTI_TEXTURE_ADD2_FIXED_COLOR_ENV:
		case TYPE_MULTI_TEXTURE_MUL2_FIXED_COLOR:
		case TYPE_MULTI_TEXTURE_MUL2_FIXED_COLOR_ENV:
		case TYPE_MULTI_TEXTURE_MUL2:
		case TYPE_MULTI_TEXTURE_MUL2_ENV:
		case TYPE_MULTI_TEXTURE_ADD2_1_1:
		case TYPE_MULTI_TEXTURE_ADD2_1_1_ENV:
		case TYPE_MULTI_TEXTURE_ADD2:
		case TYPE_MULTI_TEXTURE_ADD2_ENV:
		case TYPE_BLEND2_ADD:
		case TYPE_BLEND2_ADD_ENV:
		case TYPE_BLEND2_MUL:
		case TYPE_BLEND2_MUL_ENV:
		case TYPE_BLEND2_ALPHA:
		case TYPE_BLEND2_ALPHA_ENV:
		case TYPE_BLEND2_ONE_MINUS_ALPHA:
		case TYPE_BLEND2_ONE_MINUS_ALPHA_ENV:
		case TYPE_BLEND2_MIX_ALPHA:
		case TYPE_BLEND2_MIX_ALPHA_ENV:
		case TYPE_BLEND2_MIX_ONE_MINUS_ALPHA:
		case TYPE_BLEND2_MIX_ONE_MINUS_ALPHA_ENV:
		case TYPE_BLEND2_DST_COLOR_SRC_ALPHA:
		case TYPE_BLEND2_DST_COLOR_SRC_ALPHA_ENV:
			return (uint8_t)( (1u << 0) | (1u << 1) | fogBit );

		default:
			return (uint8_t)( (1u << 0) | (1u << 1) | (1u << 2) | fogBit );
	}
}

static void mtl_decode_dynamic_state( const Vk_Pipeline_Def *def, MtlPipelineEntry *entry ) {
	switch ( def->face_culling ) {
		case CT_TWO_SIDED:
			entry->cullMode = (uint8_t)MTLCullModeNone;
			break;
		case CT_FRONT_SIDED:
			entry->cullMode = (uint8_t)( def->mirror ? MTLCullModeFront : MTLCullModeBack );
			break;
		case CT_BACK_SIDED:
			entry->cullMode = (uint8_t)( def->mirror ? MTLCullModeBack : MTLCullModeFront );
			break;
		default:
			entry->cullMode = (uint8_t)MTLCullModeNone;
			break;
	}

	entry->fillMode = (uint8_t)( ( def->state_bits & GLS_POLYMODE_LINE )
		? MTLTriangleFillModeLines
		: MTLTriangleFillModeFill );

	switch ( def->primitives ) {
		case LINE_LIST:      entry->primitiveType = (uint8_t)MTLPrimitiveTypeLine; break;
		case POINT_LIST:     entry->primitiveType = (uint8_t)MTLPrimitiveTypePoint; break;
		case TRIANGLE_STRIP: entry->primitiveType = (uint8_t)MTLPrimitiveTypeTriangleStrip; break;
		default:             entry->primitiveType = (uint8_t)MTLPrimitiveTypeTriangle; break;
	}

	entry->polygonOffset = def->polygon_offset ? 1u : 0u;
	entry->shadowPhase = (uint8_t)def->shadow_phase;
	entry->requiredVtxMask = mtl_required_vtx_mask( def->shader_type );
	entry->requiredTexMask = mtl_required_tex_mask( def->shader_type, def->fog_stage );
}

void mtl_pipeline_init( MtlRuntime *m ) {
	if ( !m ) {
		return;
	}
	Com_Memset( m->pipelineEntries, 0, sizeof( m->pipelineEntries ) );
	Com_Memset( m->psoCacheKeys, 0, sizeof( m->psoCacheKeys ) );
	Com_Memset( m->dssCacheKeys, 0, sizeof( m->dssCacheKeys ) );
	Com_Memset( m->samplerDefs, 0, sizeof( m->samplerDefs ) );
	m->psoCacheCount = 0;
	m->dssCacheCount = 0;
	m->samplerCount = 0;
}

void mtl_pipeline_shutdown( MtlRuntime *m ) {
	uint32_t i;

	if ( !m ) {
		return;
	}
	for ( i = 0; i < MTL_MAX_PSO_CACHE; i++ ) {
		m->psoCacheStates[i] = nil;
	}
	for ( i = 0; i < MTL_MAX_DSS_CACHE; i++ ) {
		m->dssCacheStates[i] = nil;
	}
	for ( i = 0; i < MAX_VK_SAMPLERS; i++ ) {
		m->samplerStates[i] = nil;
	}
	m->psoCacheCount = 0;
	m->dssCacheCount = 0;
	m->samplerCount = 0;
	vk.pipelines_count = 0;
	vk.pipelines_world_base = 0;
	vk.pipeline_create_count = 0;
}

void mtl_pipeline_release_world( MtlRuntime *m ) {
	if ( !m ) {
		return;
	}
	if ( vk.pipelines_count > vk.pipelines_world_base ) {
		Com_Memset( &m->pipelineEntries[vk.pipelines_world_base], 0,
			(size_t)( vk.pipelines_count - vk.pipelines_world_base ) * sizeof( MtlPipelineEntry ) );
		vk.pipelines_count = vk.pipelines_world_base;
	}
}

id<MTLRenderPipelineState> mtl_pipeline_get_pso( MtlRuntime *m, uint32_t index, renderPass_t pass ) {
	MtlPipelineEntry *entry;
	uint16_t psoIdx;

	if ( !m || index >= vk.pipelines_count || pass >= RENDER_PASS_COUNT ) {
		return nil;
	}
	if ( pass == RENDER_PASS_POST_BLOOM ) {
		pass = RENDER_PASS_MAIN;
	}
	entry = &m->pipelineEntries[index];
	psoIdx = entry->psoIndex[pass];
	if ( psoIdx == MTL_INVALID_CACHE_INDEX ) {
		MtlPsoKey key;
		mtl_build_pso_key( m, &entry->def, pass, &key );
		psoIdx = mtl_find_or_create_pso( m, &key );
		entry->psoIndex[pass] = psoIdx;
		if ( pass == RENDER_PASS_MAIN ) {
			entry->psoIndex[RENDER_PASS_POST_BLOOM] = psoIdx;
		}
	}
	return ( psoIdx < m->psoCacheCount ) ? m->psoCacheStates[psoIdx] : nil;
}

id<MTLDepthStencilState> mtl_pipeline_get_dss( MtlRuntime *m, uint32_t index ) {
	MtlPipelineEntry *entry;
	uint16_t dssIdx;

	if ( !m || index >= vk.pipelines_count ) {
		return nil;
	}
	entry = &m->pipelineEntries[index];
	dssIdx = entry->dssIndex;
	if ( dssIdx == MTL_INVALID_CACHE_INDEX ) {
		MtlDssKey key;
		mtl_build_dss_key( &entry->def, &key );
		dssIdx = mtl_find_or_create_dss( m, &key );
		entry->dssIndex = dssIdx;
	}
	return ( dssIdx < m->dssCacheCount ) ? m->dssCacheStates[dssIdx] : nil;
}

static MTLSamplerAddressMode mtl_address_mode( VkSamplerAddressMode mode ) {
	switch ( mode ) {
		case VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE:   return MTLSamplerAddressModeClampToEdge;
		case VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_BORDER: return MTLSamplerAddressModeClampToZero;
		case VK_SAMPLER_ADDRESS_MODE_REPEAT:
		default:                                      return MTLSamplerAddressModeRepeat;
	}
}

id<MTLSamplerState> mtl_find_sampler( MtlRuntime *m, const Vk_Sampler_Def *def ) {
	uint32_t i;

	if ( !m || !m->device || !def ) {
		return nil;
	}
	for ( i = 0; i < m->samplerCount; i++ ) {
		if ( memcmp( &m->samplerDefs[i], def, sizeof( *def ) ) == 0 ) {
			return m->samplerStates[i];
		}
	}

	if ( m->samplerCount >= MAX_VK_SAMPLERS ) {
		ri.Error( ERR_DROP, "renderermtl: MAX_VK_SAMPLERS (%u) hit", (unsigned int)MAX_VK_SAMPLERS );
		return m->samplerStates[0];
	}

	@autoreleasepool {
		MTLSamplerDescriptor *sd = [MTLSamplerDescriptor new];
		MTLSamplerAddressMode addr = mtl_address_mode( def->address_mode );
		MTLSamplerMinMagFilter magFilter = ( def->gl_mag_filter == GL_NEAREST )
			? MTLSamplerMinMagFilterNearest
			: MTLSamplerMinMagFilterLinear;
		MTLSamplerMinMagFilter minFilter = MTLSamplerMinMagFilterLinear;
		MTLSamplerMipFilter mipFilter = MTLSamplerMipFilterNotMipmapped;
		float maxLod = FLT_MAX;

		switch ( def->gl_min_filter ) {
			case GL_NEAREST:
				minFilter = MTLSamplerMinMagFilterNearest;
				mipFilter = MTLSamplerMipFilterNotMipmapped;
				maxLod = 0.25f;
				break;
			case GL_LINEAR:
				minFilter = MTLSamplerMinMagFilterLinear;
				mipFilter = MTLSamplerMipFilterNotMipmapped;
				maxLod = 0.25f;
				break;
			case GL_NEAREST_MIPMAP_NEAREST:
				minFilter = MTLSamplerMinMagFilterNearest;
				mipFilter = MTLSamplerMipFilterNearest;
				break;
			case GL_LINEAR_MIPMAP_NEAREST:
				minFilter = MTLSamplerMinMagFilterLinear;
				mipFilter = MTLSamplerMipFilterNearest;
				break;
			case GL_NEAREST_MIPMAP_LINEAR:
				minFilter = MTLSamplerMinMagFilterNearest;
				mipFilter = MTLSamplerMipFilterLinear;
				break;
			case GL_LINEAR_MIPMAP_LINEAR:
			default:
				minFilter = MTLSamplerMinMagFilterLinear;
				mipFilter = MTLSamplerMipFilterLinear;
				break;
		}

		if ( def->max_lod_1_0 ) {
			maxLod = 1.0f;
		}

		sd.sAddressMode = addr;
		sd.tAddressMode = addr;
		sd.rAddressMode = addr;
		sd.magFilter = magFilter;
		sd.minFilter = minFilter;
		sd.mipFilter = mipFilter;
		sd.lodMinClamp = 0.0f;
		sd.lodMaxClamp = maxLod;
		sd.normalizedCoordinates = YES;

		if ( def->noAnisotropy ||
		     mipFilter == MTLSamplerMipFilterNotMipmapped ||
		     mipFilter == MTLSamplerMipFilterNearest ||
		     magFilter == MTLSamplerMinMagFilterNearest ) {
			sd.maxAnisotropy = 1;
		} else if ( r_ext_texture_filter_anisotropic && r_ext_texture_filter_anisotropic->integer ) {
			int req = r_ext_max_anisotropy ? r_ext_max_anisotropy->integer : 1;
			if ( req < 1 ) {
				req = 1;
			} else if ( req > 16 ) {
				req = 16;
			}
			sd.maxAnisotropy = (NSUInteger)req;
		} else {
			sd.maxAnisotropy = 1;
		}

		id<MTLSamplerState> smp = [m->device newSamplerStateWithDescriptor:sd];
		if ( !smp ) {
			ri.Error( ERR_FATAL, "renderermtl: newSamplerStateWithDescriptor failed" );
			return nil;
		}

		uint32_t idx = m->samplerCount++;
		m->samplerDefs[idx] = *def;
		m->samplerStates[idx] = smp;
		return smp;
	}
}

void vk_destroy_samplers( void ) {
	MtlRuntime *m = g_mtl;
	uint32_t i;

	if ( !m ) {
		return;
	}
	for ( i = 0; i < m->samplerCount; i++ ) {
		m->samplerStates[i] = nil;
		Com_Memset( &m->samplerDefs[i], 0, sizeof( m->samplerDefs[i] ) );
	}
	m->samplerCount = 0;
}

uint32_t vk_find_pipeline_ext( uint32_t base, const Vk_Pipeline_Def *def, qboolean use ) {
	MtlRuntime *m = g_mtl;
	uint32_t index;
	MtlPipelineEntry *entry;

	(void)use;
	if ( !m || !def ) {
		return 0;
	}

	for ( index = base; index < vk.pipelines_count; index++ ) {
		if ( memcmp( &m->pipelineEntries[index].def, def, sizeof( *def ) ) == 0 ) {
			goto ready;
		}
	}

	if ( vk.pipelines_count >= MAX_VK_PIPELINES ) {
		ri.Error( ERR_DROP, "renderermtl: MAX_VK_PIPELINES (%u) reached", (unsigned int)MAX_VK_PIPELINES );
		return 0;
	}

	index = vk.pipelines_count++;
	entry = &m->pipelineEntries[index];
	Com_Memset( entry, 0, sizeof( *entry ) );
	entry->def = *def;
	for ( uint32_t p = 0; p < RENDER_PASS_COUNT; p++ ) {
		entry->psoIndex[p] = MTL_INVALID_CACHE_INDEX;
	}
	entry->dssIndex = MTL_INVALID_CACHE_INDEX;
	mtl_decode_dynamic_state( def, entry );

ready:
	(void)mtl_pipeline_get_pso( m, index, RENDER_PASS_MAIN );
	if ( m->screenMapColor != nil ) {
		(void)mtl_pipeline_get_pso( m, index, RENDER_PASS_SCREENMAP );
	}
	(void)mtl_pipeline_get_dss( m, index );
	return index;
}

void vk_get_pipeline_def( uint32_t pipeline, Vk_Pipeline_Def *def ) {
	MtlRuntime *m = g_mtl;

	if ( !def ) {
		return;
	}
	if ( !m || pipeline >= vk.pipelines_count ) {
		Com_Memset( def, 0, sizeof( *def ) );
	} else {
		Com_Memcpy( def, &m->pipelineEntries[pipeline].def, sizeof( *def ) );
	}
}

void vk_create_pipelines( void ) {
	MtlRuntime *m = g_mtl;
	unsigned int state_bits;
	Vk_Pipeline_Def def;

	if ( !m ) {
		return;
	}

	mtl_post_build_pipelines( m );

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
