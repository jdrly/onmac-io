/*
 * q1mtl_shared.h - Shared C/MSL constants, binding indices, function constants, and uniform/vertex layouts for q1mtl.
 * License: GPL-2.0-or-later
 */

#ifndef Q1MTL_SHARED_H
#define Q1MTL_SHARED_H

#ifdef __METAL_VERSION__
#include <metal_stdlib>
using namespace metal;
typedef float4        q1m_float4;
typedef packed_float3 q1m_packed_float3;
typedef packed_float2 q1m_packed_float2;
typedef float4x4      q1m_mat4;
typedef uint          q1m_uint;
typedef int           q1m_int;
typedef uchar4        q1m_uchar4;
#define Q1M_OFFSETOF(st, m)          __builtin_offsetof(st, m)
#define Q1M_STATIC_ASSERT(cond, msg) static_assert(cond, msg)
#else
#include <stddef.h>
#include <stdint.h>
typedef struct q1m_float4_s        { float x, y, z, w; } q1m_float4;
typedef struct q1m_packed_float3_s { float x, y, z; }    q1m_packed_float3;
typedef struct q1m_packed_float2_s { float x, y; }       q1m_packed_float2;
typedef struct q1m_mat4_s          { float m[16]; }      q1m_mat4;
typedef uint32_t                                         q1m_uint;
typedef int32_t                                          q1m_int;
typedef struct q1m_uchar4_s        { uint8_t r, g, b, a; } q1m_uchar4;
#define Q1M_OFFSETOF(st, m)          offsetof(st, m)
#if defined(__STDC_VERSION__) && __STDC_VERSION__ >= 201112L
#define Q1M_STATIC_ASSERT(cond, msg) _Static_assert(cond, msg)
#elif defined(__cplusplus) && __cplusplus >= 201103L
#define Q1M_STATIC_ASSERT(cond, msg) static_assert(cond, msg)
#else
#define Q1M_STATIC_ASSERT(cond, msg)
#endif
#endif

#define Q1M_MAX_DLIGHTS           32
#define Q1M_MAX_LIGHTSTYLES       64
#define Q1M_MAX_WORLDMODEL_BATCH  64
#define Q1M_MAX_SAMPLER_MAPPINGS  256
#define Q1M_MAX_MATERIAL_SAMPLERS 32
#define Q1M_HW_LIGHTING_BLOCK_SIZE 4

#define Q1M_AMF_SHELLMODEL_RED    1
#define Q1M_AMF_SHELLMODEL_BLUE   2
#define Q1M_AMF_SHELLMODEL_GREEN  4
#define Q1M_AMF_CAUSTICS          8
#define Q1M_AMF_TEXTURE_MATERIAL  16
#define Q1M_AMF_TEXTURE_LUMA      32
#define Q1M_AMF_WEAPONMODEL       64
#define Q1M_AMF_PLAYERMODEL       128
#define Q1M_AMF_TEAMMATE          256
#define Q1M_AMF_BEHINDWALL        512
#define Q1M_AMF_VWEPMODEL         1024
#define Q1M_AMF_SHELLFLAGS        (Q1M_AMF_SHELLMODEL_RED | Q1M_AMF_SHELLMODEL_BLUE | Q1M_AMF_SHELLMODEL_GREEN)

#define Q1M_AM_VERTEX_NOLERP      1
#define Q1M_AM_VERTEX_NORMALFIXED 2

#define Q1M_EZQ_SURFACE_TYPE      7
#define Q1M_TEXTURE_TURB_WATER    1
#define Q1M_TEXTURE_TURB_SLIME    2
#define Q1M_TEXTURE_TURB_LAVA     3
#define Q1M_TEXTURE_TURB_TELE     4
#define Q1M_TEXTURE_TURB_OTHER    5
#define Q1M_TEXTURE_TURB_SKY      6

#define Q1M_EZQ_SURFACE_IS_FLOOR   8
#define Q1M_EZQ_SURFACE_UNDERWATER 16
#define Q1M_EZQ_SURFACE_HAS_LUMA   32
#define Q1M_EZQ_SURFACE_WORLD      64
#define Q1M_EZQ_SURFACE_ALPHATEST  128
#define Q1M_EZQ_SURFACE_HAS_FB     256
#define Q1M_EZQ_SURFACE_LIT_TURB   512

#define Q1M_ALIAS_MODE_NORMAL        0
#define Q1M_ALIAS_MODE_SHELLS        1
#define Q1M_ALIAS_MODE_OUTLINES      2
#define Q1M_ALIAS_MODE_OUTLINES_SPEC 4

#define Q1M_IMAGEPROG_FLAGS_TEXTURE   1
#define Q1M_IMAGEPROG_FLAGS_ALPHATEST 2
#define Q1M_IMAGEPROG_FLAGS_TEXT      4
#define Q1M_IMAGEPROG_FLAGS_NEAREST   8

#define Q1M_DRAWFLAT_NONE   0
#define Q1M_DRAWFLAT_NORMAL 1
#define Q1M_DRAWFLAT_TINTED 2
#define Q1M_DRAWFLAT_BRIGHT 3

#define Q1M_SKY_NONE     0
#define Q1M_SKY_DOME     1
#define Q1M_SKY_BOX      2
#define Q1M_SKY_BOX_WIND 3

#define Q1M_FOG_NONE   0
#define Q1M_FOG_EXP    1
#define Q1M_FOG_EXP2   2
#define Q1M_FOG_LINEAR 3

enum Q1M_BufferIndex {
	Q1M_BUF_VERTEX          = 0,
	Q1M_BUF_FRAME_CONSTANTS = 1,
	Q1M_BUF_WORLD_DRAW_INFO = 2,
	Q1M_BUF_SAMPLER_MAP     = 3,
	Q1M_BUF_ALIAS_MODELS    = 4,
	Q1M_BUF_SURFACES        = 5,
	Q1M_BUF_LIGHTSTYLES     = 6,
	Q1M_BUF_SURFACES_LIGHT  = 7,
	Q1M_BUF_PUSH_CONSTANTS  = 8
};

enum Q1M_TextureIndex {
	Q1M_TEX_LIGHTMAPS             = 0,
	Q1M_TEX_MATERIAL_BASE         = 1,
	Q1M_TEX_DETAIL                = 33,
	Q1M_TEX_CAUSTICS              = 34,
	Q1M_TEX_SKYBOX                = 35,
	Q1M_TEX_SKYDOME_BG            = 36,
	Q1M_TEX_SKYDOME_CLOUDS        = 37,
	Q1M_TEX_SPRITE_ARRAY          = 0,
	Q1M_TEX_HUD_IMAGE             = 0,
	Q1M_TEX_WORLD_NORMALS         = 0,
	Q1M_TEX_POST_BASE             = 0,
	Q1M_TEX_POST_OVERLAY          = 1,
	Q1M_TEX_LIGHT_SRC_BLOCKLIGHTS = 0,
	Q1M_TEX_LIGHT_DST_LIGHTMAP    = 1,
	Q1M_TEX_LIGHT_SRC_DATA        = 2
};

enum Q1M_SamplerIndex {
	Q1M_SAMP_DEFAULT      = 0,
	Q1M_SAMP_NEAREST      = 1,
	Q1M_SAMP_LINEAR_CLAMP = 2,
	Q1M_SAMP_DETAIL       = 3
};

enum Q1M_FunctionConstantIndex {
	Q1M_FC_DETAIL_TEXTURES        = 0,
	Q1M_FC_CAUSTIC_TEXTURES       = 1,
	Q1M_FC_LUMA_TEXTURES          = 2,
	Q1M_FC_LUMA_FB                = 3,
	Q1M_FC_DRAWFLAT_MODE          = 4,
	Q1M_FC_ALPHATEST              = 5,
	Q1M_FC_SKY_MODE               = 6,
	Q1M_FC_FOG_MODE               = 7,
	Q1M_FC_REVERSED_DEPTH         = 8,
	Q1M_FC_ALIAS_MODE             = 9,
	Q1M_FC_POST_PALETTE           = 10,
	Q1M_FC_POST_OVERLAY           = 11,
	Q1M_FC_POST_TONEMAP           = 12,
	Q1M_FC_POST_FXAA              = 13,
	Q1M_FC_FLATFLOORS             = 14,
	Q1M_FC_FLATWALLS              = 15,
	Q1M_FC_TEXTURELESS            = 16,
	Q1M_FC_WORLD_GEOMETRY         = 17,
	Q1M_FC_ALIAS_FLATSHADING      = 18,
	Q1M_FC_ALIAS_MUZZLEHACK       = 19,
	Q1M_FC_HUD_MIXED_SAMPLING     = 20,
	Q1M_FC_HUD_PREMULT_ALPHA_HACK = 21,
	Q1M_FC_COUNT                  = 22
};

typedef struct Q1M_FrameConstants {
	q1m_mat4          modelViewMatrix;
	q1m_mat4          projectionMatrix;

	q1m_float4        lightPositions[Q1M_MAX_DLIGHTS];
	q1m_float4        lightColors[Q1M_MAX_DLIGHTS];

	q1m_packed_float3 cameraPosition;
	q1m_int           lightsActive;

	q1m_float4        r_wallcolor;
	q1m_float4        r_floorcolor;
	q1m_float4        r_telecolor;
	q1m_float4        r_lavacolor;
	q1m_float4        r_slimecolor;
	q1m_float4        r_watercolor;
	q1m_float4        r_skycolor;
	q1m_float4        v_blend;

	float             time;
	float             gamma;
	float             contrast;
	q1m_int           r_alphatestfont;

	float             skySpeedscale;
	float             skySpeedscale2;
	float             r_farclip_unused;
	float             padding;

	q1m_float4        skyWind;

	q1m_int           r_drawflat;
	q1m_int           r_fastturb;
	q1m_int           r_fastsky;
	q1m_int           r_textureless;

	float             r_lerpmodels;
	float             shellSize_unused;
	float             shell_base_level1;
	float             shell_base_level2;
	float             shell_effect_level1;
	float             shell_effect_level2;
	float             shell_alpha;
	float             lightScale;

	q1m_int           r_width;
	q1m_int           r_height;
	float             r_zFar;
	float             r_zNear;

	q1m_packed_float3 fogColor;
	float             fogDensity;

	float             skyFogMix;
	float             fogMinZ;
	float             fogMaxZ;
	float             fogPadding;

	q1m_packed_float3 camAngles;
	float             r_inv_width;
	float             r_inv_height;
	float             endPadding[3];
} Q1M_FrameConstants;

typedef struct Q1M_WorldDrawInfo {
	q1m_mat4 mvMatrix;
	float    alpha;
	q1m_int  samplerBase;
	q1m_int  drawFlags;
	q1m_int  sampler;
} Q1M_WorldDrawInfo;

typedef struct Q1M_SamplerMapping {
	q1m_int sampler;
	float   layer;
	q1m_int flags;
	q1m_int padding;
} Q1M_SamplerMapping;

typedef struct Q1M_WorldVert {
	q1m_packed_float3 position;
	q1m_packed_float3 material_coords;
	q1m_packed_float3 lightmap_coords;
	q1m_packed_float2 detail_coords;
	q1m_packed_float3 flatcolor;
	q1m_int           surface_num;
	q1m_int           flags;
} Q1M_WorldVert;

typedef struct Q1M_AliasModelVert {
	q1m_packed_float3 position;
	q1m_int           lightnormalindex;
	q1m_packed_float3 normal;
	q1m_int           padding2;
	q1m_packed_float3 direction;
	q1m_int           padding3;
	q1m_packed_float2 texture_coords;
	q1m_uint          flags;
	q1m_int           padding4;
} Q1M_AliasModelVert;

typedef struct Q1M_AliasModel {
	q1m_mat4   modelView;
	q1m_float4 color;
	q1m_float4 topcolor;
	q1m_float4 bottomcolor;
	q1m_int    flags;
	float      yaw_angle_rad;
	float      shadelight;
	float      ambientlight;
	q1m_int    materialTextureMapping;
	float      lerpFraction;
	float      minLumaMix;
	float      outlineNormalScale;
} Q1M_AliasModel;

typedef struct Q1M_ModelSurface {
	q1m_float4 normal;
	q1m_float4 vecs0;
	q1m_float4 vecs1;
} Q1M_ModelSurface;

typedef struct Q1M_SpriteVert {
	q1m_packed_float3 position;
	q1m_packed_float3 tex;
	q1m_uchar4        color;
	q1m_uint          padding;
} Q1M_SpriteVert;

typedef struct Q1M_HudImageVert {
	q1m_packed_float2 pos;
	float             tex[4];
	q1m_uchar4        colour;
	q1m_int           flags;
} Q1M_HudImageVert;

typedef struct Q1M_HudCircleVert {
	q1m_packed_float2 pos;
} Q1M_HudCircleVert;

typedef struct Q1M_PostVert {
	q1m_packed_float3 pos;
	q1m_packed_float2 tex;
} Q1M_PostVert;

typedef struct Q1M_WorldDrawUniforms {
	q1m_int draw_outlines;
	q1m_int lightmap_only;
	q1m_int pad[2];
} Q1M_WorldDrawUniforms;

typedef struct Q1M_AliasUniforms {
	q1m_packed_float3 outline_color;
	float             outline_scale;
	q1m_packed_float3 outline_color_team;
	q1m_int           outline_use_player_color;
	q1m_packed_float3 outline_color_enemy;
	float             pad;
} Q1M_AliasUniforms;

typedef struct Q1M_HudCircleUniforms {
	q1m_mat4   matrix;
	q1m_float4 color;
} Q1M_HudCircleUniforms;

typedef struct Q1M_SimpleUniforms {
	q1m_float4 color;
} Q1M_SimpleUniforms;

typedef struct Q1M_OutlineUniforms {
	q1m_packed_float3 outline_color;
	float             outline_scale;
	float             outline_depth_threshold;
	float             outline_normal_threshold;
	float             pad[2];
} Q1M_OutlineUniforms;

typedef struct Q1M_LightingUniforms {
	q1m_int firstLightmap;
	q1m_int pad[3];
} Q1M_LightingUniforms;

Q1M_STATIC_ASSERT(sizeof(Q1M_FrameConstants) == 1472, "Q1M_FrameConstants size mismatch");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_FrameConstants, modelViewMatrix) == 0, "FrameConstants.modelViewMatrix offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_FrameConstants, projectionMatrix) == 64, "FrameConstants.projectionMatrix offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_FrameConstants, lightPositions) == 128, "FrameConstants.lightPositions offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_FrameConstants, lightColors) == 640, "FrameConstants.lightColors offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_FrameConstants, cameraPosition) == 1152, "FrameConstants.cameraPosition offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_FrameConstants, lightsActive) == 1164, "FrameConstants.lightsActive offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_FrameConstants, r_wallcolor) == 1168, "FrameConstants.r_wallcolor offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_FrameConstants, v_blend) == 1280, "FrameConstants.v_blend offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_FrameConstants, time) == 1296, "FrameConstants.time offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_FrameConstants, skySpeedscale) == 1312, "FrameConstants.skySpeedscale offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_FrameConstants, skyWind) == 1328, "FrameConstants.skyWind offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_FrameConstants, r_drawflat) == 1344, "FrameConstants.r_drawflat offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_FrameConstants, r_lerpmodels) == 1360, "FrameConstants.r_lerpmodels offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_FrameConstants, lightScale) == 1388, "FrameConstants.lightScale offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_FrameConstants, r_width) == 1392, "FrameConstants.r_width offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_FrameConstants, fogColor) == 1408, "FrameConstants.fogColor offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_FrameConstants, fogDensity) == 1420, "FrameConstants.fogDensity offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_FrameConstants, skyFogMix) == 1424, "FrameConstants.skyFogMix offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_FrameConstants, camAngles) == 1440, "FrameConstants.camAngles offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_FrameConstants, r_inv_width) == 1452, "FrameConstants.r_inv_width offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_FrameConstants, r_inv_height) == 1456, "FrameConstants.r_inv_height offset");

Q1M_STATIC_ASSERT(sizeof(Q1M_WorldDrawInfo) == 80, "Q1M_WorldDrawInfo size mismatch");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_WorldDrawInfo, alpha) == 64, "WorldDrawInfo.alpha offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_WorldDrawInfo, samplerBase) == 68, "WorldDrawInfo.samplerBase offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_WorldDrawInfo, drawFlags) == 72, "WorldDrawInfo.drawFlags offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_WorldDrawInfo, sampler) == 76, "WorldDrawInfo.sampler offset");

Q1M_STATIC_ASSERT(sizeof(Q1M_SamplerMapping) == 16, "Q1M_SamplerMapping size mismatch");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_SamplerMapping, sampler) == 0, "SamplerMapping.sampler offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_SamplerMapping, layer) == 4, "SamplerMapping.layer offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_SamplerMapping, flags) == 8, "SamplerMapping.flags offset");

Q1M_STATIC_ASSERT(sizeof(Q1M_WorldVert) == 64, "Q1M_WorldVert size mismatch");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_WorldVert, position) == 0, "WorldVert.position offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_WorldVert, material_coords) == 12, "WorldVert.material_coords offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_WorldVert, lightmap_coords) == 24, "WorldVert.lightmap_coords offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_WorldVert, detail_coords) == 36, "WorldVert.detail_coords offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_WorldVert, flatcolor) == 44, "WorldVert.flatcolor offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_WorldVert, surface_num) == 56, "WorldVert.surface_num offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_WorldVert, flags) == 60, "WorldVert.flags offset");

Q1M_STATIC_ASSERT(sizeof(Q1M_AliasModelVert) == 64, "Q1M_AliasModelVert size mismatch");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_AliasModelVert, position) == 0, "AliasModelVert.position offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_AliasModelVert, normal) == 16, "AliasModelVert.normal offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_AliasModelVert, direction) == 32, "AliasModelVert.direction offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_AliasModelVert, texture_coords) == 48, "AliasModelVert.texture_coords offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_AliasModelVert, flags) == 56, "AliasModelVert.flags offset");

Q1M_STATIC_ASSERT(sizeof(Q1M_AliasModel) == 144, "Q1M_AliasModel size mismatch");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_AliasModel, color) == 64, "AliasModel.color offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_AliasModel, topcolor) == 80, "AliasModel.topcolor offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_AliasModel, bottomcolor) == 96, "AliasModel.bottomcolor offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_AliasModel, flags) == 112, "AliasModel.flags offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_AliasModel, materialTextureMapping) == 128, "AliasModel.materialTextureMapping offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_AliasModel, outlineNormalScale) == 140, "AliasModel.outlineNormalScale offset");

Q1M_STATIC_ASSERT(sizeof(Q1M_ModelSurface) == 48, "Q1M_ModelSurface size mismatch");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_ModelSurface, normal) == 0, "ModelSurface.normal offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_ModelSurface, vecs0) == 16, "ModelSurface.vecs0 offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_ModelSurface, vecs1) == 32, "ModelSurface.vecs1 offset");

Q1M_STATIC_ASSERT(sizeof(Q1M_SpriteVert) == 32, "Q1M_SpriteVert size mismatch");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_SpriteVert, tex) == 12, "SpriteVert.tex offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_SpriteVert, color) == 24, "SpriteVert.color offset");

Q1M_STATIC_ASSERT(sizeof(Q1M_HudImageVert) == 32, "Q1M_HudImageVert size mismatch");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_HudImageVert, tex) == 8, "HudImageVert.tex offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_HudImageVert, colour) == 24, "HudImageVert.colour offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_HudImageVert, flags) == 28, "HudImageVert.flags offset");

Q1M_STATIC_ASSERT(sizeof(Q1M_HudCircleVert) == 8, "Q1M_HudCircleVert size mismatch");
Q1M_STATIC_ASSERT(sizeof(Q1M_PostVert) == 20, "Q1M_PostVert size mismatch");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_PostVert, tex) == 12, "PostVert.tex offset");

Q1M_STATIC_ASSERT(sizeof(Q1M_WorldDrawUniforms) == 16, "Q1M_WorldDrawUniforms size mismatch");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_WorldDrawUniforms, lightmap_only) == 4, "WorldDrawUniforms.lightmap_only offset");
Q1M_STATIC_ASSERT(sizeof(Q1M_AliasUniforms) == 48, "Q1M_AliasUniforms size mismatch");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_AliasUniforms, outline_scale) == 12, "AliasUniforms.outline_scale offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_AliasUniforms, outline_color_team) == 16, "AliasUniforms.outline_color_team offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_AliasUniforms, outline_use_player_color) == 28, "AliasUniforms.outline_use_player_color offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_AliasUniforms, outline_color_enemy) == 32, "AliasUniforms.outline_color_enemy offset");
Q1M_STATIC_ASSERT(sizeof(Q1M_HudCircleUniforms) == 80, "Q1M_HudCircleUniforms size mismatch");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_HudCircleUniforms, color) == 64, "HudCircleUniforms.color offset");
Q1M_STATIC_ASSERT(sizeof(Q1M_SimpleUniforms) == 16, "Q1M_SimpleUniforms size mismatch");
Q1M_STATIC_ASSERT(sizeof(Q1M_OutlineUniforms) == 32, "Q1M_OutlineUniforms size mismatch");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_OutlineUniforms, outline_scale) == 12, "OutlineUniforms.outline_scale offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_OutlineUniforms, outline_depth_threshold) == 16, "OutlineUniforms.outline_depth_threshold offset");
Q1M_STATIC_ASSERT(Q1M_OFFSETOF(Q1M_OutlineUniforms, outline_normal_threshold) == 20, "OutlineUniforms.outline_normal_threshold offset");
Q1M_STATIC_ASSERT(sizeof(Q1M_LightingUniforms) == 16, "Q1M_LightingUniforms size mismatch");

#endif
