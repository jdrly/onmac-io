/*
Copyright (C) 2018 Andrey Nazarov
Copyright (C) 2026 QL on Mac contributors

This program is free software; you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation; either version 2 of the License, or
(at your option) any later version.
*/

#include "q2m_common.h"

static inline float q2m_shadedot(float3 normal, float3 shadedir)
{
    float d = dot(normal, shadedir);
    if (d < 0.0f)
        d *= 0.3f;
    return d + 1.0f;
}

static inline float3 q2m_get_normal(int norm)
{
    constexpr float scale = 3.14159265358979323846f * (2.0f / 255.0f);
    uint u = as_type<uint>(norm);
    float lat = float(u & 255u) * scale;
    float lng = float((u >> 8u) & 255u) * scale;
    return float3(sin(lat) * cos(lng), sin(lat) * sin(lng), cos(lat));
}

static inline float3 q2m_rotate_joint(float3 v, Q2MJoint j)
{
    return float3(dot(v, j.axis[0].xyz), dot(v, j.axis[1].xyz), dot(v, j.axis[2].xyz));
}

static inline float4 q2m_blur_box(texture2d<float> src, sampler smp, float2 tc, float2 dir)
{
    constexpr float o = 0.25f;
    float4 result = float4(0.0f);
    result += src.sample(smp, tc + float2(-o, -o) * dir) * 0.25f;
    result += src.sample(smp, tc + float2(-o,  o) * dir) * 0.25f;
    result += src.sample(smp, tc + float2( o, -o) * dir) * 0.25f;
    result += src.sample(smp, tc + float2( o,  o) * dir) * 0.25f;
    return result;
}

static inline float4 q2m_blur_gauss(texture2d<float> src, sampler smp, float2 tc, float2 dir,
                                    constant Q2MBlurParams &blur)
{
    if (blur.n <= 0)
        return src.sample(smp, tc);

    float4 result = src.sample(smp, tc) * blur.w[0];
    int n = min(blur.n, 51);
    for (int i = 1; i < n; i++) {
        float2 delta = dir * blur.off[i];
        result += (src.sample(smp, tc + delta) + src.sample(smp, tc - delta)) * blur.w[i];
    }
    return result;
}

vertex Q2MVaryings q2m_vs_generic(
    Q2MGenericIn in [[stage_in]],
    constant Q2MUniforms &u [[buffer(4)]])
{
    Q2MVaryings out;

    if (fc_classic_sky) {
        out.v_dir = (u.m_sky[1] * in.a_pos).xyz;
    } else if (fc_default_sky) {
        out.v_dir = (u.m_sky[0] * in.a_pos).xyz;
    } else if (fc_scroll) {
        out.v_tc = in.a_tc + u.scroll;
    } else {
        out.v_tc = in.a_tc;
    }

    if (fc_lightmap)
        out.v_lmtc = in.a_lmtc;

    if (q2m_has_color)
        out.v_color = in.a_color;

    if (fc_fog_height)
        out.v_world_pos = (u.m_model * in.a_pos).xyz;

    float4 clip = u.m_vp * in.a_pos;
    out.position = clip;
    if (q2m_has_depth)
        out.clip_w = clip.w;

    return out;
}

vertex Q2MVaryings q2m_vs_md2(
    Q2MMd2In in [[stage_in]],
    constant Q2MUniforms &u [[buffer(4)]])
{
    Q2MVaryings out;

    if (q2m_has_tc)
        out.v_tc = in.a_tc;

    float3 pos;
    float4 color = u.mesh.color;

    if (fc_mesh_lerp) {
        pos = float3(in.a_old_pos.xyz) * u.mesh.oldscale.xyz
            + float3(in.a_new_pos.xyz) * u.mesh.newscale.xyz
            + u.mesh.translate.xyz;

        if (fc_mesh_shell || fc_mesh_shade) {
            float3 old_norm = q2m_get_normal(int(in.a_old_pos.w));
            float3 new_norm = q2m_get_normal(int(in.a_new_pos.w));

            if (fc_mesh_shell)
                pos += normalize(old_norm * u.mesh.backlerp + new_norm * u.mesh.frontlerp) * u.mesh.shellscale;

            if (fc_mesh_shade) {
                float shade = q2m_shadedot(old_norm, u.mesh.shadedir.xyz) * u.mesh.backlerp
                            + q2m_shadedot(new_norm, u.mesh.shadedir.xyz) * u.mesh.frontlerp;
                color = float4(u.mesh.color.rgb * shade, u.mesh.color.a);
            }
        }
    } else {
        pos = float3(in.a_new_pos.xyz) * u.mesh.newscale.xyz + u.mesh.translate.xyz;

        if (fc_mesh_shell || fc_mesh_shade) {
            float3 norm = q2m_get_normal(int(in.a_new_pos.w));

            if (fc_mesh_shell)
                pos += norm * u.mesh.shellscale;

            if (fc_mesh_shade)
                color = float4(u.mesh.color.rgb * q2m_shadedot(norm, u.mesh.shadedir.xyz), u.mesh.color.a);
        }
    }

    if (q2m_has_color)
        out.v_color = color;
    if (q2m_has_color && fc_mesh_shade && u.mesh.pad_0.w != 0.0f)
        out.v_color.g = pos.z;

    if (fc_fog_height)
        out.v_world_pos = (u.m_model * float4(pos, 1.0f)).xyz;

    float4 clip = u.m_vp * float4(pos, 1.0f);
    out.position = clip;
    if (q2m_has_depth)
        out.clip_w = clip.w;

    return out;
}

vertex Q2MVaryings q2m_vs_md5(
    Q2MMd5In in [[stage_in]],
    constant Q2MUniforms &u [[buffer(4)]],
    const device Q2MJoint *u_joints [[buffer(5)]],
    const device float4 *b_weights [[buffer(6)]],
    const device uint *b_jointnums [[buffer(7)]])
{
    Q2MVaryings out;

    float3 out_pos = float3(0.0f);
    float3 out_norm = float3(0.0f);

    uint start = in.a_vert.x;
    uint count = in.a_vert.y;

    for (uint i = start; i < start + count; i++) {
        uint jointnum = (b_jointnums[i / 4u] >> ((i & 3u) * 8u)) & 255u;
        float4 weight = b_weights[i];
        Q2MJoint joint = u_joints[jointnum];

        float3 wv = joint.pos.xyz + q2m_rotate_joint(weight.xyz, joint) * joint.pos.w;
        out_pos += wv * weight.w;
        out_norm += q2m_rotate_joint(in.a_norm, joint) * weight.w;
    }

    if (q2m_has_tc)
        out.v_tc = in.a_tc;

    if (q2m_has_color) {
        if (fc_mesh_shade)
            out.v_color = float4(u.mesh.color.rgb * q2m_shadedot(out_norm, u.mesh.shadedir.xyz), u.mesh.color.a);
        else
            out.v_color = u.mesh.color;
        if (fc_mesh_shade && u.mesh.pad_0.w != 0.0f)
            out.v_color.g = out_pos.z;
    }

    if (fc_mesh_shell)
        out_pos += out_norm * u.mesh.shellscale;

    if (fc_fog_height)
        out.v_world_pos = (u.m_model * float4(out_pos, 1.0f)).xyz;

    float4 clip = u.m_vp * float4(out_pos, 1.0f);
    out.position = clip;
    if (q2m_has_depth)
        out.clip_w = clip.w;

    return out;
}

fragment Q2MFragOut q2m_fs_main(
    Q2MVaryings in [[stage_in]],
    constant Q2MUniforms &u [[buffer(4)]],
    constant Q2MBlurParams &u_blur [[buffer(5)]],
    texture2d<float> u_texture [[texture(0)]],
    sampler s_texture [[sampler(0)]],
    texture2d<float> u_lightmap [[texture(1)]],
    sampler s_lightmap [[sampler(1)]],
    texture2d<float> u_glowmap [[texture(2)]],
    sampler s_glowmap [[sampler(2)]],
    texturecube<float> u_skycube [[texture(3)]],
    sampler s_skycube [[sampler(3)]])
{
    float2 tc = float2(0.0f);
    float4 diffuse;

    if (fc_classic_sky) {
        float len = length(in.v_dir);
        float2 dir = in.v_dir.xy * (3.0f / len);
        float2 tc1 = dir + float2(u.time * 0.0625f);
        float2 tc2 = dir + float2(u.time * 0.1250f);
        float4 solid = u_texture.sample(s_texture, tc1);
        float4 alpha = u_lightmap.sample(s_lightmap, tc2);
        diffuse = float4((solid.rgb - alpha.rgb * 0.25f) * 0.65f, 1.0f);
    } else if (fc_default_sky) {
        diffuse = u_skycube.sample(s_skycube, in.v_dir);
    } else {
        tc = in.v_tc;

        if (fc_warp)
            tc += u.w_amp * sin(tc.yx * u.w_phase + u.time);

        if (fc_blur_gauss)
            diffuse = q2m_blur_gauss(u_texture, s_texture, tc, u.fog_color.xy, u_blur);
        else if (fc_blur_box)
            diffuse = q2m_blur_box(u_texture, s_texture, tc, u.fog_color.xy);
        else
            diffuse = u_texture.sample(s_texture, tc);
    }

    if (fc_alphatest) {
        if (diffuse.a <= 0.666f)
            discard_fragment();
    }

    float4 bloom = float4(0.0f);

    if (fc_lightmap) {
        float4 lightmap = u_lightmap.sample(s_lightmap, in.v_lmtc);

        if (fc_glowmap) {
            float4 glowmap = u_glowmap.sample(s_glowmap, tc);
            lightmap.rgb = mix(lightmap.rgb, float3(1.0f), glowmap.a);

            if (fc_bloom_gen) {
                bloom.rgb = diffuse.rgb * glowmap.a;
                if (fc_intensity)
                    bloom.rgb *= u.intensity;
            }
        }

        diffuse.rgb *= (lightmap.rgb + u.add) * u.modulate;
    }

    bool bright = fc_mesh_shade && q2m_has_color && u.mesh.pad_0.w != 0.0f;
    if (bright && q2m_has_color) {
        float z = in.v_color.g;
        float4 zones = u.mesh.pad_0;
        uint rgb = uint(z > 17.0f ? zones.x : z < -2.0f ? zones.z : zones.y);
        float3 tint = float3(uint3(rgb >> 16, rgb >> 8, rgb) & 255u) / 255.0f;
        float light = saturate(in.v_color.r - 1.0f);
        float luma = dot(diffuse.rgb, float3(0.299f, 0.587f, 0.114f));
        float shade = zones.w == 1.0f ? mix(0.45f, 1.0f, sqrt(luma)) * mix(0.60f, 1.0f, light)
                                          : mix(0.85f, 1.0f, light);
        diffuse = float4(tint * shade, 1.0f);
    } else if (fc_intensity)
        diffuse.rgb *= u.intensity;

    if (fc_default_flare && q2m_has_color) {
        diffuse.rgb *= (diffuse.r + diffuse.g + diffuse.b) / 3.0f;
        diffuse.rgb *= in.v_color.a;
    }

    if (q2m_has_color && !bright)
        diffuse *= in.v_color;

    if (!fc_lightmap && fc_glowmap) {
        float4 glowmap = u_glowmap.sample(s_glowmap, tc);
        if (fc_intensity)
            diffuse.rgb += glowmap.rgb * u.intensity2;
        else
            diffuse.rgb += glowmap.rgb;

        if (fc_bloom_gen) {
            bloom.rgb = glowmap.rgb;
            if (fc_intensity)
                bloom.rgb *= u.intensity2;
        }
    }

    if (fc_bloom_gen) {
        if (fc_bloom_shell)
            bloom = diffuse;
        else
            bloom.a = diffuse.a;
    }

    float frag_depth = 0.0f;
    if (q2m_has_depth)
        frag_depth = in.position.z * in.clip_w;

    if (fc_fog_global) {
        float d = u.fog_color.a * frag_depth;
        float fog = 1.0f - exp(-(d * d));
        diffuse.rgb = mix(diffuse.rgb, u.fog_color.rgb, fog);
        if (fc_bloom_gen)
            bloom.rgb *= 1.0f - fog;
    }

    if (fc_fog_height) {
        float dir_z = normalize(in.v_world_pos - u.vieworg.xyz).z;
        float s = sign(dir_z);
        dir_z += 0.00001f * (1.0f - s * s);
        float eye = u.vieworg.z - u.heightfog_start.w;
        float pos = in.v_world_pos.z - u.heightfog_start.w;
        float density = (exp(-u.heightfog_falloff * eye) -
                         exp(-u.heightfog_falloff * pos)) / (u.heightfog_falloff * dir_z);
        float extinction = 1.0f - clamp(exp(-density), 0.0f, 1.0f);
        float fraction = clamp((pos - u.heightfog_start.w) / (u.heightfog_end.w - u.heightfog_start.w), 0.0f, 1.0f);
        float3 fog_color = mix(u.heightfog_start.rgb, u.heightfog_end.rgb, fraction) * extinction;
        float fog = (1.0f - exp(-(u.heightfog_density * frag_depth))) * extinction;
        diffuse.rgb = mix(diffuse.rgb, fog_color.rgb, fog);
        if (fc_bloom_gen)
            bloom.rgb *= 1.0f - fog;
    }

    if (fc_fog_sky)
        diffuse.rgb = mix(diffuse.rgb, u.fog_color.rgb, u.fog_sky_factor);

    if (fc_bloom_out)
        diffuse.rgb += u_lightmap.sample(s_lightmap, tc).rgb;

    Q2MFragOut out;
    out.o_color = diffuse;
    if (fc_bloom_gen)
        out.o_bloom = bloom;
    return out;
}
