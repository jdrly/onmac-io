#include "gpu.h"

extern qboolean metal_store_depth;
qboolean Metal_ReadDepth(float *values);
#ifdef __OBJC__
#import <Metal/Metal.h>
extern id<MTLDevice> metal_device;
extern id<MTLTexture> metal_textures[IW_RESOURCES];
#endif
