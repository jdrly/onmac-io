#ifndef IWMTL_LAYOUT_H
#define IWMTL_LAYOUT_H

typedef struct {
    float pos[2], uv[2];
    unsigned char color[4];
} guivertex_t;

typedef struct {
    float pos[3], uv[2];
} iw_corner;

typedef struct {
    float pos[3];
    unsigned char color[4];
} iw_point;

typedef struct {
    float pos[3], st[4], lmofs;
    unsigned styles;
} glvert_t;

typedef struct {
    float world[12], bias, padding[3];
} iw_instance;

typedef struct {
    float world[12], light[3], alpha, shade[3], blend;
    unsigned poses[2];
    float limit;
    unsigned bind;
} iw_model;

typedef struct {
    float points[16], st[2];
    signed char normal[4];
    unsigned char joints[4];
} iw_bonevert4;

typedef struct {
    float points[32], st[2];
    signed char normal[4];
    unsigned char joints[8];
} iw_bonevert8;

typedef struct {
    unsigned command, instance, count, glow;
    float alpha;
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

enum { IW_STYLES = 64, IW_LIGHTS = 64, IW_CLUSTERS_X = 32, IW_CLUSTERS_Y = 16, IW_CLUSTERS_Z = 32 };

typedef struct {
    float pos[3], radius, color[3], minlight, cone[4];
} gpulight_t;

typedef struct {
    float tiles[4], slopes[2], zlogscale, zlogbias, origin[3];
    unsigned numlights;
    float fogdata[4], skyfogdata[4], winddir[3], windphase, time, screendither, texturedither;
    float lightstyles[IW_STYLES];
    gpulight_t lights[IW_LIGHTS];
} gpulightbuffer_t;

typedef struct {
    float warp, aspect, time, smooth, blend[4];
} iw_lens;

enum { IW_PALETTE_SIZE = 256, IW_TABLE_SIZE = 128 };

typedef struct {
    float gamma, contrast, dither, scale, blend[4];
} iw_grade;

#endif
