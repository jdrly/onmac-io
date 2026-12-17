// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#ifndef __Q4M_PROGRAMS_H__
#define __Q4M_PROGRAMS_H__

#include <cstdint>

#include "../tr_local.h"
#include "q4m_state.h"

typedef enum {
	Q4M_ARB_FAMILY_UNKNOWN                    = 0,
	Q4M_ARB_FAMILY_BUMPY_ENVIRONMENT          = 1,
	Q4M_ARB_FAMILY_HEAT_HAZE                  = 2,
	Q4M_ARB_FAMILY_HEAT_HAZE_WITH_MASK        = 3,
	Q4M_ARB_FAMILY_HEAT_HAZE_GRAY_WITH_MASK   = 4,
	Q4M_ARB_FAMILY_HEAT_HAZE_WITH_MASK_VERTEX = 5,
	Q4M_ARB_FAMILY_MONOCHROME                 = 6,
	Q4M_ARB_FAMILY_REFRACTIVE_GLASS           = 7
} q4m_arb_family_t;

typedef enum {
	Q4M_GLSL_FAMILY_UNKNOWN               = 0,
	Q4M_GLSL_FAMILY_DISPLACEMENT          = 1,
	Q4M_GLSL_FAMILY_DISPLACEMENT_TWO_STAGE = 2,
	Q4M_GLSL_FAMILY_GHOST_PULLING         = 3,
	Q4M_GLSL_FAMILY_DISPLACEMENT2         = 4,
	Q4M_GLSL_FAMILY_MULTIPLY_BLEND        = 5,
	Q4M_GLSL_FAMILY_DISPLACEMENT_CUBE     = 6,
	Q4M_GLSL_FAMILY_SNIPER_STRETCH2       = 7,
	Q4M_GLSL_FAMILY_DEPTH_TEXTURE         = 8,
	Q4M_GLSL_FAMILY_BLUR                  = 9,
	Q4M_GLSL_FAMILY_MEDLABS               = 10,
	Q4M_GLSL_FAMILY_DEPTH_TEXTURE2        = 11,
	Q4M_GLSL_FAMILY_AL                    = 12,
	Q4M_GLSL_FAMILY_PARALLAX_BUMP         = 13,
	Q4M_GLSL_FAMILY_CUSTOM_LIT            = 14,
	Q4M_GLSL_FAMILY_WATER                 = 15,
	Q4M_GLSL_FAMILY_DEPTH_AWARE_BLUR      = 16,
	Q4M_GLSL_FAMILY_SMAA_EDGE             = 17,
	Q4M_GLSL_FAMILY_SMAA_WEIGHTS          = 18,
	Q4M_GLSL_FAMILY_SMAA_BLEND            = 19,
	Q4M_GLSL_FAMILY_COUNT                 = 20
} q4m_glsl_family_t;

void Q4M_Programs_Init( void );
void Q4M_Programs_Shutdown( void );
void Q4M_Programs_ResetStats( void );
void Q4M_Programs_RecordSkip( const char *kind, const char *name, const char *reason );

q4m_arb_family_t Q4M_Programs_GetARBFamily( unsigned int target, unsigned int handle );
q4m_glsl_family_t Q4M_Programs_GetGLSLFamily( const char *program );
bool Q4M_Programs_StageIsHeatHaze( const shaderStage_t *stage );
bool Q4M_Programs_StageWantsHeatHazeDepth( const shaderStage_t *stage );

bool Q4M_Programs_DrawStage( const viewDef_t *viewDef,
                             const drawSurf_t *drawSurf,
                             const shaderStage_t *stage,
                             int stageNum,
                             const float mvp[16],
                             uint32_t vbOff,
                             uint32_t ibOff,
                             uint8_t geoFlags,
                             bool worldDepthState,
                             q4m_cull_t cull,
                             bool ccw,
                             bool polyOffset,
                             int fbW,
                             int fbH );

#endif
