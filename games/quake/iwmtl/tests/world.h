#include "quakedef.h"

void prepare(void);
qboolean capture(FILE *json, const char *name);
qboolean read_clusters(uint32_t handle, void *cells);
qboolean read_palette(uint32_t handle, void *table, void *colors);
void write_resource(const char *name, const char *what, uint32_t handle);
const void *contents(uint32_t handle, size_t *size);
qboolean write_skin(const char *name, const qmodel_t *model, const aliashdr_t *header);
double gpu_time(void);
void keep_depth(qboolean keep);
