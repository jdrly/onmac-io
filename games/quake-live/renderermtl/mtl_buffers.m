#include "mtl_local.h"

static void mtl_alloc_geom_ring( MtlRuntime *m, uint32_t slotBytes ) {
	uint32_t i;

	if ( slotBytes < MTL_GEOM_BUFFER_DEFAULT ) {
		slotBytes = MTL_GEOM_BUFFER_DEFAULT;
	}
	if ( slotBytes > MTL_GEOM_BUFFER_MAX ) {
		slotBytes = MTL_GEOM_BUFFER_MAX;
	}

	vk.geometry_buffer_size = (VkDeviceSize)slotBytes;

	for ( i = 0; i < MTL_FRAME_SLOTS; i++ ) {
		m->geomBuf[i] = [m->device newBufferWithLength:(NSUInteger)slotBytes
		                                      options:( MTLResourceStorageModeShared |
		                                                MTLResourceHazardTrackingModeUntracked )];
		if ( !m->geomBuf[i] ) {
			ri.Error( ERR_FATAL, "renderermtl: failed to allocate geomBuf[%u] (%u bytes)",
				i, slotBytes );
		}
		m->geomBuf[i].label = [NSString stringWithFormat:@"qlm.geom[%u]", i];

		Com_Memset( &m->tess[i], 0, sizeof( m->tess[i] ) );
		m->tess[i].vertex_buffer = (__bridge VkBuffer)m->geomBuf[i];
		m->tess[i].vertex_buffer_ptr = (byte *)m->geomBuf[i].contents;
		m->tess[i].uniform_descriptor = (VkDescriptorSet)(uintptr_t)( i + 1 );
		m->tess[i].depth_range = DEPTH_RANGE_COUNT;
	}
	vk.cmd = &m->tess[m->frameSlot % MTL_FRAME_SLOTS];
}

void mtl_buffers_init( MtlRuntime *m ) {
	m->frameSem = dispatch_semaphore_create( (long)MTL_FRAME_SLOTS );
	m->frameSemHeld = NO;
	m->frameSlot = 0;
	m->lastSubmittedSlot = 0;
	m->frameDepth = 0;
	m->geomBufSizeNew = 0;
	m->vboBuf = nil;
	m->vboBytes = 0;
	m->vboBytesPeak = 0;

	mtl_alloc_geom_ring( m, MTL_GEOM_BUFFER_DEFAULT );

	m->dummyVtxBuf = [m->device newBufferWithLength:MTL_DUMMY_VTX_BYTES
	                                        options:( MTLResourceStorageModeShared |
	                                                  MTLResourceHazardTrackingModeUntracked )];
	if ( !m->dummyVtxBuf ) {
		ri.Error( ERR_FATAL, "renderermtl: failed to allocate dummyVtxBuf" );
	}
	m->dummyVtxBuf.label = @"qlm.dummyVtx";
	Com_Memset( m->dummyVtxBuf.contents, 0, MTL_DUMMY_VTX_BYTES );

	NSUInteger storageBytes = (NSUInteger)MAX_FLARES * (NSUInteger)vk.storage_alignment;
	if ( storageBytes < MTL_STORAGE_BYTES ) {
		storageBytes = MTL_STORAGE_BYTES;
	}
	m->storageBuf = [m->device newBufferWithLength:storageBytes
	                                       options:MTLResourceStorageModeShared];
	if ( !m->storageBuf ) {
		ri.Error( ERR_FATAL, "renderermtl: failed to allocate storageBuf" );
	}
	m->storageBuf.label = @"qlm.storage";
	Com_Memset( m->storageBuf.contents, 0, storageBytes );
	vk.storage.buffer_ptr = (byte *)m->storageBuf.contents;

	for ( uint32_t i = 0; i < MTL_FRAME_SLOTS; i++ ) {
		NSUInteger visBytes = (NSUInteger)MAX_FLARES * sizeof( uint64_t );
		m->visBuf[i] = [m->device newBufferWithLength:visBytes
		                                      options:MTLResourceStorageModeShared];
		if ( !m->visBuf[i] ) {
			ri.Error( ERR_FATAL, "renderermtl: failed to allocate visBuf[%u]", i );
		}
		m->visBuf[i].label = [NSString stringWithFormat:@"qlm.vis[%u]", i];
		Com_Memset( m->visBuf[i].contents, 0, visBytes );
		Com_Memset( m->slotVisMask[i], 0, sizeof( m->slotVisMask[i] ) );
		m->slotVisAny[i] = NO;
	}
}

void mtl_buffers_request_grow( MtlRuntime *m, uint64_t requiredBytes ) {
	uint64_t target;

	if ( !m ) {
		return;
	}
	if ( (uint64_t)vk.geometry_buffer_size >= MTL_GEOM_BUFFER_MAX ) {
		if ( !m->geomCapWarned ) {
			m->geomCapWarned = YES;
			ri.Printf( PRINT_WARNING,
				"renderermtl: dynamic geometry ring hit hard cap (%u MB/slot, needed %llu bytes); dropping overflowing draw\n",
				MTL_GEOM_BUFFER_MAX / ( 1024u * 1024u ),
				(unsigned long long)requiredBytes );
		}
		return;
	}
	target = (uint64_t)vk.geometry_buffer_size;
	if ( target == 0 ) {
		target = MTL_GEOM_BUFFER_DEFAULT;
	}
	while ( target < requiredBytes && target < MTL_GEOM_BUFFER_MAX ) {
		target <<= 1;
	}
	if ( target > MTL_GEOM_BUFFER_MAX ) {
		target = MTL_GEOM_BUFFER_MAX;
	}
	if ( target > (uint64_t)vk.geometry_buffer_size && target > m->geomBufSizeNew ) {
		m->geomBufSizeNew = (uint32_t)target;
	}
}

static void mtl_buffers_grow_if_needed( MtlRuntime *m ) {
	uint32_t nextSize;

	if ( !m || m->geomBufSizeNew == 0 ) {
		return;
	}
	nextSize = m->geomBufSizeNew;
	m->geomBufSizeNew = 0;

	if ( nextSize <= (uint32_t)vk.geometry_buffer_size ) {
		return;
	}

	vk_wait_idle();
	for ( uint32_t i = 0; i < MTL_FRAME_SLOTS; i++ ) {
		m->geomBuf[i] = nil;
	}
	mtl_alloc_geom_ring( m, nextSize );
	ri.Printf( PRINT_DEVELOPER, "renderermtl: geometry ring grown to %u KB/slot\n",
		nextSize / 1024u );
}

static void mtl_buffers_wait_last_present( MtlRuntime *m ) {
	id<MTLCommandBuffer> cb;

	if ( !m ) {
		return;
	}
	pthread_mutex_lock( &m->asyncLock );
	cb = m->lastPresentCB;
	m->lastPresentCB = nil;
	pthread_mutex_unlock( &m->asyncLock );

	if ( cb ) {
		[cb waitUntilCompleted];
	}
}

static void mtl_finish_partial_locked( MtlRuntime *m ) {
	if ( m->asyncPartial ) {
		m->asyncPartial = NO;
		pthread_cond_broadcast( &m->asyncCond );
	}
}

void mtl_discard_frame( MtlRuntime *m ) {
	pthread_mutex_lock( &m->asyncLock );
	mtl_finish_partial_locked( m );
	pthread_mutex_unlock( &m->asyncLock );
	mtl_end_render_pass_ex( m, NO, NO, NO );
	m->activeCB = nil;
	mtl_draw_reset_frame_state( m );
	if ( m->frameSemHeld && m->frameSem ) {
		dispatch_semaphore_signal( m->frameSem );
		m->frameSemHeld = NO;
	}
	m->frameDepth = 0;
	vk.renderPassIndex = RENDER_PASS_MAIN;
}

void mtl_buffers_shutdown( MtlRuntime *m ) {
	uint32_t i;

	if ( !m ) {
		return;
	}

	mtl_discard_frame( m );
	vk_wait_idle();

	if ( m->frameSem ) {
		for ( i = 0; i < MTL_FRAME_SLOTS; i++ ) {
			dispatch_semaphore_wait( m->frameSem, DISPATCH_TIME_FOREVER );
		}
		for ( i = 0; i < MTL_FRAME_SLOTS; i++ ) {
			dispatch_semaphore_signal( m->frameSem );
		}
	}

	mtl_present_log_stats_if_due( m, YES );
	m->vboBuf = nil;
	m->vboBytes = 0;
	m->dummyVtxBuf = nil;
	for ( i = 0; i < MTL_FRAME_SLOTS; i++ ) {
		m->visBuf[i] = nil;
		m->slotVisAny[i] = NO;
		Com_Memset( m->slotVisMask[i], 0, sizeof( m->slotVisMask[i] ) );
	}
	vk.vbo.vertex_buffer = VK_NULL_HANDLE;
}

void vk_wait_idle( void ) {
	MtlRuntime *m = g_mtl;
	uint32_t i;

	if ( !m ) {
		return;
	}
	for ( i = 0; i < MTL_FRAME_SLOTS; i++ ) {
		id<MTLCommandBuffer> cb = m->slotGameCB[i];
		m->slotGameCB[i] = nil;
		if ( cb ) {
			[cb waitUntilCompleted];
		}
	}
	mtl_buffers_wait_last_present( m );
}

void vk_queue_wait_idle( void ) {
	vk_wait_idle();
}

static qboolean mtl_find_screenmap_drawsurfs( void ) {
	const void *curCmd;
	const drawBufferCommand_t *db_cmd;
	const drawSurfsCommand_t *ds_cmd;

	if ( !backEndData ) {
		return qfalse;
	}
	curCmd = &backEndData->commands.cmds;
	for ( ;; ) {
		curCmd = PADP( curCmd, sizeof( void * ) );
		switch ( *(const int *)curCmd ) {
			case RC_DRAW_BUFFER:
				db_cmd = (const drawBufferCommand_t *)curCmd;
				curCmd = (const void *)( db_cmd + 1 );
				break;
			case RC_DRAW_SURFS:
				ds_cmd = (const drawSurfsCommand_t *)curCmd;
				return ds_cmd->refdef.needScreenMap;
			default:
				return qfalse;
		}
	}
}

id<MTLRenderCommandEncoder> mtl_ensure_render_pass( MtlRuntime *m ) {
	if ( !m || !m->activeCB ) {
		return nil;
	}
	if ( m->activeEncoder ) {
		return m->activeEncoder;
	}

	@autoreleasepool {
		MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
		BOOL isScreenMap = ( vk.renderPassIndex == RENDER_PASS_SCREENMAP && m->screenMapColor != nil );
		id<MTLTexture> colorTex = isScreenMap ? m->screenMapColor : m->color[m->frameSlot];
		id<MTLTexture> msaaTex = isScreenMap ? m->screenMapColorMsaa : m->msaaColor;
		id<MTLTexture> depthTex = isScreenMap ? m->screenMapDepth : m->depth;
		BOOL depthMemless = isScreenMap ? m->screenMapDepthMemoryless : m->depthMemoryless;

		if ( !colorTex || !depthTex ) {
			return nil;
		}

		if ( isScreenMap ) {
			m->passWidth = m->screenMapWidth;
			m->passHeight = m->screenMapHeight;
			m->renderScaleX = ( glConfig.vidWidth > 0 ) ? ( (float)m->passWidth / (float)glConfig.vidWidth ) : 1.0f;
			m->renderScaleY = ( glConfig.vidHeight > 0 ) ? ( (float)m->passHeight / (float)glConfig.vidHeight ) : 1.0f;
		} else {
			m->passWidth = m->renderWidth;
			m->passHeight = m->renderHeight;
			m->renderScaleX = 1.0f;
			m->renderScaleY = 1.0f;
		}

		BOOL clearColorNow = ( ( isScreenMap ? !m->screenMapDrawn : !m->colorDrawn ) || m->pendingClearColor ) ? YES : NO;
		MTLClearColor cc = m->clearColor;
		if ( clearColorNow && !m->pendingClearColorExplicit && !isScreenMap &&
		     r_fastsky && r_fastsky->integer && r_fastSkyColor ) {
			int c = r_fastSkyColor->integer;
			cc = MTLClearColorMake(
				(double)( ( c >> 16 ) & 0xff ) / 255.0,
				(double)( ( c >> 8 ) & 0xff ) / 255.0,
				(double)( c & 0xff ) / 255.0,
				1.0 );
		}

		if ( msaaTex ) {
			rpd.colorAttachments[0].texture = msaaTex;
			rpd.colorAttachments[0].resolveTexture = colorTex;
			rpd.colorAttachments[0].storeAction = MTLStoreActionUnknown;
		} else {
			rpd.colorAttachments[0].texture = colorTex;
			rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
		}
		rpd.colorAttachments[0].loadAction = clearColorNow ? MTLLoadActionClear : MTLLoadActionLoad;
		rpd.colorAttachments[0].clearColor = cc;

		rpd.depthAttachment.texture = depthTex;
		rpd.depthAttachment.loadAction = ( depthMemless || m->pendingClearDepth ) ? MTLLoadActionClear : MTLLoadActionLoad;
		rpd.depthAttachment.clearDepth = m->clearDepth;
		rpd.depthAttachment.storeAction = depthMemless ? MTLStoreActionDontCare : MTLStoreActionUnknown;

		rpd.stencilAttachment.texture = depthTex;
		rpd.stencilAttachment.loadAction = ( depthMemless || m->pendingClearStencil ) ? MTLLoadActionClear : MTLLoadActionLoad;
		rpd.stencilAttachment.clearStencil = m->clearStencil;
		rpd.stencilAttachment.storeAction = depthMemless ? MTLStoreActionDontCare : MTLStoreActionUnknown;

		BOOL wantVis = ( !isScreenMap && r_flares && r_flares->integer && m->visBuf[m->frameSlot] ) ? YES : NO;
		if ( wantVis ) {
			rpd.visibilityResultBuffer = m->visBuf[m->frameSlot];
		}

		if ( depthMemless || m->pendingClearDepth ) {
			vk_world.dirty_depth_attachment = 0;
		}
		m->pendingClearColor = NO;
		m->pendingClearColorExplicit = NO;
		m->pendingClearDepth = NO;
		m->pendingClearStencil = NO;
		if ( isScreenMap ) {
			if ( !m->screenMapDrawn ) {
				m->screenMapPasses++;
			}
			m->screenMapDrawn = YES;
		} else {
			m->colorDrawn = YES;
		}

		mtl_draw_reset_encoder_cache( m );
		m->activeEncoder = [m->activeCB renderCommandEncoderWithDescriptor:rpd];
		if ( m->activeEncoder ) {
			m->encHasMsaa = ( msaaTex != nil ) ? YES : NO;
			m->encIsScreenMap = isScreenMap;
			m->encDepthMemoryless = depthMemless;
			m->encHasVisBuf = wantVis;
		}
	}
	return m->activeEncoder;
}

void mtl_end_render_pass_ex( MtlRuntime *m, BOOL storeDepth, BOOL storeStencil, BOOL storeMsaa ) {
	if ( !m || !m->activeEncoder ) {
		return;
	}
	if ( m->encHasMsaa ) {
		[m->activeEncoder setColorStoreAction:( storeMsaa
			? MTLStoreActionStoreAndMultisampleResolve
			: MTLStoreActionMultisampleResolve ) atIndex:0];
	}
	if ( !m->encDepthMemoryless ) {
		[m->activeEncoder setDepthStoreAction:( storeDepth ? MTLStoreActionStore : MTLStoreActionDontCare )];
		[m->activeEncoder setStencilStoreAction:( storeStencil ? MTLStoreActionStore : MTLStoreActionDontCare )];
	}
	[m->activeEncoder endEncoding];
	m->activeEncoder = nil;
	m->encHasMsaa = NO;
	m->encIsScreenMap = NO;
	m->encDepthMemoryless = NO;
	m->encHasVisBuf = NO;
	mtl_draw_reset_encoder_cache( m );
}

void vk_begin_main_render_pass( void ) {
	MtlRuntime *m = g_mtl;

	if ( m ) {
		if ( vk.renderPassIndex == RENDER_PASS_SCREENMAP && m->activeCB &&
		     !m->screenMapDrawn && m->screenMapColor ) {
			(void)mtl_ensure_render_pass( m );
		}
		mtl_end_render_pass_ex( m, NO, NO, NO );
		vk.renderPassIndex = RENDER_PASS_MAIN;
		m->passWidth = m->renderWidth;
		m->passHeight = m->renderHeight;
		m->renderScaleX = 1.0f;
		m->renderScaleY = 1.0f;
		if ( !m->colorDrawn ) {
			m->pendingClearColor = YES;
			m->pendingClearColorExplicit = NO;
		}
		m->pendingClearDepth = YES;
		m->clearDepth = 0.0;
		m->pendingClearStencil = YES;
		m->clearStencil = 0;
		vk_world.dirty_depth_attachment = 0;
	} else {
		vk.renderPassIndex = RENDER_PASS_MAIN;
	}
}

void vk_end_render_pass( void ) {
	MtlRuntime *m = g_mtl;

	if ( m && m->encIsScreenMap ) {
		mtl_end_render_pass_ex( m, NO, NO, NO );
		return;
	}
	mtl_end_render_pass_ex( m, YES, YES, YES );
}

void vk_clear_color( const vec4_t color ) {
	MtlRuntime *m = g_mtl;

	if ( !m || !color ) {
		return;
	}
	m->clearColor = MTLClearColorMake( (double)color[0], (double)color[1], (double)color[2], (double)color[3] );
	m->pendingClearColor = YES;
	m->pendingClearColorExplicit = YES;
	if ( m->activeEncoder ) {
		mtl_end_render_pass_ex( m, YES, YES, NO );
	}
}

void vk_clear_depth( qboolean clear_stencil ) {
	MtlRuntime *m = g_mtl;

	if ( !m || !vk.active ) {
		return;
	}
	if ( vk_world.dirty_depth_attachment == 0 ) {
		return;
	}
	m->clearDepth = 0.0;
	m->pendingClearDepth = YES;
	if ( clear_stencil || m->depthMemoryless || !r_shadows || r_shadows->integer != 2 ) {
		m->clearStencil = 0;
		m->pendingClearStencil = YES;
		clear_stencil = qtrue;
	}
	vk_world.dirty_depth_attachment = 0;
	if ( m->activeEncoder ) {
		mtl_end_render_pass_ex( m, NO, clear_stencil ? NO : YES, YES );
	}
}

void vk_begin_frame( void ) {
	MtlRuntime *m = g_mtl;

	if ( !m || !m->queue ) {
		return;
	}
	if ( m->frameDepth++ > 0 ) {
		return;
	}

	@autoreleasepool {
		dispatch_semaphore_wait( m->frameSem, DISPATCH_TIME_FOREVER );
		m->frameSemHeld = YES;

		if ( m->geomBufSizeNew > 0 ) {
			mtl_buffers_grow_if_needed( m );
		}

		uint32_t slot = m->frameSlot;
		if ( m->slotGameCB[slot] ) {
			[m->slotGameCB[slot] waitUntilCompleted];
			m->slotGameCB[slot] = nil;
		}
		m->slotSubmitTime[slot] = 0.0;
		m->frameBeginTime = CACurrentMediaTime();

		mtl_image_begin_slot( m, slot );

		vk.cmd = &m->tess[slot];
		vk.cmd->vertex_buffer_offset = 0;
		vk.cmd->uniform_read_offset = 0;
		vk.cmd->depth_range = DEPTH_RANGE_COUNT;
		vk.cmd->waitForFence = qtrue;

		mtl_draw_reset_frame_state( m );

		m->activeCB = [m->queue commandBuffer];
		if ( !m->activeCB ) {
			dispatch_semaphore_signal( m->frameSem );
			m->frameSemHeld = NO;
			m->frameDepth = 0;
			return;
		}
		m->activeCB.label = [NSString stringWithFormat:@"qlm.frame[%u]", slot];
		m->activeEncoder = nil;
		m->encHasMsaa = NO;
		m->encIsScreenMap = NO;
		m->encDepthMemoryless = NO;
		m->encHasVisBuf = NO;
		m->colorDrawn = NO;
		m->screenMapDrawn = NO;
		m->captureRendered = NO;
		m->bloomFused = NO;
		m->bloomFusedTex = nil;
		m->bloomRectCount[0] = 0;
		m->bloomRectCount[1] = 0;
		m->slotVisAny[slot] = NO;
		Com_Memset( m->slotVisMask[slot], 0, sizeof( m->slotVisMask[slot] ) );
		if ( m->visBuf[slot] ) {
			Com_Memset( m->visBuf[slot].contents, 0, (size_t)MAX_FLARES * sizeof( uint64_t ) );
		}
		m->pendingClearColor = YES;
		m->pendingClearColorExplicit = NO;
		m->clearColor = MTLClearColorMake( 0.0, 0.0, 0.0, 1.0 );
		m->pendingClearDepth = YES;
		m->clearDepth = 0.0;
		m->pendingClearStencil = YES;
		m->clearStencil = 0;
		vk_world.dirty_depth_attachment = 0;
		backEnd.screenMapDone = qfalse;

		RB_Font_RecordUpload();

		if ( mtl_find_screenmap_drawsurfs() && m->screenMapColor != nil ) {
			vk.renderPassIndex = RENDER_PASS_SCREENMAP;
			m->passWidth = m->screenMapWidth;
			m->passHeight = m->screenMapHeight;
			m->renderScaleX = ( glConfig.vidWidth > 0 ) ? ( (float)m->passWidth / (float)glConfig.vidWidth ) : 1.0f;
			m->renderScaleY = ( glConfig.vidHeight > 0 ) ? ( (float)m->passHeight / (float)glConfig.vidHeight ) : 1.0f;
		} else {
			vk.renderPassIndex = RENDER_PASS_MAIN;
			m->passWidth = m->renderWidth;
			m->passHeight = m->renderHeight;
			m->renderScaleX = 1.0f;
			m->renderScaleY = 1.0f;
		}
	}
}

void vk_end_frame( void ) {
	MtlRuntime *m = g_mtl;

	if ( !m || m->frameDepth == 0 ) {
		return;
	}
	if ( --m->frameDepth > 0 ) {
		return;
	}

	@autoreleasepool {
		uint32_t slot = m->frameSlot;

		if ( vk.cmd ) {
			if ( vk.cmd->vertex_buffer_offset > vk.stats.vertex_buffer_max ) {
				vk.stats.vertex_buffer_max = vk.cmd->vertex_buffer_offset;
			}
			if ( (uint64_t)vk.cmd->vertex_buffer_offset > m->geomHighWater ) {
				m->geomHighWater = (uint64_t)vk.cmd->vertex_buffer_offset;
			}
			if ( (uint64_t)PAD( vk.cmd->vertex_buffer_offset, vk.uniform_alignment ) +
			     (uint64_t)vk.uniform_item_size > (uint64_t)vk.geometry_buffer_size ) {
				mtl_buffers_request_grow( m,
					(uint64_t)PAD( vk.cmd->vertex_buffer_offset, vk.uniform_alignment ) +
					(uint64_t)vk.uniform_item_size );
			}
		}
		if ( m->framePushSize > vk.stats.push_size_max ) {
			vk.stats.push_size_max = m->framePushSize;
		}

		if ( m->geomBufSizeNew > 0 ) {
			mtl_discard_frame( m );
			mtl_buffers_grow_if_needed( m );
			return;
		}

		if ( m->activeCB && vk.fboActive && r_bloom && r_bloom->integer &&
		     ( !r_bloomActive || !r_bloomActive->integer ) ) {
			vk_bloom();
		}

		if ( m->encIsScreenMap ) {
			mtl_end_render_pass_ex( m, NO, NO, NO );
			vk.renderPassIndex = RENDER_PASS_MAIN;
		} else if ( vk.renderPassIndex == RENDER_PASS_SCREENMAP ) {
			vk.renderPassIndex = RENDER_PASS_MAIN;
		}

		if ( m->activeCB && ( !m->colorDrawn || m->pendingClearColor ) ) {
			(void)mtl_ensure_render_pass( m );
		}

		BOOL neutral = mtl_ui_neutral() ? YES : NO;
		BOOL bloomFused = ( vk.fboActive && !neutral && m->bloomFused &&
		                    m->bloomFusedTex && m->qlBloomGammaPipeline ) ? YES : NO;
		BOOL wantCapture = ( m->activeCB && vk.fboActive && backEnd.screenshotMask &&
		                     m->capture && m->color[slot] ) ? YES : NO;
		BOOL wantPresent = ( m->activeCB && m->color[slot] &&
		                     ( ( !m->offscreen && m->layer ) || m->forcePresentPass ) ) ? YES : NO;
		BOOL needPresentPass = wantPresent ? mtl_present_pass_needed( m, neutral, bloomFused ) : NO;
		BOOL captureMatchesRender = ( m->captureWidth == m->renderWidth &&
		                              m->captureHeight == m->renderHeight &&
		                              m->captureFormat == m->colorFormat ) ? YES : NO;
		BOOL didInplaceGamma = NO;

		if ( needPresentPass &&
		     ( !wantCapture || captureMatchesRender ) &&
		     mtl_present_inplace_ok( m, neutral, bloomFused ) ) {
			id<MTLRenderPipelineState> inplacePso = neutral
				? m->gammaInplaceNeutralPipeline
				: m->gammaInplacePipeline;
			id<MTLRenderCommandEncoder> enc = mtl_ensure_render_pass( m );
			if ( enc && inplacePso && m->postDepthDisabledDss ) {
				[enc setRenderPipelineState:inplacePso];
				[enc setDepthStencilState:m->postDepthDisabledDss];
				[enc setCullMode:MTLCullModeNone];
				[enc setTriangleFillMode:MTLTriangleFillModeFill];
				[enc setDepthBias:0.0f slopeScale:0.0f clamp:0.0f];
				[enc setViewport:(MTLViewport){ 0.0, 0.0, (double)m->renderWidth, (double)m->renderHeight, 0.0, 1.0 }];
				[enc setScissorRect:(MTLScissorRect){ 0, 0, (NSUInteger)m->renderWidth, (NSUInteger)m->renderHeight }];
				[enc drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
				m->presentPassInplace++;
				didInplaceGamma = YES;
			}
		}

		mtl_end_render_pass_ex( m, NO, NO, NO );

		if ( wantCapture && !didInplaceGamma ) {
			if ( bloomFused && m->qlBloomCapturePipeline ) {
				mtl_post_encode_bloom_gamma( m, m->activeCB, m->color[slot], m->bloomFusedTex,
				                             m->capture, m->qlBloomCapturePipeline,
				                             m->captureWidth, m->captureHeight );
				m->captureRendered = YES;
			} else {
				id<MTLRenderPipelineState> capPso = ( neutral && m->captureNeutralPipeline )
					? m->captureNeutralPipeline
					: m->capturePipeline;
				if ( capPso ) {
					mtl_encode_post_quad( m, m->activeCB, m->color[slot], m->capture, capPso,
					                      m->captureWidth, m->captureHeight, NO, NO );
					m->captureRendered = YES;
				}
			}
		}

		id<MTLTexture> presentSrc = m->color[slot];
		if ( wantPresent ) {
			if ( didInplaceGamma ) {
				presentSrc = m->color[slot];
			} else if ( needPresentPass ) {
				id<MTLTexture> dst = mtl_ensure_present_color( m, slot );
				if ( dst ) {
					if ( bloomFused ) {
						mtl_post_encode_bloom_gamma( m, m->activeCB, m->color[slot], m->bloomFusedTex,
						                             dst, m->qlBloomGammaPipeline,
						                             (uint32_t)dst.width, (uint32_t)dst.height );
						presentSrc = dst;
						m->presentPassDraws++;
					} else {
						id<MTLRenderPipelineState> pso = vk.fboActive
							? ( ( neutral && m->gammaNeutralPipeline ) ? m->gammaNeutralPipeline : m->gammaPipeline )
							: m->copyPipeline;
						if ( pso ) {
							mtl_encode_post_quad( m, m->activeCB, m->color[slot], dst, pso,
							                      (uint32_t)dst.width, (uint32_t)dst.height,
							                      mtl_use_letterbox(), mtl_use_nearest_scale() );
							presentSrc = dst;
							m->presentPassDraws++;
						}
					}
				}
			} else {
				m->presentPassBypass++;
			}
		}
		m->slotPresentTex[slot] = presentSrc;
		m->bloomFused = NO;
		m->bloomFusedTex = nil;

		id<MTLCommandBuffer> cb = m->activeCB;
		m->activeCB = nil;
		m->lastSubmittedSlot = slot;
		m->frameSlot = ( slot + 1u ) % MTL_FRAME_SLOTS;

		if ( cb ) {
			dispatch_semaphore_t sem = m->frameSem;
			__weak MtlRuntime *weakM = m;
			BOOL offscreen = m->offscreen;
			double submitTime = CACurrentMediaTime();
			uintptr_t texId = (uintptr_t)(__bridge void *)m->color[slot];
			BOOL hasVis = m->slotVisAny[slot];
			id<MTLBuffer> visB = hasVis ? m->visBuf[slot] : nil;
			id<MTLBuffer> storageB = hasVis ? m->storageBuf : nil;
			uint32_t storageAlign = vk.storage_alignment;
			_Static_assert( MTL_FLARE_MASK_WORDS == 4,
			                "visW0..visW3 capture assumes 4 x 64-bit flare mask words" );
			uint64_t visW0 = hasVis ? m->slotVisMask[slot][0] : 0ull;
			uint64_t visW1 = hasVis ? m->slotVisMask[slot][1] : 0ull;
			uint64_t visW2 = hasVis ? m->slotVisMask[slot][2] : 0ull;
			uint64_t visW3 = hasVis ? m->slotVisMask[slot][3] : 0ull;

			m->slotSubmitTime[slot] = submitTime;
			m->frameSemHeld = NO;
			[cb addCompletedHandler:^( id<MTLCommandBuffer> completed ) {
				MtlRuntime *live = weakM;
				if ( completed.status == MTLCommandBufferStatusError ) {
					NSError *cbErr = completed.error;
					fprintf( stderr, "renderermtl: command buffer error: %s\n",
						cbErr ? cbErr.localizedDescription.UTF8String : "unknown" );
				}
				if ( hasVis && visB && storageB && storageAlign >= sizeof( uint32_t ) ) {
					const uint64_t *src = (const uint64_t *)visB.contents;
					byte *dstBase = (byte *)storageB.contents;
					const uint64_t words[4] = { visW0, visW1, visW2, visW3 };
					NSUInteger maxDst = storageB.length;
					for ( uint32_t w = 0; w < 4u; w++ ) {
						uint64_t bits = words[w];
						while ( bits ) {
							uint32_t bit = (uint32_t)__builtin_ctzll( bits );
							bits &= ( bits - 1ull );
							uint32_t idx = w * 64u + bit;
							if ( idx < MAX_FLARES ) {
								NSUInteger off = (NSUInteger)idx * (NSUInteger)storageAlign;
								if ( off + sizeof( uint32_t ) <= maxDst ) {
									uint32_t visVal = ( src[idx] != 0ull ) ? 1u : 0u;
									atomic_store_explicit( (_Atomic uint32_t *)(void *)( dstBase + off ),
									                       visVal, memory_order_relaxed );
								}
							}
						}
					}
				}
				double gpu = completed.GPUEndTime - completed.GPUStartTime;
				if ( live ) {
					if ( gpu > 0.0 ) {
						mtl_present_record_gpu_time( live, gpu );
					}
					if ( offscreen ) {
						mtl_present_notify_offscreen_complete( live, submitTime, texId );
					}
				}
				dispatch_semaphore_signal( sem );
			}];

			m->slotGameCB[slot] = cb;
			pthread_mutex_lock( &m->asyncLock );
			[cb commit];
			mtl_finish_partial_locked( m );
			pthread_mutex_unlock( &m->asyncLock );

			if ( m->frameBeginTime > 0.0 ) {
				mtl_present_record_submit_time( m, CACurrentMediaTime() - m->frameBeginTime );
			}

			RB_Font_UploadSubmitted();
			m->framesRendered++;
		} else {
			mtl_discard_frame( m );
			return;
		}

		mtl_draw_reset_frame_state( m );
		vk.renderPassIndex = RENDER_PASS_MAIN;
	}
}

uint32_t vk_tess_index( uint32_t numIndexes, const void *src ) {
	MtlRuntime *m = g_mtl;
	uint32_t offset;
	uint32_t size;

	if ( !m || !vk.cmd || !vk.cmd->vertex_buffer_ptr ) {
		return ~0U;
	}
	offset = ( vk.cmd->vertex_buffer_offset + 3u ) & ~3u;
	size = numIndexes * (uint32_t)sizeof( tess.indexes[0] );
	if ( (uint64_t)offset + (uint64_t)size > (uint64_t)vk.geometry_buffer_size ) {
		mtl_buffers_request_grow( m, (uint64_t)offset + (uint64_t)size );
		return ~0U;
	}
	if ( src && size > 0 ) {
		Com_Memcpy( vk.cmd->vertex_buffer_ptr + offset, src, size );
	}
	vk.cmd->vertex_buffer_offset = offset + size;
	return offset;
}

qboolean vk_alloc_vbo( const byte *vbo_data, int vbo_size ) {
	MtlRuntime *m = g_mtl;

	if ( !m || !m->device || !m->queue || !vbo_data || vbo_size <= 0 ) {
		return qfalse;
	}
	if ( (uint64_t)vbo_size > (uint64_t)m->device.maxBufferLength ) {
		ri.Printf( PRINT_WARNING, "renderermtl: static VBO size %d exceeds maxBufferLength (%llu)\n",
			vbo_size, (unsigned long long)m->device.maxBufferLength );
		vk.vbo.vertex_buffer = VK_NULL_HANDLE;
		return qfalse;
	}

	@autoreleasepool {
		if ( m->vboBuf ) {
			id<MTLBuffer> oldVbo = m->vboBuf;
			for ( uint32_t i = 0; i < 8u; i++ ) {
				if ( m->vtxBuf[i] == oldVbo ) {
					m->vtxBuf[i] = nil;
					m->vtxOff[i] = 0;
					m->vtxValidMask &= ~( 1u << i );
				}
				if ( m->encVtxBuf[i] == oldVbo ) {
					m->encVtxBuf[i] = nil;
					m->encVtxOff[i] = ~0u;
				}
			}
			if ( m->idxBuf == oldVbo ) {
				m->idxBuf = nil;
				m->idxOff = 0;
			}
			if ( !m->activeCB ) {
				vk_wait_idle();
			} else {
				mtl_image_retire_object( m, oldVbo );
			}
			m->vboBuf = nil;
			m->vboBytes = 0;
			vk.vbo.vertex_buffer = VK_NULL_HANDLE;
		}

		NSUInteger allocSize = (NSUInteger)vbo_size;
		MTLResourceOptions privOpts = MTLResourceStorageModePrivate | MTLResourceHazardTrackingModeUntracked;
		id<MTLBuffer> privBuf = [m->device newBufferWithLength:allocSize options:privOpts];
		if ( !privBuf ) {
			ri.Printf( PRINT_WARNING, "renderermtl: failed allocating private static VBO (%d bytes)\n", vbo_size );
			return qfalse;
		}
		privBuf.label = @"qlm.world.vbo";

		id<MTLBuffer> stageBuf = [m->device newBufferWithBytes:vbo_data
		                                                length:allocSize
		                                               options:MTLResourceStorageModeShared];
		if ( !stageBuf ) {
			ri.Printf( PRINT_WARNING, "renderermtl: failed allocating static VBO staging buffer (%d bytes)\n", vbo_size );
			return qfalse;
		}
		stageBuf.label = @"qlm.world.vbo.staging";

		id<MTLCommandBuffer> cb = [m->queue commandBuffer];
		if ( !cb ) {
			return qfalse;
		}
		cb.label = @"qlm.uploadVbo";

		id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
		if ( !blit ) {
			return qfalse;
		}
		[blit copyFromBuffer:stageBuf
		        sourceOffset:0
		            toBuffer:privBuf
		   destinationOffset:0
		                size:allocSize];
		[blit endEncoding];

		[cb commit];
		[cb waitUntilCompleted];
		if ( cb.status != MTLCommandBufferStatusCompleted ) {
			ri.Printf( PRINT_WARNING, "renderermtl: static VBO blit upload failed (status=%ld)\n",
				(long)cb.status );
			return qfalse;
		}

		m->vboBuf = privBuf;
		m->vboBytes = (uint32_t)allocSize;
		if ( m->vboBytes > m->vboBytesPeak ) {
			m->vboBytesPeak = m->vboBytes;
		}
		m->vboAllocs++;
		vk.vbo.vertex_buffer = (__bridge VkBuffer)m->vboBuf;
		ri.Printf( PRINT_DEVELOPER, "renderermtl: uploaded static world VBO/IBO (%u bytes, private untracked)\n",
			(unsigned int)allocSize );
		return qtrue;
	}
}
