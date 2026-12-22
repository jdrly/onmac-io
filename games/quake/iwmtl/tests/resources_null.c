#include "resources.h"
#include "../null.h"

const qboolean gpu = false;
unsigned recorded_sampler(void) { return null_sampler; }
qboolean probe(uint32_t handle, const float (*points)[4], float (*texels)[4], int count) { return true; }
