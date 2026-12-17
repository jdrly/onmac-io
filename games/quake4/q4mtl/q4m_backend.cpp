// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#ifdef OPENQ4_RENDERER_MTL_MODULE

#include "../../idlib/precompiled.h"

#include "../tr_local.h"
#include "../RendererMetrics.h"
#include "../ClassicGuiDomain.h"
#include "../ClassicCinematicPostDomain.h"
#include "../ClassicSpecialFrameDomain.h"
#include "../ClassicWorldAmbientDomain.h"
#include "../ClassicInteractionDomain.h"
#include "../ClassicFogBlendDomain.h"
#include "../ClassicSubviewDomain.h"
#include "q4m_backend.h"

backEndState_t backEnd;
frameData_t *frameData = NULL;

void RB_ExecuteBackEndCommands( const emptyCommand_t *cmds ) {
	RB_BeginCommandFrame( cmds );
	if ( !glConfig.isInitialized ) {
		return;
	}

	const int backEndStartMsec = Sys_Milliseconds();
	int c_draw3d = 0, c_draw2d = 0, c_setBuffers = 0, c_swapBuffers = 0,
		c_copyRenders = 0, c_specialEffects = 0, c_renderTargetOps = 0;

	R_ClassicGuiDomain_ResetFrame();
	R_ClassicCinematicPostDomain_ResetFrame();
	R_ClassicSpecialFrameDomain_ResetFrame();
	R_ClassicWorldAmbientDomain_ResetFrame();
	R_ClassicInteractionDomain_ResetFrame();
	R_ClassicFogBlendDomain_ResetFrame();
	R_ClassicSubviewDomain_ResetFrame();

	backEnd.renderTexture = NULL;
	backEnd.feedbackRenderTexture = NULL;
	backEnd.postProcessTexelSize = tr.postProcessTexelSize;
	backEnd.postProcessSourceColorSpace = tr.postProcessSourceColorSpace;
	backEnd.postProcessSMAAQuality = tr.postProcessSMAAQuality;

	for ( ; cmds != NULL; cmds = (const emptyCommand_t *)cmds->next ) {
		switch ( cmds->commandId ) {
			case RC_NOP:
				break;
			case RC_SET_BUFFER: {
				const setBufferCommand_t *cmd = (const setBufferCommand_t *)cmds;
				backEnd.frameCount = cmd->frameCount;
				c_setBuffers++;
				Q4M_CmdList_BeginFrame( cmd->frameCount );
				break;
			}
			case RC_DRAW_VIEW: {
				const drawSurfsCommand_t *cmd = (const drawSurfsCommand_t *)cmds;
				if ( cmd->viewDef != NULL ) {
					backEnd.pc.c_surfaces += cmd->viewDef->numDrawSurfs;
					if ( cmd->viewDef->viewEntitys == NULL ) {
						c_draw2d++;
						Q4M_CmdList_DrawView( cmd->viewDef, false );
					} else {
						c_draw3d++;
						if ( !r_skipRender.GetBool() ) {
							Q4M_CmdList_DrawView( cmd->viewDef, true );
						}
					}
				}
				break;
			}
			case RC_SET_RENDERTEXTURE: {
				const setRenderTargetCommand_t *cmd = (const setRenderTargetCommand_t *)cmds;
				c_renderTargetOps++;
				backEnd.renderTexture = cmd->renderTexture;
				backEnd.feedbackRenderTexture = cmd->feedbackRenderTexture;
				Q4M_CmdList_SetRenderTarget( cmd->renderTexture );
				break;
			}
			case RC_DRAW_SPECIAL_EFFECTS:
				c_specialEffects++;
				break;
			case RC_CLEAR_RENDERTARGET: {
				const renderClearBufferCommand_t *cmd = (const renderClearBufferCommand_t *)cmds;
				c_renderTargetOps++;
				const float rgba[4] = {
					cmd->clearColorValue.x,
					cmd->clearColorValue.y,
					cmd->clearColorValue.z,
					cmd->clearColorValue.w
				};
				Q4M_CmdList_ClearRenderTarget( cmd->clearColor, cmd->clearDepth, cmd->clearDepthValue, rgba );
				break;
			}
			case RC_RESOLVE_MSAA:
				c_renderTargetOps++;
				Q4M_CmdList_ResolveMSAA( reinterpret_cast<const resolveRenderTargetCommand_t *>( cmds ) );
				break;
			case RC_RESOLVE_TEMPORAL_PRESENTATION:
			case RC_VR_TARGET:
				c_renderTargetOps++;
				break;
			case RC_PRESENT_SCALED_SCENE: {
				const presentScaledSceneCommand_t *cmd = (const presentScaledSceneCommand_t *)cmds;
				c_renderTargetOps++;
				Q4M_CmdList_PresentScaledScene( cmd );
				break;
			}
			case RC_SET_POSTPROCESS_SOURCE_SIZE:
				backEnd.postProcessTexelSize =
						( (const setPostProcessSourceSizeCommand_t *)cmds )->texelSize;
				break;
			case RC_SET_POSTPROCESS_SOURCE_COLOR_SPACE:
				backEnd.postProcessSourceColorSpace =
						( (const setPostProcessSourceColorSpaceCommand_t *)cmds )->colorSpace;
				break;
			case RC_SET_POSTPROCESS_SMAA_QUALITY:
				backEnd.postProcessSMAAQuality =
						( (const setPostProcessSMAAQualityCommand_t *)cmds )->quality;
				break;
			case RC_COPY_RENDER: {
				const copyRenderCommand_t *cmd = (const copyRenderCommand_t *)cmds;
				c_copyRenders++;
				if ( !r_skipCopyTexture.GetBool() ) {
					Q4M_CmdList_CopyRender( cmd->image, cmd->x, cmd->y, cmd->imageWidth, cmd->imageHeight,
						cmd->cubeFace, cmd->copyDepth );
				}
				break;
			}
			case RC_SWAP_BUFFERS: {
				c_swapBuffers++;
				if ( !R_SubmittedTakingScreenshot() ) {
					R_SwapBuffersWithInputTiming();
				} else {
					Q4M_CmdList_MarkScreenshotSwap();
				}
				break;
			}
			default:
				break;
		}
	}

	backEnd.pc.msec = Sys_Milliseconds() - backEndStartMsec;
	R_RendererMetrics_RecordBackendCommands( c_draw3d, c_draw2d, c_setBuffers, c_swapBuffers,
		c_copyRenders, c_specialEffects, c_renderTargetOps );
}

#endif /* OPENQ4_RENDERER_MTL_MODULE */
