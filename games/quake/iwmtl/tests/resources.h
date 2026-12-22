#include "../gpu.h"

extern const qboolean gpu;
unsigned recorded_sampler(void);
qboolean probe(uint32_t handle, const float (*points)[4], float (*texels)[4], int count);
