#ifndef IWMTL_GPU_H
#define IWMTL_GPU_H

#include "quakedef.h"

enum { IW_FRAMES = 3, IW_RESOURCES = 8192 };

void GPU_Init(SDL_Window *window);
void GPU_Shutdown(void);
qboolean GPU_CreateTarget(unsigned index, iw_resource type, int width, int height);
void *GPU_CreateBuffer(unsigned index, iw_resource type, size_t size, const void *data);
qboolean GPU_CreateTexture(unsigned index, iw_resource type, int width, int height, int layers, int levels);
void GPU_WriteTexture(unsigned index, int layer, int level, int width, int height, const void *rgba);
void GPU_ReadTexture(unsigned index, int layer, int level, int width, int height, void *rgba);
void GPU_CreateSampler(unsigned key);
void GPU_Destroy(unsigned index);
void GPU_Wait(unsigned slot);
void GPU_Begin(unsigned color, unsigned depth);
void GPU_DrawQuads(unsigned stream, size_t offset, unsigned texture, unsigned sampler, iw_blend blend, int count);
qboolean GPU_End(unsigned slot, qboolean present);
qboolean GPU_ReadRGB(byte *rgb);

#endif
