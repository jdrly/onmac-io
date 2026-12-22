#include "quakedef.h"

qboolean use_simd;

refdef_t r_refdef;
int r_framecount, d_lightstylevalue[256];
vec3_t r_origin, vpn, vright, vup;
mplane_t frustum[4];
float r_matviewproj[16];
float map_wateralpha, map_lavaalpha, map_telealpha, map_slimealpha, map_fallbackalpha;

float gl_max_anisotropy = IW_MAX_ANISOTROPY;

#define SETTINGS(X) \
    X(gl_clear, "1") X(gl_polyblend, "1") X(gl_fullbrights, "1") X(gl_nocolors, "0") \
    X(r_dynamic, "1") X(r_flatlightstyles, "0") X(r_lerplightstyles, "1") X(gl_zfix, "1") X(gl_farclip, "65536") X(r_novis, "0") X(r_oldskyleaf, "0") X(r_litwater, "1") \
    X(r_drawentities, "1") X(r_drawviewmodel, "1") X(r_showskel, "0") \
    X(r_nolerp_list, "progs/flame.mdl,progs/flame2.mdl,progs/braztall.mdl,progs/brazshrt.mdl,progs/longtrch.mdl,progs/flame_pyre.mdl,progs/v_saw.mdl,progs/v_xfist.mdl,progs/h2stuff/newfire.mdl") \
    X(r_noshadow_list, "progs/flame2.mdl,progs/flame.mdl,progs/bolt1.mdl,progs/bolt2.mdl,progs/bolt3.mdl,progs/laser.mdl") \
    X(r_showfields, "0") X(r_showfields_align, "1")
#define DEFINE(name, value) cvar_t name = {#name, value, CVAR_NONE};
SETTINGS(DEFINE)
cvar_t r_scale = {"r_scale", "1", CVAR_ARCHIVE}, r_dither = {"r_dither", "1.0", CVAR_ARCHIVE};
cvar_t r_softemu_metric = {"r_softemu_metric", "-1", CVAR_ARCHIVE};
cvar_t gl_overbright_models = {"gl_overbright_models", "1", CVAR_ARCHIVE};
cvar_t r_lerpmodels = {"r_lerpmodels", "1", CVAR_ARCHIVE}, r_lerpmove = {"r_lerpmove", "1", CVAR_ARCHIVE};
cvar_t r_oit = {"r_oit", "1", CVAR_ARCHIVE}, r_alphasort = {"r_alphasort", "1", CVAR_ARCHIVE};
cvar_t r_wateralpha = {"r_wateralpha", "1", CVAR_ARCHIVE};
cvar_t r_lavaalpha = {"r_lavaalpha", "0"}, r_telealpha = {"r_telealpha", "0"}, r_slimealpha = {"r_slimealpha", "0"};

static const struct {
    cvar_t *setting;
    float *alpha;
    int surfaces;
    const char *key, *vised;
} liquids[] = {
    {&r_wateralpha, &map_wateralpha, SURF_DRAWWATER, "wateralpha", "water"},
    {&r_lavaalpha, &map_lavaalpha, SURF_DRAWLAVA, "lavaalpha", "lava"},
    {&r_telealpha, &map_telealpha, SURF_DRAWTELE, "telealpha", "tele"},
    {&r_slimealpha, &map_slimealpha, SURF_DRAWSLIME, "slimealpha", "slime"},
};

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

static void set_model_flags(cvar_t *setting)
{
    for (int i = 0; i < MAX_MODELS; ++i)
        Mod_SetExtraFlags(cl.model_precache[i]);
}

static void set_liquid_alpha(cvar_t *setting)
{
    for (unsigned i = 0; i < Q_COUNTOF(liquids); ++i) {
        if (liquids[i].setting != setting)
            continue;
        qboolean translucent = setting->value < 1 && (setting->value || setting == &r_wateralpha);
        if (translucent && cls.signon == SIGNONS && cl.worldmodel &&
            !(cl.worldmodel->contentstransparent & liquids[i].surfaces))
            Con_Warning("Map does not appear to be %s-vised\n", liquids[i].vised);
        *liquids[i].alpha = setting->value;
    }
    map_fallbackalpha = r_wateralpha.value;
}

static void read_liquid_alphas(void)
{
    map_fallbackalpha = r_wateralpha.value;
    for (unsigned i = 0; i < Q_COUNTOF(liquids); ++i)
        *liquids[i].alpha = cl.worldmodel->contentstransparent & liquids[i].surfaces ? liquids[i].setting->value : 1;
    const char *data = COM_Parse(cl.worldmodel->entities);
    if (!data || *com_token != '{')
        return;
    while ((data = COM_Parse(data)) && *com_token != '}') {
        char key[128];
        q_strlcpy(key, com_token + (*com_token == '_'), sizeof(key));
        for (size_t length = strlen(key); length && key[length - 1] == ' ';)
            key[--length] = 0;
        if (!(data = COM_ParseEx(data, CPE_ALLOWTRUNC)))
            return;
        for (unsigned i = 0; i < Q_COUNTOF(liquids); ++i)
            if (!strcmp(key, liquids[i].key))
                *liquids[i].alpha = atof(com_token);
    }
}

static void recolor_players(cvar_t *setting)
{
    if (cls.state == ca_connected && cls.signon == SIGNONS)
        for (int i = 0; i < cl.maxclients; ++i)
            R_TranslatePlayerSkin(i);
}

void R_Init(void)
{
#define REGISTER(name, value) Cvar_RegisterVariable(&name);
    SETTINGS(REGISTER)
    Cvar_SetCallback(&gl_fullbrights, reload_fullbrights);
    Cvar_SetCallback(&gl_nocolors, recolor_players);
    Cvar_SetCallback(&r_nolerp_list, set_model_flags);
    Cvar_SetCallback(&r_noshadow_list, set_model_flags);
    Cvar_RegisterVariable(&r_scale);
    Cvar_RegisterVariable(&r_waterwarp);
    Cvar_RegisterVariable(&r_dither);
    Cvar_RegisterVariable(&r_softemu_metric);
    Cvar_RegisterVariable(&gl_overbright_models);
    Cvar_RegisterVariable(&r_lerpmodels);
    Cvar_RegisterVariable(&r_lerpmove);
    Cvar_RegisterVariable(&r_oit);
    Cvar_RegisterVariable(&r_alphasort);
    for (unsigned i = 0; i < Q_COUNTOF(liquids); ++i) {
        Cvar_RegisterVariable(liquids[i].setting);
        Cvar_SetCallback(liquids[i].setting, set_liquid_alpha);
    }
    Sky_Init();
    Fog_Init();
    R_InitParticles();
    R_InitDebug();
}

alphamode_t R_GetAlphaMode(void)
{
    return r_oit.value ? ALPHAMODE_OIT : r_alphasort.value ? ALPHAMODE_SORTED : ALPHAMODE_BASIC;
}

alphamode_t R_GetEffectiveAlphaMode(void)
{
    return map_checks.value ? ALPHAMODE_BASIC : R_GetAlphaMode();
}

void R_SetAlphaMode(alphamode_t mode)
{
    Cvar_SetValueQuick(&r_oit, mode == ALPHAMODE_OIT);
    if (mode != ALPHAMODE_OIT)
        Cvar_SetValueQuick(&r_alphasort, mode == ALPHAMODE_SORTED);
}

void R_NewGame(void) { memset(playertextures, 0, sizeof(playertextures)); }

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
    Sky_NewMap();
    Fog_NewMap();
    read_liquid_alphas();
    R_ParseEntityLights();
    VEC_CLEAR(r_pointfile);
    if ((developer.value || map_checks.value) && !cl.worldmodel->visdata && COM_FileExists(va("maps/%s.pts", cl.mapname), NULL))
        Cbuf_AddText("pointfile leak\n");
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
    playertextures[player] = NULL;
    if (!model || model->type != mod_alias)
        return;
    aliashdr_t *header = Mod_Extradata(model);
    int skin = entity->skinnum >= 0 && entity->skinnum < header->numskins ? entity->skinnum : 0;
    const gltexture_t *base = header->gltextures[skin][0];
    if (!base || base->source_format != SRC_INDEXED)
        return;
    byte *pixels = header->texels[skin] ? (byte *)header + header->texels[skin] : NULL;
    playertextures[player] = TexMgr_LoadImage(model, va("player_%d", player), header->skinwidth, header->skinheight, base->source_format,
        pixels, base->source_file, base->source_offset, TEXPREF_PAD | TEXPREF_OVERWRITE);
    R_TranslatePlayerSkin(player);
}
