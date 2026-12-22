#include "gpu.h"

extern qboolean null_drawable;
extern unsigned null_sampler;
extern void (*null_draw)(void);
typedef struct {
    iw_pipeline pipeline;
    iw_layout layout;
    iw_depth depth;
} null_state;

typedef struct {
    unsigned image, count;
    qboolean decal;
    const iw_corner *corners;
} null_sprite_call;

typedef struct {
    unsigned count;
    float size;
    const iw_point *points;
} null_point_call;

typedef struct {
    unsigned image, sampler, count;
    iw_blend blend;
    vrect_t clip;
    const guivertex_t *vertices;
} null_quad_call;

typedef enum { NULL_WEAPON, NULL_VEILS, NULL_RESOLVE } null_step;

typedef struct {
    unsigned passes, blended, scene;
    iw_pipeline drawn;
    vrect_t view, rect;
    iw_lens lens;
    gpu_output output;
} null_frame;

extern null_state null_bound;
extern null_frame null_last;
extern unsigned null_samples, null_unsupported, null_look;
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
extern void (*null_sprites)(const null_sprite_call *call);
extern void (*null_points)(const null_point_call *call);
extern void (*null_quads)(const null_quad_call *call);
extern void (*null_mark)(null_step step);
extern void (*null_brush)(const null_call *call);
extern void (*null_skybox)(const gpu_skin faces[6]);
const void *Null_Contents(uint32_t handle, size_t *size);
void Null_Size(uint32_t handle, int *width, int *height);
