#include <stdio.h>
#import "pipeline.h"

id<MTLRenderPipelineState> IW_Pipeline(id<MTLLibrary> library, iw_pipeline which,
    MTLRenderPipelineReflection * __autoreleasing *reflection)
{
    MTLRenderPipelineDescriptor *descriptor = [MTLRenderPipelineDescriptor new];
    if (which == IW_SCENE) {
        descriptor.label = @"scene";
        descriptor.vertexFunction = [library newFunctionWithName:@"scene_vertex"];
        descriptor.fragmentFunction = [library newFunctionWithName:@"scene_fragment"];
        descriptor.colorAttachments[0].pixelFormat = iw_color_format;
        descriptor.depthAttachmentPixelFormat = iw_depth_format;
        descriptor.stencilAttachmentPixelFormat = iw_depth_format;
    } else {
        descriptor.label = @"present";
        descriptor.vertexFunction = [library newFunctionWithName:@"present_vertex"];
        descriptor.fragmentFunction = [library newFunctionWithName:@"present_fragment"];
        descriptor.colorAttachments[0].pixelFormat = iw_drawable_format;
    }
    NSError *error = nil;
    MTLPipelineOption options = reflection ? MTLPipelineOptionArgumentInfo | MTLPipelineOptionBufferTypeInfo : 0;
    id<MTLRenderPipelineState> pipeline = [library.device newRenderPipelineStateWithDescriptor:descriptor
        options:options reflection:reflection error:&error];
    if (!pipeline)
        fprintf(stderr, "iwmtl: %s pipeline: %s\n", descriptor.label.UTF8String, error.localizedDescription.UTF8String);
    return pipeline;
}
