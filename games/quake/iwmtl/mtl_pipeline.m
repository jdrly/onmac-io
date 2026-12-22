#include <stdio.h>
#import "pipeline.h"

id<MTLRenderPipelineState> IW_Pipeline(id<MTLLibrary> library, iw_pipeline which,
    MTLRenderPipelineReflection * __autoreleasing *reflection)
{
    MTLRenderPipelineDescriptor *descriptor = [MTLRenderPipelineDescriptor new];
    if (which == IW_WORLD_SOLID || which == IW_WORLD_CUTOUT) {
        BOOL cutout = which == IW_WORLD_CUTOUT;
        descriptor.label = cutout ? @"world cutout" : @"world solid";
        descriptor.vertexFunction = [library newFunctionWithName:@"world_vertex"];
        descriptor.fragmentFunction = cutout ? [library newFunctionWithName:@"world_cutout_fragment"] :
            [library newFunctionWithName:@"world_solid_fragment"];
        descriptor.colorAttachments[0].pixelFormat = iw_color_format;
        descriptor.depthAttachmentPixelFormat = iw_depth_format;
        descriptor.stencilAttachmentPixelFormat = iw_depth_format;
    } else if (which != IW_PRESENT) {
        BOOL multiply = which == IW_GUI_MULTIPLY;
        descriptor.label = multiply ? @"gui multiply" : @"gui alpha";
        descriptor.vertexFunction = [library newFunctionWithName:@"gui_vertex"];
        descriptor.fragmentFunction = [library newFunctionWithName:@"gui_fragment"];
        MTLRenderPipelineColorAttachmentDescriptor *color = descriptor.colorAttachments[0];
        color.pixelFormat = iw_color_format;
        color.blendingEnabled = YES;
        color.sourceRGBBlendFactor = color.sourceAlphaBlendFactor =
            multiply ? MTLBlendFactorZero : MTLBlendFactorSourceAlpha;
        color.destinationRGBBlendFactor = color.destinationAlphaBlendFactor =
            multiply ? MTLBlendFactorSourceColor : MTLBlendFactorOneMinusSourceAlpha;
        descriptor.depthAttachmentPixelFormat = iw_depth_format;
        descriptor.stencilAttachmentPixelFormat = iw_depth_format;
    } else {
        descriptor.label = @"present";
        descriptor.vertexFunction = [library newFunctionWithName:@"present_vertex"];
        descriptor.fragmentFunction = [library newFunctionWithName:@"present_fragment"];
        descriptor.colorAttachments[0].pixelFormat = iw_drawable_format;
    }
    NSError *error = nil;
    MTLPipelineOption options = reflection ? MTLPipelineOptionBindingInfo | MTLPipelineOptionBufferTypeInfo : 0;
    id<MTLRenderPipelineState> pipeline = [library.device newRenderPipelineStateWithDescriptor:descriptor
        options:options reflection:reflection error:&error];
    if (!pipeline)
        fprintf(stderr, "iwmtl: %s pipeline: %s\n", descriptor.label.UTF8String, error.localizedDescription.UTF8String);
    return pipeline;
}
