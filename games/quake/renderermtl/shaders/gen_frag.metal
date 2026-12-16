#include "mtl_common.h"

#ifdef USE_TX2
#define USE_TX1
#endif

#ifdef USE_CL2
#define USE_CL1
#endif

struct GenFragIn {
    float4 position [[position]];
#if !defined(USE_CLX_IDENT) && !defined(USE_FIXED_COLOR) && !defined(USE_ENT_COLOR)
    float4 frag_color0 [[user(loc0)]];
#endif
#if !defined(USE_CLX_IDENT)
#ifdef USE_CL1
    float4 frag_color1 [[user(loc5)]];
#endif
#ifdef USE_CL2
    float4 frag_color2 [[user(loc6)]];
#endif
#endif
    float2 frag_tex_coord0 [[user(loc1), centroid_perspective]];
#ifdef USE_TX1
    float2 frag_tex_coord1 [[user(loc2), centroid_perspective]];
#endif
#ifdef USE_TX2
    float2 frag_tex_coord2 [[user(loc3), centroid_perspective]];
#endif
#ifdef USE_FOG
    float2 fog_tex_coord [[user(loc4)]];
#endif
};

#ifdef USE_DF
struct GenDepthFragOut {
    float depth [[depth(less)]];
};
#endif

#ifdef USE_ATEST
MTL_FC_DECL(int, alpha_test_func, 0);
MTL_FC_DECL(float, alpha_test_value, 1);
#ifdef USE_DF
MTL_FC_DECL(float, depth_fragment, 2);
#endif
#endif

#if defined(USE_TX1) || defined(USE_TX2)
MTL_FC_DECL(int, tex_mode, 6);
#endif
MTL_FC_DECL(int, discard_mode, 7);

#ifdef USE_FIXED_COLOR
MTL_FC_DECL(float, identity_color, 8);
MTL_FC_DECL(float, identity_alpha, 9);
#endif

#ifdef USE_FOG
MTL_FC_DECL(int, acff, 10);
#endif

#ifdef USE_DF
fragment GenDepthFragOut MTL_ENTRY(
#else
fragment float4 MTL_ENTRY(
#endif
    GenFragIn in [[stage_in]],
#if defined(USE_FOG) || defined(USE_ENT_COLOR)
    constant MtlUniform &ubo [[buffer(0)]],
#endif
    texture2d<float> texture0 [[texture(0)]],
    sampler sampler0 [[sampler(0)]]
#ifdef USE_TX1
    , texture2d<float> texture1 [[texture(1)]],
    sampler sampler1 [[sampler(1)]]
#endif
#ifdef USE_TX2
    , texture2d<float> texture2 [[texture(2)]],
    sampler sampler2 [[sampler(2)]]
#endif
#ifdef USE_FOG
    , texture2d<float> fog_texture [[texture(3)]],
    sampler fog_sampler [[sampler(3)]]
#endif
)
{
#ifdef USE_FOG
    float4 fog = fog_texture.sample(fog_sampler, in.fog_tex_coord);
#endif

#if defined(USE_CLX_IDENT)
    float4 color0 = texture0.sample(sampler0, in.frag_tex_coord0);
#elif defined(USE_FIXED_COLOR)
    const float id_rgb = MTL_FC_VAL(identity_color, 1.0f);
    const float id_a = MTL_FC_VAL(identity_alpha, 1.0f);
    const float4 frag_color = float4(id_rgb, id_rgb, id_rgb, id_a);
    float4 color0 = texture0.sample(sampler0, in.frag_tex_coord0) * frag_color;
#elif defined(USE_ENT_COLOR)
    float4 color0 = texture0.sample(sampler0, in.frag_tex_coord0) * ubo.ent_color0;
#else
    float4 color0 = texture0.sample(sampler0, in.frag_tex_coord0) * in.frag_color0;
#endif

    float4 base;

#if defined(USE_TX2)
    const int mode = MTL_FC_VAL(tex_mode, 0);
#ifdef USE_CL2
#if defined(USE_CLX_IDENT)
    float4 color1 = texture1.sample(sampler1, in.frag_tex_coord1);
    float4 color2 = texture2.sample(sampler2, in.frag_tex_coord2);
#elif defined(USE_FIXED_COLOR)
    float4 color1 = texture1.sample(sampler1, in.frag_tex_coord1) * frag_color;
    float4 color2 = texture2.sample(sampler2, in.frag_tex_coord2) * frag_color;
#elif defined(USE_ENT_COLOR)
    float4 color1 = texture1.sample(sampler1, in.frag_tex_coord1) * ubo.ent_color1;
    float4 color2 = texture2.sample(sampler2, in.frag_tex_coord2) * ubo.ent_color2;
#else
    float4 color1 = texture1.sample(sampler1, in.frag_tex_coord1) * in.frag_color1;
    float4 color2 = texture2.sample(sampler2, in.frag_tex_coord2) * in.frag_color2;
#endif
    if (mode == 1 || mode == 2) {
        base = float4(color0.rgb + color1.rgb + color2.rgb, color0.a * color1.a * color2.a);
    } else if (mode == 3) {
        color0 *= color0.a;
        color1 *= color1.a;
        color2 *= color2.a;
        base = float4(color0.rgb + color1.rgb + color2.rgb, color0.a * color1.a * color2.a);
    } else if (mode == 4) {
        color0 *= (1.0f - color0.a);
        color1 *= (1.0f - color1.a);
        color2 *= (1.0f - color2.a);
        base = float4(color0.rgb + color1.rgb + color2.rgb, color0.a * color1.a * color2.a);
    } else if (mode == 5) {
        base = mix(mix(color0, color1, float4(color1.a)), color2, float4(color2.a));
    } else if (mode == 6) {
        base = mix(color2, mix(color1, color0, float4(color1.a)), float4(color2.a));
    } else if (mode == 7) {
        base = (color2 + color2.a) * (color1 + color1.a) * color0;
    } else {
        base = color0 * color1 * color2;
    }
#else
    if (mode == 1) {
        float4 color1 = texture1.sample(sampler1, in.frag_tex_coord1);
        float4 color2 = texture2.sample(sampler2, in.frag_tex_coord2);
        base = float4(color0.rgb + color1.rgb + color2.rgb, color0.a * color1.a * color2.a);
    } else if (mode == 2) {
#if defined(USE_CLX_IDENT)
        float4 color1 = texture1.sample(sampler1, in.frag_tex_coord1);
        float4 color2 = texture2.sample(sampler2, in.frag_tex_coord2);
#elif defined(USE_FIXED_COLOR)
        float4 color1 = texture1.sample(sampler1, in.frag_tex_coord1) * frag_color;
        float4 color2 = texture2.sample(sampler2, in.frag_tex_coord2) * frag_color;
#elif defined(USE_ENT_COLOR)
        float4 color1 = texture1.sample(sampler1, in.frag_tex_coord1) * ubo.ent_color1;
        float4 color2 = texture2.sample(sampler2, in.frag_tex_coord2) * ubo.ent_color2;
#else
        float4 color1 = texture1.sample(sampler1, in.frag_tex_coord1) * in.frag_color0;
        float4 color2 = texture2.sample(sampler2, in.frag_tex_coord2) * in.frag_color0;
#endif
        base = float4(color0.rgb + color1.rgb + color2.rgb, color0.a * color1.a * color2.a);
    } else {
        float4 color1 = texture1.sample(sampler1, in.frag_tex_coord1);
        float4 color2 = texture2.sample(sampler2, in.frag_tex_coord2);
        base = color0 * color1 * color2;
    }
#endif
#elif defined(USE_TX1)
    const int mode = MTL_FC_VAL(tex_mode, 0);
#ifdef USE_CL1
#if defined(USE_CLX_IDENT)
    float4 color1 = texture1.sample(sampler1, in.frag_tex_coord1);
#elif defined(USE_FIXED_COLOR)
    float4 color1 = texture1.sample(sampler1, in.frag_tex_coord1) * frag_color;
#elif defined(USE_ENT_COLOR)
    float4 color1 = texture1.sample(sampler1, in.frag_tex_coord1) * ubo.ent_color1;
#else
    float4 color1 = texture1.sample(sampler1, in.frag_tex_coord1) * in.frag_color1;
#endif
    if (mode == 1 || mode == 2) {
        base = float4(color0.rgb + color1.rgb, color0.a * color1.a);
    } else if (mode == 3) {
        color0 *= color0.a;
        color1 *= color1.a;
        base = float4(color0.rgb + color1.rgb, color0.a * color1.a);
    } else if (mode == 4) {
        color0 *= (1.0f - color0.a);
        color1 *= (1.0f - color1.a);
        base = float4(color0.rgb + color1.rgb, color0.a * color1.a);
    } else if (mode == 5) {
        base = mix(color0, color1, float4(color1.a));
    } else if (mode == 6) {
        base = mix(color1, color0, float4(color1.a));
    } else if (mode == 7) {
        base = (color1 + color1.a) * color0;
    } else {
        base = color0 * color1;
    }
#else
    if (mode == 1) {
        float4 color1 = texture1.sample(sampler1, in.frag_tex_coord1);
        base = float4(color0.rgb + color1.rgb, color0.a * color1.a);
    } else if (mode == 2) {
#if defined(USE_CLX_IDENT)
        float4 color1 = texture1.sample(sampler1, in.frag_tex_coord1);
#elif defined(USE_FIXED_COLOR)
        float4 color1 = texture1.sample(sampler1, in.frag_tex_coord1) * frag_color;
#elif defined(USE_ENT_COLOR)
        float4 color1 = texture1.sample(sampler1, in.frag_tex_coord1) * ubo.ent_color1;
#else
        float4 color1 = texture1.sample(sampler1, in.frag_tex_coord1) * in.frag_color0;
#endif
        base = float4(color0.rgb + color1.rgb, color0.a * color1.a);
    } else {
#if defined(USE_FIXED_COLOR)
        float4 color1 = texture1.sample(sampler1, in.frag_tex_coord1) * frag_color;
#elif defined(USE_ENT_COLOR)
        float4 color1 = texture1.sample(sampler1, in.frag_tex_coord1) * ubo.ent_color1;
#else
        float4 color1 = texture1.sample(sampler1, in.frag_tex_coord1);
#endif
        base = color0 * color1;
    }
#endif
#endif

#ifdef USE_ATEST
    const int at_func = MTL_FC_VAL(alpha_test_func, 0);
    const float at_val = MTL_FC_VAL(alpha_test_value, 0.0f);
    if (at_func == 1) {
        if (color0.a == at_val) {
            discard_fragment();
        }
    } else if (at_func == 2) {
        if (color0.a >= at_val) {
            discard_fragment();
        }
    } else if (at_func == 3) {
        if (color0.a < at_val) {
            discard_fragment();
        }
    }
#endif

#if !defined(USE_TX1) && !defined(USE_TX2)
    base = color0;
#endif

#ifdef USE_FOG
    const int fog_acff = MTL_FC_VAL(acff, 0);
    if (fog_acff == 1) {
        base.rgb = base.rgb * (1.0f - fog.w);
    } else if (fog_acff == 2) {
        base = base * (1.0f - fog.w);
    } else if (fog_acff == 3) {
        base.a = base.a * (1.0f - fog.w);
    } else {
        base = mix(base, fog * ubo.fogColor, float4(fog.a));
    }
#endif

    const int d_mode = MTL_FC_VAL(discard_mode, 0);
    if (d_mode == 1) {
        if (base.a == 0.0f) {
            discard_fragment();
        }
    } else if (d_mode == 2) {
        if (dot(base.rgb, base.rgb) == 0.0f) {
            discard_fragment();
        }
    }

#ifdef USE_DF
    const float df_thresh = MTL_FC_VAL(depth_fragment, 0.85f);
    if (base.a < df_thresh) {
        discard_fragment();
    }
    GenDepthFragOut out;
    out.depth = in.position.z;
    return out;
#else
    return base;
#endif
}
