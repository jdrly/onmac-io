#include "world.h"
#include "../metal.h"

void prepare(void) { metal_store_depth = true; }
const void *contents(uint32_t handle, size_t *size) { return Metal_Contents(handle, size); }
qboolean read_clusters(uint32_t handle, void *cells) { return Metal_ReadVolume(handle, 2 * sizeof(uint32_t), cells); }
qboolean read_palette(uint32_t handle, void *table, void *colors)
{
    size_t size;
    if (!Metal_ReadVolume(handle, 1, table))
        return false;
    const void *data = Metal_Contents(handle, &size);
    memcpy(colors, data, size);
    return true;
}
double gpu_time(void) { return metal_gpu_time; }
void keep_depth(qboolean keep) { metal_store_depth = keep; }

qboolean write_skin(const char *name, const qmodel_t *model, const aliashdr_t *header)
{
    static id<MTLComputePipelineState> pipelines[2];
    @autoreleasepool {
        NSError *error = nil;
        if (!pipelines[0]) {
            char *directory = SDL_GetBasePath();
            NSURL *url = [NSURL fileURLWithPath:@(va("%sprobe.metallib", directory))];
            SDL_free(directory);
            id<MTLLibrary> library = [metal_device newLibraryWithURL:url error:&error];
            for (int heavy = 0; heavy < 2; ++heavy) {
                id<MTLFunction> function = [library newFunctionWithName:heavy ? @"probe_md5_heavy" : @"probe_md5"];
                pipelines[heavy] = function ? [metal_device newComputePipelineStateWithFunction:function error:&error] : nil;
                if (!pipelines[heavy]) {
                    fprintf(stderr, "probe: %s\n", error.localizedDescription.UTF8String);
                    return false;
                }
            }
        }
        size_t length;
        const void *data = Metal_Contents(model->meshvbo, &length);
        id<MTLBuffer> mesh = [metal_device newBufferWithBytes:data length:length options:MTLResourceStorageModeShared];
        id<MTLCommandQueue> queue = [metal_device newCommandQueue];
        int part = 0;
        for (const aliashdr_t *surface = header; surface; surface = Mod_NextSurface((aliashdr_t *)surface), ++part) {
            const unsigned range[] = {surface->numbones, surface->numposes, surface->numverts_vbo};
            NSUInteger size = 16 * sizeof(float) * surface->numverts_vbo * surface->numposes;
            id<MTLBuffer> output = [metal_device newBufferWithLength:size options:MTLResourceStorageModeShared];
            id<MTLCommandBuffer> commands = [queue commandBuffer];
            id<MTLComputeCommandEncoder> encoder = [commands computeCommandEncoder];
            [encoder setComputePipelineState:pipelines[surface->numinfluences == 8]];
            [encoder setBuffer:mesh offset:surface->vboposeofs atIndex:0];
            [encoder setBuffer:mesh offset:surface->vbovertofs atIndex:1];
            [encoder setBytes:range length:sizeof(range) atIndex:2];
            [encoder setBuffer:output offset:0 atIndex:3];
            [encoder dispatchThreads:MTLSizeMake(surface->numverts_vbo, surface->numposes, 1)
                threadsPerThreadgroup:MTLSizeMake(1, 1, 1)];
            [encoder endEncoding];
            [commands commit];
            [commands waitUntilCompleted];
            if (commands.status != MTLCommandBufferStatusCompleted)
                return false;
            COM_WriteFile(va("%s.skin%d", name, part), output.contents, size);
        }
        return true;
    }
}

qboolean capture(FILE *json, const char *name)
{
    size_t pixels = (size_t)vid.width * vid.height;
    byte *rgb = malloc(pixels * 3);
    float *depth = malloc(pixels * sizeof(*depth));
    byte *stencil = malloc(pixels);
    qboolean ok = IW_ReadRGB(rgb, vid.width, vid.height) && (iw.samples > 1 || (Metal_ReadDepth(depth) && Metal_ReadStencil(stencil)));
    COM_WriteFile(va("%s.rgb", name), rgb, pixels * 3);
    if (iw.samples == 1) {
        COM_WriteFile(va("%s.depth", name), depth, pixels * sizeof(*depth));
        COM_WriteFile(va("%s.stencil", name), stencil, pixels);
    }
    free(rgb);
    free(depth);
    free(stencil);
    return ok;
}
