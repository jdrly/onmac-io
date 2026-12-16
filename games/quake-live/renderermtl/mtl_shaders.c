#include "mtl_shaders.h"

#include <string.h>

const mtl_shader_variant_t mtl_shader_variants[MTL_SHADER_VARIANT_COUNT] = {
	{ "color_vert_spv",          MTL_SHADER_STAGE_VERTEX,   "util.metal",       "" },
	{ "dot_vert_spv",            MTL_SHADER_STAGE_VERTEX,   "util.metal",       "" },
	{ "fog_vert_spv",            MTL_SHADER_STAGE_VERTEX,   "util.metal",       "" },
	{ "gamma_vert_spv",          MTL_SHADER_STAGE_VERTEX,   "qlpost.metal",     "" },

	{ "blend_frag_spv",          MTL_SHADER_STAGE_FRAGMENT, "qlpost.metal",     "" },
	{ "bloom_frag_spv",          MTL_SHADER_STAGE_FRAGMENT, "qlpost.metal",     "" },
	{ "blur_frag_spv",           MTL_SHADER_STAGE_FRAGMENT, "qlpost.metal",     "" },
	{ "color_frag_spv",          MTL_SHADER_STAGE_FRAGMENT, "util.metal",       "" },
	{ "dot_frag_spv",            MTL_SHADER_STAGE_FRAGMENT, "util.metal",       "" },
	{ "fog_frag_spv",            MTL_SHADER_STAGE_FRAGMENT, "util.metal",       "" },
	{ "gamma_frag_spv",          MTL_SHADER_STAGE_FRAGMENT, "qlpost.metal",     "" },
	{ "gamma_inplace_frag_spv",  MTL_SHADER_STAGE_FRAGMENT, "qlpost.metal",     "" },

	{ "vert_light",              MTL_SHADER_STAGE_VERTEX,   "light_vert.metal", "" },
	{ "vert_light_fog",          MTL_SHADER_STAGE_VERTEX,   "light_vert.metal", "-DUSE_FOG" },
	{ "frag_light",              MTL_SHADER_STAGE_FRAGMENT, "light_frag.metal", "" },
	{ "frag_light_fog",          MTL_SHADER_STAGE_FRAGMENT, "light_frag.metal", "-DUSE_FOG" },
	{ "frag_light_line",         MTL_SHADER_STAGE_FRAGMENT, "light_frag.metal", "-DUSE_LINE" },
	{ "frag_light_line_fog",     MTL_SHADER_STAGE_FRAGMENT, "light_frag.metal", "-DUSE_LINE -DUSE_FOG" },

	{ "vert_tx0",                MTL_SHADER_STAGE_VERTEX,   "gen_vert.metal",   "" },
	{ "vert_tx0_fog",            MTL_SHADER_STAGE_VERTEX,   "gen_vert.metal",   "-DUSE_FOG" },
	{ "vert_tx0_env",            MTL_SHADER_STAGE_VERTEX,   "gen_vert.metal",   "-DUSE_ENV" },
	{ "vert_tx0_env_fog",        MTL_SHADER_STAGE_VERTEX,   "gen_vert.metal",   "-DUSE_FOG -DUSE_ENV" },
	{ "vert_tx0_ident1",         MTL_SHADER_STAGE_VERTEX,   "gen_vert.metal",   "-DUSE_CLX_IDENT" },
	{ "vert_tx0_ident1_fog",     MTL_SHADER_STAGE_VERTEX,   "gen_vert.metal",   "-DUSE_CLX_IDENT -DUSE_FOG" },
	{ "vert_tx0_ident1_env",     MTL_SHADER_STAGE_VERTEX,   "gen_vert.metal",   "-DUSE_CLX_IDENT -DUSE_ENV" },
	{ "vert_tx0_ident1_env_fog", MTL_SHADER_STAGE_VERTEX,   "gen_vert.metal",   "-DUSE_CLX_IDENT -DUSE_FOG -DUSE_ENV" },
	{ "vert_tx0_fixed",          MTL_SHADER_STAGE_VERTEX,   "gen_vert.metal",   "-DUSE_FIXED_COLOR" },
	{ "vert_tx0_fixed_fog",      MTL_SHADER_STAGE_VERTEX,   "gen_vert.metal",   "-DUSE_FIXED_COLOR -DUSE_FOG" },
	{ "vert_tx0_fixed_env",      MTL_SHADER_STAGE_VERTEX,   "gen_vert.metal",   "-DUSE_FIXED_COLOR -DUSE_ENV" },
	{ "vert_tx0_fixed_env_fog",  MTL_SHADER_STAGE_VERTEX,   "gen_vert.metal",   "-DUSE_FIXED_COLOR -DUSE_FOG -DUSE_ENV" },

	{ "vert_tx1",                MTL_SHADER_STAGE_VERTEX,   "gen_vert.metal",   "-DUSE_TX1" },
	{ "vert_tx1_fog",            MTL_SHADER_STAGE_VERTEX,   "gen_vert.metal",   "-DUSE_TX1 -DUSE_FOG" },
	{ "vert_tx1_env",            MTL_SHADER_STAGE_VERTEX,   "gen_vert.metal",   "-DUSE_TX1 -DUSE_ENV" },
	{ "vert_tx1_env_fog",        MTL_SHADER_STAGE_VERTEX,   "gen_vert.metal",   "-DUSE_TX1 -DUSE_FOG -DUSE_ENV" },
	{ "vert_tx1_ident1",         MTL_SHADER_STAGE_VERTEX,   "gen_vert.metal",   "-DUSE_CLX_IDENT -DUSE_TX1" },
	{ "vert_tx1_ident1_fog",     MTL_SHADER_STAGE_VERTEX,   "gen_vert.metal",   "-DUSE_CLX_IDENT -DUSE_TX1 -DUSE_FOG" },
	{ "vert_tx1_ident1_env",     MTL_SHADER_STAGE_VERTEX,   "gen_vert.metal",   "-DUSE_CLX_IDENT -DUSE_TX1 -DUSE_ENV" },
	{ "vert_tx1_ident1_env_fog", MTL_SHADER_STAGE_VERTEX,   "gen_vert.metal",   "-DUSE_CLX_IDENT -DUSE_TX1 -DUSE_FOG -DUSE_ENV" },
	{ "vert_tx1_fixed",          MTL_SHADER_STAGE_VERTEX,   "gen_vert.metal",   "-DUSE_FIXED_COLOR -DUSE_TX1" },
	{ "vert_tx1_fixed_fog",      MTL_SHADER_STAGE_VERTEX,   "gen_vert.metal",   "-DUSE_FIXED_COLOR -DUSE_TX1 -DUSE_FOG" },
	{ "vert_tx1_fixed_env",      MTL_SHADER_STAGE_VERTEX,   "gen_vert.metal",   "-DUSE_FIXED_COLOR -DUSE_TX1 -DUSE_ENV" },
	{ "vert_tx1_fixed_env_fog",  MTL_SHADER_STAGE_VERTEX,   "gen_vert.metal",   "-DUSE_FIXED_COLOR -DUSE_TX1 -DUSE_FOG -DUSE_ENV" },
	{ "vert_tx1_cl",             MTL_SHADER_STAGE_VERTEX,   "gen_vert.metal",   "-DUSE_CL1 -DUSE_TX1" },
	{ "vert_tx1_cl_fog",         MTL_SHADER_STAGE_VERTEX,   "gen_vert.metal",   "-DUSE_CL1 -DUSE_TX1 -DUSE_FOG" },
	{ "vert_tx1_cl_env",         MTL_SHADER_STAGE_VERTEX,   "gen_vert.metal",   "-DUSE_CL1 -DUSE_TX1 -DUSE_ENV" },
	{ "vert_tx1_cl_env_fog",     MTL_SHADER_STAGE_VERTEX,   "gen_vert.metal",   "-DUSE_CL1 -DUSE_TX1 -DUSE_ENV -DUSE_FOG" },

	{ "vert_tx2",                MTL_SHADER_STAGE_VERTEX,   "gen_vert.metal",   "-DUSE_TX2" },
	{ "vert_tx2_fog",            MTL_SHADER_STAGE_VERTEX,   "gen_vert.metal",   "-DUSE_TX2 -DUSE_FOG" },
	{ "vert_tx2_env",            MTL_SHADER_STAGE_VERTEX,   "gen_vert.metal",   "-DUSE_TX2 -DUSE_ENV" },
	{ "vert_tx2_env_fog",        MTL_SHADER_STAGE_VERTEX,   "gen_vert.metal",   "-DUSE_TX2 -DUSE_ENV -DUSE_FOG" },
	{ "vert_tx2_cl",             MTL_SHADER_STAGE_VERTEX,   "gen_vert.metal",   "-DUSE_CL2 -DUSE_TX2" },
	{ "vert_tx2_cl_fog",         MTL_SHADER_STAGE_VERTEX,   "gen_vert.metal",   "-DUSE_CL2 -DUSE_TX2 -DUSE_FOG" },
	{ "vert_tx2_cl_env",         MTL_SHADER_STAGE_VERTEX,   "gen_vert.metal",   "-DUSE_CL2 -DUSE_TX2 -DUSE_ENV" },
	{ "vert_tx2_cl_env_fog",     MTL_SHADER_STAGE_VERTEX,   "gen_vert.metal",   "-DUSE_CL2 -DUSE_TX2 -DUSE_ENV -DUSE_FOG" },

	{ "frag_tx0",                MTL_SHADER_STAGE_FRAGMENT, "gen_frag.metal",   "-DUSE_ATEST" },
	{ "frag_tx0_fog",            MTL_SHADER_STAGE_FRAGMENT, "gen_frag.metal",   "-DUSE_ATEST -DUSE_FOG" },
	{ "frag_tx0_ident1",         MTL_SHADER_STAGE_FRAGMENT, "gen_frag.metal",   "-DUSE_CLX_IDENT -DUSE_ATEST" },
	{ "frag_tx0_ident1_fog",     MTL_SHADER_STAGE_FRAGMENT, "gen_frag.metal",   "-DUSE_CLX_IDENT -DUSE_ATEST -DUSE_FOG" },
	{ "frag_tx0_fixed",          MTL_SHADER_STAGE_FRAGMENT, "gen_frag.metal",   "-DUSE_FIXED_COLOR -DUSE_ATEST" },
	{ "frag_tx0_fixed_fog",      MTL_SHADER_STAGE_FRAGMENT, "gen_frag.metal",   "-DUSE_FIXED_COLOR -DUSE_ATEST -DUSE_FOG" },
	{ "frag_tx0_ent",            MTL_SHADER_STAGE_FRAGMENT, "gen_frag.metal",   "-DUSE_ENT_COLOR -DUSE_ATEST" },
	{ "frag_tx0_ent_fog",        MTL_SHADER_STAGE_FRAGMENT, "gen_frag.metal",   "-DUSE_ENT_COLOR -DUSE_ATEST -DUSE_FOG" },
	{ "frag_tx0_df",             MTL_SHADER_STAGE_FRAGMENT, "gen_frag.metal",   "-DUSE_CLX_IDENT -DUSE_ATEST -DUSE_DF" },

	{ "frag_tx1",                MTL_SHADER_STAGE_FRAGMENT, "gen_frag.metal",   "-DUSE_TX1" },
	{ "frag_tx1_fog",            MTL_SHADER_STAGE_FRAGMENT, "gen_frag.metal",   "-DUSE_TX1 -DUSE_FOG" },
	{ "frag_tx1_ident1",         MTL_SHADER_STAGE_FRAGMENT, "gen_frag.metal",   "-DUSE_CLX_IDENT -DUSE_TX1" },
	{ "frag_tx1_ident1_fog",     MTL_SHADER_STAGE_FRAGMENT, "gen_frag.metal",   "-DUSE_CLX_IDENT -DUSE_TX1 -DUSE_FOG" },
	{ "frag_tx1_fixed",          MTL_SHADER_STAGE_FRAGMENT, "gen_frag.metal",   "-DUSE_FIXED_COLOR -DUSE_TX1" },
	{ "frag_tx1_fixed_fog",      MTL_SHADER_STAGE_FRAGMENT, "gen_frag.metal",   "-DUSE_FIXED_COLOR -DUSE_TX1 -DUSE_FOG" },
	{ "frag_tx1_cl",             MTL_SHADER_STAGE_FRAGMENT, "gen_frag.metal",   "-DUSE_CL1 -DUSE_TX1" },
	{ "frag_tx1_cl_fog",         MTL_SHADER_STAGE_FRAGMENT, "gen_frag.metal",   "-DUSE_CL1 -DUSE_TX1 -DUSE_FOG" },

	{ "frag_tx2",                MTL_SHADER_STAGE_FRAGMENT, "gen_frag.metal",   "-DUSE_TX2" },
	{ "frag_tx2_fog",            MTL_SHADER_STAGE_FRAGMENT, "gen_frag.metal",   "-DUSE_TX2 -DUSE_FOG" },
	{ "frag_tx2_cl",             MTL_SHADER_STAGE_FRAGMENT, "gen_frag.metal",   "-DUSE_CL2 -DUSE_TX2" },
	{ "frag_tx2_cl_fog",         MTL_SHADER_STAGE_FRAGMENT, "gen_frag.metal",   "-DUSE_CL2 -DUSE_TX2 -DUSE_FOG" },

	{ "qlbright_frag_spv",       MTL_SHADER_STAGE_FRAGMENT, "qlpost.metal",     "" },
	{ "qlbloomgamma_frag_spv",   MTL_SHADER_STAGE_FRAGMENT, "qlpost.metal",     "" },
	{ "qlblur_frag_spv",         MTL_SHADER_STAGE_FRAGMENT, "qlpost.metal",     "" },
	{ "qlbloom_frag_spv",        MTL_SHADER_STAGE_FRAGMENT, "qlpost.metal",     "" },
	{ "qlcombine_frag_spv",      MTL_SHADER_STAGE_FRAGMENT, "qlpost.metal",     "" },
	{ "qlcopy_frag_spv",         MTL_SHADER_STAGE_FRAGMENT, "qlpost.metal",     "" }
};

size_t mtl_shader_variant_count( void ) {
	return sizeof( mtl_shader_variants ) / sizeof( mtl_shader_variants[0] );
}

const mtl_shader_variant_t *mtl_shader_find( const char *name ) {
	size_t i;

	if ( !name || !name[0] ) {
		return NULL;
	}
	for ( i = 0; i < MTL_SHADER_VARIANT_COUNT; i++ ) {
		if ( strcmp( mtl_shader_variants[i].name, name ) == 0 ) {
			return &mtl_shader_variants[i];
		}
	}
	return NULL;
}

const mtl_shader_variant_t *mtl_shader_gen_vert( int tx_count, int cl, int env, int fog ) {
	static const char *const names[3][2][2][2] = {
		{
			{ { "vert_tx0", "vert_tx0_fog" }, { "vert_tx0_env", "vert_tx0_env_fog" } },
			{ { NULL, NULL }, { NULL, NULL } }
		},
		{
			{ { "vert_tx1", "vert_tx1_fog" }, { "vert_tx1_env", "vert_tx1_env_fog" } },
			{ { "vert_tx1_cl", "vert_tx1_cl_fog" }, { "vert_tx1_cl_env", "vert_tx1_cl_env_fog" } }
		},
		{
			{ { "vert_tx2", "vert_tx2_fog" }, { "vert_tx2_env", "vert_tx2_env_fog" } },
			{ { "vert_tx2_cl", "vert_tx2_cl_fog" }, { "vert_tx2_cl_env", "vert_tx2_cl_env_fog" } }
		}
	};

	if ( tx_count < 0 || tx_count > 2 || cl < 0 || cl > 1 || env < 0 || env > 1 || fog < 0 || fog > 1 ) {
		return NULL;
	}
	return mtl_shader_find( names[tx_count][cl][env][fog] );
}

const mtl_shader_variant_t *mtl_shader_gen_vert_ident( int tx_count, int env, int fog ) {
	static const char *const names[2][2][2] = {
		{ { "vert_tx0_ident1", "vert_tx0_ident1_fog" }, { "vert_tx0_ident1_env", "vert_tx0_ident1_env_fog" } },
		{ { "vert_tx1_ident1", "vert_tx1_ident1_fog" }, { "vert_tx1_ident1_env", "vert_tx1_ident1_env_fog" } }
	};

	if ( tx_count < 0 || tx_count > 1 || env < 0 || env > 1 || fog < 0 || fog > 1 ) {
		return NULL;
	}
	return mtl_shader_find( names[tx_count][env][fog] );
}

const mtl_shader_variant_t *mtl_shader_gen_vert_fixed( int tx_count, int env, int fog ) {
	static const char *const names[2][2][2] = {
		{ { "vert_tx0_fixed", "vert_tx0_fixed_fog" }, { "vert_tx0_fixed_env", "vert_tx0_fixed_env_fog" } },
		{ { "vert_tx1_fixed", "vert_tx1_fixed_fog" }, { "vert_tx1_fixed_env", "vert_tx1_fixed_env_fog" } }
	};

	if ( tx_count < 0 || tx_count > 1 || env < 0 || env > 1 || fog < 0 || fog > 1 ) {
		return NULL;
	}
	return mtl_shader_find( names[tx_count][env][fog] );
}

const mtl_shader_variant_t *mtl_shader_gen_frag( int tx_count, int cl, int fog ) {
	static const char *const names[3][2][2] = {
		{ { "frag_tx0", "frag_tx0_fog" }, { NULL, NULL } },
		{ { "frag_tx1", "frag_tx1_fog" }, { "frag_tx1_cl", "frag_tx1_cl_fog" } },
		{ { "frag_tx2", "frag_tx2_fog" }, { "frag_tx2_cl", "frag_tx2_cl_fog" } }
	};

	if ( tx_count < 0 || tx_count > 2 || cl < 0 || cl > 1 || fog < 0 || fog > 1 ) {
		return NULL;
	}
	return mtl_shader_find( names[tx_count][cl][fog] );
}

const mtl_shader_variant_t *mtl_shader_gen_frag_ident( int tx_count, int fog ) {
	static const char *const names[2][2] = {
		{ "frag_tx0_ident1", "frag_tx0_ident1_fog" },
		{ "frag_tx1_ident1", "frag_tx1_ident1_fog" }
	};

	if ( tx_count < 0 || tx_count > 1 || fog < 0 || fog > 1 ) {
		return NULL;
	}
	return mtl_shader_find( names[tx_count][fog] );
}

const mtl_shader_variant_t *mtl_shader_gen_frag_fixed( int tx_count, int fog ) {
	static const char *const names[2][2] = {
		{ "frag_tx0_fixed", "frag_tx0_fixed_fog" },
		{ "frag_tx1_fixed", "frag_tx1_fixed_fog" }
	};

	if ( tx_count < 0 || tx_count > 1 || fog < 0 || fog > 1 ) {
		return NULL;
	}
	return mtl_shader_find( names[tx_count][fog] );
}

const mtl_shader_variant_t *mtl_shader_gen_frag_ent( int fog ) {
	static const char *const names[2] = { "frag_tx0_ent", "frag_tx0_ent_fog" };

	if ( fog < 0 || fog > 1 ) {
		return NULL;
	}
	return mtl_shader_find( names[fog] );
}

const mtl_shader_variant_t *mtl_shader_light_vert( int fog ) {
	static const char *const names[2] = { "vert_light", "vert_light_fog" };

	if ( fog < 0 || fog > 1 ) {
		return NULL;
	}
	return mtl_shader_find( names[fog] );
}

const mtl_shader_variant_t *mtl_shader_light_frag( int linear, int fog ) {
	static const char *const names[2][2] = {
		{ "frag_light", "frag_light_fog" },
		{ "frag_light_line", "frag_light_line_fog" }
	};

	if ( linear < 0 || linear > 1 || fog < 0 || fog > 1 ) {
		return NULL;
	}
	return mtl_shader_find( names[linear][fog] );
}
