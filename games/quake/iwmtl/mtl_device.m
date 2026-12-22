#include "metal.h"
#import <QuartzCore/CAMetalLayer.h>
#import "pipeline.h"

id<MTLDevice> metal_device;
id<MTLTexture> metal_textures[IW_RESOURCES];
static id<MTLCommandQueue> queue;
static id<MTLRenderPipelineState> pipelines[IW_PIPELINES];
static id<MTLDepthStencilState> depth_test, depth_ignore;
static id<MTLBuffer> buffers[IW_RESOURCES];
static id<MTLSamplerState> samplers[IW_SAMPLERS];
static iw_pipeline bound;
static unsigned bound_texture, bound_sampler;
static id<MTLBuffer> brush_indices;
static id<MTLCommandBuffer> submitted[IW_FRAMES];
static id<MTLCommandBuffer> commands;
static id<MTLRenderCommandEncoder> encoder;
static SDL_MetalView view;
static CAMetalLayer *layer;
static id<MTLTexture> scene_color, scene_depth;
_Static_assert(sizeof(guivertex_t) == 20 && offsetof(guivertex_t, uv) == 8 && offsetof(guivertex_t, color) == 16,
    "guivertex_t must match MSL");
_Static_assert(sizeof(glvert_t) == 36 && offsetof(glvert_t, st) == 12 && offsetof(glvert_t, lmofs) == 28 &&
    offsetof(glvert_t, styles) == 32, "glvert_t must match MSL");
_Static_assert(sizeof(iw_instance) == 64 && offsetof(iw_instance, bias) == 48, "iw_instance must match MSL");
_Static_assert((int)IW_NEARESTMIP == MTLSamplerMipFilterNearest && (int)IW_LINEARMIP == MTLSamplerMipFilterLinear,
    "iw_mip must match MTLSamplerMipFilter");
qboolean metal_store_depth;

Uint32 IW_WindowFlags(void)
{
    return strcmp(SDL_GetCurrentVideoDriver(), "dummy") ? SDL_WINDOW_METAL | SDL_WINDOW_ALLOW_HIGHDPI : 0;
}

void IW_SetVSync(qboolean enabled)
{
    layer.displaySyncEnabled = enabled;
}

void GPU_Init(SDL_Window *window)
{
    @autoreleasepool {
        metal_device = MTLCreateSystemDefaultDevice();
        queue = [metal_device newCommandQueue];
        if (!queue)
            Sys_Error("iwmtl: no Metal device");
        char *directory = SDL_GetBasePath();
        const char *path = va("%siwmtl.metallib", directory ? directory : "");
        SDL_free(directory);
        NSError *error = nil;
        id<MTLLibrary> library = [metal_device newLibraryWithURL:[NSURL fileURLWithPath:@(path)] error:&error];
        if (!library)
            Sys_Error("iwmtl: could not load %s: %s", path, error.localizedDescription.UTF8String);
        for (iw_pipeline which = 0; which < IW_PIPELINES; ++which, ++iw.pipelines)
            if (!(pipelines[which] = IW_Pipeline(library, which, NULL)))
                Sys_Error("iwmtl: could not create a render pipeline");
        MTLDepthStencilDescriptor *depth = [MTLDepthStencilDescriptor new];
        depth_ignore = [metal_device newDepthStencilStateWithDescriptor:depth];
        depth.depthCompareFunction = MTLCompareFunctionGreaterEqual;
        depth.depthWriteEnabled = YES;
        depth_test = [metal_device newDepthStencilStateWithDescriptor:depth];
        if (!(SDL_GetWindowFlags(window) & SDL_WINDOW_METAL))
            return;
        view = SDL_Metal_CreateView(window);
        layer = (__bridge CAMetalLayer *)SDL_Metal_GetLayer(view);
        if (!layer)
            Sys_Error("iwmtl: could not create a Metal view: %s", SDL_GetError());
        layer.device = metal_device;
        layer.pixelFormat = iw_drawable_format;
    }
}

void GPU_Shutdown(void)
{
    @autoreleasepool {
        scene_color = scene_depth = nil;
        layer = nil;
        SDL_Metal_DestroyView(view);
        view = NULL;
        for (iw_pipeline which = 0; which < IW_PIPELINES; ++which)
            pipelines[which] = nil;
        for (unsigned key = 0; key < IW_SAMPLERS; ++key)
            samplers[key] = nil;
        depth_test = depth_ignore = nil;
        queue = nil;
        metal_device = nil;
    }
}

qboolean GPU_CreateTarget(unsigned index, iw_resource type, int width, int height)
{
    @autoreleasepool {
        MTLTextureDescriptor *descriptor = [MTLTextureDescriptor
            texture2DDescriptorWithPixelFormat:type == IW_COLOR ? iw_color_format : iw_depth_format
            width:width height:height mipmapped:NO];
        descriptor.storageMode = MTLStorageModePrivate;
        descriptor.usage = MTLTextureUsageRenderTarget | (type == IW_COLOR ? MTLTextureUsageShaderRead : 0);
        metal_textures[index] = [metal_device newTextureWithDescriptor:descriptor];
        return metal_textures[index] != nil;
    }
}

void GPU_Destroy(unsigned index)
{
    metal_textures[index] = nil;
    buffers[index] = nil;
}

void *GPU_CreateBuffer(unsigned index, iw_resource type, size_t size, const void *data)
{
    @autoreleasepool {
        if (type == IW_STREAM)
            buffers[index] = [metal_device newBufferWithLength:size
                options:MTLResourceStorageModeShared | MTLResourceCPUCacheModeWriteCombined |
                    MTLResourceHazardTrackingModeUntracked];
        else
            buffers[index] = [metal_device newBufferWithBytes:data length:size
                options:MTLResourceStorageModeShared | MTLResourceHazardTrackingModeUntracked];
        return buffers[index].contents;
    }
}

qboolean GPU_CreateTexture(unsigned index, iw_resource type, int width, int height, int layers, int levels)
{
    @autoreleasepool {
        MTLTextureDescriptor *descriptor = [MTLTextureDescriptor new];
        descriptor.textureType = type == IW_CUBE ? MTLTextureTypeCube :
            type == IW_ARRAY ? MTLTextureType2DArray : MTLTextureType2D;
        descriptor.pixelFormat = MTLPixelFormatRGBA8Unorm;
        descriptor.width = width;
        descriptor.height = height;
        descriptor.arrayLength = type == IW_ARRAY ? layers : 1;
        descriptor.mipmapLevelCount = levels;
        descriptor.storageMode = MTLStorageModeShared;
        descriptor.hazardTrackingMode = MTLHazardTrackingModeUntracked;
        descriptor.usage = MTLTextureUsageShaderRead;
        metal_textures[index] = [metal_device newTextureWithDescriptor:descriptor];
        return metal_textures[index] != nil;
    }
}

void GPU_WriteTexture(unsigned index, int layer, int level, int width, int height, const void *rgba)
{
    [metal_textures[index] replaceRegion:MTLRegionMake2D(0, 0, width, height) mipmapLevel:level slice:layer
        withBytes:rgba bytesPerRow:width * 4 bytesPerImage:0];
}

void GPU_ReadTexture(unsigned index, int layer, int level, int width, int height, void *rgba)
{
    [metal_textures[index] getBytes:rgba bytesPerRow:width * 4 bytesPerImage:0
        fromRegion:MTLRegionMake2D(0, 0, width, height) mipmapLevel:level slice:layer];
}

void GPU_CreateSampler(unsigned key)
{
    @autoreleasepool {
        MTLSamplerDescriptor *descriptor = [MTLSamplerDescriptor new];
        descriptor.minFilter = descriptor.magFilter = key & 1 ? MTLSamplerMinMagFilterLinear : MTLSamplerMinMagFilterNearest;
        descriptor.mipFilter = (MTLSamplerMipFilter)(key >> 1 & 3);
        descriptor.sAddressMode = descriptor.tAddressMode = descriptor.rAddressMode =
            key & 8 ? MTLSamplerAddressModeClampToEdge : MTLSamplerAddressModeRepeat;
        descriptor.maxAnisotropy = (key >> 4) + 1;
        samplers[key] = [metal_device newSamplerStateWithDescriptor:descriptor];
        if (!samplers[key])
            Sys_Error("iwmtl: could not create a sampler");
    }
}

static void complete(id<MTLCommandBuffer> buffer)
{
    [buffer waitUntilCompleted];
    if (buffer.status == MTLCommandBufferStatusError) {
        ++iw.errors;
        fprintf(stderr, "iwmtl: command buffer error: %s\n", buffer.error.localizedDescription.UTF8String);
    }
}

void GPU_Wait(unsigned slot)
{
    @autoreleasepool {
        complete(submitted[slot]);
        submitted[slot] = nil;
    }
}

void GPU_Begin(unsigned color, unsigned depth)
{
    @autoreleasepool {
        scene_color = metal_textures[color];
        scene_depth = metal_textures[depth];
        MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
        pass.colorAttachments[0].texture = scene_color;
        pass.colorAttachments[0].loadAction = MTLLoadActionClear;
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 1, 1);
        pass.colorAttachments[0].storeAction = MTLStoreActionStore;
        pass.depthAttachment.texture = scene_depth;
        pass.depthAttachment.loadAction = MTLLoadActionClear;
        pass.depthAttachment.clearDepth = 0;
        pass.depthAttachment.storeAction = metal_store_depth ? MTLStoreActionStore : MTLStoreActionDontCare;
        pass.stencilAttachment.texture = scene_depth;
        pass.stencilAttachment.loadAction = MTLLoadActionClear;
        pass.stencilAttachment.storeAction = MTLStoreActionDontCare;
        commands = [queue commandBuffer];
        encoder = [commands renderCommandEncoderWithDescriptor:pass];
        bound = IW_PIPELINES;
        bound_texture = IW_RESOURCES;
        bound_sampler = IW_SAMPLERS;
        [encoder setDepthStencilState:depth_ignore];
        [encoder setFrontFacingWinding:MTLWindingClockwise];
        [encoder setFragmentBytes:&gl_texfilter.lodbias length:sizeof(gl_texfilter.lodbias) atIndex:IW_LODBIAS];
    }
}

static void bind_image(iw_pipeline which, unsigned texture, unsigned sampler)
{
    if (which != bound)
        [encoder setRenderPipelineState:pipelines[bound = which]];
    if (texture != bound_texture)
        [encoder setFragmentTexture:metal_textures[bound_texture = texture] atIndex:IW_IMAGE_TEXTURE];
    if (sampler != bound_sampler)
        [encoder setFragmentSamplerState:samplers[bound_sampler = sampler] atIndex:IW_IMAGE_SAMPLER];
}

void GPU_BeginView(const vrect_t *rect, const float viewproj[16])
{
    [encoder setViewport:(MTLViewport){rect->x, rect->y, rect->width, rect->height, 0, 1}];
    [encoder setDepthStencilState:depth_test];
    [encoder setCullMode:MTLCullModeBack];
    [encoder setVertexBytes:viewproj length:16 * sizeof(float) atIndex:IW_WORLD_VIEW];
}

void GPU_BindBrushes(unsigned vertices, unsigned indices, unsigned lightmap, unsigned stream, size_t offset, int count)
{
    brush_indices = buffers[indices];
    [encoder setVertexBuffer:buffers[vertices] offset:0 atIndex:IW_WORLD_VERTICES];
    [encoder setVertexBuffer:buffers[stream] offset:offset atIndex:IW_WORLD_INSTANCES];
    [encoder setFragmentTexture:metal_textures[lightmap] atIndex:IW_WORLD_LIGHTMAP];
}

void GPU_DrawBrush(unsigned texture, unsigned sampler, qboolean cutout, unsigned first, unsigned count, unsigned instance)
{
    bind_image(cutout ? IW_WORLD_CUTOUT : IW_WORLD_SOLID, texture, sampler);
    [encoder drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:count indexType:MTLIndexTypeUInt32
        indexBuffer:brush_indices indexBufferOffset:(NSUInteger)first * sizeof(uint32_t) instanceCount:1 baseVertex:0
        baseInstance:instance];
}

void GPU_EndView(void)
{
    brush_indices = nil;
    [encoder setViewport:(MTLViewport){0, 0, scene_color.width, scene_color.height, 0, 1}];
    [encoder setDepthStencilState:depth_ignore];
    [encoder setCullMode:MTLCullModeNone];
}

void GPU_DrawQuads(unsigned stream, size_t offset, unsigned texture, unsigned sampler, iw_blend blend, int count)
{
    bind_image(blend == IW_MULTIPLY ? IW_GUI_MULTIPLY : IW_GUI_ALPHA, texture, sampler);
    [encoder setVertexBuffer:buffers[stream] offset:offset atIndex:IW_GUI_VERTICES];
    [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:count * 6];
}

qboolean GPU_End(unsigned slot, qboolean present)
{
    @autoreleasepool {
        [encoder endEncoding];
        encoder = nil;
        id<CAMetalDrawable> drawable = present ? [layer nextDrawable] : nil;
        if (drawable) {
            MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
            pass.colorAttachments[0].texture = drawable.texture;
            pass.colorAttachments[0].loadAction = MTLLoadActionDontCare;
            pass.colorAttachments[0].storeAction = MTLStoreActionStore;
            id<MTLRenderCommandEncoder> output = [commands renderCommandEncoderWithDescriptor:pass];
            [output setRenderPipelineState:pipelines[IW_PRESENT]];
            [output setFragmentTexture:scene_color atIndex:IW_PRESENT_COLOR];
            [output drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
            [output endEncoding];
            [commands presentDrawable:drawable];
        }
        [commands commit];
        submitted[slot] = commands;
        commands = nil;
        return drawable != nil;
    }
}

static id<MTLBuffer> read_texture(id<MTLTexture> texture, MTLBlitOption option)
{
    NSUInteger row = texture.width * 4;
    id<MTLBuffer> buffer = [metal_device newBufferWithLength:row * texture.height options:MTLResourceStorageModeShared];
    if (!buffer)
        return nil;
    id<MTLCommandBuffer> copy = [queue commandBuffer];
    id<MTLBlitCommandEncoder> blit = [copy blitCommandEncoder];
    [blit copyFromTexture:texture sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0)
        sourceSize:MTLSizeMake(texture.width, texture.height, 1) toBuffer:buffer destinationOffset:0
        destinationBytesPerRow:row destinationBytesPerImage:row * texture.height options:option];
    [blit endEncoding];
    [copy commit];
    complete(copy);
    return copy.status == MTLCommandBufferStatusCompleted ? buffer : nil;
}

qboolean GPU_ReadRGB(byte *rgb)
{
    @autoreleasepool {
        id<MTLBuffer> buffer = read_texture(scene_color, MTLBlitOptionNone);
        const uint32_t *pixels = buffer.contents;
        if (!pixels)
            return false;
        NSUInteger width = scene_color.width;
        for (NSUInteger y = scene_color.height; y--;)
            for (NSUInteger x = 0; x < width; ++x) {
                uint32_t pixel = pixels[y * width + x];
                for (int channel = 0; channel < 3; ++channel, pixel >>= 10)
                    *rgb++ = ((pixel & 1023) * 255 + 511) / 1023;
            }
        return true;
    }
}

qboolean Metal_ReadDepth(float *values)
{
    @autoreleasepool {
        id<MTLBuffer> buffer = read_texture(scene_depth, MTLBlitOptionDepthFromDepthStencil);
        if (!buffer)
            return false;
        memcpy(values, buffer.contents, buffer.length);
        return true;
    }
}
