#include "gpu.h"

extern qboolean null_drawable;
extern unsigned null_sampler;
extern void (*null_draw)(void);
typedef struct {
    unsigned image, glow, command, first, count;
    iw_pass pass;
    float alpha;
    const iw_instance *instance;
} null_call;

extern void (*null_brush)(const null_call *call);
extern void (*null_skybox)(const gpu_skin faces[6]);
const void *Null_Contents(uint32_t handle, size_t *size);
void Null_Size(uint32_t handle, int *width, int *height);
