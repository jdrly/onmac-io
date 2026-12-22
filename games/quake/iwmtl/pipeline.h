#import <Metal/Metal.h>
#include "shaders.h"

typedef enum {
    IW_WORLD_SOLID, IW_WORLD_CUTOUT, IW_WORLD_LAYERED_SKY, IW_WORLD_WATER, IW_WORLD_WATER_BLEND, IW_WORLD_LIT_WATER,
    IW_WORLD_LIT_WATER_BLEND, IW_WORLD_CUBE_SKY, IW_WORLD_WINDY_SKY, IW_WORLD_SKY_MASK, IW_BATCH_SOLID, IW_BATCH_CUTOUT,
    IW_BATCH_LAYERED_SKY, IW_BATCH_WATER, IW_BATCH_WATER_BLEND, IW_BATCH_LIT_WATER, IW_BATCH_LIT_WATER_BLEND,
    IW_BATCH_CUBE_SKY, IW_BATCH_WINDY_SKY, IW_SKYBOX, IW_MDL_SOLID, IW_MDL_CUTOUT, IW_MDL_BLEND, IW_MDL_CUTOUT_BLEND, IW_MD3_SOLID,
    IW_MD3_CUTOUT, IW_MD3_BLEND, IW_MD3_CUTOUT_BLEND, IW_MD5_SOLID, IW_MD5_CUTOUT, IW_MD5_BLEND, IW_MD5_CUTOUT_BLEND, IW_MD5_HEAVY_SOLID,
    IW_MD5_HEAVY_CUTOUT, IW_MD5_HEAVY_BLEND, IW_MD5_HEAVY_CUTOUT_BLEND, IW_SKELETON, IW_GUI_ALPHA, IW_GUI_MULTIPLY, IW_PRESENT, IW_PIPELINES
} iw_pipeline;
typedef enum { IW_CLEAR_INDIRECT, IW_CULL_MARK, IW_GATHER_INDIRECT, IW_GATHER_BATCH, IW_CLUSTER_LIGHTS, IW_KERNELS } iw_kernel;

static const MTLPixelFormat iw_color_format = MTLPixelFormatRGB10A2Unorm;
static const MTLPixelFormat iw_depth_format = MTLPixelFormatDepth32Float_Stencil8;
static const MTLPixelFormat iw_drawable_format = MTLPixelFormatBGRA8Unorm;

id<MTLRenderPipelineState> IW_Pipeline(id<MTLLibrary> library, iw_pipeline which,
    MTLRenderPipelineReflection * __autoreleasing *reflection);
id<MTLComputePipelineState> IW_Kernel(id<MTLLibrary> library, iw_kernel which,
    MTLComputePipelineReflection * __autoreleasing *reflection);
