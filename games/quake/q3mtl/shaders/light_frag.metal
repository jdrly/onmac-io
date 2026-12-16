#include "mtl_common.h"

static inline float mtl_correct_alpha(texture2d<float> tex, float threshold, float alpha, float2 tc) {
    float2 ts = float2(float(tex.get_width(0)), float(tex.get_height(0)));
    float dx = max(abs(dfdx(tc.x * ts.x)), 0.001f);
    float dy = max(abs(dfdy(tc.y * ts.y)), 0.001f);
    float dxy = max(dx, dy);
    float scale = max(1.0f / dxy, 1.0f);
    return threshold + (alpha - threshold) * scale;
}

struct LightFragIn {
    float4 position       [[position]];
    float2 frag_tex_coord [[user(loc0), centroid_perspective]];
    float3 N              [[user(loc1)]];
    float4 L              [[user(loc2)]];
    float4 V              [[user(loc3)]];
#ifdef USE_FOG
    float2 fog_tex_coord  [[user(loc4)]];
#endif
};

MTL_FC_DECL(int, alpha_test_func, 0);
MTL_FC_DECL(float, alpha_test_value, 1);
MTL_FC_DECL(int, alpha_to_coverage, 3);
MTL_FC_DECL(int, abs_light, 5);

fragment float4 MTL_ENTRY(
    LightFragIn in [[stage_in]],
    constant MtlUniform &ubo [[buffer(0)]],
    texture2d<float> texture0 [[texture(0)]],
    sampler sampler0 [[sampler(0)]]
#ifdef USE_FOG
    , texture2d<float> fog_texture [[texture(1)]],
    sampler fog_sampler [[sampler(1)]]
#endif
)
{
#ifdef USE_FOG
    float4 fog = fog_texture.sample(fog_sampler, in.fog_tex_coord);
#endif
    float4 base = texture0.sample(sampler0, in.frag_tex_coord);

    const int at_func = MTL_FC_VAL(alpha_test_func, 0);
    const float at_val = MTL_FC_VAL(alpha_test_value, 0.0f);
    const int a2c = MTL_FC_VAL(alpha_to_coverage, 0);

    if (a2c != 0) {
        if (at_func == 1) {
            base.a = base.a > 0.0f ? 1.0f : 0.0f;
        } else if (at_func == 2) {
            base.a = mtl_correct_alpha(texture0, at_val, 1.0f - base.a, in.frag_tex_coord);
        } else if (at_func == 3) {
            base.a = mtl_correct_alpha(texture0, at_val, base.a, in.frag_tex_coord);
        }
    } else if (at_func == 1) {
        if (base.a == at_val) {
            discard_fragment();
        }
    } else if (at_func == 2) {
        if (base.a >= at_val) {
            discard_fragment();
        }
    } else if (at_func == 3) {
        if (base.a < at_val) {
            discard_fragment();
        }
    }

    float4 lightColorRadius = ubo.lightColor;

#ifdef USE_LINE
    float scale = clamp(dot(-in.L.xyz, ubo.lightVector.xyz) * ubo.lightVector.w, 0.0f, 1.0f);
    float4 LL = ubo.lightVector * scale + in.L;

    float3 nL = normalize(LL.xyz);
    float3 nV = normalize(in.V.xyz);

    float intensFactor = 1.0f - (dot(LL.xyz, LL.xyz) * lightColorRadius.w);
#else
    float3 nL = normalize(in.L.xyz);
    float3 nV = normalize(in.V.xyz);

    float intensFactor = 1.0f - dot(in.L.xyz, in.L.xyz) * lightColorRadius.w;
#endif

    if (intensFactor <= 0.0f) {
        discard_fragment();
    }
    float3 intens = lightColorRadius.rgb * intensFactor;

#ifdef USE_FOG
    base.xyz = base.xyz * (1.0f - fog.a);
#endif

    float diffuse = dot(in.N, nL);
    float specFactor = dot(in.N, normalize(nL + nV));

    const int use_abs = MTL_FC_VAL(abs_light, 0);
    if (use_abs != 0) {
        if (diffuse * dot(in.N, nV) <= 0.0f) {
            discard_fragment();
        }

        diffuse = abs(diffuse);
        specFactor = abs(specFactor);
    }

    float4 spec = float4(pow(max(specFactor, 0.0f), 10.0f) * 0.25f) * base * 0.8f;

    return (base * float4(diffuse) + spec) * float4(intens, 1.0f);
}
