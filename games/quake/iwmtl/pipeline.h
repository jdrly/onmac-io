#import <Metal/Metal.h>
#include "shaders.h"
#include "states.h"

typedef enum {
    IW_CLEAR_INDIRECT, IW_CULL_MARK, IW_GATHER_INDIRECT, IW_GATHER_BATCH, IW_CLUSTER_LIGHTS, IW_PALETTE_INIT, IW_PALETTE_POSTPROCESS, IW_KERNELS
} iw_kernel;

static const MTLPixelFormat iw_color_format = MTLPixelFormatRGB10A2Unorm;
static const MTLPixelFormat iw_depth_format = MTLPixelFormatDepth32Float_Stencil8;
static const MTLPixelFormat iw_accum_format = MTLPixelFormatRGBA16Float;
static const MTLPixelFormat iw_reveal_format = MTLPixelFormatR8Unorm;
static const MTLPixelFormat iw_drawable_format = MTLPixelFormatBGRA8Unorm;

id<MTLRenderPipelineState> IW_Pipeline(id<MTLLibrary> library, iw_pipeline which, iw_layout layout, unsigned samples, unsigned look,
    MTLRenderPipelineReflection * __autoreleasing *reflection);
id<MTLComputePipelineState> IW_Kernel(id<MTLLibrary> library, iw_kernel which,
    MTLComputePipelineReflection * __autoreleasing *reflection);
