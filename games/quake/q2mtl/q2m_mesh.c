/*
 * Forked from Q2PRO src/refresh/mesh.c
 * Upstream-Commit: 601a8df8433b0c50dbbe37c0716c3793fff140a7
 * Upstream-SHA256: 14f811c379ac5cf4a37e59d33fdbd67b6d35902175db9d12492e3846f8a1e64f
 *
 * Copyright (C) 2003-2006 Andrey Nazarov
 * Copyright (C) 2026 QL on Mac contributors
 *
 * This program is free software; you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation; either version 2 of the License, or
 * (at your option) any later version.
 */

#include "gl.h"

typedef enum {
    SHADOW_NO,
    SHADOW_YES,
    SHADOW_ONLY
} drawshadow_t;

static unsigned         oldframenum;
static unsigned         newframenum;
static float            frontlerp;
static float            backlerp;
static vec3_t           origin;
static vec3_t           oldscale;
static vec3_t           newscale;
static vec3_t           translate;
static vec_t            shellscale;
static vec4_t           color;
static glStateBits_t    meshbits;
static uint32_t         vtx_buffer;
static uint32_t         idx_buffer;

static vec3_t   shadedir;
static bool     dotshading;
static bool     brightskin;

static float    celscale;
static float    shadowalpha;

static drawshadow_t drawshadow;
static mat4_t       m_shadow_view;
static mat4_t       m_shadow_model;

#if USE_MD5
_Static_assert(sizeof(glJoint_t) == 64, "glJoint_t must be 64 bytes");
_Static_assert(offsetof(glUniformBlock_t, mesh.weight_ofs) == Q2M_UBO_WEIGHT_OFS, "weight_ofs offset");
_Static_assert(offsetof(glUniformBlock_t, mesh.jointnum_ofs) == Q2M_UBO_JOINTNUM_OFS, "jointnum_ofs offset");
static md5_joint_t  temp_skeleton[MD5_MAX_JOINTS];
static uint32_t     md5_joints_ring_off;
static uint32_t     md5_joints_bytes;
#endif

static const char *player_file(const char *name)
{
    const char *p, *slash;

    if (!name)
        return NULL;
    if (name[0] == '/')
        name++;
    if (Q_strncasecmp(name, "players/", 8) != 0)
        return NULL;

    p = name + 8;
    slash = strchr(p, '/');
    if (!slash || slash == p)
        return NULL;

    return slash + 1;
}

static bool is_brightskin_player_model(const char *name)
{
    const char *file = player_file(name);
    return file && (!Q_stricmp(file, "tris.md2") || !Q_stricmp(file, "tris.md3"));
}

static bool is_held_weapon(const char *name)
{
    const char *file = player_file(name);
    if (!file || strchr(file, '/'))
        return false;
    size_t len = strlen(file);
    return !Q_stricmp(file, "weapon.md2") ||
           (len > 6 && !Q_strncasecmp(file, "w_", 2) && !Q_stricmp(file + len - 4, ".md2"));
}

static unsigned bright_rgb(const char *s, unsigned fallback)
{
    if (strlen(s) != 6 || strspn(s, "0123456789abcdefABCDEF") != 6)
        return fallback;
    return strtoul(s, NULL, 16);
}

static bool should_use_brightskin(const model_t *model, const entity_t *ent)
{
    if (!gl_brightskin || (gl_brightskin->integer != 1 && gl_brightskin->integer != 2))
        return false;
    if ((glr.fd.rdflags & RDF_NOWORLDMODEL) && !(ent->flags & RF_SKIN_PREVIEW))
        return false;
    if (drawshadow == SHADOW_ONLY)
        return false;
    if (ent->flags & (RF_WEAPONMODEL | RF_VIEWERMODEL | RF_SHELL_MASK | RF_TRANSLUCENT | RF_TRACKER | RF_LOCAL_PLAYER))
        return false;

    float *zones = gls.u_block.mesh.pad_0;
    if (ent->flags & RF_TEAMMATE) {
        if (!is_brightskin_player_model(model->name))
            return false;
        zones[0] = zones[1] = zones[2] = bright_rgb(gl_brightskin_team->string, 0x1000000);
    } else if (is_brightskin_player_model(model->name)) {
        zones[0] = bright_rgb(gl_brightskin_head->string, 0x00e000);
        zones[1] = bright_rgb(gl_brightskin_body->string, 0x00e000);
        zones[2] = bright_rgb(gl_brightskin_legs->string, 0x00e000);
    } else if ((ent->flags & RF_HELD_WEAPON) && is_held_weapon(model->name)) {
        zones[0] = zones[1] = zones[2] = bright_rgb(gl_brightskin_weapon->string, 0x1000000);
    } else {
        return false;
    }
    return zones[0] <= 0xffffff;
}

static void setup_dotshading(void)
{
    float cp, cy, sp, sy;
    vec_t yaw;

    dotshading = false;

    if (!brightskin && !gl_dotshading->integer)
        return;

    if (glr.ent->flags & (RF_SHELL_MASK | RF_TRACKER))
        return;

    if (drawshadow == SHADOW_ONLY)
        return;

    dotshading = true;

    yaw = -DEG2RAD(glr.ent->angles[YAW]);
    if (brightskin)
        yaw += DEG2RAD(glr.fd.viewangles[YAW] + 165.0f);
    cy = cosf(yaw);
    sy = sinf(yaw);
    cp = cosf(-M_PIf / 4);
    sp = sinf(-M_PIf / 4);
    shadedir[0] = cp * cy;
    shadedir[1] = cp * sy;
    shadedir[2] = -sp;
}

static glCullResult_t cull_static_model(const model_t *model)
{
    const maliasframe_t *newframe = &model->frames[newframenum];
    vec3_t bounds[2];
    glCullResult_t cull;

    if (glr.ent->flags & RF_WEAPONMODEL) {
        cull = CULL_IN;
    } else if (glr.entrotated) {
        cull = GL_CullSphere(origin, newframe->radius);
        if (cull == CULL_OUT) {
            c.spheresCulled++;
            return cull;
        }
        if (cull == CULL_CLIP) {
            cull = GL_CullLocalBox(origin, newframe->bounds);
            if (cull == CULL_OUT) {
                c.rotatedBoxesCulled++;
                return cull;
            }
        }
    } else {
        VectorAdd(newframe->bounds[0], origin, bounds[0]);
        VectorAdd(newframe->bounds[1], origin, bounds[1]);
        cull = GL_CullBox(bounds);
        if (cull == CULL_OUT) {
            c.boxesCulled++;
            return cull;
        }
    }

    return cull;
}

static glCullResult_t cull_lerped_model(const model_t *model)
{
    const maliasframe_t *newframe = &model->frames[newframenum];
    const maliasframe_t *oldframe = &model->frames[oldframenum];
    vec3_t bounds[2];
    glCullResult_t cull;

    if (glr.ent->flags & RF_WEAPONMODEL) {
        cull = CULL_IN;
    } else if (glr.entrotated) {
        cull = GL_CullSphere(origin, max(newframe->radius, oldframe->radius));
        if (cull == CULL_OUT) {
            c.spheresCulled++;
            return cull;
        }
        UnionBounds(newframe->bounds, oldframe->bounds, bounds);
        if (cull == CULL_CLIP) {
            cull = GL_CullLocalBox(origin, bounds);
            if (cull == CULL_OUT) {
                c.rotatedBoxesCulled++;
                return cull;
            }
        }
    } else {
        UnionBounds(newframe->bounds, oldframe->bounds, bounds);
        VectorAdd(bounds[0], origin, bounds[0]);
        VectorAdd(bounds[1], origin, bounds[1]);
        cull = GL_CullBox(bounds);
        if (cull == CULL_OUT) {
            c.boxesCulled++;
            return cull;
        }
    }

    return cull;
}

static void setup_frame_scale(const model_t *model)
{
    const maliasframe_t *newframe = &model->frames[newframenum];
    const maliasframe_t *oldframe = &model->frames[oldframenum];

    if (oldframenum == newframenum) {
        VectorCopy(newframe->scale, newscale);
        VectorCopy(newframe->translate, translate);
    } else {
        VectorScale(oldframe->scale, backlerp, oldscale);
        VectorScale(newframe->scale, frontlerp, newscale);

        LerpVector2(oldframe->translate, newframe->translate,
                    backlerp, frontlerp, translate);
    }
}

static bool ir_highlight(uint64_t flags, int rdflags)
{
    return (flags & RF_IR_VISIBLE) && (rdflags & RDF_IRGOGGLES);
}

static bool brightskin_for_view(bool eligible, uint64_t flags, int rdflags)
{
    return eligible && !ir_highlight(flags, rdflags);
}

static void setup_color(void)
{
    uint64_t flags = glr.ent->flags;
    float f, m;
    int i;

    memset(&glr.lightpoint, 0, sizeof(glr.lightpoint));

    if (flags & RF_SHELL_MASK) {
        VectorClear(color);
        if (flags & RF_SHELL_LITE_GREEN)
            VectorSet(color, 0.56f, 0.93f, 0.56f);
        if (flags & RF_SHELL_HALF_DAM)
            VectorSet(color, 0.56f, 0.59f, 0.45f);
        if (flags & RF_SHELL_DOUBLE) {
            color[0] = 0.9f;
            color[1] = 0.7f;
        }
        if (flags & RF_SHELL_RED)
            color[0] = 1;
        if (flags & RF_SHELL_GREEN)
            color[1] = 1;
        if (flags & RF_SHELL_BLUE)
            color[2] = 1;
    } else if (flags & RF_FULLBRIGHT) {
        VectorSet(color, 1, 1, 1);
    } else if (ir_highlight(flags, glr.fd.rdflags)) {
        VectorSet(color, 1, 0, 0);
    } else if (flags & RF_TRACKER) {
        VectorClear(color);
    } else {
        GL_LightPoint(origin, color);

        if (flags & RF_MINLIGHT) {
            f = VectorLength(color);
            if (!f)
                VectorSet(color, 0.1f, 0.1f, 0.1f);
            else if (f < 0.1f)
                VectorScale(color, 0.1f / f, color);
        }

        if (flags & RF_GLOW) {
            f = 0.1f * sinf(glr.fd.time * 7);
            for (i = 0; i < 3; i++) {
                m = color[i] * 0.8f;
                color[i] += f;
                if (color[i] < m)
                    color[i] = m;
            }
        }

        color[0] = Q_clipf(color[0], 0, 1);
        color[1] = Q_clipf(color[1], 0, 1);
        color[2] = Q_clipf(color[2], 0, 1);
    }

    if (flags & RF_TRANSLUCENT)
        color[3] = glr.ent->alpha;
    else
        color[3] = 1;
}

static void setup_celshading(void)
{
    float value = Cvar_ClampValue(gl_celshading, 0, 10);

    if (value == 0 || (glr.ent->flags & (RF_TRANSLUCENT | RF_SHELL_MASK | RF_TRACKER)))
        celscale = 0;
    else
        celscale = 1.0f - Distance(origin, glr.fd.vieworg) / 700.0f;
}

static void uniform_mesh_color(float r, float g, float b, float a)
{
    Vector4Set(gls.u_block.mesh.color, r, g, b, a);
    gls.u_block_dirty = true;
}

static void draw_celshading(const uint16_t *indices, int num_indices)
{
    if (celscale < 0.01f)
        return;

    float saved_shell = gls.u_block.mesh.shellscale;
    glStateBits_t prev_bits = gls.state_bits;

    gls.u_block.mesh.shellscale = gl_celshading->value * celscale * 0.5f;
    GL_BindTexture(TMU_TEXTURE, TEXNUM_BLACK);
    GL_StateBits(GLS_BLEND_BLEND | ((meshbits & ~GLS_MESH_SHADE) | GLS_MESH_SHELL) | glr.fog_bits);
    uniform_mesh_color(0, 0, 0, color[3] * celscale);
    GL_LoadUniforms();

    q2m_cmd_set_cull_override(Q2M_CULL_FRONT);
    q2m_draw_indexed_static(Q2M_PRIM_TRIANGLES, Q2M_INDEX_U16, idx_buffer, (uint32_t)(uintptr_t)indices, (uint32_t)num_indices);
    q2m_cmd_set_cull_override(-1);

    gls.u_block.mesh.shellscale = saved_shell;
    gls.u_block_dirty = true;
    GL_StateBits(prev_bits);
}

static drawshadow_t cull_shadow(const model_t *model)
{
    const cplane_t *plane;
    float radius, w;

    if (!gl_shadows->integer)
        return SHADOW_NO;

    if (glr.ent->flags & (RF_WEAPONMODEL | RF_NOSHADOW))
        return SHADOW_NO;

    setup_color();

    if (!glr.lightpoint.surf)
        return SHADOW_NO;

    plane = &glr.lightpoint.plane;
    w = plane->normal[2];
    if (glr.lightpoint.surf->drawflags & DSURF_PLANEBACK)
        w = -w;
    if (w < 0.5f)
        return SHADOW_NO;

    radius = (model->frames[newframenum].radius * frontlerp + model->frames[oldframenum].radius * backlerp) * glr.entscale;

    shadowalpha = 0.5f;

    if (gl_shadows->integer >= 2) {
        float dist = origin[2] - glr.lightpoint.pos[2] - radius;
        if (dist > radius * 4.0f)
            return SHADOW_NO;
        if (dist > 0)
            shadowalpha = 0.5f - dist / (radius * 8.0f);
    }

    if (gl_cull_models->integer) {
        float min_d = -radius / w;
        for (int i = 0; i < 4; i++) {
            if (PlaneDiff(glr.lightpoint.pos, &glr.frustumPlanes[i]) < min_d) {
                c.shadowsCulled++;
                return SHADOW_NO;
            }
        }
    }

    return SHADOW_YES;
}

static void proj_matrix(mat4_t matrix, const cplane_t *plane, const vec3_t dir)
{
    matrix[ 0] =  plane->normal[1] * dir[1] + plane->normal[2] * dir[2];
    matrix[ 4] = -plane->normal[1] * dir[0];
    matrix[ 8] = -plane->normal[2] * dir[0];
    matrix[12] =  plane->dist * dir[0];

    matrix[ 1] = -plane->normal[0] * dir[1];
    matrix[ 5] =  plane->normal[0] * dir[0] + plane->normal[2] * dir[2];
    matrix[ 9] = -plane->normal[2] * dir[1];
    matrix[13] =  plane->dist * dir[1];

    matrix[ 2] = -plane->normal[0] * dir[2];
    matrix[ 6] = -plane->normal[1] * dir[2];
    matrix[10] =  plane->normal[0] * dir[0] + plane->normal[1] * dir[1];
    matrix[14] =  plane->dist * dir[2];

    matrix[ 3] = 0;
    matrix[ 7] = 0;
    matrix[11] = 0;
    matrix[15] = DotProduct(plane->normal, dir);
}

static void setup_shadow(void)
{
    mat4_t m_proj, m_rot;
    vec3_t dir;

    if (!drawshadow)
        return;

    if (glr.lightpoint.surf->drawflags & DSURF_PLANEBACK)
        VectorSet(dir, 0, 0, -1);
    else
        VectorSet(dir, 0, 0, 1);

    proj_matrix(m_proj, &glr.lightpoint.plane, dir);
    GL_RotationMatrix(m_rot);

    GL_MultMatrix(m_shadow_model, m_proj, m_rot);
    GL_MultMatrix(m_shadow_view, glr.viewmatrix, m_shadow_model);
}

static void draw_shadow(const uint16_t *indices, int num_indices)
{
    if (!drawshadow)
        return;

    if (glr.fog_bits)
        memcpy(gls.u_block.m_model, m_shadow_model, sizeof(gls.u_block.m_model));

    GL_LoadMatrix(m_shadow_view);

    if (gl_config.stencilbits) {
        q2m_cmd_set_stencil_shadow(true);
        gl_static.stencil_used = true;
    }

    GL_BindTexture(TMU_TEXTURE, TEXNUM_WHITE);
    GL_StateBits(GLS_BLEND_BLEND | (meshbits & ~GLS_MESH_SHADE) | glr.fog_bits);

    uniform_mesh_color(0, 0, 0, color[3] * shadowalpha);
    GL_LoadUniforms();

    q2m_cmd_set_depth_bias(true);
    q2m_draw_indexed_static(Q2M_PRIM_TRIANGLES, Q2M_INDEX_U16, idx_buffer, (uint32_t)(uintptr_t)indices, (uint32_t)num_indices);
    q2m_cmd_set_depth_bias(false);

    if (gl_config.stencilbits)
        q2m_cmd_set_stencil_shadow(false);

    if (glr.fog_bits) {
        GL_RotationMatrix(gls.u_block.m_model);
        gls.u_block_dirty = true;
    }
}

static const image_t *skin_for_mesh(image_t **skins, int num_skins)
{
    const entity_t *ent = glr.ent;

    if (ent->flags & RF_SHELL_MASK)
        return R_SHELLTEXTURE;

    if (ent->skin)
        return IMG_ForHandle(ent->skin);

    if (!num_skins)
        return R_NOTEXTURE;

    if (ent->skinnum < 0 || ent->skinnum >= num_skins) {
        Com_DPrintf("GL_DrawAliasModel: no such skin: %d\n", ent->skinnum);
        return skins[0];
    }

    if (skins[ent->skinnum] == R_NOTEXTURE)
        return skins[0];

    return skins[ent->skinnum];
}

static void bind_alias_arrays(const maliasmesh_t *mesh)
{
    uintptr_t base = (uintptr_t)mesh->verts;
    uintptr_t old_ofs = base + (size_t)oldframenum * (size_t)mesh->numverts * sizeof(mesh->verts[0]);
    uintptr_t new_ofs = base + (size_t)newframenum * (size_t)mesh->numverts * sizeof(mesh->verts[0]);

    bool lerped = (oldframenum != newframenum);
    q2m_cmd_set_layout(lerped ? Q2M_LAYOUT_MD2_LERP : Q2M_LAYOUT_MD2_STATIC, Q2M_VS_MD2);
    q2m_cmd_bind_stream_static(0, vtx_buffer, (uint32_t)(uintptr_t)mesh->tcoords, (uint32_t)mesh->numverts);
    q2m_cmd_bind_stream_static(1, vtx_buffer, (uint32_t)new_ofs, (uint32_t)mesh->numverts);
    if (lerped) {
        q2m_cmd_bind_stream_static(2, vtx_buffer, (uint32_t)old_ofs, (uint32_t)mesh->numverts);
        GL_ArrayBits(GLA_MESH_LERP);
    } else {
        GL_ArrayBits(GLA_MESH_STATIC);
    }
}

static void draw_alias_mesh(const uint16_t *indices, int num_indices,
                            image_t **skins, int num_skins)
{
    glStateBits_t state;
    const image_t *skin;

    c.trisDrawn += num_indices / 3;

    if (drawshadow == SHADOW_ONLY) {
        draw_shadow(indices, num_indices);
        return;
    }

    GL_LoadMatrix(glr.entmatrix);
    uniform_mesh_color(color[0], color[1], color[2], color[3]);
    GL_LoadUniforms();

    if ((glr.ent->flags & (RF_FULLBRIGHT | RF_TRANSLUCENT)) == RF_TRANSLUCENT) {
        GL_StateBits((meshbits & ~GLS_MESH_SHADE) | glr.fog_bits);
        GL_BindTexture(TMU_TEXTURE, TEXNUM_WHITE);
        q2m_cmd_set_color_mask(false);
        q2m_draw_indexed_static(Q2M_PRIM_TRIANGLES, Q2M_INDEX_U16, idx_buffer, (uint32_t)(uintptr_t)indices, (uint32_t)num_indices);
        q2m_cmd_set_color_mask(true);
    }

    state = GLS_INTENSITY_ENABLE | meshbits | glr.fog_bits;

    if (glr.ent->flags & RF_TRANSLUCENT)
        state |= GLS_BLEND_BLEND | GLS_DEPTHMASK_FALSE;

    if (brightskin) {
        if (glr.framebuffer_bound && gl_bloom->integer)
            state |= GLS_BLOOM_GENERATE;

        GL_StateBits(state);
        GL_BindTexture(TMU_TEXTURE, gl_brightskin->integer == 2 ? TEXNUM_WHITE :
                       skin_for_mesh(skins, num_skins)->texnum);
    } else {
        skin = skin_for_mesh(skins, num_skins);
        if (skin->texnum2)
            state |= GLS_GLOWMAP_ENABLE;

        if (glr.framebuffer_bound && gl_bloom->integer) {
            state |= GLS_BLOOM_GENERATE;
            if (glr.ent->flags & RF_SHELL_MASK)
                state |= GLS_BLOOM_SHELL;
        }

        GL_StateBits(state);
        GL_BindTexture(TMU_TEXTURE, skin->texnum);
        if (skin->texnum2)
            GL_BindTexture(TMU_GLOWMAP, skin->texnum2);
    }

    q2m_draw_indexed_static(Q2M_PRIM_TRIANGLES, Q2M_INDEX_U16, idx_buffer, (uint32_t)(uintptr_t)indices, (uint32_t)num_indices);

    draw_celshading(indices, num_indices);

    if (gl_showtris->integer & SHOWTRIS_MESH)
        GL_DrawOutlines(num_indices, Q2M_INDEX_U16, true, true, idx_buffer, indices);

    draw_shadow(indices, num_indices);
}

#if USE_MD5

static void lerp_alias_skeleton(const md5_model_t *model)
{
    unsigned frame_a = oldframenum % model->num_frames;
    unsigned frame_b = newframenum % model->num_frames;
    const md5_joint_t *skel_a = &model->skeleton_frames[frame_a * model->num_joints];
    const md5_joint_t *skel_b = &model->skeleton_frames[frame_b * model->num_joints];
    md5_joint_t *out = temp_skeleton;

    for (int i = 0; i < model->num_joints; i++, skel_a++, skel_b++, out++) {
        out->scale = skel_b->scale;
        LerpVector2(skel_a->pos, skel_b->pos, backlerp, frontlerp, out->pos);
        Quat_SLerp(skel_a->orient, skel_b->orient, backlerp, frontlerp, out->orient);
        Quat_ToAxis(out->orient, out->axis);
    }
}

static void bind_skel_arrays(const md5_mesh_t *mesh)
{
    gls.u_block.mesh.weight_ofs   = (uint32_t)(uintptr_t)mesh->weights;
    gls.u_block.mesh.jointnum_ofs = (uint32_t)(uintptr_t)mesh->jointnums;
    gls.u_block_dirty = true;

    q2m_cmd_set_layout(Q2M_LAYOUT_MD5, Q2M_VS_MD5);
    q2m_cmd_bind_stream_static(0, vtx_buffer, (uint32_t)(uintptr_t)mesh->tcoords, (uint32_t)mesh->num_verts);
    q2m_cmd_bind_stream_static(1, vtx_buffer, (uint32_t)(uintptr_t)mesh->vertices, (uint32_t)mesh->num_verts);
    q2m_cmd_bind_md5_joints(md5_joints_ring_off, md5_joints_bytes, mesh->num_weights);

    GL_ArrayBits(GLA_MESH_LERP);
}

static void draw_alias_skeleton(const md5_model_t *model)
{
    const md5_joint_t *skel = temp_skeleton;
    glJoint_t joints[MD5_MAX_JOINTS];

    if (newframenum == oldframenum)
        skel = &model->skeleton_frames[newframenum % model->num_frames * model->num_joints];
    else
        lerp_alias_skeleton(model);

    int njoints = min(model->num_joints, MD5_MAX_JOINTS);
    if (njoints <= 0)
        return;
    for (int i = 0; i < njoints; i++) {
        const md5_joint_t *in = &skel[i];
        glJoint_t *out = &joints[i];
        VectorCopy(in->pos, out->pos);
        out->pos[3] = in->scale;
        VectorCopy(in->axis[0], out->axis[0]);
        out->axis[0][3] = 0;
        VectorCopy(in->axis[1], out->axis[1]);
        out->axis[1][3] = 0;
        VectorCopy(in->axis[2], out->axis[2]);
        out->axis[2][3] = 0;
    }

    md5_joints_bytes = (uint32_t)((size_t)njoints * sizeof(joints[0]));
    md5_joints_ring_off = q2m_cmd_copy_to_ring(joints, md5_joints_bytes, 16u);

    meshbits &= ~GLS_MESH_MD2;
    meshbits |=  GLS_MESH_MD5 | GLS_MESH_LERP;

    for (int i = 0; i < model->num_meshes; i++) {
        const md5_mesh_t *mesh = &model->meshes[i];
        bind_skel_arrays(mesh);
        draw_alias_mesh(mesh->indices, mesh->num_indices,
                        model->skins, model->num_skins);
    }
}

#endif

static void setup_weaponmodel(void)
{
    extern cvar_t *info_hand;
    extern cvar_t *cl_adjustfov;
    extern cvar_t *cl_gunfov;
    extern cvar_t *cl_gun;

    float fov_x = glr.fd.fov_x;
    float fov_y = glr.fd.fov_y;
    float reflect_x = 1.0f;

    if (cl_gunfov->value > 0) {
        fov_x = Cvar_ClampValue(cl_gunfov, 30, 160);
        if (cl_adjustfov->integer) {
            fov_y = V_CalcFov(fov_x, 4, 3);
            fov_x = V_CalcFov(fov_y, glr.fd.height, glr.fd.width);
        } else {
            fov_y = V_CalcFov(fov_x, glr.fd.width, glr.fd.height);
        }
    }

    if ((info_hand->integer == 1 && cl_gun->integer == 1) || cl_gun->integer == 3) {
        reflect_x = -1.0f;
        q2m_cmd_set_winding(true);
    }

    GL_Frustum(fov_x, fov_y, reflect_x);
}

void GL_DrawAliasModel(const model_t *model)
{
    const entity_t *ent = glr.ent;
    glCullResult_t cull;

    if (glr.fd.extended) {
        newframenum = ent->frame % model->numframes;
        oldframenum = ent->oldframe % model->numframes;
    } else {
        newframenum = ent->frame;
        if (newframenum >= (unsigned)model->numframes) {
            Com_DPrintf("%s: no such frame: %u\n", __func__, newframenum);
            newframenum = 0;
        }

        oldframenum = ent->oldframe;
        if (oldframenum >= (unsigned)model->numframes) {
            Com_DPrintf("%s: no such oldframe: %u\n", __func__, oldframenum);
            oldframenum = 0;
        }
    }

    backlerp = ent->backlerp;
    frontlerp = 1.0f - backlerp;

    if (backlerp == 0)
        oldframenum = newframenum;

    VectorCopy(ent->origin, origin);

    drawshadow = cull_shadow(model);

    if (newframenum == oldframenum)
        cull = cull_static_model(model);
    else
        cull = cull_lerped_model(model);
    if (cull == CULL_OUT) {
        if (!drawshadow)
            return;
        drawshadow = SHADOW_ONLY;
    }

    if (!drawshadow)
        setup_color();
    setup_celshading();
    brightskin = brightskin_for_view(should_use_brightskin(model, ent), ent->flags, glr.fd.rdflags);
    gls.u_block.mesh.pad_0[3] = brightskin ? gl_brightskin->integer : 0;
    if (brightskin)
        Vector4Set(color, 1, 1, 1, 1);
    setup_dotshading();
    setup_shadow();

    setup_frame_scale(model);

    if (ent->flags & RF_SHELL_MASK)
        shellscale = (ent->flags & RF_WEAPONMODEL) ? WEAPONSHELL_SCALE : POWERSUIT_SCALE;
    else
        shellscale = 0.0f;

    vtx_buffer = model->buffers[0];
    idx_buffer = model->buffers[1];
    Q_assert(gl_static.use_gpu_lerp);
    Q_assert(vtx_buffer && idx_buffer);

    GL_BindArrays(VA_NONE);

    meshbits = GLS_MESH_MD2;
    if (oldframenum != newframenum)
        meshbits |= GLS_MESH_LERP;
    if (glr.ent->flags & RF_SHELL_MASK)
        meshbits |= GLS_MESH_SHELL;
    else if (dotshading)
        meshbits |= GLS_MESH_SHADE;

    VectorCopy(oldscale, gls.u_block.mesh.oldscale);
    VectorCopy(newscale, gls.u_block.mesh.newscale);
    VectorCopy(translate, gls.u_block.mesh.translate);
    VectorCopy(shadedir, gls.u_block.mesh.shadedir);
    Vector4Copy(color, gls.u_block.mesh.color);
    gls.u_block.mesh.shellscale = shellscale;
    gls.u_block.mesh.backlerp = backlerp;
    gls.u_block.mesh.frontlerp = frontlerp;
    gls.u_block_dirty = true;

    GL_RotateForEntity();

    if (ent->flags & RF_WEAPONMODEL)
        setup_weaponmodel();

    if (ent->flags & RF_DEPTHHACK)
        GL_DepthRange(0, 0.25f);

#if USE_MD5
    if (model->skeleton && gl_md5_use->integer &&
        (ent->flags & RF_NO_LOD || gl_md5_distance->value <= 0 ||
         Distance(origin, glr.fd.vieworg) <= gl_md5_distance->value))
        draw_alias_skeleton(model->skeleton);
    else
#endif
    for (int i = 0; i < model->nummeshes; i++) {
        const maliasmesh_t *mesh = &model->meshes[i];
        bind_alias_arrays(mesh);
        draw_alias_mesh(mesh->indices, mesh->numindices,
                        mesh->skins, mesh->numskins);
    }

    if (ent->flags & RF_DEPTHHACK)
        GL_DepthRange(0, 1);

    if (ent->flags & RF_WEAPONMODEL) {
        GL_Frustum(glr.fd.fov_x, glr.fd.fov_y, 1.0f);
        q2m_cmd_set_winding(false);
    }
}
