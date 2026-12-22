#include "gpu.h"

extern qboolean null_drawable;
extern unsigned null_sampler;
extern void (*null_draw)(void);
typedef struct {
    unsigned image, glow, command, first, count;
    qboolean cutout;
    const iw_instance *instance;
} null_call;

extern void (*null_brush)(const null_call *call);
const void *Null_Contents(uint32_t handle, size_t *size);
