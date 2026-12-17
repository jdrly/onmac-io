// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#ifdef OPENQ4_RENDERER_MTL_MODULE

#include "../../idlib/precompiled.h"

#include "../tr_local.h"
#include "../Model_local.h"
#include "q4m_backend.h"

#include <cmath>
#include <cstring>
#include <vector>

struct q4mTestSceneState_t {
	idRenderWorld                *world;
	idRenderWorld                *skyWorld;
	std::vector<idRenderModel *>  models;
	int                           activeScene;
	idVec3                        camOrigin;
	idMat3                        camAxis;
	renderView_t                  remoteView;
	bool                          hasPortalSky;
};

static q4mTestSceneState_t s_testScene = { NULL, NULL, {}, -1, idVec3( 0.0f, 0.0f, 0.0f ), mat3_identity, {}, false };

static void Q4M_AddQuad( srfTriangles_t *tri, int &vIdx, int &iIdx,
                         const idVec3 &v0, const idVec3 &v1, const idVec3 &v2, const idVec3 &v3,
                         float u0, float v0t, float u1, float v1t ) {
	const int base = vIdx;
	const idVec3 pos[4] = { v0, v1, v2, v3 };
	const idVec2 st[4] = {
		idVec2( u0, v0t ),
		idVec2( u1, v0t ),
		idVec2( u1, v1t ),
		idVec2( u0, v1t )
	};
	for ( int k = 0; k < 4; ++k ) {
		idDrawVert &dv = tri->verts[ base + k ];
		dv.Clear();
		dv.xyz = pos[ k ];
		dv.st = st[ k ];
		dv.color[0] = 255u;
		dv.color[1] = 255u;
		dv.color[2] = 255u;
		dv.color[3] = 255u;
	}
	vIdx += 4;

	tri->indexes[ iIdx++ ] = static_cast<glIndex_t>( base + 0 );
	tri->indexes[ iIdx++ ] = static_cast<glIndex_t>( base + 2 );
	tri->indexes[ iIdx++ ] = static_cast<glIndex_t>( base + 1 );
	tri->indexes[ iIdx++ ] = static_cast<glIndex_t>( base + 0 );
	tri->indexes[ iIdx++ ] = static_cast<glIndex_t>( base + 3 );
	tri->indexes[ iIdx++ ] = static_cast<glIndex_t>( base + 2 );
}

static void Q4M_AddBoxQuads( srfTriangles_t *tri, int &vIdx, int &iIdx,
                             const idVec3 &mn, const idVec3 &mx, bool inward, float uvScale ) {
	const float dx = ( mx.x - mn.x ) * uvScale;
	const float dy = ( mx.y - mn.y ) * uvScale;
	const float dz = ( mx.z - mn.z ) * uvScale;

	const idVec3 p000( mn.x, mn.y, mn.z );
	const idVec3 p100( mx.x, mn.y, mn.z );
	const idVec3 p110( mx.x, mx.y, mn.z );
	const idVec3 p010( mn.x, mx.y, mn.z );
	const idVec3 p001( mn.x, mn.y, mx.z );
	const idVec3 p101( mx.x, mn.y, mx.z );
	const idVec3 p111( mx.x, mx.y, mx.z );
	const idVec3 p011( mn.x, mx.y, mx.z );

	if ( inward ) {
		Q4M_AddQuad( tri, vIdx, iIdx, p110, p100, p101, p111, 0.0f, 0.0f, dy, dz );
		Q4M_AddQuad( tri, vIdx, iIdx, p000, p010, p011, p001, 0.0f, 0.0f, dy, dz );
		Q4M_AddQuad( tri, vIdx, iIdx, p010, p110, p111, p011, 0.0f, 0.0f, dx, dz );
		Q4M_AddQuad( tri, vIdx, iIdx, p100, p000, p001, p101, 0.0f, 0.0f, dx, dz );
		Q4M_AddQuad( tri, vIdx, iIdx, p001, p011, p111, p101, 0.0f, 0.0f, dy, dx );
		Q4M_AddQuad( tri, vIdx, iIdx, p010, p000, p100, p110, 0.0f, 0.0f, dy, dx );
	} else {
		Q4M_AddQuad( tri, vIdx, iIdx, p100, p110, p111, p101, 0.0f, 0.0f, dy, dz );
		Q4M_AddQuad( tri, vIdx, iIdx, p010, p000, p001, p011, 0.0f, 0.0f, dy, dz );
		Q4M_AddQuad( tri, vIdx, iIdx, p110, p010, p011, p111, 0.0f, 0.0f, dx, dz );
		Q4M_AddQuad( tri, vIdx, iIdx, p000, p100, p101, p001, 0.0f, 0.0f, dx, dz );
		Q4M_AddQuad( tri, vIdx, iIdx, p011, p001, p101, p111, 0.0f, 0.0f, dy, dx );
		Q4M_AddQuad( tri, vIdx, iIdx, p000, p010, p110, p100, 0.0f, 0.0f, dy, dx );
	}
}

static idRenderModel *Q4M_MakeRoomModel( const char *name, const idVec3 &mn, const idVec3 &mx,
                                         const idMaterial *glossyMat, const idMaterial *wallMat ) {
	idRenderModelStatic *model = new idRenderModelStatic();
	model->InitEmpty( name );

	const float dx = ( mx.x - mn.x ) / 128.0f;
	const float dy = ( mx.y - mn.y ) / 128.0f;
	const float dz = ( mx.z - mn.z ) / 128.0f;

	const idVec3 p000( mn.x, mn.y, mn.z );
	const idVec3 p100( mx.x, mn.y, mn.z );
	const idVec3 p110( mx.x, mx.y, mn.z );
	const idVec3 p010( mn.x, mx.y, mn.z );
	const idVec3 p001( mn.x, mn.y, mx.z );
	const idVec3 p101( mx.x, mn.y, mx.z );
	const idVec3 p111( mx.x, mx.y, mx.z );
	const idVec3 p011( mn.x, mx.y, mx.z );

	srfTriangles_t *glossTri = R_AllocStaticTriSurf();
	R_AllocStaticTriSurfVerts( glossTri, 8 );
	R_AllocStaticTriSurfIndexes( glossTri, 12 );
	int vIdx = 0;
	int iIdx = 0;
	Q4M_AddQuad( glossTri, vIdx, iIdx, p110, p100, p101, p111, 0.0f, 0.0f, dy, dz );
	Q4M_AddQuad( glossTri, vIdx, iIdx, p010, p000, p100, p110, 0.0f, 0.0f, dy, dx );
	glossTri->numVerts = vIdx;
	glossTri->numIndexes = iIdx;
	glossTri->generateNormals = true;

	modelSurface_t s0{};
	s0.id = 0;
	s0.shader = glossyMat;
	s0.geometry = glossTri;
	model->AddSurface( s0 );

	srfTriangles_t *wallTri = R_AllocStaticTriSurf();
	R_AllocStaticTriSurfVerts( wallTri, 16 );
	R_AllocStaticTriSurfIndexes( wallTri, 24 );
	vIdx = 0;
	iIdx = 0;
	Q4M_AddQuad( wallTri, vIdx, iIdx, p000, p010, p011, p001, 0.0f, 0.0f, dy, dz );
	Q4M_AddQuad( wallTri, vIdx, iIdx, p010, p110, p111, p011, 0.0f, 0.0f, dx, dz );
	Q4M_AddQuad( wallTri, vIdx, iIdx, p100, p000, p001, p101, 0.0f, 0.0f, dx, dz );
	Q4M_AddQuad( wallTri, vIdx, iIdx, p001, p011, p111, p101, 0.0f, 0.0f, dy, dx );
	wallTri->numVerts = vIdx;
	wallTri->numIndexes = iIdx;
	wallTri->generateNormals = true;

	modelSurface_t s1{};
	s1.id = 1;
	s1.shader = wallMat;
	s1.geometry = wallTri;
	model->AddSurface( s1 );

	model->FinishSurfaces();
	return model;
}

static idRenderModel *Q4M_MakeBoxModel( const char *name, const idVec3 &mn, const idVec3 &mx,
                                        bool inward, const idMaterial *mat, float uvScale ) {
	idRenderModelStatic *model = new idRenderModelStatic();
	model->InitEmpty( name );

	srfTriangles_t *tri = R_AllocStaticTriSurf();
	R_AllocStaticTriSurfVerts( tri, 24 );
	R_AllocStaticTriSurfIndexes( tri, 36 );
	int vIdx = 0;
	int iIdx = 0;
	Q4M_AddBoxQuads( tri, vIdx, iIdx, mn, mx, inward, uvScale );
	tri->numVerts = vIdx;
	tri->numIndexes = iIdx;
	tri->generateNormals = true;

	modelSurface_t surf{};
	surf.id = 0;
	surf.shader = mat;
	surf.geometry = tri;
	model->AddSurface( surf );
	model->FinishSurfaces();
	return model;
}

static idRenderModel *Q4M_MakeQuadModel( const char *name,
                                         const idVec3 &v0, const idVec3 &v1,
                                         const idVec3 &v2, const idVec3 &v3,
                                         float uMax, float vMax, const idMaterial *mat ) {
	idRenderModelStatic *model = new idRenderModelStatic();
	model->InitEmpty( name );

	srfTriangles_t *tri = R_AllocStaticTriSurf();
	R_AllocStaticTriSurfVerts( tri, 4 );
	R_AllocStaticTriSurfIndexes( tri, 6 );
	int vIdx = 0;
	int iIdx = 0;
	Q4M_AddQuad( tri, vIdx, iIdx, v0, v1, v2, v3, 0.0f, 0.0f, uMax, vMax );
	tri->numVerts = vIdx;
	tri->numIndexes = iIdx;
	tri->generateNormals = true;

	modelSurface_t surf{};
	surf.id = 0;
	surf.shader = mat;
	surf.geometry = tri;
	model->AddSurface( surf );
	model->FinishSurfaces();
	return model;
}

static qhandle_t Q4M_AddEntityEx( idRenderWorld *world, idRenderModel *model, int entityNum, bool noShadow,
                                  renderView_t *remoteView ) {
	renderEntity_t ent;
	std::memset( static_cast<void *>( &ent ), 0, sizeof( ent ) );
	ent.hModel = model;
	ent.entityNum = entityNum;
	ent.origin.Zero();
	ent.axis = mat3_identity;
	ent.noShadow = noShadow;
	ent.remoteRenderView = remoteView;
	ent.bounds = model->Bounds( &ent );
	ent.shaderParms[ SHADERPARM_RED ] = 1.0f;
	ent.shaderParms[ SHADERPARM_GREEN ] = 1.0f;
	ent.shaderParms[ SHADERPARM_BLUE ] = 1.0f;
	ent.shaderParms[ SHADERPARM_ALPHA ] = 1.0f;
	return world->AddEntityDef( &ent );
}

static qhandle_t Q4M_AddEntity( idRenderWorld *world, idRenderModel *model, int entityNum, bool noShadow ) {
	return Q4M_AddEntityEx( world, model, entityNum, noShadow, NULL );
}

static void Q4M_AddVisEntity( idRenderWorld *world, idRenderModel *model, int entityNum,
                              const idVec4 &brightSkin, const idVec4 &rimlight,
                              const idVec4 &outline, float outlineWidth, int outlineFlags ) {
	renderEntity_t ent;
	std::memset( static_cast<void *>( &ent ), 0, sizeof( ent ) );
	ent.hModel = model;
	ent.entityNum = entityNum;
	ent.origin.Zero();
	ent.axis = mat3_identity;
	ent.noShadow = true;
	ent.bounds = model->Bounds( &ent );
	ent.shaderParms[ SHADERPARM_RED ] = 1.0f;
	ent.shaderParms[ SHADERPARM_GREEN ] = 1.0f;
	ent.shaderParms[ SHADERPARM_BLUE ] = 1.0f;
	ent.shaderParms[ SHADERPARM_ALPHA ] = 1.0f;
	ent.brightSkinColor = brightSkin;
	ent.rimlightColor = rimlight;
	ent.outlineColor = outline;
	ent.outlineWidth = outlineWidth;
	ent.outlineFlags = outlineFlags;
	world->AddEntityDef( &ent );
}

static void Q4M_ProjectWallDecal( idRenderWorld *world, qhandle_t wallHandle,
                                  float x, float yMin, float yMax, float zMin, float zMax,
                                  const idMaterial *mat ) {
	if ( mat == NULL || wallHandle < 0 ) {
		return;
	}
	const float backX = x + 20.0f;
	idFixedWinding w;
	w.AddPoint( idVec5( backX, yMax, zMin, 0.0f, 0.0f ) );
	w.AddPoint( idVec5( backX, yMin, zMin, 1.0f, 0.0f ) );
	w.AddPoint( idVec5( backX, yMin, zMax, 1.0f, 1.0f ) );
	w.AddPoint( idVec5( backX, yMax, zMax, 0.0f, 1.0f ) );
	const idVec3 projOrigin( x - 20.0f, 0.5f * ( yMin + yMax ), 0.5f * ( zMin + zMax ) );
	idPlane plane;
	w.GetPlane( plane );
	if ( plane.Distance( projOrigin ) < 0.0f ) {
		w.ReverseSelf();
	}
	world->ProjectDecal( wallHandle, w, projOrigin, true, 4.0f, mat, 0 );
}

static void Q4M_AddPointLightAlpha( idRenderWorld *world, const idVec3 &origin, const idVec3 &radius,
                                    const idMaterial *shader, float r, float g, float b, float a, bool noShadows ) {
	renderLight_t rl;
	std::memset( static_cast<void *>( &rl ), 0, sizeof( rl ) );
	rl.axis = mat3_identity;
	rl.origin = origin;
	rl.pointLight = true;
	rl.lightRadius = radius;
	rl.noShadows = noShadows;
	rl.shader = shader;
	rl.shaderParms[ SHADERPARM_RED ] = r;
	rl.shaderParms[ SHADERPARM_GREEN ] = g;
	rl.shaderParms[ SHADERPARM_BLUE ] = b;
	rl.shaderParms[ SHADERPARM_ALPHA ] = a;
	world->AddLightDef( &rl );
}

static void Q4M_AddPointLight( idRenderWorld *world, const idVec3 &origin, const idVec3 &radius,
                               const idMaterial *shader, float r, float g, float b, bool noShadows ) {
	Q4M_AddPointLightAlpha( world, origin, radius, shader, r, g, b, 1.0f, noShadows );
}

static void Q4M_AddProjectedLight( idRenderWorld *world, const idVec3 &origin,
                                   const idVec3 &target, const idVec3 &right, const idVec3 &up,
                                   const idMaterial *shader, float r, float g, float b, bool noShadows ) {
	renderLight_t rl;
	std::memset( static_cast<void *>( &rl ), 0, sizeof( rl ) );
	rl.axis = mat3_identity;
	rl.origin = origin;
	rl.pointLight = false;
	rl.target = target;
	rl.right = right;
	rl.up = up;
	rl.start.Zero();
	rl.end = target;
	rl.noShadows = noShadows;
	rl.shader = shader;
	rl.shaderParms[ SHADERPARM_RED ] = r;
	rl.shaderParms[ SHADERPARM_GREEN ] = g;
	rl.shaderParms[ SHADERPARM_BLUE ] = b;
	rl.shaderParms[ SHADERPARM_ALPHA ] = 1.0f;
	world->AddLightDef( &rl );
}

void Q4M_ShutdownTestScene( void ) {
	if ( s_testScene.world != NULL ) {
		if ( renderSystem != NULL ) {
			renderSystem->FreeRenderWorld( s_testScene.world );
		}
		s_testScene.world = NULL;
	}
	if ( s_testScene.skyWorld != NULL ) {
		if ( renderSystem != NULL ) {
			renderSystem->FreeRenderWorld( s_testScene.skyWorld );
		}
		s_testScene.skyWorld = NULL;
	}
	for ( size_t i = 0; i < s_testScene.models.size(); ++i ) {
		delete s_testScene.models[ i ];
	}
	s_testScene.models.clear();
	s_testScene.activeScene = -1;
	s_testScene.hasPortalSky = false;
}

static void Q4M_ExerciseMultiAttachmentRT( void ) {
	if ( globalImages == NULL ) {
		return;
	}
	idImageOpts cOpts;
	cOpts.textureType = TT_2D;
	cOpts.format = FMT_RGBA8;
	cOpts.colorFormat = CFM_DEFAULT;
	cOpts.width = 64;
	cOpts.height = 64;
	cOpts.numLevels = 1;
	cOpts.numMSAASamples = 1;
	cOpts.isPersistant = true;

	idImageOpts dOpts = cOpts;
	dOpts.format = FMT_DEPTH_STENCIL;

	idImage *c0 = globalImages->ScratchImage( "_q4m_mrt_c0", &cOpts, TF_NEAREST, TR_CLAMP, TD_LOOKUP_TABLE_RGBA );
	idImage *c1 = globalImages->ScratchImage( "_q4m_mrt_c1", &cOpts, TF_NEAREST, TR_CLAMP, TD_LOOKUP_TABLE_RGBA );
	idImage *dp = globalImages->ScratchImage( "_q4m_mrt_depth", &dOpts, TF_NEAREST, TR_CLAMP, TD_DEPTH );
	if ( c0 == NULL || c1 == NULL || dp == NULL ) {
		return;
	}

	idRenderTexture rt( c0, dp );
	rt.AddRenderImage( c1 );
	rt.SetDebugLabel( "q4m.mrt.selftest" );
	if ( rt.InitRenderTexture() && rt.MakeCurrent() ) {
		tr.ClearRenderTarget( true, true, 1.0f, 0.1f, 0.2f, 0.3f, 1.0f );
		idRenderTexture::BindNull();
	}
}

static void Q4M_EnsureNamedScratchImage( const char *name, bool isDepth ) {
	if ( globalImages == NULL || name == NULL ) {
		return;
	}
	idImageOpts opts;
	opts.textureType = TT_2D;
	opts.format = isDepth ? FMT_DEPTH_STENCIL : FMT_RGBA8;
	opts.colorFormat = CFM_DEFAULT;
	opts.width = 64;
	opts.height = 64;
	opts.numLevels = 1;
	opts.numMSAASamples = 1;
	opts.isPersistant = true;
	idImage *img = globalImages->ScratchImage( name, &opts, TF_LINEAR, TR_CLAMP,
		isDepth ? TD_DEPTH : TD_LOOKUP_TABLE_RGBA );
	if ( img != NULL && !img->IsLoaded() ) {
		img->AllocImage( opts, TF_LINEAR, TR_CLAMP );
	}
}

static void Q4M_ExercisePak0AndScale( int fbW, int fbH ) {
	if ( globalImages == NULL || declManager == NULL ) {
		return;
	}
	Q4M_EnsureNamedScratchImage( "_postProcessAlbedo0", false );
	Q4M_EnsureNamedScratchImage( "_postProcessAlbedo1", false );
	Q4M_EnsureNamedScratchImage( "_postProcessAlbedo2", false );
	Q4M_EnsureNamedScratchImage( "_smaaArea", false );
	Q4M_EnsureNamedScratchImage( "_smaaSearch", false );
	Q4M_EnsureNamedScratchImage( "_forwardRenderResolvedDepth", true );

	backEnd.postProcessTexelSize = idVec4( 1.0f / 64.0f, 1.0f / 64.0f, 64.0f, 64.0f );
	backEnd.postProcessSourceColorSpace = idVec4( 0.0f, 2.2f, 0.0f, 0.0f );
	backEnd.postProcessSMAAQuality = idVec4( 1.0f, 0.1f, 8.0f, 2.0f );

	static const char *const kPak0Mats[] = {
		"hs/SniperBlurSafe",
		"textures/openq4/liquids/water",
		"postprocess/smaa_edge",
		"postprocess/smaa_weights",
		"postprocess/smaa_blend",
		"postprocess/blur"
	};
	for ( size_t i = 0; i < sizeof( kPak0Mats ) / sizeof( kPak0Mats[ 0 ] ); ++i ) {
		const idMaterial *mat = declManager->FindMaterial( kPak0Mats[ i ], false );
		if ( mat != NULL ) {
			tr.SetColor4( 1.0f, 1.0f, 1.0f, 1.0f );
			tr.DrawStretchPic( 0.0f, 0.0f, 64.0f, 64.0f, 0.0f, 0.0f, 1.0f, 1.0f, mat );
		}
	}
	tr.guiModel->EmitFullScreen();
	tr.guiModel->Clear();

	idImageOpts scOpts;
	scOpts.textureType = TT_2D;
	scOpts.format = FMT_RGBA8;
	scOpts.colorFormat = CFM_DEFAULT;
	scOpts.width = 160;
	scOpts.height = 90;
	scOpts.numLevels = 1;
	scOpts.numMSAASamples = 1;
	scOpts.isPersistant = true;
	idImage *scColor = globalImages->ScratchImage( "_q4m_scale_scene", &scOpts, TF_LINEAR, TR_CLAMP, TD_LOOKUP_TABLE_RGBA );
	if ( scColor != NULL ) {
		idRenderTexture rt( scColor, NULL );
		rt.SetDebugLabel( "q4m.scale.selftest" );
		if ( rt.InitRenderTexture() && rt.MakeCurrent() ) {
			tr.ClearRenderTarget( true, false, 1.0f, 0.25f, 0.50f, 0.75f, 1.0f );
			idRenderTexture::BindNull();
			presentScaledSceneCommand_t scCmd;
			std::memset( &scCmd, 0, sizeof( scCmd ) );
			scCmd.commandId = RC_PRESENT_SCALED_SCENE;
			scCmd.sceneColorTarget = &rt;
			scCmd.sceneWidth = 160;
			scCmd.sceneHeight = 90;
			scCmd.outputWidth = fbW;
			scCmd.outputHeight = fbH;
			scCmd.mode = 2;
			scCmd.sharpness = 0.5f;
			Q4M_CmdList_PresentScaledScene( &scCmd );
			scCmd.mode = 3;
			scCmd.sharpness = 0.0f;
			Q4M_CmdList_PresentScaledScene( &scCmd );
		}
	}
}

static bool Q4M_BuildTestScene( int sceneIdx, int visMode ) {
	Q4M_ShutdownTestScene();

	if ( renderSystem == NULL || declManager == NULL ) {
		return false;
	}
	const idMaterial *wallMat    = declManager->FindMaterial( "q4m/wall", false );
	const idMaterial *glossyMat  = declManager->FindMaterial( "q4m/glossy", false );
	const idMaterial *decalMat   = declManager->FindMaterial( "q4m/decal", false );
	const idMaterial *alphaMat   = declManager->FindMaterial( "q4m/alphatest", false );
	const idMaterial *addMat     = declManager->FindMaterial( "q4m/additive", false );
	const idMaterial *skyMat     = declManager->FindMaterial( "q4m/sky", false );
	const idMaterial *fogMat     = declManager->FindMaterial( "q4m/fogLight", false );
	const idMaterial *blendMat   = declManager->FindMaterial( "q4m/blendLight", false );
	const idMaterial *mirrorMat  = declManager->FindMaterial( "q4m/mirror_clean", false );
	const idMaterial *mirrorTex  = declManager->FindMaterial( "q4m/mirror_tex", false );
	const idMaterial *remoteMat  = declManager->FindMaterial( "q4m/remote", false );
	const idMaterial *curPass1   = declManager->FindMaterial( "q4m/currentrender_pass1", false );
	const idMaterial *curRenMat  = declManager->FindMaterial( "q4m/currentrender_test", false );
	const idMaterial *portalSky  = declManager->FindMaterial( "q4m/portal_sky", false );
	const idMaterial *redMat     = declManager->FindMaterial( "q4m/bright_red", false );
	const idMaterial *blueMat    = declManager->FindMaterial( "q4m/bright_blue", false );
	const idMaterial *hazeMat    = declManager->FindMaterial( "q4m/heathaze", false );
	const idMaterial *glassMat   = declManager->FindMaterial( "q4m/glass", false );
	const idMaterial *bumpyMat   = declManager->FindMaterial( "q4m/bumpyenv", false );
	const idMaterial *monoMat    = declManager->FindMaterial( "q4m/monochrome", false );
	const idMaterial *chkWallMat = declManager->FindMaterial( "q4m/checker_wall", false );
	const idMaterial *decalSubVc = declManager->FindMaterial( "q4m/decal_sub_vc", false );
	const idMaterial *decalAddVc = declManager->FindMaterial( "q4m/decal_add_vc", false );
	const idMaterial *dstAlphaMat = declManager->FindMaterial( "q4m/dst_alpha_glow", false );
	const idMaterial *srcColAddMat = declManager->FindMaterial( "q4m/src_color_add", false );
	const idMaterial *pmSkinBlendMat = declManager->FindMaterial( "q4m/pmskin_blend", false );
	const idMaterial *armorSeamsMat = declManager->FindMaterial( "q4m/armor_seams", false );
	const idMaterial *armorBrightMat = declManager->FindMaterial( "q4m/armor_bright_mp", false );
	const idMaterial *weaponMat = declManager->FindMaterial( "models/weapons/mp_guns/w_test_mat", false );
	const idMaterial *eyesMat = declManager->FindMaterial( "models/characters/marine/eyes", false );
	const idMaterial *ptLight    = declManager->FindMaterial( "lights/q4m_point", false );
	const idMaterial *projLight  = declManager->FindMaterial( "lights/q4m_projected", false );
	const idMaterial *ambLight   = declManager->FindMaterial( "lights/q4m_ambient", false );
	if ( wallMat == NULL || ptLight == NULL ) {
		common->Warning( "q4mTestScene: missing fixture materials (q4m/wall or lights/q4m_point)" );
		return false;
	}
	if ( glossyMat == NULL ) glossyMat = wallMat;
	if ( decalMat == NULL ) decalMat = wallMat;
	if ( alphaMat == NULL ) alphaMat = wallMat;
	if ( addMat == NULL ) addMat = wallMat;
	if ( skyMat == NULL ) skyMat = wallMat;
	if ( redMat == NULL ) redMat = wallMat;
	if ( blueMat == NULL ) blueMat = wallMat;
	if ( armorSeamsMat == NULL ) armorSeamsMat = wallMat;
	if ( armorBrightMat == NULL ) armorBrightMat = wallMat;
	if ( weaponMat == NULL ) weaponMat = wallMat;
	if ( eyesMat == NULL ) eyesMat = wallMat;
	if ( projLight == NULL ) projLight = ptLight;
	if ( ambLight == NULL ) ambLight = ptLight;

	idRenderWorld *world = renderSystem->AllocRenderWorld();
	if ( world == NULL ) {
		return false;
	}
	world->InitFromMap( NULL );
	s_testScene.world = world;
	s_testScene.activeScene = sceneIdx;
	s_testScene.hasPortalSky = false;

	if ( sceneIdx != 4 && sceneIdx != 8 && sceneIdx != 9 && sceneIdx != 10 ) {
		idRenderModel *room = Q4M_MakeRoomModel( "_q4m_room",
			idVec3( -220.0f, -220.0f, 0.0f ), idVec3( 220.0f, 220.0f, 200.0f ),
			glossyMat, wallMat );
		s_testScene.models.push_back( room );
		Q4M_AddEntity( world, room, 1, true );
	}

	if ( sceneIdx == 0 ) {
		idRenderModel *pillar = Q4M_MakeBoxModel( "_q4m_pillar0",
			idVec3( 20.0f, 10.0f, 0.0f ), idVec3( 70.0f, 60.0f, 160.0f ),
			false, wallMat, 1.0f / 64.0f );
		s_testScene.models.push_back( pillar );
		Q4M_AddEntity( world, pillar, 2, false );

		Q4M_AddPointLight( world, idVec3( -40.0f, -70.0f, 95.0f ), idVec3( 520.0f, 520.0f, 520.0f ),
			ptLight, 1.0f, 0.96f, 0.90f, false );
		Q4M_AddPointLight( world, idVec3( 0.0f, 0.0f, 100.0f ), idVec3( 620.0f, 620.0f, 620.0f ),
			ambLight, 0.07f, 0.07f, 0.08f, true );

		s_testScene.camOrigin = idVec3( -140.0f, 0.0f, 85.0f );
		s_testScene.camAxis = mat3_identity;
	} else if ( sceneIdx == 1 ) {
		idRenderModel *pLeft = Q4M_MakeBoxModel( "_q4m_pillar1a",
			idVec3( 30.0f, 60.0f, 0.0f ), idVec3( 75.0f, 105.0f, 155.0f ),
			false, wallMat, 1.0f / 64.0f );
		idRenderModel *pRight = Q4M_MakeBoxModel( "_q4m_pillar1b",
			idVec3( 30.0f, -105.0f, 0.0f ), idVec3( 75.0f, -60.0f, 155.0f ),
			false, wallMat, 1.0f / 64.0f );
		idRenderModel *decal = Q4M_MakeQuadModel( "_q4m_decal1",
			idVec3( 220.0f, 45.0f, 45.0f ), idVec3( 220.0f, -45.0f, 45.0f ),
			idVec3( 220.0f, -45.0f, 135.0f ), idVec3( 220.0f, 45.0f, 135.0f ),
			2.0f, 2.0f, decalMat );
		s_testScene.models.push_back( pLeft );
		s_testScene.models.push_back( pRight );
		s_testScene.models.push_back( decal );
		Q4M_AddEntity( world, pLeft, 2, false );
		Q4M_AddEntity( world, pRight, 3, false );
		Q4M_AddEntity( world, decal, 4, true );

		Q4M_AddPointLight( world, idVec3( -50.0f, -110.0f, 100.0f ), idVec3( 460.0f, 460.0f, 460.0f ),
			ptLight, 1.0f, 0.45f, 0.25f, false );
		Q4M_AddPointLight( world, idVec3( -50.0f, 110.0f, 100.0f ), idVec3( 460.0f, 460.0f, 460.0f ),
			ptLight, 0.25f, 0.65f, 1.0f, false );
		Q4M_AddPointLight( world, idVec3( 80.0f, 0.0f, 175.0f ), idVec3( 420.0f, 420.0f, 420.0f ),
			ptLight, 0.55f, 0.95f, 0.45f, false );
		Q4M_AddProjectedLight( world, idVec3( -110.0f, 0.0f, 100.0f ),
			idVec3( 340.0f, 0.0f, 0.0f ), idVec3( 0.0f, -140.0f, 0.0f ), idVec3( 0.0f, 0.0f, 140.0f ),
			projLight, 1.0f, 1.0f, 0.85f, false );

		s_testScene.camOrigin = idVec3( -165.0f, 0.0f, 90.0f );
		s_testScene.camAxis = mat3_identity;
	} else if ( sceneIdx == 2 ) {
		idRenderModel *skyPanel = Q4M_MakeQuadModel( "_q4m_sky2",
			idVec3( 219.0f, 160.0f, 115.0f ), idVec3( 219.0f, -160.0f, 115.0f ),
			idVec3( 219.0f, -160.0f, 195.0f ), idVec3( 219.0f, 160.0f, 195.0f ),
			1.0f, 1.0f, skyMat );
		idRenderModel *grate = Q4M_MakeQuadModel( "_q4m_grate2",
			idVec3( 40.0f, -10.0f, 20.0f ), idVec3( 40.0f, -95.0f, 20.0f ),
			idVec3( 40.0f, -95.0f, 115.0f ), idVec3( 40.0f, -10.0f, 115.0f ),
			2.0f, 2.0f, alphaMat );
		idRenderModel *glow = Q4M_MakeQuadModel( "_q4m_add2",
			idVec3( 120.0f, 110.0f, 25.0f ), idVec3( 120.0f, 20.0f, 25.0f ),
			idVec3( 120.0f, 20.0f, 110.0f ), idVec3( 120.0f, 110.0f, 110.0f ),
			2.0f, 2.0f, addMat );
		idRenderModel *pillar = Q4M_MakeBoxModel( "_q4m_pillar2",
			idVec3( 85.0f, -145.0f, 0.0f ), idVec3( 125.0f, -105.0f, 145.0f ),
			false, wallMat, 1.0f / 64.0f );
		s_testScene.models.push_back( skyPanel );
		s_testScene.models.push_back( grate );
		s_testScene.models.push_back( glow );
		s_testScene.models.push_back( pillar );
		Q4M_AddEntity( world, skyPanel, 2, true );
		Q4M_AddEntity( world, grate, 3, true );
		Q4M_AddEntity( world, glow, 4, true );
		Q4M_AddEntity( world, pillar, 5, false );

		Q4M_AddPointLight( world, idVec3( -50.0f, 0.0f, 110.0f ), idVec3( 520.0f, 520.0f, 520.0f ),
			ptLight, 0.95f, 0.92f, 0.88f, false );
		Q4M_AddPointLight( world, idVec3( 0.0f, 0.0f, 100.0f ), idVec3( 620.0f, 620.0f, 620.0f ),
			ambLight, 0.10f, 0.10f, 0.12f, true );

		s_testScene.camOrigin = idVec3( -150.0f, 0.0f, 85.0f );
		s_testScene.camAxis = mat3_identity;
	} else if ( sceneIdx == 3 ) {
		idRenderModel *occluder = Q4M_MakeBoxModel( "_q4m_occ3",
			idVec3( -105.0f, -55.0f, 0.0f ), idVec3( -55.0f, 55.0f, 185.0f ),
			false, wallMat, 1.0f / 64.0f );
		idRenderModel *frontPillar = Q4M_MakeBoxModel( "_q4m_front3",
			idVec3( 110.0f, 25.0f, 0.0f ), idVec3( 150.0f, 70.0f, 155.0f ),
			false, wallMat, 1.0f / 64.0f );
		s_testScene.models.push_back( occluder );
		s_testScene.models.push_back( frontPillar );
		Q4M_AddEntity( world, occluder, 2, false );
		Q4M_AddEntity( world, frontPillar, 3, false );

		Q4M_AddPointLight( world, idVec3( -170.0f, 0.0f, 95.0f ), idVec3( 560.0f, 560.0f, 560.0f ),
			ptLight, 1.0f, 0.90f, 0.80f, false );
		Q4M_AddPointLight( world, idVec3( 45.0f, -120.0f, 105.0f ), idVec3( 460.0f, 460.0f, 460.0f ),
			ptLight, 0.45f, 0.72f, 1.0f, false );
		Q4M_AddPointLight( world, idVec3( 0.0f, 0.0f, 100.0f ), idVec3( 620.0f, 620.0f, 620.0f ),
			ambLight, 0.08f, 0.08f, 0.10f, true );

		s_testScene.camOrigin = idVec3( 15.0f, 0.0f, 85.0f );
		s_testScene.camAxis = mat3_identity;
	} else if ( sceneIdx == 4 ) {
		idRenderModel *corridor = Q4M_MakeBoxModel( "_q4m_corridor4",
			idVec3( -220.0f, -180.0f, 0.0f ), idVec3( 460.0f, 180.0f, 200.0f ),
			true, wallMat, 1.0f / 128.0f );
		s_testScene.models.push_back( corridor );
		Q4M_AddEntity( world, corridor, 1, true );

		Q4M_AddPointLight( world, idVec3( 120.0f, 0.0f, 100.0f ), idVec3( 760.0f, 420.0f, 260.0f ),
			ambLight, 0.16f, 0.16f, 0.18f, true );
		if ( fogMat != NULL ) {
			Q4M_AddPointLightAlpha( world, idVec3( 120.0f, 0.0f, 100.0f ), idVec3( 360.0f, 220.0f, 120.0f ),
				fogMat, 0.18f, 0.86f, 0.96f, 1200.0f, true );
		}
		if ( blendMat != NULL ) {
			Q4M_AddPointLightAlpha( world, idVec3( 20.0f, 125.0f, 115.0f ), idVec3( 130.0f, 120.0f, 95.0f ),
				blendMat, 1.0f, 0.45f, 0.10f, 1.0f, true );
		}

		s_testScene.camOrigin = idVec3( -175.0f, 0.0f, 90.0f );
		s_testScene.camAxis = mat3_identity;
	} else if ( sceneIdx == 5 ) {
		if ( mirrorMat != NULL ) {
			idRenderModel *mirrorQuad = Q4M_MakeQuadModel( "_q4m_mirror5",
				idVec3( 120.0f, 115.0f, 15.0f ), idVec3( 120.0f, -115.0f, 15.0f ),
				idVec3( 120.0f, -115.0f, 175.0f ), idVec3( 120.0f, 115.0f, 175.0f ),
				1.0f, 1.0f, mirrorMat );
			s_testScene.models.push_back( mirrorQuad );
			Q4M_AddEntity( world, mirrorQuad, 2, true );
		}
		idRenderModel *rearL = Q4M_MakeBoxModel( "_q4m_rearL5",
			idVec3( -195.0f, 50.0f, 0.0f ), idVec3( -165.0f, 95.0f, 155.0f ),
			false, blueMat, 1.0f / 64.0f );
		idRenderModel *rearR = Q4M_MakeBoxModel( "_q4m_rearR5",
			idVec3( -195.0f, -95.0f, 0.0f ), idVec3( -165.0f, -50.0f, 155.0f ),
			false, blueMat, 1.0f / 64.0f );
		idRenderModel *sideL = Q4M_MakeBoxModel( "_q4m_sideL5",
			idVec3( -25.0f, 125.0f, 0.0f ), idVec3( 10.0f, 165.0f, 155.0f ),
			false, wallMat, 1.0f / 64.0f );
		idRenderModel *sideR = Q4M_MakeBoxModel( "_q4m_sideR5",
			idVec3( -25.0f, -165.0f, 0.0f ), idVec3( 10.0f, -125.0f, 155.0f ),
			false, wallMat, 1.0f / 64.0f );
		idRenderModel *behindMirror = Q4M_MakeBoxModel( "_q4m_behind5",
			idVec3( 155.0f, -30.0f, 0.0f ), idVec3( 195.0f, 30.0f, 165.0f ),
			false, redMat, 1.0f / 64.0f );
		s_testScene.models.push_back( rearL );
		s_testScene.models.push_back( rearR );
		s_testScene.models.push_back( sideL );
		s_testScene.models.push_back( sideR );
		s_testScene.models.push_back( behindMirror );
		Q4M_AddEntity( world, rearL, 3, true );
		Q4M_AddEntity( world, rearR, 4, true );
		Q4M_AddEntity( world, sideL, 5, true );
		Q4M_AddEntity( world, sideR, 6, true );
		Q4M_AddEntity( world, behindMirror, 7, true );

		Q4M_AddPointLight( world, idVec3( -100.0f, 0.0f, 130.0f ), idVec3( 520.0f, 520.0f, 520.0f ),
			ptLight, 1.0f, 0.96f, 0.92f, true );
		Q4M_AddPointLight( world, idVec3( 0.0f, 0.0f, 100.0f ), idVec3( 620.0f, 620.0f, 620.0f ),
			ambLight, 0.14f, 0.14f, 0.16f, true );

		s_testScene.camOrigin = idVec3( -135.0f, 0.0f, 90.0f );
		s_testScene.camAxis = mat3_identity;
	} else if ( sceneIdx == 6 ) {
		idRenderModel *pillar = Q4M_MakeBoxModel( "_q4m_pillar6",
			idVec3( 40.0f, -38.0f, 0.0f ), idVec3( 88.0f, 38.0f, 165.0f ),
			false, wallMat, 1.0f / 64.0f );
		idRenderModel *decal = Q4M_MakeQuadModel( "_q4m_decal6",
			idVec3( 39.5f, 24.0f, 25.0f ), idVec3( 39.5f, -24.0f, 25.0f ),
			idVec3( 39.5f, -24.0f, 73.0f ), idVec3( 39.5f, 24.0f, 73.0f ),
			2.0f, 2.0f, decalMat );
		s_testScene.models.push_back( pillar );
		s_testScene.models.push_back( decal );
		Q4M_AddEntity( world, pillar, 2, false );
		Q4M_AddEntity( world, decal, 3, true );

		Q4M_AddPointLight( world, idVec3( -70.0f, -50.0f, 120.0f ), idVec3( 520.0f, 520.0f, 520.0f ),
			ptLight, 0.95f, 0.92f, 0.88f, false );
		Q4M_AddPointLight( world, idVec3( 0.0f, 0.0f, 100.0f ), idVec3( 620.0f, 620.0f, 620.0f ),
			ambLight, 0.10f, 0.10f, 0.12f, true );

		const idDecl *fxDecl = reinterpret_cast<const idDecl *>( declManager->FindEffect( "effects/q4m_particles.fx", false ) );
		if ( fxDecl != NULL ) {
			renderEffect_t re;
			std::memset( static_cast<void *>( &re ), 0, sizeof( re ) );
			re.declEffect = fxDecl;
			re.startTime = 0.0f;
			re.origin = idVec3( 32.0f, 0.0f, 82.0f );
			re.axis = mat3_identity;
			re.gravity = idVec3( 0.0f, 0.0f, -1.0f );
			re.endOrigin = idVec3( 32.0f, 100.0f, 122.0f );
			re.hasEndOrigin = true;
			re.attenuation = 1.0f;
			re.loop = true;
			re.shaderParms[ SHADERPARM_RED ] = 1.0f;
			re.shaderParms[ SHADERPARM_GREEN ] = 1.0f;
			re.shaderParms[ SHADERPARM_BLUE ] = 1.0f;
			re.shaderParms[ SHADERPARM_ALPHA ] = 1.0f;
			world->AddEffectDef( &re, 0 );
		}

		s_testScene.camOrigin = idVec3( -150.0f, 0.0f, 85.0f );
		s_testScene.camAxis = mat3_identity;
	} else if ( sceneIdx == 8 ) {
		const idMaterial *bgMat = chkWallMat != NULL ? chkWallMat : wallMat;
		idRenderModel *bgRoom = Q4M_MakeBoxModel( "_q4m_room8",
			idVec3( -220.0f, -220.0f, 0.0f ), idVec3( 220.0f, 220.0f, 200.0f ),
			true, bgMat, 1.0f / 64.0f );
		s_testScene.models.push_back( bgRoom );
		Q4M_AddEntity( world, bgRoom, 1, true );

		if ( hazeMat != NULL ) {
			idRenderModel *hazeQuad = Q4M_MakeQuadModel( "_q4m_haze8",
				idVec3( 60.0f, 145.0f, 30.0f ), idVec3( 60.0f, 75.0f, 30.0f ),
				idVec3( 60.0f, 75.0f, 150.0f ), idVec3( 60.0f, 145.0f, 150.0f ),
				1.0f, 1.0f, hazeMat );
			s_testScene.models.push_back( hazeQuad );
			Q4M_AddEntity( world, hazeQuad, 2, true );
		}
		if ( glassMat != NULL ) {
			idRenderModel *glassQuad = Q4M_MakeQuadModel( "_q4m_glass8",
				idVec3( 60.0f, 65.0f, 30.0f ), idVec3( 60.0f, 5.0f, 30.0f ),
				idVec3( 60.0f, 5.0f, 150.0f ), idVec3( 60.0f, 65.0f, 150.0f ),
				1.0f, 1.0f, glassMat );
			s_testScene.models.push_back( glassQuad );
			Q4M_AddEntity( world, glassQuad, 3, true );
		}
		if ( bumpyMat != NULL ) {
			idRenderModel *bumpyQuad = Q4M_MakeQuadModel( "_q4m_bumpy8",
				idVec3( 60.0f, -5.0f, 30.0f ), idVec3( 60.0f, -65.0f, 30.0f ),
				idVec3( 60.0f, -65.0f, 150.0f ), idVec3( 60.0f, -5.0f, 150.0f ),
				1.0f, 1.0f, bumpyMat );
			s_testScene.models.push_back( bumpyQuad );
			Q4M_AddEntity( world, bumpyQuad, 4, true );
		}
		if ( monoMat != NULL ) {
			idRenderModel *monoQuad = Q4M_MakeQuadModel( "_q4m_mono8",
				idVec3( 60.0f, -75.0f, 30.0f ), idVec3( 60.0f, -145.0f, 30.0f ),
				idVec3( 60.0f, -145.0f, 150.0f ), idVec3( 60.0f, -75.0f, 150.0f ),
				1.0f, 1.0f, monoMat );
			s_testScene.models.push_back( monoQuad );
			Q4M_AddEntity( world, monoQuad, 5, true );
		}

		Q4M_AddPointLight( world, idVec3( -60.0f, 0.0f, 120.0f ), idVec3( 540.0f, 540.0f, 540.0f ),
			ptLight, 1.0f, 0.96f, 0.92f, true );
		Q4M_AddPointLight( world, idVec3( 0.0f, 0.0f, 100.0f ), idVec3( 620.0f, 620.0f, 620.0f ),
			ambLight, 0.16f, 0.16f, 0.18f, true );

		s_testScene.camOrigin = idVec3( -145.0f, 0.0f, 90.0f );
		s_testScene.camAxis = mat3_identity;
	} else if ( sceneIdx == 9 ) {
		idRenderModel *room = Q4M_MakeBoxModel( "_q4m_room9",
			idVec3( -220.0f, -220.0f, 0.0f ), idVec3( 120.0f, 220.0f, 200.0f ),
			true, wallMat, 1.0f / 64.0f );
		s_testScene.models.push_back( room );
		const qhandle_t roomHandle = Q4M_AddEntity( world, room, 1, true );

		Q4M_ProjectWallDecal( world, roomHandle, 120.0f, 15.0f, 115.0f, 40.0f, 140.0f, decalSubVc );
		Q4M_ProjectWallDecal( world, roomHandle, 120.0f, -115.0f, -15.0f, 40.0f, 140.0f, decalAddVc );

		if ( dstAlphaMat != NULL ) {
			idRenderModel *qDstA = Q4M_MakeQuadModel( "_q4m_dsta9",
				idVec3( 118.0f, 155.0f, 8.0f ), idVec3( 118.0f, 122.0f, 8.0f ),
				idVec3( 118.0f, 122.0f, 36.0f ), idVec3( 118.0f, 155.0f, 36.0f ),
				1.0f, 1.0f, dstAlphaMat );
			s_testScene.models.push_back( qDstA );
			Q4M_AddEntity( world, qDstA, 2, true );
		}
		if ( srcColAddMat != NULL ) {
			idRenderModel *qSrcC = Q4M_MakeQuadModel( "_q4m_srcc9",
				idVec3( 118.0f, -122.0f, 8.0f ), idVec3( 118.0f, -155.0f, 8.0f ),
				idVec3( 118.0f, -155.0f, 36.0f ), idVec3( 118.0f, -122.0f, 36.0f ),
				1.0f, 1.0f, srcColAddMat );
			s_testScene.models.push_back( qSrcC );
			Q4M_AddEntity( world, qSrcC, 3, true );
		}
		if ( pmSkinBlendMat != NULL ) {
			idRenderModel *qPmSkin = Q4M_MakeQuadModel( "_q4m_pmskin9",
				idVec3( 118.0f, 16.0f, 8.0f ), idVec3( 118.0f, -16.0f, 8.0f ),
				idVec3( 118.0f, -16.0f, 36.0f ), idVec3( 118.0f, 16.0f, 36.0f ),
				1.0f, 1.0f, pmSkinBlendMat );
			s_testScene.models.push_back( qPmSkin );
			Q4M_AddEntity( world, qPmSkin, 4, true );
		}

		Q4M_AddPointLight( world, idVec3( -20.0f, 0.0f, 95.0f ), idVec3( 620.0f, 620.0f, 620.0f ),
			ambLight, 0.85f, 0.85f, 0.85f, true );

		s_testScene.camOrigin = idVec3( -110.0f, 0.0f, 90.0f );
		s_testScene.camAxis = mat3_identity;
	} else if ( sceneIdx == 10 ) {
		idRenderModel *room = Q4M_MakeBoxModel( "_q4m_room10",
			idVec3( -220.0f, -220.0f, 0.0f ), idVec3( 220.0f, 220.0f, 200.0f ),
			true, wallMat, 1.0f / 64.0f );
		idRenderModel *target = Q4M_MakeBoxModel( "_q4m_vis_target10",
			idVec3( 25.0f, -28.0f, 25.0f ), idVec3( 75.0f, 28.0f, 155.0f ),
			false, armorSeamsMat, 1.0f / 130.0f );
		idRenderModel *glowArmor = Q4M_MakeBoxModel( "_q4m_vis_glow10",
			idVec3( 25.0f, 60.0f, 25.0f ), idVec3( 75.0f, 116.0f, 155.0f ),
			false, armorBrightMat, 1.0f / 130.0f );
		idRenderModel *weapon = Q4M_MakeBoxModel( "models/weapons/mp_guns/w_test",
			idVec3( 25.0f, -116.0f, 95.0f ), idVec3( 75.0f, -60.0f, 155.0f ),
			false, weaponMat, 1.0f / 64.0f );
		idRenderModel *eyes = Q4M_MakeBoxModel( "_q4m_vis_eyes10",
			idVec3( 25.0f, -116.0f, 25.0f ), idVec3( 75.0f, -60.0f, 80.0f ),
			false, eyesMat, 1.0f / 64.0f );
		s_testScene.models.push_back( room );
		s_testScene.models.push_back( target );
		s_testScene.models.push_back( glowArmor );
		s_testScene.models.push_back( weapon );
		s_testScene.models.push_back( eyes );
		Q4M_AddEntity( world, room, 1, true );
		const idVec4 kZero( 0.0f, 0.0f, 0.0f, 0.0f );
		const bool outlineOnly = ( visMode == 1 );
		const bool rimlightOnly = ( visMode == 2 );
		Q4M_AddVisEntity( world, target, 2,
			( outlineOnly || rimlightOnly ) ? kZero : idVec4( 0.05f, 1.0f, 0.22f, 1.0f ),
			rimlightOnly ? idVec4( 0.05f, 1.0f, 0.22f, 1.0f ) : kZero,
			rimlightOnly ? kZero : idVec4( 0.10f, 0.95f, 0.25f, 1.0f ),
			rimlightOnly ? 0.0f : 4.0f, 0 );
		Q4M_AddVisEntity( world, glowArmor, 3,
			( outlineOnly || rimlightOnly ) ? kZero : idVec4( 0.04f, 0.55f, 1.0f, 1.0f ),
			rimlightOnly ? idVec4( 0.04f, 0.55f, 1.0f, 1.0f ) : kZero,
			rimlightOnly ? kZero : idVec4( 0.10f, 0.75f, 1.0f, 1.0f ),
			rimlightOnly ? 0.0f : 3.0f, rimlightOnly ? 0 : ( REF_OUTLINE_NODEPTH | REF_OUTLINE_THROUGH_WORLD ) );
		Q4M_AddVisEntity( world, weapon, 4,
			( outlineOnly || rimlightOnly ) ? kZero : idVec4( 1.0f, 0.05f, 0.05f, 1.0f ),
			rimlightOnly ? idVec4( 1.0f, 0.05f, 0.05f, 1.0f ) : kZero,
			kZero,
			0.0f, 0 );
		Q4M_AddVisEntity( world, eyes, 5,
			( outlineOnly || rimlightOnly ) ? kZero : idVec4( 1.0f, 0.05f, 0.05f, 1.0f ),
			rimlightOnly ? idVec4( 1.0f, 0.05f, 0.05f, 1.0f ) : kZero,
			kZero,
			0.0f, 0 );

		Q4M_AddPointLight( world, idVec3( -40.0f, 0.0f, 100.0f ), idVec3( 620.0f, 620.0f, 620.0f ),
			ambLight, 0.12f, 0.12f, 0.14f, true );

		s_testScene.camOrigin = idVec3( -130.0f, 0.0f, 90.0f );
		s_testScene.camAxis = mat3_identity;
	} else {
		idRenderWorld *skyWorld = renderSystem->AllocRenderWorld();
		if ( skyWorld != NULL ) {
			skyWorld->InitFromMap( NULL );
			s_testScene.skyWorld = skyWorld;
			idRenderModel *skyBox = Q4M_MakeBoxModel( "_q4m_portalsky_box7",
				idVec3( -400.0f, -400.0f, -400.0f ), idVec3( 400.0f, 400.0f, 400.0f ),
				true, skyMat, 1.0f / 400.0f );
			s_testScene.models.push_back( skyBox );
			Q4M_AddEntity( skyWorld, skyBox, 1, true );
			s_testScene.hasPortalSky = true;
		}

		std::memset( static_cast<void *>( &s_testScene.remoteView ), 0, sizeof( s_testScene.remoteView ) );
		s_testScene.remoteView.viewID = 0;
		s_testScene.remoteView.x = 0;
		s_testScene.remoteView.y = 0;
		s_testScene.remoteView.width = SCREEN_WIDTH;
		s_testScene.remoteView.height = SCREEN_HEIGHT;
		s_testScene.remoteView.fov_x = 90.0f;
		s_testScene.remoteView.fov_y = 90.0f;
		s_testScene.remoteView.vieworg = idVec3( 0.0f, -150.0f, 110.0f );
		s_testScene.remoteView.viewaxis = idAngles( 0.0f, 90.0f, 0.0f ).ToMat3();
		s_testScene.remoteView.shaderParms[ 0 ] = 1.0f;
		s_testScene.remoteView.shaderParms[ 1 ] = 1.0f;
		s_testScene.remoteView.shaderParms[ 2 ] = 1.0f;
		s_testScene.remoteView.shaderParms[ 3 ] = 1.0f;

		if ( remoteMat != NULL ) {
			idRenderModel *remoteQuad = Q4M_MakeQuadModel( "_q4m_remote7",
				idVec3( 120.0f, 130.0f, 25.0f ), idVec3( 120.0f, 25.0f, 25.0f ),
				idVec3( 120.0f, 25.0f, 125.0f ), idVec3( 120.0f, 130.0f, 125.0f ),
				1.0f, 1.0f, remoteMat );
			s_testScene.models.push_back( remoteQuad );
			Q4M_AddEntityEx( world, remoteQuad, 2, true, &s_testScene.remoteView );
		}
		if ( mirrorTex != NULL ) {
			idRenderModel *mirrorQuad = Q4M_MakeQuadModel( "_q4m_mirrortex7",
				idVec3( 120.0f, -25.0f, 25.0f ), idVec3( 120.0f, -130.0f, 25.0f ),
				idVec3( 120.0f, -130.0f, 125.0f ), idVec3( 120.0f, -25.0f, 125.0f ),
				1.0f, 1.0f, mirrorTex );
			s_testScene.models.push_back( mirrorQuad );
			Q4M_AddEntity( world, mirrorQuad, 3, true );
		}
		if ( curPass1 != NULL ) {
			idRenderModel *pass1Quad = Q4M_MakeQuadModel( "_q4m_curren_p1_7",
				idVec3( 85.0f, 32.0f, 75.0f ), idVec3( 85.0f, -32.0f, 75.0f ),
				idVec3( 85.0f, -32.0f, 125.0f ), idVec3( 85.0f, 32.0f, 125.0f ),
				1.0f, 1.0f, curPass1 );
			s_testScene.models.push_back( pass1Quad );
			Q4M_AddEntity( world, pass1Quad, 7, true );
		}
		if ( curRenMat != NULL ) {
			idRenderModel *curQuad = Q4M_MakeQuadModel( "_q4m_curren7",
				idVec3( 55.0f, 35.0f, 15.0f ), idVec3( 55.0f, -35.0f, 15.0f ),
				idVec3( 55.0f, -35.0f, 75.0f ), idVec3( 55.0f, 35.0f, 75.0f ),
				1.0f, 1.0f, curRenMat );
			s_testScene.models.push_back( curQuad );
			Q4M_AddEntity( world, curQuad, 4, true );
		}
		if ( portalSky != NULL ) {
			idRenderModel *skyWin = Q4M_MakeQuadModel( "_q4m_skywin7",
				idVec3( 219.0f, 140.0f, 135.0f ), idVec3( 219.0f, -140.0f, 135.0f ),
				idVec3( 219.0f, -140.0f, 195.0f ), idVec3( 219.0f, 140.0f, 195.0f ),
				1.0f, 1.0f, portalSky );
			s_testScene.models.push_back( skyWin );
			Q4M_AddEntity( world, skyWin, 5, true );
		}
		idRenderModel *beacon = Q4M_MakeBoxModel( "_q4m_beacon7",
			idVec3( -30.0f, 145.0f, 20.0f ), idVec3( 30.0f, 195.0f, 140.0f ),
			false, blueMat, 1.0f / 64.0f );
		s_testScene.models.push_back( beacon );
		Q4M_AddEntity( world, beacon, 6, true );

		Q4M_AddPointLight( world, idVec3( -60.0f, 0.0f, 120.0f ), idVec3( 540.0f, 540.0f, 540.0f ),
			ptLight, 1.0f, 0.95f, 0.90f, true );
		Q4M_AddPointLight( world, idVec3( 0.0f, 0.0f, 100.0f ), idVec3( 620.0f, 620.0f, 620.0f ),
			ambLight, 0.14f, 0.14f, 0.16f, true );

		s_testScene.camOrigin = idVec3( -145.0f, 0.0f, 90.0f );
		s_testScene.camAxis = mat3_identity;
	}

	return true;
}

static idRenderTexture *Q4M_TestTarget( int width, int height, int samples ) {
	idImageOpts opts;
	opts.textureType = TT_2D;
	opts.format = FMT_RGBA8;
	opts.width = width;
	opts.height = height;
	opts.numLevels = 1;
	opts.numMSAASamples = samples;
	opts.isPersistant = true;
	idImage *color = tr.CreateImage( samples > 1 ? "_testMSColor" : "_testColor", &opts, TF_LINEAR );
	opts.format = FMT_DEPTH_STENCIL;
	idImage *depth = tr.CreateImage( samples > 1 ? "_testMSDepth" : "_testDepth", &opts, TF_NEAREST );
	return tr.CreateRenderTexture( color, depth );
}

static void Q4M_TestScene_f( const idCmdArgs &args ) {
	int sceneIdx = 0;
	if ( args.Argc() > 1 ) {
		sceneIdx = std::atoi( args.Argv( 1 ) );
	}
	if ( sceneIdx < 0 || sceneIdx > 10 ) {
		common->Warning( "q4mTestScene: scene index must be 0..10 (got %d)", sceneIdx );
		return;
	}
	const char *outFile = ( args.Argc() > 2 && args.Argv( 2 )[ 0 ] != '\0' ) ? args.Argv( 2 ) : NULL;
	const bool cropped = ( args.Argc() > 3 && idStr::Icmp( args.Argv( 3 ), "crop" ) == 0 );
	int visMode = 0;
	if ( args.Argc() > 3 ) {
		if ( idStr::Icmp( args.Argv( 3 ), "outline" ) == 0 ) {
			visMode = 1;
		} else if ( idStr::Icmp( args.Argv( 3 ), "rimlight" ) == 0 ) {
			visMode = 2;
		}
	}

	if ( s_testScene.world == NULL || s_testScene.activeScene != sceneIdx ) {
		if ( !Q4M_BuildTestScene( sceneIdx, visMode ) ) {
			return;
		}
	}

	const int w = glConfig.vidWidth > 0 ? glConfig.vidWidth : 1280;
	const int h = glConfig.vidHeight > 0 ? glConfig.vidHeight : 720;
	const float aspect = static_cast<float>( w ) / static_cast<float>( h );

	renderView_t rv;
	std::memset( static_cast<void *>( &rv ), 0, sizeof( rv ) );
	rv.viewID = 0;
	rv.x = cropped ? 80 : 0;
	rv.y = cropped ? 60 : 0;
	rv.width = cropped ? ( SCREEN_WIDTH - 160 ) : SCREEN_WIDTH;
	rv.height = cropped ? ( SCREEN_HEIGHT - 120 ) : SCREEN_HEIGHT;
	rv.fov_x = 90.0f;
	rv.fov_y = 2.0f * RAD2DEG( std::atan( std::tan( DEG2RAD( rv.fov_x * 0.5f ) ) / aspect ) );
	rv.vieworg = s_testScene.camOrigin;
	rv.viewaxis = s_testScene.camAxis;
	rv.shaderParms[ 0 ] = 1.0f;
	rv.shaderParms[ 1 ] = 1.0f;
	rv.shaderParms[ 2 ] = 1.0f;
	rv.shaderParms[ 3 ] = 1.0f;

	for ( int f = 0; f < 3; ++f ) {
		rv.time = ( f + 1 ) * 100;
		s_testScene.remoteView.time = rv.time;
		tr.BeginFrame( w, h );
		renderPresentationState_t state;
		tr.GetPresentationState( state );
		idRenderTexture *scene = NULL;
		idRenderTexture *resolved = NULL;
		if ( state.sceneWidth < w || state.sceneHeight < h ) {
			const int samples = Q4M_Backend_GetSamples();
			scene = Q4M_TestTarget( state.sceneWidth, state.sceneHeight, samples );
			resolved = samples > 1 ? Q4M_TestTarget( state.sceneWidth, state.sceneHeight, 1 ) : scene;
			tr.BindRenderTexture( scene, scene );
		}
		if ( sceneIdx == 7 && f == 0 ) {
			Q4M_ExerciseMultiAttachmentRT();
		}
		if ( sceneIdx == 8 && f == 0 && !scene ) {
			Q4M_ExercisePak0AndScale( w, h );
		}
		tr.ClearRenderTarget( true, true, 1.0f, 0.0f, 0.0f, 0.0f, 1.0f );
		if ( s_testScene.hasPortalSky && s_testScene.skyWorld != NULL ) {
			renderView_t skyRv = rv;
			skyRv.vieworg.Zero();
			s_testScene.skyWorld->RenderScene( &skyRv, RF_PORTAL_SKY );
		}
		s_testScene.world->RenderScene( &rv );
		if ( scene ) {
			tr.BindRenderTexture( NULL, NULL );
			if ( resolved != scene ) tr.ResolveMSAA( scene, resolved, true );
			if ( !tr.PresentScaledScene( resolved ) ) common->Error( "Scaled test scene rejected" );
		}
		tr.EndFrame( NULL, NULL );
		if ( resolved != scene ) tr.DestroyRenderTexture( resolved );
		if ( scene ) tr.DestroyRenderTexture( scene );
	}

	if ( outFile != NULL ) {
		idList<byte> rgba;
		rgba.SetNum( w * h * 4 );
		std::memset( rgba.Ptr(), 0, static_cast<size_t>( w ) * static_cast<size_t>( h ) * 4u );
		if ( Q4M_CmdList_ReadPixels( 0, 0, w, h, rgba.Ptr(), 4 ) ) {
			R_WritePNG( outFile, rgba.Ptr(), w, h, 4, true );
		}
	}

	Q4M_ShutdownTestScene();
}

void Q4M_RegisterTestSceneCommand( void ) {
	static bool registered = false;
	if ( !registered && cmdSystem != NULL ) {
		cmdSystem->AddCommand( "q4mTestScene", Q4M_TestScene_f, CMD_FL_RENDERER | CMD_FL_CHEAT,
			"render synthetic 3D test scene 0..10 with optional PNG capture" );
		registered = true;
	}
}

#endif
