// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#ifndef __Q4M_COMMON_H__
#define __Q4M_COMMON_H__

#define Q4M_VBUF_DRAWVERT    0
#define Q4M_VBUF_AUX         1
#define Q4M_BUF_DRAW         2
#define Q4M_BUF_INTERACTION  3
#define Q4M_BUF_STAGE        4

#define Q4M_ATTR_POSITION    0
#define Q4M_ATTR_COLOR       1
#define Q4M_ATTR_NORMAL      2
#define Q4M_ATTR_TANGENT0    3
#define Q4M_ATTR_TANGENT1    4
#define Q4M_ATTR_TEXCOORD    5

#define Q4M_DRAWVERT_STRIDE       64u
#define Q4M_DRAWVERT_OFF_XYZ      0u
#define Q4M_DRAWVERT_OFF_COLOR    12u
#define Q4M_DRAWVERT_OFF_NORMAL   16u
#define Q4M_DRAWVERT_OFF_TANGENT0 32u
#define Q4M_DRAWVERT_OFF_TANGENT1 44u
#define Q4M_DRAWVERT_OFF_ST       56u

#define Q4M_SHADOWVERT_STRIDE     16u
#define Q4M_DEBUGVERT_STRIDE      48u
#define Q4M_DEBUGVERT_OFF_POS     0u
#define Q4M_DEBUGVERT_OFF_COLOR   16u
#define Q4M_DEBUGVERT_OFF_ST      32u

#define Q4M_FC_ALPHATEST     0
#define Q4M_FC_VERTEXCOLOR   1
#define Q4M_FC_TEXGEN        2
#define Q4M_FC_CUBE          3
#define Q4M_FC_AMBIENTLIGHT  4
#define Q4M_FC_PARALLAX      5
#define Q4M_FC_LOWERORIGIN   6
#define Q4M_FC_HAZE          7
#define Q4M_FC_TILEGAMMA     8
#define Q4M_FC_COUNT         9

#define Q4M_AT_OFF           0
#define Q4M_AT_GREATER       1
#define Q4M_AT_EQUAL         2
#define Q4M_AT_LESS          3

#define Q4M_VC_NONE          0
#define Q4M_VC_MODULATE      1
#define Q4M_VC_INVERSE       2

#define Q4M_TEXGEN_EXPLICIT     0
#define Q4M_TEXGEN_SCREEN       1
#define Q4M_TEXGEN_REFLECT_CUBE 2
#define Q4M_TEXGEN_SKYBOX       3
#define Q4M_TEXGEN_WOBBLESKY    4
#define Q4M_TEXGEN_DIFFUSE_CUBE 5

#define Q4M_HAZE_PLAIN             0
#define Q4M_HAZE_MASK              1
#define Q4M_HAZE_MASK_VERTEX       2
#define Q4M_HAZE_PLAIN_DEPTH       3
#define Q4M_HAZE_MASK_DEPTH        4
#define Q4M_HAZE_MASK_VERTEX_DEPTH 5
#define Q4M_HAZE_COUNT             6

#ifdef __METAL_VERSION__

#include <metal_stdlib>
using namespace metal;

typedef float2   q4m_float2;
typedef float3   q4m_float3;
typedef float4   q4m_float4;
typedef float4x4 q4m_float4x4;

#define Q4M_STATIC_ASSERT(cond, msg) static_assert(cond, msg)
#define Q4M_OFFSETOF(type, member)   __builtin_offsetof(type, member)

#else

#include <stddef.h>
#include <stdint.h>

typedef struct __attribute__((aligned(8))) {
	float x;
	float y;
} q4m_float2;

typedef struct __attribute__((aligned(16))) {
	float x;
	float y;
	float z;
	float w;
} q4m_float4;

typedef struct __attribute__((aligned(16))) {
	q4m_float4 cols[4];
} q4m_float4x4;

#ifdef __cplusplus
#define Q4M_STATIC_ASSERT(cond, msg) static_assert(cond, msg)
#else
#define Q4M_STATIC_ASSERT(cond, msg) _Static_assert(cond, msg)
#endif
#define Q4M_OFFSETOF(type, member) offsetof(type, member)

#endif

typedef struct {
	q4m_float4x4 mvp;
	q4m_float4   a;
	q4m_float4   b;
	q4m_float4   c;
	q4m_float4   d;
} Q4MDraw;

Q4M_STATIC_ASSERT(sizeof(Q4MDraw) == 128u, "Q4MDraw must be 128 bytes");
Q4M_STATIC_ASSERT(sizeof(Q4MDraw) <= 4096u, "Q4MDraw must fit Metal 4KB bytes limit");
Q4M_STATIC_ASSERT(Q4M_OFFSETOF(Q4MDraw, mvp) == 0u, "Q4MDraw.mvp offset");
Q4M_STATIC_ASSERT(Q4M_OFFSETOF(Q4MDraw, a) == 64u, "Q4MDraw.a offset");
Q4M_STATIC_ASSERT(Q4M_OFFSETOF(Q4MDraw, b) == 80u, "Q4MDraw.b offset");
Q4M_STATIC_ASSERT(Q4M_OFFSETOF(Q4MDraw, c) == 96u, "Q4MDraw.c offset");
Q4M_STATIC_ASSERT(Q4M_OFFSETOF(Q4MDraw, d) == 112u, "Q4MDraw.d offset");

typedef struct {
	q4m_float4 localLightOrigin;
	q4m_float4 localViewOrigin;
	q4m_float4 lightProjectionS;
	q4m_float4 lightProjectionT;
	q4m_float4 lightProjectionQ;
	q4m_float4 lightFalloffS;
	q4m_float4 bumpMatrixS;
	q4m_float4 bumpMatrixT;
	q4m_float4 diffuseMatrixS;
	q4m_float4 diffuseMatrixT;
	q4m_float4 specularMatrixS;
	q4m_float4 specularMatrixT;
	q4m_float4 diffuseColor;
	q4m_float4 specularColor;
	q4m_float4 flatDiffuseParams;
	q4m_float4 celParams;
} Q4MInteraction;

Q4M_STATIC_ASSERT(sizeof(Q4MInteraction) == 256u, "Q4MInteraction must be 256 bytes");
Q4M_STATIC_ASSERT(Q4M_OFFSETOF(Q4MInteraction, localLightOrigin) == 0u, "Q4MInteraction.localLightOrigin offset");
Q4M_STATIC_ASSERT(Q4M_OFFSETOF(Q4MInteraction, localViewOrigin) == 16u, "Q4MInteraction.localViewOrigin offset");
Q4M_STATIC_ASSERT(Q4M_OFFSETOF(Q4MInteraction, lightProjectionS) == 32u, "Q4MInteraction.lightProjectionS offset");
Q4M_STATIC_ASSERT(Q4M_OFFSETOF(Q4MInteraction, lightProjectionT) == 48u, "Q4MInteraction.lightProjectionT offset");
Q4M_STATIC_ASSERT(Q4M_OFFSETOF(Q4MInteraction, lightProjectionQ) == 64u, "Q4MInteraction.lightProjectionQ offset");
Q4M_STATIC_ASSERT(Q4M_OFFSETOF(Q4MInteraction, lightFalloffS) == 80u, "Q4MInteraction.lightFalloffS offset");
Q4M_STATIC_ASSERT(Q4M_OFFSETOF(Q4MInteraction, bumpMatrixS) == 96u, "Q4MInteraction.bumpMatrixS offset");
Q4M_STATIC_ASSERT(Q4M_OFFSETOF(Q4MInteraction, bumpMatrixT) == 112u, "Q4MInteraction.bumpMatrixT offset");
Q4M_STATIC_ASSERT(Q4M_OFFSETOF(Q4MInteraction, diffuseMatrixS) == 128u, "Q4MInteraction.diffuseMatrixS offset");
Q4M_STATIC_ASSERT(Q4M_OFFSETOF(Q4MInteraction, diffuseMatrixT) == 144u, "Q4MInteraction.diffuseMatrixT offset");
Q4M_STATIC_ASSERT(Q4M_OFFSETOF(Q4MInteraction, specularMatrixS) == 160u, "Q4MInteraction.specularMatrixS offset");
Q4M_STATIC_ASSERT(Q4M_OFFSETOF(Q4MInteraction, specularMatrixT) == 176u, "Q4MInteraction.specularMatrixT offset");
Q4M_STATIC_ASSERT(Q4M_OFFSETOF(Q4MInteraction, diffuseColor) == 192u, "Q4MInteraction.diffuseColor offset");
Q4M_STATIC_ASSERT(Q4M_OFFSETOF(Q4MInteraction, specularColor) == 208u, "Q4MInteraction.specularColor offset");
Q4M_STATIC_ASSERT(Q4M_OFFSETOF(Q4MInteraction, flatDiffuseParams) == 224u, "Q4MInteraction.flatDiffuseParams offset");
Q4M_STATIC_ASSERT(Q4M_OFFSETOF(Q4MInteraction, celParams) == 240u, "Q4MInteraction.celParams offset");

typedef struct {
	q4m_float4 texMatrixS;
	q4m_float4 texMatrixT;
	q4m_float4 stageColor;
	q4m_float4 stageParams;
	q4m_float4 texgenOrigin;
	q4m_float4 screenParams;
	q4m_float4 fogPlaneS;
	q4m_float4 fogPlaneT;
	q4m_float4 fogEnterS;
	q4m_float4 fogColor;
	q4m_float4 extra[6];
} Q4MStage;

#define Q4M_STAGE_BLEND_PROJ_S    fogPlaneS
#define Q4M_STAGE_BLEND_PROJ_T    fogPlaneT
#define Q4M_STAGE_BLEND_PROJ_Q    fogEnterS
#define Q4M_STAGE_BLEND_FALLOFF_S fogColor

Q4M_STATIC_ASSERT(sizeof(Q4MStage) == 256u, "Q4MStage must be 256 bytes");
Q4M_STATIC_ASSERT(Q4M_OFFSETOF(Q4MStage, texMatrixS) == 0u, "Q4MStage.texMatrixS offset");
Q4M_STATIC_ASSERT(Q4M_OFFSETOF(Q4MStage, texMatrixT) == 16u, "Q4MStage.texMatrixT offset");
Q4M_STATIC_ASSERT(Q4M_OFFSETOF(Q4MStage, stageColor) == 32u, "Q4MStage.stageColor offset");
Q4M_STATIC_ASSERT(Q4M_OFFSETOF(Q4MStage, stageParams) == 48u, "Q4MStage.stageParams offset");
Q4M_STATIC_ASSERT(Q4M_OFFSETOF(Q4MStage, texgenOrigin) == 64u, "Q4MStage.texgenOrigin offset");
Q4M_STATIC_ASSERT(Q4M_OFFSETOF(Q4MStage, screenParams) == 80u, "Q4MStage.screenParams offset");
Q4M_STATIC_ASSERT(Q4M_OFFSETOF(Q4MStage, fogPlaneS) == 96u, "Q4MStage.fogPlaneS offset");
Q4M_STATIC_ASSERT(Q4M_OFFSETOF(Q4MStage, fogPlaneT) == 112u, "Q4MStage.fogPlaneT offset");
Q4M_STATIC_ASSERT(Q4M_OFFSETOF(Q4MStage, fogEnterS) == 128u, "Q4MStage.fogEnterS offset");
Q4M_STATIC_ASSERT(Q4M_OFFSETOF(Q4MStage, fogColor) == 144u, "Q4MStage.fogColor offset");
Q4M_STATIC_ASSERT(Q4M_OFFSETOF(Q4MStage, extra) == 160u, "Q4MStage.extra offset");

typedef struct {
	q4m_float4 shaderParms[16];
} Q4MMaterialParms;

Q4M_STATIC_ASSERT(sizeof(Q4MMaterialParms) == 256u, "Q4MMaterialParms must be 256 bytes");
Q4M_STATIC_ASSERT(Q4M_OFFSETOF(Q4MMaterialParms, shaderParms) == 0u, "Q4MMaterialParms.shaderParms offset");

typedef struct {
	q4m_float4 position;
	q4m_float4 color;
	q4m_float2 st;
	q4m_float2 pad;
} Q4MDebugVert;

Q4M_STATIC_ASSERT(sizeof(Q4MDebugVert) == Q4M_DEBUGVERT_STRIDE, "Q4MDebugVert stride must be 48 bytes");
Q4M_STATIC_ASSERT(Q4M_OFFSETOF(Q4MDebugVert, position) == Q4M_DEBUGVERT_OFF_POS, "Q4MDebugVert.position offset");
Q4M_STATIC_ASSERT(Q4M_OFFSETOF(Q4MDebugVert, color) == Q4M_DEBUGVERT_OFF_COLOR, "Q4MDebugVert.color offset");
Q4M_STATIC_ASSERT(Q4M_OFFSETOF(Q4MDebugVert, st) == Q4M_DEBUGVERT_OFF_ST, "Q4MDebugVert.st offset");

#ifdef __METAL_VERSION__

constant int  fc_alphaTest    [[function_constant(Q4M_FC_ALPHATEST)]];
constant int  fc_vertexColor  [[function_constant(Q4M_FC_VERTEXCOLOR)]];
constant int  fc_texgen       [[function_constant(Q4M_FC_TEXGEN)]];
constant bool fc_cube         [[function_constant(Q4M_FC_CUBE)]];
constant bool fc_ambientLight [[function_constant(Q4M_FC_AMBIENTLIGHT)]];
constant bool fc_parallax     [[function_constant(Q4M_FC_PARALLAX)]];
constant bool fc_lowerOrigin  [[function_constant(Q4M_FC_LOWERORIGIN)]];
constant int  fc_haze         [[function_constant(Q4M_FC_HAZE)]];
constant bool fc_tileGamma    [[function_constant(Q4M_FC_TILEGAMMA)]];

static inline float3 q4m_safe_normalize(float3 v) {
	return v * rsqrt(max(dot(v, v), 1.0e-8f));
}

static inline float3 q4m_decode_rxgb_normal(float4 s) {
	return float3(s.a, s.g, s.b) * 2.0f - 1.0f;
}

static inline float4 q4m_apply_vertex_color(float4 vc, int mode) {
	if (mode == Q4M_VC_MODULATE) {
		return vc;
	}
	if (mode == Q4M_VC_INVERSE) {
		return float4(float3(1.0f) - vc.rgb, vc.a);
	}
	return float4(1.0f);
}

static inline bool q4m_alpha_test_fails(float alpha, float ref, int mode) {
	if (mode == Q4M_AT_GREATER) {
		return alpha <= ref;
	}
	if (mode == Q4M_AT_EQUAL) {
		return abs(alpha - ref) > (0.5f / 255.0f);
	}
	if (mode == Q4M_AT_LESS) {
		return alpha >= ref;
	}
	return false;
}

static inline float q4m_canonical_window_y(float fragY, float fbHeight, bool lowerOrigin) {
	return lowerOrigin ? fragY : (fbHeight - fragY);
}

static inline float2 q4m_material_image_coord(float2 uv, uint flipMask, uint textureSlot) {
	if ((flipMask & (1u << textureSlot)) != 0u) {
		uv.y = 1.0f - uv.y;
	}
	return uv;
}

#endif

#endif
