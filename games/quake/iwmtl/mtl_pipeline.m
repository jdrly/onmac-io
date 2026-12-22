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
    case IW_SPRITE: return [library newFunctionWithName:@"sprite_vertex"];
    case IW_PARTICLE_SQUARE: case IW_PARTICLE_ROUND: return [library newFunctionWithName:@"particle_vertex"];
    case IW_LINES: return [library newFunctionWithName:@"line_vertex"];
    case IW_GUI_ALPHA: case IW_GUI_MULTIPLY: return [library newFunctionWithName:@"gui_vertex"];
    case IW_RESOLVE: case IW_VIEW_BLEND: case IW_VIEW_SCALE: case IW_VIEW_WARP: case IW_PRESENT: case IW_PRESENT_GRADED:
    case IW_PRESENT_PALETTE: case IW_PRESENT_DITHERED:
        return [library newFunctionWithName:@"present_vertex"];
    default: return [library newFunctionWithName:@"world_vertex"];
    }
}

static id<MTLFunction> shader(id<MTLLibrary> library, NSString *name, iw_pipeline which, iw_layout layout, unsigned look)
{
    MTLFunctionConstantValues *constants = [MTLFunctionConstantValues new];
    BOOL accumulate = layout == IW_VEILED, affine = look >> IW_LOOK_AFFINE & 1;
    unsigned dither = IW_Dither(which, look);
    NSError *error = nil;
    [constants setConstantValue:&accumulate type:MTLDataTypeBool atIndex:IW_ACCUMULATE];
    [constants setConstantValue:&dither type:MTLDataTypeUInt atIndex:IW_DITHER];
    [constants setConstantValue:&affine type:MTLDataTypeBool atIndex:IW_AFFINE];
    id<MTLFunction> function = [library newFunctionWithName:name constantValues:constants error:&error];
    if (!function)
        fprintf(stderr, "iwmtl: %s: %s\n", name.UTF8String, error.localizedDescription.UTF8String);
    return function;
}

static id<MTLFunction> fragment_function(id<MTLLibrary> library, iw_pipeline which, iw_layout layout, unsigned look)
{
    switch (which) {
    case IW_WORLD_SOLID: case IW_WORLD_SOLID_BLEND: return shader(library, @"world_solid_fragment", which, layout, look);
    case IW_WORLD_CUTOUT: case IW_WORLD_CUTOUT_BLEND: return shader(library, @"world_cutout_fragment", which, layout, look);
    case IW_WORLD_LAYERED_SKY: return shader(library, @"layered_sky_fragment", which, layout, look);
    case IW_WORLD_WATER: case IW_WORLD_WATER_BLEND: return shader(library, @"world_water_fragment", which, layout, look);
    case IW_WORLD_LIT_WATER: case IW_WORLD_LIT_WATER_BLEND: return shader(library, @"world_lit_water_fragment", which, layout, look);
    case IW_WORLD_CUBE_SKY: return shader(library, @"cube_sky_fragment", which, layout, look);
    case IW_WORLD_WINDY_SKY: return shader(library, @"windy_sky_fragment", which, layout, look);
    case IW_BATCH_SOLID: case IW_BATCH_SOLID_BLEND: return shader(library, @"batch_solid_fragment", which, layout, look);
    case IW_BATCH_CUTOUT: case IW_BATCH_CUTOUT_BLEND: return shader(library, @"batch_cutout_fragment", which, layout, look);
    case IW_BATCH_LAYERED_SKY: return shader(library, @"batch_layered_sky_fragment", which, layout, look);
    case IW_BATCH_WATER: case IW_BATCH_WATER_BLEND: return shader(library, @"batch_water_fragment", which, layout, look);
    case IW_BATCH_LIT_WATER: case IW_BATCH_LIT_WATER_BLEND: return shader(library, @"batch_lit_water_fragment", which, layout, look);
    case IW_BATCH_CUBE_SKY: return shader(library, @"batch_cube_sky_fragment", which, layout, look);
    case IW_BATCH_WINDY_SKY: return shader(library, @"batch_windy_sky_fragment", which, layout, look);
    case IW_SKYBOX: return shader(library, @"skybox_fragment", which, layout, look);
    case IW_MDL_SOLID: case IW_MDL_BLEND: case IW_MD3_SOLID: case IW_MD3_BLEND: case IW_MD5_SOLID: case IW_MD5_BLEND:
    case IW_MD5_HEAVY_SOLID: case IW_MD5_HEAVY_BLEND:
        return shader(library, @"model_fragment", which, layout, look);
    case IW_MDL_CUTOUT: case IW_MDL_CUTOUT_BLEND: case IW_MD3_CUTOUT: case IW_MD3_CUTOUT_BLEND: case IW_MD5_CUTOUT:
    case IW_MD5_CUTOUT_BLEND: case IW_MD5_HEAVY_CUTOUT: case IW_MD5_HEAVY_CUTOUT_BLEND:
        return shader(library, @"model_cutout_fragment", which, layout, look);
    case IW_SPRITE: return shader(library, @"sprite_fragment", which, layout, look);
    case IW_PARTICLE_SQUARE: return shader(library, @"square_particle_fragment", which, layout, look);
    case IW_PARTICLE_ROUND: return shader(library, @"round_particle_fragment", which, layout, look);
    case IW_LINES: return shader(library, @"line_fragment", which, layout, look);
    case IW_RESOLVE: return shader(library, @"resolve_fragment", which, layout, look);
    case IW_GUI_ALPHA: case IW_GUI_MULTIPLY: return shader(library, @"gui_fragment", which, layout, look);
    case IW_VIEW_BLEND: return shader(library, @"view_blend_fragment", which, layout, look);
    case IW_VIEW_SCALE: return shader(library, @"view_scale_fragment", which, layout, look);
    case IW_VIEW_WARP: return shader(library, @"view_warp_fragment", which, layout, look);
    case IW_PRESENT: return shader(library, @"present_fragment", which, layout, look);
    case IW_PRESENT_GRADED: return shader(library, @"graded_fragment", which, layout, look);
    case IW_PRESENT_PALETTE: return shader(library, @"palette_fragment", which, layout, look);
    case IW_PRESENT_DITHERED: return shader(library, @"dithered_fragment", which, layout, look);
    default: return nil;
    }
}

id<MTLRenderPipelineState> IW_Pipeline(id<MTLLibrary> library, iw_pipeline which, iw_layout layout, unsigned samples, unsigned look,
    MTLRenderPipelineReflection * __autoreleasing *reflection)
{
    static NSString *const names[IW_PIPELINES] = {
        [IW_WORLD_SOLID] = @"world solid", [IW_WORLD_CUTOUT] = @"world cutout",
        [IW_WORLD_SOLID_BLEND] = @"world solid blend", [IW_WORLD_CUTOUT_BLEND] = @"world cutout blend", [IW_WORLD_LAYERED_SKY] = @"world layered sky",
        [IW_WORLD_WATER] = @"world water", [IW_WORLD_WATER_BLEND] = @"world water blend",
        [IW_WORLD_LIT_WATER] = @"world lit water", [IW_WORLD_LIT_WATER_BLEND] = @"world lit water blend",
        [IW_WORLD_CUBE_SKY] = @"cube sky", [IW_WORLD_WINDY_SKY] = @"windy sky", [IW_WORLD_SKY_MASK] = @"sky mask",
        [IW_BATCH_SOLID] = @"batch solid", [IW_BATCH_CUTOUT] = @"batch cutout",
        [IW_BATCH_SOLID_BLEND] = @"batch solid blend", [IW_BATCH_CUTOUT_BLEND] = @"batch cutout blend", [IW_BATCH_LAYERED_SKY] = @"batch layered sky",
        [IW_BATCH_WATER] = @"batch water", [IW_BATCH_WATER_BLEND] = @"batch water blend",
        [IW_BATCH_LIT_WATER] = @"batch lit water", [IW_BATCH_LIT_WATER_BLEND] = @"batch lit water blend",
        [IW_BATCH_CUBE_SKY] = @"batch cube sky", [IW_BATCH_WINDY_SKY] = @"batch windy sky",
        [IW_MDL_SOLID] = @"mdl solid", [IW_MDL_CUTOUT] = @"mdl cutout", [IW_MDL_BLEND] = @"mdl blend",
        [IW_MDL_CUTOUT_BLEND] = @"mdl cutout blend", [IW_MD3_SOLID] = @"md3 solid", [IW_MD3_CUTOUT] = @"md3 cutout",
        [IW_MD3_BLEND] = @"md3 blend", [IW_MD3_CUTOUT_BLEND] = @"md3 cutout blend",
        [IW_MD5_SOLID] = @"md5 solid", [IW_MD5_CUTOUT] = @"md5 cutout", [IW_MD5_BLEND] = @"md5 blend",
        [IW_MD5_CUTOUT_BLEND] = @"md5 cutout blend", [IW_MD5_HEAVY_SOLID] = @"md5 heavy solid",
        [IW_MD5_HEAVY_CUTOUT] = @"md5 heavy cutout", [IW_MD5_HEAVY_BLEND] = @"md5 heavy blend",
        [IW_MD5_HEAVY_CUTOUT_BLEND] = @"md5 heavy cutout blend", [IW_SPRITE] = @"sprite",
        [IW_PARTICLE_SQUARE] = @"square particle", [IW_PARTICLE_ROUND] = @"round particle", [IW_RESOLVE] = @"resolve", [IW_LINES] = @"lines",
        [IW_SKYBOX] = @"skybox", [IW_GUI_ALPHA] = @"gui alpha", [IW_GUI_MULTIPLY] = @"gui multiply", [IW_PRESENT] = @"present",
        [IW_VIEW_BLEND] = @"view blend", [IW_VIEW_SCALE] = @"view scale", [IW_VIEW_WARP] = @"view warp",
        [IW_PRESENT_GRADED] = @"present graded", [IW_PRESENT_PALETTE] = @"present palette", [IW_PRESENT_DITHERED] = @"present dithered",
    };
    static NSString *const layouts[IW_LAYOUTS] = {@"plain", @"direct", @"veiled", @"flat", @"output"};
    static const MTLBlendFactor factors[IW_MIXINGS][2] = {
        [IW_MIX] = {MTLBlendFactorSourceAlpha, MTLBlendFactorOneMinusSourceAlpha},
        [IW_SCALE] = {MTLBlendFactorZero, MTLBlendFactorSourceColor}, [IW_SUM] = {MTLBlendFactorOne, MTLBlendFactorOne},
        [IW_FADE] = {MTLBlendFactorZero, MTLBlendFactorOneMinusSourceColor},
    };
    const MTLPixelFormat formats[IW_TARGETS] = {
        layout == IW_OUTPUT ? iw_drawable_format : iw_color_format, iw_accum_format, iw_reveal_format,
    };
    MTLRenderPipelineDescriptor *descriptor = [MTLRenderPipelineDescriptor new];
    descriptor.label = [NSString stringWithFormat:@"%@ %@", names[which], layouts[layout]];
    descriptor.vertexFunction = vertex_function(library, which);
    descriptor.fragmentFunction = fragment_function(library, which, layout, look);
    descriptor.supportIndirectCommandBuffers = which >= IW_WORLD_SKY_MASK && which <= IW_BATCH_WINDY_SKY;
    descriptor.rasterSampleCount = layout >= IW_FLAT ? 1 : samples;
    if (layout < IW_FLAT)
        descriptor.depthAttachmentPixelFormat = descriptor.stencilAttachmentPixelFormat = iw_depth_format;
    for (unsigned target = 0; target < (layout == IW_DIRECT || layout == IW_VEILED ? IW_TARGETS : 1); ++target) {
        MTLRenderPipelineColorAttachmentDescriptor *color = descriptor.colorAttachments[target];
        iw_mixing mixing = IW_Mixing(which, layout, target);
        color.pixelFormat = formats[target];
        if (mixing == IW_DISCARD)
            color.writeMask = MTLColorWriteMaskNone;
        if (mixing <= IW_REPLACE)
            continue;
        color.blendingEnabled = YES;
        color.sourceRGBBlendFactor = color.sourceAlphaBlendFactor = factors[mixing][0];
        color.destinationRGBBlendFactor = color.destinationAlphaBlendFactor = factors[mixing][1];
    }
    if (!descriptor.vertexFunction || (!descriptor.fragmentFunction && which != IW_WORLD_SKY_MASK))
        return nil;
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
    case IW_CLUSTER_LIGHTS: function = [library newFunctionWithName:@"cluster_lights"]; break;
    case IW_PALETTE_INIT: function = [library newFunctionWithName:@"palette_init"]; break;
    default: function = [library newFunctionWithName:@"palette_postprocess"]; break;
    }
    NSError *error = nil;
    MTLPipelineOption options = reflection ? MTLPipelineOptionBindingInfo | MTLPipelineOptionBufferTypeInfo : 0;
    id<MTLComputePipelineState> pipeline = [library.device newComputePipelineStateWithFunction:function
        options:options reflection:reflection error:&error];
    if (!pipeline)
        fprintf(stderr, "iwmtl: %s kernel: %s\n", function.name.UTF8String, error.localizedDescription.UTF8String);
    return pipeline;
}
