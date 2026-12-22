#include "resources.h"
#include "../metal.h"

const qboolean gpu = true;
unsigned recorded_sampler(void) { return 0; }

qboolean probe(uint32_t handle, const float (*points)[4], float (*texels)[4], int count)
{
    @autoreleasepool {
        id<MTLTexture> texture = metal_textures[handle % IW_RESOURCES];
        char *directory = SDL_GetBasePath();
        NSURL *url = [NSURL fileURLWithPath:@(va("%sprobe.metallib", directory))];
        SDL_free(directory);
        NSError *error = nil;
        id<MTLLibrary> library = [metal_device newLibraryWithURL:url error:&error];
        id<MTLFunction> function = [library newFunctionWithName:
            texture.textureType == MTLTextureTypeCube ? @"probe_cube" : @"probe_array"];
        id<MTLComputePipelineState> pipeline = function ?
            [metal_device newComputePipelineStateWithFunction:function error:&error] : nil;
        if (!pipeline) {
            fprintf(stderr, "probe: %s\n", error.localizedDescription.UTF8String);
            return false;
        }
        NSUInteger size = count * sizeof(*points);
        id<MTLBuffer> output = [metal_device newBufferWithLength:size options:MTLResourceStorageModeShared];
        id<MTLCommandBuffer> commands = [[metal_device newCommandQueue] commandBuffer];
        id<MTLComputeCommandEncoder> encoder = [commands computeCommandEncoder];
        [encoder setComputePipelineState:pipeline];
        [encoder setTexture:texture atIndex:0];
        [encoder setBytes:points length:size atIndex:0];
        [encoder setBuffer:output offset:0 atIndex:1];
        [encoder dispatchThreads:MTLSizeMake(count, 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)];
        [encoder endEncoding];
        [commands commit];
        [commands waitUntilCompleted];
        memcpy(texels, output.contents, size);
        return commands.status == MTLCommandBufferStatusCompleted;
    }
}
