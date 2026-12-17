// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#ifdef OPENQ4_RENDERER_MTL_MODULE

#include "../../idlib/precompiled.h"

#include "../tr_local.h"
#include "../GLStateCache.h"
#include "../GLDebugScope.h"
#include "../ShadowMapArb2Parity.h"
#include "../ModernGLShaderLibrary.h"
#include "../RendererUpload.h"
#include "../ModernGLExecutor.h"
#include "../ModernLightImageAtlas.h"
#include "../RenderGraphResources.h"
#include "../SavePreviewCapture.h"
#include "q4m_backend.h"

#include <cstring>

idRenderTexture::idRenderTexture( idImage *colorImage, idImage *depthImage ) {
	if ( colorImage != NULL ) {
		colorImages.Append( colorImage );
	}
	this->depthImage = depthImage;
	deviceHandle = 0;
	deviceHandleGeneration = -1;
	validatedCubeFaces = 0;
	cachedDepthHandle = 0;
	cachedDepthGeneration = 0;
}

idRenderTexture::~idRenderTexture() {
	if ( Q4M_CmdList_ActiveRenderTexture() == this ) {
		Q4M_CmdList_SetRenderTarget( NULL, 0 );
	}
	ReleaseDeviceHandle();
}

bool idRenderTexture::Resize( int width, int height ) {
	if ( width <= 0 || height <= 0 || ( colorImages.Num() == 0 && depthImage == NULL ) ) {
		return false;
	}
	for ( int i = 0; i < colorImages.Num(); ++i ) {
		if ( colorImages[ i ] == NULL
				|| ( width != height && colorImages[ i ]->GetOpts().textureType == TT_CUBIC ) ) {
			return false;
		}
	}
	if ( depthImage != NULL && width != height && depthImage->GetOpts().textureType == TT_CUBIC ) {
		return false;
	}
	if ( Q4M_CmdList_ActiveRenderTexture() == this && Q4M_CmdList_IsFrameOpen() ) {
		Q4M_CmdList_SetRenderTarget( NULL, 0 );
	}
	for ( int i = 0; i < colorImages.Num(); ++i ) {
		colorImages[ i ]->Resize( width, height );
	}
	if ( depthImage != NULL ) {
		depthImage->Resize( width, height );
	}
	ReleaseDeviceHandle();
	return EnsureDeviceHandle();
}

bool idRenderTexture::EnsureDeviceHandle( void ) {
	if ( HasCurrentDeviceHandle() && !NeedsAttachmentRefresh() ) {
		return true;
	}
	ReleaseDeviceHandle();
	return InitRenderTexture();
}

bool idRenderTexture::MakeCurrent( void ) {
	if ( !EnsureDeviceHandle() ) {
		return false;
	}
	if ( Q4M_CmdList_IsFrameOpen() ) {
		Q4M_CmdList_SetRenderTarget( this, 0 );
	}
	return true;
}

bool idRenderTexture::MakeCurrent( int cubeFace ) {
	if ( cubeFace < 0 || cubeFace >= 6 || !EnsureDeviceHandle() ) {
		return false;
	}
	if ( Q4M_CmdList_IsFrameOpen() ) {
		Q4M_CmdList_SetRenderTarget( this, cubeFace );
	}
	return true;
}

void idRenderTexture::BindNull( void ) {
	if ( Q4M_CmdList_IsFrameOpen() ) {
		Q4M_CmdList_SetRenderTarget( NULL, 0 );
	}
}

unsigned int idRenderTexture::GetDeviceHandle( void ) {
	return EnsureDeviceHandle() ? deviceHandle : 0;
}

void idRenderTexture::SetDebugLabel( const char *label ) {
	debugLabel = label != NULL ? label : "";
	ApplyDebugLabel();
}

void idRenderTexture::AddRenderImage( idImage *image ) {
	if ( image != NULL ) {
		colorImages.Append( image );
		ReleaseDeviceHandle();
	}
}

bool idRenderTexture::InitRenderTexture( void ) {
	if ( ( colorImages.Num() == 0 && depthImage == NULL )
			|| colorImages.Num() > static_cast<int>( Q4M_MAX_COLOR_ATTACHMENTS ) ) {
		knownIncomplete = true;
		incompleteGeneration = tr.glContextGeneration;
		return false;
	}
	int expectedW = 0;
	int expectedH = 0;
	for ( int i = 0; i < colorImages.Num(); ++i ) {
		idImage *img = colorImages[ i ];
		if ( img == NULL ) {
			knownIncomplete = true;
			incompleteGeneration = tr.glContextGeneration;
			return false;
		}
		if ( !img->IsLoaded() ) {
			img->AllocImage( img->GetOpts(), img->GetFilter(), img->GetRepeat() );
		}
		if ( !img->IsLoaded() || !Q4M_Image_IsAllocated( img->GetDeviceHandle() ) ) {
			knownIncomplete = true;
			incompleteGeneration = tr.glContextGeneration;
			return false;
		}
		const int w = img->GetUploadWidth();
		const int h = img->GetUploadHeight();
		if ( w <= 0 || h <= 0 ) {
			knownIncomplete = true;
			incompleteGeneration = tr.glContextGeneration;
			return false;
		}
		if ( expectedW == 0 ) {
			expectedW = w;
			expectedH = h;
		} else if ( w != expectedW || h != expectedH ) {
			knownIncomplete = true;
			incompleteGeneration = tr.glContextGeneration;
			return false;
		}
	}
	if ( depthImage != NULL ) {
		if ( !depthImage->IsLoaded() ) {
			depthImage->AllocImage( depthImage->GetOpts(), depthImage->GetFilter(), depthImage->GetRepeat() );
		}
		if ( !depthImage->IsLoaded() || !Q4M_Image_IsAllocated( depthImage->GetDeviceHandle() ) ) {
			knownIncomplete = true;
			incompleteGeneration = tr.glContextGeneration;
			return false;
		}
		const int dw = depthImage->GetUploadWidth();
		const int dh = depthImage->GetUploadHeight();
		if ( dw <= 0 || dh <= 0 || ( expectedW > 0 && ( dw != expectedW || dh != expectedH ) ) ) {
			knownIncomplete = true;
			incompleteGeneration = tr.glContextGeneration;
			return false;
		}
	}
	idImage *primary = colorImages.Num() > 0 ? colorImages[ 0 ] : depthImage;
	deviceHandle = primary->GetDeviceHandle() + 1;
	deviceHandleGeneration = tr.glContextGeneration;
	knownIncomplete = false;
	incompleteGeneration = -1;
	CaptureAttachmentHandles();
	ApplyDebugLabel();
	return true;
}

bool idRenderTexture::HasCurrentDeviceHandle( void ) const {
	return deviceHandle != 0 && deviceHandleGeneration == tr.glContextGeneration;
}

void idRenderTexture::ReleaseDeviceHandle( void ) {
	deviceHandle = 0;
	deviceHandleGeneration = -1;
	validatedCubeFaces = 0;
	cachedColorHandles.Clear();
	cachedColorGenerations.Clear();
	cachedDepthHandle = 0;
	cachedDepthGeneration = 0;
}

bool idRenderTexture::FailFramebuffer( unsigned int status, const char *operation ) {
	ReportFramebufferFailure( status, operation );
	knownIncomplete = true;
	incompleteGeneration = tr.glContextGeneration;
	ReleaseDeviceHandle();
	return false;
}

void idRenderTexture::ReportFramebufferFailure( unsigned int status, const char *operation ) const {
	common->Warning( "q4m render target '%s' failed during %s (status %u)",
			debugLabel.Length() > 0 ? debugLabel.c_str() : "<unnamed>",
			operation != NULL ? operation : "validation", status );
}

bool idRenderTexture::NeedsAttachmentRefresh( void ) const {
	if ( cachedColorHandles.Num() != colorImages.Num()
			|| cachedColorGenerations.Num() != colorImages.Num() ) {
		return true;
	}
	for ( int i = 0; i < colorImages.Num(); ++i ) {
		if ( colorImages[ i ] == NULL
				|| cachedColorHandles[ i ] != colorImages[ i ]->GetDeviceHandle()
				|| cachedColorGenerations[ i ] != colorImages[ i ]->GetStorageGeneration() ) {
			return true;
		}
	}
	const unsigned int depthHandle = depthImage != NULL ? depthImage->GetDeviceHandle() : 0;
	const uint64_t depthGeneration = depthImage != NULL ? depthImage->GetStorageGeneration() : 0;
	return cachedDepthHandle != depthHandle || cachedDepthGeneration != depthGeneration;
}

void idRenderTexture::CaptureAttachmentHandles( void ) {
	cachedColorHandles.SetNum( colorImages.Num() );
	cachedColorGenerations.SetNum( colorImages.Num() );
	for ( int i = 0; i < colorImages.Num(); ++i ) {
		cachedColorHandles[ i ] = colorImages[ i ] != NULL ? colorImages[ i ]->GetDeviceHandle() : 0;
		cachedColorGenerations[ i ] = colorImages[ i ] != NULL ? colorImages[ i ]->GetStorageGeneration() : 0;
	}
	cachedDepthHandle = depthImage != NULL ? depthImage->GetDeviceHandle() : 0;
	cachedDepthGeneration = depthImage != NULL ? depthImage->GetStorageGeneration() : 0;
}

void idRenderTexture::ApplyDebugLabel( void ) const {
}

void RB_LogComment( const char *comment, ... ) {
	(void)comment;
}

void GL_State( int stateBits ) {
	Q4M_DebugGL_State( stateBits );
}

void GL_Cull( int cullType ) {
	Q4M_DebugGL_Cull( cullType );
}

void GL_SelectTexture( int unit ) {
	(void)unit;
}

void GL_SelectTextureNoClient( int unit ) {
	(void)unit;
}

void GL_TexEnv( int env ) {
	(void)env;
}

void GL_ClearStateDelta( void ) {
}

void RB_GetShaderTextureMatrix( const float *shaderRegisters, const textureStage_t *texture, float matrix[16] ) {
	matrix[0] = shaderRegisters[ texture->matrix[0][0] ];
	matrix[4] = shaderRegisters[ texture->matrix[0][1] ];
	matrix[8] = 0;
	matrix[12] = shaderRegisters[ texture->matrix[0][2] ];
	if ( matrix[12] < -40 || matrix[12] > 40 ) {
		matrix[12] -= (int)matrix[12];
	}
	matrix[1] = shaderRegisters[ texture->matrix[1][0] ];
	matrix[5] = shaderRegisters[ texture->matrix[1][1] ];
	matrix[9] = 0;
	matrix[13] = shaderRegisters[ texture->matrix[1][2] ];
	if ( matrix[13] < -40 || matrix[13] > 40 ) {
		matrix[13] -= (int)matrix[13];
	}
	matrix[2] = 0;
	matrix[6] = 0;
	matrix[10] = 1;
	matrix[14] = 0;
	matrix[3] = 0;
	matrix[7] = 0;
	matrix[11] = 0;
	matrix[15] = 1;
}

void RB_BakeTextureMatrixIntoTexgen( idPlane lightProject[3], const float textureMatrix[16] ) {
	float genMatrix[16];
	float final[16];

	genMatrix[0]  = lightProject[0][0];
	genMatrix[4]  = lightProject[0][1];
	genMatrix[8]  = lightProject[0][2];
	genMatrix[12] = lightProject[0][3];

	genMatrix[1]  = lightProject[1][0];
	genMatrix[5]  = lightProject[1][1];
	genMatrix[9]  = lightProject[1][2];
	genMatrix[13] = lightProject[1][3];

	genMatrix[2]  = 0.0f;
	genMatrix[6]  = 0.0f;
	genMatrix[10] = 0.0f;
	genMatrix[14] = 0.0f;

	genMatrix[3]  = lightProject[2][0];
	genMatrix[7]  = lightProject[2][1];
	genMatrix[11] = lightProject[2][2];
	genMatrix[15] = lightProject[2][3];

	myGlMultMatrix( genMatrix, textureMatrix, final );

	lightProject[0][0] = final[0];
	lightProject[0][1] = final[4];
	lightProject[0][2] = final[8];
	lightProject[0][3] = final[12];

	lightProject[1][0] = final[1];
	lightProject[1][1] = final[5];
	lightProject[1][2] = final[9];
	lightProject[1][3] = final[13];
}

static bool Q4M_SoftParticleBlendSupported( int drawStateBits ) {
	const int blendBits = drawStateBits & ( GLS_SRCBLEND_BITS | GLS_DSTBLEND_BITS );
	return blendBits == ( GLS_SRCBLEND_SRC_ALPHA | GLS_DSTBLEND_ONE_MINUS_SRC_ALPHA )
		|| blendBits == ( GLS_SRCBLEND_ONE | GLS_DSTBLEND_ONE );
}

bool Q4M_SoftParticleStageSupported( const drawSurf_t *surf, const shaderStage_t *pStage ) {
	if ( !R_SoftParticlesEnabled() || surf == NULL || pStage == NULL || surf->geo == NULL ) {
		return false;
	}
	if ( ( surf->dsFlags & DSF_BSE_EFFECT ) == 0 || ( surf->geo->surfaceFlags & STF_SOFT_PARTICLE_CANDIDATE ) == 0 ) {
		return false;
	}
	if ( surf->space == NULL || surf->space->weaponDepthHack || surf->space->modelDepthHack != 0.0f ) {
		return false;
	}
	if ( R_TriHasPrimBatchMesh( surf->geo ) || pStage->newStage != NULL ) {
		return false;
	}
	if ( pStage->lighting != SL_AMBIENT || pStage->hasAlphaTest ) {
		return false;
	}
	if ( pStage->texture.image == NULL && pStage->texture.cinematic == NULL ) {
		return false;
	}
	if ( pStage->texture.texgen != TG_EXPLICIT && pStage->texture.texgen != TG_POT_CORRECTION ) {
		return false;
	}
	if ( !Q4M_SoftParticleBlendSupported( pStage->drawStateBits ) ) {
		return false;
	}
	const idMaterial *shader = surf->material;
	return shader != NULL && shader->GetSort() >= static_cast<float>( SS_FAR )
		&& shader->GetSort() < static_cast<float>( SS_POST_PROCESS );
}

static bool Q4M_SoftParticleStageVisible( const shaderStage_t *pStage, const float *regs ) {
	if ( regs != NULL && regs[ pStage->conditionRegister ] == 0.0f ) {
		return false;
	}
	const int blendBits = pStage->drawStateBits & ( GLS_SRCBLEND_BITS | GLS_DSTBLEND_BITS );
	if ( regs != NULL ) {
		const float r = regs[ pStage->color.registers[ 0 ] ];
		const float g = regs[ pStage->color.registers[ 1 ] ];
		const float b = regs[ pStage->color.registers[ 2 ] ];
		const float a = regs[ pStage->color.registers[ 3 ] ];
		if ( blendBits == ( GLS_SRCBLEND_ONE | GLS_DSTBLEND_ONE ) && r <= 0.0f && g <= 0.0f && b <= 0.0f ) {
			return false;
		}
		if ( blendBits == ( GLS_SRCBLEND_SRC_ALPHA | GLS_DSTBLEND_ONE_MINUS_SRC_ALPHA ) && a <= 0.0f ) {
			return false;
		}
	}
	return true;
}

bool RB_DrawSurfHasSoftParticleStage( const drawSurf_t *surf ) {
	if ( !R_SoftParticlesEnabled() || surf == NULL || surf->material == NULL || surf->geo == NULL ) {
		return false;
	}
	const idMaterial *shader = surf->material;
	if ( !shader->HasAmbient() ) {
		return false;
	}
	for ( int stage = 0; stage < shader->GetNumStages(); ++stage ) {
		const shaderStage_t *pStage = shader->GetStage( stage );
		if ( Q4M_SoftParticleStageSupported( surf, pStage )
				&& Q4M_SoftParticleStageVisible( pStage, surf->shaderRegisters ) ) {
			return true;
		}
	}
	return false;
}

bool RB_ShadowMapBuildArb2ParityState( const viewLight_t *vLight, const viewDef_t *viewDef, int shadowMapSize, shadowMapArb2ParityState_t &state ) {
	(void)vLight; (void)viewDef; (void)shadowMapSize;
	memset( static_cast<void *>( &state ), 0, sizeof( state ) );
	return false;
}

bool RB_ShadowMapEstimateArb2CacheOwnership( const viewLight_t *vLight, const viewDef_t *viewDef, shadowMapArb2CacheEstimate_t &estimate ) {
	(void)vLight; (void)viewDef;
	memset( &estimate, 0, sizeof( estimate ) );
	return false;
}

bool RB_ShadowMapProjectedAtlasSlotForLight( const viewLight_t *vLight, const viewDef_t *viewDef, shadowMapArb2AtlasSlot_t &slot ) {
	(void)vLight; (void)viewDef;
	memset( &slot, 0, sizeof( slot ) );
	return false;
}

bool RB_ShadowMapProjectedAtlasSlotMarkUsed( int lightDefIndex, int signature, std::uint64_t storageGeneration, int cellX, int cellY, int cellSpan ) {
	(void)lightDefIndex; (void)signature; (void)storageGeneration; (void)cellX; (void)cellY; (void)cellSpan;
	return false;
}

bool RB_ShadowMapPointCubeForLight( const viewLight_t *vLight, const viewDef_t *viewDef, shadowMapArb2PointCube_t &cube ) {
	(void)vLight; (void)viewDef;
	memset( &cube, 0, sizeof( cube ) );
	return false;
}

void RB_ShadowMapPointCubeMarkUsed( int lightDefIndex ) {
	(void)lightDefIndex;
}

void RB_ModernShadowMapBatchBegin( const viewDef_t * ) {}
void RB_ModernShadowMapBatchEnd() {}
bool RB_ModernShadowMapsBegin( const viewDef_t *, int, int, int, int ) { return false; }
bool RB_ModernShadowMapRender( const viewDef_t *, struct modernShadowLightDescriptor_s & ) { return false; }
bool RB_ModernShadowMapBindings( rendererShadowTextureBindings_t & ) { return false; }
void RB_ModernShadowMapsShutdown( void ) {}
bool RB_ShadowMapArb2ReceiverFallbackSelfTest( void ) { return true; }
bool RB_ShadowMapResourcesKnownGood( bool pointLight ) { (void)pointLight; return false; }
bool RB_ShadowMapPointPoolHasRoom( void ) { return false; }
void RB_ShutdownShadowMapResources( void ) {}
void RB_ShutdownScenePostProcess( void ) {}
void RB_ApplyColorMappingsToBackBuffer( void ) {
	Q4M_CmdList_LatchColorMapping();
}
bool RB_UnderwaterViewAvailable( void ) { return false; }
bool RB_DepthOfFieldAvailable( void ) { return false; }
void RB_ShowImages( void ) {}
void RB_ResetARB2InteractionHandoffBreadcrumb( void ) {}
void RB_ResetAppleGL21RouteCounters( void ) {}
void RB_ReportAppleGL21RouteCounters( void ) {}

void RB_CountStencilBuffer( void ) {}
void RB_ScanStencilBuffer( void ) {}
void RB_ShowIntensity( void ) {}
void RB_ShowDepthBuffer( void ) {}
static float Q4M_CalcFovForAspect( float fovX, float width, float height ) {
	const float clampedFovX = idMath::ClampFloat( 0.75f, 179.0f, fovX );
	const float safeWidth = Max( width, 1.0f );
	const float safeHeight = Max( height, 1.0f );
	const float x = safeWidth / idMath::Tan( DEG2RAD( clampedFovX ) * 0.5f );
	return RAD2DEG( idMath::ATan( safeHeight / Max( x, idMath::FLOAT_EPSILON ) ) ) * 2.0f;
}

void R_GetDepthHackProjectionMatrix( const viewDef_t *viewDef, bool weaponDepthHack, float modelDepthHack, float matrix[16] ) {
	if ( viewDef == NULL ) {
		memset( matrix, 0, sizeof( float ) * 16 );
		return;
	}
	memcpy( matrix, viewDef->projectionMatrix, sizeof( float ) * 16 );
	if ( modelDepthHack != 0.0f ) {
		matrix[ 14 ] -= modelDepthHack;
		return;
	}
	if ( !weaponDepthHack ) {
		return;
	}
	const float weaponFovOverride = cl_gunfov.GetFloat();
	if ( weaponFovOverride > 0.0f && !viewDef->renderView.asymmetricFov ) {
		const float viewportWidth = static_cast<float>( Max( 1, viewDef->viewport.x2 - viewDef->viewport.x1 + 1 ) );
		const float viewportHeight = static_cast<float>( Max( 1, viewDef->viewport.y2 - viewDef->viewport.y1 + 1 ) );
		float weaponFovX = idMath::ClampFloat( 30.0f, 160.0f, weaponFovOverride );
		float weaponFovY = 0.0f;
		if ( cl_gunfov_adjust.GetBool() ) {
			weaponFovY = Q4M_CalcFovForAspect( weaponFovX, 4.0f, 3.0f );
			weaponFovX = Q4M_CalcFovForAspect( weaponFovY, viewportHeight, viewportWidth );
		} else {
			weaponFovY = Q4M_CalcFovForAspect( weaponFovX, viewportWidth, viewportHeight );
		}
		weaponFovX = idMath::ClampFloat( 1.0f, 179.0f, weaponFovX );
		weaponFovY = idMath::ClampFloat( 1.0f, 179.0f, weaponFovY );
		matrix[ 0 ] = 1.0f / idMath::Tan( DEG2RAD( weaponFovX ) * 0.5f );
		matrix[ 5 ] = 1.0f / idMath::Tan( DEG2RAD( weaponFovY ) * 0.5f );
	}
	matrix[ 14 ] *= 0.25f;
}

void RB_EnterWeaponDepthHack( void ) {
	glDepthRange( 0.0f, 0.5f );
	if ( backEnd.viewDef == NULL ) {
		return;
	}
	float matrix[ 16 ];
	R_GetDepthHackProjectionMatrix( backEnd.viewDef, true, 0.0f, matrix );
	glMatrixMode( GL_PROJECTION );
	glLoadMatrixf( matrix );
	glMatrixMode( GL_MODELVIEW );
}

void RB_EnterModelDepthHack( float depth ) {
	glDepthRange( 0.0f, 1.0f );
	if ( backEnd.viewDef == NULL ) {
		return;
	}
	float matrix[ 16 ];
	R_GetDepthHackProjectionMatrix( backEnd.viewDef, false, depth, matrix );
	glMatrixMode( GL_PROJECTION );
	glLoadMatrixf( matrix );
	glMatrixMode( GL_MODELVIEW );
}

void RB_LeaveDepthHack( void ) {
	glDepthRange( 0.0f, 1.0f );
	if ( backEnd.viewDef == NULL ) {
		return;
	}
	glMatrixMode( GL_PROJECTION );
	glLoadMatrixf( backEnd.viewDef->projectionMatrix );
	glMatrixMode( GL_MODELVIEW );
}

void RB_RenderDrawSurfListWithFunction( drawSurf_t **drawSurfs, int numDrawSurfs, void ( *triFunc_ )( const drawSurf_t * ) ) {
	if ( drawSurfs == NULL || numDrawSurfs <= 0 || triFunc_ == NULL || backEnd.viewDef == NULL ) {
		return;
	}
	backEnd.currentSpace = NULL;
	for ( int i = 0; i < numDrawSurfs; ++i ) {
		const drawSurf_t *drawSurf = drawSurfs[ i ];
		if ( drawSurf == NULL || drawSurf->space == NULL ) {
			continue;
		}
		if ( drawSurf->space != backEnd.currentSpace ) {
			glLoadMatrixf( drawSurf->space->modelViewMatrix );
		}
		if ( drawSurf->space->weaponDepthHack ) {
			RB_EnterWeaponDepthHack();
		}
		if ( drawSurf->space->modelDepthHack != 0.0f ) {
			RB_EnterModelDepthHack( drawSurf->space->modelDepthHack );
		}
		if ( r_useScissor.GetBool() && !backEnd.currentScissor.Equals( drawSurf->scissorRect ) ) {
			backEnd.currentScissor = drawSurf->scissorRect;
			glScissor( backEnd.viewDef->viewport.x1 + backEnd.currentScissor.x1,
				backEnd.viewDef->viewport.y1 + backEnd.currentScissor.y1,
				backEnd.currentScissor.x2 + 1 - backEnd.currentScissor.x1,
				backEnd.currentScissor.y2 + 1 - backEnd.currentScissor.y1 );
		}
		triFunc_( drawSurf );
		if ( drawSurf->space->weaponDepthHack || drawSurf->space->modelDepthHack != 0.0f ) {
			RB_LeaveDepthHack();
		}
		backEnd.currentSpace = drawSurf->space;
	}
}

void RB_DrawElementsWithCounters( const srfTriangles_t *tri ) {
	if ( tri == NULL || tri->numIndexes <= 0 ) {
		return;
	}
	const glIndex_t *indexes = tri->indexes;
	if ( indexes == NULL && tri->indexCache != NULL ) {
		indexes = static_cast<const glIndex_t *>( vertexCache.Position( tri->indexCache ) );
	}
	if ( indexes == NULL ) {
		return;
	}
	backEnd.pc.c_drawElements++;
	backEnd.pc.c_drawIndexes += tri->numIndexes;
	backEnd.pc.c_drawVertexes += tri->numVerts;
	glDrawElements( GL_TRIANGLES, tri->numIndexes, sizeof( glIndex_t ) == 4 ? GL_UNSIGNED_INT : GL_UNSIGNED_SHORT, indexes );
}

void RB_DrawElementsImmediate( const srfTriangles_t *tri ) {
	if ( tri == NULL || tri->verts == NULL || tri->indexes == NULL || tri->numIndexes <= 0 ) {
		return;
	}
	glBegin( GL_TRIANGLES );
	for ( int i = 0; i < tri->numIndexes; ++i ) {
		const idDrawVert &v = tri->verts[ tri->indexes[ i ] ];
		glTexCoord2f( v.st.x, v.st.y );
		glVertex3fv( v.xyz.ToFloatPtr() );
	}
	glEnd();
}

void RB_RenderTriangleSurface( const srfTriangles_t *tri ) {
	if ( tri == NULL ) {
		return;
	}
	if ( tri->ambientCache == NULL ) {
		RB_DrawElementsImmediate( tri );
		return;
	}
	const idDrawVert *ac = static_cast<const idDrawVert *>( vertexCache.Position( tri->ambientCache ) );
	if ( ac == NULL ) {
		return;
	}
	glVertexPointer( 3, GL_FLOAT, sizeof( idDrawVert ),
		reinterpret_cast<const byte *>( ac ) + offsetof( idDrawVert, xyz ) );
	RB_DrawElementsWithCounters( tri );
}

void RB_T_RenderTriangleSurface( const drawSurf_t *surf ) {
	if ( surf != NULL ) {
		RB_RenderTriangleSurface( surf->geo );
	}
}

void R_BackendGpuSkinning_Init( const renderBackendCaps_t &caps ) { (void)caps; }
void R_BackendGpuSkinning_Shutdown( void ) {}
bool R_BackendGpuSkinning_PrepareAmbientCache( srfTriangles_t *tri, bool needsLighting ) { (void)tri; (void)needsLighting; return false; }
void R_BackendGpuSkinning_PrintGfxInfo( void ) {}

bool RB_RequestSavePreview( void ) { return false; }
void RB_QueueSavePreview( void ) {}
int RB_PollSavePreview( const byte *&pixels, int &width, int &height, bool &topDown, bool &bgra ) {
	pixels = NULL; width = 0; height = 0; topDown = false; bgra = false; return -1;
}
void RB_ReleaseSavePreview( void ) {}
#ifdef Q4M_BACKEND_NULL
bool RB_RequestVideoFrame( int64 tag ) { (void)tag; return false; }
void RB_QueueVideoFrame( void ) {}
int RB_PollVideoFrame( renderVideoFrame_t &frame, bool wait ) {
	(void)wait; memset( &frame, 0, sizeof( frame ) ); return -1;
}
void RB_ReleaseVideoFrame( void ) {}
void RB_ShutdownVideoCapture( void ) {}
#else
int Q4M_PollVideoFrame( const uint8_t *&pixels, int &width, int &height, long long &tag, bool wait );

int RB_PollVideoFrame( renderVideoFrame_t &frame, bool wait ) {
	frame = {};
	const int result = Q4M_PollVideoFrame( frame.pixels, frame.width, frame.height, frame.tag, wait );
	frame.topDown = frame.bgra = result == 1;
	return result;
}
#endif

bool R_VR_BackendCanPresent( void ) { return false; }
bool R_VR_BackendCanPresentDesktopStereo( void ) { return false; }
bool R_VR_BackendCanPresentExternalStereoPanel( void ) { return false; }
bool R_VR_QueryGraphicsBinding( renderVRGraphicsBinding_t &binding ) { memset( &binding, 0, sizeof( binding ) ); return false; }
bool R_VR_BackendOwnsTargets( void ) { return false; }
bool R_VR_BackendPrepareTargets( renderVRFrame_t &frame ) { (void)frame; return false; }
void R_VR_BackendReleaseImages( void ) {}
void R_VR_ShutdownTargets( void ) {}
void RB_VR_BeginBackEnd( void ) {}
void RB_VR_SetTarget( const void *data ) { (void)data; }
bool RB_VR_PresentFrame( void ) { return false; }
void R_SetDefaultRenderTarget( idRenderTexture *target ) { (void)target; }
idRenderTexture *R_GetDefaultRenderTarget( void ) { return NULL; }
unsigned int R_DefaultFramebufferHandle( void ) { return 0; }
int R_DefaultRenderTargetSamples( void ) { return 1; }
unsigned int R_DefaultColorBuffer( void ) { return 0; }
void R_SetDefaultDrawAndReadBuffers( void ) {}
static bool q4m_defaultTargetPremultiplied = false;
void R_SetDefaultRenderTargetPremultiplied( bool premultiplied ) { q4m_defaultTargetPremultiplied = premultiplied; }
bool R_PremultipliedDefaultTargetBound( void ) { return q4m_defaultTargetPremultiplied; }

idGLDebugScope::idGLDebugScope( const char *name, unsigned int id ) { (void)name; (void)id; }
idGLDebugScope::~idGLDebugScope() {}
void R_GLDebug_LabelBuffer( unsigned int name, const char *label ) { (void)name; (void)label; }
void R_GLDebug_LabelTexture( unsigned int name, const char *label ) { (void)name; (void)label; }
void R_GLDebug_LabelProgram( unsigned int name, const char *label ) { (void)name; (void)label; }
void R_GLDebug_LabelVertexArray( unsigned int name, const char *label ) { (void)name; (void)label; }
bool R_GLDebugOutput_Available( void ) { return false; }
bool R_GLDebugOutput_Registered( void ) { return false; }
void R_GLDebugOutput_Init( void ) {}
void R_GLDebugOutput_Shutdown( void ) {}
void R_GLDebugOutput_FlushMessages( void ) {}

idGLStateCache::idGLStateCache() {}
void idGLStateCache::InvalidateTextureUnit( int unit ) { (void)unit; }
void idGLStateCache::NotifyTextureDeleted( GLuint texture ) { (void)texture; }
void idGLStateCache::NotifyFramebufferDeleted( GLuint fbo ) { (void)fbo; }
void idGLStateCache::NotifyBufferDeleted( GLuint buffer ) { (void)buffer; }
void idGLStateCache::NotifyProgramDeleted( GLuint prog ) { (void)prog; }
void idGLStateCache::NotifyVertexArrayDeleted( GLuint vao ) { (void)vao; }
void idGLStateCache::NotifySamplerDeleted( GLuint sampler ) { (void)sampler; }
void idGLStateCache::SyncActiveTextureUnit( int unit ) { (void)unit; }
bool idGLStateCache::TryGetProgram( GLuint &outProgram ) const { (void)outProgram; return false; }
bool idGLStateCache::TryGetBufferBase( GLenum target, GLuint index, GLuint &outBuffer, GLintptr &outOffset, GLsizeiptr &outSize, bool &outRange ) const {
	(void)target; (void)index; (void)outBuffer; (void)outOffset; (void)outSize; (void)outRange; return false;
}
bool idGLStateCache::UseProgram( GLuint program ) { (void)program; return false; }
bool idGLStateCache::BindVertexArray( GLuint vertexArray ) { (void)vertexArray; return false; }
bool idGLStateCache::BindBuffer( GLenum target, GLuint buffer ) { (void)target; (void)buffer; return false; }
bool idGLStateCache::BindBufferBase( GLenum target, GLuint index, GLuint buffer ) { (void)target; (void)index; (void)buffer; return false; }
bool idGLStateCache::BindBuffersBase( GLenum target, GLuint first, GLsizei count, const GLuint *buffers ) { (void)target; (void)first; (void)count; (void)buffers; return false; }
bool idGLStateCache::ActiveTextureUnit( int unit ) { (void)unit; return false; }
bool idGLStateCache::BindTexture( int unit, GLenum target, GLuint texture ) { (void)unit; (void)target; (void)texture; return false; }
bool idGLStateCache::BindFramebuffer( GLenum target, GLuint framebuffer ) { (void)target; (void)framebuffer; return false; }
bool idGLStateCache::SetBlendEnabled( bool enabled ) { (void)enabled; return false; }
bool idGLStateCache::SetDepthTestEnabled( bool enabled ) { (void)enabled; return false; }
bool idGLStateCache::SetDepthMask( GLboolean mask ) { (void)mask; return false; }
bool idGLStateCache::SetStencilTestEnabled( bool enabled ) { (void)enabled; return false; }
bool idGLStateCache::SetScissorTestEnabled( bool enabled ) { (void)enabled; return false; }
bool idGLStateCache::SetCullFaceEnabled( bool enabled ) { (void)enabled; return false; }
bool idGLStateCache::SetViewport( GLint x, GLint y, GLsizei width, GLsizei height ) { (void)x; (void)y; (void)width; (void)height; return false; }
bool idGLStateCache::SetScissor( GLint x, GLint y, GLsizei width, GLsizei height ) { (void)x; (void)y; (void)width; (void)height; return false; }
bool idGLStateCache::SetColorMask( GLboolean red, GLboolean green, GLboolean blue, GLboolean alpha ) { (void)red; (void)green; (void)blue; (void)alpha; return false; }
idGLStateCache &R_GLStateCache( void ) { static idGLStateCache cache; return cache; }
void R_GLStateCache_InvalidateAll( const char *reason ) { (void)reason; }

const modernGLShaderLibraryStats_t &R_ModernGLShaderLibrary_Stats( void ) {
	static modernGLShaderLibraryStats_t stats; memset( &stats, 0, sizeof( stats ) ); return stats;
}
const modernGLShaderProgramInfo_t *R_ModernGLShaderLibrary_FindProgram( modernGLShaderProgramKind_t kind, int preferredGLSLVersion ) {
	(void)kind; (void)preferredGLSLVersion; return NULL;
}
bool R_ModernGLShaderLibrary_Reload( void ) { return false; }

modernLightAtlasReject_t R_ModernLightImageAtlas_Acquire( const idImage *image, float rect[4] ) {
	(void)image;
	if ( rect != NULL ) { rect[0] = rect[1] = rect[2] = rect[3] = 0.0f; }
	return MODERN_LIGHT_ATLAS_REJECT_UNAVAILABLE;
}

void R_ModernGLExecutor_Init( const renderBackendCaps_t &caps, const renderFeatureSet_t &features ) { (void)caps; (void)features; }
void R_ModernGLExecutor_Shutdown( void ) {}
void R_ModernGLExecutor_InvalidatePlans( void ) {}
void R_ModernGLExecutor_PrintGfxInfo( void ) {}
bool R_ModernGLExecutor_LinearScreenshot( const char *fileName ) { (void)fileName; return false; }
bool R_ModernGLExecutor_ModernVisibleRequestedForPost( void ) { return false; }
bool R_ModernGLExecutor_PBRLinearSceneActive( void ) { return false; }
const modernGLExecutorStats_t &R_ModernGLExecutor_Stats( void ) {
	static modernGLExecutorStats_t stats; memset( &stats, 0, sizeof( stats ) ); return stats;
}

void R_RenderGraphResources_Init( const renderBackendCaps_t &caps, const renderFeatureSet_t &features ) { (void)caps; (void)features; }
void R_RenderGraphResources_Shutdown( void ) {}
void R_RenderGraphResources_PrintGfxInfo( void ) {
	common->Printf( "q4m images: resident=%d\n", Q4M_Image_GetResidentCount() );
}
void R_RenderGraphResources_DumpLatest( void ) {}

static rendererUploadStats_t q4m_uploadStats;

void R_RendererUpload_Init( const renderBackendCaps_t &caps ) {
	(void)caps;
	memset( &q4m_uploadStats, 0, sizeof( q4m_uploadStats ) );
}
void R_RendererUpload_Shutdown( void ) {
	memset( &q4m_uploadStats, 0, sizeof( q4m_uploadStats ) );
}
void R_RendererUpload_BeginFrame( int frameCount ) { (void)frameCount; }
void R_RendererUpload_EndFrame( void ) {}
bool R_RendererUpload_QueryStorage( rendererUploadStorage_t & ) { return false; }
const rendererUploadStats_t &R_RendererUpload_Stats( void ) {
	return q4m_uploadStats;
}
bool R_RendererUpload_AllocFrameTemp( void *data, int bytes, int alignment, rendererUploadAllocation_t &allocation ) {
	(void)data; (void)bytes; (void)alignment; memset( &allocation, 0, sizeof( allocation ) ); return false;
}
bool R_RendererUpload_AllocStaticBuffer( void *data, int bytes, bool indexBuffer, bool dynamic, unsigned int &handle ) {
	(void)data;
	(void)bytes;
	(void)indexBuffer;
	(void)dynamic;
	handle = 0;
	return false;
}
void R_RendererUpload_FreeStaticBuffer( unsigned int &handle, int bytes, bool indexBuffer ) {
	(void)bytes;
	(void)indexBuffer;
	handle = 0;
}
bool R_RendererUpload_DynamicFrameBridgeAvailable( void ) { return false; }
int R_RendererUpload_FrameCapacity( void ) { return 0; }
void R_RendererUpload_RecordLegacyStall( void ) {}
void R_RendererUpload_RecordLegacyUpload( int bytes ) { (void)bytes; }

#define Q4M_GL_SELFTEST_STUB( name ) \
	bool name( void ) { \
		common->Printf( #name ": skipped (GL subsystem; not applicable under Metal)\n" ); \
		return true; \
	}

Q4M_GL_SELFTEST_STUB( RendererDeferredResolve_RunSelfTest )
Q4M_GL_SELFTEST_STUB( RendererForwardPlus_RunSelfTest )
Q4M_GL_SELFTEST_STUB( RendererGBuffer_RunSelfTest )
Q4M_GL_SELFTEST_STUB( RendererPBRVisible_RunSelfTest )
Q4M_GL_SELFTEST_STUB( RendererGLStateCache_RunSelfTest )
Q4M_GL_SELFTEST_STUB( RendererGpuDriven_RunSelfTest )
Q4M_GL_SELFTEST_STUB( RendererLightImageAtlas_RunSelfTest )
Q4M_GL_SELFTEST_STUB( RendererLowOverhead_RunSelfTest )
Q4M_GL_SELFTEST_STUB( RendererModernCompatibility_RunSelfTest )
Q4M_GL_SELFTEST_STUB( RendererModernGLExecutor_RunSelfTest )
Q4M_GL_SELFTEST_STUB( RendererModernGLShaderLibrary_RunSelfTest )
Q4M_GL_SELFTEST_STUB( RendererModernVisibility_RunSelfTest )
Q4M_GL_SELFTEST_STUB( RendererModernVisible_RunSelfTest )
Q4M_GL_SELFTEST_STUB( RendererPassOwnership_RunSelfTest )
Q4M_GL_SELFTEST_STUB( RendererRenderGraphResource_RunSelfTest )
Q4M_GL_SELFTEST_STUB( RendererUpload_RunSelfTest )
Q4M_GL_SELFTEST_STUB( RendererVisiblePath_RunSelfTest )

static void Q4M_TestCopyRender_f( const idCmdArgs &args ) {
	const char *outFile = args.Argc() > 1 ? args.Argv( 1 ) : "screenshots/q4m_copy.png";
	const char *cropFile = args.Argc() > 2 ? args.Argv( 2 ) : "screenshots/q4m_copy_crop.png";
	const idMaterial *dxt1 = declManager->FindMaterial( "q4m/dxt1", false );
	const idMaterial *dxt5 = declManager->FindMaterial( "q4m/dxt5", false );
	const idMaterial *scratch = declManager->FindMaterial( "q4m/scratch", false );
	if ( dxt1 == NULL || dxt5 == NULL || scratch == NULL ) {
		common->Warning( "q4m_testCopyRender: missing q4m/{dxt1,dxt5,scratch} fixture materials" );
		return;
	}
	const int w = glConfig.vidWidth > 0 ? glConfig.vidWidth : 1024;
	const int h = glConfig.vidHeight > 0 ? glConfig.vidHeight : 768;
	tr.BeginFrame( w, h );
	tr.ClearRenderTarget( true, false, 1.0f, 0.0f, 0.0f, 0.0f, 1.0f );
	tr.SetColor4( 1.0f, 1.0f, 1.0f, 1.0f );
	tr.DrawStretchPic( 0.0f, 0.0f, SCREEN_WIDTH, SCREEN_HEIGHT * 0.5f, 0.0f, 0.0f, 1.0f, 1.0f, dxt1 );
	tr.DrawStretchPic( 0.0f, SCREEN_HEIGHT * 0.5f, SCREEN_WIDTH, SCREEN_HEIGHT * 0.5f, 0.0f, 0.0f, 1.0f, 1.0f, dxt5 );
	tr.guiModel->EmitFullScreen();
	tr.guiModel->Clear();
	tr.CaptureRenderToImage( "_scratch" );
	tr.ClearRenderTarget( true, false, 1.0f, 0.0f, 0.0f, 0.0f, 1.0f );
	tr.SetColor4( 1.0f, 1.0f, 1.0f, 1.0f );
	tr.DrawStretchPic( 0.0f, 0.0f, SCREEN_WIDTH, SCREEN_HEIGHT, 0.0f, 1.0f, 1.0f, 0.0f, scratch );
	tr.CaptureRenderToFile( "screenshots/q4m_copy_mid.tga", false );
	tr.SetColor4( 1.0f, 1.0f, 1.0f, 1.0f );
	tr.DrawStretchPic( 0.0f, 0.0f, 8.0f, 8.0f, 0.0f, 0.0f, 1.0f, 1.0f, dxt1 );
	tr.CaptureRenderToFile( "screenshots/q4m_copy_post.tga", false );
	idList<byte> rgba;
	rgba.SetNum( w * h * 4 );
	memset( rgba.Ptr(), 0, static_cast<size_t>( w ) * static_cast<size_t>( h ) * 4u );
	Q4M_CmdList_ReadPixels( 0, 0, w, h, rgba.Ptr(), 4 );
	R_WritePNG( outFile, rgba.Ptr(), w, h, 4, true );
	tr.EndFrame( NULL, NULL );

	const int cropW = Max( 64, w / 2 );
	const int cropH = Max( 64, h / 4 );
	const int cropX = Max( 0, ( w - cropW ) / 2 );
	const int cropY = Min( h - cropH, h / 2 + 16 );
	tr.BeginFrame( w, h );
	tr.ClearRenderTarget( true, false, 1.0f, 0.0f, 0.0f, 0.0f, 1.0f );
	tr.SetColor4( 1.0f, 1.0f, 1.0f, 1.0f );
	tr.DrawStretchPic( 0.0f, 0.0f, SCREEN_WIDTH, SCREEN_HEIGHT * 0.5f, 0.0f, 0.0f, 1.0f, 1.0f, dxt1 );
	tr.DrawStretchPic( 0.0f, SCREEN_HEIGHT * 0.5f, SCREEN_WIDTH, SCREEN_HEIGHT * 0.5f, 0.0f, 0.0f, 1.0f, 1.0f, dxt5 );
	tr.guiModel->EmitFullScreen();
	tr.guiModel->Clear();
	tr.CropRenderSize( cropW, cropH, false, true );
	if ( tr.currentRenderCrop > 0 ) {
		tr.renderCrops[ tr.currentRenderCrop ].x = cropX;
		tr.renderCrops[ tr.currentRenderCrop ].y = cropY;
	}
	tr.CaptureRenderToImage( "_scratch" );
	tr.UnCrop();
	tr.ClearRenderTarget( true, false, 1.0f, 0.0f, 0.0f, 0.0f, 1.0f );
	tr.SetColor4( 1.0f, 1.0f, 1.0f, 1.0f );
	tr.DrawStretchPic( 0.0f, 0.0f, SCREEN_WIDTH, SCREEN_HEIGHT, 0.0f, 1.0f, 1.0f, 0.0f, scratch );
	tr.guiModel->EmitFullScreen();
	tr.guiModel->Clear();
	tr.EndFrame( NULL, NULL );
	memset( rgba.Ptr(), 0, static_cast<size_t>( w ) * static_cast<size_t>( h ) * 4u );
	Q4M_CmdList_ReadPixels( 0, 0, w, h, rgba.Ptr(), 4 );
	R_WritePNG( cropFile, rgba.Ptr(), w, h, 4, true );
}

void Q4M_RegisterCommands( void ) {
	static bool registeredCopy = false;
	if ( !registeredCopy && cmdSystem != NULL ) {
		const bool allowCopyCmd = Q4M_DebugEnabled() || Q4M_OffscreenEnabled()
			|| ( cvarSystem != NULL && !cvarSystem->GetCVarBool( "fs_validateOfficialPaks" ) );
		if ( allowCopyCmd ) {
			cmdSystem->AddCommand( "q4m_testCopyRender", Q4M_TestCopyRender_f, CMD_FL_RENDERER,
				"exercises CopyRender BGRA8 blit, cropped (x,y) CropRenderSize, and mid-frame readback" );
			registeredCopy = true;
		}
	}
	Q4M_RegisterTestSceneCommand();
}

#endif /* OPENQ4_RENDERER_MTL_MODULE */
