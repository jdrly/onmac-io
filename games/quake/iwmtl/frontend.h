/*
Copyright (C) 1996-2001 Id Software, Inc.
Copyright (C) 2002-2009 John Fitzgibbons and others
Copyright (C) 2007-2008 Kristian Duske
Copyright (C) 2010-2014 QuakeSpasm developers

This program is free software; you can redistribute it and/or
modify it under the terms of the GNU General Public License
as published by the Free Software Foundation; either version 2
of the License, or (at your option) any later version.

This program is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.

See the GNU General Public License for more details.

You should have received a copy of the GNU General Public License
along with this program; if not, write to the Free Software
Foundation, Inc., 59 Temple Place - Suite 330, Boston, MA  02111-1307, USA.

*/

extern	int glx, gly, glwidth, glheight;

#define ALIAS_BASE_SIZE_RATIO		(1.0 / 11.0)

#define	MAX_LBM_HEIGHT		480

#define BACKFACE_EPSILON	0.01

typedef enum {
	pt_static, pt_grav, pt_slowgrav, pt_fire, pt_explode, pt_explode2, pt_blob, pt_blob2
} ptype_t;

typedef struct particle_s
{
	vec3_t		org;
	byte		color;

	byte		type;
	float		spawn;
	float		die;
	vec3_t		vel;
	float		ramp;
} particle_t;

typedef enum
{
	ALPHAMODE_BASIC,
	ALPHAMODE_SORTED,
	ALPHAMODE_OIT,

	ALPHAMODE_COUNT
} alphamode_t;

alphamode_t R_GetAlphaMode (void);
alphamode_t R_GetEffectiveAlphaMode (void);
extern cvar_t devstats;
typedef struct {
	int		packetsize;
	int		edicts;
	int		visedicts;
	int		efrags;
	int		tempents;
	int		beams;
	int		dlights;
	int		gpu_upload;
} devstats_t;
extern devstats_t dev_stats, dev_peakstats;

typedef struct {
	double	packetsize;
	double	efrags;
	double	beams;
	double	varstring;
} overflowtimes_t;
extern overflowtimes_t dev_overflows;

extern cvar_t r_scale, gl_clear, gl_polyblend, r_novis, r_oldskyleaf;
extern float gl_max_anisotropy;
extern cvar_t gl_fullbrights, gl_nocolors;
extern int r_framecount;
extern qboolean use_simd;
#define NUMVERTEXNORMALS 162
#define CONSOLE_RESPAM_TIME 3
extern cvar_t r_dynamic, gl_zfix, gl_farclip;
extern mplane_t frustum[4];
extern vec3_t *r_pointfile;
extern float r_matviewproj[16];
void Sky_ClearAll(void);
extern const float r_avertexnormals[NUMVERTEXNORMALS][3];
void Fog_Init(void);
void Fog_NewMap(void);
void Fog_ParseServerMessage(void);
void Fog_SetupFrame(void);
void R_InitParticles(void);
void CL_RunParticles(void);
void R_ClearParticles(void);
void R_ClearBoundingBoxes(void);
void R_NewGame(void);
void R_TranslatePlayerSkin(int player);
void R_TranslateNewPlayerSkin(int player);
void R_SetAlphaMode(alphamode_t mode);
void Sky_LoadTexture(qmodel_t *model, texture_t *texture);
void Sky_LoadTextureQ64(qmodel_t *model, texture_t *texture);
void Sky_LoadSkyBox(const char *name);
void Sky_Init(void);
void Sky_NewMap(void);
void Sky_SetupFrame(void);
qboolean Sky_IsAnimated(void);

typedef struct {
    char name[256];
    float wind_dist, wind_yaw, wind_pitch, wind_period;
    gltexture_t *textures[6], *cubemap;
    byte *cubemap_pixels;
    void **cubemap_offsets;
} skybox_t;

extern skybox_t *skybox;
extern float map_wateralpha, map_lavaalpha, map_telealpha, map_slimealpha, map_fallbackalpha;
extern cvar_t r_litwater;

typedef struct {
    short pose1, pose2;
    float blend;
    vec3_t origin, angles;
} lerpdata_t;

extern cvar_t r_drawentities, r_drawviewmodel, r_showskel, r_showfields, r_particles, gl_overbright_models;
extern particle_t *particles;
extern int r_numactiveparticles;
extern gltexture_t *playertextures[MAX_SCOREBOARD];
void R_SetupAliasFrame(entity_t *entity, aliashdr_t *header, lerpdata_t *lerp);
void R_SetupEntityTransform(entity_t *entity, lerpdata_t *lerp);
void R_SetupAliasLighting(entity_t *entity);
void R_EntityMatrix(float matrix[16], vec3_t origin, vec3_t angles, unsigned char scale);
qboolean R_CullModelForEntity(entity_t *entity);
void Mesh_PrepareAlias(qmodel_t *model, aliashdr_t *header);
void Mesh_LoadVertexBuffer(qmodel_t *model, aliashdr_t *header);
void Mesh_DeleteVertexBuffers(void);
void Draw_Set2D(void);
void R_SetupLook(void);
void R_PostProcess(void);
extern cvar_t r_dither, r_softemu_metric, r_waterwarp;
void R_Shutdown(void);

#define LMBLOCK_WIDTH 512
#define LMBLOCK_HEIGHT 512

typedef struct {
    int xofs, yofs;
} lightmap_t;

#include "layout.h"

extern gpulightbuffer_t r_lightbuffer;
#define r_framedata r_lightbuffer
extern int d_lightstylevalue[256];
extern vec3_t lightcolor;
void R_AnimateLight(void);
int R_LightPoint(vec3_t p, float ofs, lightcache_t *cache);
void R_ParseEntityLights(void);
void R_PushEntityLights(void);
float R_LightCone(const gpulight_t *light, const vec3_t away);

extern lightmap_t *lightmaps;
extern int lightmap_count, lightmap_width, lightmap_height;
extern gltexture_t *lightmap_texture;
extern uint32_t gl_bmodel_vbo, gl_bmodel_ibo, gl_bmodel_indirect_buffer, gl_bmodel_surf_buffer, gl_bmodel_marksurf_buffer;
texture_t *R_TextureAnimation(texture_t *base, int frame);
void R_BuildLightmaps(void);
void R_DeleteBModelBuffers(void);
void R_BuildBModelVertexBuffer(void);
void R_BuildBModelMarkBuffers(void);

typedef enum { IW_ALPHA, IW_MULTIPLY } iw_blend;
typedef enum {
    IW_VERTICES = 1, IW_INDICES, IW_STORAGE, IW_STREAM, IW_DRAWS, IW_BATCH, IW_TEXTURE, IW_CUBE, IW_ARRAY, IW_COLOR,
    IW_CLUSTERS, IW_PALETTE
} iw_resource;
typedef enum { IW_NOMIP, IW_NEARESTMIP, IW_LINEARMIP } iw_mip;
typedef enum {
    IW_SOLID, IW_CUTOUT, IW_SOLID_BLEND, IW_CUTOUT_BLEND, IW_LAYERED_SKY, IW_WATER, IW_WATER_BLEND, IW_LIT_WATER, IW_LIT_WATER_BLEND,
    IW_CUBE_SKY, IW_WINDY_SKY, IW_SKY_MASK, IW_PASSES
} iw_pass;
typedef enum { IW_MDL, IW_MD3, IW_MD5, IW_MD5_HEAVY, IW_MODEL_FORMATS } iw_model_format;
typedef enum { IW_MODEL_SOLID, IW_MODEL_SHEER, IW_MODEL_GHOST, IW_MODEL_PASSES } iw_model_pass;
enum { IW_MAX_TEXTURE = 16384, IW_MAX_LEVELS = 15, IW_MAX_LAYERS = 2048, IW_MAX_ANISOTROPY = 16, IW_SAMPLERS = 256, IW_MAX_SAMPLES = 4 };

static inline unsigned IW_Sampler(qboolean linear, iw_mip mip, qboolean clamp, int anisotropy)
{
    return (linear != 0) | mip << 1 | (clamp != 0) << 3 | (CLAMP(1, anisotropy, IW_MAX_ANISOTROPY) - 1) << 4;
}

static inline vrect_t IW_SceneRect(const vrect_t *rect, int scale, qboolean warp)
{
    if (scale == 1 && !warp)
        return *rect;
    return (vrect_t){.width = q_max(rect->width / scale, 1), .height = q_max(rect->height / scale, 1)};
}

static inline size_t IW_AlignMesh(size_t n) { return (n + 15) & ~(size_t)15; }
static inline size_t IW_BoneVertSize(int influences) { return influences == 8 ? sizeof(iw_bonevert8) : sizeof(iw_bonevert4); }
uint32_t IW_Buffer(iw_resource type, size_t size, const void *data);
uint32_t IW_MapBuffer(iw_resource type, size_t size, void **contents);
void IW_Release(uint32_t handle);
Uint32 IW_WindowFlags(void);
void IW_SetVSync(qboolean enabled);
void IW_Init(SDL_Window *window);
void IW_Shutdown(void);
unsigned IW_FitSamples(float wanted);
void IW_SetSamples(float wanted);
void IW_SetLook(softemu_t mode, float banding, float warp);
void IW_SetLens(int scale, qboolean warp, float time);
void IW_SetOutput(const iw_grade *grade, const unsigned *palette, softemu_metric_t metric);
qboolean IW_BeginFrame(int width, int height);
void IW_DrawQuads(uint32_t texture, iw_blend blend, const guivertex_t *vertices, int count);
void IW_Clip(const vrect_t *rect);
void IW_ViewBlend(const float rgba[4]);
void IW_EndFrame(qboolean present);
qboolean IW_ReadRGB(byte *buffer, int width, int height);

typedef struct {
    unsigned frames, presented, missed, nested, batches, quads, views, clips, blends, live, errors;
    unsigned pipelines, samplers, writes, grown, brushes, batched, encoded, models, sprites, particles, lines, samples, tables, remaps;
    uint32_t clusters, palette;
    size_t streamed;
    qboolean in_frame, in_pass, in_view, layered, veiling, composited;
} iw_stats;

extern iw_stats iw;

typedef struct {
    uint32_t image, glow;
} iw_skin;

typedef struct {
    uint32_t vertices, indices, commands, surfaces, marks, lightmap, faces[6];
    unsigned cleared, vis_size, instance_count, call_count;
    const byte *vis;
    const iw_instance *instances;
    const iw_call *calls;
    const iw_skin *skins;
    iw_cull cull;
    const gpulightbuffer_t *lights;
    const float (*places)[4];
} iw_brushes;

typedef struct {
    uint32_t vertices, indices, image, glow;
    unsigned poses, verts, first, count, instance, instances;
    iw_model_format format;
    qboolean cutout;
} iw_model_call;

uint32_t IW_Texture(iw_resource type, int width, int height, int layers, int levels);
void IW_WriteTexture(uint32_t handle, int layer, int level, const void *rgba);
qboolean IW_ReadTexture(uint32_t handle, int layer, int level, void *rgba);
void IW_SetSampler(uint32_t handle, unsigned key);
void IW_BeginView(const vrect_t *rect, const float viewproj[16], const gpulightbuffer_t *lights, qboolean layered);
void IW_PrepareBrushes(const iw_brushes *brushes);
void IW_DrawBrushes(iw_pass pass, unsigned first, unsigned count);
void IW_DrawSkybox(void);
void IW_PrepareModels(const iw_model *models, unsigned count);
void IW_DrawModels(iw_model_pass pass, const iw_model_call *calls, unsigned count);
void IW_BeginWeapon(void);
void IW_BeginVeils(void);
void IW_ResolveVeils(void);
void IW_DrawSprites(uint32_t texture, const iw_corner *corners, unsigned count, qboolean decal);
void IW_DrawParticles(const iw_point *points, unsigned count, float size, qboolean round);
void IW_DrawLines(const iw_point *points, unsigned count, qboolean tested);
void R_PrepareModels(void);
void R_DrawModels(iw_model_pass pass);
void R_DrawWeapon(void);
qboolean R_HasGhosts(void);
void R_SortVeiled(entity_t **entities, int count, int (*batch)(const void *, const void *));
void R_EntityBounds(const entity_t *entity, vec3_t mins, vec3_t maxs);
qboolean R_CullBox(const vec3_t mins, const vec3_t maxs);
void R_DrawSprites(void);
qboolean R_HasRoundParticles(void);
void R_DrawParticles(qboolean round);
void R_InitDebug(void);
void R_AddLine(const vec3_t from, const vec3_t to, unsigned color);
void R_PrepareDebug(void);
void R_DrawDebug(void);
qboolean IW_SetBatching(qboolean enabled);
void IW_EndView(void);
qboolean IW_Finish(void);
