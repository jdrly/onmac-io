#include "metal.h"
#import <QuartzCore/CAMetalLayer.h>
#import "pipeline.h"

static id<MTLDevice> device;
static id<MTLCommandQueue> queue;
static id<MTLRenderPipelineState> pipelines[IW_PIPELINES];
static id<MTLDepthStencilState> depth_test;
static id<MTLTexture> textures[IW_RESOURCES];
static id<MTLCommandBuffer> submitted[IW_FRAMES];
static id<MTLCommandBuffer> commands;
static id<MTLRenderCommandEncoder> encoder;
static SDL_MetalView view;
static CAMetalLayer *layer;
static id<MTLTexture> scene_color, scene_depth;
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
        device = MTLCreateSystemDefaultDevice();
        queue = [device newCommandQueue];
        if (!queue)
            Sys_Error("iwmtl: no Metal device");
        char *directory = SDL_GetBasePath();
        const char *path = va("%siwmtl.metallib", directory ? directory : "");
        SDL_free(directory);
        NSError *error = nil;
        id<MTLLibrary> library = [device newLibraryWithURL:[NSURL fileURLWithPath:@(path)] error:&error];
        if (!library)
            Sys_Error("iwmtl: could not load %s: %s", path, error.localizedDescription.UTF8String);
        for (iw_pipeline which = 0; which < IW_PIPELINES; ++which)
            if (!(pipelines[which] = IW_Pipeline(library, which, NULL)))
                Sys_Error("iwmtl: could not create a render pipeline");
        MTLDepthStencilDescriptor *depth = [MTLDepthStencilDescriptor new];
        depth.depthCompareFunction = MTLCompareFunctionGreaterEqual;
        depth.depthWriteEnabled = YES;
        depth_test = [device newDepthStencilStateWithDescriptor:depth];
        if (!(SDL_GetWindowFlags(window) & SDL_WINDOW_METAL))
            return;
        view = SDL_Metal_CreateView(window);
        layer = (__bridge CAMetalLayer *)SDL_Metal_GetLayer(view);
        if (!layer)
            Sys_Error("iwmtl: could not create a Metal view: %s", SDL_GetError());
        layer.device = device;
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
        depth_test = nil;
        queue = nil;
        device = nil;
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
        textures[index] = [device newTextureWithDescriptor:descriptor];
        return textures[index] != nil;
    }
}

void GPU_Destroy(unsigned index)
{
    textures[index] = nil;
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
    static const iw_scene_vertex triangle[] = {
        {{0, 0.5, 0.5, 1}, {1, 0, 0, 1}},
        {{0.5, -0.5, 0.5, 1}, {1, 0, 0, 1}},
        {{-0.5, -0.5, 0.5, 1}, {1, 0, 0, 1}},
    };
    @autoreleasepool {
        scene_color = textures[color];
        scene_depth = textures[depth];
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
        [encoder setRenderPipelineState:pipelines[IW_SCENE]];
        [encoder setDepthStencilState:depth_test];
        [encoder setVertexBytes:triangle length:sizeof(triangle) atIndex:IW_SCENE_VERTICES];
        [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    }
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
    id<MTLBuffer> buffer = [device newBufferWithLength:row * texture.height options:MTLResourceStorageModeShared];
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
