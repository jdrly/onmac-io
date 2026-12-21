#include "quakedef.h"

viddef_t vid;
modestate_t modestate;
vmode_t modelist[MAX_MODE_LIST] = {{640, 480, 60, 32}};
int nummodes = 1;
qboolean scr_skipupdate;
qboolean use_simd;
static SDL_Window *window;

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
    X(vid_width, "640") X(vid_height, "480") X(vid_refreshrate, "60") \
    X(vid_fullscreen, "0") X(vid_borderless, "0") X(vid_vsync, "0") \
    X(vid_gamma, "1") X(vid_contrast, "1") X(vid_fsaa, "1") X(vid_fsaamode, "0") \
    X(gl_texture_anisotropy, "1") X(gl_clear, "1") X(gl_polyblend, "1") \
    X(r_dynamic, "1") X(r_novis, "0") X(r_scale, "1") X(r_lerpmodels, "1") \
    X(r_lerpmove, "1") X(r_nolerp_list, "") X(r_noshadow_list, "") \
    X(r_softemu, "0") X(r_softemu_mdl_warp, "0") X(r_showfields, "0") X(r_showfields_align, "1")
#define DEFINE(name, value) cvar_t name = {#name, value, CVAR_NONE};
SETTINGS(DEFINE)

void VID_RecalcConsoleSize(void)
{
    vid.conwidth = vid.width;
    vid.conheight = vid.height;
    vid.recalc_refdef = true;
}

void VID_RecalcInterfaceSize(void)
{
    vid.guiwidth = vid.width;
    vid.guiheight = vid.height;
    vid.guipixelaspect = 1;
    VID_RecalcConsoleSize();
}

static void unlock(void) {}

void VID_Init(void)
{
#define REGISTER(name, value) Cvar_RegisterVariable(&name);
    SETTINGS(REGISTER)
    Cmd_AddCommand("vid_unlock", unlock);
    if (SDL_InitSubSystem(SDL_INIT_VIDEO) < 0)
        Sys_Error("SDL video: %s", SDL_GetError());
    window = SDL_CreateWindow("Ironwail", 0, 0, modelist[0].width, modelist[0].height, SDL_WINDOW_HIDDEN);
    if (!window)
        Sys_Error("SDL window: %s", SDL_GetError());
    SDL_GetWindowSize(window, &vid.width, &vid.height);
    vid.colormap = host_colormap;
    vid.maxscale = 1;
    vid.refreshrate = modelist[0].refreshrate;
    modestate = MS_WINDOWED;
    VID_RecalcInterfaceSize();
}

void *VID_GetWindow(void) { return window; }
void VID_SetWindowTitle(const char *title) { SDL_SetWindowTitle(window, title); }
qboolean VID_HasMouseOrInputFocus(void) { return false; }
qboolean VID_IsMinimized(void) { return false; }
void VID_Lock(void) {}
void VID_Toggle(void) {}
void VID_SyncCvars(void) {}
void VID_SetMouseCursor(mousecursor_t cursor) {}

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

void VID_Shutdown(void)
{
    if (!window)
        return;
    Mesh_DeleteVertexBuffers();
    free_textures(NULL, true);
    SDL_DestroyWindow(window);
    window = NULL;
    SDL_QuitSubSystem(SDL_INIT_VIDEO);
    if (!host_parms->errstate && !IW_Finish())
        Sys_Error("iwmtl: live=%u errors=%u", iw.live, iw.errors);
}

void R_Init(void)
{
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
