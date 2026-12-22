#include "metal.h"
#import <QuartzCore/CAMetalLayer.h>
#import "pipeline.h"

id<MTLDevice> metal_device;
id<MTLTexture> metal_textures[IW_RESOURCES];
static id<MTLCommandQueue> queue;
static id<MTLRenderPipelineState> pipelines[IW_PIPELINES];
typedef enum { DEPTH_TEST, DEPTH_READ, DEPTH_MASK, DEPTH_SKYBOX, DEPTH_IGNORE, DEPTHS } depth_mode;
static id<MTLDepthStencilState> depths[DEPTHS];
static depth_mode bound_depth;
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
static qboolean fenced;
static MTLRenderStages culled_stages;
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
_Static_assert(sizeof(gpulightbuffer_t) == 2404 && offsetof(gpulightbuffer_t, lights) == 356 && sizeof(gpulight_t) == 32,
    "gpulightbuffer_t must match MSL");
_Static_assert((int)IW_WORLD_LAYERED_SKY == IW_LAYERED_SKY && (int)IW_WORLD_WATER == IW_WATER &&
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

static id<MTLDepthStencilState> depth_state(depth_mode mode)
{
    MTLDepthStencilDescriptor *depth = [MTLDepthStencilDescriptor new];
    MTLStencilDescriptor *stencil = [MTLStencilDescriptor new];
    if (mode <= DEPTH_MASK) {
        depth.depthCompareFunction = MTLCompareFunctionGreaterEqual;
        depth.depthWriteEnabled = mode != DEPTH_READ;
    }
    if (mode == DEPTH_MASK)
        stencil.depthStencilPassOperation = MTLStencilOperationReplace;
    if (mode == DEPTH_SKYBOX) {
        stencil.stencilCompareFunction = MTLCompareFunctionEqual;
        stencil.writeMask = 0;
    }
    if (mode == DEPTH_MASK || mode == DEPTH_SKYBOX)
        depth.frontFaceStencil = depth.backFaceStencil = stencil;
    return [metal_device newDepthStencilStateWithDescriptor:depth];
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
        for (iw_kernel which = 0; which < IW_KERNELS; ++which, ++iw.pipelines)
            if (!(kernels[which] = IW_Kernel(library, which, NULL)))
                Sys_Error("iwmtl: could not create a compute pipeline");
        culled = [metal_device newFence];
        for (depth_mode mode = 0; mode < DEPTHS; ++mode)
            depths[mode] = depth_state(mode);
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
        for (iw_kernel which = 0; which < IW_KERNELS; ++which)
            kernels[which] = nil;
        culled = nil;
        fenced = false;
        for (depth_mode mode = 0; mode < DEPTHS; ++mode)
            depths[mode] = nil;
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

void GPU_BeginPass(unsigned color, unsigned depth)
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
        pass.stencilAttachment.storeAction = metal_store_depth ? MTLStoreActionStore : MTLStoreActionDontCare;
        encoder = [commands renderCommandEncoderWithDescriptor:pass];
        if (culled_stages)
            [encoder waitForFence:culled beforeStages:culled_stages];
        bound = IW_PIPELINES;
        bound_texture = bound_glow = IW_RESOURCES;
        bound_sampler = IW_SAMPLERS;
        bound_depth = DEPTHS;
        bound_poses = bound_verts = IW_RESOURCES;
        bound_shine = ~0u;
        bound_cull = MTLCullModeNone;
        [encoder setStencilReferenceValue:1];
        [encoder setFrontFacingWinding:MTLWindingClockwise];
        [encoder setFragmentBytes:&gl_texfilter.lodbias length:sizeof(gl_texfilter.lodbias) atIndex:IW_LODBIAS];
    }
}

static void bind_depth(depth_mode mode)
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

static void bind_pipeline(iw_pipeline which)
{
    static const byte modes[IW_PIPELINES] = {
        [IW_WORLD_WATER_BLEND] = DEPTH_READ, [IW_WORLD_LIT_WATER_BLEND] = DEPTH_READ, [IW_BATCH_WATER_BLEND] = DEPTH_READ,
        [IW_BATCH_LIT_WATER_BLEND] = DEPTH_READ, [IW_WORLD_SKY_MASK] = DEPTH_MASK, [IW_SKYBOX] = DEPTH_SKYBOX,
        [IW_MDL_SOLID ... IW_MD5_HEAVY_CUTOUT_BLEND] = DEPTHS, [IW_SKELETON] = DEPTH_IGNORE, [IW_GUI_ALPHA] = DEPTH_IGNORE,
        [IW_GUI_MULTIPLY] = DEPTH_IGNORE,
    };
    if (which == bound)
        return;
    [encoder setRenderPipelineState:pipelines[bound = which]];
    if (modes[which] != DEPTHS)
        bind_depth(modes[which]);
}

static void bind_image(iw_pipeline which, unsigned texture, unsigned sampler)
{
    bind_pipeline(which);
    if (texture != bound_texture)
        [encoder setFragmentTexture:metal_textures[bound_texture = texture] atIndex:IW_IMAGE_TEXTURE];
    if (sampler != bound_sampler)
        [encoder setFragmentSamplerState:samplers[bound_sampler = sampler] atIndex:IW_IMAGE_SAMPLER];
}

void GPU_BeginView(const vrect_t *rect, const float viewproj[16])
{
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
    bind_image((iw_pipeline)pass, skin->image, skin->sampler);
    bind_glow(skin->glow);
    bind_cull(MTLCullModeBack);
    [encoder drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexType:MTLIndexTypeUInt32
        indexBuffer:buffers[b->indices] indexBufferOffset:0 indirectBuffer:buffers[b->draws]
        indirectBufferOffset:call * sizeof(bmodel_draw_indirect_t)];
}

void GPU_DrawBatch(const gpu_brushes *b, unsigned first, unsigned count, iw_pass pass)
{
    bind_pipeline(pass == IW_SKY_MASK ? IW_WORLD_SKY_MASK : IW_BATCH_SOLID + pass);
    bind_cull(MTLCullModeBack);
    [encoder executeCommandsInBuffer:batches[b->draws] withRange:NSMakeRange(first, count)];
}

void GPU_DrawSkybox(const gpu_skin faces[6])
{
    bind_cull(MTLCullModeNone);
    for (unsigned face = 0; face < 6; ++face) {
        bind_image(IW_SKYBOX, faces[face].image, faces[face].sampler);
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
    bind_image(IW_MDL_SOLID + call->format * 4 + (pass == IW_MODEL_SOLID ? 0 : 2) + (call->cutout ? 1 : 0), mesh->image,
        mesh->sampler);
    bind_depth(pass == IW_MODEL_GHOST ? DEPTH_READ : DEPTH_TEST);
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

void GPU_DrawSkeletons(unsigned stream, size_t points, unsigned count)
{
    bind_pipeline(IW_SKELETON);
    [encoder setVertexBuffer:buffers[stream] offset:points atIndex:IW_SKELETON_POINTS];
    [encoder drawPrimitives:MTLPrimitiveTypeLine vertexStart:0 vertexCount:count];
}

void GPU_EndView(void)
{
    if (culled_stages)
        [encoder updateFence:culled afterStages:MTLRenderStageVertex];
    [encoder setViewport:(MTLViewport){0, 0, scene_color.width, scene_color.height, 0, 1}];
    bind_cull(MTLCullModeNone);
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

static id<MTLBuffer> read_texture(id<MTLTexture> texture, NSUInteger size, MTLBlitOption option)
{
    NSUInteger row = texture.width * size, slice = row * texture.height;
    id<MTLBuffer> buffer = [metal_device newBufferWithLength:slice * texture.depth options:MTLResourceStorageModeShared];
    if (!buffer)
        return nil;
    id<MTLCommandBuffer> copy = [queue commandBuffer];
    id<MTLBlitCommandEncoder> blit = [copy blitCommandEncoder];
    [blit copyFromTexture:texture sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0)
        sourceSize:MTLSizeMake(texture.width, texture.height, texture.depth) toBuffer:buffer destinationOffset:0
        destinationBytesPerRow:row destinationBytesPerImage:slice options:option];
    [blit endEncoding];
    [copy commit];
    complete(copy);
    return copy.status == MTLCommandBufferStatusCompleted ? buffer : nil;
}

qboolean GPU_ReadRGB(byte *rgb)
{
    @autoreleasepool {
        id<MTLBuffer> buffer = read_texture(scene_color, 4, MTLBlitOptionNone);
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
        id<MTLBuffer> buffer = read_texture(scene_depth, 4, MTLBlitOptionDepthFromDepthStencil);
        if (!buffer)
            return false;
        memcpy(values, buffer.contents, buffer.length);
        return true;
    }
}

qboolean Metal_ReadStencil(byte *values)
{
    @autoreleasepool {
        id<MTLBuffer> buffer = read_texture(scene_depth, 1, MTLBlitOptionStencilFromDepthStencil);
        if (!buffer)
            return false;
        memcpy(values, buffer.contents, buffer.length);
        return true;
    }
}

qboolean Metal_ReadClusters(uint32_t handle, void *cells)
{
    @autoreleasepool {
        for (unsigned slot = 0; slot < IW_FRAMES; ++slot)
            complete(submitted[slot]);
        id<MTLBuffer> buffer = read_texture(metal_textures[handle % IW_RESOURCES], 8, MTLBlitOptionNone);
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
