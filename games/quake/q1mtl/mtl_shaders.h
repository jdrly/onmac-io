/*
 * mtl_shaders.h - Prebuilt MSL shader manifest and upstream modern program mapping for q1mtl.
 * License: GPL-2.0-or-later
 */

#ifndef Q1MTL_SHADERS_H
#define Q1MTL_SHADERS_H

#include <stddef.h>
#include <stdint.h>

#include "q1mtl_shared.h"

#define Q1M_SHADER_ENTRY_COUNT   23
#define Q1M_MODERN_PROGRAM_COUNT 11
#define Q1M_METAL_PROGRAM_COUNT  2

typedef enum {
	Q1M_SHADER_STAGE_VERTEX   = 0,
	Q1M_SHADER_STAGE_FRAGMENT = 1,
	Q1M_SHADER_STAGE_KERNEL   = 2
} q1m_shader_stage_t;

typedef enum {
	Q1M_FC_TYPE_BOOL = 0,
	Q1M_FC_TYPE_INT  = 1
} q1m_fc_type_t;

typedef struct {
	const char        *name;
	q1m_shader_stage_t stage;
	const char        *file;
} q1m_shader_entry_t;

typedef struct {
	uint32_t      id;
	const char   *name;
	q1m_fc_type_t type;
} q1m_fc_desc_t;

typedef struct {
	const char *upstream_program;
	const char *vertex_entry;
	const char *fragment_entry;
	const char *compute_entry;
} q1m_program_map_t;

extern const q1m_shader_entry_t q1m_shader_entries[Q1M_SHADER_ENTRY_COUNT];
extern const q1m_fc_desc_t      q1m_function_constants[Q1M_FC_COUNT];
extern const q1m_program_map_t  q1m_modern_programs[Q1M_MODERN_PROGRAM_COUNT];
extern const q1m_program_map_t  q1m_metal_programs[Q1M_METAL_PROGRAM_COUNT];

size_t                    q1m_shader_entry_count(void);
size_t                    q1m_modern_program_count(void);
const q1m_shader_entry_t *q1m_shader_find(const char *name);
const q1m_program_map_t  *q1m_program_find(const char *upstream_program);
const q1m_fc_desc_t      *q1m_fc_find(uint32_t id);

#endif
