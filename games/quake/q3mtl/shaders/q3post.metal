#include "mtl_common.h"

struct PostVaryings {
    float4 position       [[position]];
    float2 frag_tex_coord [[user(loc0)]];
};

#ifdef MTL_SHADER_gamma_vert_spv
constant float2 kPostQuadPos[4] = {
    float2(-1.0f, -1.0f),
    float2(-1.0f,  1.0f),
    float2( 1.0f, -1.0f),
    float2( 1.0f,  1.0f)
};

constant float2 kPostQuadUV[4] = {
    float2(0.0f, 1.0f),
    float2(0.0f, 0.0f),
    float2(1.0f, 1.0f),
    float2(1.0f, 0.0f)
};

vertex PostVaryings MTL_ENTRY(uint vertex_id [[vertex_id]])
{
    PostVaryings out;
    out.position = float4(kPostQuadPos[vertex_id], 0.0f, 1.0f);
    out.frag_tex_coord = kPostQuadUV[vertex_id];
    return out;
}
#endif

#if defined(MTL_SHADER_gamma_frag_spv) || defined(MTL_SHADER_gamma_inplace_frag_spv)
constant float kBayerMatrix[64] = {
     0, 32,  8, 40,  2, 34, 10, 42,
    48, 16, 56, 24, 50, 18, 58, 26,
    12, 44,  4, 36, 14, 46,  6, 38,
    60, 28, 52, 20, 62, 30, 54, 22,
     3, 35, 11, 43,  1, 33,  9, 41,
    51, 19, 59, 27, 49, 17, 57, 25,
    15, 47,  7, 39, 13, 45,  5, 37,
    63, 31, 55, 23, 61, 29, 53, 21
};

static inline float mtl_bayer_threshold(float2 frag_xy) {
    constexpr int bayerSize = 8;
    int2 coordDenormalized = int2(frag_xy);
    int2 bayerCoord = coordDenormalized % int2(bayerSize);
    float bayerSample = kBayerMatrix[bayerCoord.x + bayerCoord.y * bayerSize];
    return (bayerSample + 0.5f) / float(bayerSize * bayerSize);
}

static inline float3 mtl_dither(float3 color, float2 frag_xy, int depth_r, int depth_g, int depth_b) {
    float3 depth = float3(float(depth_r), float(depth_g), float(depth_b));
    float3 cDenormalized = color * depth;
    float3 cLow = floor(cDenormalized);
    float3 cFractional = cDenormalized - cLow;
    float3 cDithered = cLow + step(mtl_bayer_threshold(frag_xy), cFractional);
    return cDithered / depth;
}

static inline float4 mtl_apply_gamma(
    float3 base, float2 frag_xy,
    float g, float ob, float gs,
    int dither_mode, int dr, int dg, int db)
{
    const float3 sRGB = float3(0.2126f, 0.7152f, 0.0722f);

    if (gs == 1.0f) {
        base = float3(dot(base, sRGB));
    } else if (gs != 0.0f) {
        float3 luma = float3(dot(base, sRGB));
        base = mix(base, luma, float3(gs));
    }

    float4 out_color;
    if (g != 1.0f) {
        out_color = float4(pow(max(base, float3(0.0f)), float3(g)) * ob, 1.0f);
    } else {
        out_color = float4(base * ob, 1.0f);
    }

    if (dither_mode == 1) {
        out_color.rgb = mtl_dither(out_color.rgb, frag_xy, dr, dg, db);
    }

    return out_color;
}
#endif

#ifdef MTL_SHADER_gamma_frag_spv
MTL_FC_DECL(float, gamma, 0);
MTL_FC_DECL(float, obScale, 1);
MTL_FC_DECL(float, greyscale, 2);
MTL_FC_DECL(int, ditherMode, 7);
MTL_FC_DECL(int, depth_r, 8);
MTL_FC_DECL(int, depth_g, 9);
MTL_FC_DECL(int, depth_b, 10);

fragment float4 MTL_ENTRY(
    PostVaryings in [[stage_in]],
    texture2d<float> texture0 [[texture(0)]],
    sampler sampler0 [[sampler(0)]])
{
    float3 base = texture0.sample(sampler0, in.frag_tex_coord).rgb;
    return mtl_apply_gamma(
        base, in.position.xy,
        MTL_FC_VAL(gamma, 1.0f),
        MTL_FC_VAL(obScale, 2.0f),
        MTL_FC_VAL(greyscale, 0.0f),
        MTL_FC_VAL(ditherMode, 0),
        MTL_FC_VAL(depth_r, 255),
        MTL_FC_VAL(depth_g, 255),
        MTL_FC_VAL(depth_b, 255));
}
#endif

#ifdef MTL_SHADER_gamma_inplace_frag_spv
MTL_FC_DECL(float, gamma, 0);
MTL_FC_DECL(float, obScale, 1);
MTL_FC_DECL(float, greyscale, 2);
MTL_FC_DECL(int, ditherMode, 7);
MTL_FC_DECL(int, depth_r, 8);
MTL_FC_DECL(int, depth_g, 9);
MTL_FC_DECL(int, depth_b, 10);

fragment float4 MTL_ENTRY(
    PostVaryings in [[stage_in]],
    float4 src [[color(0)]])
{
    return mtl_apply_gamma(
        src.rgb, in.position.xy,
        MTL_FC_VAL(gamma, 1.0f),
        MTL_FC_VAL(obScale, 2.0f),
        MTL_FC_VAL(greyscale, 0.0f),
        MTL_FC_VAL(ditherMode, 0),
        MTL_FC_VAL(depth_r, 255),
        MTL_FC_VAL(depth_g, 255),
        MTL_FC_VAL(depth_b, 255));
}
#endif

#ifdef MTL_SHADER_bloom_frag_spv
MTL_FC_DECL(float, threshold, 3);
MTL_FC_DECL(int, extract_mode, 5);
MTL_FC_DECL(int, base_modulate, 6);

fragment float4 MTL_ENTRY(
    PostVaryings in [[stage_in]],
    texture2d<float> texture0 [[texture(0)]],
    sampler sampler0 [[sampler(0)]])
{
    const float3 luma = float3(0.2126f, 0.7152f, 0.0722f);
    const float thresh = MTL_FC_VAL(threshold, 0.6f);
    const int ex_mode = MTL_FC_VAL(extract_mode, 0);
    const int b_mod = MTL_FC_VAL(base_modulate, 0);

    float3 base = texture0.sample(sampler0, in.frag_tex_coord).rgb;

    if (ex_mode == 1) {
        if ((base.r + base.g + base.b) * 0.33333333f >= thresh) {
            if (b_mod != 0) {
                if (b_mod == 1) {
                    base *= base;
                } else {
                    base *= dot(luma, base.rgb);
                }
            }
            return float4(base, 1.0f);
        }
        return float4(0.0f);
    } else if (ex_mode == 2) {
        const float v = dot(luma, base.rgb);
        if (v >= thresh) {
            if (b_mod != 0) {
                if (b_mod == 1) {
                    base *= base;
                } else {
                    base *= v;
                }
            }
            return float4(base, 1.0f);
        }
        return float4(0.0f);
    } else {
        if (base.r >= thresh || base.g >= thresh || base.b >= thresh) {
            if (b_mod != 0) {
                if (b_mod == 1) {
                    base *= base;
                } else {
                    base *= dot(luma, base.rgb);
                }
            }
            return float4(base, 1.0f);
        }
        return float4(0.0f);
    }
}
#endif

#ifdef MTL_SHADER_blur_frag_spv
MTL_FC_DECL(float, texoffset_x, 0);
MTL_FC_DECL(float, texoffset_y, 1);

fragment float4 MTL_ENTRY(
    PostVaryings in [[stage_in]],
    texture2d<float> texture0 [[texture(0)]],
    sampler sampler0 [[sampler(0)]])
{
    const float ox = MTL_FC_VAL(texoffset_x, 0.0f);
    const float oy = MTL_FC_VAL(texoffset_y, 0.0f);

    float2 tex_coord1 = in.frag_tex_coord + float2(ox, oy);
    float2 tex_coord2 = in.frag_tex_coord - float2(ox, oy);

    float3 base = texture0.sample(sampler0, in.frag_tex_coord).rgb * (6.0f / 16.0f)
        + texture0.sample(sampler0, tex_coord1).rgb * (5.0f / 16.0f)
        + texture0.sample(sampler0, tex_coord2).rgb * (5.0f / 16.0f);

    return float4(base, 1.0f);
}
#endif

#ifdef MTL_SHADER_blend_frag_spv
MTL_FC_DECL(float, factor, 4);

fragment float4 MTL_ENTRY(
    PostVaryings in [[stage_in]],
    texture2d<float> texture0 [[texture(0)]],
    sampler sampler0 [[sampler(0)]],
    texture2d<float> texture1 [[texture(1)]],
    sampler sampler1 [[sampler(1)]],
    texture2d<float> texture2 [[texture(2)]],
    sampler sampler2 [[sampler(2)]],
    texture2d<float> texture3 [[texture(3)]],
    sampler sampler3 [[sampler(3)]])
{
    const float f = MTL_FC_VAL(factor, 0.5f);
    float3 base = texture0.sample(sampler0, in.frag_tex_coord).rgb
        + texture1.sample(sampler1, in.frag_tex_coord).rgb
        + texture2.sample(sampler2, in.frag_tex_coord).rgb
        + texture3.sample(sampler3, in.frag_tex_coord).rgb;

    if (dot(base, base) == 0.0f) {
        discard_fragment();
    }

    return float4(base * f, 0.0f);
}
#endif
