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

typedef struct {
    const gpu_mesh *mesh;
    const iw_model *instance;
    iw_model_pass pass;
    qboolean weapon;
} null_model_call;

extern void (*null_model)(const null_model_call *call);
extern void (*null_skeletons)(const vec3_t *points, unsigned count);
extern void (*null_brush)(const null_call *call);
extern void (*null_skybox)(const gpu_skin faces[6]);
const void *Null_Contents(uint32_t handle, size_t *size);
void Null_Size(uint32_t handle, int *width, int *height);
