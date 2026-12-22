#include "world.h"
#include "../metal.h"

void prepare(void) { metal_store_depth = true; }
const void *contents(uint32_t handle, size_t *size) { return Metal_Contents(handle, size); }
qboolean read_clusters(uint32_t handle, void *cells) { return Metal_ReadClusters(handle, cells); }
double gpu_time(void) { return metal_gpu_time; }
void keep_depth(qboolean keep) { metal_store_depth = keep; }

qboolean capture(FILE *json, const char *name)
{
    size_t pixels = (size_t)vid.width * vid.height;
    byte *rgb = malloc(pixels * 3);
    float *depth = malloc(pixels * sizeof(*depth));
    byte *stencil = malloc(pixels);
    qboolean ok = IW_ReadRGB(rgb, vid.width, vid.height) && Metal_ReadDepth(depth) && Metal_ReadStencil(stencil);
    COM_WriteFile(va("%s.rgb", name), rgb, pixels * 3);
    COM_WriteFile(va("%s.depth", name), depth, pixels * sizeof(*depth));
    COM_WriteFile(va("%s.stencil", name), stencil, pixels);
    free(rgb);
    free(depth);
    free(stencil);
    return ok;
}
