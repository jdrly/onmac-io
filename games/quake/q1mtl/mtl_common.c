/*
 * mtl_common.c - Backend-neutral ezQuake helpers shared by the Metal and null q1mtl backends.
 * License: GPL-2.0-or-later
 */

#include "mtl_common.h"
#include "q1mtl_shared.h"
#ifdef WITH_RENDERING_TRACE
#include "r_trace.h"
#endif

uint8_t q1m_fog_mode(void)
{
	if (!r_refdef2.fog_render) {
		return (uint8_t)Q1M_FOG_NONE;
	}
	switch (r_refdef2.fog_calculation) {
		case fogcalc_exp:
			return (uint8_t)Q1M_FOG_EXP;
		case fogcalc_exp2:
			return (uint8_t)Q1M_FOG_EXP2;
		case fogcalc_linear:
			return (uint8_t)Q1M_FOG_LINEAR;
		default:
			return (uint8_t)Q1M_FOG_NONE;
	}
}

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

#ifdef WITH_RENDERING_TRACE
void R_TraceEnterRegion(const char *regionName, qbool trace_only)
{
	(void)regionName;
	(void)trace_only;
}

void R_TraceLeaveRegion(qbool trace_only)
{
	(void)trace_only;
}

void R_TracePrintState(FILE *output, int indent)
{
	(void)output;
	(void)indent;
}

void R_TraceDebugState(void)
{
}

void R_TraceResetRegion(qbool start)
{
	(void)start;
}

void R_TraceLogAPICallDirect(const char *message, ...)
{
	(void)message;
}

void R_TraceAPI(const char *formatString, ...)
{
	(void)formatString;
}

qbool R_TraceLoggingEnabled(void)
{
	return false;
}

void R_TraceTextureLabelGet(unsigned int name, int bufSize, int *length, char *label)
{
	(void)name;
	if (length) {
		*length = 0;
	}
	if (label && bufSize > 0) {
		label[0] = '\0';
	}
}

void Dev_VidFrameStart(void)
{
}

void Dev_VidFrameTrace(void)
{
}

void Dev_VidTextureDump(void)
{
}
#endif
