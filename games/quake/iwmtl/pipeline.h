#import <Metal/Metal.h>
#include "shaders.h"

typedef enum { IW_WORLD_SOLID, IW_WORLD_CUTOUT, IW_GUI_ALPHA, IW_GUI_MULTIPLY, IW_PRESENT, IW_PIPELINES } iw_pipeline;

static const MTLPixelFormat iw_color_format = MTLPixelFormatRGB10A2Unorm;
static const MTLPixelFormat iw_depth_format = MTLPixelFormatDepth32Float_Stencil8;
static const MTLPixelFormat iw_drawable_format = MTLPixelFormatBGRA8Unorm;

id<MTLRenderPipelineState> IW_Pipeline(id<MTLLibrary> library, iw_pipeline which,
    MTLRenderPipelineReflection * __autoreleasing *reflection);
