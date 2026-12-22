#include "metal.h"
#import <QuartzCore/CAMetalLayer.h>
#import "pipeline.h"

id<MTLDevice> metal_device;
id<MTLTexture> metal_textures[IW_RESOURCES];
static id<MTLCommandQueue> queue;
static id<MTLLibrary> library;
static id<MTLRenderPipelineState> pipelines[IW_LAYOUTS][IW_PIPELINES];
static id<MTLDepthStencilState> depths[IW_DEPTHS];
static iw_depth bound_depth;
static iw_layout current;
static NSUInteger sample_count;
static id<MTLTexture> tiles[IW_TARGETS + 1];
static id<MTLBuffer> buffers[IW_RESOURCES];
static id<MTLIndirectCommandBuffer> batches[IW_RESOURCES];
static id<MTLComputePipelineState> kernels[IW_KERNELS];
static id<MTLFence> culled;
static uint64_t texture_ids[IW_RESOURCES], sampler_ids[IW_SAMPLERS];
static id<MTLSamplerState> samplers[IW_SAMPLERS];
static iw_pipeline bound;
static unsigned bound_texture, bound_glow, bound_sampler, bound_poses, bound_places, bound_verts, bound_offset, bound_shine;
static MTLCullMode bound_cull;
static MTLViewport viewport;
static vrect_t bound_clip;
static qboolean fenced;
static MTLRenderStages culled_stages;
static id<MTLCommandBuffer> submitted[IW_FRAMES];
static id<MTLCommandBuffer> commands;
static id<MTLRenderCommandEncoder> encoder;
static SDL_MetalView view;
static CAMetalLayer *layer;
static id<MTLTexture> drawn;
_Static_assert(sizeof(guivertex_t) == 20 && offsetof(guivertex_t, uv) == 8 && offsetof(guivertex_t, color) == 16,
    "guivertex_t must match MSL");
_Static_assert(sizeof(glvert_t) == 36 && offsetof(glvert_t, st) == 12 && offsetof(glvert_t, lmofs) == 28 &&
    offsetof(glvert_t, styles) == 32, "glvert_t must match MSL");
_Static_assert(sizeof(iw_instance) == 64 && offsetof(iw_instance, bias) == 48, "iw_instance must match MSL");
_Static_assert(sizeof(iw_model) == 96 && offsetof(iw_model, light) == 48 && offsetof(iw_model, shade) == 64 &&
    offsetof(iw_model, poses) == 80 && offsetof(iw_model, bind) == 92, "iw_model must match MSL");
_Static_assert(sizeof(meshxyz_t) == 8 && offsetof(meshxyz_t, normal) == 4 && sizeof(md3pose_t) == 8 &&
    offsetof(md3pose_t, normal) == 6 && sizeof(meshst_t) == 8, "packed poses must match MSL");
_Static_assert(sizeof(iw_bonevert4) == 80 && sizeof(iw_bonevert8) == 148 && sizeof(bonepose_t) == 48, "skeletons must match MSL");
_Static_assert((int)IW_MD3_SOLID == IW_MDL_SOLID + 4 * IW_MD3 && (int)IW_MD5_SOLID == IW_MDL_SOLID + 4 * IW_MD5 &&
    (int)IW_MD5_HEAVY_SOLID == IW_MDL_SOLID + 4 * IW_MD5_HEAVY && (int)IW_MDL_BLEND == IW_MDL_SOLID + 2,
    "model pipelines must follow iw_model_format");
_Static_assert((int)IW_NEARESTMIP == MTLSamplerMipFilterNearest && (int)IW_LINEARMIP == MTLSamplerMipFilterLinear,
    "iw_mip must match MTLSamplerMipFilter");
_Static_assert(sizeof(iw_call) == 20 && sizeof(iw_cull) == 96 && offsetof(iw_cull, origin) == 64 &&
    sizeof(bmodel_gpu_surf_t) == 64 && sizeof(bmodel_gpu_marksurf_t) == 8, "culling layouts must match MSL");
_Static_assert(sizeof(bmodel_draw_indirect_t) == sizeof(MTLDrawIndexedPrimitivesIndirectArguments) &&
    offsetof(bmodel_draw_indirect_t, baseInstance) == offsetof(MTLDrawIndexedPrimitivesIndirectArguments, baseInstance),
    "bmodel_draw_indirect_t must match Metal");
_Static_assert(sizeof(MTLResourceID) == sizeof(uint64_t), "gpu_material must match MSL");
_Static_assert(sizeof(gpulightbuffer_t) == 2412 && offsetof(gpulightbuffer_t, lights) == 364 && sizeof(gpulight_t) == 32,
    "gpulightbuffer_t must match MSL");
_Static_assert(sizeof(iw_lens) == 32 && sizeof(iw_grade) == 32, "postprocessing must match MSL");
_Static_assert(sizeof(iw_corner) == 20 && sizeof(iw_point) == 16, "effects must match MSL");
_Static_assert((int)IW_WORLD_SOLID_BLEND == IW_SOLID_BLEND && (int)IW_WORLD_CUTOUT_BLEND == IW_CUTOUT_BLEND &&
    (int)IW_WORLD_LAYERED_SKY == IW_LAYERED_SKY && (int)IW_WORLD_WATER == IW_WATER &&
    (int)IW_WORLD_WATER_BLEND == IW_WATER_BLEND && (int)IW_WORLD_LIT_WATER == IW_LIT_WATER &&
    (int)IW_WORLD_LIT_WATER_BLEND == IW_LIT_WATER_BLEND && (int)IW_WORLD_CUBE_SKY == IW_CUBE_SKY &&
    (int)IW_WORLD_WINDY_SKY == IW_WINDY_SKY && (int)IW_WORLD_SKY_MASK == IW_SKY_MASK && (int)IW_BATCH_SOLID == IW_PASSES &&
    (int)IW_BATCH_WINDY_SKY == IW_BATCH_SOLID + IW_WINDY_SKY, "iw_pipeline must follow iw_pass");
qboolean metal_store_depth;
double metal_gpu_time;

Uint32 IW_WindowFlags(void)
{
    return strcmp(SDL_GetCurrentVideoDriver(), "dummy") ? SDL_WINDOW_METAL | SDL_WINDOW_ALLOW_HIGHDPI : 0;
}

void IW_SetVSync(qboolean enabled)
{
    layer.displaySyncEnabled = enabled;
}

static id<MTLDepthStencilState> depth_state(const iw_depth_rule *rule)
{
    MTLDepthStencilDescriptor *depth = [MTLDepthStencilDescriptor new];
    MTLStencilDescriptor *stencil = [MTLStencilDescriptor new];
    depth.depthCompareFunction = rule->test ? MTLCompareFunctionGreaterEqual : MTLCompareFunctionAlways;
    depth.depthWriteEnabled = rule->write;
    if (rule->equal) {
        stencil.stencilCompareFunction = MTLCompareFunctionEqual;
        stencil.readMask = rule->equal;
    }
    stencil.writeMask = rule->set | rule->clear;
    stencil.depthStencilPassOperation = rule->set ? MTLStencilOperationReplace : rule->clear ? MTLStencilOperationZero :
        MTLStencilOperationKeep;
    if (rule->equal | rule->set | rule->clear)
        depth.frontFaceStencil = depth.backFaceStencil = stencil;
    return [metal_device newDepthStencilStateWithDescriptor:depth];
}

qboolean GPU_CanSample(unsigned samples)
{
    return [metal_device supportsTextureSampleCount:samples];
}

void GPU_BuildPipelines(unsigned samples, unsigned look)
{
    @autoreleasepool {
        sample_count = samples;
        dispatch_apply(IW_LAYOUTS * IW_PIPELINES, DISPATCH_APPLY_AUTO, ^(size_t i) {
            iw_layout layout = (iw_layout)(i / IW_PIPELINES);
            iw_pipeline which = (iw_pipeline)(i % IW_PIPELINES);
            if (IW_HasLayout(which, layout))
                pipelines[layout][which] = IW_Pipeline(library, which, layout, samples, look, NULL);
        });
        for (iw_layout layout = 0; layout < IW_LAYOUTS; ++layout)
            for (iw_pipeline which = 0; which < IW_PIPELINES; ++which) {
                if (!IW_HasLayout(which, layout))
                    continue;
                if (!pipelines[layout][which])
                    Sys_Error("iwmtl: could not create a render pipeline");
                ++iw.pipelines;
            }
    }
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
        library = [metal_device newLibraryWithURL:[NSURL fileURLWithPath:@(path)] error:&error];
        if (!library)
            Sys_Error("iwmtl: could not load %s: %s", path, error.localizedDescription.UTF8String);
        for (iw_kernel which = 0; which < IW_KERNELS; ++which, ++iw.pipelines)
            if (!(kernels[which] = IW_Kernel(library, which, NULL)))
                Sys_Error("iwmtl: could not create a compute pipeline");
        culled = [metal_device newFence];
        for (iw_depth mode = 0; mode < IW_DEPTHS; ++mode)
            depths[mode] = depth_state(&iw_depth_rules[mode]);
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
        drawn = nil;
        layer = nil;
        SDL_Metal_DestroyView(view);
        view = NULL;
        for (iw_layout layout = 0; layout < IW_LAYOUTS; ++layout)
            for (iw_pipeline which = 0; which < IW_PIPELINES; ++which)
                pipelines[layout][which] = nil;
        for (unsigned i = 0; i < Q_COUNTOF(tiles); ++i)
            tiles[i] = nil;
        for (unsigned key = 0; key < IW_SAMPLERS; ++key)
            samplers[key] = nil;
        for (iw_kernel which = 0; which < IW_KERNELS; ++which)
            kernels[which] = nil;
        culled = nil;
        fenced = false;
        for (iw_depth mode = 0; mode < IW_DEPTHS; ++mode)
            depths[mode] = nil;
        library = nil;
        queue = nil;
        metal_device = nil;
    }
}

qboolean GPU_CreateTarget(unsigned index, int width, int height)
{
    @autoreleasepool {
        MTLTextureDescriptor *descriptor = [MTLTextureDescriptor
            texture2DDescriptorWithPixelFormat:iw_color_format width:width height:height mipmapped:NO];
        descriptor.storageMode = MTLStorageModePrivate;
        descriptor.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
        metal_textures[index] = [metal_device newTextureWithDescriptor:descriptor];
        return metal_textures[index] != nil;
    }
}

qboolean GPU_CreatePalette(unsigned index)
{
    @autoreleasepool {
        MTLTextureDescriptor *descriptor = [MTLTextureDescriptor new];
        descriptor.textureType = MTLTextureType3D;
        descriptor.pixelFormat = MTLPixelFormatR8Uint;
        descriptor.width = descriptor.height = descriptor.depth = IW_TABLE_SIZE;
        descriptor.storageMode = MTLStorageModePrivate;
        descriptor.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
        metal_textures[index] = [metal_device newTextureWithDescriptor:descriptor];
        buffers[index] = [metal_device newBufferWithLength:IW_PALETTE_SIZE * sizeof(unsigned)
            options:MTLResourceStorageModeShared | MTLResourceHazardTrackingModeTracked];
        return metal_textures[index] && buffers[index];
    }
}

void GPU_Destroy(unsigned index)
{
    metal_textures[index] = nil;
    buffers[index] = nil;
    batches[index] = nil;
}

void *GPU_CreateBuffer(unsigned index, iw_resource type, size_t size, const void *data)
{
    @autoreleasepool {
        if (type == IW_STREAM)
            buffers[index] = [metal_device newBufferWithLength:size
                options:MTLResourceStorageModeShared | MTLResourceCPUCacheModeWriteCombined |
                    MTLResourceHazardTrackingModeUntracked];
        else if (data)
            buffers[index] = [metal_device newBufferWithBytes:data length:size
                options:MTLResourceStorageModeShared | MTLResourceHazardTrackingModeUntracked];
        else
            buffers[index] = [metal_device newBufferWithLength:size
                options:MTLResourceStorageModeShared | MTLResourceHazardTrackingModeUntracked];
        return buffers[index].contents;
    }
}

static uint64_t resource_id(MTLResourceID identifier)
{
    uint64_t value;
    memcpy(&value, &identifier, sizeof(value));
    return value;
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
        texture_ids[index] = resource_id(metal_textures[index].gpuResourceID);
        return metal_textures[index] != nil;
    }
}

qboolean GPU_CreateClusters(unsigned index)
{
    @autoreleasepool {
        MTLTextureDescriptor *descriptor = [MTLTextureDescriptor new];
        descriptor.textureType = MTLTextureType3D;
        descriptor.pixelFormat = MTLPixelFormatRG32Uint;
        descriptor.width = IW_CLUSTERS_X;
        descriptor.height = IW_CLUSTERS_Y;
        descriptor.depth = IW_CLUSTERS_Z;
        descriptor.storageMode = MTLStorageModePrivate;
        descriptor.hazardTrackingMode = MTLHazardTrackingModeUntracked;
        descriptor.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
        metal_textures[index] = [metal_device newTextureWithDescriptor:descriptor];
        texture_ids[index] = resource_id(metal_textures[index].gpuResourceID);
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
        descriptor.supportArgumentBuffers = GPU_CanBatch();
        samplers[key] = [metal_device newSamplerStateWithDescriptor:descriptor];
        if (!samplers[key])
            Sys_Error("iwmtl: could not create a sampler");
        sampler_ids[key] = descriptor.supportArgumentBuffers ? resource_id(samplers[key].gpuResourceID) : 0;
    }
}

qboolean GPU_CanBatch(void)
{
    return metal_device.argumentBuffersSupport == MTLArgumentBuffersTier2;
}

qboolean GPU_CreateBatch(unsigned index, unsigned count)
{
    @autoreleasepool {
        MTLIndirectCommandBufferDescriptor *descriptor = [MTLIndirectCommandBufferDescriptor new];
        descriptor.commandTypes = MTLIndirectCommandTypeDrawIndexed;
        descriptor.inheritBuffers = YES;
        descriptor.inheritPipelineState = YES;
        descriptor.maxVertexBufferBindCount = descriptor.maxFragmentBufferBindCount = 0;
        batches[index] = [metal_device newIndirectCommandBufferWithDescriptor:descriptor maxCommandCount:count
            options:MTLResourceStorageModePrivate];
        return batches[index] != nil;
    }
}

uint64_t GPU_TextureID(unsigned index)
{
    return texture_ids[index];
}

uint64_t GPU_SamplerID(unsigned key)
{
    return sampler_ids[key];
}

static void complete(id<MTLCommandBuffer> buffer)
{
    [buffer waitUntilCompleted];
    metal_gpu_time = buffer.GPUEndTime - buffer.GPUStartTime;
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

void GPU_Begin(void)
{
    @autoreleasepool {
        commands = [queue commandBuffer];
        culled_stages = 0;
    }
}

static void dispatch(id<MTLComputeCommandEncoder> compute, iw_kernel which, unsigned count)
{
    [compute setComputePipelineState:kernels[which]];
    [compute dispatchThreads:MTLSizeMake(count, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
}

void GPU_PrepareBrushes(const gpu_brushes *b)
{
    @autoreleasepool {
        id<MTLComputeCommandEncoder> compute =
            [commands computeCommandEncoderWithDispatchType:MTLDispatchTypeConcurrent];
        if (fenced)
            [compute waitForFence:culled];
        const id<MTLResource> counts = buffers[b->commands];
        [compute setBuffer:buffers[b->commands] offset:0 atIndex:IW_CULL_COMMANDS];
        [compute setBuffer:buffers[b->indices] offset:0 atIndex:IW_CULL_INDICES];
        [compute setBuffer:buffers[b->stream] offset:b->calls atIndex:IW_CULL_CALLS];
        if (b->light_count) {
            [compute setComputePipelineState:kernels[IW_CLUSTER_LIGHTS]];
            [compute setTexture:metal_textures[b->clusters] atIndex:IW_CULL_CLUSTERS];
            [compute setBuffer:buffers[b->stream] offset:b->lights atIndex:IW_CULL_LIGHTS];
            [compute setBytes:b->places length:b->light_count * sizeof(*b->places) atIndex:IW_CULL_PLACES];
            [compute dispatchThreads:MTLSizeMake(IW_CLUSTERS_X, IW_CLUSTERS_Y, IW_CLUSTERS_Z)
                threadsPerThreadgroup:MTLSizeMake(8, 8, 1)];
        }
        if (b->cleared) {
            dispatch(compute, IW_CLEAR_INDIRECT, b->cleared);
            [compute memoryBarrierWithResources:&counts count:1];
        }
        if (b->marked) {
            [compute setBuffer:buffers[b->surfaces] offset:0 atIndex:IW_CULL_SURFACES];
            [compute setBuffer:buffers[b->marks] offset:0 atIndex:IW_CULL_MARKS];
            [compute setBuffer:buffers[b->stream] offset:b->vis atIndex:IW_CULL_VIS];
            [compute setBytes:b->cull length:sizeof(*b->cull) atIndex:IW_CULL_FRAME];
            dispatch(compute, IW_CULL_MARK, b->marked);
            [compute memoryBarrierWithResources:&counts count:1];
        }
        if (b->batched) {
            MTLResourceID batch = batches[b->draws].gpuResourceID;
            [compute setBytes:&batch length:sizeof(batch) atIndex:IW_CULL_DRAWS];
            [compute useResource:batches[b->draws] usage:MTLResourceUsageWrite];
        } else {
            [compute setBuffer:buffers[b->draws] offset:0 atIndex:IW_CULL_DRAWS];
        }
        dispatch(compute, b->batched ? IW_GATHER_BATCH : IW_GATHER_INDIRECT, b->call_count);
        [compute updateFence:culled];
        [compute endEncoding];
        culled_stages = MTLRenderStageVertex | (b->light_count ? MTLRenderStageFragment : 0);
        fenced = true;
    }
}

static id<MTLTexture> tile(unsigned slot, MTLPixelFormat format, qboolean stored)
{
    MTLStorageMode storage = stored ? MTLStorageModePrivate : MTLStorageModeMemoryless;
    id<MTLTexture> texture = tiles[slot];
    if (texture && texture.width == drawn.width && texture.height == drawn.height && texture.sampleCount == sample_count &&
        texture.storageMode == storage)
        return texture;
    MTLTextureDescriptor *descriptor = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format width:drawn.width
        height:drawn.height mipmapped:NO];
    descriptor.textureType = sample_count > 1 ? MTLTextureType2DMultisample : MTLTextureType2D;
    descriptor.sampleCount = sample_count;
    descriptor.storageMode = storage;
    descriptor.usage = MTLTextureUsageRenderTarget;
    if (!(tiles[slot] = [metal_device newTextureWithDescriptor:descriptor]))
        Sys_Error("iwmtl: could not create a tile target");
    return tiles[slot];
}

static void attach(MTLRenderPassAttachmentDescriptor *attachment, id<MTLTexture> texture, qboolean store)
{
    attachment.texture = texture;
    attachment.loadAction = MTLLoadActionClear;
    attachment.storeAction = store ? MTLStoreActionStore : MTLStoreActionDontCare;
}

static void begin_encoder(MTLRenderPassDescriptor *pass, iw_layout layout)
{
    encoder = [commands renderCommandEncoderWithDescriptor:pass];
    current = layout;
    bound = IW_PIPELINES;
    bound_texture = bound_glow = IW_RESOURCES;
    bound_sampler = IW_SAMPLERS;
    bound_depth = IW_DEPTHS;
    bound_poses = bound_verts = IW_RESOURCES;
    bound_shine = ~0u;
    bound_cull = MTLCullModeNone;
    bound_clip = (vrect_t){.width = drawn.width, .height = drawn.height};
    [encoder setFragmentBytes:&gl_texfilter.lodbias length:sizeof(gl_texfilter.lodbias) atIndex:IW_LODBIAS];
    [encoder setVertexBytes:(float[]){drawn.width, drawn.height} length:2 * sizeof(float) atIndex:IW_GUI_SIZE];
}

void GPU_BeginPass(unsigned color, qboolean layered)
{
    @autoreleasepool {
        drawn = metal_textures[color];
        MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
        qboolean multisampled = sample_count > 1, stored = metal_store_depth && !multisampled;
        id<MTLTexture> depth = tile(IW_TARGETS, iw_depth_format, stored);
        attach(pass.colorAttachments[IW_COLOR_TARGET], multisampled ? tile(IW_COLOR_TARGET, iw_color_format, false) : drawn, true);
        pass.colorAttachments[IW_COLOR_TARGET].clearColor = MTLClearColorMake(0, 0, 1, 1);
        if (multisampled) {
            pass.colorAttachments[IW_COLOR_TARGET].resolveTexture = drawn;
            pass.colorAttachments[IW_COLOR_TARGET].storeAction = MTLStoreActionMultisampleResolve;
        }
        attach(pass.depthAttachment, depth, stored);
        attach(pass.stencilAttachment, depth, stored);
        pass.depthAttachment.clearDepth = 0;
        if (layered) {
            attach(pass.colorAttachments[IW_ACCUM_TARGET], tile(IW_ACCUM_TARGET, iw_accum_format, false), false);
            attach(pass.colorAttachments[IW_REVEAL_TARGET], tile(IW_REVEAL_TARGET, iw_reveal_format, false), false);
            pass.colorAttachments[IW_ACCUM_TARGET].clearColor = MTLClearColorMake(0, 0, 0, 0);
            pass.colorAttachments[IW_REVEAL_TARGET].clearColor = MTLClearColorMake(1, 1, 1, 1);
        }
        begin_encoder(pass, layered ? IW_DIRECT : IW_PLAIN);
        if (culled_stages)
            [encoder waitForFence:culled beforeStages:culled_stages];
        [encoder setStencilReferenceValue:IW_STENCIL_REFERENCE];
        [encoder setFrontFacingWinding:MTLWindingClockwise];
    }
}

static void bind_layout(iw_layout layout)
{
    current = layout;
    bound = IW_PIPELINES;
}

static void bind_depth(iw_depth mode)
{
    if (mode != bound_depth)
        [encoder setDepthStencilState:depths[bound_depth = mode]];
}

static void bind_cull(MTLCullMode mode)
{
    if (mode != bound_cull)
        [encoder setCullMode:(bound_cull = mode)];
}

static void bind_glow(unsigned texture)
{
    if (texture != bound_glow)
        [encoder setFragmentTexture:metal_textures[bound_glow = texture] atIndex:IW_WORLD_GLOW];
}

static void bind_pipeline(iw_pipeline which, iw_depth depth)
{
    if (which != bound)
        [encoder setRenderPipelineState:pipelines[current][bound = which]];
    bind_depth(depth);
}

static void bind_image(unsigned texture, unsigned sampler)
{
    if (texture != bound_texture)
        [encoder setFragmentTexture:metal_textures[bound_texture = texture] atIndex:IW_IMAGE_TEXTURE];
    if (sampler != bound_sampler)
        [encoder setFragmentSamplerState:samplers[bound_sampler = sampler] atIndex:IW_IMAGE_SAMPLER];
}

static void bind_clip(const vrect_t *clip)
{
    if (!memcmp(clip, &bound_clip, sizeof(bound_clip)))
        return;
    bound_clip = *clip;
    [encoder setScissorRect:(MTLScissorRect){clip->x, clip->y, clip->width, clip->height}];
}

void GPU_BeginView(const vrect_t *rect, const float viewproj[16])
{
    bind_clip(&(vrect_t){.width = drawn.width, .height = drawn.height});
    viewport = (MTLViewport){rect->x, rect->y, rect->width, rect->height, 0, 1};
    [encoder setViewport:viewport];
    [encoder setVertexBytes:viewproj length:16 * sizeof(float) atIndex:IW_WORLD_VIEW];
}

void GPU_BindBrushes(const gpu_brushes *b)
{
    @autoreleasepool {
        [encoder setVertexBuffer:buffers[b->vertices] offset:0 atIndex:IW_WORLD_VERTICES];
        [encoder setVertexBuffer:buffers[b->stream] offset:b->instances atIndex:IW_WORLD_INSTANCES];
        [encoder setVertexBuffer:buffers[b->stream] offset:b->calls atIndex:IW_WORLD_CALLS];
        [encoder setVertexBuffer:buffers[b->stream] offset:b->lights atIndex:IW_WORLD_STYLES];
        [encoder setFragmentBuffer:buffers[b->stream] offset:b->lights atIndex:IW_WORLD_LIGHTS];
        if (!b->batched) {
            [encoder setFragmentTexture:metal_textures[b->lightmap] atIndex:IW_WORLD_LIGHTMAP];
            [encoder setFragmentTexture:metal_textures[b->clusters] atIndex:IW_WORLD_CLUSTERS];
            return;
        }
        [encoder setFragmentBuffer:buffers[b->stream] offset:b->materials atIndex:IW_WORLD_MATERIALS];
        [encoder setFragmentBytes:&texture_ids[b->clusters] length:sizeof(*texture_ids) atIndex:IW_BATCH_CLUSTERS];
        [encoder useResource:buffers[b->indices] usage:MTLResourceUsageRead stages:MTLRenderStageVertex];
        id<MTLResource> __unsafe_unretained resident[64];
        for (unsigned i = 0, count; i < b->texture_count; i += count) {
            count = q_min(b->texture_count - i, (unsigned)Q_COUNTOF(resident));
            for (unsigned j = 0; j < count; ++j)
                resident[j] = metal_textures[b->textures[i + j]];
            [encoder useResources:resident count:count usage:MTLResourceUsageRead stages:MTLRenderStageFragment];
        }
    }
}

void GPU_DrawBrush(const gpu_brushes *b, unsigned call, const gpu_skin *skin, iw_pass pass)
{
    iw_pipeline which = IW_BrushPipeline(pass, false);
    bind_pipeline(which, IW_DepthMode(which, current));
    bind_image(skin->image, skin->sampler);
    bind_glow(skin->glow);
    bind_cull(MTLCullModeBack);
    [encoder drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexType:MTLIndexTypeUInt32
        indexBuffer:buffers[b->indices] indexBufferOffset:0 indirectBuffer:buffers[b->draws]
        indirectBufferOffset:call * sizeof(bmodel_draw_indirect_t)];
}

void GPU_DrawBatch(const gpu_brushes *b, unsigned first, unsigned count, iw_pass pass)
{
    iw_pipeline which = IW_BrushPipeline(pass, true);
    bind_pipeline(which, IW_DepthMode(which, current));
    bind_cull(MTLCullModeBack);
    [encoder executeCommandsInBuffer:batches[b->draws] withRange:NSMakeRange(first, count)];
}

void GPU_DrawSkybox(const gpu_skin faces[6])
{
    bind_pipeline(IW_SKYBOX, IW_DepthMode(IW_SKYBOX, current));
    bind_cull(MTLCullModeNone);
    for (unsigned face = 0; face < 6; ++face) {
        bind_image(faces[face].image, faces[face].sampler);
        [encoder drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:face * 4 vertexCount:4];
    }
}

void GPU_BindLights(unsigned stream, size_t lights)
{
    [encoder setVertexBuffer:buffers[stream] offset:lights atIndex:IW_WORLD_STYLES];
    [encoder setFragmentBuffer:buffers[stream] offset:lights atIndex:IW_WORLD_LIGHTS];
}

void GPU_BindModels(unsigned stream, size_t instances, unsigned count)
{
    [encoder setVertexBuffer:buffers[stream] offset:instances atIndex:IW_MODEL_INSTANCES];
}

void GPU_DrawModel(const gpu_mesh *mesh, iw_model_pass pass)
{
    const iw_model_call *call = mesh->call;
    unsigned shine = call->glow != 0;
    bind_pipeline(IW_ModelPipeline(call, pass), IW_ModelDepth(pass, current));
    bind_image(mesh->image, mesh->sampler);
    bind_cull(pass == IW_MODEL_SOLID ? MTLCullModeBack : MTLCullModeNone);
    bind_glow(mesh->glow);
    if (shine != bound_shine) {
        bound_shine = shine;
        [encoder setFragmentBytes:&shine length:sizeof(shine) atIndex:IW_MODEL_GLOW];
    }
    if (mesh->vertices != bound_poses || call->poses != bound_places) {
        bound_poses = mesh->vertices;
        bound_places = call->poses;
        [encoder setVertexBuffer:buffers[bound_poses] offset:bound_places atIndex:IW_MODEL_POSES];
    }
    if (mesh->vertices != bound_verts) {
        bound_verts = mesh->vertices;
        bound_offset = call->verts;
        [encoder setVertexBuffer:buffers[bound_verts] offset:bound_offset atIndex:IW_MODEL_VERTS];
    } else if (call->verts != bound_offset) {
        [encoder setVertexBufferOffset:(bound_offset = call->verts) atIndex:IW_MODEL_VERTS];
    }
    [encoder drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:call->count indexType:MTLIndexTypeUInt16
        indexBuffer:buffers[mesh->indices] indexBufferOffset:call->first * sizeof(uint16_t) instanceCount:call->instances
        baseVertex:0 baseInstance:call->instance];
}

void GPU_BeginWeapon(void)
{
    viewport.znear = 0.7;
    [encoder setViewport:viewport];
}

void GPU_BeginVeils(void)
{
    bind_layout(IW_VEILED);
}

void GPU_ResolveVeils(void)
{
    bind_layout(IW_DIRECT);
    bind_pipeline(IW_RESOLVE, IW_DepthMode(IW_RESOLVE, current));
    bind_cull(MTLCullModeNone);
    [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
}

void GPU_DrawSprites(unsigned stream, size_t corners, unsigned texture, unsigned sampler, unsigned count, qboolean decal)
{
    bind_pipeline(IW_SPRITE, IW_DepthMode(IW_SPRITE, current));
    bind_image(texture, sampler);
    bind_cull(MTLCullModeBack);
    [encoder setVertexBuffer:buffers[stream] offset:corners atIndex:IW_EFFECT_POINTS];
    if (decal)
        [encoder setDepthBias:1 slopeScale:1 clamp:0];
    [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:count * 6];
    if (decal)
        [encoder setDepthBias:0 slopeScale:0 clamp:0];
}

void GPU_DrawParticles(unsigned stream, size_t points, unsigned count, float size, qboolean round)
{
    iw_pipeline which = round ? IW_PARTICLE_ROUND : IW_PARTICLE_SQUARE;
    bind_pipeline(which, IW_DepthMode(which, current));
    bind_cull(MTLCullModeNone);
    [encoder setVertexBuffer:buffers[stream] offset:points atIndex:IW_EFFECT_POINTS];
    [encoder setVertexBytes:&size length:sizeof(size) atIndex:IW_PARTICLE_SIZE];
    [encoder drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4 instanceCount:count];
}

void GPU_DrawLines(unsigned stream, size_t points, unsigned count, qboolean tested)
{
    if (viewport.znear) {
        viewport.znear = 0;
        [encoder setViewport:viewport];
    }
    bind_pipeline(IW_LINES, tested ? IW_DEPTH_READ : IW_DEPTH_IGNORE);
    [encoder setVertexBuffer:buffers[stream] offset:points atIndex:IW_EFFECT_POINTS];
    [encoder drawPrimitives:MTLPrimitiveTypeLine vertexStart:0 vertexCount:count];
}

static void reset_viewport(void)
{
    [encoder setViewport:(MTLViewport){0, 0, drawn.width, drawn.height, 0, 1}];
}

static void draw_view(iw_pipeline which, const vrect_t *rect, const iw_lens *lens)
{
    bind_pipeline(which, IW_DEPTH_IGNORE);
    bind_clip(rect);
    [encoder setViewport:(MTLViewport){rect->x, rect->y, rect->width, rect->height, 0, 1}];
    [encoder setFragmentBytes:lens length:sizeof(*lens) atIndex:IW_VIEW_LENS];
    [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    reset_viewport();
}

void GPU_EndView(void)
{
    if (culled_stages)
        [encoder updateFence:culled afterStages:MTLRenderStageVertex];
    reset_viewport();
    bind_cull(MTLCullModeNone);
}

void GPU_EndPass(void)
{
    [encoder endEncoding];
    encoder = nil;
}

void GPU_DrawBlend(const vrect_t *rect, const iw_lens *lens)
{
    draw_view(IW_VIEW_BLEND, rect, lens);
}

void GPU_BeginComposite(unsigned color, unsigned scene, const vrect_t *rect, const iw_lens *lens)
{
    @autoreleasepool {
        drawn = metal_textures[color];
        MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
        attach(pass.colorAttachments[IW_COLOR_TARGET], drawn, true);
        pass.colorAttachments[IW_COLOR_TARGET].clearColor = MTLClearColorMake(0, 0, 1, 1);
        begin_encoder(pass, IW_FLAT);
        [encoder setFragmentTexture:metal_textures[bound_texture = scene] atIndex:IW_IMAGE_TEXTURE];
        draw_view(lens->warp ? IW_VIEW_WARP : IW_VIEW_SCALE, rect, lens);
    }
}

void GPU_DrawQuads(unsigned stream, size_t offset, unsigned texture, unsigned sampler, iw_blend blend, int count, const vrect_t *clip)
{
    bind_pipeline(blend == IW_MULTIPLY ? IW_GUI_MULTIPLY : IW_GUI_ALPHA, IW_DEPTH_IGNORE);
    bind_image(texture, sampler);
    bind_clip(clip);
    [encoder setVertexBuffer:buffers[stream] offset:offset atIndex:IW_GUI_VERTICES];
    [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:count * 6];
}

void GPU_InitPalette(unsigned index, const unsigned *colors, unsigned metric)
{
    @autoreleasepool {
        id<MTLComputeCommandEncoder> compute = [commands computeCommandEncoder];
        [compute setComputePipelineState:kernels[IW_PALETTE_INIT]];
        [compute setBytes:colors length:IW_PALETTE_SIZE * sizeof(*colors) atIndex:IW_INIT_COLORS];
        [compute setBytes:&metric length:sizeof(metric) atIndex:IW_INIT_METRIC];
        [compute setTexture:metal_textures[index] atIndex:IW_INIT_TABLE];
        [compute dispatchThreads:MTLSizeMake(IW_TABLE_SIZE, IW_TABLE_SIZE, IW_TABLE_SIZE)
            threadsPerThreadgroup:MTLSizeMake(IW_TABLE_SIZE, 1, 1)];
        [compute endEncoding];
    }
}

void GPU_RemapPalette(unsigned index, const unsigned *colors, const iw_grade *grade)
{
    @autoreleasepool {
        id<MTLComputeCommandEncoder> compute = [commands computeCommandEncoder];
        [compute setComputePipelineState:kernels[IW_PALETTE_POSTPROCESS]];
        [compute setBytes:colors length:IW_PALETTE_SIZE * sizeof(*colors) atIndex:IW_REMAP_COLORS];
        [compute setBytes:grade length:sizeof(*grade) atIndex:IW_REMAP_GRADE];
        [compute setBuffer:buffers[index] offset:0 atIndex:IW_REMAPPED];
        [compute dispatchThreads:MTLSizeMake(IW_PALETTE_SIZE, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
        [compute endEncoding];
    }
}

static void draw_output(id<MTLCommandBuffer> into, unsigned color, id<MTLTexture> texture, const gpu_output *output)
{
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = texture;
    pass.colorAttachments[0].loadAction = MTLLoadActionDontCare;
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLRenderCommandEncoder> final = [into renderCommandEncoderWithDescriptor:pass];
    [final setRenderPipelineState:pipelines[IW_OUTPUT][output->pipeline]];
    [final setFragmentTexture:metal_textures[color] atIndex:IW_PRESENT_COLOR];
    [final setFragmentBytes:&output->grade length:sizeof(output->grade) atIndex:IW_PRESENT_GRADE];
    if (output->palette)
        [final setFragmentTexture:metal_textures[output->palette] atIndex:IW_PRESENT_TABLE];
    if (output->colors)
        [final setFragmentBytes:output->colors length:IW_PALETTE_SIZE * sizeof(*output->colors) atIndex:IW_PRESENT_COLORS];
    else if (output->palette)
        [final setFragmentBuffer:buffers[output->palette] offset:0 atIndex:IW_PRESENT_COLORS];
    [final drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [final endEncoding];
}

qboolean GPU_End(unsigned slot, unsigned color, const gpu_output *output)
{
    @autoreleasepool {
        id<CAMetalDrawable> drawable = output ? [layer nextDrawable] : nil;
        if (drawable) {
            draw_output(commands, color, drawable.texture, output);
            [commands presentDrawable:drawable];
        }
        [commands commit];
        submitted[slot] = commands;
        commands = nil;
        return drawable != nil;
    }
}

static id<MTLBuffer> read_texture(id<MTLCommandBuffer> copy, id<MTLTexture> texture, NSUInteger size, MTLBlitOption option)
{
    NSUInteger row = texture.width * size, slice = row * texture.height;
    id<MTLBuffer> buffer = [metal_device newBufferWithLength:slice * texture.depth options:MTLResourceStorageModeShared];
    if (!buffer)
        return nil;
    id<MTLBlitCommandEncoder> blit = [copy blitCommandEncoder];
    [blit copyFromTexture:texture sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0)
        sourceSize:MTLSizeMake(texture.width, texture.height, texture.depth) toBuffer:buffer destinationOffset:0
        destinationBytesPerRow:row destinationBytesPerImage:slice options:option];
    [blit endEncoding];
    [copy commit];
    complete(copy);
    return copy.status == MTLCommandBufferStatusCompleted ? buffer : nil;
}

qboolean GPU_ReadRGB(unsigned color, const gpu_output *output, byte *rgb)
{
    @autoreleasepool {
        NSUInteger width = metal_textures[color].width, height = metal_textures[color].height;
        MTLTextureDescriptor *descriptor = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:iw_drawable_format width:width
            height:height mipmapped:NO];
        descriptor.storageMode = MTLStorageModePrivate;
        descriptor.usage = MTLTextureUsageRenderTarget;
        id<MTLTexture> texture = [metal_device newTextureWithDescriptor:descriptor];
        if (!texture)
            return false;
        id<MTLCommandBuffer> capture = [queue commandBuffer];
        draw_output(capture, color, texture, output);
        NS_VALID_UNTIL_END_OF_SCOPE id<MTLBuffer> buffer = read_texture(capture, texture, 4, MTLBlitOptionNone);
        const byte *pixels = buffer.contents;
        if (!pixels)
            return false;
        for (NSUInteger y = height; y--;)
            for (const byte *pixel = pixels + y * width * 4, *end = pixel + width * 4; pixel < end; pixel += 4)
                for (int channel = 2; channel >= 0; --channel)
                    *rgb++ = pixel[channel];
        return true;
    }
}

qboolean Metal_ReadDepth(float *values)
{
    @autoreleasepool {
        id<MTLBuffer> buffer = read_texture([queue commandBuffer], tiles[IW_TARGETS], 4, MTLBlitOptionDepthFromDepthStencil);
        if (!buffer)
            return false;
        memcpy(values, buffer.contents, buffer.length);
        return true;
    }
}

qboolean Metal_ReadStencil(byte *values)
{
    @autoreleasepool {
        id<MTLBuffer> buffer = read_texture([queue commandBuffer], tiles[IW_TARGETS], 1, MTLBlitOptionStencilFromDepthStencil);
        if (!buffer)
            return false;
        memcpy(values, buffer.contents, buffer.length);
        return true;
    }
}

qboolean Metal_ReadVolume(uint32_t handle, size_t size, void *cells)
{
    @autoreleasepool {
        for (unsigned slot = 0; slot < IW_FRAMES; ++slot)
            complete(submitted[slot]);
        id<MTLBuffer> buffer = read_texture([queue commandBuffer], metal_textures[handle % IW_RESOURCES], size, MTLBlitOptionNone);
        if (!buffer)
            return false;
        memcpy(cells, buffer.contents, buffer.length);
        return true;
    }
}

const void *Metal_Contents(uint32_t handle, size_t *size)
{
    id<MTLBuffer> buffer = buffers[handle % IW_RESOURCES];
    *size = buffer.length;
    return buffer.contents;
}
