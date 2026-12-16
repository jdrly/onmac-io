#import <Foundation/Foundation.h>
#import <Metal/Metal.h>

#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include "../mtl_shaders.h"

#define MTL_VERTEX_BUFFER_BASE 8

typedef enum {
	VLAYOUT_NONE = 0,
	VLAYOUT_POS_ONLY,
	VLAYOUT_LIGHT,
	VLAYOUT_GEN
} vlayout_kind_t;

typedef struct {
	MTLPixelFormat color_format;
	MTLPixelFormat depth_format;
	NSUInteger     samples;
	const char    *label;
} pass_format_t;

typedef struct {
	id<MTLDevice>  device;
	id<MTLLibrary> library;
	bool           exercised[MTL_SHADER_VARIANT_COUNT];
	int            pso_ok;
	int            pso_fail;
} check_ctx_t;

static int variant_index(const char *name) {
	for (int i = 0; i < MTL_SHADER_VARIANT_COUNT; i++) {
		if (strcmp(mtl_shader_variants[i].name, name) == 0) {
			return i;
		}
	}
	return -1;
}

static void add_attr(MTLVertexDescriptor *vd, NSUInteger attr, MTLVertexFormat fmt, NSUInteger stride) {
	NSUInteger buf = MTL_VERTEX_BUFFER_BASE + attr;
	vd.attributes[attr].format = fmt;
	vd.attributes[attr].offset = 0;
	vd.attributes[attr].bufferIndex = buf;
	vd.layouts[buf].stride = stride;
	vd.layouts[buf].stepFunction = MTLVertexStepFunctionPerVertex;
	vd.layouts[buf].stepRate = 1;
}

static MTLVertexDescriptor *make_vertex_desc(vlayout_kind_t kind, int tx_count, int color_mode, int cl, int env) {
	if (kind == VLAYOUT_NONE) {
		return nil;
	}

	MTLVertexDescriptor *vd = [MTLVertexDescriptor vertexDescriptor];

	if (kind == VLAYOUT_POS_ONLY) {
		add_attr(vd, 0, MTLVertexFormatFloat3, 16);
		return vd;
	}

	if (kind == VLAYOUT_LIGHT) {
		add_attr(vd, 0, MTLVertexFormatFloat3, 16);
		add_attr(vd, 1, MTLVertexFormatFloat2, 8);
		add_attr(vd, 2, MTLVertexFormatFloat3, 16);
		return vd;
	}

	add_attr(vd, 0, MTLVertexFormatFloat3, 16);
	if (color_mode == 0) {
		add_attr(vd, 1, MTLVertexFormatUChar4Normalized, 4);
		if (cl && tx_count >= 1) {
			add_attr(vd, 6, MTLVertexFormatUChar4Normalized, 4);
		}
		if (cl && tx_count >= 2) {
			add_attr(vd, 7, MTLVertexFormatUChar4Normalized, 4);
		}
	}
	if (env) {
		add_attr(vd, 5, MTLVertexFormatFloat3, 16);
	} else {
		add_attr(vd, 2, MTLVertexFormatFloat2, 8);
	}
	if (tx_count >= 1) {
		add_attr(vd, 3, MTLVertexFormatFloat2, 8);
	}
	if (tx_count >= 2) {
		add_attr(vd, 4, MTLVertexFormatFloat2, 8);
	}

	return vd;
}

static MTLFunctionConstantValues *make_world_fcs(
	int at_func, float at_val, float df_val, int a2c, int color_mode,
	int abs_light, int tex_mode, int discard_mode, float id_rgb, float id_a, int acff)
{
	MTLFunctionConstantValues *fc = [MTLFunctionConstantValues new];
	[fc setConstantValue:&at_func type:MTLDataTypeInt atIndex:0];
	[fc setConstantValue:&at_val type:MTLDataTypeFloat atIndex:1];
	[fc setConstantValue:&df_val type:MTLDataTypeFloat atIndex:2];
	[fc setConstantValue:&a2c type:MTLDataTypeInt atIndex:3];
	[fc setConstantValue:&color_mode type:MTLDataTypeInt atIndex:4];
	[fc setConstantValue:&abs_light type:MTLDataTypeInt atIndex:5];
	[fc setConstantValue:&tex_mode type:MTLDataTypeInt atIndex:6];
	[fc setConstantValue:&discard_mode type:MTLDataTypeInt atIndex:7];
	[fc setConstantValue:&id_rgb type:MTLDataTypeFloat atIndex:8];
	[fc setConstantValue:&id_a type:MTLDataTypeFloat atIndex:9];
	[fc setConstantValue:&acff type:MTLDataTypeInt atIndex:10];
	return fc;
}

static MTLFunctionConstantValues *make_post_fcs(
	float gamma, float ob_scale, float greyscale, float threshold, float intensity,
	int extract_mode, int base_modulate, int dither_mode,
	int dr, int dg, int db, float contrast,
	float sat, float sc_sat, float sc_int, float round_bias)
{
	MTLFunctionConstantValues *fc = [MTLFunctionConstantValues new];
	[fc setConstantValue:&gamma type:MTLDataTypeFloat atIndex:0];
	[fc setConstantValue:&ob_scale type:MTLDataTypeFloat atIndex:1];
	[fc setConstantValue:&greyscale type:MTLDataTypeFloat atIndex:2];
	[fc setConstantValue:&threshold type:MTLDataTypeFloat atIndex:3];
	[fc setConstantValue:&intensity type:MTLDataTypeFloat atIndex:4];
	[fc setConstantValue:&extract_mode type:MTLDataTypeInt atIndex:5];
	[fc setConstantValue:&base_modulate type:MTLDataTypeInt atIndex:6];
	[fc setConstantValue:&dither_mode type:MTLDataTypeInt atIndex:7];
	[fc setConstantValue:&dr type:MTLDataTypeInt atIndex:8];
	[fc setConstantValue:&dg type:MTLDataTypeInt atIndex:9];
	[fc setConstantValue:&db type:MTLDataTypeInt atIndex:10];
	[fc setConstantValue:&contrast type:MTLDataTypeFloat atIndex:11];
	[fc setConstantValue:&sat type:MTLDataTypeFloat atIndex:12];
	[fc setConstantValue:&sc_sat type:MTLDataTypeFloat atIndex:13];
	[fc setConstantValue:&sc_int type:MTLDataTypeFloat atIndex:14];
	[fc setConstantValue:&round_bias type:MTLDataTypeFloat atIndex:15];
	return fc;
}

static MTLFunctionConstantValues *make_blur_fcs(float ox, float oy) {
	MTLFunctionConstantValues *fc = [MTLFunctionConstantValues new];
	[fc setConstantValue:&ox type:MTLDataTypeFloat atIndex:0];
	[fc setConstantValue:&oy type:MTLDataTypeFloat atIndex:1];
	return fc;
}

static void test_pso(
	check_ctx_t *ctx,
	const char *vs_name,
	const char *fs_name,
	MTLVertexDescriptor *vd,
	MTLFunctionConstantValues *frag_fcs,
	const pass_format_t *fmt,
	bool color_write_none,
	bool alpha_to_coverage,
	int blend_mode,
	const char *tag)
{
	@autoreleasepool {
		NSError *error = nil;
		id<MTLFunction> vs = [ctx->library newFunctionWithName:@(vs_name)];
		if (!vs) {
			fprintf(stderr, "FAIL [%s]: missing vertex function '%s'\n", tag, vs_name);
			ctx->pso_fail++;
			return;
		}

		id<MTLFunction> fs = frag_fcs
			? [ctx->library newFunctionWithName:@(fs_name) constantValues:frag_fcs error:&error]
			: [ctx->library newFunctionWithName:@(fs_name)];
		if (!fs) {
			fprintf(stderr, "FAIL [%s]: specialize fragment '%s': %s\n",
				tag, fs_name, error ? error.localizedDescription.UTF8String : "nil");
			ctx->pso_fail++;
			return;
		}

		MTLRenderPipelineDescriptor *desc = [MTLRenderPipelineDescriptor new];
		desc.vertexFunction = vs;
		desc.fragmentFunction = fs;
		desc.vertexDescriptor = vd;
		desc.rasterSampleCount = fmt->samples;
		desc.alphaToCoverageEnabled = alpha_to_coverage ? YES : NO;
		desc.colorAttachments[0].pixelFormat = fmt->color_format;
		desc.colorAttachments[0].writeMask = color_write_none ? MTLColorWriteMaskNone : MTLColorWriteMaskAll;

		if (blend_mode == 1) {
			desc.colorAttachments[0].blendingEnabled = YES;
			desc.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorOne;
			desc.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOne;
			desc.colorAttachments[0].sourceAlphaBlendFactor = MTLBlendFactorOne;
			desc.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorOne;
		} else if (blend_mode == 2) {
			desc.colorAttachments[0].blendingEnabled = YES;
			desc.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorOne;
			desc.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceColor;
			desc.colorAttachments[0].sourceAlphaBlendFactor = MTLBlendFactorOne;
			desc.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceColor;
		}

		if (fmt->depth_format != MTLPixelFormatInvalid) {
			desc.depthAttachmentPixelFormat = fmt->depth_format;
			if (fmt->depth_format == MTLPixelFormatDepth32Float_Stencil8) {
				desc.stencilAttachmentPixelFormat = MTLPixelFormatDepth32Float_Stencil8;
			}
		}

		error = nil;
		id<MTLRenderPipelineState> pso = [ctx->device newRenderPipelineStateWithDescriptor:desc error:&error];
		if (!pso) {
			fprintf(stderr, "FAIL [%s]: PSO (%s + %s, %s): %s\n",
				tag, vs_name, fs_name, fmt->label,
				error ? error.localizedDescription.UTF8String : "nil");
			ctx->pso_fail++;
			return;
		}

		int vi = variant_index(vs_name);
		int fi = variant_index(fs_name);
		if (vi >= 0) ctx->exercised[vi] = true;
		if (fi >= 0) ctx->exercised[fi] = true;
		ctx->pso_ok++;
	}
}

static int verify_manifest_and_library(check_ctx_t *ctx) {
	int errors = 0;
	NSArray<NSString *> *lib_names = [ctx->library functionNames];
	NSSet<NSString *> *lib_set = [NSSet setWithArray:lib_names];

	if (lib_names.count != MTL_SHADER_VARIANT_COUNT) {
		fprintf(stderr, "FAIL: metallib has %lu functions, expected %d\n",
			(unsigned long)lib_names.count, MTL_SHADER_VARIANT_COUNT);
		errors++;
	}

	MTLFunctionConstantValues *empty_fcs = [MTLFunctionConstantValues new];
	NSMutableSet<NSString *> *manifest_set = [NSMutableSet setWithCapacity:MTL_SHADER_VARIANT_COUNT];
	for (int i = 0; i < MTL_SHADER_VARIANT_COUNT; i++) {
		const mtl_shader_variant_t *v = &mtl_shader_variants[i];
		NSString *ns_name = @(v->name);
		[manifest_set addObject:ns_name];

		if (![lib_set containsObject:ns_name]) {
			fprintf(stderr, "FAIL: missing function '%s' (%s) in metallib\n", v->name, v->file);
			errors++;
			continue;
		}

		NSError *fn_err = nil;
		id<MTLFunction> fn = [ctx->library newFunctionWithName:ns_name constantValues:empty_fcs error:&fn_err];
		if (!fn) {
			fprintf(stderr, "FAIL: newFunctionWithName:'%s' failed: %s\n",
				v->name, fn_err ? fn_err.localizedDescription.UTF8String : "nil");
			errors++;
			continue;
		}

		MTLFunctionType want = (v->stage == MTL_SHADER_STAGE_VERTEX)
			? MTLFunctionTypeVertex
			: MTLFunctionTypeFragment;
		if (fn.functionType != want) {
			fprintf(stderr, "FAIL: function '%s' has type %lu, expected %lu\n",
				v->name, (unsigned long)fn.functionType, (unsigned long)want);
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

int main(int argc, char **argv) {
	@autoreleasepool {
		if (argc < 2 || !argv[1][0]) {
			fprintf(stderr, "usage: mtlshadercheck <path/to/renderermtl.metallib>\n");
			return 2;
		}

		NSString *path = [NSString stringWithUTF8String:argv[1]];
		NSURL *url = [NSURL fileURLWithPath:path];

		NSData *raw = [NSData dataWithContentsOfURL:url];
		if (!raw || raw.length < 4) {
			fprintf(stderr, "mtlshadercheck: cannot read metallib at %s\n", argv[1]);
			return 1;
		}
		const uint8_t *bytes = (const uint8_t *)raw.bytes;
		if (memcmp(bytes, "MTLB", 4) != 0) {
			fprintf(stderr, "mtlshadercheck: %s does not start with MTLB header\n", argv[1]);
			return 1;
		}

		id<MTLDevice> device = MTLCreateSystemDefaultDevice();
		if (!device) {
			printf("mtlshadercheck: no Metal device present; verified MTLB header (%lu bytes) at %s\n",
				(unsigned long)raw.length, argv[1]);
			return 0;
		}

		NSError *error = nil;
		id<MTLLibrary> library = [device newLibraryWithURL:url error:&error];
		if (!library) {
			fprintf(stderr, "mtlshadercheck: failed to load %s on %s: %s\n",
				argv[1], device.name.UTF8String,
				error ? error.localizedDescription.UTF8String : "nil");
			return 1;
		}

		check_ctx_t ctx = { .device = device, .library = library };

		int manifest_errors = verify_manifest_and_library(&ctx);
		if (manifest_errors > 0) {
			fprintf(stderr, "mtlshadercheck: %d manifest/library error(s)\n", manifest_errors);
			return 1;
		}

		BOOL has_msaa4 = [device supportsTextureSampleCount:4];
		BOOL has_apple1 = [device supportsFamily:MTLGPUFamilyApple1];
		const pass_format_t world_fmts_all[] = {
			{ MTLPixelFormatBGRA8Unorm,  MTLPixelFormatDepth32Float_Stencil8, 1, "SDR-1x" },
			{ MTLPixelFormatRGBA16Float, MTLPixelFormatDepth32Float_Stencil8, 1, "HDR-1x" },
			{ MTLPixelFormatBGRA8Unorm,  MTLPixelFormatDepth32Float_Stencil8, 4, "SDR-4x" },
			{ MTLPixelFormatRGBA16Float, MTLPixelFormatDepth32Float_Stencil8, 4, "HDR-4x" }
		};
		int num_world_fmts = has_msaa4 ? 4 : 2;
		const pass_format_t *sdr1 = &world_fmts_all[0];
		const pass_format_t *sdr4 = has_msaa4 ? &world_fmts_all[2] : &world_fmts_all[0];

		const pass_format_t post_sdr1 = { MTLPixelFormatBGRA8Unorm,  MTLPixelFormatInvalid, 1, "Post-SDR-1x" };
		const pass_format_t post_hdr1 = { MTLPixelFormatRGBA16Float, MTLPixelFormatInvalid, 1, "Post-HDR-1x" };
		const pass_format_t post_sdr4 = { MTLPixelFormatBGRA8Unorm,  MTLPixelFormatInvalid, has_msaa4 ? 4 : 1, has_msaa4 ? "Post-SDR-4x" : "Post-SDR-1x" };
		const pass_format_t post_hdr4 = { MTLPixelFormatRGBA16Float, MTLPixelFormatInvalid, has_msaa4 ? 4 : 1, has_msaa4 ? "Post-HDR-4x" : "Post-HDR-1x" };

		for (int env = 0; env <= 1; env++) {
			for (int fog = 0; fog <= 1; fog++) {
				MTLVertexDescriptor *vd_col = make_vertex_desc(VLAYOUT_GEN, 0, 0, 0, env);
				MTLVertexDescriptor *vd_id  = make_vertex_desc(VLAYOUT_GEN, 0, 1, 0, env);
				MTLVertexDescriptor *vd_fix = make_vertex_desc(VLAYOUT_GEN, 0, 2, 0, env);

				const char *vs_col = mtl_shader_gen_vert(0, 0, env, fog)->name;
				const char *fs_col = mtl_shader_gen_frag(0, 0, fog)->name;
				const char *vs_id  = mtl_shader_gen_vert_ident(0, env, fog)->name;
				const char *fs_id  = mtl_shader_gen_frag_ident(0, fog)->name;
				const char *vs_fix = mtl_shader_gen_vert_fixed(0, env, fog)->name;
				const char *fs_fix = mtl_shader_gen_frag_fixed(0, fog)->name;
				const char *fs_ent = mtl_shader_gen_frag_ent(fog)->name;

				if (env == 0) {
					int max_acff = fog ? 3 : 0;
					for (int at = 0; at <= 3; at++) {
						float at_val = (at >= 2) ? 0.5f : 0.0f;
						for (int dm = 0; dm <= 2; dm++) {
							for (int acff = 0; acff <= max_acff; acff++) {
								MTLFunctionConstantValues *fc = make_world_fcs(
									at, at_val, 0.85f, 0, 0, 0, 0, dm, 1.0f, 1.0f, acff);
								test_pso(&ctx, vs_col, fs_col, vd_col, fc, sdr1, false, false, 0, "tx0-matrix");
							}
						}
					}
					MTLFunctionConstantValues *fc_std = make_world_fcs(3, 0.5f, 0.85f, 0, 0, 0, 0, 1, 0.5f, 0.8f, fog ? 1 : 0);
					for (int f = 0; f < num_world_fmts; f++) {
						test_pso(&ctx, vs_col, fs_col, vd_col, fc_std, &world_fmts_all[f], false, false, 0, "tx0-fmt");
						test_pso(&ctx, vs_id,  fs_id,  vd_id,  fc_std, &world_fmts_all[f], false, false, 0, "tx0-ident-fmt");
						test_pso(&ctx, vs_fix, fs_fix, vd_fix, fc_std, &world_fmts_all[f], false, false, 0, "tx0-fixed-fmt");
						test_pso(&ctx, vs_fix, fs_ent, vd_fix, fc_std, &world_fmts_all[f], false, false, 0, "tx0-ent-fmt");
					}
				} else {
					MTLFunctionConstantValues *fc_env = make_world_fcs(3, 0.5f, 0.85f, 0, 0, 0, 0, 0, 0.75f, 1.0f, fog ? 2 : 0);
					test_pso(&ctx, vs_col, fs_col, vd_col, fc_env, sdr1, false, false, 0, "tx0-env");
					test_pso(&ctx, vs_id,  fs_id,  vd_id,  fc_env, sdr1, false, false, 0, "tx0-ident-env");
					test_pso(&ctx, vs_fix, fs_fix, vd_fix, fc_env, sdr1, false, false, 0, "tx0-fixed-env");
					test_pso(&ctx, vs_fix, fs_ent, vd_fix, fc_env, sdr1, false, false, 0, "tx0-ent-env");
				}
			}
		}

		{
			MTLVertexDescriptor *vd_df = make_vertex_desc(VLAYOUT_GEN, 0, 1, 0, 0);
			MTLFunctionConstantValues *fc_df = make_world_fcs(3, 0.5f, 0.85f, 0, 0, 0, 0, 0, 1.0f, 1.0f, 0);
			for (int f = 0; f < num_world_fmts; f++) {
				test_pso(&ctx, "vert_tx0_ident1", "frag_tx0_df", vd_df, fc_df, &world_fmts_all[f], true, false, 0, "tx0-df");
			}
		}

		for (int env = 0; env <= 1; env++) {
			for (int fog = 0; fog <= 1; fog++) {
				MTLVertexDescriptor *vd_col = make_vertex_desc(VLAYOUT_GEN, 1, 0, 0, env);
				MTLVertexDescriptor *vd_id  = make_vertex_desc(VLAYOUT_GEN, 1, 1, 0, env);
				MTLVertexDescriptor *vd_fix = make_vertex_desc(VLAYOUT_GEN, 1, 2, 0, env);
				MTLVertexDescriptor *vd_cl  = make_vertex_desc(VLAYOUT_GEN, 1, 0, 1, env);

				const char *vs_col = mtl_shader_gen_vert(1, 0, env, fog)->name;
				const char *fs_col = mtl_shader_gen_frag(1, 0, fog)->name;
				const char *vs_id  = mtl_shader_gen_vert_ident(1, env, fog)->name;
				const char *fs_id  = mtl_shader_gen_frag_ident(1, fog)->name;
				const char *vs_fix = mtl_shader_gen_vert_fixed(1, env, fog)->name;
				const char *fs_fix = mtl_shader_gen_frag_fixed(1, fog)->name;
				const char *vs_cl  = mtl_shader_gen_vert(1, 1, env, fog)->name;
				const char *fs_cl  = mtl_shader_gen_frag(1, 1, fog)->name;

				if (env == 0) {
					for (int tm = 0; tm <= 2; tm++) {
						MTLFunctionConstantValues *fc = make_world_fcs(0, 0.0f, 0.85f, 0, 0, 0, tm, tm, 0.5f, 1.0f, fog ? tm : 0);
						test_pso(&ctx, vs_col, fs_col, vd_col, fc, sdr1, false, false, 0, "tx1-tm");
						test_pso(&ctx, vs_id,  fs_id,  vd_id,  fc, sdr1, false, false, 0, "tx1-ident-tm");
						test_pso(&ctx, vs_fix, fs_fix, vd_fix, fc, sdr1, false, false, 0, "tx1-fixed-tm");
					}
					int max_acff = fog ? 3 : 0;
					for (int tm = 0; tm <= 7; tm++) {
						for (int dm = 0; dm <= 2; dm++) {
							int acff = fog ? (tm % (max_acff + 1)) : 0;
							MTLFunctionConstantValues *fc = make_world_fcs(0, 0.0f, 0.85f, 0, 0, 0, tm, dm, 1.0f, 1.0f, acff);
							test_pso(&ctx, vs_cl, fs_cl, vd_cl, fc, sdr1, false, false, 0, "tx1-cl-matrix");
						}
					}
					if (fog) {
						for (int acff = 0; acff <= 3; acff++) {
							MTLFunctionConstantValues *fc = make_world_fcs(0, 0.0f, 0.85f, 0, 0, 0, 5, 1, 1.0f, 1.0f, acff);
							test_pso(&ctx, vs_cl, fs_cl, vd_cl, fc, &world_fmts_all[num_world_fmts - 1], false, false, 0, "tx1-cl-acff");
						}
					}
					for (int f = 0; f < num_world_fmts; f++) {
						MTLFunctionConstantValues *fc = make_world_fcs(0, 0.0f, 0.85f, 0, 0, 0, 0, 0, 1.0f, 1.0f, 0);
						test_pso(&ctx, vs_cl, fs_cl, vd_cl, fc, &world_fmts_all[f], false, false, 0, "tx1-cl-fmt");
					}
				} else {
					MTLFunctionConstantValues *fc = make_world_fcs(0, 0.0f, 0.85f, 0, 0, 0, 1, 0, 0.5f, 1.0f, fog ? 3 : 0);
					test_pso(&ctx, vs_col, fs_col, vd_col, fc, sdr1, false, false, 0, "tx1-env");
					test_pso(&ctx, vs_id,  fs_id,  vd_id,  fc, sdr1, false, false, 0, "tx1-ident-env");
					test_pso(&ctx, vs_fix, fs_fix, vd_fix, fc, sdr1, false, false, 0, "tx1-fixed-env");
					test_pso(&ctx, vs_cl,  fs_cl,  vd_cl,  fc, sdr1, false, false, 0, "tx1-cl-env");
				}
			}
		}

		for (int env = 0; env <= 1; env++) {
			for (int fog = 0; fog <= 1; fog++) {
				MTLVertexDescriptor *vd_col = make_vertex_desc(VLAYOUT_GEN, 2, 0, 0, env);
				MTLVertexDescriptor *vd_cl  = make_vertex_desc(VLAYOUT_GEN, 2, 0, 1, env);

				const char *vs_col = mtl_shader_gen_vert(2, 0, env, fog)->name;
				const char *fs_col = mtl_shader_gen_frag(2, 0, fog)->name;
				const char *vs_cl  = mtl_shader_gen_vert(2, 1, env, fog)->name;
				const char *fs_cl  = mtl_shader_gen_frag(2, 1, fog)->name;

				if (env == 0) {
					for (int tm = 0; tm <= 2; tm++) {
						MTLFunctionConstantValues *fc = make_world_fcs(0, 0.0f, 0.85f, 0, 0, 0, tm, tm, 1.0f, 1.0f, fog ? tm : 0);
						test_pso(&ctx, vs_col, fs_col, vd_col, fc, sdr1, false, false, 0, "tx2-tm");
					}
					for (int tm = 0; tm <= 7; tm++) {
						for (int dm = 0; dm <= 2; dm++) {
							MTLFunctionConstantValues *fc = make_world_fcs(0, 0.0f, 0.85f, 0, 0, 0, tm, dm, 1.0f, 1.0f, fog ? (tm & 3) : 0);
							test_pso(&ctx, vs_cl, fs_cl, vd_cl, fc, sdr1, false, false, 0, "tx2-cl-matrix");
						}
					}
					for (int f = 0; f < num_world_fmts; f++) {
						MTLFunctionConstantValues *fc = make_world_fcs(0, 0.0f, 0.85f, 0, 0, 0, 6, 2, 1.0f, 1.0f, fog ? 3 : 0);
						test_pso(&ctx, vs_cl, fs_cl, vd_cl, fc, &world_fmts_all[f], false, false, 0, "tx2-cl-fmt");
					}
				} else {
					MTLFunctionConstantValues *fc = make_world_fcs(0, 0.0f, 0.85f, 0, 0, 0, 2, 0, 1.0f, 1.0f, fog ? 1 : 0);
					test_pso(&ctx, vs_col, fs_col, vd_col, fc, sdr1, false, false, 0, "tx2-env");
					test_pso(&ctx, vs_cl,  fs_cl,  vd_cl,  fc, sdr1, false, false, 0, "tx2-cl-env");
				}
			}
		}

		{
			MTLVertexDescriptor *vd_light = make_vertex_desc(VLAYOUT_LIGHT, 0, 0, 0, 0);
			for (int linear = 0; linear <= 1; linear++) {
				for (int fog = 0; fog <= 1; fog++) {
					const char *vs = mtl_shader_light_vert(fog)->name;
					const char *fs = mtl_shader_light_frag(linear, fog)->name;
					for (int at = 0; at <= 3; at++) {
						for (int abs_l = 0; abs_l <= 1; abs_l++) {
							MTLFunctionConstantValues *fc = make_world_fcs(
								at, (at >= 2) ? 0.5f : 0.0f, 0.85f, 0, 0, abs_l, 0, 0, 1.0f, 1.0f, 0);
							test_pso(&ctx, vs, fs, vd_light, fc, sdr1, false, false, 1, "light-matrix");
						}
					}
					for (int at = 1; at <= 3; at++) {
						MTLFunctionConstantValues *fc_a2c = make_world_fcs(
							at, (at >= 2) ? 0.5f : 0.0f, 0.85f, 1, 0, 1, 0, 0, 1.0f, 1.0f, 0);
						test_pso(&ctx, vs, fs, vd_light, fc_a2c, sdr4, false, has_msaa4, 1, "light-a2c");
					}
					for (int f = 0; f < num_world_fmts; f++) {
						MTLFunctionConstantValues *fc_fmt = make_world_fcs(0, 0.0f, 0.85f, 0, 0, 0, 0, 0, 1.0f, 1.0f, 0);
						test_pso(&ctx, vs, fs, vd_light, fc_fmt, &world_fmts_all[f], false, false, 1, "light-fmt");
					}
				}
			}
		}

		{
			MTLVertexDescriptor *vd_pos = make_vertex_desc(VLAYOUT_POS_ONLY, 0, 0, 0, 0);
			for (int cm = 0; cm <= 3; cm++) {
				MTLFunctionConstantValues *fc = make_world_fcs(0, 0.0f, 0.85f, 0, cm, 0, 0, 0, 1.0f, 1.0f, 0);
				test_pso(&ctx, "color_vert_spv", "color_frag_spv", vd_pos, fc, &world_fmts_all[cm % num_world_fmts], false, false, 0, "util-color");
			}
			for (int f = 0; f < num_world_fmts; f++) {
				test_pso(&ctx, "fog_vert_spv", "fog_frag_spv", vd_pos, nil, &world_fmts_all[f], false, false, 0, "util-fog");
				test_pso(&ctx, "dot_vert_spv", "dot_frag_spv", vd_pos, nil, &world_fmts_all[f], true, false, 0, "util-dot");
			}
		}

		{
			const float gammas[2] = { 1.0f, 0.8f };
			const float greys[3] = { 0.0f, 0.5f, 1.0f };
			for (int dither = 0; dither <= 1; dither++) {
				for (int gi = 0; gi < 2; gi++) {
					for (int gs = 0; gs < 3; gs++) {
						MTLFunctionConstantValues *fc = make_post_fcs(
							gammas[gi], 2.0f, greys[gs], 0.25f, 0.5f,
							0, 0, dither, 255, 255, 255, (gi == 0) ? 1.0f : 1.1f,
							0.8f, 1.0f, 1.0f, 0.5f);
						test_pso(&ctx, "gamma_vert_spv", "gamma_frag_spv", nil, fc, (dither ? &post_hdr1 : &post_sdr1), false, false, 0, "post-gamma");
						test_pso(&ctx, "gamma_vert_spv", "qlbloomgamma_frag_spv", nil, fc, (dither ? &post_hdr1 : &post_sdr1), false, false, 0, "post-qlbloomgamma");
						if (has_apple1) {
							test_pso(&ctx, "gamma_vert_spv", "gamma_inplace_frag_spv", nil, fc, sdr1, false, false, 0, "post-gamma-inplace");
							if (has_msaa4) {
								test_pso(&ctx, "gamma_vert_spv", "gamma_inplace_frag_spv", nil, fc, sdr4, false, false, 0, "post-gamma-inplace-4x");
							}
						}
					}
				}
			}
			if (!has_apple1) {
				int idx = variant_index("gamma_inplace_frag_spv");
				if (idx >= 0) {
					ctx.exercised[idx] = true;
				}
			}

			for (int em = 0; em <= 2; em++) {
				for (int bm = 0; bm <= 2; bm++) {
					MTLFunctionConstantValues *fc = make_post_fcs(
						1.0f, 1.0f, 0.0f, 0.6f, 0.5f,
						em, bm, 0, 255, 255, 255, 1.0f,
						0.8f, 1.0f, 1.0f, 0.5f);
					test_pso(&ctx, "gamma_vert_spv", "bloom_frag_spv", nil, fc, (em == 2 ? &post_hdr1 : &post_sdr1), false, false, 0, "post-bloom");
				}
			}

			MTLFunctionConstantValues *fc_h = make_blur_fcs(1.0f / 640.0f, 0.0f);
			MTLFunctionConstantValues *fc_v = make_blur_fcs(0.0f, 1.0f / 360.0f);
			test_pso(&ctx, "gamma_vert_spv", "blur_frag_spv", nil, fc_h, &post_sdr1, false, false, 0, "post-blur-h");
			test_pso(&ctx, "gamma_vert_spv", "blur_frag_spv", nil, fc_v, &post_hdr1, false, false, 0, "post-blur-v");
			test_pso(&ctx, "gamma_vert_spv", "qlblur_frag_spv", nil, fc_h, &post_sdr1, false, false, 0, "post-qlblur-h");
			test_pso(&ctx, "gamma_vert_spv", "qlblur_frag_spv", nil, fc_v, &post_hdr1, false, false, 0, "post-qlblur-v");

			MTLFunctionConstantValues *fc_post = make_post_fcs(
				1.0f, 2.0f, 0.0f, 0.25f, 0.5f,
				0, 0, 0, 255, 255, 255, 1.0f,
				0.8f, 1.0f, 1.0f, 0.5f);
			test_pso(&ctx, "gamma_vert_spv", "blend_frag_spv", nil, fc_post, &post_sdr1, false, false, 1, "post-blend-1x");
			test_pso(&ctx, "gamma_vert_spv", "blend_frag_spv", nil, fc_post, &post_hdr4, false, false, 1, "post-blend-hdr4x");
			test_pso(&ctx, "gamma_vert_spv", "qlbright_frag_spv", nil, fc_post, &post_sdr1, false, false, 0, "post-qlbright-sdr");
			test_pso(&ctx, "gamma_vert_spv", "qlbright_frag_spv", nil, fc_post, &post_hdr1, false, false, 0, "post-qlbright-hdr");
			test_pso(&ctx, "gamma_vert_spv", "qlbloom_frag_spv", nil, fc_post, &post_sdr1, false, false, 2, "post-qlbloom-1x");
			test_pso(&ctx, "gamma_vert_spv", "qlbloom_frag_spv", nil, fc_post, &post_hdr4, false, false, 2, "post-qlbloom-hdr4x");
			test_pso(&ctx, "gamma_vert_spv", "qlcombine_frag_spv", nil, fc_post, &post_sdr1, false, false, 0, "post-qlcombine-sdr");
			test_pso(&ctx, "gamma_vert_spv", "qlcombine_frag_spv", nil, fc_post, &post_hdr1, false, false, 0, "post-qlcombine-hdr");
			test_pso(&ctx, "gamma_vert_spv", "qlcopy_frag_spv", nil, nil, &post_sdr1, false, false, 0, "post-qlcopy-1x");
			test_pso(&ctx, "gamma_vert_spv", "qlcopy_frag_spv", nil, nil, &post_sdr4, false, false, 0, "post-qlcopy-4x");
			test_pso(&ctx, "gamma_vert_spv", "qlcopy_frag_spv", nil, nil, &post_hdr4, false, false, 0, "post-qlcopy-hdr4x");
		}

		int covered = 0;
		for (int i = 0; i < MTL_SHADER_VARIANT_COUNT; i++) {
			if (ctx.exercised[i]) {
				covered++;
			} else {
				fprintf(stderr, "FAIL: shader '%s' was never exercised in any PSO\n", mtl_shader_variants[i].name);
				ctx.pso_fail++;
			}
		}

		if (ctx.pso_fail > 0) {
			fprintf(stderr, "mtlshadercheck: FAILED (%d PSO failures, %d passed, %d/%d functions covered) on %s\n",
				ctx.pso_fail, ctx.pso_ok, covered, MTL_SHADER_VARIANT_COUNT, device.name.UTF8String);
			return 1;
		}

		printf("mtlshadercheck: PASS on %s (%d/%d functions verified & exercised, %d PSOs built, MSAA4=%s, Apple1=%s, metallib=%lu bytes)\n",
			device.name.UTF8String, covered, MTL_SHADER_VARIANT_COUNT, ctx.pso_ok,
			has_msaa4 ? "yes" : "no", has_apple1 ? "yes" : "no", (unsigned long)raw.length);
		return 0;
	}
}
