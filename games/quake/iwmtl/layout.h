#ifndef IWMTL_LAYOUT_H
#define IWMTL_LAYOUT_H

typedef struct {
    float pos[2], uv[2];
    unsigned char color[4];
} guivertex_t;

typedef struct {
    float pos[3], st[4], lmofs;
    unsigned styles;
} glvert_t;

typedef struct {
    float world[12], bias, padding[3];
} iw_instance;

typedef struct {
    unsigned command, instance, count, glow;
} iw_call;

typedef struct {
    float planes[16], origin[3];
    unsigned oldskyleaf, framecount, padding[3];
} iw_cull;

typedef struct {
    unsigned count, instanceCount, firstIndex, baseVertex, baseInstance;
} bmodel_draw_indirect_t;

typedef struct {
    unsigned packedleafsky, surfindex;
} bmodel_gpu_marksurf_t;

typedef struct {
    float plane[4];
    unsigned framecount, texnum, numedges, firstvert;
    float mins[3];
    unsigned padding0;
    float maxs[3];
    unsigned padding1;
} bmodel_gpu_surf_t;

#endif
