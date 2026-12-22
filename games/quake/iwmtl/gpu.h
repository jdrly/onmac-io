#ifndef IWMTL_GPU_H
#define IWMTL_GPU_H

#include "quakedef.h"

enum { IW_FRAMES = 3, IW_RESOURCES = 8192 };

void GPU_Init(SDL_Window *window);
void GPU_Shutdown(void);
qboolean GPU_CreateTarget(unsigned index, iw_resource type, int width, int height);
void GPU_Destroy(unsigned index);
void GPU_Wait(unsigned slot);
void GPU_Begin(unsigned color, unsigned depth);
qboolean GPU_End(unsigned slot, qboolean present);
qboolean GPU_ReadRGB(byte *rgb);

#endif
