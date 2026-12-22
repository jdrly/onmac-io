#include "quakedef.h"

void prepare(void);
qboolean capture(FILE *json, const char *name);
void write_resource(const char *name, const char *what, uint32_t handle);
const void *contents(uint32_t handle, size_t *size);
double gpu_time(void);
void keep_depth(qboolean keep);
