// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#ifdef OPENQ4_RENDERER_MTL_MODULE

#include "q4m_metal.h"

static const uint32_t Q4M_DYN_MIN_BYTES     = 4u * 1024u * 1024u;
static const uint32_t Q4M_DYN_MAX_BYTES     = 128u * 1024u * 1024u;
static const uint32_t Q4M_STAGE_INIT_BYTES  = 16u * 1024u * 1024u;
static const uint32_t Q4M_UPLOAD_STAGE_BYTES = 8u * 1024u * 1024u;

static bool q4m_alloc_dyn_ring( Q4MRuntime *m, uint32_t slotBytes, char *outReason, int reasonLength ) {
	if ( slotBytes < Q4M_DYN_MIN_BYTES ) slotBytes = Q4M_DYN_MIN_BYTES;
	if ( slotBytes > Q4M_DYN_MAX_BYTES ) slotBytes = Q4M_DYN_MAX_BYTES;

	const MTLResourceOptions opts = MTLResourceStorageModeShared | MTLResourceHazardTrackingModeUntracked;
	id<MTLBuffer> pending[ Q4M_FRAME_SLOTS ] = {};
	for ( uint32_t i = 0; i < Q4M_FRAME_SLOTS; i++ ) {
		pending[ i ] = [m->device newBufferWithLength:(NSUInteger)slotBytes options:opts];
		if ( !pending[ i ] || !pending[ i ].contents ) {
			if ( outReason != NULL && reasonLength > 0 ) {
				snprintf( outReason, static_cast<size_t>( reasonLength ),
					"q4m: failed to allocate dynamic ring[%u] (%u bytes)", i, slotBytes );
			}
			return false;
		}
		pending[ i ].label = [NSString stringWithFormat:@"q4m.dyn[%u]", i];
	}
	for ( uint32_t i = 0; i < Q4M_FRAME_SLOTS; i++ ) {
		m->dynBuf[ i ] = pending[ i ];
		m->dynPtr[ i ] = static_cast<uint8_t *>( m->dynBuf[ i ].contents );
		m->dynCursor[ i ] = 0u;
	}
	m->dynSize = slotBytes;
	m->dynGrowTarget = 0u;
	return true;
}

bool q4m_buffers_init( Q4MRuntime *m, uint32_t ringMegs, char *outReason, int reasonLength ) {
	if ( !m || !m->device ) {
		return false;
	}
	const uint32_t slotBytes = ( ringMegs >= 4u ? ringMegs : 16u ) * 1024u * 1024u;
	if ( !q4m_alloc_dyn_ring( m, slotBytes, outReason, reasonLength ) ) {
		return false;
	}
	for ( uint32_t i = 0; i < Q4M_FRAME_SLOTS; i++ ) {
		m->stageBuf[ i ] = [m->device newBufferWithLength:Q4M_STAGE_INIT_BYTES
		                                         options:MTLResourceStorageModeShared];
		if ( !m->stageBuf[ i ] ) {
			if ( outReason != NULL && reasonLength > 0 ) {
				snprintf( outReason, static_cast<size_t>( reasonLength ),
					"q4m: failed to allocate staging ring[%u]", i );
			}
			return false;
		}
		m->stageBuf[ i ].label = [NSString stringWithFormat:@"q4m.stage[%u]", i];
		m->stagePtr[ i ] = static_cast<uint8_t *>( m->stageBuf[ i ].contents );
		m->stageSize[ i ] = Q4M_STAGE_INIT_BYTES;
		m->stageCursor[ i ] = 0u;
	}
	for ( uint32_t i = 0; i < Q4M_UPLOAD_SLOTS; i++ ) {
		m->uploadStageBuf[ i ] = [m->device newBufferWithLength:Q4M_UPLOAD_STAGE_BYTES
		                                               options:MTLResourceStorageModeShared];
		if ( !m->uploadStageBuf[ i ] ) {
			if ( outReason != NULL && reasonLength > 0 ) {
				snprintf( outReason, static_cast<size_t>( reasonLength ),
					"q4m: failed to allocate upload staging ring[%u]", i );
			}
			return false;
		}
		m->uploadStageBuf[ i ].label = [NSString stringWithFormat:@"q4m.upload.stage[%u]", i];
		m->uploadStagePtr[ i ] = static_cast<uint8_t *>( m->uploadStageBuf[ i ].contents );
		m->uploadStageSize[ i ] = Q4M_UPLOAD_STAGE_BYTES;
		m->uploadStageCursor[ i ] = 0u;
		m->uploadStageCB[ i ] = nil;
	}
	m->uploadStageIdx = 0u;
	return true;
}

void q4m_buffers_shutdown( Q4MRuntime *m ) {
	if ( !m ) {
		return;
	}
	q4m_buffers_flush_uploads( m, YES );
	for ( uint32_t i = 0; i < Q4M_FRAME_SLOTS; i++ ) {
		m->dynBuf[ i ] = nil;
		m->dynPtr[ i ] = NULL;
		m->dynCursor[ i ] = 0u;
		for ( uint32_t j = 0; j < Q4M_MAX_DYN_OVERFLOW; j++ ) {
			m->dynOverflowBuf[ i ][ j ] = nil;
			m->dynOverflowPtr[ i ][ j ] = NULL;
			m->dynOverflowSize[ i ][ j ] = 0u;
			m->dynOverflowCursor[ i ][ j ] = 0u;
		}
		m->dynOverflowCount[ i ] = 0u;
		m->stageBuf[ i ] = nil;
		m->stagePtr[ i ] = NULL;
		m->stageSize[ i ] = 0u;
		m->stageCursor[ i ] = 0u;
	}
	for ( uint32_t i = 0; i < Q4M_UPLOAD_SLOTS; i++ ) {
		m->uploadStageCB[ i ] = nil;
		m->uploadStageBuf[ i ] = nil;
		m->uploadStagePtr[ i ] = NULL;
		m->uploadStageSize[ i ] = 0u;
		m->uploadStageCursor[ i ] = 0u;
	}
	m->uploadStageIdx = 0u;
	for ( uint32_t i = 0; i < Q4M_MAX_STATIC_BUFS; i++ ) {
		m->staticBufs[ i ] = nil;
	}
}

void q4m_buffers_begin_slot( Q4MRuntime *m, uint32_t slot ) {
	if ( !m || slot >= Q4M_FRAME_SLOTS ) {
		return;
	}
	m->dynCursor[ slot ] = 0u;
	for ( uint32_t j = 0u; j < m->dynOverflowCount[ slot ] && j < Q4M_MAX_DYN_OVERFLOW; ++j ) {
		m->dynOverflowBuf[ slot ][ j ] = nil;
		m->dynOverflowPtr[ slot ][ j ] = NULL;
		m->dynOverflowSize[ slot ][ j ] = 0u;
		m->dynOverflowCursor[ slot ][ j ] = 0u;
	}
	m->dynOverflowCount[ slot ] = 0u;
	m->stageCursor[ slot ] = 0u;
}

void q4m_buffers_grow_if_needed( Q4MRuntime *m ) {
	if ( !m || m->dynGrowTarget == 0u || m->dynGrowTarget <= m->dynSize ) {
		return;
	}
	const uint32_t nextSize = m->dynGrowTarget;
	m->dynGrowTarget = 0u;
	q4m_device_wait_all_command_buffers( m );
	char reason[ 256 ] = {};
	if ( !q4m_alloc_dyn_ring( m, nextSize, reason, sizeof( reason ) ) ) {
		Q4M_LogWarning( "%s", reason );
	}
}

void *q4m_buffers_alloc_staging( Q4MRuntime *m, size_t bytes, size_t alignment,
                                 id<MTLBuffer> __autoreleasing *outBuf, uint32_t *outOffset ) {
	if ( !m || !m->device || bytes == 0u ) {
		return NULL;
	}
	if ( !m->frameSemHeld ) {
		m->statsOutOfFrameUploads++;
	}
	const size_t align = alignment >= 16u ? alignment : 16u;
	uint32_t idx = m->uploadStageIdx % Q4M_UPLOAD_SLOTS;

	if ( m->uploadStageCursor[ idx ] == 0u && m->uploadStageCB[ idx ] ) {
		id<MTLCommandBuffer> prevCB = m->uploadStageCB[ idx ];
		if ( prevCB.status < MTLCommandBufferStatusCompleted ) {
			m->statsUploadWaits++;
			[prevCB waitUntilCompleted];
		}
		m->uploadStageCB[ idx ] = nil;
		if ( m->lastUploadCB == prevCB ) {
			m->lastUploadCB = nil;
			m->uploadEventPending = 0u;
		}
	}

	size_t alignedOff = ( (size_t)m->uploadStageCursor[ idx ] + ( align - 1u ) ) & ~( align - 1u );
	if ( m->uploadStagePtr[ idx ] != NULL && alignedOff + bytes <= (size_t)m->uploadStageSize[ idx ] ) {
		m->uploadStageCursor[ idx ] = (uint32_t)( alignedOff + bytes );
		if ( outBuf ) *outBuf = m->uploadStageBuf[ idx ];
		if ( outOffset ) *outOffset = (uint32_t)alignedOff;
		return m->uploadStagePtr[ idx ] + alignedOff;
	}

	if ( m->uploadCB && bytes <= (size_t)m->uploadStageSize[ idx ] ) {
		q4m_buffers_flush_uploads( m, NO );
		idx = m->uploadStageIdx % Q4M_UPLOAD_SLOTS;
		if ( m->uploadStageCB[ idx ] ) {
			id<MTLCommandBuffer> prevCB = m->uploadStageCB[ idx ];
			if ( prevCB.status < MTLCommandBufferStatusCompleted ) {
				m->statsUploadWaits++;
				[prevCB waitUntilCompleted];
			}
			m->uploadStageCB[ idx ] = nil;
			if ( m->lastUploadCB == prevCB ) {
				m->lastUploadCB = nil;
				m->uploadEventPending = 0u;
			}
		}
		m->uploadStageCursor[ idx ] = 0u;
		if ( m->uploadStagePtr[ idx ] != NULL && bytes <= (size_t)m->uploadStageSize[ idx ] ) {
			m->uploadStageCursor[ idx ] = (uint32_t)bytes;
			if ( outBuf ) *outBuf = m->uploadStageBuf[ idx ];
			if ( outOffset ) *outOffset = 0u;
			return m->uploadStagePtr[ idx ];
		}
	}

	const NSUInteger allocBytes = (NSUInteger)( ( bytes + 255u ) & ~(size_t)255u );
	id<MTLBuffer> transient = [m->device newBufferWithLength:allocBytes options:MTLResourceStorageModeShared];
	if ( !transient ) {
		return NULL;
	}
	transient.label = @"q4m.stage.transient";
	if ( outBuf ) *outBuf = transient;
	if ( outOffset ) *outOffset = 0u;
	return transient.contents;
}

id<MTLBlitCommandEncoder> q4m_buffers_ensure_upload_blit( Q4MRuntime *m ) {
	if ( !m || !m->queue ) {
		return nil;
	}
	if ( m->uploadBlit ) {
		return m->uploadBlit;
	}
	m->uploadCB = [m->queue commandBuffer];
	if ( !m->uploadCB ) {
		return nil;
	}
	m->uploadCB.label = @"q4m.upload.batch";
	m->uploadBlit = [m->uploadCB blitCommandEncoder];
	if ( !m->uploadBlit ) {
		m->uploadCB = nil;
		return nil;
	}
	m->uploadBlit.label = @"q4m.upload.blit";
	return m->uploadBlit;
}

void q4m_buffers_flush_uploads( Q4MRuntime *m, BOOL wait ) {
	if ( !m ) {
		return;
	}
	if ( !m->uploadCB ) {
		if ( wait ) {
			if ( m->lastUploadCB ) {
				[m->lastUploadCB waitUntilCompleted];
				m->lastUploadCB = nil;
				m->uploadEventPending = 0u;
			}
			for ( uint32_t i = 0u; i < Q4M_UPLOAD_SLOTS; ++i ) {
				if ( m->uploadStageCB[ i ] ) {
					[m->uploadStageCB[ i ] waitUntilCompleted];
					m->uploadStageCB[ i ] = nil;
				}
				m->uploadStageCursor[ i ] = 0u;
			}
		}
		return;
	}
	@autoreleasepool {
		if ( m->uploadBlit ) {
			[m->uploadBlit endEncoding];
			m->uploadBlit = nil;
		}
		id<MTLCommandBuffer> cb = m->uploadCB;
		const uint32_t usedIdx = m->uploadStageIdx % Q4M_UPLOAD_SLOTS;
		m->uploadCB = nil;
		m->uploadEventVal++;
		m->uploadEventPending = m->uploadEventVal;
		if ( m->uploadEvent ) {
			[cb encodeSignalEvent:m->uploadEvent value:m->uploadEventVal];
		}
		[cb commit];
		if ( wait ) {
			[cb waitUntilCompleted];
			m->lastUploadCB = nil;
			m->uploadEventPending = 0u;
			for ( uint32_t i = 0u; i < Q4M_UPLOAD_SLOTS; ++i ) {
				if ( m->uploadStageCB[ i ] ) {
					[m->uploadStageCB[ i ] waitUntilCompleted];
					m->uploadStageCB[ i ] = nil;
				}
				m->uploadStageCursor[ i ] = 0u;
			}
		} else {
			m->lastUploadCB = cb;
			m->uploadStageCB[ usedIdx ] = cb;
			m->uploadStageIdx = ( usedIdx + 1u ) % Q4M_UPLOAD_SLOTS;
			m->uploadStageCursor[ m->uploadStageIdx ] = 0u;
		}
	}
}

void *Q4M_Backend_AllocDynamic( size_t bytes, size_t alignment, uint32_t *outOffset ) {
	Q4MRuntime *m = g_q4m;
	if ( !m || bytes == 0u ) {
		return NULL;
	}
	const uint32_t slot = m->frameSlot % Q4M_FRAME_SLOTS;
	uint8_t *base = m->dynPtr[ slot ];
	if ( base == NULL ) {
		return NULL;
	}
	const size_t align = alignment > 0u ? alignment : 16u;
	const size_t alignedOff = ( (size_t)m->dynCursor[ slot ] + ( align - 1u ) ) & ~( align - 1u );
	if ( alignedOff + bytes > (size_t)m->dynSize ) {
		uint64_t totalUsed = (uint64_t)m->dynCursor[ slot ];
		for ( uint32_t j = 0u; j < m->dynOverflowCount[ slot ] && j < Q4M_MAX_DYN_OVERFLOW; ++j ) {
			totalUsed += (uint64_t)m->dynOverflowCursor[ slot ][ j ];
		}
		const uint64_t needed = totalUsed + (uint64_t)bytes + (uint64_t)align;
		uint32_t nextSize = m->dynSize ? m->dynSize : Q4M_DYN_MIN_BYTES;
		while ( (uint64_t)nextSize < needed && nextSize < Q4M_DYN_MAX_BYTES ) {
			nextSize <<= 1;
		}
		if ( nextSize > m->dynGrowTarget ) {
			m->dynGrowTarget = nextSize;
		}

		if ( m->dynOverflowCount[ slot ] > 0u ) {
			const uint32_t ci = m->dynOverflowCount[ slot ] - 1u;
			const size_t ovfOff = ( (size_t)m->dynOverflowCursor[ slot ][ ci ] + ( align - 1u ) ) & ~( align - 1u );
			if ( m->dynOverflowPtr[ slot ][ ci ] != NULL
					&& ovfOff + bytes <= (size_t)m->dynOverflowSize[ slot ][ ci ]
					&& ovfOff <= (size_t)Q4M_DYN_OFFSET_MASK ) {
				m->dynOverflowCursor[ slot ][ ci ] = (uint32_t)( ovfOff + bytes );
				if ( totalUsed + (uint64_t)bytes > m->ringHighWater ) {
					m->ringHighWater = totalUsed + (uint64_t)bytes;
				}
				if ( outOffset != NULL ) {
					*outOffset = ( ( ci + 1u ) << Q4M_DYN_CHUNK_SHIFT ) | (uint32_t)ovfOff;
				}
				return m->dynOverflowPtr[ slot ][ ci ] + ovfOff;
			}
		}

		if ( m->device && m->dynOverflowCount[ slot ] < Q4M_MAX_DYN_OVERFLOW && bytes <= (size_t)Q4M_DYN_OFFSET_MASK ) {
			size_t chunkBytes = 16u * 1024u * 1024u;
			if ( bytes > chunkBytes ) {
				chunkBytes = ( bytes + 65535u ) & ~(size_t)65535u;
			}
			if ( chunkBytes > (size_t)Q4M_DYN_OFFSET_MASK ) {
				chunkBytes = (size_t)Q4M_DYN_OFFSET_MASK;
			}
			const MTLResourceOptions opts = MTLResourceStorageModeShared | MTLResourceHazardTrackingModeUntracked;
			id<MTLBuffer> ovfBuf = [m->device newBufferWithLength:(NSUInteger)chunkBytes options:opts];
			if ( ovfBuf ) {
				const uint32_t ci = m->dynOverflowCount[ slot ]++;
				ovfBuf.label = [NSString stringWithFormat:@"q4m.dyn.ovf[%u][%u]", slot, ci];
				m->dynOverflowBuf[ slot ][ ci ] = ovfBuf;
				m->dynOverflowPtr[ slot ][ ci ] = static_cast<uint8_t *>( ovfBuf.contents );
				m->dynOverflowSize[ slot ][ ci ] = (uint32_t)chunkBytes;
				m->dynOverflowCursor[ slot ][ ci ] = (uint32_t)bytes;
				m->statsRingOverflows++;
				if ( totalUsed + (uint64_t)bytes > m->ringHighWater ) {
					m->ringHighWater = totalUsed + (uint64_t)bytes;
				}
				if ( outOffset != NULL ) {
					*outOffset = ( ( ci + 1u ) << Q4M_DYN_CHUNK_SHIFT );
				}
				return m->dynOverflowPtr[ slot ][ ci ];
			}
		}
		m->statsRingOverflows++;
		return NULL;
	}
	m->dynCursor[ slot ] = (uint32_t)( alignedOff + bytes );
	if ( (uint64_t)m->dynCursor[ slot ] > m->ringHighWater ) {
		m->ringHighWater = (uint64_t)m->dynCursor[ slot ];
	}
	if ( m->dynSize < Q4M_DYN_MAX_BYTES && m->dynCursor[ slot ] > ( m->dynSize - ( m->dynSize >> 2 ) ) ) {
		uint32_t nextSize = m->dynSize << 1;
		if ( nextSize > Q4M_DYN_MAX_BYTES ) {
			nextSize = Q4M_DYN_MAX_BYTES;
		}
		if ( nextSize > m->dynGrowTarget ) {
			m->dynGrowTarget = nextSize;
		}
	}
	if ( outOffset != NULL ) {
		*outOffset = (uint32_t)alignedOff;
	}
	return base + alignedOff;
}

uint32_t Q4M_Backend_AllocStaticBuffer( const void *data, size_t bytes, bool isIndex ) {
	Q4MRuntime *m = g_q4m;
	if ( !m || !m->device || data == NULL || bytes == 0u ) {
		return 0u;
	}
	@autoreleasepool {
		uint32_t handle = 0u;
		for ( uint32_t i = 1u; i < Q4M_MAX_STATIC_BUFS; i++ ) {
			if ( !m->staticBufs[ i ] ) {
				handle = i;
				break;
			}
		}
		if ( handle == 0u ) {
			return 0u;
		}

		const MTLResourceOptions privOpts = MTLResourceStorageModePrivate | MTLResourceHazardTrackingModeUntracked;
		id<MTLBuffer> dst = [m->device newBufferWithLength:(NSUInteger)bytes options:privOpts];
		if ( !dst ) {
			return 0u;
		}
		dst.label = isIndex ? [NSString stringWithFormat:@"q4m.static.ib[%u]", handle]
		                    : [NSString stringWithFormat:@"q4m.static.vb[%u]", handle];

		id<MTLBuffer> stage = nil;
		uint32_t stageOff = 0u;
		void *mapped = q4m_buffers_alloc_staging( m, bytes, 16u, &stage, &stageOff );
		if ( !mapped || !stage ) {
			return 0u;
		}
		memcpy( mapped, data, bytes );

		id<MTLBlitCommandEncoder> blit = q4m_buffers_ensure_upload_blit( m );
		if ( !blit ) {
			return 0u;
		}
		[blit copyFromBuffer:stage
		        sourceOffset:(NSUInteger)stageOff
		            toBuffer:dst
		   destinationOffset:0u
		                size:(NSUInteger)bytes];
		m->staticBufs[ handle ] = dst;
		return handle;
	}
}

void Q4M_Backend_FreeStaticBuffer( uint32_t handle ) {
	Q4MRuntime *m = g_q4m;
	if ( !m || handle == 0u || handle >= Q4M_MAX_STATIC_BUFS ) {
		return;
	}
	@autoreleasepool {
		if ( m->staticBufs[ handle ] ) {
			q4m_device_retire_object( m, m->staticBufs[ handle ] );
			m->staticBufs[ handle ] = nil;
		}
	}
}

void Q4M_Backend_FlushUploads( void ) {
	if ( g_q4m ) {
		q4m_buffers_flush_uploads( g_q4m, NO );
	}
}

void Q4M_Backend_WaitUploads( void ) {
	if ( g_q4m ) {
		q4m_buffers_flush_uploads( g_q4m, YES );
	}
}

#endif
