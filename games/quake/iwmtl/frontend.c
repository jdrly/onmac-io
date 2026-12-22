#include "quakedef.h"

qboolean use_simd;

refdef_t r_refdef;
int r_framecount;
vec3_t r_origin, vpn, vright, vup, *r_pointfile;
mplane_t frustum[4];
float r_matviewproj[16], skyfog;
struct fog_state r_framedata;
edict_t **bbox_linked;
const float r_avertexnormals[NUMVERTEXNORMALS][3] = {
#include "anorms.h"
};

softemu_t softemu;
float gl_max_anisotropy = 1;
texfilter_t gl_texfilter = {.anisotropy = 1};
const glmode_t glmodes[NUM_GLMODES] = {{.uiname = "Off"}};

#define SETTINGS(X) \
    X(gl_texture_anisotropy, "1") X(gl_clear, "1") X(gl_polyblend, "1") \
    X(r_dynamic, "1") X(r_novis, "0") X(r_scale, "1") X(r_lerpmodels, "1") \
    X(r_lerpmove, "1") X(r_nolerp_list, "") X(r_noshadow_list, "") \
    X(r_softemu, "0") X(r_softemu_mdl_warp, "0") X(r_showfields, "0") X(r_showfields_align, "1")
#define DEFINE(name, value) cvar_t name = {#name, value, CVAR_NONE};
SETTINGS(DEFINE)

unsigned d_8to24table[256];
uint32_t is_fullbright[8];
gltexture_t *whitetexture;
static gltexture_t *textures;

gltexture_t *TexMgr_LoadImage(qmodel_t *owner, const char *name, int width, int height,
    enum srcformat format, byte *data, const char *source, src_offset_t offset, unsigned flags)
{
    gltexture_t *t = NULL;
    if (flags & TEXPREF_OVERWRITE)
        for (t = textures; t; t = t->next)
            if (owner == t->owner && !strcmp(t->name, name))
                break;
    if (!t) {
        t = calloc(1, sizeof(*t));
        if (!t)
            Sys_Error("Texture allocation failed");
        t->next = textures;
        textures = t;
        t->owner = owner;
        q_strlcpy(t->name, name, sizeof(t->name));
    }
    IW_Release(t->handle);
    t->width = t->source_width = width;
    t->height = t->source_height = height;
    t->source_format = format;
    t->flags = flags;
    t->handle = IW_Texture(width, height, format, data);
    return t;
}

static void free_textures(qmodel_t *owner, qboolean all)
{
    gltexture_t **link = &textures;
    while (*link) {
        gltexture_t *t = *link;
        if (all || t->owner == owner) {
            *link = t->next;
            IW_Release(t->handle);
            free(t);
        } else {
            link = &t->next;
        }
    }
}

void TexMgr_FreeTexturesForOwner(qmodel_t *owner) { free_textures(owner, false); }
int TexMgr_PadConditional(int size) { return size; }
qboolean TexMgr_UsesFilterOverride(void) { return false; }
void TexMgr_ReloadImage(gltexture_t *t, int shirt, int pants) {}
void TexMgr_NewGame(void) {}

void TexMgr_Init(void)
{
    byte *pal = COM_LoadHunkFile("gfx/palette.lmp", NULL);
    if (!pal || com_filesize != 768)
        Sys_Error("Missing or invalid palette");
    for (int i = 0; i < 256; ++i) {
        d_8to24table[i] = pal[3*i] | pal[3*i+1] << 8 | pal[3*i+2] << 16 | 0xff000000u;
        if (i >= 224)
            SetBit(is_fullbright, i);
    }
    uint32_t white = 0xffffffff;
    whitetexture = TexMgr_LoadImage(NULL, "white", 1, 1, SRC_RGBA, (byte *)&white, "", 0, TEXPREF_PERSIST);
}

void R_Shutdown(void)
{
    Mesh_DeleteVertexBuffers();
    free_textures(NULL, true);
}

void R_Init(void)
{
#define REGISTER(name, value) Cvar_RegisterVariable(&name);
    SETTINGS(REGISTER)
    Fog_Init();
    R_InitParticles();
}

void R_RenderView(void)
{
    ++r_framecount;
    IW_View(&r_refdef);
}

static alphamode_t alpha;
alphamode_t R_GetAlphaMode(void) { return alpha; }
alphamode_t R_GetEffectiveAlphaMode(void) { return alpha; }
void R_SetAlphaMode(alphamode_t mode) { alpha = mode; }
void R_ClearBoundingBoxes(void) { VEC_CLEAR(bbox_linked); }
void R_NewGame(void) {}
void R_NewMap(void) { Fog_NewMap(); }
void R_TranslatePlayerSkin(int player) {}
void R_TranslateNewPlayerSkin(int player) {}
void Sky_ClearAll(void) {}
void Sky_LoadSkyBox(const char *name) {}
void Sky_LoadTexture(qmodel_t *model, texture_t *texture) {}
void Sky_LoadTextureQ64(qmodel_t *model, texture_t *texture) {}
