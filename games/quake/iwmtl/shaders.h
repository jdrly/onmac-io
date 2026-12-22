#ifndef IWMTL_SHADERS_H
#define IWMTL_SHADERS_H

#include "layout.h"

#define IW_SHADERS(X) \
    X(clear_indirect, Kernel) \
    X(cull_mark, Kernel) \
    X(gather_indirect, Kernel) \
    X(gather_batch, Kernel) \
    X(cluster_lights, Kernel) \
    X(palette_init, Kernel) \
    X(palette_postprocess, Kernel) \
    X(world_vertex, Vertex) \
    X(world_solid_fragment, Fragment) \
    X(world_cutout_fragment, Fragment) \
    X(batch_solid_fragment, Fragment) \
    X(batch_cutout_fragment, Fragment) \
    X(world_water_fragment, Fragment) \
    X(world_lit_water_fragment, Fragment) \
    X(batch_water_fragment, Fragment) \
    X(batch_lit_water_fragment, Fragment) \
    X(sky_vertex, Vertex) \
    X(layered_sky_fragment, Fragment) \
    X(batch_layered_sky_fragment, Fragment) \
    X(cube_sky_fragment, Fragment) \
    X(windy_sky_fragment, Fragment) \
    X(batch_cube_sky_fragment, Fragment) \
    X(batch_windy_sky_fragment, Fragment) \
    X(skybox_vertex, Vertex) \
    X(skybox_fragment, Fragment) \
    X(mdl_vertex, Vertex) \
    X(md3_vertex, Vertex) \
    X(md5_vertex, Vertex) \
    X(md5_heavy_vertex, Vertex) \
    X(model_fragment, Fragment) \
    X(model_cutout_fragment, Fragment) \
    X(sprite_vertex, Vertex) \
    X(sprite_fragment, Fragment) \
    X(particle_vertex, Vertex) \
    X(square_particle_fragment, Fragment) \
    X(round_particle_fragment, Fragment) \
    X(line_vertex, Vertex) \
    X(line_fragment, Fragment) \
    X(resolve_fragment, Fragment) \
    X(gui_vertex, Vertex) \
    X(gui_fragment, Fragment) \
    X(present_vertex, Vertex) \
    X(view_blend_fragment, Fragment) \
    X(view_scale_fragment, Fragment) \
    X(view_warp_fragment, Fragment) \
    X(present_fragment, Fragment) \
    X(graded_fragment, Fragment) \
    X(palette_fragment, Fragment) \
    X(dithered_fragment, Fragment)

enum {
    IW_CULL_COMMANDS, IW_CULL_INDICES, IW_CULL_SURFACES, IW_CULL_MARKS, IW_CULL_VIS, IW_CULL_FRAME, IW_CULL_CALLS,
    IW_CULL_DRAWS, IW_CULL_LIGHTS, IW_CULL_PLACES
};
enum { IW_CULL_CLUSTERS };
enum { IW_INIT_COLORS, IW_INIT_METRIC };
enum { IW_INIT_TABLE };
enum { IW_REMAP_COLORS, IW_REMAP_GRADE, IW_REMAPPED };
enum { IW_WORLD_VERTICES, IW_WORLD_INSTANCES, IW_WORLD_CALLS, IW_WORLD_VIEW, IW_WORLD_STYLES, IW_MODEL_POSES, IW_MODEL_VERTS, IW_MODEL_INSTANCES,
    IW_EFFECT_POINTS, IW_PARTICLE_SIZE, IW_GUI_SIZE };
enum { IW_IMAGE_TEXTURE, IW_WORLD_LIGHTMAP, IW_WORLD_GLOW, IW_WORLD_CLUSTERS };
enum { IW_IMAGE_SAMPLER };
enum { IW_GUI_VERTICES };
enum { IW_LODBIAS, IW_WORLD_MATERIALS, IW_WORLD_LIGHTS, IW_BATCH_CLUSTERS, IW_MODEL_GLOW, IW_VIEW_LENS };
enum { IW_PRESENT_COLOR, IW_PRESENT_TABLE };
enum { IW_PRESENT_GRADE, IW_PRESENT_COLORS };
enum { IW_ACCUMULATE, IW_DITHER, IW_AFFINE };

#endif
