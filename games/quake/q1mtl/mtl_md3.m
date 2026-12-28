/*
 * mtl_md3.m - Metal MD3 alias model VBO builder and draw submission.
 * Provenance: ported from ezQuake src/gl_aliasmodel_md3.c and src/glm_md3.c.
 * License: GPL-2.0-or-later
 */

#include "mtl_local.h"
#include "r_aliasmodel_md3.h"
#include "vx_vertexlights.h"
#include "rulesets.h"

extern void GL_AliasModelFixNormals(vbo_model_vert_t *vbo_buffer, int v, int vertsPerPose);

void MTL_MakeAlias3DisplayLists(model_t *model)
{
	@autoreleasepool {
		md3Surface_t *surf;
		md3St_t *texCoords;
		ezMd3XyzNormal_t *vertices;
		int surfnum;
		int framenum;
		md3Triangle_t *triangles;
		int v;
		md3model_t *md3Model;
		md3Header_t *pheader;
		vbo_model_vert_t *vbo;

		if (!model) {
			return;
		}
		md3Model = (md3model_t *)Mod_Extradata(model);
		if (!md3Model) {
			return;
		}
		pheader = MD3_HeaderForModel(md3Model);
		if (!pheader || pheader->numFrames <= 0) {
			return;
		}

		model->vertsInVBO = 0;
		MD3_ForEachSurface(pheader, surf, surfnum) {
			model->vertsInVBO += 3 * surf->numTriangles;
		}
		model->vertsInVBO *= pheader->numFrames;
		if (model->vertsInVBO <= 0) {
			return;
		}
		model->temp_vbo_buffer = vbo = (vbo_model_vert_t *)Q_malloc(sizeof(vbo_model_vert_t) * (size_t)model->vertsInVBO);

		for (framenum = 0, v = 0; framenum < pheader->numFrames; ++framenum) {
			int initial_v = v;

			MD3_ForEachSurface(pheader, surf, surfnum) {
				int i, triangle;

				texCoords = MD3_SurfaceTextureCoords(surf);
				vertices = MD3_SurfaceVertices(surf);
				triangles = MD3_SurfaceTriangles(surf);

				for (triangle = 0; triangle < surf->numTriangles; ++triangle) {
					for (i = 0; i < 3; ++i, ++v) {
						int idx = triangles[triangle].indexes[i];
						int vertexNumber = framenum * surf->numVerts + idx;
						int nextFrame = Mod_ExpectedNextFrame(model, framenum, pheader->numFrames);
						int nextVertexNumber = nextFrame * surf->numVerts + idx;
						ezMd3XyzNormal_t *vert = &vertices[vertexNumber];
						ezMd3XyzNormal_t *nextVert = &vertices[nextVertexNumber];

						memset(&vbo[v], 0, sizeof(vbo[v]));
						VectorCopy(vert->xyz, vbo[v].position);
						VectorCopy(vert->normal, vbo[v].normal);
						vbo[v].texture_coords[0] = texCoords[idx].s;
						vbo[v].texture_coords[1] = texCoords[idx].t;
						vbo[v].flags = 0;

						VectorSubtract(nextVert->xyz, vert->xyz, vbo[v].direction);
						if (model->renderfx & RF_LIMITLERP) {
							if ((vert->xyz[0] > 0) != (nextVert->xyz[0] > 0)) {
								vbo[v].flags |= Q1M_AM_VERTEX_NOLERP;
							}
						}
					}
				}
			}

			GL_AliasModelFixNormals(vbo, initial_v, v - initial_v);
		}
	}
}

void MTL_DrawAlias3Model(entity_t *ent, qbool outline, qbool additive_pass)
{
	@autoreleasepool {
		float lerpfrac = 1.0f;
		float oldMatrix[16];
		int v1, v2;
		model_t *mod;
		md3model_t *md3Model;
		surfinf_t *surfaceInfo;
		md3Header_t *pHeader;
		md3Surface_t *surf;
		int frame1 = 0, frame2 = 0, surfnum, vertsPerFrame = 0;

		if (!ent || !ent->model) {
			return;
		}
		mod = ent->model;
		md3Model = (md3model_t *)Mod_Extradata(mod);
		if (!md3Model) {
			return;
		}
		surfaceInfo = MD3_ExtraSurfaceInfoForModel(md3Model);
		pHeader = MD3_HeaderForModel(md3Model);
		if (!pHeader || pHeader->numFrames <= 0) {
			return;
		}

		MD3_ForEachSurface(pHeader, surf, surfnum) {
			vertsPerFrame += 3 * surf->numTriangles;
		}
		if (vertsPerFrame <= 0) {
			return;
		}

		if (ent->skinnum >= 0 && ent->skinnum < pHeader->numSkins) {
			surfaceInfo += ent->skinnum * pHeader->numSurfaces;
		}

		R_PushModelviewMatrix(oldMatrix);
		R_AliasModelPrepare(ent, pHeader->numFrames, &frame1, &frame2, &lerpfrac, &outline);

		v1 = mod->vbo_start + vertsPerFrame * frame1;
		v2 = mod->vbo_start + vertsPerFrame * frame2;
		MD3_ForEachSurface(pHeader, surf, surfnum) {
			qbool additive = (mod->modhint == MOD_VMODEL && surfnum >= 1) ? true : false;
			int surfVerts = 3 * surf->numTriangles;

			if (additive == additive_pass) {
				q1m_alias_draw_model_frame(
					ent, mod, v1, v2, surfVerts, surfaceInfo[surfnum].texnum, outline,
					ent->effects, ent->renderfx | (additive ? RF_ADDITIVEBLEND : 0), lerpfrac
				);
			}
			v1 += surfVerts;
			v2 += surfVerts;
		}

		R_PopModelviewMatrix(oldMatrix);
	}
}
