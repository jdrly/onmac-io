#ifndef IWMTL_SHADERS_H
#define IWMTL_SHADERS_H

#include "layout.h"

#define IW_SHADERS(X) \
    X(world_vertex, Vertex) \
    X(world_solid_fragment, Fragment) \
    X(world_cutout_fragment, Fragment) \
    X(gui_vertex, Vertex) \
    X(gui_fragment, Fragment) \
    X(present_vertex, Vertex) \
    X(present_fragment, Fragment)

enum { IW_WORLD_VERTICES, IW_WORLD_INSTANCES, IW_WORLD_VIEW };
enum { IW_WORLD_TEXTURE, IW_WORLD_LIGHTMAP };
enum { IW_WORLD_SAMPLER };
enum { IW_GUI_VERTICES };
enum { IW_GUI_TEXTURE };
enum { IW_GUI_SAMPLER };
enum { IW_LODBIAS };
enum { IW_PRESENT_COLOR };

#endif
