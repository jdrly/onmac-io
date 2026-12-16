#pragma once

#include <stddef.h>
#include <stdint.h>

#define MTL_SHADER_VARIANT_COUNT 81

typedef enum {
	MTL_SHADER_STAGE_VERTEX = 0,
	MTL_SHADER_STAGE_FRAGMENT = 1
} mtl_shader_stage_t;

typedef struct {
	const char        *name;
	mtl_shader_stage_t stage;
	const char        *file;
	const char        *macros;
} mtl_shader_variant_t;

extern const mtl_shader_variant_t mtl_shader_variants[MTL_SHADER_VARIANT_COUNT];

size_t                      mtl_shader_variant_count( void );
const mtl_shader_variant_t *mtl_shader_find( const char *name );
const mtl_shader_variant_t *mtl_shader_gen_vert( int tx_count, int cl, int env, int fog );
const mtl_shader_variant_t *mtl_shader_gen_vert_ident( int tx_count, int env, int fog );
const mtl_shader_variant_t *mtl_shader_gen_vert_fixed( int tx_count, int env, int fog );
const mtl_shader_variant_t *mtl_shader_gen_frag( int tx_count, int cl, int fog );
const mtl_shader_variant_t *mtl_shader_gen_frag_ident( int tx_count, int fog );
const mtl_shader_variant_t *mtl_shader_gen_frag_fixed( int tx_count, int fog );
const mtl_shader_variant_t *mtl_shader_gen_frag_ent( int fog );
const mtl_shader_variant_t *mtl_shader_light_vert( int fog );
const mtl_shader_variant_t *mtl_shader_light_frag( int linear, int fog );
