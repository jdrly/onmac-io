// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#ifdef OPENQ4_RENDERER_MTL_MODULE

#include "../../idlib/precompiled.h"

#include "../tr_local.h"
#include "../CelShading.h"
#include "../RendererContracts.h"
#include "q4m_backend.h"
#include "q4m_cmd.h"
#include "q4m_state.h"
#include "q4m_variants.h"

#include <cstring>
#include <vector>

extern idCVar r_useScissor;
extern idCVar r_shadows;
extern idCVar r_showShadows;
extern idCVar r_useExternalShadows;
extern idCVar r_useShadowVertexProgram;
extern idCVar r_shadowPolygonFactor;
extern idCVar r_shadowPolygonOffset;
extern idCVar r_offsetFactor;
extern idCVar r_offsetUnits;
extern idCVar r_lightScale;
extern idCVar r_skipInteractions;
extern idCVar r_skipBump;
extern idCVar r_skipDiffuse;
extern idCVar r_skipSpecular;
extern idCVar r_skipTranslucent;
extern idCVar r_skipFogLights;
extern idCVar r_skipBlendLights;
extern idCVar r_showOverDraw;
extern idCVar r_stencilTranslucentShadows;
extern idCVar r_enhancedMaterials;
extern idCVar r_enhancedMaterialSpecularBoost;
extern idCVar r_enhancedMaterialFresnel;
extern idCVar r_enhancedMaterialNormalScale;
extern idCVar r_celShadingSpecular;

idPlane fogTexGenPlanes[4];

struct q4mInterPass_t {
	const viewDef_t      *viewDef;
	const viewEntity_t   *currentSpace;
	bool                  weaponDepthRange;
	float                 mvp[16];
	int                   fbW;
	int                   fbH;
	uint8_t               colorFmt;
	uint8_t               hasDepth;
	uint8_t               samples;
	unsigned int          specTableHandle;
	float                 ambientDir[3];
	uint16_t              lightId;
	idScreenRect          lightClip;
	bool                  useScissor;
	bool                  enhancedChain;
	float                 fogColor[4];
	float                 blendColor[4];
	const float          *blendTextureMatrix;
	unsigned int          fogMapHandle;
	unsigned int          fogEnterHandle;
	unsigned int          blendProjHandle;
	unsigned int          blendFalloffHandle;
	q4m_blend_t           blendMode;
};

static q4mInterPass_t s_inter;

static unsigned int Q4M_Resolve2DImageHandle( idImage *img, idImage *fallback ) {
	idImage *use = img != NULL ? img : fallback;
	if ( use == NULL ) {
		return 0u;
	}
	if ( !use->IsLoaded() ) {
		use->ActuallyLoadImage( true );
	}
	if ( !use->IsLoaded() && fallback != NULL && fallback != use ) {
		use = fallback;
		if ( !use->IsLoaded() ) {
			use->ActuallyLoadImage( true );
		}
	}
	if ( !use->IsLoaded() ) {
		return 0u;
	}
	const unsigned int h = use->GetDeviceHandle();
	return Q4M_Image_IsAllocated( h ) ? h : 0u;
}

static uint32_t Q4M_InterVertexColorMode( stageVertexColor_t vc ) {
	if ( vc == SVC_MODULATE ) {
		return Q4M_VC_MODULATE;
	}
	if ( vc == SVC_INVERSE_MODULATE ) {
		return Q4M_VC_INVERSE;
	}
	return Q4M_VC_NONE;
}

static void Q4M_DetermineLightScale( const viewDef_t *viewDef ) {
	float maxVal = 1.0f;
	for ( viewLight_t *vLight = viewDef->viewLights; vLight != NULL; vLight = vLight->next ) {
		if ( !vLight->localInteractions && !vLight->globalInteractions && !vLight->translucentInteractions ) {
			continue;
		}
		const idMaterial *shader = vLight->lightShader;
		if ( shader == NULL || vLight->shaderRegisters == NULL ) {
			continue;
		}
		const int numStages = shader->GetNumStages();
		for ( int i = 0; i < numStages; ++i ) {
			const shaderStage_t *stage = shader->GetStage( i );
			if ( stage == NULL ) {
				continue;
			}
			for ( int j = 0; j < 3; ++j ) {
				const float v = r_lightScale.GetFloat() * vLight->shaderRegisters[ stage->color.registers[ j ] ];
				if ( v > maxVal ) {
					maxVal = v;
				}
			}
		}
	}

	backEnd.pc.maxLightValue = maxVal;
	const float maxLight = tr.backEndRendererMaxLight > 0.0f ? tr.backEndRendererMaxLight : 1.0f;
	if ( maxVal <= maxLight ) {
		backEnd.lightScale = r_lightScale.GetFloat();
		backEnd.overBright = 1.0f;
	} else {
		backEnd.lightScale = r_lightScale.GetFloat() * maxLight / maxVal;
		backEnd.overBright = maxVal / maxLight;
	}
}

static void Q4M_SetDrawInteraction( const shaderStage_t *surfaceStage, const float *surfaceRegs,
                                    idImage **image, idVec4 matrix[2], float color[4] ) {
	*image = surfaceStage->texture.image;
	if ( surfaceStage->texture.hasMatrix && surfaceRegs != NULL ) {
		matrix[0][0] = surfaceRegs[ surfaceStage->texture.matrix[0][0] ];
		matrix[0][1] = surfaceRegs[ surfaceStage->texture.matrix[0][1] ];
		matrix[0][2] = 0.0f;
		matrix[0][3] = surfaceRegs[ surfaceStage->texture.matrix[0][2] ];

		matrix[1][0] = surfaceRegs[ surfaceStage->texture.matrix[1][0] ];
		matrix[1][1] = surfaceRegs[ surfaceStage->texture.matrix[1][1] ];
		matrix[1][2] = 0.0f;
		matrix[1][3] = surfaceRegs[ surfaceStage->texture.matrix[1][2] ];

		if ( matrix[0][3] < -40.0f || matrix[0][3] > 40.0f ) {
			matrix[0][3] -= static_cast<int>( matrix[0][3] );
		}
		if ( matrix[1][3] < -40.0f || matrix[1][3] > 40.0f ) {
			matrix[1][3] -= static_cast<int>( matrix[1][3] );
		}
	} else {
		matrix[0].Set( 1.0f, 0.0f, 0.0f, 0.0f );
		matrix[1].Set( 0.0f, 1.0f, 0.0f, 0.0f );
	}

	if ( color != NULL ) {
		for ( int i = 0; i < 4; ++i ) {
			float c = surfaceRegs != NULL ? surfaceRegs[ surfaceStage->color.registers[ i ] ] : 1.0f;
			if ( c < 0.0f ) c = 0.0f;
			else if ( c > 1.0f ) c = 1.0f;
			color[ i ] = c;
		}
	}
}

static void Q4M_UpdateSpace( const drawSurf_t *surf ) {
	if ( surf->space == s_inter.currentSpace ) {
		return;
	}
	s_inter.currentSpace = surf->space;
	Q4M_BuildSurfMVP( s_inter.viewDef, surf, s_inter.mvp );
	const bool wantWeaponRange = surf->space->weaponDepthHack;
	if ( wantWeaponRange != s_inter.weaponDepthRange ) {
		s_inter.weaponDepthRange = wantWeaponRange;
		const int vpX = s_inter.viewDef->viewport.x1;
		const int vpYGL = s_inter.viewDef->viewport.y1;
		const int vpW = s_inter.viewDef->viewport.x2 - s_inter.viewDef->viewport.x1 + 1;
		const int vpH = s_inter.viewDef->viewport.y2 - s_inter.viewDef->viewport.y1 + 1;
		Q4M_EmitViewport( vpX, vpYGL, vpW, vpH, s_inter.fbH, 0.0f, wantWeaponRange ? 0.5f : 1.0f );
	}
}

static void Q4M_DrawShadowDebugVolume( const drawSurf_t *surf, const srfTriangles_t *tri,
                                       int numIndexes, bool external, int showShadows,
                                       const idVec4 &localLight, bool useLightExtrude ) {
	const shadowCache_t *sc = static_cast<const shadowCache_t *>( vertexCache.Position( tri->shadowCache ) );
	const glIndex_t *idx = tri->indexes;
	if ( sc == NULL || idx == NULL || numIndexes < 3 ) {
		return;
	}

	float col[4] = { 0.1f, 1.0f, 0.1f, 1.0f };
	if ( showShadows == 3 ) {
		col[0] = external ? 0.1f : 1.0f;
		col[1] = external ? 1.0f : 0.1f;
		col[2] = 0.1f;
	} else if ( ( tri->shadowCapPlaneBits & SHADOW_CAP_INFINITE ) != 0 ) {
		col[0] = 1.0f;
		col[1] = ( numIndexes == tri->numIndexes ) ? 0.1f : 0.4f;
		col[2] = 0.1f;
	} else if ( numIndexes == tri->numIndexes ) {
		col[0] = 0.1f; col[1] = 1.0f; col[2] = 0.1f;
	} else if ( numIndexes == tri->numShadowIndexesNoFrontCaps ) {
		col[0] = 0.1f; col[1] = 1.0f; col[2] = 0.6f;
	} else {
		col[0] = 0.6f; col[1] = 1.0f; col[2] = 0.1f;
	}
	const float overBright = backEnd.overBright > 0.0f ? backEnd.overBright : 1.0f;
	for ( int c = 0; c < 3; ++c ) {
		col[ c ] /= overBright;
	}
	col[ 3 ] = ( showShadows == 2 ) ? 0.25f : 1.0f;

	std::vector<Q4MDebugVert> verts;
	verts.reserve( static_cast<size_t>( numIndexes ) );
	for ( int i = 0; i < numIndexes; ++i ) {
		const idVec4 &p = sc[ idx[ i ] ].xyz;
		Q4MDebugVert dv;
		const float extrude = useLightExtrude ? ( 1.0f - p.w ) : 0.0f;
		dv.position.x = p.x - localLight.x * extrude;
		dv.position.y = p.y - localLight.y * extrude;
		dv.position.z = p.z - localLight.z * extrude;
		dv.position.w = p.w;
		dv.color.x = col[0];
		dv.color.y = col[1];
		dv.color.z = col[2];
		dv.color.w = col[3];
		dv.st.x = 0.0f;
		dv.st.y = 0.0f;
		dv.pad.x = 0.0f;
		dv.pad.y = 0.0f;
		verts.push_back( dv );
	}

	float mvpGL[16];
	float proj[16];
	R_GetDepthHackProjectionMatrix( s_inter.viewDef, surf->space->weaponDepthHack, surf->space->modelDepthHack, proj );
	myGlMultMatrix( surf->space->modelViewMatrix, proj, mvpGL );

	const int vp[4] = {
		s_inter.viewDef->viewport.x1,
		s_inter.viewDef->viewport.y1,
		s_inter.viewDef->viewport.x2 - s_inter.viewDef->viewport.x1 + 1,
		s_inter.viewDef->viewport.y2 - s_inter.viewDef->viewport.y1 + 1
	};
	const int stateBits = ( showShadows == 2 )
		? ( GLS_SRCBLEND_SRC_ALPHA | GLS_DSTBLEND_ONE_MINUS_SRC_ALPHA | GLS_DEPTHMASK )
		: ( GLS_SRCBLEND_ONE | GLS_DSTBLEND_ZERO | GLS_POLYMODE_LINE | GLS_DEPTHFUNC_ALWAYS );
	Q4M_CmdList_EmitDebugDraw( Q4M_PRIM_TRIANGLES, verts.data(), static_cast<uint32_t>( verts.size() ),
		mvpGL, 1.0f, 0u, stateBits, CT_TWO_SIDED, showShadows == 2, false, NULL, vp,
		0.0f, surf->space->weaponDepthHack ? 0.5f : 1.0f, false, 0.0f, 0.0f, NULL );
}

static bool Q4M_EmitLightScissor( const drawSurf_t *surf, bool shadow ) {
	idScreenRect clip = s_inter.lightClip;
	if ( s_inter.useScissor && ( !shadow || !surf->scissorRect.IsEmpty() ) ) {
		clip.Intersect( surf->scissorRect );
		if ( clip.IsEmpty() ) {
			return false;
		}
	}
	Q4M_EmitRectScissor( s_inter.viewDef, clip, s_inter.fbW, s_inter.fbH );
	return true;
}

static bool Q4M_StencilShadowPass( const drawSurf_t *drawSurfs, bool *outEmitted ) {
	if ( outEmitted != NULL ) {
		*outEmitted = false;
	}
	if ( drawSurfs == NULL ) {
		return true;
	}
	if ( !r_shadows.GetBool() || s_inter.hasDepth == 0u ) {
		return false;
	}

	const int showShadows = r_showShadows.GetInteger();
	const bool shadowBias = ( r_shadowPolygonFactor.GetFloat() != 0.0f || r_shadowPolygonOffset.GetFloat() != 0.0f );
	if ( shadowBias && showShadows == 0 ) {
		Q4M_EmitDepthBias( -r_shadowPolygonOffset.GetFloat(), r_shadowPolygonFactor.GetFloat() );
	}

	const uint8_t indexFlags = sizeof( glIndex_t ) == 4u ? static_cast<uint8_t>( Q4M_DRAW_FLAG_INDEX_U32 ) : 0u;
	bool complete = true;

	for ( const drawSurf_t *surf = drawSurfs; surf != NULL; surf = surf->nextOnLight ) {
		const srfTriangles_t *tri = surf->geo;
		if ( tri == NULL || tri->numIndexes <= 0 ) {
			continue;
		}
		if ( tri->shadowCache == NULL || tri->indexes == NULL ) {
			complete = false;
			continue;
		}

		int numIndexes = tri->numIndexes;
		bool external = false;
		if ( !r_useExternalShadows.GetInteger() ) {
			numIndexes = tri->numIndexes;
		} else if ( r_useExternalShadows.GetInteger() == 2 ) {
			numIndexes = tri->numShadowIndexesNoCaps;
		} else if ( !( surf->dsFlags & DSF_VIEW_INSIDE_SHADOW ) ) {
			numIndexes = tri->numShadowIndexesNoCaps;
			external = true;
		} else if ( !backEnd.vLight->viewInsideLight && !( tri->shadowCapPlaneBits & SHADOW_CAP_INFINITE ) ) {
			if ( ( backEnd.vLight->viewSeesShadowPlaneBits & tri->shadowCapPlaneBits ) != 0 ) {
				numIndexes = tri->numShadowIndexesNoFrontCaps;
			} else {
				numIndexes = tri->numShadowIndexesNoCaps;
			}
			external = true;
		} else {
			numIndexes = tri->numIndexes;
		}
		if ( numIndexes == tri->numIndexes ) {
			external = false;
		}
		if ( numIndexes < 3 ) {
			continue;
		}

		if ( !Q4M_EmitLightScissor( surf, true ) ) {
			continue;
		}
		Q4M_UpdateSpace( surf );

		idVec4 localLight( 0.0f, 0.0f, 0.0f, 0.0f );
		const bool useShadowVP = r_useShadowVertexProgram.GetBool();
		if ( useShadowVP ) {
			R_GlobalPointToLocal( surf->space->modelMatrix, backEnd.vLight->globalLightOrigin, localLight.ToVec3() );
			localLight.w = 0.0f;
		}

		if ( showShadows != 0 ) {
			Q4M_DrawShadowDebugVolume( surf, tri, numIndexes, external, showShadows, localLight, useShadowVP );
			backEnd.pc.c_shadowElements++;
			backEnd.pc.c_shadowIndexes += numIndexes;
			backEnd.pc.c_shadowVertexes += tri->numVerts;
			continue;
		}

		uint32_t vbOff = 0u;
		uint32_t ibOff = 0u;
		uint8_t geoFlags = 0u;
		if ( !Q4M_BindShadowGeometry( tri, vbOff, ibOff, geoFlags ) ) {
			complete = false;
			continue;
		}

		Q4MDraw drawData;
		std::memset( &drawData, 0, sizeof( drawData ) );
		std::memcpy( &drawData.mvp, s_inter.mvp, sizeof( s_inter.mvp ) );
		drawData.a.x = localLight.x;
		drawData.a.y = localLight.y;
		drawData.a.z = localLight.z;
		drawData.a.w = 0.0f;

		uint32_t uboOff = 0u;
		void *uboDst = Q4M_Backend_AllocDynamic( sizeof( Q4MDraw ), 16u, &uboOff );
		if ( uboDst == NULL ) {
			complete = false;
			continue;
		}
		std::memcpy( uboDst, &drawData, sizeof( Q4MDraw ) );

		q4m_pso_key_t key;
		std::memset( &key, 0, sizeof( key ) );
		key.vs          = Q4M_VS_SHADOW;
		key.fs          = Q4M_FS_NONE;
		key.layout      = Q4M_LAYOUT_SHADOW;
		key.blend       = Q4M_BLEND_OPAQUE;
		key.colorMask   = 0x0u;
		key.colorFormat = s_inter.colorFmt;
		key.depthFormat = Q4M_DEPTH_FMT_D32S8;
		key.samples     = s_inter.samples;

		const bool flipFaces = ( s_inter.viewDef->isMirror != Q4M_SurfaceMirrored( surf ) );
		const uint32_t frontSideDepthFail = external ? Q4M_STENCIL_KEEP : Q4M_STENCIL_DECREMENT_WRAP;
		const uint32_t frontSidePass      = external ? Q4M_STENCIL_INCREMENT_WRAP : Q4M_STENCIL_KEEP;
		const uint32_t backSideDepthFail  = external ? Q4M_STENCIL_KEEP : Q4M_STENCIL_INCREMENT_WRAP;
		const uint32_t backSidePass       = external ? Q4M_STENCIL_DECREMENT_WRAP : Q4M_STENCIL_KEEP;

		q4m_dss_key_t dss;
		std::memset( &dss, 0, sizeof( dss ) );
		dss.depthTest       = 1u;
		dss.depthWrite      = 0u;
		dss.depthFunc       = Q4M_CMP_LESS_EQUAL;
		dss.stencilTest     = 1u;
		dss.stencilFunc     = Q4M_CMP_ALWAYS;
		dss.twoSidedStencil = 1u;
		dss.stencilFail     = Q4M_STENCIL_KEEP;
		dss.backStencilFail = Q4M_STENCIL_KEEP;
		if ( flipFaces ) {
			dss.stencilDepthFail     = frontSideDepthFail;
			dss.stencilPass          = frontSidePass;
			dss.backStencilDepthFail = backSideDepthFail;
			dss.backStencilPass      = backSidePass;
		} else {
			dss.stencilDepthFail     = backSideDepthFail;
			dss.stencilPass          = backSidePass;
			dss.backStencilDepthFail = frontSideDepthFail;
			dss.backStencilPass      = frontSidePass;
		}

		q4m_cmd_t cmd;
		std::memset( &cmd, 0, sizeof( cmd ) );
		cmd.op                      = static_cast<uint8_t>( Q4M_CMD_DRAW_INDEXED );
		cmd.prim                    = static_cast<uint8_t>( Q4M_PRIM_TRIANGLES );
		cmd.raster                  = Q4M_RASTER_PACK_EX( Q4M_CULL_NONE, true, false, shadowBias, true );
		cmd.flags                   = indexFlags | geoFlags;
		cmd.dss_key                 = q4m_dss_key_pack( dss );
		cmd.pso_key                 = q4m_pso_key_pack( key );
		cmd.u.draw.vb_offset        = vbOff;
		cmd.u.draw.aux_offset       = Q4M_OFFSET_NONE;
		cmd.u.draw.ib_offset        = ibOff;
		cmd.u.draw.count            = static_cast<uint32_t>( numIndexes );
		cmd.u.draw.ubo_draw_offset  = uboOff;
		cmd.u.draw.ubo_stage_offset = Q4M_OFFSET_NONE;
		cmd.u.draw.stencil_ref      = 128u;
		cmd.u.draw.light_id         = s_inter.lightId;
		cmd.u.draw.pass_tag         = static_cast<uint32_t>( Q4M_PASS_SHADOW_VOL );

		if ( !Q4M_EmitDrawCmd( cmd, key ) ) {
			complete = false;
			continue;
		}
		if ( outEmitted != NULL ) {
			*outEmitted = true;
		}
		backEnd.pc.c_shadowElements++;
		backEnd.pc.c_shadowIndexes += numIndexes;
		backEnd.pc.c_shadowVertexes += tri->numVerts;
	}

	if ( shadowBias && showShadows == 0 ) {
		Q4M_EmitDepthBias( 0.0f, 0.0f );
	}
	return complete;
}

static void Q4M_DrawSingleInteraction( const drawInteraction_t *din, uint32_t vbOff, uint32_t ibOff,
                                       uint8_t geoFlags, q4m_cull_t cull, bool ccw,
                                       bool polygonOffset, bool isTranslucent, bool useStencil ) {
	const srfTriangles_t *tri = din->surf->geo;
	if ( tri == NULL || tri->numIndexes < 3 ) {
		return;
	}

	const unsigned int h0 = s_inter.specTableHandle;
	const unsigned int h1 = Q4M_Resolve2DImageHandle( din->bumpImage, globalImages->flatNormalMap );
	const unsigned int h2 = Q4M_Resolve2DImageHandle( din->lightFalloffImage, globalImages->whiteImage );
	const unsigned int h3 = Q4M_Resolve2DImageHandle( din->lightImage, globalImages->whiteImage );
	const unsigned int h4 = Q4M_Resolve2DImageHandle( din->diffuseImage, globalImages->blackImage );
	const unsigned int h5 = Q4M_Resolve2DImageHandle( din->specularImage, globalImages->blackImage );
	if ( h0 == 0u || h1 == 0u || h2 == 0u || h3 == 0u || h4 == 0u || h5 == 0u ) {
		return;
	}

	Q4MInteraction block;
	std::memset( &block, 0, sizeof( block ) );
	std::memcpy( &block.localLightOrigin, din->localLightOrigin.ToFloatPtr(), sizeof( block.localLightOrigin ) );
	std::memcpy( &block.localViewOrigin, din->localViewOrigin.ToFloatPtr(), sizeof( block.localViewOrigin ) );
	std::memcpy( &block.lightProjectionS, din->lightProjection[0].ToFloatPtr(), sizeof( block.lightProjectionS ) );
	std::memcpy( &block.lightProjectionT, din->lightProjection[1].ToFloatPtr(), sizeof( block.lightProjectionT ) );
	std::memcpy( &block.lightProjectionQ, din->lightProjection[2].ToFloatPtr(), sizeof( block.lightProjectionQ ) );
	std::memcpy( &block.lightFalloffS, din->lightProjection[3].ToFloatPtr(), sizeof( block.lightFalloffS ) );
	std::memcpy( &block.bumpMatrixS, din->bumpMatrix[0].ToFloatPtr(), sizeof( block.bumpMatrixS ) );
	std::memcpy( &block.bumpMatrixT, din->bumpMatrix[1].ToFloatPtr(), sizeof( block.bumpMatrixT ) );
	std::memcpy( &block.diffuseMatrixS, din->diffuseMatrix[0].ToFloatPtr(), sizeof( block.diffuseMatrixS ) );
	std::memcpy( &block.diffuseMatrixT, din->diffuseMatrix[1].ToFloatPtr(), sizeof( block.diffuseMatrixT ) );
	std::memcpy( &block.specularMatrixS, din->specularMatrix[0].ToFloatPtr(), sizeof( block.specularMatrixS ) );
	std::memcpy( &block.specularMatrixT, din->specularMatrix[1].ToFloatPtr(), sizeof( block.specularMatrixT ) );
	std::memcpy( &block.diffuseColor, din->diffuseColor.ToFloatPtr(), sizeof( block.diffuseColor ) );
	std::memcpy( &block.specularColor, din->specularColor.ToFloatPtr(), sizeof( block.specularColor ) );
	std::memcpy( &block.flatDiffuseParams, din->flatDiffuseParams.ToFloatPtr(), sizeof( block.flatDiffuseParams ) );
	const bool celBanded = din->surf != NULL && R_CelShadingSurfaceActive( din->surf );
	block.celParams.x = celBanded ? 1.0f : 0.0f;
	block.celParams.y = static_cast<float>( R_CelBandCount() );
	block.celParams.z = ( celBanded && r_celShadingSpecular.GetBool() ) ? 1.0f : 0.0f;
	block.celParams.w = celBanded ? R_CelBandSoftness() : 0.0f;

	uint32_t interUboOff = 0u;
	void *interDst = Q4M_Backend_AllocDynamic( sizeof( Q4MInteraction ), 16u, &interUboOff );
	if ( interDst == NULL ) {
		return;
	}
	std::memcpy( interDst, &block, sizeof( Q4MInteraction ) );

	Q4MDraw drawData;
	std::memset( &drawData, 0, sizeof( drawData ) );
	std::memcpy( &drawData.mvp, s_inter.mvp, sizeof( s_inter.mvp ) );
	drawData.b.x = s_inter.ambientDir[0];
	drawData.b.y = s_inter.ambientDir[1];
	drawData.b.z = s_inter.ambientDir[2];
	const bool enhanced = s_inter.enhancedChain;
	if ( enhanced ) {
		drawData.c.w = 1.0f;
		drawData.d.y = Max( 0.0f, r_enhancedMaterialSpecularBoost.GetFloat() );
		drawData.d.z = idMath::ClampFloat( 0.0f, 1.0f, r_enhancedMaterialFresnel.GetFloat() );
		drawData.d.w = idMath::ClampFloat( 0.5f, 2.0f, r_enhancedMaterialNormalScale.GetFloat() );
	}

	uint32_t drawUboOff = 0u;
	void *drawDst = Q4M_Backend_AllocDynamic( sizeof( Q4MDraw ), 16u, &drawUboOff );
	if ( drawDst == NULL ) {
		return;
	}
	std::memcpy( drawDst, &drawData, sizeof( Q4MDraw ) );

	q4m_pso_key_t key;
	std::memset( &key, 0, sizeof( key ) );
	key.vs           = Q4M_VS_INTERACTION;
	key.fs           = Q4M_FS_INTERACTION;
	key.layout       = Q4M_LAYOUT_DRAWVERT;
	key.alphaTest    = Q4M_AT_OFF;
	key.vertexColor  = Q4M_InterVertexColorMode( din->vertexColor );
	key.ambientLight = din->ambientLight ? 1u : 0u;
	key.parallax     = 0u;
	key.blend        = Q4M_BLEND_ADD;
	key.colorMask    = 0xFu;
	key.colorFormat  = s_inter.colorFmt;
	key.depthFormat  = Q4M_DEPTH_FMT_D32S8;
	key.samples      = s_inter.samples;

	q4m_dss_key_t dss;
	std::memset( &dss, 0, sizeof( dss ) );
	dss.depthTest        = 1u;
	dss.depthWrite       = 0u;
	dss.depthFunc        = isTranslucent ? Q4M_CMP_LESS_EQUAL : Q4M_CMP_EQUAL;
	dss.stencilTest      = useStencil ? 1u : 0u;
	dss.stencilFunc      = useStencil ? Q4M_CMP_GREATER_EQUAL : Q4M_CMP_ALWAYS;
	dss.stencilFail      = Q4M_STENCIL_KEEP;
	dss.stencilDepthFail = Q4M_STENCIL_KEEP;
	dss.stencilPass      = Q4M_STENCIL_KEEP;

	const uint8_t indexFlags = sizeof( glIndex_t ) == 4u ? static_cast<uint8_t>( Q4M_DRAW_FLAG_INDEX_U32 ) : 0u;

	q4m_cmd_t cmd;
	std::memset( &cmd, 0, sizeof( cmd ) );
	cmd.op                      = static_cast<uint8_t>( Q4M_CMD_DRAW_INDEXED );
	cmd.prim                    = static_cast<uint8_t>( Q4M_PRIM_TRIANGLES );
	cmd.raster                  = Q4M_RASTER_PACK( cull, ccw, false, polygonOffset );
	cmd.flags                   = indexFlags | geoFlags | static_cast<uint8_t>( Q4M_DRAW_FLAG_UBO_INTERACTION );
	cmd.dss_key                 = q4m_dss_key_pack( dss );
	cmd.pso_key                 = q4m_pso_key_pack( key );
	cmd.u.draw.vb_offset        = vbOff;
	cmd.u.draw.aux_offset       = Q4M_OFFSET_NONE;
	cmd.u.draw.ib_offset        = ibOff;
	cmd.u.draw.count            = static_cast<uint32_t>( tri->numIndexes );
	cmd.u.draw.ubo_draw_offset  = drawUboOff;
	cmd.u.draw.ubo_stage_offset = interUboOff;
	cmd.u.draw.tex[0]           = static_cast<uint16_t>( h0 );
	cmd.u.draw.tex[1]           = static_cast<uint16_t>( h1 );
	cmd.u.draw.tex[2]           = static_cast<uint16_t>( h2 );
	cmd.u.draw.tex[3]           = static_cast<uint16_t>( h3 );
	cmd.u.draw.tex[4]           = static_cast<uint16_t>( h4 );
	cmd.u.draw.tex[5]           = static_cast<uint16_t>( h5 );
	cmd.u.draw.stencil_ref      = 128u;
	cmd.u.draw.light_id         = s_inter.lightId;
	cmd.u.draw.pass_tag         = static_cast<uint32_t>( Q4M_PASS_INTERACTION );

	Q4M_EmitDrawCmd( cmd, key );
}

static void Q4M_SubmitInteraction( drawInteraction_t *din, uint32_t vbOff, uint32_t ibOff,
                                   uint8_t geoFlags, q4m_cull_t cull, bool ccw,
                                   bool polygonOffset, bool isTranslucent, bool useStencil ) {
	if ( din->bumpImage == NULL ) {
		return;
	}
	if ( din->diffuseImage == NULL || r_skipDiffuse.GetBool() ) {
		din->diffuseImage = globalImages->blackImage;
	}
	if ( din->specularImage == NULL || r_skipSpecular.GetBool() || din->ambientLight
			|| ( backEnd.vLight != NULL && backEnd.vLight->noSpecular ) ) {
		din->specularImage = globalImages->blackImage;
	}
	if ( r_skipBump.GetBool() ) {
		din->bumpImage = globalImages->flatNormalMap;
	}

	const bool hasDiffuse = ( din->diffuseColor[0] > 0.0f || din->diffuseColor[1] > 0.0f || din->diffuseColor[2] > 0.0f )
		&& din->diffuseImage != globalImages->blackImage;
	const bool hasSpecular = ( din->specularColor[0] > 0.0f || din->specularColor[1] > 0.0f || din->specularColor[2] > 0.0f )
		&& din->specularImage != globalImages->blackImage;
	if ( hasDiffuse || hasSpecular ) {
		Q4M_DrawSingleInteraction( din, vbOff, ibOff, geoFlags, cull, ccw, polygonOffset, isTranslucent, useStencil );
	}
}

static void Q4M_CreateSingleDrawInteractions( const drawSurf_t *surf, bool isTranslucent, bool useStencil ) {
	if ( surf == NULL || surf->geo == NULL || surf->material == NULL || surf->space == NULL ) {
		return;
	}
	const srfTriangles_t *tri = surf->geo;
	if ( tri->numIndexes < 3 || ( tri->ambientCache == NULL && tri->verts == NULL ) ) {
		return;
	}

	uint32_t vbOff = 0u;
	uint32_t ibOff = 0u;
	uint8_t geoFlags = 0u;
	if ( !Q4M_EmitLightScissor( surf, false ) || !Q4M_BindTriGeometry( tri, vbOff, ibOff, geoFlags ) ) {
		return;
	}

	Q4M_UpdateSpace( surf );

	const idMaterial *surfaceShader = surf->material;
	const float *surfaceRegs = surf->shaderRegisters;
	const viewLight_t *vLight = backEnd.vLight;
	const idMaterial *lightShader = vLight->lightShader;
	const float *lightRegs = vLight->shaderRegisters;

	const q4m_cull_t cull = Q4M_ResolveCull( surfaceShader->GetCullType(), s_inter.viewDef->isMirror );
	const bool ccw = !Q4M_SurfaceMirrored( surf );
	const bool polygonOffset = surfaceShader->TestMaterialFlag( MF_POLYGONOFFSET );
	if ( polygonOffset ) {
		Q4M_EmitDepthBias( r_offsetUnits.GetFloat() * surfaceShader->GetPolygonOffset(), r_offsetFactor.GetFloat() );
	}

	drawInteraction_t inter;
	std::memset( static_cast<void *>( &inter ), 0, sizeof( inter ) );
	inter.surf = surf;
	inter.lightFalloffImage = vLight->falloffImage;
	inter.vertexColor = SVC_IGNORE;

	R_GlobalPointToLocal( surf->space->modelMatrix, vLight->globalLightOrigin, inter.localLightOrigin.ToVec3() );
	R_GlobalPointToLocal( surf->space->modelMatrix, s_inter.viewDef->renderView.vieworg, inter.localViewOrigin.ToVec3() );
	inter.localLightOrigin[3] = 0.0f;
	inter.localViewOrigin[3] = 1.0f;
	inter.ambientLight = lightShader->IsAmbientLight();

	idPlane lightProject[4];
	for ( int i = 0; i < 4; ++i ) {
		R_GlobalPlaneToLocal( surf->space->modelMatrix, vLight->lightProject[ i ], lightProject[ i ] );
	}

	const int lightStageCount = lightShader->GetNumStages();
	const int surfaceStageCount = surfaceShader->GetNumStages();

	for ( int lightStageNum = 0; lightStageNum < lightStageCount; ++lightStageNum ) {
		const shaderStage_t *lightStage = lightShader->GetStage( lightStageNum );
		if ( lightStage == NULL ) {
			continue;
		}
		if ( lightRegs != NULL && !lightRegs[ lightStage->conditionRegister ] ) {
			continue;
		}

		inter.lightImage = lightStage->texture.image;
		std::memcpy( inter.lightProjection, lightProject, sizeof( inter.lightProjection ) );
		if ( lightStage->texture.hasMatrix && lightRegs != NULL ) {
			RB_GetShaderTextureMatrix( lightRegs, &lightStage->texture, backEnd.lightTextureMatrix );
			RB_BakeTextureMatrixIntoTexgen( reinterpret_cast<idPlane *>( inter.lightProjection ), backEnd.lightTextureMatrix );
		}

		inter.bumpImage = NULL;
		inter.specularImage = NULL;
		inter.diffuseImage = NULL;
		inter.diffuseColor.Zero();
		inter.specularColor.Zero();
		inter.flatDiffuseParams.Zero();

		float lightColor[4] = { backEnd.lightScale, backEnd.lightScale, backEnd.lightScale, 1.0f };
		if ( lightRegs != NULL ) {
			lightColor[0] = backEnd.lightScale * lightRegs[ lightStage->color.registers[0] ];
			lightColor[1] = backEnd.lightScale * lightRegs[ lightStage->color.registers[1] ];
			lightColor[2] = backEnd.lightScale * lightRegs[ lightStage->color.registers[2] ];
			lightColor[3] = lightRegs[ lightStage->color.registers[3] ];
		}

		for ( int surfaceStageNum = 0; surfaceStageNum < surfaceStageCount; ++surfaceStageNum ) {
			const shaderStage_t *surfaceStage = surfaceShader->GetStage( surfaceStageNum );
			if ( surfaceStage == NULL || surfaceStage->lighting == SL_AMBIENT
					|| ( surfaceRegs != NULL && !surfaceRegs[ surfaceStage->conditionRegister ] ) ) {
				continue;
			}
			if ( surfaceStage->lighting == SL_BUMP
					|| ( surfaceStage->lighting == SL_DIFFUSE && inter.diffuseImage != NULL )
					|| ( surfaceStage->lighting == SL_SPECULAR && inter.specularImage != NULL ) ) {
				Q4M_SubmitInteraction( &inter, vbOff, ibOff, geoFlags, cull, ccw, polygonOffset, isTranslucent, useStencil );
				inter.diffuseImage = NULL;
				inter.specularImage = NULL;
				inter.flatDiffuseParams.Zero();
			}
			switch ( surfaceStage->lighting ) {
				case SL_AMBIENT:
					break;
				case SL_BUMP:
					Q4M_SetDrawInteraction( surfaceStage, surfaceRegs, &inter.bumpImage, inter.bumpMatrix, NULL );
					break;
				case SL_DIFFUSE:
					Q4M_SetDrawInteraction( surfaceStage, surfaceRegs, &inter.diffuseImage,
						inter.diffuseMatrix, inter.diffuseColor.ToFloatPtr() );
					RB_ApplyFlatDiffuseStage( surf, &inter.diffuseImage,
						inter.diffuseColor.ToFloatPtr(), inter.flatDiffuseParams );
					inter.diffuseColor[0] *= lightColor[0];
					inter.diffuseColor[1] *= lightColor[1];
					inter.diffuseColor[2] *= lightColor[2];
					inter.diffuseColor[3] *= lightColor[3];
					inter.vertexColor = surfaceStage->vertexColor;
					break;
				case SL_SPECULAR:
					Q4M_SetDrawInteraction( surfaceStage, surfaceRegs, &inter.specularImage,
						inter.specularMatrix, inter.specularColor.ToFloatPtr() );
					inter.specularColor[0] *= lightColor[0];
					inter.specularColor[1] *= lightColor[1];
					inter.specularColor[2] *= lightColor[2];
					inter.specularColor[3] *= lightColor[3];
					inter.vertexColor = surfaceStage->vertexColor;
					break;
			}
		}

		Q4M_SubmitInteraction( &inter, vbOff, ibOff, geoFlags, cull, ccw, polygonOffset, isTranslucent, useStencil );
	}

	if ( polygonOffset ) {
		Q4M_EmitDepthBias( 0.0f, 0.0f );
	}
}

static bool Q4M_EnhancedChainEligible( const drawSurf_t *chain ) {
	if ( !r_enhancedMaterials.GetBool() || chain == NULL ) {
		return false;
	}
	for ( const drawSurf_t *s = chain; s != NULL; s = s->nextOnLight ) {
		if ( s->geo == NULL || s->space == NULL || s->material == NULL || s->shaderRegisters == NULL ) {
			return false;
		}
		if ( s->geo->numIndexes <= 0 || s->geo->ambientCache == NULL
				|| s->material->HasActiveCustomGLSLLighting( s->shaderRegisters ) ) {
			return false;
		}
	}
	return true;
}

static void Q4M_DrawInteractionChain( const drawSurf_t *chain, bool isTranslucent, bool useStencil ) {
	if ( chain == NULL ) {
		return;
	}
	s_inter.enhancedChain = Q4M_EnhancedChainEligible( chain );
	for ( const drawSurf_t *surf = chain; surf != NULL; surf = surf->nextOnLight ) {
		Q4M_CreateSingleDrawInteractions( surf, isTranslucent, useStencil );
	}
}

void Q4M_Interactions_DrawLights( const viewDef_t *viewDef ) {
	if ( viewDef == NULL || viewDef->viewLights == NULL || r_skipInteractions.GetBool() ) {
		return;
	}
	if ( globalImages == NULL || globalImages->specularTableImage == NULL ) {
		return;
	}
	const unsigned int specHandle = Q4M_Resolve2DImageHandle( globalImages->specularTableImage, NULL );
	if ( specHandle == 0u ) {
		return;
	}

	uint32_t tw = 0u, th = 0u;
	uint8_t colorFmt = 0u, hasDepth = 0u, samples = 1u;
	Q4M_GetActiveTargetInfo( tw, th, colorFmt, hasDepth, samples );
	if ( hasDepth == 0u ) {
		return;
	}

	std::memset( &s_inter, 0, sizeof( s_inter ) );
	s_inter.viewDef = viewDef;
	s_inter.fbW = static_cast<int>( tw );
	s_inter.fbH = static_cast<int>( th );
	s_inter.colorFmt = colorFmt;
	s_inter.hasDepth = hasDepth;
	s_inter.samples = samples > 1u ? samples : 1u;
	s_inter.specTableHandle = specHandle;
	s_inter.ambientDir[0] = 1.0f;
	s_inter.ambientDir[1] = ( static_cast<float>( static_cast<byte>( 255.0f * tr.ambientLightVector[1] ) ) / 255.0f ) * 2.0f - 1.0f;
	s_inter.ambientDir[2] = ( static_cast<float>( static_cast<byte>( 255.0f * tr.ambientLightVector[2] ) ) / 255.0f ) * 2.0f - 1.0f;

	Q4M_DetermineLightScale( viewDef );

	const int vpX = viewDef->viewport.x1;
	const int vpYGL = viewDef->viewport.y1;
	const int vpW = viewDef->viewport.x2 - viewDef->viewport.x1 + 1;
	const int vpH = viewDef->viewport.y2 - viewDef->viewport.y1 + 1;
	Q4M_EmitViewport( vpX, vpYGL, vpW, vpH, s_inter.fbH, 0.0f, 1.0f );
	Q4M_EmitDepthBias( 0.0f, 0.0f );

	s_inter.useScissor = r_useScissor.GetBool();
	uint16_t lightIndex = 0u;
	const int showShadows = r_showShadows.GetInteger();

	for ( viewLight_t *vLight = viewDef->viewLights; vLight != NULL; vLight = vLight->next ) {
		backEnd.vLight = vLight;
		if ( vLight->lightShader == NULL || vLight->lightShader->IsFogLight() || vLight->lightShader->IsBlendLight() ) {
			continue;
		}
		if ( vLight->localInteractions == NULL && vLight->globalInteractions == NULL
				&& vLight->translucentInteractions == NULL ) {
			continue;
		}

		s_inter.lightClip = viewDef->scissor;
		if ( s_inter.useScissor ) {
			s_inter.lightClip.Intersect( vLight->scissorRect );
		}
		if ( s_inter.lightClip.IsEmpty() ) {
			continue;
		}

		lightIndex++;
		s_inter.lightId = lightIndex;
		static const bool profile = getenv( "Q4M_PROFILE" ) != NULL;
		const uint32_t first = profile ? Q4M_CmdList_Current()->cmd_count : 0;

		const bool shadowingEnabled = r_shadows.GetBool()
			&& vLight->lightShader->LightCastsShadows()
			&& !vLight->lightShader->IsAmbientLight()
			&& ( vLight->lightDef == NULL || !vLight->lightDef->parms.noShadows );
		const bool hasGlobalShadows = shadowingEnabled && ( vLight->globalShadows != NULL );
		const bool hasLocalShadows = shadowingEnabled && ( vLight->localShadows != NULL );
		const bool hasAnyShadows = hasGlobalShadows || hasLocalShadows;

		bool globalShadowComplete = true;
		bool localShadowComplete = true;
		bool globalShadowEmitted = false;
		bool localShadowEmitted = false;

		if ( hasAnyShadows && showShadows == 0 ) {
			if ( s_inter.weaponDepthRange ) {
				s_inter.weaponDepthRange = false;
				Q4M_EmitViewport( vpX, vpYGL, vpW, vpH, s_inter.fbH, 0.0f, 1.0f );
			}
			Q4M_EmitStencilClearQuad( viewDef, s_inter.lightClip, s_inter.fbW, s_inter.fbH, 128u, lightIndex );
			s_inter.currentSpace = NULL;
		}

		if ( hasGlobalShadows ) {
			globalShadowComplete = Q4M_StencilShadowPass( vLight->globalShadows, &globalShadowEmitted );
			s_inter.currentSpace = NULL;
		}

		if ( vLight->localInteractions != NULL ) {
			const bool useLocalStencil = hasGlobalShadows && globalShadowComplete && globalShadowEmitted && showShadows == 0;
			Q4M_DrawInteractionChain( vLight->localInteractions, false, useLocalStencil );
		}

		if ( hasLocalShadows ) {
			localShadowComplete = Q4M_StencilShadowPass( vLight->localShadows, &localShadowEmitted );
			s_inter.currentSpace = NULL;
		}

		const bool anyShadowEmitted = globalShadowEmitted || localShadowEmitted;
		if ( vLight->globalInteractions != NULL ) {
			const bool useGlobalStencil = hasAnyShadows && anyShadowEmitted && globalShadowComplete && localShadowComplete && showShadows == 0;
			Q4M_DrawInteractionChain( vLight->globalInteractions, false, useGlobalStencil );
		}

		if ( !r_skipTranslucent.GetBool() && vLight->translucentInteractions != NULL ) {
			const bool useTransStencil = hasAnyShadows && anyShadowEmitted && globalShadowComplete && localShadowComplete
				&& showShadows == 0 && r_stencilTranslucentShadows.GetBool();
			Q4M_DrawInteractionChain( vLight->translucentInteractions, true, useTransStencil );
		}
		if ( profile ) {
			const auto *list = Q4M_CmdList_Current();
			unsigned draws = 0;
			for ( unsigned j = first; j < list->cmd_count; ++j ) {
				const auto &cmd = list->cmds[j];
				if ( cmd.op == Q4M_CMD_DRAW_INDEXED && cmd.u.draw.pass_tag == Q4M_PASS_INTERACTION ) ++draws;
			}
			fprintf( stderr, "q4mp light frame=%d id=%u source=%u material=%s draws=%u\n",
				list->frame_count, lightIndex, vLight->lightDef ? unsigned( vLight->lightDef->parms.combatSource ) : 0u,
				vLight->lightShader->GetName(), draws );
		}
	}

	if ( s_inter.weaponDepthRange ) {
		Q4M_EmitViewport( vpX, vpYGL, vpW, vpH, s_inter.fbH, 0.0f, 1.0f );
	}
	Q4M_EmitDepthBias( 0.0f, 0.0f );
}

static float Q4M_FogDistanceScale( float alpha ) {
	if ( alpha <= 1.0f ) {
		return -0.5f / DEFAULT_FOG_DISTANCE;
	}
	return -0.5f / alpha;
}

static void Q4M_T_BasicFog( const drawSurf_t *surf, bool isFrustumCap ) {
	if ( surf == NULL || surf->geo == NULL || surf->space == NULL ) {
		return;
	}
	const srfTriangles_t *tri = surf->geo;
	if ( R_TriHasPrimBatchMesh( tri ) || tri->numIndexes < 3 ) {
		return;
	}

	uint32_t vbOff = 0u;
	uint32_t ibOff = 0u;
	uint8_t geoFlags = 0u;
	if ( !Q4M_BindTriGeometry( tri, vbOff, ibOff, geoFlags ) ) {
		return;
	}

	Q4M_EmitSurfScissor( s_inter.viewDef, surf, s_inter.fbW, s_inter.fbH );
	Q4M_UpdateSpace( surf );

	Q4MDraw drawData;
	std::memset( &drawData, 0, sizeof( drawData ) );
	std::memcpy( &drawData.mvp, s_inter.mvp, sizeof( s_inter.mvp ) );

	idPlane local;
	R_GlobalPlaneToLocal( surf->space->modelMatrix, fogTexGenPlanes[ FOG_DISTANCE_PLANE_S ], local );
	local[3] += 0.5f;
	std::memcpy( &drawData.a, local.ToFloatPtr(), sizeof( drawData.a ) );

	R_GlobalPlaneToLocal( surf->space->modelMatrix, fogTexGenPlanes[ FOG_ENTER_PLANE_T ], local );
	local[3] += FOG_ENTER;
	std::memcpy( &drawData.b, local.ToFloatPtr(), sizeof( drawData.b ) );

	R_GlobalPlaneToLocal( surf->space->modelMatrix, fogTexGenPlanes[ FOG_ENTER_PLANE_S ], local );
	std::memcpy( &drawData.c, local.ToFloatPtr(), sizeof( drawData.c ) );

	std::memcpy( &drawData.d, s_inter.fogColor, sizeof( drawData.d ) );

	uint32_t drawUboOff = 0u;
	void *drawDst = Q4M_Backend_AllocDynamic( sizeof( Q4MDraw ), 16u, &drawUboOff );
	if ( drawDst == NULL ) {
		return;
	}
	std::memcpy( drawDst, &drawData, sizeof( Q4MDraw ) );

	q4m_pso_key_t key;
	std::memset( &key, 0, sizeof( key ) );
	key.vs          = Q4M_VS_FOG;
	key.fs          = Q4M_FS_FOG;
	key.layout      = Q4M_LAYOUT_DRAWVERT;
	key.blend       = Q4M_BLEND_ALPHA;
	key.colorMask   = 0xFu;
	key.colorFormat = s_inter.colorFmt;
	key.depthFormat = Q4M_DEPTH_FMT_D32S8;
	key.samples     = s_inter.samples;

	q4m_dss_key_t dss;
	std::memset( &dss, 0, sizeof( dss ) );
	dss.depthTest   = 1u;
	dss.depthWrite  = 0u;
	dss.depthFunc   = isFrustumCap ? Q4M_CMP_LESS_EQUAL : Q4M_CMP_EQUAL;
	dss.stencilTest = 0u;

	const q4m_cull_t cull = Q4M_ResolveCull( isFrustumCap ? CT_BACK_SIDED : CT_FRONT_SIDED, s_inter.viewDef->isMirror );
	const bool ccw = !Q4M_SurfaceMirrored( surf );
	const uint8_t indexFlags = sizeof( glIndex_t ) == 4u ? static_cast<uint8_t>( Q4M_DRAW_FLAG_INDEX_U32 ) : 0u;

	q4m_cmd_t cmd;
	std::memset( &cmd, 0, sizeof( cmd ) );
	cmd.op                      = static_cast<uint8_t>( Q4M_CMD_DRAW_INDEXED );
	cmd.prim                    = static_cast<uint8_t>( Q4M_PRIM_TRIANGLES );
	cmd.raster                  = Q4M_RASTER_PACK( cull, ccw, false, false );
	cmd.flags                   = indexFlags | geoFlags;
	cmd.dss_key                 = q4m_dss_key_pack( dss );
	cmd.pso_key                 = q4m_pso_key_pack( key );
	cmd.u.draw.vb_offset        = vbOff;
	cmd.u.draw.aux_offset       = Q4M_OFFSET_NONE;
	cmd.u.draw.ib_offset        = ibOff;
	cmd.u.draw.count            = static_cast<uint32_t>( tri->numIndexes );
	cmd.u.draw.ubo_draw_offset  = drawUboOff;
	cmd.u.draw.ubo_stage_offset = Q4M_OFFSET_NONE;
	cmd.u.draw.tex[0]           = static_cast<uint16_t>( s_inter.fogMapHandle );
	cmd.u.draw.tex[1]           = static_cast<uint16_t>( s_inter.fogEnterHandle );
	cmd.u.draw.light_id         = s_inter.lightId;
	cmd.u.draw.pass_tag         = static_cast<uint32_t>( Q4M_PASS_FOG );

	Q4M_EmitDrawCmd( cmd, key );
}

static void Q4M_FogPass( const drawSurf_t *drawSurfs, const drawSurf_t *drawSurfs2 ) {
	const viewLight_t *vLight = backEnd.vLight;
	if ( vLight == NULL || vLight->lightShader == NULL || globalImages == NULL ) {
		return;
	}
	const srfTriangles_t *frustumTris = vLight->frustumTris;
	if ( frustumTris == NULL || ( frustumTris->ambientCache == NULL && frustumTris->verts == NULL ) ) {
		return;
	}
	const idMaterial *lightShader = vLight->lightShader;
	if ( lightShader->GetNumStages() < 1 ) {
		return;
	}
	const shaderStage_t *stage = lightShader->GetStage( 0 );
	if ( stage == NULL ) {
		return;
	}

	s_inter.fogMapHandle = Q4M_Resolve2DImageHandle( globalImages->fogImage, NULL );
	s_inter.fogEnterHandle = Q4M_Resolve2DImageHandle( globalImages->fogEnterImage, NULL );
	if ( s_inter.fogMapHandle == 0u || s_inter.fogEnterHandle == 0u ) {
		return;
	}

	const float *regs = vLight->shaderRegisters;
	if ( regs != NULL ) {
		s_inter.fogColor[0] = regs[ stage->color.registers[0] ];
		s_inter.fogColor[1] = regs[ stage->color.registers[1] ];
		s_inter.fogColor[2] = regs[ stage->color.registers[2] ];
	} else {
		s_inter.fogColor[0] = 1.0f;
		s_inter.fogColor[1] = 1.0f;
		s_inter.fogColor[2] = 1.0f;
	}
	s_inter.fogColor[3] = 1.0f;

	const float fogAlpha = regs != NULL ? regs[ stage->color.registers[3] ] : 1.0f;
	const float a = Q4M_FogDistanceScale( fogAlpha );

	const viewDef_t *vd = s_inter.viewDef;
	fogTexGenPlanes[ FOG_DISTANCE_PLANE_S ][0] = a * vd->worldSpace.modelViewMatrix[2];
	fogTexGenPlanes[ FOG_DISTANCE_PLANE_S ][1] = a * vd->worldSpace.modelViewMatrix[6];
	fogTexGenPlanes[ FOG_DISTANCE_PLANE_S ][2] = a * vd->worldSpace.modelViewMatrix[10];
	fogTexGenPlanes[ FOG_DISTANCE_PLANE_S ][3] = a * vd->worldSpace.modelViewMatrix[14];

	fogTexGenPlanes[ FOG_ENTER_PLANE_T ][0] = 0.001f * vLight->fogPlane[0];
	fogTexGenPlanes[ FOG_ENTER_PLANE_T ][1] = 0.001f * vLight->fogPlane[1];
	fogTexGenPlanes[ FOG_ENTER_PLANE_T ][2] = 0.001f * vLight->fogPlane[2];
	fogTexGenPlanes[ FOG_ENTER_PLANE_T ][3] = 0.001f * vLight->fogPlane[3];

	const float s = vd->renderView.vieworg * fogTexGenPlanes[ FOG_ENTER_PLANE_T ].Normal()
		+ fogTexGenPlanes[ FOG_ENTER_PLANE_T ][3];
	fogTexGenPlanes[ FOG_ENTER_PLANE_S ][0] = 0.0f;
	fogTexGenPlanes[ FOG_ENTER_PLANE_S ][1] = 0.0f;
	fogTexGenPlanes[ FOG_ENTER_PLANE_S ][2] = 0.0f;
	fogTexGenPlanes[ FOG_ENTER_PLANE_S ][3] = FOG_ENTER + s;

	s_inter.currentSpace = NULL;
	for ( const drawSurf_t *surf = drawSurfs; surf != NULL; surf = surf->nextOnLight ) {
		Q4M_T_BasicFog( surf, false );
	}
	s_inter.currentSpace = NULL;
	for ( const drawSurf_t *surf = drawSurfs2; surf != NULL; surf = surf->nextOnLight ) {
		Q4M_T_BasicFog( surf, false );
	}

	drawSurf_t cap;
	std::memset( &cap, 0, sizeof( cap ) );
	cap.space = &vd->worldSpace;
	cap.geo = frustumTris;
	cap.scissorRect = vd->scissor;
	s_inter.currentSpace = NULL;
	Q4M_T_BasicFog( &cap, true );
}

static void Q4M_T_BlendLight( const drawSurf_t *surf ) {
	if ( surf == NULL || surf->geo == NULL || surf->space == NULL ) {
		return;
	}
	const srfTriangles_t *tri = surf->geo;
	if ( R_TriHasPrimBatchMesh( tri ) || tri->numIndexes < 3 ) {
		return;
	}

	uint32_t vbOff = 0u;
	uint32_t ibOff = 0u;
	uint8_t geoFlags = 0u;
	if ( !Q4M_BindTriGeometry( tri, vbOff, ibOff, geoFlags ) ) {
		return;
	}

	Q4M_EmitSurfScissor( s_inter.viewDef, surf, s_inter.fbW, s_inter.fbH );
	Q4M_UpdateSpace( surf );

	idPlane lightProject[4];
	for ( int i = 0; i < 4; ++i ) {
		R_GlobalPlaneToLocal( surf->space->modelMatrix, backEnd.vLight->lightProject[ i ], lightProject[ i ] );
	}
	if ( s_inter.blendTextureMatrix != NULL ) {
		RB_BakeTextureMatrixIntoTexgen( lightProject, s_inter.blendTextureMatrix );
	}

	Q4MStage stData;
	std::memset( &stData, 0, sizeof( stData ) );
	std::memcpy( &stData.Q4M_STAGE_BLEND_PROJ_S, lightProject[0].ToFloatPtr(), sizeof( stData.Q4M_STAGE_BLEND_PROJ_S ) );
	std::memcpy( &stData.Q4M_STAGE_BLEND_PROJ_T, lightProject[1].ToFloatPtr(), sizeof( stData.Q4M_STAGE_BLEND_PROJ_T ) );
	std::memcpy( &stData.Q4M_STAGE_BLEND_PROJ_Q, lightProject[2].ToFloatPtr(), sizeof( stData.Q4M_STAGE_BLEND_PROJ_Q ) );
	std::memcpy( &stData.Q4M_STAGE_BLEND_FALLOFF_S, lightProject[3].ToFloatPtr(), sizeof( stData.Q4M_STAGE_BLEND_FALLOFF_S ) );
	std::memcpy( &stData.stageColor, s_inter.blendColor, sizeof( stData.stageColor ) );

	Q4MDraw drawData;
	std::memset( &drawData, 0, sizeof( drawData ) );
	std::memcpy( &drawData.mvp, s_inter.mvp, sizeof( s_inter.mvp ) );

	uint32_t drawUboOff = 0u;
	uint32_t stageUboOff = 0u;
	void *drawDst = Q4M_Backend_AllocDynamic( sizeof( Q4MDraw ), 16u, &drawUboOff );
	void *stageDst = Q4M_Backend_AllocDynamic( sizeof( Q4MStage ), 16u, &stageUboOff );
	if ( drawDst == NULL || stageDst == NULL ) {
		return;
	}
	std::memcpy( drawDst, &drawData, sizeof( Q4MDraw ) );
	std::memcpy( stageDst, &stData, sizeof( Q4MStage ) );

	q4m_pso_key_t key;
	std::memset( &key, 0, sizeof( key ) );
	key.vs          = Q4M_VS_BLENDLIGHT;
	key.fs          = Q4M_FS_BLENDLIGHT;
	key.layout      = Q4M_LAYOUT_DRAWVERT;
	key.blend       = static_cast<uint32_t>( s_inter.blendMode );
	key.colorMask   = 0xFu;
	key.colorFormat = s_inter.colorFmt;
	key.depthFormat = Q4M_DEPTH_FMT_D32S8;
	key.samples     = s_inter.samples;

	q4m_dss_key_t dss;
	std::memset( &dss, 0, sizeof( dss ) );
	dss.depthTest   = 1u;
	dss.depthWrite  = 0u;
	dss.depthFunc   = Q4M_CMP_EQUAL;
	dss.stencilTest = 0u;

	const q4m_cull_t cull = Q4M_ResolveCull( CT_FRONT_SIDED, s_inter.viewDef->isMirror );
	const bool ccw = !Q4M_SurfaceMirrored( surf );
	const uint8_t indexFlags = sizeof( glIndex_t ) == 4u ? static_cast<uint8_t>( Q4M_DRAW_FLAG_INDEX_U32 ) : 0u;

	q4m_cmd_t cmd;
	std::memset( &cmd, 0, sizeof( cmd ) );
	cmd.op                      = static_cast<uint8_t>( Q4M_CMD_DRAW_INDEXED );
	cmd.prim                    = static_cast<uint8_t>( Q4M_PRIM_TRIANGLES );
	cmd.raster                  = Q4M_RASTER_PACK( cull, ccw, false, false );
	cmd.flags                   = indexFlags | geoFlags | static_cast<uint8_t>( Q4M_DRAW_FLAG_UBO_STAGE );
	cmd.dss_key                 = q4m_dss_key_pack( dss );
	cmd.pso_key                 = q4m_pso_key_pack( key );
	cmd.u.draw.vb_offset        = vbOff;
	cmd.u.draw.aux_offset       = Q4M_OFFSET_NONE;
	cmd.u.draw.ib_offset        = ibOff;
	cmd.u.draw.count            = static_cast<uint32_t>( tri->numIndexes );
	cmd.u.draw.ubo_draw_offset  = drawUboOff;
	cmd.u.draw.ubo_stage_offset = stageUboOff;
	cmd.u.draw.tex[0]           = static_cast<uint16_t>( s_inter.blendProjHandle );
	cmd.u.draw.tex[1]           = static_cast<uint16_t>( s_inter.blendFalloffHandle );
	cmd.u.draw.light_id         = s_inter.lightId;
	cmd.u.draw.pass_tag         = static_cast<uint32_t>( Q4M_PASS_BLENDLIGHT );

	Q4M_EmitDrawCmd( cmd, key );
}

static void Q4M_BlendLight( const drawSurf_t *drawSurfs, const drawSurf_t *drawSurfs2 ) {
	const viewLight_t *vLight = backEnd.vLight;
	if ( vLight == NULL || vLight->lightShader == NULL || r_skipBlendLights.GetBool() ) {
		return;
	}
	if ( drawSurfs == NULL && drawSurfs2 == NULL ) {
		return;
	}
	s_inter.blendFalloffHandle = Q4M_Resolve2DImageHandle( vLight->falloffImage, NULL );
	if ( s_inter.blendFalloffHandle == 0u ) {
		return;
	}

	const idMaterial *lightShader = vLight->lightShader;
	const float *regs = vLight->shaderRegisters;
	const int lightStageCount = lightShader->GetNumStages();
	float textureMatrix[16];

	for ( int i = 0; i < lightStageCount; ++i ) {
		const shaderStage_t *stage = lightShader->GetStage( i );
		if ( stage == NULL ) {
			continue;
		}
		if ( regs != NULL && !regs[ stage->conditionRegister ] ) {
			continue;
		}
		if ( stage->texture.image == NULL ) {
			continue;
		}
		s_inter.blendProjHandle = Q4M_Resolve2DImageHandle( stage->texture.image, NULL );
		if ( s_inter.blendProjHandle == 0u ) {
			continue;
		}

		q4m_blend_t blend = q4m_state_blend_from_gls( stage->drawStateBits, false );
		if ( blend == Q4M_BLEND_UNKNOWN ) {
			Q4M_CmdList_RecordUnknownBlend( stage->drawStateBits );
			blend = Q4M_BLEND_ALPHA;
		} else if ( blend == Q4M_BLEND_ALPHA_COVERAGE ) {
			blend = Q4M_BLEND_ALPHA;
		}
		s_inter.blendMode = blend;

		if ( stage->texture.hasMatrix && regs != NULL ) {
			RB_GetShaderTextureMatrix( regs, &stage->texture, textureMatrix );
			s_inter.blendTextureMatrix = textureMatrix;
		} else {
			s_inter.blendTextureMatrix = NULL;
		}

		if ( regs != NULL ) {
			s_inter.blendColor[0] = regs[ stage->color.registers[0] ];
			s_inter.blendColor[1] = regs[ stage->color.registers[1] ];
			s_inter.blendColor[2] = regs[ stage->color.registers[2] ];
			s_inter.blendColor[3] = regs[ stage->color.registers[3] ];
		} else {
			s_inter.blendColor[0] = 1.0f;
			s_inter.blendColor[1] = 1.0f;
			s_inter.blendColor[2] = 1.0f;
			s_inter.blendColor[3] = 1.0f;
		}

		s_inter.currentSpace = NULL;
		for ( const drawSurf_t *surf = drawSurfs; surf != NULL; surf = surf->nextOnLight ) {
			Q4M_T_BlendLight( surf );
		}
		s_inter.currentSpace = NULL;
		for ( const drawSurf_t *surf = drawSurfs2; surf != NULL; surf = surf->nextOnLight ) {
			Q4M_T_BlendLight( surf );
		}
	}
}

void Q4M_Fog_DrawAllLights( const viewDef_t *viewDef ) {
	if ( viewDef == NULL || viewDef->viewLights == NULL ) {
		return;
	}
	if ( r_skipFogLights.GetBool() || r_showOverDraw.GetInteger() != 0 || viewDef->isXraySubview ) {
		return;
	}

	bool hasAny = false;
	for ( viewLight_t *vLight = viewDef->viewLights; vLight != NULL; vLight = vLight->next ) {
		if ( vLight->lightShader != NULL
				&& ( vLight->lightShader->IsFogLight() || vLight->lightShader->IsBlendLight() ) ) {
			hasAny = true;
			break;
		}
	}
	if ( !hasAny ) {
		return;
	}

	uint32_t tw = 0u, th = 0u;
	uint8_t colorFmt = 0u, hasDepth = 0u, samples = 1u;
	Q4M_GetActiveTargetInfo( tw, th, colorFmt, hasDepth, samples );
	if ( hasDepth == 0u ) {
		return;
	}

	std::memset( &s_inter, 0, sizeof( s_inter ) );
	s_inter.viewDef = viewDef;
	s_inter.fbW = static_cast<int>( tw );
	s_inter.fbH = static_cast<int>( th );
	s_inter.colorFmt = colorFmt;
	s_inter.hasDepth = hasDepth;
	s_inter.samples = samples > 1u ? samples : 1u;

	const int vpX = viewDef->viewport.x1;
	const int vpYGL = viewDef->viewport.y1;
	const int vpW = viewDef->viewport.x2 - viewDef->viewport.x1 + 1;
	const int vpH = viewDef->viewport.y2 - viewDef->viewport.y1 + 1;
	Q4M_EmitViewport( vpX, vpYGL, vpW, vpH, s_inter.fbH, 0.0f, 1.0f );
	Q4M_EmitDepthBias( 0.0f, 0.0f );

	uint16_t lightIndex = 0u;
	for ( viewLight_t *vLight = viewDef->viewLights; vLight != NULL; vLight = vLight->next ) {
		if ( vLight->lightShader == NULL ) {
			continue;
		}
		backEnd.vLight = vLight;
		if ( vLight->lightShader->IsFogLight() ) {
			s_inter.lightId = ++lightIndex;
			Q4M_FogPass( vLight->globalInteractions, vLight->localInteractions );
		} else if ( vLight->lightShader->IsBlendLight() ) {
			s_inter.lightId = ++lightIndex;
			Q4M_BlendLight( vLight->globalInteractions, vLight->localInteractions );
		}
	}

	if ( s_inter.weaponDepthRange ) {
		Q4M_EmitViewport( vpX, vpYGL, vpW, vpH, s_inter.fbH, 0.0f, 1.0f );
	}
	Q4M_EmitDepthBias( 0.0f, 0.0f );
}

#endif
