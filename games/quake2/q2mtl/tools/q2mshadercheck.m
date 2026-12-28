/*
Copyright (C) 2026 QL on Mac contributors

This program is free software; you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation; either version 2 of the License, or
(at your option) any later version.
*/

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>

#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include "q2m_cmd.h"
#include "q2m_pso_desc.h"

#define Q2M_EXPECTED_BLUR_SIZE    412u
#define Q2M_EXPECTED_CLEAR_SIZE   16u

typedef struct {
    const char      *name;
    MTLFunctionType  type;
    bool             uses_fc;
} expected_fn_t;

static const expected_fn_t k_expected_fns[] = {
    { "q2m_vs_generic",        MTLFunctionTypeVertex,   true  },
    { "q2m_vs_md2",            MTLFunctionTypeVertex,   true  },
    { "q2m_vs_md5",            MTLFunctionTypeVertex,   true  },
    { "q2m_vs_fullscreen",     MTLFunctionTypeVertex,   false },
    { "q2m_fs_main",           MTLFunctionTypeFragment, true  },
    { "q2m_fs_tile_gamma",     MTLFunctionTypeFragment, false },
    { "q2m_fs_gamma_fallback", MTLFunctionTypeFragment, false },
    { "q2m_fs_clear",          MTLFunctionTypeFragment, true  },
};

#define Q2M_EXPECTED_FN_COUNT ((int)(sizeof(k_expected_fns) / sizeof(k_expected_fns[0])))

typedef struct {
    __unsafe_unretained id<MTLDevice>                        device;
    __unsafe_unretained id<MTLLibrary>                       library;
    __unsafe_unretained NSMutableDictionary<NSNumber *, id<MTLFunction>> *fn_cache;
    bool                                                     exercised[Q2M_EXPECTED_FN_COUNT];
    int                                                      pso_ok;
    int                                                      pso_fail;
    int                                                      buf4_checked;
} check_ctx_t;

static int find_expected_fn(const char *name)
{
    if (!name)
        return -1;
    for (int i = 0; i < Q2M_EXPECTED_FN_COUNT; i++) {
        if (strcmp(k_expected_fns[i].name, name) == 0)
            return i;
    }
    return -1;
}

static id<MTLFunction> get_specialized_fn(check_ctx_t *ctx, int stage, int kind,
                                          const char *name, bool uses_fc, uint32_t fc_mask)
{
    uint32_t eff_fc = uses_fc ? fc_mask : 0u;
    uint64_t cache_key = ((uint64_t)stage << 40) | ((uint64_t)kind << 32) | (uint64_t)eff_fc;
    NSNumber *ns_key = @(cache_key);
    id<MTLFunction> cached = ctx->fn_cache[ns_key];
    if (cached)
        return cached;

    NSError *error = nil;
    id<MTLFunction> fn = nil;
    if (uses_fc) {
        MTLFunctionConstantValues *fcs = q2m_make_fc_values(eff_fc);
        fn = [ctx->library newFunctionWithName:@(name) constantValues:fcs error:&error];
    } else {
        fn = [ctx->library newFunctionWithName:@(name)];
    }

    if (!fn) {
        fprintf(stderr, "FAIL: specialize '%s' (fc=0x%06x): %s\n",
                name, eff_fc, error ? error.localizedDescription.UTF8String : "nil");
        return nil;
    }

    ctx->fn_cache[ns_key] = fn;
    return fn;
}

static bool check_reflection(check_ctx_t *ctx, q2m_pso_key_t key,
                             MTLRenderPipelineReflection *refl, const char *key_str)
{
    if (!refl) {
        fprintf(stderr, "FAIL [%s]: nil pipeline reflection\n", key_str);
        return false;
    }

    bool v_buf4 = false, v_buf5 = false, v_buf6 = false, v_buf7 = false;
    NSUInteger v_buf4_size = 0;

    for (id<MTLBinding> b in refl.vertexBindings) {
        if (!b.used)
            continue;
        if (b.type == MTLBindingTypeBuffer) {
            id<MTLBufferBinding> bb = (id<MTLBufferBinding>)b;
            if (b.index == 4) {
                v_buf4 = true;
                v_buf4_size = bb.bufferDataSize;
            } else if (b.index == 5) {
                v_buf5 = true;
            } else if (b.index == 6) {
                v_buf6 = true;
            } else if (b.index == 7) {
                v_buf7 = true;
            }
        }
    }

    if (key.vs == Q2M_VS_FULLSCREEN) {
        if (v_buf4) {
            fprintf(stderr, "FAIL [%s]: fullscreen vertex shader unexpectedly bound buffer(4)\n", key_str);
            return false;
        }
    } else {
        if (!v_buf4 || v_buf4_size != Q2M_UNIFORM_BLOCK_BYTES) {
            fprintf(stderr, "FAIL [%s]: vertex buffer(4) present=%d size=%lu want %u\n",
                    key_str, v_buf4 ? 1 : 0, (unsigned long)v_buf4_size, Q2M_UNIFORM_BLOCK_BYTES);
            return false;
        }
        ctx->buf4_checked++;
    }

    if (key.vs == Q2M_VS_MD5) {
        if (!v_buf5 || !v_buf6 || !v_buf7) {
            fprintf(stderr, "FAIL [%s]: MD5 vertex buffers missing (5=%d 6=%d 7=%d)\n",
                    key_str, v_buf5 ? 1 : 0, v_buf6 ? 1 : 0, v_buf7 ? 1 : 0);
            return false;
        }
    }

    if (key.fs == Q2M_FS_NONE)
        return true;

    bool f_buf4 = false, f_buf5 = false, f_buf6 = false;
    NSUInteger f_buf4_size = 0, f_buf5_size = 0, f_buf6_size = 0;
    uint32_t f_tex_mask = 0, f_smp_mask = 0;

    for (id<MTLBinding> b in refl.fragmentBindings) {
        if (!b.used)
            continue;
        if (b.type == MTLBindingTypeBuffer) {
            id<MTLBufferBinding> bb = (id<MTLBufferBinding>)b;
            if (b.index == 4) {
                f_buf4 = true;
                f_buf4_size = bb.bufferDataSize;
            } else if (b.index == 5) {
                f_buf5 = true;
                f_buf5_size = bb.bufferDataSize;
            } else if (b.index == 6) {
                f_buf6 = true;
                f_buf6_size = bb.bufferDataSize;
            }
        } else if (b.type == MTLBindingTypeTexture && b.index < 8) {
            f_tex_mask |= (1u << b.index);
        } else if (b.type == MTLBindingTypeSampler && b.index < 8) {
            f_smp_mask |= (1u << b.index);
        }
    }

    if (f_buf4) {
        if (f_buf4_size != Q2M_UNIFORM_BLOCK_BYTES) {
            fprintf(stderr, "FAIL [%s]: fragment buffer(4) size=%lu want %u\n",
                    key_str, (unsigned long)f_buf4_size, Q2M_UNIFORM_BLOCK_BYTES);
            return false;
        }
        ctx->buf4_checked++;
    }

    if (key.fs == Q2M_FS_MAIN) {
        bool classic_sky = (key.fc & Q2M_FC_BIT(Q2M_FC_CLASSIC_SKY)) != 0;
        bool default_sky = (key.fc & Q2M_FC_BIT(Q2M_FC_DEFAULT_SKY)) != 0;
        bool lightmap    = (key.fc & Q2M_FC_BIT(Q2M_FC_LIGHTMAP)) != 0;
        bool glowmap     = (key.fc & Q2M_FC_BIT(Q2M_FC_GLOWMAP)) != 0;
        bool bloom_out   = (key.fc & Q2M_FC_BIT(Q2M_FC_BLOOM_OUT)) != 0;
        bool blur_gauss  = (key.fc & Q2M_FC_BIT(Q2M_FC_BLUR_GAUSS)) != 0;

        uint32_t want_tex = default_sky ? (1u << 3) : (1u << 0);
        if (classic_sky || lightmap || bloom_out)
            want_tex |= (1u << 1);
        if (glowmap)
            want_tex |= (1u << 2);

        if ((f_tex_mask & want_tex) != want_tex || (f_smp_mask & want_tex) != want_tex) {
            fprintf(stderr, "FAIL [%s]: fragment texture/sampler mask tex=0x%x smp=0x%x want=0x%x\n",
                    key_str, f_tex_mask, f_smp_mask, want_tex);
            return false;
        }

        if (blur_gauss && (!f_buf5 || f_buf5_size != Q2M_EXPECTED_BLUR_SIZE)) {
            fprintf(stderr, "FAIL [%s]: blur fragment buffer(5) present=%d size=%lu want %u\n",
                    key_str, f_buf5 ? 1 : 0, (unsigned long)f_buf5_size, Q2M_EXPECTED_BLUR_SIZE);
            return false;
        }
    } else if (key.fs == Q2M_FS_TILE_GAMMA) {
        if (!f_buf6) {
            fprintf(stderr, "FAIL [%s]: tile_gamma missing buffer(6)\n", key_str);
            return false;
        }
    } else if (key.fs == Q2M_FS_GAMMA_FALLBACK) {
        if (!f_buf6 || (f_tex_mask & 1u) == 0u || (f_smp_mask & 1u) == 0u) {
            fprintf(stderr, "FAIL [%s]: gamma_fallback missing bindings (buf6=%d tex=0x%x smp=0x%x)\n",
                    key_str, f_buf6 ? 1 : 0, f_tex_mask, f_smp_mask);
            return false;
        }
    } else if (key.fs == Q2M_FS_CLEAR) {
        if (!f_buf6 || f_buf6_size != Q2M_EXPECTED_CLEAR_SIZE) {
            fprintf(stderr, "FAIL [%s]: clear fragment buffer(6) present=%d size=%lu want %u\n",
                    key_str, f_buf6 ? 1 : 0, (unsigned long)f_buf6_size, Q2M_EXPECTED_CLEAR_SIZE);
            return false;
        }
    }

    return true;
}

static void check_one_key(q2m_pso_key_t key, void *raw_ctx)
{
    check_ctx_t *ctx = (check_ctx_t *)raw_ctx;

    @autoreleasepool {
        char key_str[160];
        q2m_pso_key_format(key, key_str, sizeof(key_str));

        const char *vs_name = q2m_vs_entry_name((q2m_vs_t)key.vs);
        const char *fs_name = q2m_fs_entry_name((q2m_fs_t)key.fs);
        if (!vs_name) {
            fprintf(stderr, "FAIL [%s]: unknown vs=%u\n", key_str, (unsigned)key.vs);
            ctx->pso_fail++;
            return;
        }

        bool vs_fc = q2m_vs_uses_fc((q2m_vs_t)key.vs);
        id<MTLFunction> vs = get_specialized_fn(ctx, 0, (int)key.vs, vs_name, vs_fc, key.fc);
        if (!vs) {
            ctx->pso_fail++;
            return;
        }

        id<MTLFunction> fs = nil;
        if (fs_name) {
            bool fs_fc = q2m_fs_uses_fc((q2m_fs_t)key.fs);
            fs = get_specialized_fn(ctx, 1, (int)key.fs, fs_name, fs_fc, key.fc);
            if (!fs) {
                ctx->pso_fail++;
                return;
            }
        }

        MTLRenderPipelineDescriptor *desc = q2m_build_pso_descriptor(key, vs, fs, MTLPixelFormatBGRA8Unorm,
                                                                      MTLPixelFormatDepth32Float_Stencil8);

        NSError *error = nil;
        MTLRenderPipelineReflection *refl = nil;
        MTLPipelineOption opts = MTLPipelineOptionBindingInfo | MTLPipelineOptionBufferTypeInfo;
        id<MTLRenderPipelineState> pso = [ctx->device newRenderPipelineStateWithDescriptor:desc
                                                                                   options:opts
                                                                                reflection:&refl
                                                                                     error:&error];
        if (!pso) {
            fprintf(stderr, "FAIL [%s]: PSO (%s + %s): %s\n",
                    key_str, vs_name, fs_name ? fs_name : "nil",
                    error ? error.localizedDescription.UTF8String : "nil");
            ctx->pso_fail++;
            return;
        }

        if (!check_reflection(ctx, key, refl, key_str)) {
            ctx->pso_fail++;
            return;
        }

        int vi = find_expected_fn(vs_name);
        if (vi >= 0)
            ctx->exercised[vi] = true;
        if (fs_name) {
            int fi = find_expected_fn(fs_name);
            if (fi >= 0)
                ctx->exercised[fi] = true;
        }

        ctx->pso_ok++;
    }
}

static int verify_library_functions(check_ctx_t *ctx)
{
    int errors = 0;
    NSArray<NSString *> *lib_names = [ctx->library functionNames];
    NSSet<NSString *> *lib_set = [NSSet setWithArray:lib_names];

    if ((int)lib_names.count != Q2M_EXPECTED_FN_COUNT) {
        fprintf(stderr, "FAIL: metallib has %lu functions, expected %d\n",
                (unsigned long)lib_names.count, Q2M_EXPECTED_FN_COUNT);
        errors++;
    }

    MTLFunctionConstantValues *zero_fcs = q2m_make_fc_values(0u);
    NSMutableSet<NSString *> *expected_set = [NSMutableSet setWithCapacity:Q2M_EXPECTED_FN_COUNT];

    for (int i = 0; i < Q2M_EXPECTED_FN_COUNT; i++) {
        const expected_fn_t *ef = &k_expected_fns[i];
        NSString *ns_name = @(ef->name);
        [expected_set addObject:ns_name];

        if (![lib_set containsObject:ns_name]) {
            fprintf(stderr, "FAIL: missing function '%s' in metallib\n", ef->name);
            errors++;
            continue;
        }

        NSError *error = nil;
        id<MTLFunction> fn = ef->uses_fc
            ? [ctx->library newFunctionWithName:ns_name constantValues:zero_fcs error:&error]
            : [ctx->library newFunctionWithName:ns_name];
        if (!fn) {
            fprintf(stderr, "FAIL: load function '%s': %s\n",
                    ef->name, error ? error.localizedDescription.UTF8String : "nil");
            errors++;
            continue;
        }

        if (fn.functionType != ef->type) {
            fprintf(stderr, "FAIL: function '%s' has type %lu, expected %lu\n",
                    ef->name, (unsigned long)fn.functionType, (unsigned long)ef->type);
            errors++;
        }
    }

    for (NSString *name in lib_names) {
        if (![expected_set containsObject:name]) {
            fprintf(stderr, "FAIL: unexpected extra function '%s' in metallib\n", name.UTF8String);
            errors++;
        }
    }

    return errors;
}

int main(int argc, char **argv)
{
    @autoreleasepool {
        if (argc < 2 || !argv[1][0]) {
            fprintf(stderr, "usage: q2mshadercheck <path/to/q2pro.metallib>\n");
            return 2;
        }

        NSString *path = [NSString stringWithUTF8String:argv[1]];
        NSURL *url = [NSURL fileURLWithPath:path];

        NSData *raw = [NSData dataWithContentsOfURL:url];
        if (!raw || raw.length < 4) {
            fprintf(stderr, "q2mshadercheck: cannot read metallib at %s\n", argv[1]);
            return 1;
        }
        if (memcmp(raw.bytes, "MTLB", 4) != 0) {
            fprintf(stderr, "q2mshadercheck: %s does not start with MTLB header\n", argv[1]);
            return 1;
        }

        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        if (!device) {
            fprintf(stderr, "q2mshadercheck: MTLCreateSystemDefaultDevice returned nil\n");
            return 1;
        }

        NSError *error = nil;
        id<MTLLibrary> library = [device newLibraryWithURL:url error:&error];
        if (!library) {
            fprintf(stderr, "q2mshadercheck: failed to load %s on %s: %s\n",
                    argv[1], device.name.UTF8String,
                    error ? error.localizedDescription.UTF8String : "nil");
            return 1;
        }

        if (![device supportsFamily:MTLGPUFamilyApple1]) {
            fprintf(stderr, "q2mshadercheck: device %s lacks MTLGPUFamilyApple1 (required for tile gamma)\n",
                    device.name.UTF8String);
            return 1;
        }
        if (![device supportsTextureSampleCount:4]) {
            fprintf(stderr, "q2mshadercheck: device %s lacks 4x MSAA support\n",
                    device.name.UTF8String);
            return 1;
        }

        NSMutableDictionary<NSNumber *, id<MTLFunction>> *fn_cache = [NSMutableDictionary dictionary];
        check_ctx_t ctx = {
            .device   = device,
            .library  = library,
            .fn_cache = fn_cache,
        };

        if (verify_library_functions(&ctx) > 0)
            return 1;

        const uint8_t sample_counts[2] = { 1, 4 };
        for (int si = 0; si < 2; si++) {
            q2m_variant_cfg_t cfg = {
                .fog = true,
                .bloom = true,
                .samples = sample_counts[si],
            };
            q2m_variants_enumerate(&cfg, check_one_key, &ctx);
        }

        int covered = 0;
        for (int i = 0; i < Q2M_EXPECTED_FN_COUNT; i++) {
            if (ctx.exercised[i]) {
                covered++;
            } else {
                fprintf(stderr, "FAIL: function '%s' was never exercised\n", k_expected_fns[i].name);
            }
        }

        int total_pso = ctx.pso_ok + ctx.pso_fail;
        if (ctx.pso_fail > 0 || covered < Q2M_EXPECTED_FN_COUNT) {
            fprintf(stderr, "q2mshadercheck: FAILED functions %d/%d pso %d/%d (failed=%d) on %s\n",
                    covered, Q2M_EXPECTED_FN_COUNT, ctx.pso_ok, total_pso, ctx.pso_fail,
                    device.name.UTF8String);
            return 1;
        }

        printf("q2mshadercheck: device=%s msaa4=yes apple1=yes uniform_checks=%d metallib=%lu\n",
               device.name.UTF8String,
               ctx.buf4_checked,
               (unsigned long)raw.length);
        printf("q2mshadercheck: functions %d/%d pso %d/%d ok\n",
               covered, Q2M_EXPECTED_FN_COUNT, ctx.pso_ok, total_pso);
        return 0;
    }
}
