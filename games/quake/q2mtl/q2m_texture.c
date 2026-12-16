/*
 * Forked from Q2PRO src/refresh/texture.c
 * Upstream-Commit: 601a8df8433b0c50dbbe37c0716c3793fff140a7
 * Upstream-SHA256: 6045c897212d48421f4db7eaf4fadda24d591975627bd0db3aa071070c78c368
 *
 * Copyright (C) 1997-2001 Id Software, Inc.
 * Copyright (C) 2003-2006 Andrey Nazarov
 * Copyright (C) 2026 QL on Mac contributors
 *
 * This program is free software; you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation; either version 2 of the License, or
 * (at your option) any later version.
 */

#include "gl.h"
#include "common/prompt.h"

#include <stdlib.h>

static uint8_t gl_filter_min;
static uint8_t gl_filter_mip;
static uint8_t gl_filter_max;
static uint8_t gl_filter_anisotropy;

static int upload_width;
static int upload_height;
static bool upload_alpha;

static cvar_t *gl_noscrap;
static cvar_t *gl_round_down;
static cvar_t *gl_picmip;
static cvar_t *gl_downsample_skins;
static cvar_t *gl_gamma_scale_pics;
static cvar_t *gl_bilerp_chars;
static cvar_t *gl_bilerp_pics;
static cvar_t *gl_bilerp_skies;
static cvar_t *gl_upscale_pcx;
static cvar_t *gl_texturemode;
static cvar_t *gl_texturebits;
static cvar_t *gl_anisotropy;
static cvar_t *gl_saturation;
static cvar_t *gl_gamma;
static cvar_t *gl_invert;
static cvar_t *gl_partshape;
static cvar_t *gl_cubemaps;

cvar_t *gl_intensity;

static struct {
    int   size;
    byte *faces[6];
    uint8_t mask;
} sky_cube_stage;

static int GL_UpscaleLevel(int width, int height, imagetype_t type, imageflags_t flags);
static q2m_sampler_t make_sampler(imagetype_t type, imageflags_t flags, int max_level, float lod_bias);
static q2m_sampler_t make_cubemap_sampler(void);
static void GL_UploadTexture2D(uint32_t tex_id, q2m_tex_kind_t kind, byte *data, int width, int height, imagetype_t type, imageflags_t flags);
static float GL_UpscaleTexture2D(uint32_t tex_id, q2m_tex_kind_t kind, byte *data, int width, int height, int maxlevel, imagetype_t type, imageflags_t flags);
static void GL_InitRawTexture(void);

static struct {
    int   max_level;
    float lod_bias;
} image_lod[MAX_RIMAGES];

static int   scrap_max_level;
static float scrap_lod_bias;

typedef struct {
    const char *name;
    uint8_t min_filter;
    uint8_t mip_filter;
    uint8_t mag_filter;
} q2m_filter_mode_t;

static const q2m_filter_mode_t filterModes[] = {
    { "GL_NEAREST",                Q2M_FILTER_NEAREST, Q2M_MIP_NONE,    Q2M_FILTER_NEAREST },
    { "GL_LINEAR",                 Q2M_FILTER_LINEAR,  Q2M_MIP_NONE,    Q2M_FILTER_LINEAR  },
    { "GL_NEAREST_MIPMAP_NEAREST", Q2M_FILTER_NEAREST, Q2M_MIP_NEAREST, Q2M_FILTER_NEAREST },
    { "GL_LINEAR_MIPMAP_NEAREST",  Q2M_FILTER_LINEAR,  Q2M_MIP_NEAREST, Q2M_FILTER_LINEAR  },
    { "GL_NEAREST_MIPMAP_LINEAR",  Q2M_FILTER_NEAREST, Q2M_MIP_LINEAR,  Q2M_FILTER_NEAREST },
    { "GL_LINEAR_MIPMAP_LINEAR",   Q2M_FILTER_LINEAR,  Q2M_MIP_LINEAR,  Q2M_FILTER_LINEAR  },
    { "MAG_NEAREST",               Q2M_FILTER_LINEAR,  Q2M_MIP_LINEAR,  Q2M_FILTER_NEAREST },
};

static const int numFilterModes = q_countof(filterModes);

static void free_sky_cube_stage(void)
{
    for (int i = 0; i < 6; i++) {
        free(sky_cube_stage.faces[i]);
        sky_cube_stage.faces[i] = NULL;
    }
    sky_cube_stage.size = 0;
    sky_cube_stage.mask = 0;
}

static q2m_sampler_t make_sampler(imagetype_t type, imageflags_t flags, int max_level, float lod_bias)
{
    q2m_sampler_t s;
    memset(&s, 0, sizeof(s));

    if (type == IT_WALL || type == IT_SKIN) {
        s.min_filter = gl_filter_min;
        s.mip_filter = gl_filter_mip;
        s.mag_filter = gl_filter_max;
        s.max_aniso  = gl_filter_anisotropy ? gl_filter_anisotropy : 1;
    } else {
        bool nearest;

        if (flags & IF_NEAREST) {
            nearest = true;
        } else if (type == IT_FONT) {
            nearest = (gl_bilerp_chars->integer == 0);
        } else if (type == IT_PIC) {
            if (flags & IF_SCRAP)
                nearest = (gl_bilerp_pics->integer == 0 || gl_bilerp_pics->integer == 1);
            else
                nearest = (gl_bilerp_pics->integer == 0);
        } else if (type == IT_SKY) {
            nearest = (gl_bilerp_skies->integer == 0);
        } else {
            nearest = false;
        }

        s.min_filter = nearest ? Q2M_FILTER_NEAREST : Q2M_FILTER_LINEAR;
        s.mag_filter = nearest ? Q2M_FILTER_NEAREST : Q2M_FILTER_LINEAR;
        s.mip_filter = (flags & IF_UPSCALED) ? Q2M_MIP_NEAREST : Q2M_MIP_NONE;
        s.max_aniso  = 1;
    }

    s.wrap = (type == IT_WALL || type == IT_SKIN || (flags & IF_REPEAT)) ? Q2M_WRAP_REPEAT : Q2M_WRAP_CLAMP;
    s.max_level = (uint8_t)Q_clip(max_level, 0, 15);
    s.lod_bias_q4 = (int8_t)Q_clip((int)(lod_bias * 16.0f), -128, 127);
    return s;
}

static q2m_sampler_t make_cubemap_sampler(void)
{
    q2m_sampler_t s;
    memset(&s, 0, sizeof(s));
    uint8_t f = gl_bilerp_skies->integer ? Q2M_FILTER_LINEAR : Q2M_FILTER_NEAREST;
    s.min_filter = f;
    s.mag_filter = f;
    s.mip_filter = Q2M_MIP_NONE;
    s.wrap = Q2M_WRAP_CLAMP;
    s.max_aniso = 1;
    return s;
}

static void update_image_params(unsigned mask)
{
    const image_t *image;

    for (int i = 0; i < r_numImages; i++) {
        image = &r_images[i];
        if (!image->name[0])
            continue;
        if (!(mask & BIT(image->type)))
            continue;
        if (!image->texnum)
            continue;

        if (image->flags & IF_CUBEMAP) {
            q2m_tex_set_sampler(image->texnum, make_cubemap_sampler());
        } else {
            int ml = (image->flags & IF_SCRAP) ? scrap_max_level : image_lod[i].max_level;
            float bias = (image->flags & IF_SCRAP) ? scrap_lod_bias : image_lod[i].lod_bias;
            q2m_sampler_t s = make_sampler(image->type, image->flags, ml, bias);
            q2m_tex_set_sampler(image->texnum, s);
            if (image->texnum2)
                q2m_tex_set_sampler(image->texnum2, s);
        }
    }
}

static void gl_texturemode_changed(cvar_t *self)
{
    int i;

    for (i = 0; i < numFilterModes; i++)
        if (!Q_stricmp(filterModes[i].name, self->string))
            break;

    if (i == numFilterModes) {
        Com_WPrintf("Bad texture mode: %s\n", self->string);
        Cvar_Reset(self);
        gl_filter_min = Q2M_FILTER_LINEAR;
        gl_filter_mip = Q2M_MIP_LINEAR;
        gl_filter_max = Q2M_FILTER_LINEAR;
    } else {
        gl_filter_min = filterModes[i].min_filter;
        gl_filter_mip = filterModes[i].mip_filter;
        gl_filter_max = filterModes[i].mag_filter;
    }

    update_image_params(BIT(IT_WALL) | BIT(IT_SKIN));
}

static void gl_texturemode_g(genctx_t *ctx)
{
    ctx->ignorecase = true;
    for (int i = 0; i < numFilterModes; i++)
        Prompt_AddMatch(ctx, filterModes[i].name);
}

static void gl_anisotropy_changed(cvar_t *self)
{
    gl_filter_anisotropy = (uint8_t)Cvar_ClampInteger(self, 1, 16);
    update_image_params(BIT(IT_WALL) | BIT(IT_SKIN));
}

static void gl_bilerp_chars_changed(cvar_t *self)
{
    (void)self;
    update_image_params(BIT(IT_FONT));
}

static void gl_bilerp_pics_changed(cvar_t *self)
{
    (void)self;
    update_image_params(BIT(IT_PIC));
    if (TEXNUM_SCRAP)
        q2m_tex_set_sampler(TEXNUM_SCRAP, make_sampler(IT_PIC, IF_SCRAP, scrap_max_level, scrap_lod_bias));
    if (TEXNUM_RAW)
        q2m_tex_set_sampler(TEXNUM_RAW, make_sampler(IT_PIC, IF_NONE, 0, 0.0f));
}

static void gl_bilerp_skies_changed(cvar_t *self)
{
    (void)self;
    update_image_params(BIT(IT_SKY));
}

static void IMG_ResampleTexture(const byte *in, int inwidth, int inheight,
                                byte *out, int outwidth, int outheight)
{
    int         i, j;
    const byte  *inrow1, *inrow2;
    unsigned    frac, fracstep;
    unsigned    p1[MAX_TEXTURE_SIZE], p2[MAX_TEXTURE_SIZE];
    const byte  *pix1, *pix2, *pix3, *pix4;
    float       heightScale;

    Q_assert(outwidth <= MAX_TEXTURE_SIZE);
    fracstep = inwidth * 0x10000 / outwidth;

    frac = fracstep >> 2;
    for (i = 0; i < outwidth; i++) {
        p1[i] = 4 * (frac >> 16);
        frac += fracstep;
    }
    frac = 3 * (fracstep >> 2);
    for (i = 0; i < outwidth; i++) {
        p2[i] = 4 * (frac >> 16);
        frac += fracstep;
    }

    heightScale = (float)inheight / outheight;
    inwidth <<= 2;
    for (i = 0; i < outheight; i++) {
        inrow1 = in + inwidth * (int)((i + 0.25f) * heightScale);
        inrow2 = in + inwidth * (int)((i + 0.75f) * heightScale);
        for (j = 0; j < outwidth; j++) {
            pix1 = inrow1 + p1[j];
            pix2 = inrow1 + p2[j];
            pix3 = inrow2 + p1[j];
            pix4 = inrow2 + p2[j];
            out[0] = (pix1[0] + pix2[0] + pix3[0] + pix4[0]) >> 2;
            out[1] = (pix1[1] + pix2[1] + pix3[1] + pix4[1]) >> 2;
            out[2] = (pix1[2] + pix2[2] + pix3[2] + pix4[2]) >> 2;
            out[3] = (pix1[3] + pix2[3] + pix3[3] + pix4[3]) >> 2;
            out += 4;
        }
    }
}

static void IMG_MipMap(byte *out, const byte *in, int width, int height)
{
    int     i, j;

    width <<= 2;
    height >>= 1;
    for (i = 0; i < height; i++, in += width) {
        for (j = 0; j < width; j += 8, out += 4, in += 8) {
            out[0] = (in[0] + in[4] + in[width + 0] + in[width + 4]) >> 2;
            out[1] = (in[1] + in[5] + in[width + 1] + in[width + 5]) >> 2;
            out[2] = (in[2] + in[6] + in[width + 2] + in[width + 6]) >> 2;
            out[3] = (in[3] + in[7] + in[width + 3] + in[width + 7]) >> 2;
        }
    }
}

#define SCRAP_BLOCK_WIDTH       256
#define SCRAP_BLOCK_HEIGHT      256

static uint16_t scrap_inuse[SCRAP_BLOCK_WIDTH];
static byte scrap_data[SCRAP_BLOCK_WIDTH * SCRAP_BLOCK_HEIGHT * 4];
static bool scrap_dirty;

#define Scrap_AllocBlock(w, h, s, t) \
    GL_AllocBlock(SCRAP_BLOCK_WIDTH, SCRAP_BLOCK_HEIGHT, scrap_inuse, w, h, s, t)

static void Scrap_Init(void)
{
    memset(scrap_inuse, 0, sizeof(scrap_inuse));
    memset(scrap_data, 0, sizeof(scrap_data));
    scrap_dirty = false;
    q2m_tex_define(TEXNUM_SCRAP, Q2M_TEX_DYNAMIC, SCRAP_BLOCK_WIDTH, SCRAP_BLOCK_HEIGHT, 1,
                   make_sampler(IT_PIC, IF_SCRAP, 0, 0.0f));
    q2m_tex_upload_level(TEXNUM_SCRAP, 0, scrap_data, SCRAP_BLOCK_WIDTH, SCRAP_BLOCK_HEIGHT);
}

void Scrap_Upload(void)
{
    byte *data;
    int maxlevel;

    if (!scrap_dirty)
        return;

    data = FS_AllocTempMem(sizeof(scrap_data));
    memcpy(data, scrap_data, sizeof(scrap_data));

    maxlevel = GL_UpscaleLevel(SCRAP_BLOCK_WIDTH, SCRAP_BLOCK_HEIGHT, IT_PIC, IF_SCRAP);
    if (maxlevel) {
        scrap_max_level = maxlevel;
        scrap_lod_bias = GL_UpscaleTexture2D(TEXNUM_SCRAP, Q2M_TEX_STATIC, data, SCRAP_BLOCK_WIDTH, SCRAP_BLOCK_HEIGHT, maxlevel, IT_PIC, IF_SCRAP | IF_UPSCALED);
    } else {
        scrap_max_level = 0;
        scrap_lod_bias = 0.0f;
        GL_UploadTexture2D(TEXNUM_SCRAP, Q2M_TEX_DYNAMIC, data, SCRAP_BLOCK_WIDTH, SCRAP_BLOCK_HEIGHT, IT_PIC, IF_SCRAP);
    }

    FS_FreeTempMem(data);
    scrap_dirty = false;
}

static byte gammatable[256];
static byte intensitytable[256];
static byte gammaintensitytable[256];
static float colorscale;
static bool lightscale;

static void GL_GrayScaleTexture(byte *in, int inwidth, int inheight, imagetype_t type, imageflags_t flags)
{
    int     i, count;
    byte    *p;
    float   r, g, b, y;

    if (type != IT_WALL)
        return;
    if (flags & IF_TURBULENT)
        return;
    if (colorscale == 1)
        return;

    p = in;
    count = inwidth * inheight;

    for (i = 0; i < count; i++, p += 4) {
        r = p[0];
        g = p[1];
        b = p[2];
        y = LUMINANCE(r, g, b);
        p[0] = y + (r - y) * colorscale;
        p[1] = y + (g - y) * colorscale;
        p[2] = y + (b - y) * colorscale;
    }
}

static void GL_LightScaleTexture(byte *in, int inwidth, int inheight, imagetype_t type, imageflags_t flags)
{
    int     i, count;
    byte    *p;

    (void)flags;

    if (r_config.flags & QVF_GAMMARAMP)
        return;
    if (!lightscale)
        return;

    p = in;
    count = inwidth * inheight;

    if (type == IT_WALL || type == IT_SKIN) {
        for (i = 0; i < count; i++, p += 4) {
            p[0] = gammaintensitytable[p[0]];
            p[1] = gammaintensitytable[p[1]];
            p[2] = gammaintensitytable[p[2]];
        }
    } else if (gl_gamma_scale_pics->integer) {
        for (i = 0; i < count; i++, p += 4) {
            p[0] = gammatable[p[0]];
            p[1] = gammatable[p[1]];
            p[2] = gammatable[p[2]];
        }
    }
}

static void GL_ColorInvertTexture(byte *in, int inwidth, int inheight, imagetype_t type, imageflags_t flags)
{
    int     i, count;
    byte    *p;

    if (type != IT_WALL)
        return;
    if (flags & IF_TURBULENT)
        return;
    if (!gl_invert->integer)
        return;

    p = in;
    count = inwidth * inheight;

    for (i = 0; i < count; i++, p += 4) {
        p[0] = 255 - p[0];
        p[1] = 255 - p[1];
        p[2] = 255 - p[2];
    }
}

static bool GL_TextureHasAlpha(const byte *data, int width, int height)
{
    int count = width * height;
    for (int i = 0; i < count; i++, data += 4)
        if (data[3] != 255)
            return true;
    return false;
}

static bool GL_MakePowerOfTwo(int *width, int *height)
{
    if (!(*width & (*width - 1)) && !(*height & (*height - 1)))
        return true;

    if (gl_config.caps & QGL_CAP_TEXTURE_NON_POWER_OF_TWO)
        return false;

    *width = Q_npot32(*width);
    *height = Q_npot32(*height);
    return false;
}

static void GL_ClampTextureSize(int *width, int *height)
{
    while (*width > gl_config.max_texture_size ||
           *height > gl_config.max_texture_size) {
        *width >>= 1;
        *height >>= 1;
    }

    if (*width < 1)
        *width = 1;
    if (*height < 1)
        *height = 1;
}

static int calc_mip_levels(int w, int h)
{
    int levels = 1;
    while (w > 1 || h > 1) {
        if (w > 1) w >>= 1;
        if (h > 1) h >>= 1;
        levels++;
    }
    return levels;
}

static byte *process_level(byte *data, int width, int height, imagetype_t type, imageflags_t flags,
                           int *out_w, int *out_h, bool *out_temp)
{
    byte *scaled;
    int scaled_width = width;
    int scaled_height = height;
    bool power_of_two = GL_MakePowerOfTwo(&scaled_width, &scaled_height);

    if (type == IT_WALL || (type == IT_SKIN && gl_downsample_skins->integer)) {
        if (gl_round_down->integer) {
            if (scaled_width > width)
                scaled_width >>= 1;
            if (scaled_height > height)
                scaled_height >>= 1;
        }

        int shift = Cvar_ClampInteger(gl_picmip, 0, 31);
        scaled_width >>= shift;
        scaled_height >>= shift;
    }

    GL_ClampTextureSize(&scaled_width, &scaled_height);
    upload_width = scaled_width;
    upload_height = scaled_height;

    GL_GrayScaleTexture(data, width, height, type, flags);
    GL_LightScaleTexture(data, width, height, type, flags);
    GL_ColorInvertTexture(data, width, height, type, flags);

    *out_temp = false;
    if (scaled_width == width && scaled_height == height) {
        scaled = data;
    } else if (power_of_two) {
        scaled = data;
        while (width > scaled_width || height > scaled_height) {
            IMG_MipMap(scaled, scaled, width, height);
            width >>= 1;
            height >>= 1;
        }
    } else {
        scaled = FS_AllocTempMem(scaled_width * scaled_height * 4);
        IMG_ResampleTexture(data, width, height, scaled, scaled_width, scaled_height);
        *out_temp = true;
    }

    if (flags & IF_TRANSPARENT) {
        upload_alpha = true;
    } else if (flags & IF_OPAQUE) {
        upload_alpha = false;
    } else {
        upload_alpha = GL_TextureHasAlpha(scaled, scaled_width, scaled_height);
    }

    *out_w = scaled_width;
    *out_h = scaled_height;
    return scaled;
}

static void GL_UploadTexture2D(uint32_t tex_id, q2m_tex_kind_t kind, byte *data, int width, int height, imagetype_t type, imageflags_t flags)
{
    int sw = 0, sh = 0;
    bool temp = false;
    byte *scaled = process_level(data, width, height, type, flags, &sw, &sh, &temp);

    bool want_mips = (type == IT_WALL || type == IT_SKIN);
    int levels = want_mips ? calc_mip_levels(sw, sh) : 1;
    q2m_sampler_t sampler = make_sampler(type, flags, 0, 0.0f);

    q2m_tex_define(tex_id, kind, sw, sh, levels, sampler);
    if (kind == Q2M_TEX_DYNAMIC && q2m_cmd_in_frame())
        q2m_tex_update(tex_id, 0, 0, sw, sh, sw * 4, scaled);
    else
        q2m_tex_upload_level(tex_id, 0, scaled, sw, sh);
    c.texUploads++;

    if (want_mips && levels > 1) {
        int mw = sw;
        int mh = sh;
        byte *mip_buf = FS_AllocTempMem(mw * mh * 4);
        memcpy(mip_buf, scaled, mw * mh * 4);

        for (int level = 1; level < levels; level++) {
            int nw = max(1, mw >> 1);
            int nh = max(1, mh >> 1);
            if ((mw & 1) || (mh & 1) || mw < 2 || mh < 2) {
                byte *next_buf = FS_AllocTempMem(nw * nh * 4);
                IMG_ResampleTexture(mip_buf, mw, mh, next_buf, nw, nh);
                memcpy(mip_buf, next_buf, nw * nh * 4);
                FS_FreeTempMem(next_buf);
            } else {
                IMG_MipMap(mip_buf, mip_buf, mw, mh);
            }
            mw = nw;
            mh = nh;
            q2m_tex_upload_level(tex_id, level, mip_buf, mw, mh);
        }

        FS_FreeTempMem(mip_buf);
    }

    if (temp)
        FS_FreeTempMem(scaled);
}

static int GL_UpscaleLevel(int width, int height, imagetype_t type, imageflags_t flags)
{
    int maxlevel;

    if (type != IT_PIC && type != IT_FONT && type != IT_SPRITE)
        return 0;

    if (!(flags & (IF_PALETTED | IF_SCRAP)))
        return 0;

    GL_MakePowerOfTwo(&width, &height);

    maxlevel = Cvar_ClampInteger(gl_upscale_pcx, 0, 2);
    while (maxlevel) {
        int maxsize = gl_config.max_texture_size >> maxlevel;
        if (width <= maxsize && height <= maxsize)
            break;
        maxlevel--;
    }

    return maxlevel;
}

static float GL_UpscaleTexture2D(uint32_t tex_id, q2m_tex_kind_t kind, byte *data, int width, int height, int maxlevel, imagetype_t type, imageflags_t flags)
{
    byte *buffer = FS_AllocTempMem((width * height) << ((maxlevel + 1) * 2));
    int top_w = width << maxlevel;
    int top_h = height << maxlevel;
    int base_w = 0, base_h = 0;
    bool base_temp = false;
    float bias = 0.0f;

    q2m_sampler_t sampler = make_sampler(type, flags | IF_UPSCALED, maxlevel, 0.0f);
    q2m_tex_define(tex_id, kind, top_w, top_h, maxlevel + 1, sampler);

    if (maxlevel >= 2) {
        int lw = 0, lh = 0;
        bool ltemp = false;
        HQ4x_Render((uint32_t *)buffer, (uint32_t *)data, width, height);
        byte *s = process_level(buffer, width * 4, height * 4, type, flags, &lw, &lh, &ltemp);
        q2m_tex_upload_level(tex_id, maxlevel - 2, s, lw, lh);
        c.texUploads++;
        if (ltemp)
            FS_FreeTempMem(s);
    }

    if (maxlevel >= 1) {
        int lw = 0, lh = 0;
        bool ltemp = false;
        HQ2x_Render((uint32_t *)buffer, (uint32_t *)data, width, height);
        byte *s = process_level(buffer, width * 2, height * 2, type, flags, &lw, &lh, &ltemp);
        q2m_tex_upload_level(tex_id, maxlevel - 1, s, lw, lh);
        c.texUploads++;
        if (ltemp)
            FS_FreeTempMem(s);
    }

    FS_FreeTempMem(buffer);

    byte *base_s = process_level(data, width, height, type, flags, &base_w, &base_h, &base_temp);
    q2m_tex_upload_level(tex_id, maxlevel, base_s, base_w, base_h);
    c.texUploads++;
    if (base_temp)
        FS_FreeTempMem(base_s);

    if (upload_width != width || upload_height != height) {
        float du = upload_width / (float)width;
        float dv = upload_height / (float)height;
        bias = -log2f(max(du, dv));
        q2m_tex_set_sampler(tex_id, make_sampler(type, flags | IF_UPSCALED, maxlevel, bias));
    }

    return bias;
}

static const char gl_env_suf[6][3] = {
    "rt", "lf", "up", "dn", "bk", "ft"
};

static const byte gl_env_ofs[6][14] = {
    { 4, 3, 2, 1, 0, 1, 1, 0, 1, 2, 1, 1, 3, 1 },
    { 3, 4, 2, 1, 0, 1, 1, 0, 1, 2, 1, 1, 1, 3 },
    { 6, 1, 0, 0, 1, 0, 2, 0, 3, 0, 4, 0, 5, 0 },
    { 1, 6, 0, 0, 0, 1, 0, 2, 0, 3, 0, 4, 0, 5 },
    { 3, 2, 0, 0, 0, 1, 1, 0, 1, 1, 2, 0, 2, 1 },
    { 2, 3, 0, 0, 1, 0, 0, 1, 1, 1, 0, 2, 1, 2 },
};

#define PIX(x, y)   pic[(y) * n + (x)]

static void GL_RotateImageCW(uint32_t *pic, int n)
{
    for (int i = 0; i < n / 2; i++) {
        for (int j = i; j < n - i - 1; j++) {
            uint32_t temp             = PIX(i, j);
            PIX(i, j)                 = PIX(n - j - 1, i);
            PIX(n - j - 1, i)         = PIX(n - i - 1, n - j - 1);
            PIX(n - i - 1, n - j - 1) = PIX(j, n - i - 1);
            PIX(j, n - i - 1)         = temp;
        }
    }
}

static void GL_RotateImageCCW(uint32_t *pic, int n)
{
    for (int i = 0; i < n / 2; i++) {
        for (int j = i; j < n - i - 1; j++) {
            uint32_t temp             = PIX(i, j);
            PIX(i, j)                 = PIX(j, n - i - 1);
            PIX(j, n - i - 1)         = PIX(n - i - 1, n - j - 1);
            PIX(n - i - 1, n - j - 1) = PIX(n - j - 1, i);
            PIX(n - j - 1, i)         = temp;
        }
    }
}

#undef PIX

static bool GL_UploadSkyboxSide(image_t *image, byte *pic)
{
    int width = image->upload_width;
    int height = image->upload_height;
    int i;

    if (width != height)
        return false;

    Q_assert(image->baselen >= 2);
    const char *s = image->name + image->baselen - 2;

    for (i = 0; i < 6; i++)
        if (!memcmp(s, gl_env_suf[i], 2))
            break;
    Q_assert(i < 6);

    if (i == 2)
        GL_RotateImageCW((uint32_t *)pic, width);
    else if (i == 3)
        GL_RotateImageCCW((uint32_t *)pic, width);

    int sw = 0, sh = 0;
    bool temp = false;
    byte *scaled = process_level(pic, width, height, image->type, image->flags, &sw, &sh, &temp);

    if (sky_cube_stage.size != sw)
        free_sky_cube_stage();

    size_t face_bytes = (size_t)sw * (size_t)sh * 4u;
    free(sky_cube_stage.faces[i]);
    sky_cube_stage.faces[i] = (byte *)malloc(face_bytes);
    if (sky_cube_stage.faces[i]) {
        memcpy(sky_cube_stage.faces[i], scaled, face_bytes);
        sky_cube_stage.size = sw;
        sky_cube_stage.mask |= (uint8_t)(1u << i);
    }

    if (temp)
        FS_FreeTempMem(scaled);

    if (sky_cube_stage.mask == 0x3fu) {
        const void *faces[6];
        for (int k = 0; k < 6; k++)
            faces[k] = sky_cube_stage.faces[k];
        q2m_tex_cube_define(TEXNUM_CUBEMAP_DEFAULT, sw, faces, make_cubemap_sampler());
        sky_cube_stage.mask = 0;
    }

    c.texUploads++;
    image->upload_width = upload_width;
    image->upload_height = upload_height;
    return true;
}

static bool GL_UploadCubemap(image_t *image, byte *pic)
{
    int width = image->upload_width;
    int height = image->upload_height;
    const byte *ofs, *src;
    byte *dst;
    int i, s, t, size;

    if (image->flags & IF_TURBULENT)
        return GL_UploadSkyboxSide(image, pic);

    for (i = 0; i < (int)q_countof(gl_env_ofs); i++) {
        ofs = gl_env_ofs[i];
        if (width * ofs[1] == height * ofs[0])
            break;
    }
    if (i == (int)q_countof(gl_env_ofs))
        return false;

    image->texnum = q2m_tex_alloc();
    size = width / ofs[0];

    byte *face_bufs[6] = { 0 };
    const void *faces[6] = { 0 };
    int final_size = size;

    ofs += 2;
    for (i = 0; i < 6; i++, ofs += 2) {
        byte *raw = FS_AllocTempMem(size * size * 4);
        s = ofs[0] * size;
        t = ofs[1] * size;
        src = pic + ((t * width) + s) * 4;
        dst = raw;
        for (int j = 0; j < size; j++) {
            memcpy(dst, src, size * 4);
            src += width * 4;
            dst += size  * 4;
        }
        int sw = 0, sh = 0;
        bool temp = false;
        byte *scaled = process_level(raw, size, size, image->type, image->flags, &sw, &sh, &temp);
        final_size = sw;
        face_bufs[i] = FS_AllocTempMem(sw * sh * 4);
        memcpy(face_bufs[i], scaled, sw * sh * 4);
        faces[i] = face_bufs[i];
        if (temp)
            FS_FreeTempMem(scaled);
        FS_FreeTempMem(raw);
        c.texUploads++;
    }

    q2m_tex_cube_define(image->texnum, final_size, faces, make_cubemap_sampler());

    for (i = 0; i < 6; i++)
        FS_FreeTempMem(face_bufs[i]);

    return true;
}

static bool is_player_portrait(const char *name)
{
    if (Q_strncasecmp(name, "players/", 8))
        return false;

    const char *model = name + 8;
    const char *slash = strchr(model, '/');
    if (!slash || slash == model || strchr(slash + 1, '/'))
        return false;

    const char *file = slash + 1;
    const char *end = strrchr(file, '.');
    if (!end)
        end = file + strlen(file);
    return end - file > 2 && !Q_strncasecmp(end - 2, "_i", 2);
}

void IMG_Load(image_t *image, byte *pic)
{
    byte    *src, *dst;
    int     i, s, t, maxlevel;
    int     width, height;

    if (image->flags & IF_CUBEMAP) {
        if (GL_UploadCubemap(image, pic))
            return;
        Com_WPrintf("%s has bad aspect ratio for cubemap\n", image->name);
        image->flags &= ~IF_CUBEMAP;
    }

    width = image->upload_width;
    height = image->upload_height;

    bool portrait = image->type == IT_PIC && is_player_portrait(image->name);
    if (portrait)
        image->flags &= ~IF_SCRAP;

    if (image->type == IT_PIC && !portrait && width < 64 && height < 64 &&
        gl_noscrap->integer == 0 && Scrap_AllocBlock(width, height, &s, &t)) {
        src = pic;
        dst = &scrap_data[(t * SCRAP_BLOCK_WIDTH + s) * 4];
        for (i = 0; i < height; i++) {
            memcpy(dst, src, width * 4);
            src += width * 4;
            dst += SCRAP_BLOCK_WIDTH * 4;
        }

        image->texnum = TEXNUM_SCRAP;
        image->flags |= IF_SCRAP | IF_TRANSPARENT;
        image->sl = (s + 0.01f) / SCRAP_BLOCK_WIDTH;
        image->sh = (s + width - 0.01f) / SCRAP_BLOCK_WIDTH;
        image->tl = (t + 0.01f) / SCRAP_BLOCK_HEIGHT;
        image->th = (t + height - 0.01f) / SCRAP_BLOCK_HEIGHT;

        maxlevel = GL_UpscaleLevel(SCRAP_BLOCK_WIDTH, SCRAP_BLOCK_HEIGHT, IT_PIC, IF_SCRAP);
        if (maxlevel)
            image->flags |= IF_UPSCALED;

        scrap_dirty = true;
    } else {
        image->texnum = q2m_tex_alloc();
        ptrdiff_t idx = image - r_images;
        if (idx >= 0 && idx < MAX_RIMAGES) {
            image_lod[idx].max_level = 0;
            image_lod[idx].lod_bias = 0.0f;
        }

        if (portrait) {
            bool small = width <= 64 && height <= 64;
            bool hd_png = width >= 64 && height >= 64 && !Q_stricmp(COM_FileExtension(image->name), ".png");
            maxlevel = small && !hd_png && (image->flags & IF_PALETTED) ? 2 : 0;
        } else {
            maxlevel = GL_UpscaleLevel(width, height, image->type, image->flags);
        }
        if (maxlevel) {
            float bias = GL_UpscaleTexture2D(image->texnum, Q2M_TEX_STATIC, pic, width, height, maxlevel, image->type, image->flags);
            if (idx >= 0 && idx < MAX_RIMAGES) {
                image_lod[idx].max_level = maxlevel;
                image_lod[idx].lod_bias = bias;
            }
            image->flags |= IF_UPSCALED;
        } else {
            GL_UploadTexture2D(image->texnum, Q2M_TEX_STATIC, pic, width, height, image->type, image->flags);
        }

        if (upload_alpha)
            image->flags |= IF_TRANSPARENT;
        image->upload_width = upload_width << maxlevel;
        image->upload_height = upload_height << maxlevel;
        image->sl = 0;
        image->sh = 1;
        image->tl = 0;
        image->th = 1;
    }
}

void IMG_Unload(image_t *image)
{
    ptrdiff_t idx = image - r_images;
    if (idx >= 0 && idx < MAX_RIMAGES) {
        image_lod[idx].max_level = 0;
        image_lod[idx].lod_bias = 0.0f;
    }
    if (image->texnum && !(image->flags & IF_SCRAP)) {
        uint32_t tex[2] = { image->texnum, image->texnum2 };

        for (int i = 0; i < MAX_TMUS; i++)
            if (gls.texnums[i] == tex[0] || gls.texnums[i] == tex[1])
                gls.texnums[i] = 0;

        if (gls.texnumcube == tex[0])
            gls.texnumcube = 0;

        q2m_tex_free(tex[0]);
        if (tex[1])
            q2m_tex_free(tex[1]);
        image->texnum = image->texnum2 = 0;
    }
}

int IMG_ReadPixels(screenshot_t *s)
{
    const int bpp = 3;
    const int align = 4;

    if (r_config.width < 1 || r_config.height < 1)
        return Q_ERR(EINVAL);

    if (r_config.width > (INT_MAX - align + 1) / bpp)
        return Q_ERR(EOVERFLOW);

    int rowbytes = Q_ALIGN(r_config.width * bpp, align);
    if (r_config.height > INT_MAX / rowbytes)
        return Q_ERR(EOVERFLOW);

    int buf_size = rowbytes * r_config.height;

    s->bpp = bpp;
    s->rowbytes = rowbytes;
    s->pixels = R_Malloc(buf_size);
    s->width = r_config.width;
    s->height = r_config.height;

    if (q2m_read_pixels(0, 0, r_config.width, r_config.height, bpp, true, s->pixels) < 0)
        return Q_ERR_FAILURE;

    return Q_ERR_SUCCESS;
}

static void GL_BuildIntensityTable(void)
{
    int i, j;
    float f = Cvar_ClampValue(gl_intensity, 1, 5);

    if (gl_static.use_shaders || f == 1.0f) {
        for (i = 0; i < 256; i++)
            intensitytable[i] = i;
        j = 255;
    } else {
        for (i = 0; i < 256; i++)
            intensitytable[i] = min(i * f, 255);
        j = 255.0f / f;
    }

    gl_static.inverse_intensity_33 = MakeColor(j, j, j, 85);
    gl_static.inverse_intensity_66 = MakeColor(j, j, j, 170);
    gl_static.inverse_intensity_100 = MakeColor(j, j, j, 255);
}

static void GL_BuildGammaTables(void)
{
    int i;
    float inf, g = gl_gamma->value;

    if (g == 1.0f) {
        for (i = 0; i < 256; i++) {
            gammatable[i] = i;
            gammaintensitytable[i] = intensitytable[i];
        }
    } else {
        for (i = 0; i < 256; i++) {
            inf = 255 * pow((i + 0.5) / 255.5, g) + 0.5;
            gammatable[i] = min(inf, 255);
            gammaintensitytable[i] = intensitytable[gammatable[i]];
        }
    }
}

static void gl_gamma_changed(cvar_t *self)
{
    (void)self;
    GL_BuildGammaTables();
    if (r_config.flags & QVF_GAMMARAMP)
        q2m_set_gamma_lut(gammatable);
}

void GL_UpdateGammaRamp(void)
{
    if (!gl_gamma)
        return;

    if (r_config.flags & QVF_GAMMARAMP) {
        gl_gamma->changed = gl_gamma_changed;
        gl_gamma->flags &= ~CVAR_FILES;
        gl_gamma_changed(gl_gamma);
    } else {
        gl_gamma->changed = NULL;
        gl_gamma->flags |= CVAR_FILES;
        GL_BuildGammaTables();
        byte ident[256];
        for (int i = 0; i < 256; i++)
            ident[i] = (byte)i;
        q2m_set_gamma_lut(ident);
    }
}

static const byte dottexture[8][8] = {
    {0, 0, 0, 0, 0, 0, 0, 0},
    {0, 0, 1, 1, 0, 0, 0, 0},
    {0, 1, 1, 1, 1, 0, 0, 0},
    {0, 1, 1, 1, 1, 0, 0, 0},
    {0, 0, 1, 1, 0, 0, 0, 0},
    {0, 0, 0, 0, 0, 0, 0, 0},
    {0, 0, 0, 0, 0, 0, 0, 0},
    {0, 0, 0, 0, 0, 0, 0, 0},
};

static void GL_InitDefaultTexture(void)
{
    int i, j;
    byte pixels[8 * 8 * 4];
    byte *dst;
    image_t *ntx;

    dst = pixels;
    for (i = 0; i < 8; i++) {
        for (j = 0; j < 8; j++) {
            dst[0] = dottexture[i & 3][j & 3] * 255;
            dst[1] = 0;
            dst[2] = 0;
            dst[3] = 255;
            dst += 4;
        }
    }

    GL_UploadTexture2D(TEXNUM_DEFAULT, Q2M_TEX_STATIC, pixels, 8, 8, IT_WALL, IF_TURBULENT);

    ntx = R_NOTEXTURE;
    strcpy(ntx->name, "NOTEXTURE");
    ntx->width = ntx->upload_width = 8;
    ntx->height = ntx->upload_height = 8;
    ntx->type = IT_WALL;
    ntx->flags = 0;
    ntx->texnum = TEXNUM_DEFAULT;
    ntx->sl = 0;
    ntx->sh = 1;
    ntx->tl = 0;
    ntx->th = 1;
}

static void GL_InitParticleTexture(void)
{
    byte pixels[16 * 16 * 4];
    byte *dst;
    float x, y, f;
    int i, j;
    int shape = Cvar_ClampInteger(gl_partshape, 0, 2);
    int flags = IF_TRANSPARENT;

    if (shape == 0 || shape == 2) {
        dst = pixels;
        for (i = 0; i < 16; i++) {
            for (j = 0; j < 16; j++) {
                x = j - 16 / 2 + 0.5f;
                y = i - 16 / 2 + 0.5f;
                f = sqrtf(x * x + y * y);
                f = 1.0f - f / ((16 - shape) / 2 - 0.5f);
                f *= 1 << shape;
                dst[0] = 255;
                dst[1] = 255;
                dst[2] = 255;
                dst[3] = 255 * Q_clipf(f, 0, 1 - shape * 0.2f);
                dst += 4;
            }
        }
    } else {
        flags |= IF_NEAREST;
        memset(pixels, 0, sizeof(pixels));
        for (i = 3; i <= 12; i++) {
            for (j = 3; j <= 12; j++) {
                dst = pixels + (i * 16 + j) * 4;
                dst[0] = 255;
                dst[1] = 255;
                dst[2] = 255;
                dst[3] = 255 * 0.6f;
            }
        }
    }

    GL_UploadTexture2D(TEXNUM_PARTICLE, Q2M_TEX_STATIC, pixels, 16, 16, IT_SPRITE, flags);
}

static void GL_InitWhiteImage(void)
{
    uint32_t pixel;

    pixel = U32_WHITE;
    GL_UploadTexture2D(TEXNUM_WHITE, Q2M_TEX_STATIC, (byte *)&pixel, 1, 1, IT_SPRITE, IF_REPEAT | IF_NEAREST);

    pixel = U32_BLACK;
    GL_UploadTexture2D(TEXNUM_BLACK, Q2M_TEX_STATIC, (byte *)&pixel, 1, 1, IT_SPRITE, IF_REPEAT | IF_NEAREST);

    R_SHELLTEXTURE->texnum = TEXNUM_WHITE;
}

static void GL_InitBeamTexture(void)
{
    byte pixels[16 * 16 * 4];
    byte *dst;
    float f;
    int i, j;

    dst = pixels;
    for (i = 0; i < 16; i++) {
        for (j = 0; j < 16; j++) {
            f = abs(j - 16 / 2) - 0.5f;
            f = 1.0f - f / (16 / 2 - 2.5f);
            dst[0] = 255;
            dst[1] = 255;
            dst[2] = 255;
            dst[3] = 255 * Q_clipf(f, 0, 1);
            dst += 4;
        }
    }

    GL_UploadTexture2D(TEXNUM_BEAM, Q2M_TEX_STATIC, pixels, 16, 16, IT_SPRITE, IF_NONE);
}

static void GL_InitRawTexture(void)
{
    uint32_t pixel = U32_BLACK;
    q2m_tex_define(TEXNUM_RAW, Q2M_TEX_DYNAMIC, 1, 1, 1, make_sampler(IT_PIC, IF_NONE, 0, 0.0f));
    q2m_tex_upload_level(TEXNUM_RAW, 0, &pixel, 1, 1);
}

static void GL_InitCubemaps(void)
{
    gl_static.use_cubemaps = gl_static.use_shaders && gl_cubemaps->integer;
    if (!gl_static.use_cubemaps)
        return;

    uint32_t black = U32_BLACK;
    const void *faces[6] = { &black, &black, &black, &black, &black, &black };
    q2m_sampler_t s = make_cubemap_sampler();

    q2m_tex_cube_define(TEXNUM_CUBEMAP_DEFAULT, 1, faces, s);
    q2m_tex_cube_define(TEXNUM_CUBEMAP_BLACK, 1, faces, s);

    image_t *sky = R_SKYTEXTURE;
    strcpy(sky->name, "SKYTEXTURE");
    sky->type = IT_SKY;
    sky->flags = IF_CUBEMAP;
    sky->texnum = TEXNUM_CUBEMAP_DEFAULT;
}

bool GL_InitFramebuffers(void)
{
    int scene_w = 0, scene_h = 0;
    bool want_bloom = gl_bloom->integer != 0;

    if (gl_waterwarp->integer || want_bloom) {
        scene_w = glr.fd.width;
        scene_h = glr.fd.height;
    }

    if (!scene_w || !scene_h)
        return q2m_post_targets(0, 0, false);

    if (!q2m_post_targets(scene_w, scene_h, want_bloom))
        return false;

    q2m_tex_bind_post(TEXNUM_PP_SCENE, Q2M_POST_SCENE, Q2M_SAMPLER_LINEAR_CLAMP_NOMIP);
    if (want_bloom) {
        q2m_tex_bind_post(TEXNUM_PP_BLOOM, Q2M_POST_BLOOM, Q2M_SAMPLER_LINEAR_CLAMP_NOMIP);
        q2m_tex_bind_post(TEXNUM_PP_BLUR_0, Q2M_POST_BLUR_0, Q2M_SAMPLER_LINEAR_CLAMP_NOMIP);
        q2m_tex_bind_post(TEXNUM_PP_BLUR_1, Q2M_POST_BLUR_1, Q2M_SAMPLER_LINEAR_CLAMP_NOMIP);
    }

    return true;
}

static void gl_partshape_changed(cvar_t *self)
{
    (void)self;
    GL_InitParticleTexture();
}

void GL_InitImages(void)
{
    memset(image_lod, 0, sizeof(image_lod));
    scrap_max_level = 0;
    scrap_lod_bias = 0.0f;
    gl_bilerp_chars = Cvar_Get("gl_bilerp_chars", "0", 0);
    gl_bilerp_chars->changed = gl_bilerp_chars_changed;
    gl_bilerp_pics = Cvar_Get("gl_bilerp_pics", "1", 0);
    gl_bilerp_pics->changed = gl_bilerp_pics_changed;
    gl_bilerp_skies = Cvar_Get("gl_bilerp_skies", "1", 0);
    gl_bilerp_skies->changed = gl_bilerp_skies_changed;
    gl_texturemode = Cvar_Get("gl_texturemode", "GL_LINEAR_MIPMAP_LINEAR", CVAR_ARCHIVE);
    gl_texturemode->changed = gl_texturemode_changed;
    gl_texturemode->generator = gl_texturemode_g;
    gl_texturebits = Cvar_Get("gl_texturebits", "32", CVAR_ROM);
    Cvar_FullSet("gl_texturebits", "32", CVAR_ROM, FROM_CODE);
    gl_anisotropy = Cvar_Get("gl_anisotropy", "1", 0);
    gl_anisotropy->changed = gl_anisotropy_changed;
    gl_noscrap = Cvar_Get("gl_noscrap", "0", CVAR_FILES);
    gl_round_down = Cvar_Get("gl_round_down", "0", CVAR_FILES);
    gl_picmip = Cvar_Get("gl_picmip", "0", CVAR_FILES);
    gl_downsample_skins = Cvar_Get("gl_downsample_skins", "1", CVAR_FILES);
    gl_gamma_scale_pics = Cvar_Get("gl_gamma_scale_pics", "0", CVAR_FILES);
    gl_upscale_pcx = Cvar_Get("gl_upscale_pcx", "0", CVAR_FILES);
    gl_saturation = Cvar_Get("gl_saturation", "1", CVAR_FILES);
    gl_intensity = Cvar_Get("intensity", "2", 0);
    gl_invert = Cvar_Get("gl_invert", "0", CVAR_FILES);
    gl_gamma = Cvar_Get("vid_gamma", "1", CVAR_ARCHIVE);
    gl_partshape = Cvar_Get("gl_partshape", "0", 0);
    gl_partshape->changed = gl_partshape_changed;
    gl_cubemaps = Cvar_Get("gl_cubemaps", "0", CVAR_FILES);

    if (r_config.flags & QVF_GAMMARAMP) {
        gl_gamma->changed = gl_gamma_changed;
        gl_gamma->flags &= ~CVAR_FILES;
    } else {
        gl_gamma->flags |= CVAR_FILES;
    }

    gl_intensity->flags &= ~CVAR_FILES;

    gl_texturemode_changed(gl_texturemode);
    gl_anisotropy_changed(gl_anisotropy);

    IMG_Init();
    IMG_GetPalette();

    HQ2x_Init();

    GL_BuildIntensityTable();

    if (r_config.flags & QVF_GAMMARAMP)
        gl_gamma_changed(gl_gamma);
    else
        GL_BuildGammaTables();

    colorscale = Cvar_ClampValue(gl_saturation, 0, 1);
    lightscale = (gl_gamma->value != 1.0f);

    for (int i = 0; i < NUM_AUTO_TEXTURES; i++)
        gl_static.texnums[i] = q2m_tex_alloc();
    for (int i = 0; i < LM_MAX_LIGHTMAPS; i++) {
        lm.texnums[i] = q2m_tex_alloc();
        q2m_tex_mark_lightmap(lm.texnums[i]);
    }

    Scrap_Init();

    GL_InitDefaultTexture();
    GL_InitParticleTexture();
    GL_InitWhiteImage();
    GL_InitBeamTexture();
    GL_InitRawTexture();
    GL_InitCubemaps();

    GL_ShowErrors(__func__);
}

void GL_ShutdownImages(void)
{
    gl_bilerp_chars->changed = NULL;
    gl_bilerp_pics->changed = NULL;
    gl_bilerp_skies->changed = NULL;
    gl_texturemode->changed = NULL;
    gl_texturemode->generator = NULL;
    gl_anisotropy->changed = NULL;
    gl_gamma->changed = NULL;
    gl_partshape->changed = NULL;

    free_sky_cube_stage();

    for (int i = 0; i < NUM_AUTO_TEXTURES; i++) {
        if (gl_static.texnums[i])
            q2m_tex_free(gl_static.texnums[i]);
    }
    for (int i = 0; i < LM_MAX_LIGHTMAPS; i++) {
        if (lm.texnums[i])
            q2m_tex_free(lm.texnums[i]);
    }

    memset(gl_static.texnums, 0, sizeof(gl_static.texnums));
    memset(lm.texnums, 0, sizeof(lm.texnums));

    scrap_dirty = false;

    IMG_FreeAll();
    IMG_Shutdown();
}
