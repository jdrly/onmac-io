// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#ifdef OPENQ4_RENDERER_MTL_MODULE

#include "../../idlib/precompiled.h"

#include "../tr_local.h"
#include "../RendererMetrics.h"
#include "q4m_backend.h"

void Q4M_Device_FlushUploadBatch( void ) {
	Q4M_Backend_FlushUploads();
}

void Q4M_Device_WaitUploadBatch( void ) {
	Q4M_Backend_WaitUploads();
}

void Q4M_Device_WaitIdleForTiming( void ) {
	Q4M_Backend_WaitIdle();
}

int Q4M_PostProcess_SceneSamples( void ) {
	const int s = Q4M_Backend_GetSamples();
	return s > 1 ? s : 1;
}

bool Q4M_StaticGeo_InteractionIndexesWanted( void ) {
	return Q4M_StaticGeo_WantInteractionIndexes();
}

unsigned int Q4M_GpuFrameTiming_Generation( void ) {
	return R_RendererMetrics_GpuFrameTimingGeneration();
}

void Q4M_GpuFrameTiming_BeginFrame( int frameNumber ) {
	q4m_gpu_sample_t sample = {};
	if ( !Q4M_Backend_PollTiming( &sample ) ) {
		return;
	}
	R_RendererMetrics_SetGpuFrameTimingBackend( RENDER_GPU_TIMING_BACKEND_METAL, true );
	if ( sample.microseconds ) {
		R_RendererMetrics_RecordGpuFrameTimingResolved( RENDER_GPU_TIMING_BACKEND_METAL,
			sample.frame, sample.generation, sample.microseconds, frameNumber );
	}
}

void Q4M_GpuFrameTiming_Shutdown( void ) {
	q4m_gpu_sample_t discarded;
	Q4M_Backend_PollTiming( &discarded );
	R_RendererMetrics_SetGpuFrameTimingBackend( RENDER_GPU_TIMING_BACKEND_NONE, false );
}

bool Q4M_GpuFrameTiming_Available( void ) {
	return Q4M_Backend_PollTiming( NULL );
}

bool Q4M_GpuFrameTiming_RunSelfTest( void ) {
	return Q4M_Backend_TestTiming();
}

#endif
