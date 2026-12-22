#ifndef IWMTL_PALETTE_H
#define IWMTL_PALETTE_H

#include "layout.h"

enum { IW_NAIVE, IW_RIEMERSMA, IW_OKLAB };

typedef struct {
    float x, y, z;
} iw_shade;

static inline iw_shade iw_unpack(unsigned rgba)
{
    iw_shade shade = {(rgba & 255) / 255.0f, (rgba >> 8 & 255) / 255.0f, (rgba >> 16 & 255) / 255.0f};
    return shade;
}

static inline iw_shade iw_cell(unsigned x, unsigned y, unsigned z)
{
    iw_shade shade = {(x << 1 | x >> 6) / 255.0f, (y << 1 | y >> 6) / 255.0f, (z << 1 | z >> 6) / 255.0f};
    return shade;
}

static inline float iw_expand(float value)
{
    return value <= 0.04045f ? value / 12.92f : pow((value + 0.055f) / 1.055f, 2.4f);
}

static inline iw_shade iw_measure(iw_shade shade, unsigned metric)
{
    if (metric == IW_NAIVE)
        return shade;
    float red = iw_expand(shade.x), green = iw_expand(shade.y), blue = iw_expand(shade.z);
    if (metric == IW_RIEMERSMA) {
        iw_shade expanded = {red, green, blue};
        return expanded;
    }
    float l = pow(0.4122214708f * red + 0.5363325363f * green + 0.0514459929f * blue, 1.0f / 3);
    float m = pow(0.2119034982f * red + 0.6806995451f * green + 0.1073969566f * blue, 1.0f / 3);
    float s = pow(0.0883024619f * red + 0.2817188376f * green + 0.6299787005f * blue, 1.0f / 3);
    iw_shade lab = {
        (0.2104542553f * l + 0.7936177850f * m - 0.0040720468f * s) * 1.25f,
        1.9779984951f * l - 2.4285922050f * m + 0.4505937099f * s,
        (0.0259040371f * l + 0.7827717662f * m - 0.8086757660f * s) * 1.5f,
    };
    return lab;
}

static inline float iw_distance(iw_shade from, iw_shade to, unsigned metric)
{
    float x = to.x - from.x, y = to.y - from.y, z = to.z - from.z, red = (from.x + to.x) / 2;
    return metric == IW_RIEMERSMA ? (2 + red) * x * x + 4 * y * y + (3 - red) * z * z : x * x + y * y + z * z;
}

static inline float iw_regrade(float value, float blend, float amount, float gamma, float contrast)
{
    value = (value + (blend - value) * amount) * contrast;
    return value > 0 ? pow(value < 1 ? value : 1, gamma) : 0;
}

static inline unsigned iw_pack(float x, float y, float z)
{
    unsigned red = x * 255 + 0.5f, green = y * 255 + 0.5f, blue = z * 255 + 0.5f;
    return red | green << 8 | blue << 16 | 0xff000000u;
}

#endif
