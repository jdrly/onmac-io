/*
 * mtl_shaders.h - Prebuilt MSL shader manifest for q1mtl.
 * License: GPL-2.0-or-later
 */

#ifndef Q1MTL_SHADERS_H
#define Q1MTL_SHADERS_H

#define Q1M_SHADER_ENTRY_COUNT 18

typedef enum {
	Q1M_SHADER_STAGE_VERTEX   = 0,
	Q1M_SHADER_STAGE_FRAGMENT = 1,
	Q1M_SHADER_STAGE_KERNEL   = 2
} q1m_shader_stage_t;

typedef struct {
	const char        *name;
	q1m_shader_stage_t stage;
	const char        *file;
} q1m_shader_entry_t;

extern const q1m_shader_entry_t q1m_shader_entries[Q1M_SHADER_ENTRY_COUNT];

#endif
