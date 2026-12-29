/*
 * q1mtlshadercheck.m - Standalone macOS verification tool for prebuilt q1mtl.metallib.
 * License: GPL-2.0-or-later
 */

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include "mtl_shaders.h"
#include "mtl_vertex.h"
#include "q1mtl_shared.h"

typedef struct {
	MTLPixelFormat color_format;
	MTLPixelFormat color1_format;
	MTLPixelFormat depth_format;
	NSUInteger     samples;
	const char    *label;
} pass_format_t;

typedef struct {
	const char *field;
	size_t      offset;
} field_expect_t;

typedef struct {
	const char           *name;
	size_t                size;
	const field_expect_t *fields;
	size_t                field_count;
	bool                  checked;
} struct_expect_t;

typedef struct {
	id<MTLDevice>  device;
	id<MTLLibrary> library;
	bool           exercised[Q1M_SHADER_ENTRY_COUNT];
	bool           skipped[Q1M_SHADER_ENTRY_COUNT];
	int            pso_ok;
	int            pso_fail;
	int            refl_ok;
	int            refl_fail;
} check_ctx_t;

#define FIELD(type, field)    { #field, offsetof(type, field) }
#define STRUCT(type, fields)  { #type, sizeof(type), fields, sizeof(fields) / sizeof(fields[0]), false }

static const field_expect_t kFrameConstantsFields[] = {
	FIELD(Q1M_FrameConstants, modelViewMatrix),
	FIELD(Q1M_FrameConstants, projectionMatrix),
	FIELD(Q1M_FrameConstants, lightPositions),
	FIELD(Q1M_FrameConstants, lightColors),
	FIELD(Q1M_FrameConstants, cameraPosition),
	FIELD(Q1M_FrameConstants, lightsActive),
	FIELD(Q1M_FrameConstants, r_wallcolor),
	FIELD(Q1M_FrameConstants, r_floorcolor),
	FIELD(Q1M_FrameConstants, r_telecolor),
	FIELD(Q1M_FrameConstants, r_lavacolor),
	FIELD(Q1M_FrameConstants, r_slimecolor),
	FIELD(Q1M_FrameConstants, r_watercolor),
	FIELD(Q1M_FrameConstants, r_skycolor),
	FIELD(Q1M_FrameConstants, v_blend),
	FIELD(Q1M_FrameConstants, time),
	FIELD(Q1M_FrameConstants, gamma),
	FIELD(Q1M_FrameConstants, contrast),
	FIELD(Q1M_FrameConstants, r_alphatestfont),
	FIELD(Q1M_FrameConstants, skySpeedscale),
	FIELD(Q1M_FrameConstants, skySpeedscale2),
	FIELD(Q1M_FrameConstants, skyWind),
	FIELD(Q1M_FrameConstants, r_drawflat),
	FIELD(Q1M_FrameConstants, r_fastturb),
	FIELD(Q1M_FrameConstants, r_fastsky),
	FIELD(Q1M_FrameConstants, r_textureless),
	FIELD(Q1M_FrameConstants, r_lerpmodels),
	FIELD(Q1M_FrameConstants, shell_base_level1),
	FIELD(Q1M_FrameConstants, shell_base_level2),
	FIELD(Q1M_FrameConstants, shell_effect_level1),
	FIELD(Q1M_FrameConstants, shell_effect_level2),
	FIELD(Q1M_FrameConstants, shell_alpha),
	FIELD(Q1M_FrameConstants, lightScale),
	FIELD(Q1M_FrameConstants, r_width),
	FIELD(Q1M_FrameConstants, r_height),
	FIELD(Q1M_FrameConstants, r_zFar),
	FIELD(Q1M_FrameConstants, r_zNear),
	FIELD(Q1M_FrameConstants, fogColor),
	FIELD(Q1M_FrameConstants, fogDensity),
	FIELD(Q1M_FrameConstants, skyFogMix),
	FIELD(Q1M_FrameConstants, fogMinZ),
	FIELD(Q1M_FrameConstants, fogMaxZ),
	FIELD(Q1M_FrameConstants, camAngles),
	FIELD(Q1M_FrameConstants, r_inv_width),
	FIELD(Q1M_FrameConstants, r_inv_height)
};

static const field_expect_t kWorldDrawInfoFields[] = {
	FIELD(Q1M_WorldDrawInfo, mvMatrix),
	FIELD(Q1M_WorldDrawInfo, alpha),
	FIELD(Q1M_WorldDrawInfo, samplerBase),
	FIELD(Q1M_WorldDrawInfo, drawFlags),
	FIELD(Q1M_WorldDrawInfo, sampler)
};

static const field_expect_t kSamplerMappingFields[] = {
	FIELD(Q1M_SamplerMapping, sampler),
	FIELD(Q1M_SamplerMapping, layer),
	FIELD(Q1M_SamplerMapping, flags)
};

static const field_expect_t kAliasModelFields[] = {
	FIELD(Q1M_AliasModel, modelView),
	FIELD(Q1M_AliasModel, color),
	FIELD(Q1M_AliasModel, topcolor),
	FIELD(Q1M_AliasModel, bottomcolor),
	FIELD(Q1M_AliasModel, flags),
	FIELD(Q1M_AliasModel, yaw_angle_rad),
	FIELD(Q1M_AliasModel, shadelight),
	FIELD(Q1M_AliasModel, ambientlight),
	FIELD(Q1M_AliasModel, materialTextureMapping),
	FIELD(Q1M_AliasModel, lerpFraction),
	FIELD(Q1M_AliasModel, minLumaMix),
	FIELD(Q1M_AliasModel, outlineNormalScale)
};

static const field_expect_t kModelSurfaceFields[] = {
	FIELD(Q1M_ModelSurface, normal),
	FIELD(Q1M_ModelSurface, vecs0),
	FIELD(Q1M_ModelSurface, vecs1)
};

static const field_expect_t kWorldDrawUniformsFields[] = {
	FIELD(Q1M_WorldDrawUniforms, draw_outlines),
	FIELD(Q1M_WorldDrawUniforms, lightmap_only)
};

static const field_expect_t kAliasUniformsFields[] = {
	FIELD(Q1M_AliasUniforms, outline_color),
	FIELD(Q1M_AliasUniforms, outline_scale),
	FIELD(Q1M_AliasUniforms, outline_color_team),
	FIELD(Q1M_AliasUniforms, outline_use_player_color),
	FIELD(Q1M_AliasUniforms, outline_color_enemy)
};

static const field_expect_t kHudCircleUniformsFields[] = {
	FIELD(Q1M_HudCircleUniforms, matrix),
	FIELD(Q1M_HudCircleUniforms, color)
};

static const field_expect_t kOutlineUniformsFields[] = {
	FIELD(Q1M_OutlineUniforms, outline_color),
	FIELD(Q1M_OutlineUniforms, outline_scale),
	FIELD(Q1M_OutlineUniforms, outline_depth_threshold),
	FIELD(Q1M_OutlineUniforms, outline_normal_threshold)
};

static const field_expect_t kLightingUniformsFields[] = {
	FIELD(Q1M_LightingUniforms, firstLightmap)
};

static struct_expect_t g_struct_checks[] = {
	STRUCT(Q1M_FrameConstants, kFrameConstantsFields),
	STRUCT(Q1M_WorldDrawInfo, kWorldDrawInfoFields),
	STRUCT(Q1M_SamplerMapping, kSamplerMappingFields),
	STRUCT(Q1M_AliasModel, kAliasModelFields),
	STRUCT(Q1M_ModelSurface, kModelSurfaceFields),
	STRUCT(Q1M_WorldDrawUniforms, kWorldDrawUniformsFields),
	STRUCT(Q1M_AliasUniforms, kAliasUniformsFields),
	STRUCT(Q1M_HudCircleUniforms, kHudCircleUniformsFields),
	STRUCT(Q1M_OutlineUniforms, kOutlineUniformsFields),
	STRUCT(Q1M_LightingUniforms, kLightingUniformsFields)
};

enum {
	STRUCT_FRAME_CONSTANTS = 0,
	STRUCT_WORLD_DRAW_INFO = 1,
	STRUCT_SAMPLER_MAPPING = 2,
	STRUCT_ALIAS_MODEL     = 3,
	STRUCT_MODEL_SURFACE   = 4,
	STRUCT_WORLD_UNIFORMS  = 5,
	STRUCT_ALIAS_UNIFORMS  = 6,
	STRUCT_HUD_CIRCLE_UNI  = 7,
	STRUCT_OUTLINE_UNI     = 8,
	STRUCT_LIGHTING_UNI    = 9,
	STRUCT_CHECK_COUNT     = 10
};

static int entry_index(const char *name)
{
	for (int i = 0; i < Q1M_SHADER_ENTRY_COUNT; i++) {
		if (strcmp(q1m_shader_entries[i].name, name) == 0) {
			return i;
		}
	}
	return -1;
}

static API_AVAILABLE(macos(13.0)) void check_struct_reflection(
	check_ctx_t *ctx,
	NSArray<id<MTLBinding>> *bindings,
	NSUInteger buffer_index,
	int struct_id,
	const char *tag)
{
	struct_expect_t *spec = &g_struct_checks[struct_id];
	id<MTLBufferBinding> found = nil;
	for (id<MTLBinding> b in bindings) {
		if (b.type == MTLBindingTypeBuffer && b.index == buffer_index) {
			found = (id<MTLBufferBinding>)b;
			break;
		}
	}
	if (!found) {
		fprintf(stderr, "FAIL [%s]: buffer(%lu) for %s not found in reflection\n",
			tag, (unsigned long)buffer_index, spec->name);
		ctx->refl_fail++;
		return;
	}
	MTLStructType *st = found.bufferStructType;
	if (!st && found.bufferPointerType) {
		st = found.bufferPointerType.elementStructType;
	}
	if (!st) {
		fprintf(stderr, "FAIL [%s]: buffer(%lu) for %s has no MTLStructType\n",
			tag, (unsigned long)buffer_index, spec->name);
		ctx->refl_fail++;
		return;
	}
	if (found.bufferDataSize != spec->size) {
		fprintf(stderr, "FAIL [%s]: %s bufferDataSize=%lu != sizeof=%zu\n",
			tag, spec->name, (unsigned long)found.bufferDataSize, spec->size);
		ctx->refl_fail++;
	}
	for (size_t i = 0; i < spec->field_count; i++) {
		const field_expect_t *fe = &spec->fields[i];
		MTLStructMember *member = [st memberByName:@(fe->field)];
		if (!member) {
			fprintf(stderr, "FAIL [%s]: %s missing reflected member '%s'\n",
				tag, spec->name, fe->field);
			ctx->refl_fail++;
			continue;
		}
		if (member.offset != fe->offset) {
			fprintf(stderr, "FAIL [%s]: %s.%s reflected offset=%lu != C offsetof=%zu\n",
				tag, spec->name, fe->field, (unsigned long)member.offset, fe->offset);
			ctx->refl_fail++;
		} else {
			ctx->refl_ok++;
		}
	}
	spec->checked = true;
}

static MTLRenderPipelineReflection *build_pso(
	check_ctx_t *ctx,
	const char *vs_name,
	const char *fs_name,
	MTLVertexDescriptor *vd,
	MTLFunctionConstantValues *fcs,
	const pass_format_t *fmt,
	bool want_reflection,
	const char *tag)
{
	NSError *error = nil;
	MTLFunctionConstantValues *use_fcs = fcs ? fcs : [MTLFunctionConstantValues new];

	id<MTLFunction> vs = [ctx->library newFunctionWithName:@(vs_name) constantValues:use_fcs error:&error];
	if (!vs) {
		fprintf(stderr, "FAIL [%s]: specialize vertex '%s': %s\n",
			tag, vs_name, error ? error.localizedDescription.UTF8String : "nil");
		ctx->pso_fail++;
		return nil;
	}

	error = nil;
	id<MTLFunction> fs = [ctx->library newFunctionWithName:@(fs_name) constantValues:use_fcs error:&error];
	if (!fs) {
		fprintf(stderr, "FAIL [%s]: specialize fragment '%s': %s\n",
			tag, fs_name, error ? error.localizedDescription.UTF8String : "nil");
		ctx->pso_fail++;
		return nil;
	}

	MTLRenderPipelineDescriptor *desc = [MTLRenderPipelineDescriptor new];
	desc.vertexFunction = vs;
	desc.fragmentFunction = fs;
	desc.vertexDescriptor = vd;
	desc.rasterSampleCount = fmt->samples;
	desc.colorAttachments[0].pixelFormat = fmt->color_format;
	if (fmt->color1_format != MTLPixelFormatInvalid) {
		desc.colorAttachments[1].pixelFormat = fmt->color1_format;
	}
	if (fmt->depth_format != MTLPixelFormatInvalid) {
		desc.depthAttachmentPixelFormat = fmt->depth_format;
		if (fmt->depth_format == MTLPixelFormatDepth32Float_Stencil8) {
			desc.stencilAttachmentPixelFormat = MTLPixelFormatDepth32Float_Stencil8;
		}
	}

	error = nil;
	MTLRenderPipelineReflection *refl = nil;
	id<MTLRenderPipelineState> pso = nil;
	if (want_reflection) {
		MTLPipelineOption opts = MTLPipelineOptionArgumentInfo | MTLPipelineOptionBufferTypeInfo;
		pso = [ctx->device newRenderPipelineStateWithDescriptor:desc options:opts reflection:&refl error:&error];
	} else {
		pso = [ctx->device newRenderPipelineStateWithDescriptor:desc error:&error];
	}

	if (!pso) {
		fprintf(stderr, "FAIL [%s]: PSO (%s + %s, %s): %s\n",
			tag, vs_name, fs_name, fmt->label,
			error ? error.localizedDescription.UTF8String : "nil");
		ctx->pso_fail++;
		return nil;
	}

	int vi = entry_index(vs_name);
	int fi = entry_index(fs_name);
	if (vi >= 0) ctx->exercised[vi] = true;
	if (fi >= 0) ctx->exercised[fi] = true;
	ctx->pso_ok++;
	return refl;
}

static int verify_manifest_and_library(check_ctx_t *ctx)
{
	int errors = 0;
	NSArray<NSString *> *lib_names = [ctx->library functionNames];
	NSSet<NSString *> *lib_set = [NSSet setWithArray:lib_names];

	if ((int)lib_names.count != Q1M_SHADER_ENTRY_COUNT) {
		fprintf(stderr, "FAIL: metallib has %lu functions, expected %d\n",
			(unsigned long)lib_names.count, Q1M_SHADER_ENTRY_COUNT);
		errors++;
	}

	MTLFunctionConstantValues *empty_fcs = [MTLFunctionConstantValues new];
	NSMutableSet<NSString *> *manifest_set = [NSMutableSet setWithCapacity:Q1M_SHADER_ENTRY_COUNT];

	for (int i = 0; i < Q1M_SHADER_ENTRY_COUNT; i++) {
		const q1m_shader_entry_t *e = &q1m_shader_entries[i];
		NSString *ns_name = @(e->name);
		[manifest_set addObject:ns_name];

		if (![lib_set containsObject:ns_name]) {
			fprintf(stderr, "FAIL: missing function '%s' (%s) in metallib\n", e->name, e->file);
			errors++;
			continue;
		}

		NSError *fn_err = nil;
		id<MTLFunction> fn = [ctx->library newFunctionWithName:ns_name constantValues:empty_fcs error:&fn_err];
		if (!fn) {
			fprintf(stderr, "FAIL: newFunctionWithName:'%s' failed: %s\n",
				e->name, fn_err ? fn_err.localizedDescription.UTF8String : "nil");
			errors++;
			continue;
		}

		MTLFunctionType want = MTLFunctionTypeVertex;
		if (e->stage == Q1M_SHADER_STAGE_FRAGMENT) {
			want = MTLFunctionTypeFragment;
		} else if (e->stage == Q1M_SHADER_STAGE_KERNEL) {
			want = MTLFunctionTypeKernel;
		}
		if (fn.functionType != want) {
			fprintf(stderr, "FAIL: function '%s' has type %lu, expected %lu\n",
				e->name, (unsigned long)fn.functionType, (unsigned long)want);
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

static MTLFunctionConstantValues *make_world_fcs(
	bool detail, bool caustics, bool luma, bool luma_fb,
	int drawflat, bool flatfloors, bool flatwalls, bool textureless,
	bool alphatest, int sky, int fog, bool geom)
{
	MTLFunctionConstantValues *fc = [MTLFunctionConstantValues new];
	[fc setConstantValue:&detail      type:MTLDataTypeBool atIndex:Q1M_FC_DETAIL_TEXTURES];
	[fc setConstantValue:&caustics    type:MTLDataTypeBool atIndex:Q1M_FC_CAUSTIC_TEXTURES];
	[fc setConstantValue:&luma        type:MTLDataTypeBool atIndex:Q1M_FC_LUMA_TEXTURES];
	[fc setConstantValue:&luma_fb     type:MTLDataTypeBool atIndex:Q1M_FC_LUMA_FB];
	[fc setConstantValue:&drawflat    type:MTLDataTypeInt  atIndex:Q1M_FC_DRAWFLAT_MODE];
	[fc setConstantValue:&alphatest   type:MTLDataTypeBool atIndex:Q1M_FC_ALPHATEST];
	[fc setConstantValue:&sky         type:MTLDataTypeInt  atIndex:Q1M_FC_SKY_MODE];
	[fc setConstantValue:&fog         type:MTLDataTypeInt  atIndex:Q1M_FC_FOG_MODE];
	[fc setConstantValue:&flatfloors  type:MTLDataTypeBool atIndex:Q1M_FC_FLATFLOORS];
	[fc setConstantValue:&flatwalls   type:MTLDataTypeBool atIndex:Q1M_FC_FLATWALLS];
	[fc setConstantValue:&textureless type:MTLDataTypeBool atIndex:Q1M_FC_TEXTURELESS];
	[fc setConstantValue:&geom        type:MTLDataTypeBool atIndex:Q1M_FC_WORLD_GEOMETRY];
	return fc;
}

static MTLFunctionConstantValues *make_alias_fcs(
	int mode, bool flat, bool muzzle, bool caustics, int fog, bool rev_depth)
{
	MTLFunctionConstantValues *fc = [MTLFunctionConstantValues new];
	[fc setConstantValue:&mode      type:MTLDataTypeInt  atIndex:Q1M_FC_ALIAS_MODE];
	[fc setConstantValue:&flat      type:MTLDataTypeBool atIndex:Q1M_FC_ALIAS_FLATSHADING];
	[fc setConstantValue:&muzzle    type:MTLDataTypeBool atIndex:Q1M_FC_ALIAS_MUZZLEHACK];
	[fc setConstantValue:&caustics  type:MTLDataTypeBool atIndex:Q1M_FC_CAUSTIC_TEXTURES];
	[fc setConstantValue:&fog       type:MTLDataTypeInt  atIndex:Q1M_FC_FOG_MODE];
	[fc setConstantValue:&rev_depth type:MTLDataTypeBool atIndex:Q1M_FC_REVERSED_DEPTH];
	return fc;
}

static MTLFunctionConstantValues *make_post_fcs(
	bool palette, bool overlay, bool tonemap, int fxaa_preset)
{
	MTLFunctionConstantValues *fc = [MTLFunctionConstantValues new];
	[fc setConstantValue:&palette     type:MTLDataTypeBool atIndex:Q1M_FC_POST_PALETTE];
	[fc setConstantValue:&overlay     type:MTLDataTypeBool atIndex:Q1M_FC_POST_OVERLAY];
	[fc setConstantValue:&tonemap     type:MTLDataTypeBool atIndex:Q1M_FC_POST_TONEMAP];
	[fc setConstantValue:&fxaa_preset type:MTLDataTypeInt  atIndex:Q1M_FC_POST_FXAA];
	return fc;
}

int main(int argc, char **argv)
{
	@autoreleasepool {
		if (argc < 2 || !argv[1][0]) {
			fprintf(stderr, "usage: q1mtlshadercheck <path/to/q1mtl.metallib>\n");
			return 2;
		}

		NSString *path = [NSString stringWithUTF8String:argv[1]];
		NSURL *url = [NSURL fileURLWithPath:path];
		NSData *raw = [NSData dataWithContentsOfURL:url];
		if (!raw || raw.length < 4) {
			fprintf(stderr, "q1mtlshadercheck: cannot read metallib at %s\n", argv[1]);
			return 1;
		}
		if (memcmp(raw.bytes, "MTLB", 4) != 0) {
			fprintf(stderr, "q1mtlshadercheck: %s does not start with MTLB header\n", argv[1]);
			return 1;
		}

		id<MTLDevice> device = MTLCreateSystemDefaultDevice();
		if (!device) {
			fprintf(stderr, "q1mtlshadercheck: FAIL: no Metal device available (MTLB header valid, %lu bytes at %s)\n",
				(unsigned long)raw.length, argv[1]);
			return 1;
		}

		NSError *error = nil;
		id<MTLLibrary> library = [device newLibraryWithURL:url error:&error];
		if (!library) {
			fprintf(stderr, "q1mtlshadercheck: failed to load %s on %s: %s\n",
				argv[1], device.name.UTF8String,
				error ? error.localizedDescription.UTF8String : "nil");
			return 1;
		}

		check_ctx_t ctx = { .device = device, .library = library };
		int manifest_errors = verify_manifest_and_library(&ctx);
		if (manifest_errors > 0) {
			fprintf(stderr, "q1mtlshadercheck: %d manifest/library error(s)\n", manifest_errors);
			return 1;
		}

		BOOL has_msaa4 = [device supportsTextureSampleCount:4];
		BOOL has_apple1 = [device supportsFamily:MTLGPUFamilyApple1];

		const pass_format_t world_fmts[] = {
			{ MTLPixelFormatBGRA8Unorm,  MTLPixelFormatInvalid,     MTLPixelFormatDepth32Float_Stencil8, 1, "BGRA8-D32S8-1x" },
			{ MTLPixelFormatRGBA16Float, MTLPixelFormatInvalid,     MTLPixelFormatDepth32Float_Stencil8, 1, "RGBA16F-D32S8-1x" },
			{ MTLPixelFormatBGRA8Unorm,  MTLPixelFormatInvalid,     MTLPixelFormatDepth32Float_Stencil8, 4, "BGRA8-D32S8-4x" },
			{ MTLPixelFormatRGBA16Float, MTLPixelFormatInvalid,     MTLPixelFormatDepth32Float_Stencil8, 4, "RGBA16F-D32S8-4x" }
		};
		const int num_world_fmts = has_msaa4 ? 4 : 2;
		const pass_format_t world_geom_fmt = {
			MTLPixelFormatBGRA8Unorm, MTLPixelFormatRGBA16Float, MTLPixelFormatDepth32Float_Stencil8, 1, "MRT-BGRA8+Normals-1x"
		};
		const pass_format_t post_fmts[] = {
			{ MTLPixelFormatBGRA8Unorm,  MTLPixelFormatInvalid, MTLPixelFormatInvalid, 1, "Post-BGRA8-1x" },
			{ MTLPixelFormatRGBA16Float, MTLPixelFormatInvalid, MTLPixelFormatInvalid, 1, "Post-RGBA16F-1x" }
		};

		MTLVertexDescriptor *vd_world = Q1M_VERTEX_DESCRIPTOR(q1m_world_attributes, Q1M_WorldVert);
		MTLVertexDescriptor *vd_alias = Q1M_VERTEX_DESCRIPTOR(q1m_alias_attributes, Q1M_AliasModelVert);
		MTLVertexDescriptor *vd_sprite = Q1M_VERTEX_DESCRIPTOR(q1m_sprite_attributes, Q1M_SpriteVert);
		MTLVertexDescriptor *vd_hud_img = Q1M_VERTEX_DESCRIPTOR(q1m_hud_image_attributes, Q1M_HudImageVert);
		MTLVertexDescriptor *vd_hud_circle = Q1M_VERTEX_DESCRIPTOR(q1m_hud_circle_attributes, Q1M_HudCircleVert);
		MTLVertexDescriptor *vd_post = Q1M_VERTEX_DESCRIPTOR(q1m_post_attributes, Q1M_PostVert);

		@autoreleasepool {
			MTLFunctionConstantValues *fc_geom = make_world_fcs(
				true, true, true, true, Q1M_DRAWFLAT_TINTED, true, true, true, true, Q1M_SKY_BOX_WIND, Q1M_FOG_EXP2, true);
			MTLRenderPipelineReflection *refl = build_pso(
				&ctx, "world_vs", "world_geom_fs", vd_world, fc_geom, &world_geom_fmt, true, "world-geom-refl");
			if (refl) {
				if (@available(macOS 13.0, *)) {
					check_struct_reflection(&ctx, refl.vertexBindings, Q1M_BUF_FRAME_CONSTANTS, STRUCT_FRAME_CONSTANTS, "world_vs");
					check_struct_reflection(&ctx, refl.vertexBindings, Q1M_BUF_WORLD_DRAW_INFO, STRUCT_WORLD_DRAW_INFO, "world_vs");
					check_struct_reflection(&ctx, refl.vertexBindings, Q1M_BUF_SAMPLER_MAP, STRUCT_SAMPLER_MAPPING, "world_vs");
					check_struct_reflection(&ctx, refl.vertexBindings, Q1M_BUF_SURFACES, STRUCT_MODEL_SURFACE, "world_vs");
					check_struct_reflection(&ctx, refl.fragmentBindings, Q1M_BUF_PUSH_CONSTANTS, STRUCT_WORLD_UNIFORMS, "world_geom_fs");
				}
			}

			for (int f = 0; f < num_world_fmts; f++) {
				MTLFunctionConstantValues *fc = make_world_fcs(
					false, false, true, false, Q1M_DRAWFLAT_NONE, false, false, false, false, Q1M_SKY_DOME, Q1M_FOG_NONE, false);
				build_pso(&ctx, "world_vs", "world_fs", vd_world, fc, &world_fmts[f], false, "world-fmt");
			}
			for (int df = 0; df <= Q1M_DRAWFLAT_BRIGHT; df++) {
				for (int sky = 0; sky <= Q1M_SKY_BOX_WIND; sky++) {
					int fog = (df + sky) % 4;
					MTLFunctionConstantValues *fc = make_world_fcs(
						(sky & 1) != 0, (df & 1) != 0, (df != 1), (sky >= 2),
						df, (df > 0), (df > 0), (df == 2), (sky == 1), sky, fog, false);
					build_pso(&ctx, "world_vs", "world_fs", vd_world, fc, &world_fmts[0], false, "world-matrix");
				}
			}
		}

		@autoreleasepool {
			const int modes[4] = {
				Q1M_ALIAS_MODE_NORMAL, Q1M_ALIAS_MODE_SHELLS, Q1M_ALIAS_MODE_OUTLINES, Q1M_ALIAS_MODE_OUTLINES_SPEC
			};
			MTLFunctionConstantValues *fc_out = make_alias_fcs(Q1M_ALIAS_MODE_OUTLINES, true, true, true, Q1M_FOG_LINEAR, true);
			MTLRenderPipelineReflection *refl = build_pso(
				&ctx, "alias_vs", "alias_fs", vd_alias, fc_out, &world_fmts[0], true, "alias-refl");
			if (refl) {
				if (@available(macOS 13.0, *)) {
					check_struct_reflection(&ctx, refl.vertexBindings, Q1M_BUF_ALIAS_MODELS, STRUCT_ALIAS_MODEL, "alias_vs");
					check_struct_reflection(&ctx, refl.fragmentBindings, Q1M_BUF_PUSH_CONSTANTS, STRUCT_ALIAS_UNIFORMS, "alias_fs");
				}
			}

			for (int mi = 0; mi < 4; mi++) {
				for (int flat = 0; flat <= 1; flat++) {
					MTLFunctionConstantValues *fc = make_alias_fcs(
						modes[mi], flat != 0, (mi & 1) != 0, mi == 0, mi % 4, flat != 0);
					build_pso(&ctx, "alias_vs", "alias_fs", vd_alias, fc, &world_fmts[mi % num_world_fmts], false, "alias-matrix");
				}
			}
		}

		@autoreleasepool {
			for (int at = 0; at <= 1; at++) {
				for (int fog = 0; fog <= Q1M_FOG_LINEAR; fog++) {
					MTLFunctionConstantValues *fc = [MTLFunctionConstantValues new];
					bool at_b = (at != 0);
					[fc setConstantValue:&at_b type:MTLDataTypeBool atIndex:Q1M_FC_ALPHATEST];
					[fc setConstantValue:&fog  type:MTLDataTypeInt  atIndex:Q1M_FC_FOG_MODE];
					build_pso(&ctx, "sprite_vs", "sprite_fs", vd_sprite, fc, &world_fmts[(at + fog) % num_world_fmts], false, "sprite-matrix");
				}
			}
		}

		@autoreleasepool {
			for (int mixed = 0; mixed <= 1; mixed++) {
				for (int premult = 0; premult <= 1; premult++) {
					MTLFunctionConstantValues *fc = [MTLFunctionConstantValues new];
					bool m_b = (mixed != 0);
					bool p_b = (premult != 0);
					[fc setConstantValue:&m_b type:MTLDataTypeBool atIndex:Q1M_FC_HUD_MIXED_SAMPLING];
					[fc setConstantValue:&p_b type:MTLDataTypeBool atIndex:Q1M_FC_HUD_PREMULT_ALPHA_HACK];
					build_pso(&ctx, "hud_image_vs", "hud_image_fs", vd_hud_img, fc, &post_fmts[mixed], false, "hud-image");
				}
			}
			MTLRenderPipelineReflection *refl = build_pso(
				&ctx, "hud_circle_vs", "hud_circle_fs", vd_hud_circle, nil, &post_fmts[0], true, "hud-circle-refl");
			if (refl) {
				if (@available(macOS 13.0, *)) {
					check_struct_reflection(&ctx, refl.vertexBindings, Q1M_BUF_PUSH_CONSTANTS, STRUCT_HUD_CIRCLE_UNI, "hud_circle_vs");
				}
			}
		}

		@autoreleasepool {
			MTLRenderPipelineReflection *refl = build_pso(
				&ctx, "outline_vs", "outline_fs", vd_post, nil, &post_fmts[0], true, "outline-refl");
			if (refl) {
				if (@available(macOS 13.0, *)) {
					check_struct_reflection(&ctx, refl.fragmentBindings, Q1M_BUF_PUSH_CONSTANTS, STRUCT_OUTLINE_UNI, "outline_fs");
				}
			}
			build_pso(&ctx, "outline_vs", "outline_fs", vd_post, nil, &post_fmts[1], false, "outline-hdr");
		}

		@autoreleasepool {
			const int fxaa_presets[] = { 0, 10, 12, 15, 20, 25, 29, 39 };
			for (size_t pi = 0; pi < sizeof(fxaa_presets) / sizeof(fxaa_presets[0]); pi++) {
				int preset = fxaa_presets[pi];
				MTLFunctionConstantValues *fc = make_post_fcs(
					(pi & 1) != 0, (pi & 2) != 0, (pi & 4) != 0, preset);
				build_pso(&ctx, "post_vs", "post_fs", vd_post, fc, &post_fmts[pi % 2], false, "post-matrix");
			}

			if (has_apple1) {
				for (int tm = 0; tm <= 1; tm++) {
					MTLFunctionConstantValues *fc = make_post_fcs(true, false, tm != 0, 0);
					build_pso(&ctx, "fullscreen_vs", "gamma_inplace_fs", nil, fc, &post_fmts[tm], false, "gamma-inplace");
				}
			} else {
				ctx.skipped[entry_index("fullscreen_vs")] = true;
				ctx.skipped[entry_index("gamma_inplace_fs")] = true;
				printf("q1mtlshadercheck: SKIP gamma_inplace_fs PSO (device '%s' lacks MTLGPUFamilyApple1)\n",
					device.name.UTF8String);
			}
		}

		@autoreleasepool {
			id<MTLFunction> cs = [library newFunctionWithName:@"lighting_cs"];
			if (!cs) {
				fprintf(stderr, "FAIL [lighting_cs]: missing kernel function\n");
				ctx.pso_fail++;
			} else {
				error = nil;
				MTLComputePipelineReflection *crefl = nil;
				MTLPipelineOption opts = MTLPipelineOptionArgumentInfo | MTLPipelineOptionBufferTypeInfo;
				id<MTLComputePipelineState> cps = [device newComputePipelineStateWithFunction:cs
					options:opts reflection:&crefl error:&error];
				if (!cps) {
					fprintf(stderr, "FAIL [lighting_cs]: compute PSO failed: %s\n",
						error ? error.localizedDescription.UTF8String : "nil");
					ctx.pso_fail++;
				} else {
					NSUInteger min_tg = Q1M_HW_LIGHTING_BLOCK_SIZE * Q1M_HW_LIGHTING_BLOCK_SIZE;
					if (cps.maxTotalThreadsPerThreadgroup < min_tg) {
						fprintf(stderr, "FAIL [lighting_cs]: maxTotalThreadsPerThreadgroup=%lu < %lu\n",
							(unsigned long)cps.maxTotalThreadsPerThreadgroup, (unsigned long)min_tg);
						ctx.pso_fail++;
					} else {
						int ci = entry_index("lighting_cs");
						if (ci >= 0) ctx.exercised[ci] = true;
						ctx.pso_ok++;
					}
					if (crefl) {
						if (@available(macOS 13.0, *)) {
							check_struct_reflection(&ctx, crefl.bindings, Q1M_BUF_PUSH_CONSTANTS, STRUCT_LIGHTING_UNI, "lighting_cs");
						}
					}
				}
			}
		}

		int covered = 0;
		int skipped_cnt = 0;
		for (int i = 0; i < Q1M_SHADER_ENTRY_COUNT; i++) {
			if (ctx.exercised[i]) {
				covered++;
			} else if (ctx.skipped[i]) {
				skipped_cnt++;
			} else {
				fprintf(stderr, "FAIL: shader '%s' was never exercised in any PSO/compute pipeline\n",
					q1m_shader_entries[i].name);
				ctx.pso_fail++;
			}
		}

		int structs_checked = 0;
		for (int i = 0; i < STRUCT_CHECK_COUNT; i++) {
			if (g_struct_checks[i].checked) {
				structs_checked++;
			} else {
				fprintf(stderr, "FAIL: struct '%s' was never verified via Metal reflection\n",
					g_struct_checks[i].name);
				ctx.refl_fail++;
			}
		}

		if (ctx.pso_fail > 0 || ctx.refl_fail > 0) {
			fprintf(stderr, "q1mtlshadercheck: FAILED (pso_fail=%d, refl_fail=%d, pso_ok=%d, refl_ok=%d, exercised=%d/%d, skipped=%d, structs=%d/%d) on %s\n",
				ctx.pso_fail, ctx.refl_fail, ctx.pso_ok, ctx.refl_ok,
				covered, Q1M_SHADER_ENTRY_COUNT, skipped_cnt, structs_checked, STRUCT_CHECK_COUNT,
				device.name.UTF8String);
			return 1;
		}

		printf("q1mtlshadercheck: PASS on %s (%d/%d functions exercised, %d skipped, %d PSOs+compute built, %d/%d structs / %d field offsets matched, MSAA4=%s, Apple1=%s, metallib=%lu bytes)\n",
			device.name.UTF8String, covered, Q1M_SHADER_ENTRY_COUNT, skipped_cnt, ctx.pso_ok,
			structs_checked, STRUCT_CHECK_COUNT, ctx.refl_ok,
			has_msaa4 ? "yes" : "no", has_apple1 ? "yes" : "no", (unsigned long)raw.length);
		return 0;
	}
}
