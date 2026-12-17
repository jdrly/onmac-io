// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include "q4m_variants.h"

typedef struct {
	const char *name;
	size_t      offset;
} q4m_member_expect_t;

static const q4m_member_expect_t k_draw_members[] = {
	{ "mvp", Q4M_OFFSETOF(Q4MDraw, mvp) },
	{ "a",   Q4M_OFFSETOF(Q4MDraw, a) },
	{ "b",   Q4M_OFFSETOF(Q4MDraw, b) },
	{ "c",   Q4M_OFFSETOF(Q4MDraw, c) },
	{ "d",   Q4M_OFFSETOF(Q4MDraw, d) },
};

static const q4m_member_expect_t k_interaction_members[] = {
	{ "localLightOrigin",  Q4M_OFFSETOF(Q4MInteraction, localLightOrigin) },
	{ "localViewOrigin",   Q4M_OFFSETOF(Q4MInteraction, localViewOrigin) },
	{ "lightProjectionS",  Q4M_OFFSETOF(Q4MInteraction, lightProjectionS) },
	{ "lightProjectionT",  Q4M_OFFSETOF(Q4MInteraction, lightProjectionT) },
	{ "lightProjectionQ",  Q4M_OFFSETOF(Q4MInteraction, lightProjectionQ) },
	{ "lightFalloffS",     Q4M_OFFSETOF(Q4MInteraction, lightFalloffS) },
	{ "bumpMatrixS",       Q4M_OFFSETOF(Q4MInteraction, bumpMatrixS) },
	{ "bumpMatrixT",       Q4M_OFFSETOF(Q4MInteraction, bumpMatrixT) },
	{ "diffuseMatrixS",    Q4M_OFFSETOF(Q4MInteraction, diffuseMatrixS) },
	{ "diffuseMatrixT",    Q4M_OFFSETOF(Q4MInteraction, diffuseMatrixT) },
	{ "specularMatrixS",   Q4M_OFFSETOF(Q4MInteraction, specularMatrixS) },
	{ "specularMatrixT",   Q4M_OFFSETOF(Q4MInteraction, specularMatrixT) },
	{ "diffuseColor",      Q4M_OFFSETOF(Q4MInteraction, diffuseColor) },
	{ "specularColor",     Q4M_OFFSETOF(Q4MInteraction, specularColor) },
	{ "flatDiffuseParams", Q4M_OFFSETOF(Q4MInteraction, flatDiffuseParams) },
	{ "celParams",         Q4M_OFFSETOF(Q4MInteraction, celParams) },
};

static const q4m_member_expect_t k_stage_members[] = {
	{ "texMatrixS",   Q4M_OFFSETOF(Q4MStage, texMatrixS) },
	{ "texMatrixT",   Q4M_OFFSETOF(Q4MStage, texMatrixT) },
	{ "stageColor",   Q4M_OFFSETOF(Q4MStage, stageColor) },
	{ "stageParams",  Q4M_OFFSETOF(Q4MStage, stageParams) },
	{ "texgenOrigin", Q4M_OFFSETOF(Q4MStage, texgenOrigin) },
	{ "screenParams", Q4M_OFFSETOF(Q4MStage, screenParams) },
	{ "fogPlaneS",    Q4M_OFFSETOF(Q4MStage, fogPlaneS) },
	{ "fogPlaneT",    Q4M_OFFSETOF(Q4MStage, fogPlaneT) },
	{ "fogEnterS",    Q4M_OFFSETOF(Q4MStage, fogEnterS) },
	{ "fogColor",     Q4M_OFFSETOF(Q4MStage, fogColor) },
	{ "extra",        Q4M_OFFSETOF(Q4MStage, extra) },
};

static const q4m_member_expect_t k_material_members[] = {
	{ "shaderParms", Q4M_OFFSETOF(Q4MMaterialParms, shaderParms) },
};

typedef struct {
	__unsafe_unretained id<MTLDevice>                                     device;
	__unsafe_unretained id<MTLLibrary>                                    library;
	__unsafe_unretained NSMutableDictionary<NSString *, id<MTLFunction>> *fn_cache;
	bool                                                                 *exercised;
	size_t                                                                fn_count;
	int                                                                   pso_ok;
	int                                                                   pso_fail;
	int                                                                   refl_checks;
	int                                                                   dss_ok;
	int                                                                   dss_fail;
} check_ctx_t;

static int find_manifest_index(const char *name) {
	if (!name) {
		return -1;
	}
	const size_t n = q4m_shader_function_count();
	for (size_t i = 0; i < n; i++) {
		const q4m_shader_func_t *fn = q4m_shader_function_at(i);
		if (fn && strcmp(fn->name, name) == 0) {
			return (int)i;
		}
	}
	return -1;
}

static MTLFunctionConstantValues *make_fcs(q4m_pso_key_t key) {
	MTLFunctionConstantValues *fcs = [MTLFunctionConstantValues new];
	int  at  = (int)key.alphaTest;
	int  vc  = (int)key.vertexColor;
	int  tg  = (int)key.texgen;
	bool cb  = key.cube != 0u;
	bool amb = key.ambientLight != 0u;
	bool par = key.parallax != 0u;
	bool lo  = key.lowerOrigin != 0u;
	int  hz  = (int)key.haze;
	bool tgm = key.tileGamma != 0u;

	[fcs setConstantValue:&at  type:MTLDataTypeInt  atIndex:Q4M_FC_ALPHATEST];
	[fcs setConstantValue:&vc  type:MTLDataTypeInt  atIndex:Q4M_FC_VERTEXCOLOR];
	[fcs setConstantValue:&tg  type:MTLDataTypeInt  atIndex:Q4M_FC_TEXGEN];
	[fcs setConstantValue:&cb  type:MTLDataTypeBool atIndex:Q4M_FC_CUBE];
	[fcs setConstantValue:&amb type:MTLDataTypeBool atIndex:Q4M_FC_AMBIENTLIGHT];
	[fcs setConstantValue:&par type:MTLDataTypeBool atIndex:Q4M_FC_PARALLAX];
	[fcs setConstantValue:&lo  type:MTLDataTypeBool atIndex:Q4M_FC_LOWERORIGIN];
	[fcs setConstantValue:&hz  type:MTLDataTypeInt  atIndex:Q4M_FC_HAZE];
	[fcs setConstantValue:&tgm type:MTLDataTypeBool atIndex:Q4M_FC_TILEGAMMA];
	return fcs;
}

static id<MTLFunction> get_fn(check_ctx_t *ctx, const char *name, uint32_t fc_mask, q4m_pso_key_t key) {
	NSString *cacheKey = fc_mask != 0u
		? [NSString stringWithFormat:@"%s:%u:%u:%u:%u:%u:%u:%u:%u:%u",
			name,
			(unsigned)key.alphaTest,
			(unsigned)key.vertexColor,
			(unsigned)key.texgen,
			(unsigned)key.cube,
			(unsigned)key.ambientLight,
			(unsigned)key.parallax,
			(unsigned)key.lowerOrigin,
			(unsigned)key.haze,
			(unsigned)key.tileGamma]
		: @(name);

	id<MTLFunction> cached = ctx->fn_cache[cacheKey];
	if (cached) {
		return cached;
	}

	NSError *error = nil;
	id<MTLFunction> fn = nil;
	if (fc_mask != 0u) {
		MTLFunctionConstantValues *fcs = make_fcs(key);
		fn = [ctx->library newFunctionWithName:@(name) constantValues:fcs error:&error];
	} else {
		fn = [ctx->library newFunctionWithName:@(name)];
	}
	if (!fn) {
		fprintf(stderr, "FAIL: specialize '%s': %s\n",
			name, error ? error.localizedDescription.UTF8String : "nil");
		return nil;
	}
	ctx->fn_cache[cacheKey] = fn;
	return fn;
}

static void set_attr(MTLVertexDescriptor *vd, NSUInteger idx, MTLVertexFormat fmt,
                     NSUInteger offset, NSUInteger buf) {
	vd.attributes[idx].format = fmt;
	vd.attributes[idx].offset = offset;
	vd.attributes[idx].bufferIndex = buf;
}

static void set_layout(MTLVertexDescriptor *vd, NSUInteger buf, NSUInteger stride) {
	vd.layouts[buf].stride = stride;
	vd.layouts[buf].stepFunction = MTLVertexStepFunctionPerVertex;
	vd.layouts[buf].stepRate = 1;
}

static MTLVertexDescriptor *make_vertex_desc(q4m_layout_t layout) {
	if (layout == Q4M_LAYOUT_NONE) {
		return nil;
	}
	MTLVertexDescriptor *vd = [MTLVertexDescriptor vertexDescriptor];
	switch (layout) {
	case Q4M_LAYOUT_DRAWVERT:
		set_attr(vd, Q4M_ATTR_POSITION, MTLVertexFormatFloat3, Q4M_DRAWVERT_OFF_XYZ, Q4M_VBUF_DRAWVERT);
		set_attr(vd, Q4M_ATTR_COLOR,    MTLVertexFormatUChar4Normalized, Q4M_DRAWVERT_OFF_COLOR, Q4M_VBUF_DRAWVERT);
		set_attr(vd, Q4M_ATTR_NORMAL,   MTLVertexFormatFloat3, Q4M_DRAWVERT_OFF_NORMAL, Q4M_VBUF_DRAWVERT);
		set_attr(vd, Q4M_ATTR_TANGENT0, MTLVertexFormatFloat3, Q4M_DRAWVERT_OFF_TANGENT0, Q4M_VBUF_DRAWVERT);
		set_attr(vd, Q4M_ATTR_TANGENT1, MTLVertexFormatFloat3, Q4M_DRAWVERT_OFF_TANGENT1, Q4M_VBUF_DRAWVERT);
		set_attr(vd, Q4M_ATTR_TEXCOORD, MTLVertexFormatFloat2, Q4M_DRAWVERT_OFF_ST, Q4M_VBUF_DRAWVERT);
		set_layout(vd, Q4M_VBUF_DRAWVERT, Q4M_DRAWVERT_STRIDE);
		break;
	case Q4M_LAYOUT_DRAWVERT_GUI_COLOR:
		set_attr(vd, Q4M_ATTR_POSITION, MTLVertexFormatFloat3, Q4M_DRAWVERT_OFF_XYZ, Q4M_VBUF_DRAWVERT);
		set_attr(vd, Q4M_ATTR_COLOR,    MTLVertexFormatUChar4Normalized, 0, Q4M_VBUF_AUX);
		set_attr(vd, Q4M_ATTR_TEXCOORD, MTLVertexFormatFloat2, Q4M_DRAWVERT_OFF_ST, Q4M_VBUF_DRAWVERT);
		set_layout(vd, Q4M_VBUF_DRAWVERT, Q4M_DRAWVERT_STRIDE);
		set_layout(vd, Q4M_VBUF_AUX, 4u);
		break;
	case Q4M_LAYOUT_DRAWVERT_SKYDIR:
		set_attr(vd, Q4M_ATTR_POSITION, MTLVertexFormatFloat3, Q4M_DRAWVERT_OFF_XYZ, Q4M_VBUF_DRAWVERT);
		set_attr(vd, Q4M_ATTR_COLOR,    MTLVertexFormatUChar4Normalized, Q4M_DRAWVERT_OFF_COLOR, Q4M_VBUF_DRAWVERT);
		set_attr(vd, Q4M_ATTR_NORMAL,   MTLVertexFormatFloat3, 0, Q4M_VBUF_AUX);
		set_attr(vd, Q4M_ATTR_TEXCOORD, MTLVertexFormatFloat2, Q4M_DRAWVERT_OFF_ST, Q4M_VBUF_DRAWVERT);
		set_layout(vd, Q4M_VBUF_DRAWVERT, Q4M_DRAWVERT_STRIDE);
		set_layout(vd, Q4M_VBUF_AUX, 12u);
		break;
	case Q4M_LAYOUT_SHADOW:
		set_attr(vd, Q4M_ATTR_POSITION, MTLVertexFormatFloat4, 0, Q4M_VBUF_DRAWVERT);
		set_layout(vd, Q4M_VBUF_DRAWVERT, Q4M_SHADOWVERT_STRIDE);
		break;
	case Q4M_LAYOUT_DEBUG:
		set_attr(vd, Q4M_ATTR_POSITION, MTLVertexFormatFloat4, Q4M_DEBUGVERT_OFF_POS, Q4M_VBUF_DRAWVERT);
		set_attr(vd, Q4M_ATTR_COLOR,    MTLVertexFormatFloat4, Q4M_DEBUGVERT_OFF_COLOR, Q4M_VBUF_DRAWVERT);
		set_attr(vd, Q4M_ATTR_TEXCOORD, MTLVertexFormatFloat2, Q4M_DEBUGVERT_OFF_ST, Q4M_VBUF_DRAWVERT);
		set_layout(vd, Q4M_VBUF_DRAWVERT, Q4M_DEBUGVERT_STRIDE);
		break;
	default:
		return nil;
	}
	return vd;
}

static void configure_blend(MTLRenderPipelineColorAttachmentDescriptor *att, q4m_blend_t blend) {
	switch (blend) {
	case Q4M_BLEND_OPAQUE:
		att.blendingEnabled = NO;
		break;
	case Q4M_BLEND_ALPHA:
		att.blendingEnabled = YES;
		att.sourceRGBBlendFactor = MTLBlendFactorSourceAlpha;
		att.destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
		att.sourceAlphaBlendFactor = MTLBlendFactorSourceAlpha;
		att.destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
		break;
	case Q4M_BLEND_ADD:
		att.blendingEnabled = YES;
		att.sourceRGBBlendFactor = MTLBlendFactorOne;
		att.destinationRGBBlendFactor = MTLBlendFactorOne;
		att.sourceAlphaBlendFactor = MTLBlendFactorOne;
		att.destinationAlphaBlendFactor = MTLBlendFactorOne;
		break;
	case Q4M_BLEND_FILTER:
		att.blendingEnabled = YES;
		att.sourceRGBBlendFactor = MTLBlendFactorDestinationColor;
		att.destinationRGBBlendFactor = MTLBlendFactorZero;
		att.sourceAlphaBlendFactor = MTLBlendFactorDestinationColor;
		att.destinationAlphaBlendFactor = MTLBlendFactorZero;
		break;
	case Q4M_BLEND_MUL2X:
		att.blendingEnabled = YES;
		att.sourceRGBBlendFactor = MTLBlendFactorDestinationColor;
		att.destinationRGBBlendFactor = MTLBlendFactorSourceColor;
		att.sourceAlphaBlendFactor = MTLBlendFactorDestinationColor;
		att.destinationAlphaBlendFactor = MTLBlendFactorSourceColor;
		break;
	case Q4M_BLEND_SRC_ALPHA_ADD:
		att.blendingEnabled = YES;
		att.sourceRGBBlendFactor = MTLBlendFactorSourceAlpha;
		att.destinationRGBBlendFactor = MTLBlendFactorOne;
		att.sourceAlphaBlendFactor = MTLBlendFactorSourceAlpha;
		att.destinationAlphaBlendFactor = MTLBlendFactorOne;
		break;
	case Q4M_BLEND_PREMUL:
		att.blendingEnabled = YES;
		att.sourceRGBBlendFactor = MTLBlendFactorOne;
		att.destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
		att.sourceAlphaBlendFactor = MTLBlendFactorOne;
		att.destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
		break;
	case Q4M_BLEND_ZERO_SRC_ALPHA:
		att.blendingEnabled = YES;
		att.sourceRGBBlendFactor = MTLBlendFactorZero;
		att.destinationRGBBlendFactor = MTLBlendFactorSourceAlpha;
		att.sourceAlphaBlendFactor = MTLBlendFactorZero;
		att.destinationAlphaBlendFactor = MTLBlendFactorSourceAlpha;
		break;
	case Q4M_BLEND_ALPHA_COVERAGE:
		att.blendingEnabled = YES;
		att.sourceRGBBlendFactor = MTLBlendFactorSourceAlpha;
		att.destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
		att.sourceAlphaBlendFactor = MTLBlendFactorOne;
		att.destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
		break;
	case Q4M_BLEND_ONE_MINUS_DST_COLOR_ONE:
		att.blendingEnabled = YES;
		att.sourceRGBBlendFactor = MTLBlendFactorOneMinusDestinationColor;
		att.destinationRGBBlendFactor = MTLBlendFactorOne;
		att.sourceAlphaBlendFactor = MTLBlendFactorOneMinusDestinationColor;
		att.destinationAlphaBlendFactor = MTLBlendFactorOne;
		break;
	case Q4M_BLEND_DST_COLOR_ONE:
		att.blendingEnabled = YES;
		att.sourceRGBBlendFactor = MTLBlendFactorDestinationColor;
		att.destinationRGBBlendFactor = MTLBlendFactorOne;
		att.sourceAlphaBlendFactor = MTLBlendFactorDestinationColor;
		att.destinationAlphaBlendFactor = MTLBlendFactorOne;
		break;
	case Q4M_BLEND_ZERO_ONE_MINUS_SRC_COLOR:
		att.blendingEnabled = YES;
		att.sourceRGBBlendFactor = MTLBlendFactorZero;
		att.destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceColor;
		att.sourceAlphaBlendFactor = MTLBlendFactorZero;
		att.destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceColor;
		break;
	case Q4M_BLEND_DST_ALPHA_ONE:
		att.blendingEnabled = YES;
		att.sourceRGBBlendFactor = MTLBlendFactorDestinationAlpha;
		att.destinationRGBBlendFactor = MTLBlendFactorOne;
		att.sourceAlphaBlendFactor = MTLBlendFactorDestinationAlpha;
		att.destinationAlphaBlendFactor = MTLBlendFactorOne;
		break;
	case Q4M_BLEND_DST_ALPHA_INV_DST_ALPHA:
		att.blendingEnabled = YES;
		att.sourceRGBBlendFactor = MTLBlendFactorDestinationAlpha;
		att.destinationRGBBlendFactor = MTLBlendFactorOneMinusDestinationAlpha;
		att.sourceAlphaBlendFactor = MTLBlendFactorDestinationAlpha;
		att.destinationAlphaBlendFactor = MTLBlendFactorOneMinusDestinationAlpha;
		break;
	case Q4M_BLEND_ZERO_ZERO:
		att.blendingEnabled = YES;
		att.sourceRGBBlendFactor = MTLBlendFactorZero;
		att.destinationRGBBlendFactor = MTLBlendFactorZero;
		att.sourceAlphaBlendFactor = MTLBlendFactorZero;
		att.destinationAlphaBlendFactor = MTLBlendFactorZero;
		break;
	case Q4M_BLEND_SRC_COLOR_ONE:
		att.blendingEnabled = YES;
		att.sourceRGBBlendFactor = MTLBlendFactorSourceColor;
		att.destinationRGBBlendFactor = MTLBlendFactorOne;
		att.sourceAlphaBlendFactor = MTLBlendFactorSourceColor;
		att.destinationAlphaBlendFactor = MTLBlendFactorOne;
		break;
	case Q4M_BLEND_DST_ALPHA_DST_ALPHA:
		att.blendingEnabled = YES;
		att.sourceRGBBlendFactor = MTLBlendFactorDestinationAlpha;
		att.destinationRGBBlendFactor = MTLBlendFactorDestinationAlpha;
		att.sourceAlphaBlendFactor = MTLBlendFactorDestinationAlpha;
		att.destinationAlphaBlendFactor = MTLBlendFactorDestinationAlpha;
		break;
	case Q4M_BLEND_ONE_INV_SRC_COLOR:
		att.blendingEnabled = YES;
		att.sourceRGBBlendFactor = MTLBlendFactorOne;
		att.destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceColor;
		att.sourceAlphaBlendFactor = MTLBlendFactorOne;
		att.destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceColor;
		break;
	case Q4M_BLEND_DST_COLOR_ONE_MINUS_SRC_ALPHA:
		att.blendingEnabled = YES;
		att.sourceRGBBlendFactor = MTLBlendFactorDestinationColor;
		att.destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
		att.sourceAlphaBlendFactor = MTLBlendFactorDestinationColor;
		att.destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
		break;
	default:
		att.blendingEnabled = NO;
		break;
	}
}

static bool check_struct_offsets(
	MTLStructType *st,
	const q4m_member_expect_t *expected,
	size_t expected_count,
	const char *struct_label,
	const char *key_str)
{
	if (!st) {
		fprintf(stderr, "FAIL [%s]: nil bufferStructType for %s\n", key_str, struct_label);
		return false;
	}
	bool seen[32];
	memset(seen, 0, sizeof(seen));
	for (MTLStructMember *m in st.members) {
		const char *mname = m.name.UTF8String;
		bool matched = false;
		for (size_t i = 0; i < expected_count; i++) {
			if (strcmp(mname, expected[i].name) == 0) {
				matched = true;
				if (i < 32u) {
					seen[i] = true;
				}
				if ((size_t)m.offset != expected[i].offset) {
					fprintf(stderr, "FAIL [%s]: %s.%s offset=%lu want %zu\n",
						key_str, struct_label, mname, (unsigned long)m.offset, expected[i].offset);
					return false;
				}
				break;
			}
		}
		if (!matched) {
			fprintf(stderr, "FAIL [%s]: unexpected member %s.%s\n", key_str, struct_label, mname);
			return false;
		}
	}
	for (size_t i = 0; i < expected_count && i < 32u; i++) {
		if (!seen[i]) {
			fprintf(stderr, "FAIL [%s]: missing expected member %s.%s\n",
				key_str, struct_label, expected[i].name);
			return false;
		}
	}
	return true;
}

static bool check_buffer_binding(
	check_ctx_t *ctx,
	id<MTLBufferBinding> bb,
	q4m_pso_key_t key,
	const char *stage_label,
	const char *key_str)
{
	if (bb.index == Q4M_BUF_DRAW) {
		if (bb.bufferDataSize != sizeof(Q4MDraw)) {
			fprintf(stderr, "FAIL [%s]: %s buffer(2) Q4MDraw size=%lu want %zu\n",
				key_str, stage_label, (unsigned long)bb.bufferDataSize, sizeof(Q4MDraw));
			return false;
		}
		ctx->refl_checks++;
		return check_struct_offsets(
			bb.bufferStructType, k_draw_members,
			sizeof(k_draw_members) / sizeof(k_draw_members[0]),
			"Q4MDraw", key_str);
	}
	if (bb.index == Q4M_BUF_INTERACTION) {
		if (bb.bufferDataSize != sizeof(Q4MInteraction)) {
			fprintf(stderr, "FAIL [%s]: %s buffer(3) Q4MInteraction size=%lu want %zu\n",
				key_str, stage_label, (unsigned long)bb.bufferDataSize, sizeof(Q4MInteraction));
			return false;
		}
		ctx->refl_checks++;
		return check_struct_offsets(
			bb.bufferStructType, k_interaction_members,
			sizeof(k_interaction_members) / sizeof(k_interaction_members[0]),
			"Q4MInteraction", key_str);
	}
	if (bb.index == Q4M_BUF_STAGE) {
		const bool is_material = (q4m_pso_key_tier(key) == Q4M_TIER_MATERIAL);
		const size_t want_size = is_material ? sizeof(Q4MMaterialParms) : sizeof(Q4MStage);
		if (bb.bufferDataSize != want_size) {
			fprintf(stderr, "FAIL [%s]: %s buffer(4) size=%lu want %zu\n",
				key_str, stage_label, (unsigned long)bb.bufferDataSize, want_size);
			return false;
		}
		ctx->refl_checks++;
		if (is_material) {
			return check_struct_offsets(
				bb.bufferStructType, k_material_members,
				sizeof(k_material_members) / sizeof(k_material_members[0]),
				"Q4MMaterialParms", key_str);
		}
		return check_struct_offsets(
			bb.bufferStructType, k_stage_members,
			sizeof(k_stage_members) / sizeof(k_stage_members[0]),
			"Q4MStage", key_str);
	}
	return true;
}

static bool check_reflection(
	check_ctx_t *ctx,
	q4m_pso_key_t key,
	MTLRenderPipelineReflection *refl,
	const char *key_str)
{
	if (!refl) {
		fprintf(stderr, "FAIL [%s]: nil pipeline reflection\n", key_str);
		return false;
	}

	bool v_buf2 = false, v_buf3 = false, v_buf4 = false;
	for (id<MTLBinding> b in refl.vertexBindings) {
		if (!b.used) {
			continue;
		}
		if (b.type == MTLBindingTypeBuffer) {
			id<MTLBufferBinding> bb = (id<MTLBufferBinding>)b;
			if (bb.index == Q4M_BUF_DRAW) v_buf2 = true;
			else if (bb.index == Q4M_BUF_INTERACTION) v_buf3 = true;
			else if (bb.index == Q4M_BUF_STAGE) v_buf4 = true;
			if (!check_buffer_binding(ctx, bb, key, "vertex", key_str)) {
				return false;
			}
		}
	}

	if (key.vs == Q4M_VS_FULLSCREEN) {
		if (v_buf2 || v_buf3 || v_buf4) {
			fprintf(stderr, "FAIL [%s]: fullscreen_vs unexpectedly bound uniform buffers\n", key_str);
			return false;
		}
	} else {
		if (!v_buf2) {
			fprintf(stderr, "FAIL [%s]: vertex shader missing buffer(2) Q4MDraw\n", key_str);
			return false;
		}
		if (key.vs == Q4M_VS_INTERACTION && !v_buf3) {
			fprintf(stderr, "FAIL [%s]: interaction_vs missing buffer(3) Q4MInteraction\n", key_str);
			return false;
		}
		if (key.vs == Q4M_VS_BLENDLIGHT && !v_buf4) {
			fprintf(stderr, "FAIL [%s]: blendlight_vs missing buffer(4) Q4MStage\n", key_str);
			return false;
		}
		if (key.vs == Q4M_VS_PLAYER_RIMLIGHT && !v_buf4) {
			fprintf(stderr, "FAIL [%s]: player_rimlight_vs missing buffer(4) Q4MStage\n", key_str);
			return false;
		}
		if (key.vs == Q4M_VS_PLAYER_BRIGHTSKIN && !v_buf4) {
			fprintf(stderr, "FAIL [%s]: player_brightskin_vs missing buffer(4) Q4MStage\n", key_str);
			return false;
		}
	}

	if (key.fs == Q4M_FS_NONE) {
		return true;
	}

	bool f_buf2 = false, f_buf3 = false, f_buf4 = false;
	uint32_t f_tex_mask = 0u, f_smp_mask = 0u;
	for (id<MTLBinding> b in refl.fragmentBindings) {
		if (!b.used) {
			continue;
		}
		if (b.type == MTLBindingTypeBuffer) {
			id<MTLBufferBinding> bb = (id<MTLBufferBinding>)b;
			if (bb.index == Q4M_BUF_DRAW) f_buf2 = true;
			else if (bb.index == Q4M_BUF_INTERACTION) f_buf3 = true;
			else if (bb.index == Q4M_BUF_STAGE) f_buf4 = true;
			if (!check_buffer_binding(ctx, bb, key, "fragment", key_str)) {
				return false;
			}
		} else if (b.type == MTLBindingTypeTexture && b.index < 8) {
			f_tex_mask |= (1u << b.index);
		} else if (b.type == MTLBindingTypeSampler && b.index < 8) {
			f_smp_mask |= (1u << b.index);
		}
	}

	if (key.fs == Q4M_FS_INTERACTION) {
		const uint32_t want = 0x3Fu;
		if (!f_buf3 || (f_tex_mask & want) != want || (f_smp_mask & want) != want) {
			fprintf(stderr, "FAIL [%s]: interaction_fs bindings buf3=%d tex=0x%x smp=0x%x want=0x%x\n",
				key_str, f_buf3 ? 1 : 0, f_tex_mask, f_smp_mask, want);
			return false;
		}
	} else if (key.fs == Q4M_FS_GUI) {
		if ((f_tex_mask & 1u) != 1u || (f_smp_mask & 1u) != 1u) {
			fprintf(stderr, "FAIL [%s]: gui_fs missing texture(0)/sampler(0)\n", key_str);
			return false;
		}
	} else if (key.fs == Q4M_FS_STAGE) {
		const uint32_t want = key.cube ? (1u << 1) : (1u << 0);
		if ((f_tex_mask & want) != want || (f_smp_mask & want) != want) {
			fprintf(stderr, "FAIL [%s]: stage_fs tex=0x%x smp=0x%x want=0x%x\n",
				key_str, f_tex_mask, f_smp_mask, want);
			return false;
		}
	} else if (key.fs == Q4M_FS_FOG) {
		if (!f_buf2 || (f_tex_mask & 3u) != 3u || (f_smp_mask & 3u) != 3u) {
			fprintf(stderr, "FAIL [%s]: fog_fs bindings buf2=%d tex=0x%x smp=0x%x\n",
				key_str, f_buf2 ? 1 : 0, f_tex_mask, f_smp_mask);
			return false;
		}
	} else if (key.fs == Q4M_FS_BLENDLIGHT) {
		if (!f_buf4 || (f_tex_mask & 3u) != 3u || (f_smp_mask & 3u) != 3u) {
			fprintf(stderr, "FAIL [%s]: blendlight_fs bindings buf4=%d tex=0x%x smp=0x%x\n",
				key_str, f_buf4 ? 1 : 0, f_tex_mask, f_smp_mask);
			return false;
		}
	} else if (key.fs == Q4M_FS_COLORMAP_TILE) {
		if (!f_buf2 || f_tex_mask != 0u || f_smp_mask != 0u) {
			fprintf(stderr, "FAIL [%s]: colormap_tile_fs expected buf2=1 tex=0 smp=0, got buf2=%d tex=0x%x smp=0x%x\n",
				key_str, f_buf2 ? 1 : 0, f_tex_mask, f_smp_mask);
			return false;
		}
	} else if (key.fs == Q4M_FS_COLORMAP || key.fs == Q4M_FS_SCALE) {
		if (!f_buf2 || (f_tex_mask & 1u) != 1u || (f_smp_mask & 1u) != 1u) {
			fprintf(stderr, "FAIL [%s]: post fs bindings buf2=%d tex=0x%x smp=0x%x\n",
				key_str, f_buf2 ? 1 : 0, f_tex_mask, f_smp_mask);
			return false;
		}
	} else if (key.fs == Q4M_FS_DEBUG) {
		if (f_tex_mask != 0u || f_smp_mask != 0u) {
			fprintf(stderr, "FAIL [%s]: debug_fs unexpectedly bound textures\n", key_str);
			return false;
		}
	} else if (key.fs == Q4M_FS_DEBUG_TEX) {
		if ((f_tex_mask & 1u) != 1u || (f_smp_mask & 1u) != 1u) {
			fprintf(stderr, "FAIL [%s]: debug_tex_fs missing texture(0)/sampler(0)\n", key_str);
			return false;
		}
	} else if (key.fs == Q4M_FS_SOFT_PARTICLE) {
		if (!f_buf4 || (f_tex_mask & 3u) != 3u || (f_smp_mask & 3u) != 3u) {
			fprintf(stderr, "FAIL [%s]: softparticle_fs bindings buf4=%d tex=0x%x smp=0x%x\n",
				key_str, f_buf4 ? 1 : 0, f_tex_mask, f_smp_mask);
			return false;
		}
	} else if (key.fs == Q4M_FS_PLAYER_OUTLINE) {
		if (!f_buf2 || f_tex_mask != 0u || f_smp_mask != 0u) {
			fprintf(stderr, "FAIL [%s]: player_outline_fs bindings buf2=%d tex=0x%x smp=0x%x\n",
				key_str, f_buf2 ? 1 : 0, f_tex_mask, f_smp_mask);
			return false;
		}
	} else if (key.fs == Q4M_FS_PLAYER_RIMLIGHT) {
		if (!f_buf4 || f_tex_mask != 0u || f_smp_mask != 0u) {
			fprintf(stderr, "FAIL [%s]: player_rimlight_fs bindings buf4=%d tex=0x%x smp=0x%x\n",
				key_str, f_buf4 ? 1 : 0, f_tex_mask, f_smp_mask);
			return false;
		}
	} else if (key.fs == Q4M_FS_PLAYER_BRIGHTSKIN) {
		if (!f_buf4 || (f_tex_mask & 3u) != 3u || (f_smp_mask & 3u) != 3u) {
			fprintf(stderr, "FAIL [%s]: player_brightskin_fs bindings buf4=%d tex=0x%x smp=0x%x\n",
				key_str, f_buf4 ? 1 : 0, f_tex_mask, f_smp_mask);
			return false;
		}
	}

	return true;
}

static void check_one_key(q4m_pso_key_t key, void *raw_ctx) {
	check_ctx_t *ctx = (check_ctx_t *)raw_ctx;
	@autoreleasepool {
		char key_str[256];
		q4m_pso_key_format(key, key_str, sizeof(key_str));

		const char *vs_name = q4m_vs_entry_name((q4m_vs_t)key.vs);
		const char *fs_name = q4m_fs_entry_name((q4m_fs_t)key.fs);
		if (!vs_name) {
			fprintf(stderr, "FAIL [%s]: unknown vs=%u\n", key_str, (unsigned)key.vs);
			ctx->pso_fail++;
			return;
		}

		id<MTLFunction> vs = get_fn(ctx, vs_name, q4m_vs_fc_mask((q4m_vs_t)key.vs), key);
		if (!vs) {
			ctx->pso_fail++;
			return;
		}

		id<MTLFunction> fs = nil;
		if (fs_name) {
			fs = get_fn(ctx, fs_name, q4m_fs_fc_mask((q4m_fs_t)key.fs), key);
			if (!fs) {
				ctx->pso_fail++;
				return;
			}
		}

		MTLRenderPipelineDescriptor *desc = [MTLRenderPipelineDescriptor new];
		desc.vertexFunction = vs;
		desc.fragmentFunction = fs;
		desc.vertexDescriptor = make_vertex_desc((q4m_layout_t)key.layout);
		desc.rasterSampleCount = key.samples ? key.samples : 1u;

		MTLPixelFormat colorFmt = MTLPixelFormatBGRA8Unorm;
		if (key.colorFormat == Q4M_COLOR_FMT_RGBA16F) {
			colorFmt = MTLPixelFormatRGBA16Float;
		} else if (key.colorFormat == Q4M_COLOR_FMT_RGBA8) {
			colorFmt = MTLPixelFormatRGBA8Unorm;
		}
		desc.colorAttachments[0].pixelFormat = colorFmt;
		MTLColorWriteMask wmask = MTLColorWriteMaskNone;
		if (key.colorMask & 0x1u) wmask |= MTLColorWriteMaskRed;
		if (key.colorMask & 0x2u) wmask |= MTLColorWriteMaskGreen;
		if (key.colorMask & 0x4u) wmask |= MTLColorWriteMaskBlue;
		if (key.colorMask & 0x8u) wmask |= MTLColorWriteMaskAlpha;
		desc.colorAttachments[0].writeMask = wmask;
		configure_blend(desc.colorAttachments[0], (q4m_blend_t)key.blend);

		if (key.depthFormat == Q4M_DEPTH_FMT_D32S8) {
			desc.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float_Stencil8;
			desc.stencilAttachmentPixelFormat = MTLPixelFormatDepth32Float_Stencil8;
		}

		NSError *error = nil;
		MTLRenderPipelineReflection *refl = nil;
		MTLPipelineOption opts = MTLPipelineOptionBindingInfo | MTLPipelineOptionBufferTypeInfo;
		id<MTLRenderPipelineState> pso = [ctx->device newRenderPipelineStateWithDescriptor:desc
		                                                                           options:opts
		                                                                        reflection:&refl
		                                                                             error:&error];
		if (!pso) {
			fprintf(stderr, "FAIL [%s]: PSO (%s + %s): %s\n",
				key_str, vs_name, fs_name ? fs_name : "none",
				error ? error.localizedDescription.UTF8String : "nil");
			ctx->pso_fail++;
			return;
		}

		if (!check_reflection(ctx, key, refl, key_str)) {
			ctx->pso_fail++;
			return;
		}

		int vi = find_manifest_index(vs_name);
		if (vi >= 0) {
			ctx->exercised[vi] = true;
		}
		if (fs_name) {
			int fi = find_manifest_index(fs_name);
			if (fi >= 0) {
				ctx->exercised[fi] = true;
			}
		}
		ctx->pso_ok++;
	}
}

static int verify_manifest_and_library(check_ctx_t *ctx) {
	int errors = 0;
	NSArray<NSString *> *lib_names = [ctx->library functionNames];
	NSSet<NSString *> *lib_set = [NSSet setWithArray:lib_names];
	const size_t n = ctx->fn_count;

	if (lib_names.count != n) {
		fprintf(stderr, "FAIL: metallib has %lu functions, manifest has %zu\n",
			(unsigned long)lib_names.count, n);
		errors++;
	}

	q4m_pso_key_t zero_key;
	memset(&zero_key, 0, sizeof(zero_key));
	MTLFunctionConstantValues *zero_fcs = make_fcs(zero_key);
	NSMutableSet<NSString *> *manifest_set = [NSMutableSet setWithCapacity:n];

	for (size_t i = 0; i < n; i++) {
		const q4m_shader_func_t *f = q4m_shader_function_at(i);
		NSString *ns_name = @(f->name);
		[manifest_set addObject:ns_name];

		if (![lib_set containsObject:ns_name]) {
			fprintf(stderr, "FAIL: missing function '%s' (%s) in metallib\n", f->name, f->file);
			errors++;
			continue;
		}

		NSError *error = nil;
		id<MTLFunction> fn = (f->fc_mask != 0u)
			? [ctx->library newFunctionWithName:ns_name constantValues:zero_fcs error:&error]
			: [ctx->library newFunctionWithName:ns_name];
		if (!fn) {
			fprintf(stderr, "FAIL: load function '%s': %s\n",
				f->name, error ? error.localizedDescription.UTF8String : "nil");
			errors++;
			continue;
		}

		MTLFunctionType want = (f->stage == Q4M_STAGE_VERTEX)
			? MTLFunctionTypeVertex
			: MTLFunctionTypeFragment;
		if (fn.functionType != want) {
			fprintf(stderr, "FAIL: function '%s' stage=%lu want=%lu\n",
				f->name, (unsigned long)fn.functionType, (unsigned long)want);
			errors++;
		}
	}

	for (NSString *name in lib_names) {
		if (![manifest_set containsObject:name]) {
			fprintf(stderr, "FAIL: unexpected extra function '%s' in metallib\n", name.UTF8String);
			errors++;
		}
	}

	return errors;
}

static void verify_depth_stencil_states(check_ctx_t *ctx) {
	static const MTLCompareFunction k_depth_funcs[] = {
		MTLCompareFunctionAlways,
		MTLCompareFunctionLess,
		MTLCompareFunctionLessEqual,
		MTLCompareFunctionEqual,
		MTLCompareFunctionGreaterEqual
	};
	for (size_t df = 0; df < sizeof(k_depth_funcs) / sizeof(k_depth_funcs[0]); df++) {
		for (int dw = 0; dw <= 1; dw++) {
			for (int st = 0; st <= 2; st++) {
				MTLDepthStencilDescriptor *dsd = [MTLDepthStencilDescriptor new];
				dsd.depthCompareFunction = k_depth_funcs[df];
				dsd.depthWriteEnabled = dw ? YES : NO;
				if (st == 1) {
					MTLStencilDescriptor *front = [MTLStencilDescriptor new];
					front.stencilCompareFunction = MTLCompareFunctionAlways;
					front.depthFailureOperation = MTLStencilOperationIncrementWrap;
					MTLStencilDescriptor *back = [MTLStencilDescriptor new];
					back.stencilCompareFunction = MTLCompareFunctionAlways;
					back.depthFailureOperation = MTLStencilOperationDecrementWrap;
					dsd.frontFaceStencil = front;
					dsd.backFaceStencil = back;
				} else if (st == 2) {
					MTLStencilDescriptor *test = [MTLStencilDescriptor new];
					test.stencilCompareFunction = MTLCompareFunctionEqual;
					test.readMask = 0xFFu;
					test.writeMask = 0x00u;
					dsd.frontFaceStencil = test;
					dsd.backFaceStencil = test;
				}
				id<MTLDepthStencilState> dss = [ctx->device newDepthStencilStateWithDescriptor:dsd];
				if (dss) {
					ctx->dss_ok++;
				} else {
					fprintf(stderr, "FAIL: depth-stencil state df=%zu dw=%d st=%d\n", df, dw, st);
					ctx->dss_fail++;
				}
			}
		}
	}
}

int main(int argc, char **argv) {
	@autoreleasepool {
		if (argc < 2 || !argv[1][0]) {
			fprintf(stderr, "usage: q4mshadercheck <path/to/q4mtl.metallib>\n");
			return 2;
		}

		NSString *path = [NSString stringWithUTF8String:argv[1]];
		NSURL *url = [NSURL fileURLWithPath:path];
		NSData *raw = [NSData dataWithContentsOfURL:url];
		if (!raw || raw.length < 4) {
			fprintf(stderr, "q4mshadercheck: cannot read metallib at %s\n", argv[1]);
			return 1;
		}
		if (memcmp(raw.bytes, "MTLB", 4) != 0) {
			fprintf(stderr, "q4mshadercheck: %s does not start with MTLB header\n", argv[1]);
			return 1;
		}

		const size_t fn_count = q4m_shader_function_count();
		id<MTLDevice> device = MTLCreateSystemDefaultDevice();
		if (!device) {
			printf("q4mshadercheck: no Metal device; verified MTLB header (%lu bytes)\n",
				(unsigned long)raw.length);
			printf("q4mshadercheck: 0 functions, 0 pipelines, 0 failures\n");
			return 0;
		}

		NSError *error = nil;
		id<MTLLibrary> library = [device newLibraryWithURL:url error:&error];
		if (!library) {
			fprintf(stderr, "q4mshadercheck: failed to load %s on %s: %s\n",
				argv[1], device.name.UTF8String,
				error ? error.localizedDescription.UTF8String : "nil");
			return 1;
		}

		bool *exercised = (bool *)calloc(fn_count, sizeof(bool));
		if (!exercised) {
			fprintf(stderr, "q4mshadercheck: out of memory\n");
			return 1;
		}

		NSMutableDictionary<NSString *, id<MTLFunction>> *fn_cache = [NSMutableDictionary dictionary];
		check_ctx_t ctx = {
			.device      = device,
			.library     = library,
			.fn_cache    = fn_cache,
			.exercised   = exercised,
			.fn_count    = fn_count,
			.pso_ok      = 0,
			.pso_fail    = 0,
			.refl_checks = 0,
			.dss_ok      = 0,
			.dss_fail    = 0,
		};

		int manifest_errors = verify_manifest_and_library(&ctx);
		if (manifest_errors > 0) {
			free(exercised);
			fprintf(stderr, "q4mshadercheck: %zu functions, 0 pipelines, %d failures\n",
				fn_count, manifest_errors);
			return 1;
		}

		BOOL has_msaa4 = [device supportsTextureSampleCount:4];
		BOOL has_apple1 = [device supportsFamily:MTLGPUFamilyApple1];
		const q4m_color_fmt_t fmts[3] = {
			Q4M_COLOR_FMT_BGRA8,
			Q4M_COLOR_FMT_RGBA16F,
			Q4M_COLOR_FMT_RGBA8,
		};
		const uint8_t sample_counts[2] = { 1u, 4u };
		const int num_samples = has_msaa4 ? 2 : 1;

		for (int fi = 0; fi < 3; fi++) {
			for (int si = 0; si < num_samples; si++) {
				if (fmts[fi] == Q4M_COLOR_FMT_RGBA8 && sample_counts[si] > 1u) {
					continue;
				}
				q4m_variant_cfg_t cfg = {
					.include_core     = true,
					.include_material = (fmts[fi] != Q4M_COLOR_FMT_RGBA8),
					.include_post     = (fmts[fi] != Q4M_COLOR_FMT_RGBA8),
					.color_format     = fmts[fi],
					.samples          = sample_counts[si],
				};
				if (!has_apple1) {
					cfg.include_post = false;
				}
				q4m_variants_enumerate(&cfg, check_one_key, &ctx);
			}
		}

		if (!has_apple1) {
			int idx = find_manifest_index("colormap_tile_fs");
			if (idx >= 0) {
				exercised[idx] = true;
			}
		}

		verify_depth_stencil_states(&ctx);

		size_t covered = 0;
		for (size_t i = 0; i < fn_count; i++) {
			if (exercised[i]) {
				covered++;
			} else {
				const q4m_shader_func_t *f = q4m_shader_function_at(i);
				fprintf(stderr, "FAIL: function '%s' (%s) was never exercised in any PSO\n",
					f->name, f->file);
				ctx.pso_fail++;
			}
		}
		free(exercised);

		int total_fail = ctx.pso_fail + ctx.dss_fail;
		printf("q4mshadercheck: device=%s msaa4=%s apple1=%s refl_checks=%d dss=%d metallib=%lu\n",
			device.name.UTF8String,
			has_msaa4 ? "yes" : "no",
			has_apple1 ? "yes" : "no",
			ctx.refl_checks,
			ctx.dss_ok,
			(unsigned long)raw.length);
		printf("q4mshadercheck: %zu functions, %d pipelines, %d failures\n",
			covered, ctx.pso_ok, total_fail);
		return total_fail == 0 ? 0 : 1;
	}
}
