#include "gpu.h"

extern qboolean null_drawable;
extern unsigned null_sampler;
extern void (*null_draw)(void);
extern void (*null_brush)(unsigned texture, unsigned first, unsigned count, qboolean cutout,
    const iw_instance *instance);
const void *Null_Contents(uint32_t handle, size_t *size);
