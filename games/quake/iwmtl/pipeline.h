#import <Metal/Metal.h>
#include "shaders.h"

typedef enum {
    IW_WORLD_SOLID, IW_WORLD_CUTOUT, IW_BATCH_SOLID, IW_BATCH_CUTOUT, IW_GUI_ALPHA, IW_GUI_MULTIPLY, IW_PRESENT, IW_PIPELINES
} iw_pipeline;
typedef enum { IW_CLEAR_INDIRECT, IW_CULL_MARK, IW_GATHER_INDIRECT, IW_GATHER_BATCH, IW_KERNELS } iw_kernel;

static const MTLPixelFormat iw_color_format = MTLPixelFormatRGB10A2Unorm;
static const MTLPixelFormat iw_depth_format = MTLPixelFormatDepth32Float_Stencil8;
static const MTLPixelFormat iw_drawable_format = MTLPixelFormatBGRA8Unorm;

id<MTLRenderPipelineState> IW_Pipeline(id<MTLLibrary> library, iw_pipeline which,
    MTLRenderPipelineReflection * __autoreleasing *reflection);
id<MTLComputePipelineState> IW_Kernel(id<MTLLibrary> library, iw_kernel which,
    MTLComputePipelineReflection * __autoreleasing *reflection, id<MTLArgumentEncoder> __strong *arguments);
