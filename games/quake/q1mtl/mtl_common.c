/*
 * mtl_common.c - Backend-neutral ezQuake helpers shared by the Metal and null q1mtl backends.
 * License: GPL-2.0-or-later
 */

#include "mtl_common.h"

mspriteframe_t *q1m_sprite_frame(msprite2_t *sprite, int desc, int index)
{
	const mspriteframedesc2_t *frames = &sprite->frames[desc];
	byte *first = (byte *)sprite + frames->offset;

	if (frames->offset < (int)sizeof(msprite2_t) || index < 0 || index >= frames->numframes) {
		return NULL;
	}
	if (frames->type == SPR_SINGLE) {
		return (index == 0) ? (mspriteframe_t *)first : NULL;
	}
	return &((mspriteframe2_t *)first)[index].frame;
}
