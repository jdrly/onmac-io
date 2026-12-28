/*
 * mtl_common.h - Backend-neutral ezQuake helpers shared by the Metal and null q1mtl backends.
 * License: GPL-2.0-or-later
 */

#ifndef Q1MTL_COMMON_H
#define Q1MTL_COMMON_H

#include <stdint.h>
#include "quakedef.h"
#include "gl_model.h"

uint8_t q1m_fog_mode(void);
mspriteframe_t *q1m_sprite_frame(msprite2_t *sprite, int desc, int index);

#endif
