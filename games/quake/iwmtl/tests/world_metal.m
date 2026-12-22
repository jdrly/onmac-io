#include "world.h"
#include "../metal.h"

void prepare(void) { metal_store_depth = true; }
void dump(FILE *json, const char *name) {}

qboolean capture(FILE *json, const char *name)
{
    size_t pixels = (size_t)vid.width * vid.height;
    byte *rgb = malloc(pixels * 3);
    float *depth = malloc(pixels * sizeof(*depth));
    qboolean ok = IW_ReadRGB(rgb, vid.width, vid.height) && Metal_ReadDepth(depth);
    COM_WriteFile(va("%s.rgb", name), rgb, pixels * 3);
    COM_WriteFile(va("%s.depth", name), depth, pixels * sizeof(*depth));
    free(rgb);
    free(depth);
    return ok;
}
