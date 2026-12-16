/*
 * mtl_texture_arrays.m - Metal 2D texture array builder for world/brush/sprite materials.
 * Provenance: ported from ezQuake src/glm_texture_arrays.c.
 * License: GPL-2.0-or-later
 */

#include "mtl_local.h"
#include "vx_stuff.h"
#include "vx_tracker.h"
#include "rulesets.h"
#include "glm_texture_arrays.h"
#include "r_chaticons.h"

static const texture_array_ref_t s_zero_array_ref[TEXTURETYPES_COUNT];
static texture_flag_t            s_texture_flags[MAX_GLTEXTURES];
static int                       s_flagged_type = 0;

static int q1m_sort_flagged_textures(const void *lhs_, const void *rhs_)
{
	const texture_flag_t *tex1 = (const texture_flag_t *)lhs_;
	const texture_flag_t *tex2 = (const texture_flag_t *)rhs_;
	qbool included1 = (tex1->flags & (1 << s_flagged_type)) != 0;
	qbool included2 = (tex2->flags & (1 << s_flagged_type)) != 0;
	int width_diff;
	int height_diff;

	if (included1 && !included2) {
		return -1;
	}
	if (!included1 && included2) {
		return 1;
	}

	if (!R_TextureReferenceIsValid(tex1->ref)) {
		return R_TextureReferenceIsValid(tex2->ref) ? 1 : 0;
	}
	if (!R_TextureReferenceIsValid(tex2->ref)) {
		return -1;
	}

	width_diff = R_TextureWidth(tex1->ref) - R_TextureWidth(tex2->ref);
	if (width_diff) {
		return width_diff;
	}
	height_diff = R_TextureHeight(tex1->ref) - R_TextureHeight(tex2->ref);
	if (height_diff) {
		return height_diff;
	}
	return 0;
}

static int q1m_sort_textures_by_ref(const void *lhs_, const void *rhs_)
{
	const texture_flag_t *tex1 = (const texture_flag_t *)lhs_;
	const texture_flag_t *tex2 = (const texture_flag_t *)rhs_;

	if (tex1->ref.index < tex2->ref.index) {
		return -1;
	}
	if (tex1->ref.index > tex2->ref.index) {
		return 1;
	}
	return 0;
}

static int q1m_sort_textures_by_array_ref(const void *lhs_, const void *rhs_)
{
	const texture_flag_t *tex1 = (const texture_flag_t *)lhs_;
	const texture_flag_t *tex2 = (const texture_flag_t *)rhs_;
	int zero1 = memcmp(tex1->array_ref, s_zero_array_ref, sizeof(s_zero_array_ref)) == 0;
	int zero2 = memcmp(tex2->array_ref, s_zero_array_ref, sizeof(s_zero_array_ref)) == 0;

	if (zero1 && !zero2) {
		return 1;
	}
	if (!zero1 && zero2) {
		return -1;
	}
	return 0;
}

static void q1m_delete_existing_texture_arrays(qbool delete_textures)
{
	int i;

	if (delete_textures) {
		for (i = 0; i < MAX_GLTEXTURES; ++i) {
			int j;
			if (memcmp(s_zero_array_ref, s_texture_flags[i].array_ref, sizeof(s_zero_array_ref)) == 0) {
				break;
			}
			for (j = 0; j < TEXTURETYPES_COUNT; ++j) {
				if (R_TextureReferenceIsValid(s_texture_flags[i].array_ref[j].ref)) {
					R_DeleteTextureArray(&s_texture_flags[i].array_ref[j].ref);
				}
			}
		}
	}

	memset(s_texture_flags, 0, sizeof(s_texture_flags));
	for (i = 0; i < MAX_GLTEXTURES; ++i) {
		s_texture_flags[i].ref.index = (unsigned int)i;
	}
}

static qbool q1m_skip_texture(model_t *mod, texture_t *tx)
{
	int j;

	if (!tx || !tx->loaded) {
		return true;
	}
	if (tx->anim_next) {
		return false;
	}
	for (j = 0; j < mod->numtexinfo; ++j) {
		if (mod->texinfo[j].texture == tx) {
			if (mod->texinfo[j].surfaces && !mod->texinfo[j].skippable) {
				return false;
			}
		}
	}
	return true;
}

static void q1m_flag_textures_for_model(model_t *mod)
{
	int j;

	switch (mod->type) {
		case mod_alias:
		case mod_alias3:
			for (j = 0; j < MAX_SIMPLE_TEXTURES; ++j) {
				if (R_TextureReferenceIsValid(mod->simpletexture[j])) {
					s_texture_flags[mod->simpletexture[j].index].flags |= (1 << TEXTURETYPES_SPRITES);
				}
			}
			break;
		case mod_sprite:
		{
			msprite2_t *psprite = (msprite2_t *)Mod_Extradata(mod);
			if (!psprite) {
				break;
			}
			for (j = 0; j < psprite->numframes; ++j) {
				int offset = psprite->frames[j].offset;
				int numframes = psprite->frames[j].numframes;
				mspriteframe_t *frame;

				if (offset < (int)sizeof(msprite2_t) || numframes < 1) {
					continue;
				}
				frame = (mspriteframe_t *)((byte *)psprite + offset);
				if (R_TextureReferenceIsValid(frame->gl_texturenum)) {
					s_texture_flags[frame->gl_texturenum.index].flags |= (1 << TEXTURETYPES_SPRITES);
				}
			}
			break;
		}
		case mod_brush:
		{
			int i;

			for (j = 0; j < MAX_SIMPLE_TEXTURES; ++j) {
				if (R_TextureReferenceIsValid(mod->simpletexture[j])) {
					s_texture_flags[mod->simpletexture[j].index].flags |= (1 << TEXTURETYPES_SPRITES);
				}
			}

			for (i = 0; i < mod->numtextures; i++) {
				texture_t *tx = mod->textures[i];
				texture_type type = mod->isworldmodel ? TEXTURETYPES_WORLDMODEL : TEXTURETYPES_BRUSHMODEL;

				if (q1m_skip_texture(mod, tx) || !R_TextureReferenceIsValid(tx->gl_texturenum)) {
					continue;
				}
				if (R_TextureReferenceIsValid(tx->fb_texturenum) && !R_TexturesAreSameSize(tx->gl_texturenum, tx->fb_texturenum)) {
					Con_Printf("Warning: luma texture mismatch: %s (%dx%d vs %dx%d)\n",
						tx->name,
						R_TextureWidth(tx->gl_texturenum), R_TextureHeight(tx->gl_texturenum),
						R_TextureWidth(tx->fb_texturenum), R_TextureHeight(tx->fb_texturenum));
					R_TextureReferenceInvalidate(tx->fb_texturenum);
				}
				s_texture_flags[tx->gl_texturenum.index].flags |= (1 << type);
				if (R_TextureReferenceIsValid(tx->fb_texturenum)) {
					s_texture_flags[tx->gl_texturenum.index].subsequent = 1;
				}
			}
			break;
		}
		case mod_unknown:
		default:
			break;
	}
}

static int q1m_count_texture_arrays(model_t *mod)
{
	int i, j;
	int num_arrays = 0;

	for (i = 0; i < mod->numtextures; ++i) {
		texture_t *tex = mod->textures[i];
		qbool seen_prev = false;

		if (!tex || !tex->loaded || !R_TextureReferenceIsValid(tex->gl_texture_array)) {
			continue;
		}
		for (j = 0; j < i; ++j) {
			texture_t *prev_tex = mod->textures[j];
			if (prev_tex && R_TextureReferenceEqual(prev_tex->gl_texture_array, tex->gl_texture_array)) {
				seen_prev = true;
				break;
			}
		}
		if (!seen_prev) {
			++num_arrays;
		}
	}
	return num_arrays;
}

static void q1m_set_texture_arrays(model_t *mod)
{
	int i, j;
	int num_arrays = 0;

	for (i = 0; i < mod->numtextures; ++i) {
		texture_t *tex = mod->textures[i];
		qbool seen_prev = false;

		if (!tex) {
			continue;
		}
		tex->next_same_size = -1;
		if (!tex->loaded || !R_TextureReferenceIsValid(tex->gl_texture_array)) {
			continue;
		}
		for (j = i - 1; j >= 0; --j) {
			texture_t *prev_tex = mod->textures[j];
			if (prev_tex && R_TextureReferenceEqual(prev_tex->gl_texture_array, tex->gl_texture_array)) {
				seen_prev = true;
				prev_tex->next_same_size = i;
				break;
			}
		}
		if (!seen_prev) {
			mod->texture_array_first[num_arrays] = i;
			mod->texture_arrays[num_arrays] = tex->gl_texture_array;
			mod->textures[i]->size_start = true;
			++num_arrays;
		}
	}
}

static void q1m_import_textures_for_model(model_t *mod)
{
	int j;

	for (j = 0; j < MAX_SIMPLE_TEXTURES; ++j) {
		if (R_TextureReferenceIsValid(mod->simpletexture[j])) {
			texture_array_ref_t *array_ref = &s_texture_flags[mod->simpletexture[j].index].array_ref[TEXTURETYPES_SPRITES];
			mod->simpletexture_array[j] = array_ref->ref;
			mod->simpletexture_indexes[j] = array_ref->index;
			mod->simpletexture_scalingS[j] = array_ref->scale_s;
			mod->simpletexture_scalingT[j] = array_ref->scale_t;
		}
	}

	if (mod->type == mod_sprite) {
		msprite2_t *psprite = (msprite2_t *)Mod_Extradata(mod);
		if (!psprite) {
			return;
		}
		for (j = 0; j < psprite->numframes; ++j) {
			int offset = psprite->frames[j].offset;
			int numframes = psprite->frames[j].numframes;
			mspriteframe_t *frame;

			if (offset < (int)sizeof(msprite2_t) || numframes < 1) {
				continue;
			}
			frame = (mspriteframe_t *)((byte *)psprite + offset);
			if (R_TextureReferenceIsValid(frame->gl_texturenum)) {
				texture_array_ref_t *array_ref = &s_texture_flags[frame->gl_texturenum.index].array_ref[TEXTURETYPES_SPRITES];
				frame->gl_arraynum = array_ref->ref;
				frame->gl_arrayindex = array_ref->index;
				frame->gl_scalingS = array_ref->scale_s;
				frame->gl_scalingT = array_ref->scale_t;
			}
		}
	}
	else if (mod->type == mod_brush) {
		texture_type type = mod->isworldmodel ? TEXTURETYPES_WORLDMODEL : TEXTURETYPES_BRUSHMODEL;
		int i;

		for (i = 0; i < mod->numtextures; i++) {
			texture_t *tx = mod->textures[i];
			texture_array_ref_t *array_ref;

			if (q1m_skip_texture(mod, tx) || !R_TextureReferenceIsValid(tx->gl_texturenum)) {
				continue;
			}

			array_ref = &s_texture_flags[tx->gl_texturenum.index].array_ref[type];
			tx->gl_texture_array = array_ref->ref;
			tx->gl_texture_index = array_ref->index;
			tx->gl_texture_scaleS = array_ref->scale_s;
			tx->gl_texture_scaleT = array_ref->scale_t;

			if (R_TextureReferenceIsValid(tx->fb_texturenum)) {
				q1m_texture_copy_2d_to_array_slice(g_q1m, array_ref->ref, array_ref->index + 1, tx->fb_texturenum, false);
				s_texture_flags[tx->fb_texturenum.index].flags |= (1 << type);
			}
		}

		mod->texture_array_count = q1m_count_texture_arrays(mod);
		if (mod->texture_array_count >= MAX_TEXTURE_ARRAYS_PER_MODEL) {
			Sys_Error("Model %s has >= %d texture dimensions", mod->name, MAX_TEXTURE_ARRAYS_PER_MODEL);
			return;
		}
		q1m_set_texture_arrays(mod);
	}
}

static int q1m_find_potential_sizes(int i, int *potential_sizes, int type, qbool maximise, int *req_width, int *req_height)
{
	int size_index = 0;
	int j;
	int width = R_TextureWidth(s_texture_flags[i].ref);
	int height = R_TextureHeight(s_texture_flags[i].ref);

	potential_sizes[size_index++] = 1 + s_texture_flags[i].subsequent;

	for (j = i + 1; j < MAX_GLTEXTURES; ++j) {
		if (!(s_texture_flags[j].flags & (1 << type))) {
			break;
		}
		if (maximise) {
			width = max(width, R_TextureWidth(s_texture_flags[j].ref));
			height = max(height, R_TextureHeight(s_texture_flags[j].ref));
		}
		else if (R_TextureWidth(s_texture_flags[j].ref) != width || R_TextureHeight(s_texture_flags[j].ref) != height) {
			break;
		}
		potential_sizes[size_index] = potential_sizes[size_index - 1] + 1 + s_texture_flags[j].subsequent;
		++size_index;
	}

	*req_width = width;
	*req_height = height;
	return size_index;
}

static void q1m_copy_textures_to_array(texture_ref array_ref, int type, int min_index, int max_index, int width, int height)
{
	int array_index = 0;
	int k;

	if (type == TEXTURETYPES_SPRITES) {
		renderer.TextureWrapModeClamp(array_ref);
	}

	for (k = min_index; k <= max_index; ++k) {
		texture_ref ref_2d = s_texture_flags[k].ref;

		q1m_texture_copy_2d_to_array_slice(g_q1m, array_ref, array_index, ref_2d, false);
		s_texture_flags[k].array_ref[type].ref = array_ref;
		s_texture_flags[k].array_ref[type].index = array_index;
		s_texture_flags[k].array_ref[type].scale_s = (width > 0) ? ((float)R_TextureWidth(ref_2d) / (float)width) : 1.0f;
		s_texture_flags[k].array_ref[type].scale_t = (height > 0) ? ((float)R_TextureHeight(ref_2d) / (float)height) : 1.0f;
		array_index += 1 + s_texture_flags[k].subsequent;
	}
}

static int q1m_create_array_from_potential_sizes(int i, int *potential_sizes, int size_index_max, qbool return_on_failure, int width, int height)
{
	static const char *const kTypeNames[] = {
		"aliasmodel",
		"brushmodel",
		"worldmodel",
		"sprites",
	};
	int size_attempt;

	for (size_attempt = size_index_max - 1; size_attempt >= 0; --size_attempt) {
		char name[64];
		texture_ref array_ref;
		int depth = potential_sizes[size_attempt];

		if (depth <= 0 || depth > (int)glConfig.max_texture_depth) {
			continue;
		}
		R_TextureReferenceInvalidate(array_ref);
		snprintf(name, sizeof(name), "%s_%d[%dx%dx%d]", kTypeNames[s_flagged_type], i, width, height, depth);

		array_ref = R_CreateTextureArray(name, width, height, depth, TEX_MIPMAP | TEX_ALPHA);
		if (R_TextureReferenceIsValid(array_ref)) {
			q1m_copy_textures_to_array(array_ref, s_flagged_type, i, i + size_attempt, width, height);
			return size_attempt;
		}
	}

	if (!return_on_failure) {
		Sys_Error("Failed to create Metal texture array %dx%dx%d", width, height, potential_sizes[size_index_max - 1]);
	}
	return -1;
}

qbool MTL_TextureAllocateArrayStorage(gltexture_t *glt)
{
	@autoreleasepool {
		return q1m_texture_alloc_array_storage(glt);
	}
}

void q1m_texture_arrays_shutdown(void)
{
	@autoreleasepool {
		memset(s_texture_flags, 0, sizeof(s_texture_flags));
		for (int i = 0; i < MAX_GLTEXTURES; ++i) {
			s_texture_flags[i].ref.index = (unsigned int)i;
		}
		s_flagged_type = 0;
	}
}

void MTL_BuildCommonTextureArrays(qbool vid_restart)
{
	@autoreleasepool {
		int i;
		int potential_sizes[MAX_GLTEXTURES];

		q1m_delete_existing_texture_arrays(!vid_restart);
		R_ClearModelTextureData();

		if (cls.state == ca_disconnected) {
			return;
		}

		for (i = 1; i < MAX_MODELS; ++i) {
			model_t *mod = cl.model_precache[i];
			if (mod && (mod == cl.worldmodel || !mod->isworldmodel)) {
				q1m_flag_textures_for_model(mod);
			}
		}

		for (i = 0; i < MAX_VWEP_MODELS; i++) {
			model_t *mod = cl.vw_model_precache[i];
			if (mod) {
				q1m_flag_textures_for_model(mod);
			}
		}

		for (i = 0; i < custom_model_count; ++i) {
			model_t *mod = Mod_CustomModel(i, false);
			if (mod) {
				q1m_flag_textures_for_model(mod);
			}
		}

		QMB_FlagTexturesForArray(s_texture_flags);
		q1m_part_flag_textures_for_array(s_texture_flags);
		R_FlagChatIconTexturesForArray(s_texture_flags);
		VX_FlagTexturesForArray(s_texture_flags);

		for (s_flagged_type = 0; s_flagged_type < TEXTURETYPES_COUNT; ++s_flagged_type) {
			qsort(s_texture_flags, MAX_GLTEXTURES, sizeof(s_texture_flags[0]), q1m_sort_flagged_textures);

			for (i = 0; i < MAX_GLTEXTURES; ++i) {
				int size_index_max = 0;
				int extra_slots_added;
				int req_width, req_height;

				if (!(s_texture_flags[i].flags & (1 << s_flagged_type))) {
					continue;
				}

				size_index_max = q1m_find_potential_sizes(i, potential_sizes, s_flagged_type, s_flagged_type == TEXTURETYPES_SPRITES, &req_width, &req_height);
				extra_slots_added = q1m_create_array_from_potential_sizes(i, potential_sizes, size_index_max, s_flagged_type == TEXTURETYPES_SPRITES, req_width, req_height);
				if (extra_slots_added == -1) {
					size_index_max = q1m_find_potential_sizes(i, potential_sizes, s_flagged_type, false, &req_width, &req_height);
					extra_slots_added = q1m_create_array_from_potential_sizes(i, potential_sizes, size_index_max, false, req_width, req_height);
				}
				if (extra_slots_added > 0) {
					i += extra_slots_added;
				}
			}
		}

		qsort(s_texture_flags, MAX_GLTEXTURES, sizeof(s_texture_flags[0]), q1m_sort_textures_by_ref);

		QMB_ImportTextureArrayReferences(s_texture_flags);
		q1m_part_import_textures_for_array(s_texture_flags);
		R_ImportChatIconTextureArrayReferences(s_texture_flags);
		VX_ImportTextureArrayReferences(s_texture_flags);

		for (i = 1; i < MAX_MODELS; ++i) {
			model_t *mod = cl.model_precache[i];
			if (mod) {
				q1m_import_textures_for_model(mod);
			}
		}

		for (i = 0; i < MAX_VWEP_MODELS; i++) {
			model_t *mod = cl.vw_model_precache[i];
			if (mod) {
				q1m_import_textures_for_model(mod);
			}
		}

		for (i = 0; i < custom_model_count; ++i) {
			model_t *mod = Mod_CustomModel(i, false);
			if (mod) {
				q1m_import_textures_for_model(mod);
			}
		}

		qsort(s_texture_flags, MAX_GLTEXTURES, sizeof(s_texture_flags[0]), q1m_sort_textures_by_array_ref);

		for (i = 0; i < MAX_GLTEXTURES; ++i) {
			int j;
			qbool any = false;

			for (j = 0; j < TEXTURETYPES_COUNT; ++j) {
				if (R_TextureReferenceIsValid(s_texture_flags[i].array_ref[j].ref)) {
					R_GenerateMipmapsIfNeeded(s_texture_flags[i].array_ref[j].ref);
					if (j == TEXTURETYPES_BRUSHMODEL) {
						R_DeleteTexture(&s_texture_flags[i].ref);
					}
					any = true;
				}
			}
			if (!any) {
				break;
			}
		}
	}
}
