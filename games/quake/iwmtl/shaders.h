#ifndef IWMTL_SHADERS_H
#define IWMTL_SHADERS_H

#include <simd/simd.h>

#define IW_SHADERS(X) \
    X(scene_vertex, Vertex) \
    X(scene_fragment, Fragment) \
    X(present_vertex, Vertex) \
    X(present_fragment, Fragment)

enum { IW_SCENE_VERTICES };
enum { IW_PRESENT_COLOR };

typedef struct {
    vector_float4 position, color;
} iw_scene_vertex;

#endif
