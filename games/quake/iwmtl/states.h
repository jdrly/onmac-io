#ifndef IWMTL_STATES_H
#define IWMTL_STATES_H

#include <stdbool.h>

typedef enum {
    IW_WORLD_SOLID, IW_WORLD_CUTOUT, IW_WORLD_SOLID_BLEND, IW_WORLD_CUTOUT_BLEND, IW_WORLD_LAYERED_SKY, IW_WORLD_WATER, IW_WORLD_WATER_BLEND,
    IW_WORLD_LIT_WATER, IW_WORLD_LIT_WATER_BLEND, IW_WORLD_CUBE_SKY, IW_WORLD_WINDY_SKY, IW_WORLD_SKY_MASK, IW_BATCH_SOLID, IW_BATCH_CUTOUT,
    IW_BATCH_SOLID_BLEND, IW_BATCH_CUTOUT_BLEND, IW_BATCH_LAYERED_SKY, IW_BATCH_WATER, IW_BATCH_WATER_BLEND, IW_BATCH_LIT_WATER,
    IW_BATCH_LIT_WATER_BLEND, IW_BATCH_CUBE_SKY, IW_BATCH_WINDY_SKY, IW_SKYBOX, IW_MDL_SOLID, IW_MDL_CUTOUT, IW_MDL_BLEND, IW_MDL_CUTOUT_BLEND,
    IW_MD3_SOLID, IW_MD3_CUTOUT, IW_MD3_BLEND, IW_MD3_CUTOUT_BLEND, IW_MD5_SOLID, IW_MD5_CUTOUT, IW_MD5_BLEND, IW_MD5_CUTOUT_BLEND,
    IW_MD5_HEAVY_SOLID, IW_MD5_HEAVY_CUTOUT, IW_MD5_HEAVY_BLEND, IW_MD5_HEAVY_CUTOUT_BLEND, IW_SPRITE, IW_PARTICLE_SQUARE, IW_PARTICLE_ROUND,
    IW_RESOLVE, IW_LINES, IW_VIEW_BLEND, IW_GUI_ALPHA, IW_GUI_MULTIPLY, IW_VIEW_SCALE, IW_VIEW_WARP, IW_PRESENT, IW_PRESENT_GRADED,
    IW_PRESENT_PALETTE, IW_PRESENT_DITHERED, IW_PIPELINES
} iw_pipeline;

typedef enum { IW_PLAIN, IW_DIRECT, IW_VEILED, IW_FLAT, IW_OUTPUT, IW_LAYOUTS } iw_layout;
typedef enum { IW_DISCARD, IW_REPLACE, IW_MIX, IW_SCALE, IW_SUM, IW_FADE, IW_MIXINGS } iw_mixing;
typedef enum {
    IW_DEPTH_TEST, IW_DEPTH_READ, IW_DEPTH_MASK, IW_DEPTH_SKYBOX, IW_DEPTH_VEIL, IW_DEPTH_RESOLVE, IW_DEPTH_IGNORE, IW_DEPTHS
} iw_depth;
enum { IW_COLOR_TARGET, IW_ACCUM_TARGET, IW_REVEAL_TARGET, IW_TARGETS };
enum { IW_SKY_BIT = 1, IW_VEIL_BIT = 2, IW_STENCIL_REFERENCE = IW_SKY_BIT | IW_VEIL_BIT };

typedef struct {
    bool test, write;
    unsigned char equal, set, clear;
} iw_depth_rule;

static const iw_depth_rule iw_depth_rules[IW_DEPTHS] = {
    [IW_DEPTH_TEST] = {.test = true, .write = true},
    [IW_DEPTH_READ] = {.test = true},
    [IW_DEPTH_MASK] = {.test = true, .write = true, .set = IW_SKY_BIT},
    [IW_DEPTH_SKYBOX] = {.equal = IW_SKY_BIT},
    [IW_DEPTH_VEIL] = {.test = true, .set = IW_VEIL_BIT},
    [IW_DEPTH_RESOLVE] = {.equal = IW_VEIL_BIT, .clear = IW_VEIL_BIT},
};

static inline bool IW_IsModel(iw_pipeline which) { return which >= IW_MDL_SOLID && which <= IW_MD5_HEAVY_CUTOUT_BLEND; }

static inline bool IW_IsGui(iw_pipeline which) { return which == IW_GUI_ALPHA || which == IW_GUI_MULTIPLY; }

static inline bool IW_IsVeil(iw_pipeline which)
{
    switch (which) {
    case IW_WORLD_SOLID_BLEND: case IW_WORLD_CUTOUT_BLEND: case IW_WORLD_WATER_BLEND: case IW_WORLD_LIT_WATER_BLEND:
    case IW_BATCH_SOLID_BLEND: case IW_BATCH_CUTOUT_BLEND: case IW_BATCH_WATER_BLEND: case IW_BATCH_LIT_WATER_BLEND:
    case IW_PARTICLE_ROUND:
        return true;
    default:
        return IW_IsModel(which) && (which - IW_MDL_SOLID) & 2;
    }
}

static inline bool IW_HasLayout(iw_pipeline which, iw_layout layout)
{
    switch (layout) {
    case IW_PLAIN: return which != IW_RESOLVE && which < IW_VIEW_SCALE;
    case IW_DIRECT: return which < IW_VIEW_SCALE && (!IW_IsVeil(which) || IW_IsModel(which));
    case IW_VEILED: return IW_IsVeil(which);
    case IW_FLAT: return IW_IsGui(which) || which == IW_VIEW_SCALE || which == IW_VIEW_WARP;
    default: return which >= IW_PRESENT;
    }
}

enum { IW_LOOK_WORLD = 0, IW_LOOK_WATER = 2, IW_LOOK_EFFECTS = 4, IW_LOOK_MODELS = 6, IW_LOOK_AFFINE = 8, IW_LOOK_BITS = 3 };

static inline unsigned IW_Dither(iw_pipeline which, unsigned look)
{
    switch (which) {
    case IW_WORLD_SOLID: case IW_WORLD_CUTOUT: case IW_WORLD_SOLID_BLEND: case IW_WORLD_CUTOUT_BLEND:
    case IW_BATCH_SOLID: case IW_BATCH_CUTOUT: case IW_BATCH_SOLID_BLEND: case IW_BATCH_CUTOUT_BLEND:
        return look >> IW_LOOK_WORLD & IW_LOOK_BITS;
    case IW_WORLD_LIT_WATER: case IW_WORLD_LIT_WATER_BLEND: case IW_BATCH_LIT_WATER: case IW_BATCH_LIT_WATER_BLEND:
        return look >> IW_LOOK_WATER & IW_LOOK_BITS;
    default:
        return look >> (IW_IsModel(which) ? IW_LOOK_MODELS : IW_LOOK_EFFECTS) & IW_LOOK_BITS;
    }
}

static inline iw_mixing IW_Mixing(iw_pipeline which, iw_layout layout, unsigned target)
{
    if (layout == IW_VEILED)
        return target == IW_ACCUM_TARGET ? IW_SUM : target == IW_REVEAL_TARGET ? IW_FADE : IW_DISCARD;
    if (target != IW_COLOR_TARGET || which == IW_WORLD_SKY_MASK)
        return IW_DISCARD;
    if (which == IW_GUI_MULTIPLY)
        return IW_SCALE;
    return IW_IsVeil(which) || which == IW_RESOLVE || which == IW_LINES || which == IW_VIEW_BLEND || which == IW_GUI_ALPHA ? IW_MIX : IW_REPLACE;
}

static inline iw_depth IW_DepthMode(iw_pipeline which, iw_layout layout)
{
    if (layout == IW_VEILED)
        return IW_DEPTH_VEIL;
    switch (which) {
    case IW_WORLD_SKY_MASK: return IW_DEPTH_MASK;
    case IW_SKYBOX: return IW_DEPTH_SKYBOX;
    case IW_RESOLVE: return IW_DEPTH_RESOLVE;
    default: return which >= IW_LINES ? IW_DEPTH_IGNORE : IW_IsVeil(which) ? IW_DEPTH_READ : IW_DEPTH_TEST;
    }
}

#endif
