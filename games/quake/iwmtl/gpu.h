#ifndef IWMTL_GPU_H
#define IWMTL_GPU_H

#include "quakedef.h"
#include "states.h"

enum { IW_FRAMES = 3, IW_RESOURCES = 8192 };

typedef struct {
    uint64_t image, glow, lightmap, filter;
} gpu_material;

typedef struct {
    unsigned image, glow, sampler;
} gpu_skin;

typedef struct {
    unsigned vertices, indices, commands, surfaces, lightmap, stream, draws;
    unsigned cleared, marked, instance_count, call_count, texture_count;
    size_t lights, vis, instances, calls, materials;
    unsigned marks, clusters, light_count;
    qboolean batched;
    const unsigned *textures;
    gpu_skin faces[6];
    const iw_cull *cull;
    const float (*places)[4];
} gpu_brushes;

typedef struct {
    unsigned vertices, indices, image, glow, sampler;
    const iw_model_call *call;
} gpu_mesh;

typedef struct {
    iw_pipeline pipeline;
    unsigned palette;
    const unsigned *colors;
    iw_grade grade;
} gpu_output;

static inline unsigned IW_Look(softemu_t mode, float banding, float warp)
{
    unsigned coarse = mode == SOFTEMU_COARSE, banded = mode == SOFTEMU_BANDED;
    qboolean flat = banded ? banding != 0 : banding > 0, affine = banded ? warp != 0 : warp > 0;
    return (flat ? 2 : coarse | banded) << IW_LOOK_WORLD | (coarse | banded << 1) << IW_LOOK_WATER | coarse << IW_LOOK_EFFECTS |
        (coarse | affine) << IW_LOOK_MODELS | affine << IW_LOOK_AFFINE;
}

static inline iw_pipeline IW_OutputPipeline(const iw_grade *grade, qboolean palettized)
{
    if (palettized)
        return grade->dither ? IW_PRESENT_DITHERED : IW_PRESENT_PALETTE;
    return grade->gamma == 1 && grade->contrast == 1 ? IW_PRESENT : IW_PRESENT_GRADED;
}

static inline iw_pipeline IW_BrushPipeline(iw_pass pass, qboolean batched)
{
    return (iw_pipeline)(pass + (batched && pass != IW_SKY_MASK ? IW_BATCH_SOLID : IW_WORLD_SOLID));
}

static inline iw_pipeline IW_ModelPipeline(const iw_model_call *call, iw_model_pass pass)
{
    return (iw_pipeline)(IW_MDL_SOLID + call->format * 4 + (pass == IW_MODEL_SOLID ? 0 : 2) + (call->cutout ? 1 : 0));
}

static inline iw_depth IW_ModelDepth(iw_model_pass pass, iw_layout layout)
{
    return layout == IW_VEILED ? IW_DEPTH_VEIL : pass == IW_MODEL_GHOST ? IW_DEPTH_READ : IW_DEPTH_TEST;
}

void GPU_Init(SDL_Window *window);
void GPU_Shutdown(void);
qboolean GPU_CanSample(unsigned samples);
void GPU_BuildPipelines(unsigned samples, unsigned look);
qboolean GPU_CreateTarget(unsigned index, int width, int height);
qboolean GPU_CreatePalette(unsigned index);
void *GPU_CreateBuffer(unsigned index, iw_resource type, size_t size, const void *data);
qboolean GPU_CreateTexture(unsigned index, iw_resource type, int width, int height, int layers, int levels);
qboolean GPU_CreateClusters(unsigned index);
void GPU_WriteTexture(unsigned index, int layer, int level, int width, int height, const void *rgba);
void GPU_ReadTexture(unsigned index, int layer, int level, int width, int height, void *rgba);
void GPU_CreateSampler(unsigned key);
void GPU_Destroy(unsigned index);
void GPU_Wait(unsigned slot);
void GPU_Begin(void);
void GPU_BeginPass(unsigned color, qboolean layered);
void GPU_DrawQuads(unsigned stream, size_t offset, unsigned texture, unsigned sampler, iw_blend blend, int count, const vrect_t *clip);
void GPU_BeginView(const vrect_t *rect, const float viewproj[16]);
qboolean GPU_CreateBatch(unsigned index, unsigned count);
qboolean GPU_CanBatch(void);
uint64_t GPU_TextureID(unsigned index);
uint64_t GPU_SamplerID(unsigned key);
void GPU_PrepareBrushes(const gpu_brushes *brushes);
void GPU_BindBrushes(const gpu_brushes *brushes);
void GPU_DrawBrush(const gpu_brushes *brushes, unsigned call, const gpu_skin *skin, iw_pass pass);
void GPU_DrawBatch(const gpu_brushes *brushes, unsigned first, unsigned count, iw_pass pass);
void GPU_DrawSkybox(const gpu_skin faces[6]);
void GPU_BindModels(unsigned stream, size_t instances, unsigned count);
void GPU_BindLights(unsigned stream, size_t lights);
void GPU_DrawModel(const gpu_mesh *mesh, iw_model_pass pass);
void GPU_BeginWeapon(void);
void GPU_BeginVeils(void);
void GPU_ResolveVeils(void);
void GPU_DrawSprites(unsigned stream, size_t corners, unsigned texture, unsigned sampler, unsigned count, qboolean decal);
void GPU_DrawParticles(unsigned stream, size_t points, unsigned count, float size, qboolean round);
void GPU_DrawLines(unsigned stream, size_t points, unsigned count, qboolean tested);
void GPU_EndView(void);
void GPU_EndPass(void);
void GPU_BeginComposite(unsigned color, unsigned scene, const vrect_t *rect, const iw_lens *lens);
void GPU_DrawBlend(const vrect_t *rect, const iw_lens *lens);
void GPU_InitPalette(unsigned index, const unsigned *colors, unsigned metric);
void GPU_RemapPalette(unsigned index, const unsigned *colors, const iw_grade *grade);
qboolean GPU_End(unsigned slot, unsigned color, const gpu_output *output);
qboolean GPU_ReadRGB(unsigned color, const gpu_output *output, byte *rgb);

#endif
