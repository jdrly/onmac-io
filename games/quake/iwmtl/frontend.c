#include "quakedef.h"

qboolean use_simd;

refdef_t r_refdef;
int r_framecount, d_lightstylevalue[256];
vec3_t r_origin, vpn, vright, vup, *r_pointfile;
mplane_t frustum[4];
float r_matviewproj[16], skyfog;
struct fog_state r_framedata;
edict_t **bbox_linked;
const float r_avertexnormals[NUMVERTEXNORMALS][3] = {
#include "anorms.h"
};

float gl_max_anisotropy = IW_MAX_ANISOTROPY;

#define SETTINGS(X) \
    X(gl_clear, "1") X(gl_polyblend, "1") X(gl_fullbrights, "1") X(gl_nocolors, "0") \
    X(r_dynamic, "1") X(r_flatlightstyles, "0") X(r_lerplightstyles, "1") X(gl_zfix, "1") X(gl_farclip, "65536") X(r_novis, "0") X(r_oldskyleaf, "0") X(r_scale, "1") X(r_lerpmodels, "1") \
    X(r_lerpmove, "1") X(r_nolerp_list, "") X(r_noshadow_list, "") \
    X(r_showfields, "0") X(r_showfields_align, "1")
#define DEFINE(name, value) cvar_t name = {#name, value, CVAR_NONE};
SETTINGS(DEFINE)

void R_Shutdown(void)
{
    Mesh_DeleteVertexBuffers();
    R_DeleteBModelBuffers();
    TexMgr_DeleteTextureObjects();
}

static void reload_fullbrights(cvar_t *setting)
{
    TexMgr_ReloadNobrightImages();
}

void R_Init(void)
{
#define REGISTER(name, value) Cvar_RegisterVariable(&name);
    SETTINGS(REGISTER)
    Cvar_SetCallback(&gl_fullbrights, reload_fullbrights);
    Fog_Init();
    R_InitParticles();
}

static alphamode_t alpha;
alphamode_t R_GetAlphaMode(void) { return alpha; }
alphamode_t R_GetEffectiveAlphaMode(void) { return alpha; }
void R_SetAlphaMode(alphamode_t mode) { alpha = mode; }
void R_ClearBoundingBoxes(void) { VEC_CLEAR(bbox_linked); }
void R_NewGame(void) {}

void R_NewMap(void)
{
    for (unsigned i = 0; i < Q_COUNTOF(d_lightstylevalue); ++i)
        d_lightstylevalue[i] = 264;
    R_ClearEfrags();
    R_ClearParticles();
    R_DeleteBModelBuffers();
    R_BuildLightmaps();
    R_BuildBModelVertexBuffer();
    R_BuildBModelMarkBuffers();
    Fog_NewMap();
}

void R_TranslatePlayerSkin(int player)
{
    gltexture_t *skin = TexMgr_FindTexture(cl_entities[1 + player].model, va("player_%d", player));
    int shirt = cl.scores[player].colors >> 4 & 15, pants = cl.scores[player].colors & 15;
    if (skin && !gl_nocolors.value && (skin->shirt != shirt || skin->pants != pants))
        TexMgr_ReloadImage(skin, shirt, pants);
}

void R_TranslateNewPlayerSkin(int player)
{
    const entity_t *entity = &cl_entities[1 + player];
    qmodel_t *model = entity->model;
    if (!model || model->type != mod_alias)
        return;
    aliashdr_t *header = Mod_Extradata(model);
    int skin = entity->skinnum >= 0 && entity->skinnum < header->numskins ? entity->skinnum : 0;
    const gltexture_t *base = header->gltextures[skin][0];
    if (!base)
        return;
    byte *pixels = header->texels[skin] ? (byte *)header + header->texels[skin] : NULL;
    TexMgr_LoadImage(model, va("player_%d", player), header->skinwidth, header->skinheight, base->source_format,
        pixels, base->source_file, base->source_offset, TEXPREF_PAD | TEXPREF_OVERWRITE);
    R_TranslatePlayerSkin(player);
}

void Sky_ClearAll(void) {}
void Sky_LoadSkyBox(const char *name) {}
void Sky_LoadTexture(qmodel_t *model, texture_t *texture) {}
void Sky_LoadTextureQ64(qmodel_t *model, texture_t *texture) {}
