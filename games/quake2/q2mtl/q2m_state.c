/*
 * Forked from Q2PRO src/refresh/state.c (with backend uniform logic from src/refresh/shader.c)
 * Upstream-Commit: 601a8df8433b0c50dbbe37c0716c3793fff140a7
 * Upstream-SHA256: 5dbc2eb214a9b6ae064c813b5811f8aa87fe19213dd0ba6ca89f350fc857c152
 *
 * Copyright (C) 2003-2006 Andrey Nazarov
 * Copyright (C) 2018 Andrey Nazarov
 * Copyright (C) 2026 QL on Mac contributors
 *
 * This program is free software; you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation; either version 2 of the License, or
 * (at your option) any later version.
 */

#include "gl.h"

#define MAX_SIGMA   25
#define MAX_RADIUS  50

glState_t gls;

const mat4_t gl_identity = { [0] = 1, [5] = 1, [10] = 1, [15] = 1 };

static cvar_t *gl_bloom_sigma;
static q2m_blur_table_t g_blur_table;

static void sync_textures(void)
{
    q2m_cmd_set_textures(gls.texnums[TMU_TEXTURE],
                         gls.texnums[TMU_LIGHTMAP],
                         gls.texnums[TMU_GLOWMAP],
                         gls.texnumcube);
}

void GL_ForceTexture(glTmu_t tmu, uint32_t texnum)
{
    if (tmu >= MAX_TMUS)
        return;

    if (gls.texnums[tmu] == texnum)
        return;

    gls.texnums[tmu] = texnum;
    sync_textures();
    c.texSwitches++;
}

void GL_BindTexture(glTmu_t tmu, uint32_t texnum)
{
    if (tmu >= MAX_TMUS)
        return;

    if (gls.texnums[tmu] == texnum)
        return;

    gls.texnums[tmu] = texnum;
    sync_textures();
    c.texSwitches++;
}

void GL_ForceCubemap(uint32_t texnum)
{
    if (gls.texnumcube == texnum)
        return;

    gls.texnumcube = texnum;
    sync_textures();
    c.texSwitches++;
}

void GL_BindCubemap(uint32_t texnum)
{
    if (!gl_drawsky->integer)
        texnum = TEXNUM_CUBEMAP_BLACK;

    if (gls.texnumcube == texnum)
        return;

    gls.texnumcube = texnum;
    sync_textures();
    c.texSwitches++;
}

void GL_DeleteBuffers(GLsizei n, const uint32_t *buffers)
{
    for (int i = 0; i < n; i++) {
        if (!buffers[i])
            continue;
        q2m_buffer_free(buffers[i]);
        for (int j = 0; j < GLB_COUNT; j++) {
            if (gls.currentbuffer[j] == buffers[i])
                gls.currentbuffer[j] = 0;
        }
    }
}

void GL_ScrollPos(vec2_t scroll, glStateBits_t bits)
{
    float speed = 1.6f;

    if (bits & (GLS_SCROLL_X | GLS_SCROLL_Y))
        speed = 0.78125f;
    else if (bits & GLS_SCROLL_SLOW)
        speed = 0.5f;

    if (bits & GLS_SCROLL_FLIP)
        speed = -speed;

    speed *= glr.fd.time;

    if (bits & GLS_SCROLL_Y) {
        scroll[0] = 0;
        scroll[1] = speed;
    } else {
        scroll[0] = -speed;
        scroll[1] = 0;
    }
}

void GL_StateBits(glStateBits_t bits)
{
    glStateBits_t diff = bits ^ gls.state_bits;

    if ((diff & GLS_SCROLL_MASK) && (bits & GLS_SCROLL_ENABLE)) {
        GL_ScrollPos(gls.u_block.scroll, bits);
        gls.u_block_dirty = true;
    }

    gls.state_bits = bits;
    q2m_cmd_set_state(bits);
}

void GL_ArrayBits(glArrayBits_t bits)
{
    gls.array_bits = bits;
}

static void update_vp_matrix(void)
{
    GL_MultMatrix(gls.u_block.m_vp, gls.proj_matrix, gls.view_matrix);
    gls.u_block_dirty = true;
}

static void load_proj_matrix(const GLfloat *gl_proj)
{
    mat4_t remapped;
    memcpy(remapped, gl_proj, sizeof(remapped));

    for (int col = 0; col < 4; col++)
        remapped[col * 4 + 2] = 0.5f * gl_proj[col * 4 + 2] + 0.5f * gl_proj[col * 4 + 3];

    memcpy(gls.proj_matrix, remapped, sizeof(gls.proj_matrix));
    update_vp_matrix();
}

void GL_ForceMatrix(const GLfloat *matrix)
{
    memcpy(gls.view_matrix, matrix, sizeof(gls.view_matrix));
    gls.currentmatrix = matrix;
    update_vp_matrix();
}

void GL_LoadMatrix(const GLfloat *matrix)
{
    if (gls.currentmatrix != matrix)
        GL_ForceMatrix(matrix);
}

void GL_ForceLoadUniforms(void)
{
    q2m_cmd_set_uniforms(&gls.u_block, sizeof(gls.u_block));
    gls.u_block_dirty = false;
    c.uniformUploads++;
}

void GL_LoadUniforms(void)
{
    if (gls.u_block_dirty)
        GL_ForceLoadUniforms();
}

void GL_DepthRange(GLfloat n, GLfloat f)
{
    if (n == 0.0f && f == 0.0f)
        q2m_cmd_set_depth_range(Q2M_DEPTH_RANGE_OUTLINES);
    else if (f <= 0.25f)
        q2m_cmd_set_depth_range(Q2M_DEPTH_RANGE_HACK);
    else
        q2m_cmd_set_depth_range(Q2M_DEPTH_RANGE_FULL);
}

void GL_Ortho(GLfloat xmin, GLfloat xmax, GLfloat ymin, GLfloat ymax, GLfloat znear, GLfloat zfar)
{
    GLfloat width, height, depth;
    mat4_t matrix;

    width  = xmax - xmin;
    height = ymax - ymin;
    depth  = zfar - znear;

    matrix[ 0] = 2 / width;
    matrix[ 4] = 0;
    matrix[ 8] = 0;
    matrix[12] = -(xmax + xmin) / width;

    matrix[ 1] = 0;
    matrix[ 5] = 2 / height;
    matrix[ 9] = 0;
    matrix[13] = -(ymax + ymin) / height;

    matrix[ 2] = 0;
    matrix[ 6] = 0;
    matrix[10] = -2 / depth;
    matrix[14] = -(zfar + znear) / depth;

    matrix[ 3] = 0;
    matrix[ 7] = 0;
    matrix[11] = 0;
    matrix[15] = 1;

    load_proj_matrix(matrix);
}

static void setup_2d_uniforms(void)
{
    gls.u_block.time = glr.fd.time;
    gls.u_block.modulate = 1.0f;
    gls.u_block.add = 0.0f;
    gls.u_block.intensity = 1.0f;
    gls.u_block.intensity2 = 1.0f;

    gls.u_block.w_amp[0] = 0.0025f;
    gls.u_block.w_amp[1] = 0.0025f;
    gls.u_block.w_phase[0] = M_PIf * 10;
    gls.u_block.w_phase[1] = M_PIf * 10;
    gls.u_block_dirty = true;
}

void GL_Setup2D(void)
{
    q2m_cmd_set_viewport(0, 0, r_config.width, r_config.height);

    GL_Ortho(0, r_config.width, r_config.height, 0, -1, 1);
    draw.scale = 1;

    draw.colors[0].u32 = U32_WHITE;
    draw.colors[1].u32 = U32_WHITE;

    if (draw.scissor) {
        q2m_set_scissor_2d(NULL);
        draw.scissor = false;
    }

    setup_2d_uniforms();
    GL_ForceMatrix(gl_identity);
}

void GL_Frustum(GLfloat fov_x, GLfloat fov_y, GLfloat reflect_x)
{
    GLfloat xmin, xmax, ymin, ymax, zfar, znear;
    GLfloat width, height, depth;
    mat4_t matrix;

    znear = gl_znear->value;

    if (glr.fd.rdflags & RDF_NOWORLDMODEL)
        zfar = 2048;
    else
        zfar = gl_static.world.size * 2;

    xmax = znear * tanf(fov_x * (M_PIf / 360));
    xmin = -xmax;

    ymax = znear * tanf(fov_y * (M_PIf / 360));
    ymin = -ymax;

    width  = xmax - xmin;
    height = ymax - ymin;
    depth  = zfar - znear;

    matrix[ 0] = reflect_x * 2 * znear / width;
    matrix[ 4] = 0;
    matrix[ 8] = (xmax + xmin) / width;
    matrix[12] = 0;

    matrix[ 1] = 0;
    matrix[ 5] = 2 * znear / height;
    matrix[ 9] = (ymax + ymin) / height;
    matrix[13] = 0;

    matrix[ 2] = 0;
    matrix[ 6] = 0;
    matrix[10] = -(zfar + znear) / depth;
    matrix[14] = -2 * zfar * znear / depth;

    matrix[ 3] = 0;
    matrix[ 7] = 0;
    matrix[11] = -1;
    matrix[15] = 0;

    load_proj_matrix(matrix);
}

static void GL_RotateForViewer(void)
{
    GLfloat *matrix = glr.viewmatrix;

    AnglesToAxis(glr.fd.viewangles, glr.viewaxis);

    matrix[ 0] = -glr.viewaxis[1][0];
    matrix[ 4] = -glr.viewaxis[1][1];
    matrix[ 8] = -glr.viewaxis[1][2];
    matrix[12] = DotProduct(glr.viewaxis[1], glr.fd.vieworg);

    matrix[ 1] = glr.viewaxis[2][0];
    matrix[ 5] = glr.viewaxis[2][1];
    matrix[ 9] = glr.viewaxis[2][2];
    matrix[13] = -DotProduct(glr.viewaxis[2], glr.fd.vieworg);

    matrix[ 2] = -glr.viewaxis[0][0];
    matrix[ 6] = -glr.viewaxis[0][1];
    matrix[10] = -glr.viewaxis[0][2];
    matrix[14] = DotProduct(glr.viewaxis[0], glr.fd.vieworg);

    matrix[ 3] = 0;
    matrix[ 7] = 0;
    matrix[11] = 0;
    matrix[15] = 1;

    GL_ForceMatrix(matrix);
}

static void setup_fog_uniforms(void)
{
    if (!(glr.fog_bits | glr.fog_bits_sky))
        return;

    VectorCopy(glr.fd.fog.color, gls.u_block.fog_color);
    gls.u_block.fog_color[3] = glr.fd.fog.density / 64;
    gls.u_block.fog_sky_factor = glr.fd.fog.sky_factor;

    VectorCopy(glr.fd.heightfog.start.color, gls.u_block.heightfog_start);
    gls.u_block.heightfog_start[3] = glr.fd.heightfog.start.dist;

    VectorCopy(glr.fd.heightfog.end.color, gls.u_block.heightfog_end);
    gls.u_block.heightfog_end[3] = glr.fd.heightfog.end.dist;

    gls.u_block.heightfog_density = glr.fd.heightfog.density;
    gls.u_block.heightfog_falloff = glr.fd.heightfog.falloff;
}

static void setup_3d_uniforms(void)
{
    gls.u_block.time = glr.fd.time;
    gls.u_block.modulate = gl_modulate->value * gl_modulate_world->value;
    gls.u_block.add = gl_brightness->value;
    gls.u_block.intensity = gl_intensity->value;
    gls.u_block.intensity2 = gl_intensity->value * gl_glowmap_intensity->value;

    gls.u_block.w_amp[0] = 0.0625f;
    gls.u_block.w_amp[1] = 0.0625f;
    gls.u_block.w_phase[0] = 4;
    gls.u_block.w_phase[1] = 4;

    setup_fog_uniforms();

    R_RotateForSky();

    memcpy(gls.u_block.m_sky, glr.skymatrix, sizeof(gls.u_block.m_sky));
    memcpy(gls.u_block.m_model, gl_identity, sizeof(gls.u_block.m_model));

    VectorCopy(glr.fd.vieworg, gls.u_block.vieworg);
    gls.u_block_dirty = true;
}

void GL_Setup3D(void)
{
    if (glr.framebuffer_bound)
        q2m_cmd_set_viewport(0, 0, glr.fd.width, glr.fd.height);
    else
        q2m_cmd_set_viewport(glr.fd.x, glr.fd.y, glr.fd.width, glr.fd.height);

    setup_3d_uniforms();

    GL_Frustum(glr.fd.fov_x, glr.fd.fov_y, 1.0f);
    GL_RotateForViewer();

    GL_StateBits(GLS_DEFAULT);

    q2m_clear_quad(false, true, gl_static.stencil_used, NULL);
}

void GL_DrawOutlines(GLsizei count, q2m_index_type_t type, bool indexed, bool is_static, uint32_t buf_id, const void *indices_or_off)
{
    glStateBits_t prev_bits = gls.state_bits;
    uint32_t prev_tex0 = gls.texnums[TMU_TEXTURE];
    uint8_t prev_drange = q2m_cmd_get_depth_range();

    GL_BindTexture(TMU_TEXTURE, TEXNUM_WHITE);
    GL_StateBits(GLS_DEPTHMASK_FALSE | GLS_TEXTURE_REPLACE | (prev_bits & GLS_MESH_MASK));
    GL_LoadUniforms();
    GL_DepthRange(0, 0);
    q2m_cmd_set_fill_lines(true);

    if (indexed) {
        if (is_static)
            q2m_draw_indexed_static(Q2M_PRIM_TRIANGLES, type, buf_id, (uint32_t)(uintptr_t)indices_or_off, (uint32_t)count);
        else
            q2m_draw_indexed_ring(Q2M_PRIM_TRIANGLES, type, indices_or_off, (uint32_t)count);
    } else {
        q2m_draw_arrays(Q2M_PRIM_TRIANGLES, 0, (uint32_t)count);
    }

    q2m_cmd_set_fill_lines(false);
    q2m_cmd_set_depth_range(prev_drange);
    GL_BindTexture(TMU_TEXTURE, prev_tex0);
    GL_StateBits(prev_bits);
}

void GL_UpdateBlur(void)
{
    if (glr.fd.height <= 0) {
        gl_static.bloom_sigma = 0.0f;
        return;
    }

    float sigma = Cvar_ClampValue(gl_bloom_sigma, 1, MAX_SIGMA) * glr.fd.height / 1080.0f;

    if (gl_static.bloom_sigma != sigma || g_blur_table.count <= 0) {
        gl_static.bloom_sigma = sigma;

        int radius = (int)(sigma * 2.0f + 0.5f);
        if (radius > MAX_RADIUS)
            radius = MAX_RADIUS;

        if (radius < 1) {
            g_blur_table.count = 1;
            g_blur_table.offsets[0] = 0.0f;
            g_blur_table.weights[0] = 1.0f;
        } else {
            float weights[MAX_RADIUS + 1];
            float sum = 0.0f;
            float inv_sigma2 = 1.0f / (sigma * sigma);
            for (int i = 0; i <= radius; i++) {
                float w = expf(-(float)(i * i) * inv_sigma2);
                weights[i] = w;
                sum += (i == 0) ? w : (2.0f * w);
            }
            for (int i = 0; i <= radius; i++)
                weights[i] /= sum;

            int count = 0;
            g_blur_table.offsets[count] = 0.0f;
            g_blur_table.weights[count] = weights[0];
            count++;

            for (int i = 1; i <= radius && count < Q2M_MAX_BLUR_TAPS; i += 2) {
                float w1 = weights[i];
                float w2 = (i + 1 <= radius) ? weights[i + 1] : 0.0f;
                float w = w1 + w2;
                float off = (w > 0.0f) ? ((float)i * w1 + (float)(i + 1) * w2) / w : (float)i;
                g_blur_table.offsets[count] = off;
                g_blur_table.weights[count] = w;
                count++;
            }
            g_blur_table.count = count;
        }
    }

    if (q2m_cmd_in_frame())
        q2m_cmd_set_blur(&g_blur_table);
}

static void gl_bloom_sigma_changed(cvar_t *self)
{
    (void)self;
    if (gl_bloom && gl_bloom->integer)
        GL_UpdateBlur();
}

void GL_ClearState(void)
{
    memset(&gls, 0, sizeof(gls));
    q2m_cmd_set_state(GLS_DEFAULT);
    q2m_cmd_set_textures(0, 0, 0, 0);
    q2m_cmd_set_depth_range(Q2M_DEPTH_RANGE_FULL);
    q2m_cmd_set_cull_override(-1);
    q2m_cmd_set_winding(false);
    q2m_cmd_set_fill_lines(false);
    q2m_cmd_set_depth_bias(false);
    q2m_cmd_set_stencil_shadow(false);
    q2m_cmd_set_color_mask(true);
    q2m_clear_quad(true, true, gl_static.stencil_used, gl_static.clearcolor);
}

void GL_InitState(void)
{
    gl_static.use_shaders = true;
    gl_shaders->modified = false;

    gl_bloom_sigma = Cvar_Get("gl_bloom_sigma", "4", 0);
    gl_bloom_sigma->changed = gl_bloom_sigma_changed;
    memset(&g_blur_table, 0, sizeof(g_blur_table));

    Com_Printf("Using Metal rendering backend.\n");
}

void GL_ShutdownState(void)
{
    gl_static.bloom_sigma = 0;
    if (gl_bloom_sigma)
        gl_bloom_sigma->changed = NULL;
    memset(&g_blur_table, 0, sizeof(g_blur_table));
}
