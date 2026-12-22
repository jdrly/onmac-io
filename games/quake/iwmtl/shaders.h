#ifndef IWMTL_SHADERS_H
#define IWMTL_SHADERS_H

#include <simd/simd.h>
#include "layout.h"

#define IW_SHADERS(X) \
    X(scene_vertex, Vertex) \
    X(scene_fragment, Fragment) \
    X(gui_vertex, Vertex) \
    X(gui_fragment, Fragment) \
    X(present_vertex, Vertex) \
    X(present_fragment, Fragment)

enum { IW_SCENE_VERTICES };
enum { IW_GUI_VERTICES };
enum { IW_GUI_TEXTURE };
enum { IW_GUI_SAMPLER };
enum { IW_GUI_LODBIAS };
enum { IW_PRESENT_COLOR };

typedef struct {
    vector_float4 position, color;
} iw_scene_vertex;

#endif
