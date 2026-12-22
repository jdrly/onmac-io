#include "gpu.h"

extern qboolean metal_store_depth;
extern double metal_gpu_time;
const void *Metal_Contents(uint32_t handle, size_t *size);
qboolean Metal_ReadDepth(float *values);
qboolean Metal_ReadStencil(byte *values);
qboolean Metal_ReadVolume(uint32_t handle, size_t size, void *cells);
#ifdef __OBJC__
#import <Metal/Metal.h>
extern id<MTLDevice> metal_device;
extern id<MTLTexture> metal_textures[IW_RESOURCES];
#endif
