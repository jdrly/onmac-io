/*
Copyright (C) 2026 QL on Mac contributors

This program is free software; you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation; either version 2 of the License, or
(at your option) any later version.
*/

#pragma once

#include <metal_stdlib>
using namespace metal;

#ifndef Q2M_UTIL_SHADER
constant bool fc_alphatest     [[function_constant(0)]];
constant bool fc_replace       [[function_constant(1)]];
constant bool fc_scroll        [[function_constant(2)]];
constant bool fc_lightmap      [[function_constant(3)]];
constant bool fc_warp          [[function_constant(4)]];
constant bool fc_intensity     [[function_constant(5)]];
constant bool fc_glowmap       [[function_constant(6)]];
constant bool fc_classic_sky   [[function_constant(7)]];
constant bool fc_default_sky   [[function_constant(8)]];
constant bool fc_default_flare [[function_constant(9)]];
constant bool fc_mesh_lerp     [[function_constant(10)]];
constant bool fc_mesh_shell    [[function_constant(11)]];
constant bool fc_mesh_shade    [[function_constant(12)]];
constant bool fc_fog_global    [[function_constant(13)]];
constant bool fc_fog_height    [[function_constant(14)]];
constant bool fc_fog_sky       [[function_constant(15)]];
constant bool fc_bloom_gen     [[function_constant(16)]];
constant bool fc_bloom_out     [[function_constant(17)]];
constant bool fc_bloom_shell   [[function_constant(18)]];
constant bool fc_blur_gauss    [[function_constant(19)]];
constant bool fc_blur_box      [[function_constant(20)]];

constant bool q2m_has_sky   = fc_classic_sky || fc_default_sky;
constant bool q2m_has_tc    = !q2m_has_sky;
constant bool q2m_has_color = !fc_replace;
constant bool q2m_has_depth = fc_fog_global || fc_fog_height;
#endif

struct Q2MMeshBlock {
    float4 oldscale;
    float4 newscale;
    float4 translate;
    float4 shadedir;
    float4 color;
    float4 pad_0;
    float  pad_1;
    float  pad_2;
    float  pad_3;
    uint   weight_ofs;
    uint   jointnum_ofs;
    float  shellscale;
    float  backlerp;
    float  frontlerp;
};

struct Q2MUniforms {
    float4x4 m_vp;
    float4x4 m_model;
    union {
        float4x4     m_sky[2];
        Q2MMeshBlock mesh;
    };
    float  time;
    float  modulate;
    float  add;
    float  intensity;
    float  intensity2;
    float  fog_sky_factor;
    float2 w_amp;
    float2 w_phase;
    float2 scroll;
    float4 fog_color;
    float4 heightfog_start;
    float4 heightfog_end;
    float  heightfog_density;
    float  heightfog_falloff;
    float2 pad_4;
    float4 vieworg;
};

static_assert(sizeof(Q2MMeshBlock) == 128, "Q2MMeshBlock must be 128 bytes");
static_assert(sizeof(Q2MUniforms) == 384, "Q2MUniforms must be 384 bytes");
static_assert(__builtin_offsetof(Q2MUniforms, m_vp) == 0, "m_vp offset");
static_assert(__builtin_offsetof(Q2MUniforms, m_model) == 64, "m_model offset");
static_assert(__builtin_offsetof(Q2MUniforms, m_sky) == 128, "m_sky offset");
static_assert(__builtin_offsetof(Q2MUniforms, mesh) == 128, "mesh offset");
static_assert(__builtin_offsetof(Q2MUniforms, time) == 256, "time offset");
static_assert(__builtin_offsetof(Q2MUniforms, modulate) == 260, "modulate offset");
static_assert(__builtin_offsetof(Q2MUniforms, add) == 264, "add offset");
static_assert(__builtin_offsetof(Q2MUniforms, intensity) == 268, "intensity offset");
static_assert(__builtin_offsetof(Q2MUniforms, intensity2) == 272, "intensity2 offset");
static_assert(__builtin_offsetof(Q2MUniforms, fog_sky_factor) == 276, "fog_sky_factor offset");
static_assert(__builtin_offsetof(Q2MUniforms, w_amp) == 280, "w_amp offset");
static_assert(__builtin_offsetof(Q2MUniforms, w_phase) == 288, "w_phase offset");
static_assert(__builtin_offsetof(Q2MUniforms, scroll) == 296, "scroll offset");
static_assert(__builtin_offsetof(Q2MUniforms, fog_color) == 304, "fog_color offset");
static_assert(__builtin_offsetof(Q2MUniforms, heightfog_start) == 320, "heightfog_start offset");
static_assert(__builtin_offsetof(Q2MUniforms, heightfog_end) == 336, "heightfog_end offset");
static_assert(__builtin_offsetof(Q2MUniforms, heightfog_density) == 352, "heightfog_density offset");
static_assert(__builtin_offsetof(Q2MUniforms, heightfog_falloff) == 356, "heightfog_falloff offset");
static_assert(__builtin_offsetof(Q2MUniforms, pad_4) == 360, "pad_4 offset");
static_assert(__builtin_offsetof(Q2MUniforms, vieworg) == 368, "vieworg offset");

struct Q2MBlurParams {
    int   n;
    float off[51];
    float w[51];
};

static_assert(sizeof(Q2MBlurParams) == 412, "Q2MBlurParams must be 412 bytes");

struct Q2MJoint {
    float4 pos;
    float4 axis[3];
};

static_assert(sizeof(Q2MJoint) == 64, "Q2MJoint must be 64 bytes");

#ifndef Q2M_UTIL_SHADER
struct Q2MGenericIn {
    float4 a_pos   [[attribute(0)]];
    float2 a_tc    [[attribute(1), function_constant(q2m_has_tc)]];
    float2 a_lmtc  [[attribute(2), function_constant(fc_lightmap)]];
    float4 a_color [[attribute(3), function_constant(q2m_has_color)]];
};

struct Q2MMd2In {
    float2 a_tc      [[attribute(0)]];
    short4 a_new_pos [[attribute(1)]];
    short4 a_old_pos [[attribute(2), function_constant(fc_mesh_lerp)]];
};

struct Q2MMd5In {
    float2 a_tc   [[attribute(0)]];
    float3 a_norm [[attribute(1)]];
    uint2  a_vert [[attribute(2)]];
};

struct Q2MVaryings {
    float4 position    [[position]];
    float2 v_tc        [[user(loc0), function_constant(q2m_has_tc)]];
    float2 v_lmtc      [[user(loc1), function_constant(fc_lightmap)]];
    float4 v_color     [[user(loc2), function_constant(q2m_has_color)]];
    float3 v_dir       [[user(loc3), function_constant(q2m_has_sky)]];
    float3 v_world_pos [[user(loc4), function_constant(fc_fog_height)]];
    float  clip_w      [[user(loc5), function_constant(q2m_has_depth)]];
};

struct Q2MFragOut {
    float4 o_color [[color(0)]];
    float4 o_bloom [[color(1), function_constant(fc_bloom_gen)]];
};
#endif

struct Q2MFullscreenOut {
    float4 position [[position]];
    float2 uv       [[user(loc0)]];
};
