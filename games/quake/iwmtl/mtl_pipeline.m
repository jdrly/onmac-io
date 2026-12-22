#include <stdio.h>
#import "pipeline.h"

static id<MTLFunction> vertex_function(id<MTLLibrary> library, iw_pipeline which)
{
    switch (which) {
    case IW_WORLD_LAYERED_SKY: case IW_WORLD_CUBE_SKY: case IW_WORLD_WINDY_SKY: case IW_WORLD_SKY_MASK: case IW_BATCH_LAYERED_SKY:
    case IW_BATCH_CUBE_SKY: case IW_BATCH_WINDY_SKY:
        return [library newFunctionWithName:@"sky_vertex"];
    case IW_SKYBOX: return [library newFunctionWithName:@"skybox_vertex"];
    case IW_MDL_SOLID: case IW_MDL_CUTOUT: case IW_MDL_BLEND: case IW_MDL_CUTOUT_BLEND:
        return [library newFunctionWithName:@"mdl_vertex"];
    case IW_MD3_SOLID: case IW_MD3_CUTOUT: case IW_MD3_BLEND: case IW_MD3_CUTOUT_BLEND:
        return [library newFunctionWithName:@"md3_vertex"];
    case IW_MD5_SOLID: case IW_MD5_CUTOUT: case IW_MD5_BLEND: case IW_MD5_CUTOUT_BLEND:
        return [library newFunctionWithName:@"md5_vertex"];
    case IW_MD5_HEAVY_SOLID: case IW_MD5_HEAVY_CUTOUT: case IW_MD5_HEAVY_BLEND: case IW_MD5_HEAVY_CUTOUT_BLEND:
        return [library newFunctionWithName:@"md5_heavy_vertex"];
    case IW_SKELETON: return [library newFunctionWithName:@"skeleton_vertex"];
    case IW_GUI_ALPHA: case IW_GUI_MULTIPLY: return [library newFunctionWithName:@"gui_vertex"];
    case IW_PRESENT: return [library newFunctionWithName:@"present_vertex"];
    default: return [library newFunctionWithName:@"world_vertex"];
    }
}

static id<MTLFunction> fragment_function(id<MTLLibrary> library, iw_pipeline which)
{
    switch (which) {
    case IW_WORLD_SOLID: return [library newFunctionWithName:@"world_solid_fragment"];
    case IW_WORLD_CUTOUT: return [library newFunctionWithName:@"world_cutout_fragment"];
    case IW_WORLD_LAYERED_SKY: return [library newFunctionWithName:@"layered_sky_fragment"];
    case IW_WORLD_WATER: case IW_WORLD_WATER_BLEND: return [library newFunctionWithName:@"world_water_fragment"];
    case IW_WORLD_LIT_WATER: case IW_WORLD_LIT_WATER_BLEND: return [library newFunctionWithName:@"world_lit_water_fragment"];
    case IW_WORLD_CUBE_SKY: return [library newFunctionWithName:@"cube_sky_fragment"];
    case IW_WORLD_WINDY_SKY: return [library newFunctionWithName:@"windy_sky_fragment"];
    case IW_BATCH_SOLID: return [library newFunctionWithName:@"batch_solid_fragment"];
    case IW_BATCH_CUTOUT: return [library newFunctionWithName:@"batch_cutout_fragment"];
    case IW_BATCH_LAYERED_SKY: return [library newFunctionWithName:@"batch_layered_sky_fragment"];
    case IW_BATCH_WATER: case IW_BATCH_WATER_BLEND: return [library newFunctionWithName:@"batch_water_fragment"];
    case IW_BATCH_LIT_WATER: case IW_BATCH_LIT_WATER_BLEND: return [library newFunctionWithName:@"batch_lit_water_fragment"];
    case IW_BATCH_CUBE_SKY: return [library newFunctionWithName:@"batch_cube_sky_fragment"];
    case IW_BATCH_WINDY_SKY: return [library newFunctionWithName:@"batch_windy_sky_fragment"];
    case IW_SKYBOX: return [library newFunctionWithName:@"skybox_fragment"];
    case IW_MDL_SOLID: case IW_MDL_BLEND: case IW_MD3_SOLID: case IW_MD3_BLEND: case IW_MD5_SOLID: case IW_MD5_BLEND:
    case IW_MD5_HEAVY_SOLID: case IW_MD5_HEAVY_BLEND:
        return [library newFunctionWithName:@"model_fragment"];
    case IW_MDL_CUTOUT: case IW_MDL_CUTOUT_BLEND: case IW_MD3_CUTOUT: case IW_MD3_CUTOUT_BLEND: case IW_MD5_CUTOUT:
    case IW_MD5_CUTOUT_BLEND: case IW_MD5_HEAVY_CUTOUT: case IW_MD5_HEAVY_CUTOUT_BLEND:
        return [library newFunctionWithName:@"model_cutout_fragment"];
    case IW_SKELETON: return [library newFunctionWithName:@"skeleton_fragment"];
    case IW_GUI_ALPHA: case IW_GUI_MULTIPLY: return [library newFunctionWithName:@"gui_fragment"];
    case IW_PRESENT: return [library newFunctionWithName:@"present_fragment"];
    default: return nil;
    }
}

id<MTLRenderPipelineState> IW_Pipeline(id<MTLLibrary> library, iw_pipeline which,
    MTLRenderPipelineReflection * __autoreleasing *reflection)
{
    static NSString *const names[IW_PIPELINES] = {
        [IW_WORLD_SOLID] = @"world solid", [IW_WORLD_CUTOUT] = @"world cutout", [IW_WORLD_LAYERED_SKY] = @"world layered sky",
        [IW_WORLD_WATER] = @"world water", [IW_WORLD_WATER_BLEND] = @"world water blend",
        [IW_WORLD_LIT_WATER] = @"world lit water", [IW_WORLD_LIT_WATER_BLEND] = @"world lit water blend",
        [IW_WORLD_CUBE_SKY] = @"cube sky", [IW_WORLD_WINDY_SKY] = @"windy sky", [IW_WORLD_SKY_MASK] = @"sky mask",
        [IW_BATCH_SOLID] = @"batch solid", [IW_BATCH_CUTOUT] = @"batch cutout", [IW_BATCH_LAYERED_SKY] = @"batch layered sky",
        [IW_BATCH_WATER] = @"batch water", [IW_BATCH_WATER_BLEND] = @"batch water blend",
        [IW_BATCH_LIT_WATER] = @"batch lit water", [IW_BATCH_LIT_WATER_BLEND] = @"batch lit water blend",
        [IW_BATCH_CUBE_SKY] = @"batch cube sky", [IW_BATCH_WINDY_SKY] = @"batch windy sky",
        [IW_MDL_SOLID] = @"mdl solid", [IW_MDL_CUTOUT] = @"mdl cutout", [IW_MDL_BLEND] = @"mdl blend",
        [IW_MDL_CUTOUT_BLEND] = @"mdl cutout blend", [IW_MD3_SOLID] = @"md3 solid", [IW_MD3_CUTOUT] = @"md3 cutout",
        [IW_MD3_BLEND] = @"md3 blend", [IW_MD3_CUTOUT_BLEND] = @"md3 cutout blend",
        [IW_MD5_SOLID] = @"md5 solid", [IW_MD5_CUTOUT] = @"md5 cutout", [IW_MD5_BLEND] = @"md5 blend",
        [IW_MD5_CUTOUT_BLEND] = @"md5 cutout blend", [IW_MD5_HEAVY_SOLID] = @"md5 heavy solid",
        [IW_MD5_HEAVY_CUTOUT] = @"md5 heavy cutout", [IW_MD5_HEAVY_BLEND] = @"md5 heavy blend",
        [IW_MD5_HEAVY_CUTOUT_BLEND] = @"md5 heavy cutout blend", [IW_SKELETON] = @"skeleton",
        [IW_SKYBOX] = @"skybox", [IW_GUI_ALPHA] = @"gui alpha", [IW_GUI_MULTIPLY] = @"gui multiply", [IW_PRESENT] = @"present",
    };
    MTLRenderPipelineDescriptor *descriptor = [MTLRenderPipelineDescriptor new];
    MTLRenderPipelineColorAttachmentDescriptor *color = descriptor.colorAttachments[0];
    BOOL multiply = which == IW_GUI_MULTIPLY;
    BOOL model = which >= IW_MDL_SOLID && which <= IW_MD5_HEAVY_CUTOUT_BLEND;
    descriptor.label = names[which];
    descriptor.vertexFunction = vertex_function(library, which);
    descriptor.fragmentFunction = fragment_function(library, which);
    descriptor.supportIndirectCommandBuffers = which >= IW_WORLD_SKY_MASK && which <= IW_BATCH_WINDY_SKY;
    color.pixelFormat = which == IW_PRESENT ? iw_drawable_format : iw_color_format;
    if (which != IW_PRESENT)
        descriptor.depthAttachmentPixelFormat = descriptor.stencilAttachmentPixelFormat = iw_depth_format;
    if (which == IW_WORLD_SKY_MASK)
        color.writeMask = MTLColorWriteMaskNone;
    if (which == IW_WORLD_WATER_BLEND || which == IW_WORLD_LIT_WATER_BLEND || which == IW_BATCH_WATER_BLEND ||
        which == IW_BATCH_LIT_WATER_BLEND || (model && (which - IW_MDL_SOLID) & 2) || which == IW_GUI_ALPHA || multiply) {
        color.blendingEnabled = YES;
        color.sourceRGBBlendFactor = color.sourceAlphaBlendFactor =
            multiply ? MTLBlendFactorZero : MTLBlendFactorSourceAlpha;
        color.destinationRGBBlendFactor = color.destinationAlphaBlendFactor =
            multiply ? MTLBlendFactorSourceColor : MTLBlendFactorOneMinusSourceAlpha;
    }
    NSError *error = nil;
    MTLPipelineOption options = reflection ? MTLPipelineOptionBindingInfo | MTLPipelineOptionBufferTypeInfo : 0;
    id<MTLRenderPipelineState> pipeline = [library.device newRenderPipelineStateWithDescriptor:descriptor
        options:options reflection:reflection error:&error];
    if (!pipeline)
        fprintf(stderr, "iwmtl: %s pipeline: %s\n", descriptor.label.UTF8String, error.localizedDescription.UTF8String);
    return pipeline;
}

id<MTLComputePipelineState> IW_Kernel(id<MTLLibrary> library, iw_kernel which,
    MTLComputePipelineReflection * __autoreleasing *reflection)
{
    id<MTLFunction> function = nil;
    switch (which) {
    case IW_CLEAR_INDIRECT: function = [library newFunctionWithName:@"clear_indirect"]; break;
    case IW_CULL_MARK: function = [library newFunctionWithName:@"cull_mark"]; break;
    case IW_GATHER_INDIRECT: function = [library newFunctionWithName:@"gather_indirect"]; break;
    case IW_GATHER_BATCH: function = [library newFunctionWithName:@"gather_batch"]; break;
    default: function = [library newFunctionWithName:@"cluster_lights"]; break;
    }
    NSError *error = nil;
    MTLPipelineOption options = reflection ? MTLPipelineOptionBindingInfo | MTLPipelineOptionBufferTypeInfo : 0;
    id<MTLComputePipelineState> pipeline = [library.device newComputePipelineStateWithFunction:function
        options:options reflection:reflection error:&error];
    if (!pipeline)
        fprintf(stderr, "iwmtl: %s kernel: %s\n", function.name.UTF8String, error.localizedDescription.UTF8String);
    return pipeline;
}
