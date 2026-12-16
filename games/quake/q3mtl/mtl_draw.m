#include "mtl_local.h"

void mtl_draw_reset_encoder_cache( MtlRuntime *m ) {
	uint32_t i;

	if ( !m ) {
		return;
	}
	m->encStateInit = NO;
	m->encPso = nil;
	m->encDss = nil;
	m->encCullMode = (MTLCullMode)0xFF;
	m->encFillMode = (MTLTriangleFillMode)0xFF;
	m->encDepthBias = 0.0f;
	m->encDepthSlope = 0.0f;
	m->encStencilRef = 0xFFFFFFFFu;
	m->encMvpUploaded = NO;
	m->encUniformBuf = nil;
	m->encUniformOff = ~0u;
	for ( i = 0; i < 8u; i++ ) {
		m->encVtxBuf[i] = nil;
		m->encVtxOff[i] = ~0u;
	}
	for ( i = 0; i < 4u; i++ ) {
		m->encTex[i] = nil;
		m->encSampler[i] = nil;
	}
	m->encViewportValid = NO;
}

void mtl_draw_reset_frame_state( MtlRuntime *m ) {
	uint32_t i;

	if ( !m ) {
		return;
	}
	m->currentPipeline = 0;
	m->currentPipelineValid = NO;
	m->mvpValid = NO;
	m->framePushSize = 0;
	m->vtxValidMask = 0;
	m->drawOverflowed = NO;
	for ( i = 0; i < 8u; i++ ) {
		m->vtxBuf[i] = nil;
		m->vtxOff[i] = 0;
		m->vtxCount[i] = 0;
	}
	m->idxBuf = nil;
	m->idxOff = 0;
	m->numIndexes = 0;
	for ( i = 0; i < VK_DESC_COUNT; i++ ) {
		m->descCurrent[i] = VK_NULL_HANDLE;
	}
	m->descUniformOffset = 0;
	m->descUniformSet = NO;
	mtl_draw_reset_encoder_cache( m );
}

static void mtl_compute_mvp( float *mvp ) {
	if ( backEnd.projection2D ) {
		float w = ( glConfig.vidWidth > 0 ) ? (float)glConfig.vidWidth : 1.0f;
		float h = ( glConfig.vidHeight > 0 ) ? (float)glConfig.vidHeight : 1.0f;

		mvp[0]  =  2.0f / w; mvp[1]  =  0.0f;     mvp[2]  = 0.0f; mvp[3]  = 0.0f;
		mvp[4]  =  0.0f;     mvp[5]  = -2.0f / h; mvp[6]  = 0.0f; mvp[7]  = 0.0f;
		mvp[8]  =  0.0f;     mvp[9]  =  0.0f;     mvp[10] = 0.0f; mvp[11] = 0.0f;
		mvp[12] = -1.0f;     mvp[13] =  1.0f;     mvp[14] = 1.0f; mvp[15] = 1.0f;
	} else {
		myGlMultMatrix( vk_world.modelview_transform, backEnd.viewParms.projectionMatrix, mvp );
	}
}

void vk_update_mvp( const float *mat ) {
	MtlRuntime *m = g_mtl;

	if ( !m ) {
		return;
	}
	if ( mat ) {
		Com_Memcpy( m->currentMvp, mat, sizeof( m->currentMvp ) );
		m->currentMvp[1]  = -m->currentMvp[1];
		m->currentMvp[5]  = -m->currentMvp[5];
		m->currentMvp[9]  = -m->currentMvp[9];
		m->currentMvp[13] = -m->currentMvp[13];
	} else {
		mtl_compute_mvp( m->currentMvp );
	}
	m->mvpValid = YES;
	m->encMvpUploaded = NO;
	m->framePushSize += (uint32_t)sizeof( m->currentMvp );
}

static void mtl_compute_viewport_rect( MtlRuntime *m, VkRect2D *r ) {
	if ( backEnd.projection2D ) {
		r->offset.x = 0;
		r->offset.y = 0;
		r->extent.width = m->passWidth;
		r->extent.height = m->passHeight;
	} else {
		float vw = ( backEnd.viewParms.viewportWidth > 0 ) ? (float)backEnd.viewParms.viewportWidth : 0.0f;
		float vh = ( backEnd.viewParms.viewportHeight > 0 ) ? (float)backEnd.viewParms.viewportHeight : 0.0f;
		r->offset.x = (int32_t)( (float)backEnd.viewParms.viewportX * m->renderScaleX );
		r->offset.y = (int32_t)( (float)m->passHeight -
			(float)( backEnd.viewParms.viewportY + backEnd.viewParms.viewportHeight ) * m->renderScaleY );
		r->extent.width = (uint32_t)( vw * m->renderScaleX );
		r->extent.height = (uint32_t)( vh * m->renderScaleY );
	}
}

static void mtl_compute_viewport( MtlRuntime *m, Vk_Depth_Range depthRange, MTLViewport *vp ) {
	VkRect2D r;
	mtl_compute_viewport_rect( m, &r );

	vp->originX = (double)r.offset.x;
	vp->originY = (double)r.offset.y;
	vp->width = (double)( r.extent.width > 0 ? r.extent.width : 1u );
	vp->height = (double)( r.extent.height > 0 ? r.extent.height : 1u );

	switch ( depthRange ) {
		case DEPTH_RANGE_ZERO:
			vp->znear = 1.0;
			vp->zfar = 1.0;
			break;
		case DEPTH_RANGE_ONE:
			vp->znear = 0.0;
			vp->zfar = 0.0;
			break;
		case DEPTH_RANGE_WEAPON:
			vp->znear = 0.6;
			vp->zfar = 1.0;
			break;
		default:
			vp->znear = 0.0;
			vp->zfar = 1.0;
			break;
	}
}

static BOOL mtl_compute_scissor( MtlRuntime *m, MTLScissorRect *sr ) {
	int32_t x, y, w, h;
	int32_t maxW = (int32_t)m->passWidth;
	int32_t maxH = (int32_t)m->passHeight;

	if ( maxW <= 0 || maxH <= 0 ) {
		return NO;
	}

	if ( !backEnd.projection2D && backEnd.viewParms.portalView != PV_NONE ) {
		x = (int32_t)( (float)backEnd.viewParms.scissorX * m->renderScaleX );
		y = (int32_t)( (float)m->passHeight -
			(float)( backEnd.viewParms.scissorY + backEnd.viewParms.scissorHeight ) * m->renderScaleY );
		w = (int32_t)( (float)backEnd.viewParms.scissorWidth * m->renderScaleX );
		h = (int32_t)( (float)backEnd.viewParms.scissorHeight * m->renderScaleY );
	} else {
		VkRect2D r;
		mtl_compute_viewport_rect( m, &r );
		x = r.offset.x;
		y = r.offset.y;
		w = (int32_t)r.extent.width;
		h = (int32_t)r.extent.height;
	}

	if ( x < 0 ) {
		w += x;
		x = 0;
	}
	if ( y < 0 ) {
		h += y;
		y = 0;
	}
	if ( x >= maxW || y >= maxH || w <= 0 || h <= 0 ) {
		return NO;
	}
	if ( x + w > maxW ) {
		w = maxW - x;
	}
	if ( y + h > maxH ) {
		h = maxH - y;
	}
	if ( w <= 0 || h <= 0 ) {
		return NO;
	}

	sr->x = (NSUInteger)x;
	sr->y = (NSUInteger)y;
	sr->width = (NSUInteger)w;
	sr->height = (NSUInteger)h;
	return YES;
}

static BOOL mtl_flush_draw_state( MtlRuntime *m, Vk_Depth_Range depthRange,
                                  uint32_t minVerts,
                                  MTLPrimitiveType *outPrimType ) {
	MtlPipelineEntry *entry;
	__unsafe_unretained id<MTLRenderPipelineState> pso;
	__unsafe_unretained id<MTLDepthStencilState> dss;
	MTLViewport vp;
	MTLScissorRect sr;
	__unsafe_unretained id<MTLRenderCommandEncoder> enc;
	__unsafe_unretained id<MTLBuffer> useVtxBuf[8];
	uint32_t useVtxOff[8];

	if ( !m || !m->activeCB || m->geomBufSizeNew > 0 || m->drawOverflowed || !m->currentPipelineValid ) {
		return NO;
	}
	if ( m->currentPipeline >= vk.pipelines_count ) {
		return NO;
	}
	if ( !mtl_compute_scissor( m, &sr ) ) {
		return NO;
	}

	mtl_compute_viewport( m, depthRange, &vp );
	entry = &m->pipelineEntries[m->currentPipeline];
	uint32_t reqVtx = (uint32_t)entry->requiredVtxMask;
	BOOL isStaticVbo = NO;
#ifdef USE_VBO
	isStaticVbo = tess.vboIndex ? YES : NO;
#endif
	BOOL forceDummySt0 = NO;
	if ( !isStaticVbo && ( reqVtx & ( 1u << 2 ) ) ) {
		forceDummySt0 = ( entry->shadowPhase != SHADOW_DISABLED ||
		                  m->currentPipeline == vk.surface_debug_pipeline_outline ||
		                  m->currentPipeline == vk.surface_beam_pipeline ||
		                  m->currentPipeline == vk.normals_debug_pipeline ) ? YES : NO;
	}
	uint32_t vtxBits = reqVtx;
	while ( vtxBits ) {
		uint32_t i = (uint32_t)__builtin_ctz( vtxBits );
		vtxBits &= vtxBits - 1u;
		if ( forceDummySt0 && i == 2u ) {
			if ( !m->dummyVtxBuf ||
			     ( minVerts > 0u && (NSUInteger)minVerts * sizeof( vec4_t ) > m->dummyVtxBuf.length ) ) {
				return NO;
			}
			useVtxBuf[i] = m->dummyVtxBuf;
			useVtxOff[i] = 0u;
			continue;
		}
		__unsafe_unretained id<MTLBuffer> vb = m->vtxBuf[i];
		if ( !( m->vtxValidMask & ( 1u << i ) ) || !vb ||
		     (NSUInteger)m->vtxOff[i] >= vb.length ) {
			return NO;
		}
		if ( minVerts > 0u && m->vtxCount[i] < minVerts ) {
			return NO;
		}
		useVtxBuf[i] = vb;
		useVtxOff[i] = m->vtxOff[i];
	}
	__unsafe_unretained id<MTLBuffer> ubuf = m->geomBuf[m->frameSlot];
	uint32_t uoff = m->descUniformSet ? m->descUniformOffset : 0u;
	if ( ubuf && (uint64_t)uoff + (uint64_t)sizeof( vkUniform_t ) > (uint64_t)ubuf.length ) {
		return NO;
	}
	renderPass_t rp = ( vk.renderPassIndex == RENDER_PASS_POST_BLOOM ) ? RENDER_PASS_MAIN : vk.renderPassIndex;
	uint16_t psoIdx = ( rp < RENDER_PASS_COUNT ) ? entry->psoIndex[rp] : MTL_INVALID_CACHE_INDEX;
	pso = ( psoIdx < m->psoCacheCount ) ? m->psoCacheStates[psoIdx] : mtl_pipeline_get_pso( m, m->currentPipeline, vk.renderPassIndex );
	uint16_t dssIdx = entry->dssIndex;
	dss = ( dssIdx < m->dssCacheCount ) ? m->dssCacheStates[dssIdx] : mtl_pipeline_get_dss( m, m->currentPipeline );
	if ( !pso || !dss ) {
		return NO;
	}

	enc = m->activeEncoder ? m->activeEncoder : mtl_ensure_render_pass( m );
	if ( !enc ) {
		return NO;
	}

	if ( !m->encStateInit ) {
		[enc setFrontFacingWinding:MTLWindingClockwise];
		m->encStateInit = YES;
	}

	if ( m->encPso != pso ) {
		[enc setRenderPipelineState:pso];
		m->encPso = pso;
	}
	if ( m->encDss != dss ) {
		[enc setDepthStencilState:dss];
		m->encDss = dss;
	}

	MTLCullMode cull = (MTLCullMode)entry->cullMode;
	if ( m->encCullMode != cull ) {
		[enc setCullMode:cull];
		m->encCullMode = cull;
	}

	MTLTriangleFillMode fill = (MTLTriangleFillMode)entry->fillMode;
	if ( m->encFillMode != fill ) {
		[enc setTriangleFillMode:fill];
		m->encFillMode = fill;
	}

	float bias = 0.0f, slope = 0.0f;
	if ( entry->polygonOffset ) {
		bias = r_offsetUnits ? -r_offsetUnits->value : 0.0f;
		slope = r_offsetFactor ? -r_offsetFactor->value : 0.0f;
	}
	if ( m->encDepthBias != bias || m->encDepthSlope != slope ) {
		[enc setDepthBias:bias slopeScale:slope clamp:0.0f];
		m->encDepthBias = bias;
		m->encDepthSlope = slope;
	}

	if ( entry->shadowPhase != SHADOW_DISABLED && m->encStencilRef != 0u ) {
		[enc setStencilReferenceValue:0u];
		m->encStencilRef = 0u;
	}

	if ( !m->encViewportValid ||
	     m->encViewport.originX != vp.originX || m->encViewport.originY != vp.originY ||
	     m->encViewport.width != vp.width || m->encViewport.height != vp.height ||
	     m->encViewport.znear != vp.znear || m->encViewport.zfar != vp.zfar ) {
		[enc setViewport:vp];
		m->encViewport = vp;
	}
	if ( !m->encViewportValid ||
	     m->encScissor.x != sr.x || m->encScissor.y != sr.y ||
	     m->encScissor.width != sr.width || m->encScissor.height != sr.height ) {
		[enc setScissorRect:sr];
		m->encScissor = sr;
	}
	m->encViewportValid = YES;
	if ( vk.cmd ) {
		vk.cmd->depth_range = depthRange;
	}

	if ( !m->mvpValid ) {
		mtl_compute_mvp( m->currentMvp );
		m->mvpValid = YES;
		m->encMvpUploaded = NO;
	}
	if ( !m->encMvpUploaded ) {
		[enc setVertexBytes:m->currentMvp length:sizeof( m->currentMvp ) atIndex:1];
		m->encMvpUploaded = YES;
	}

	if ( ubuf ) {
		if ( m->encUniformBuf != ubuf ) {
			[enc setVertexBuffer:ubuf offset:(NSUInteger)uoff atIndex:0];
			[enc setFragmentBuffer:ubuf offset:(NSUInteger)uoff atIndex:0];
			m->encUniformBuf = ubuf;
			m->encUniformOff = uoff;
		} else if ( m->encUniformOff != uoff ) {
			[enc setVertexBufferOffset:(NSUInteger)uoff atIndex:0];
			[enc setFragmentBufferOffset:(NSUInteger)uoff atIndex:0];
			m->encUniformOff = uoff;
		}
	}

	vtxBits = reqVtx;
	while ( vtxBits ) {
		uint32_t i = (uint32_t)__builtin_ctz( vtxBits );
		vtxBits &= vtxBits - 1u;
		if ( m->encVtxBuf[i] != useVtxBuf[i] ) {
			[enc setVertexBuffer:useVtxBuf[i]
			              offset:(NSUInteger)useVtxOff[i]
			             atIndex:MTL_VERTEX_BUFFER_BASE + (NSUInteger)i];
			m->encVtxBuf[i] = useVtxBuf[i];
			m->encVtxOff[i] = useVtxOff[i];
		} else if ( m->encVtxOff[i] != useVtxOff[i] ) {
			[enc setVertexBufferOffset:(NSUInteger)useVtxOff[i]
			                   atIndex:MTL_VERTEX_BUFFER_BASE + (NSUInteger)i];
			m->encVtxOff[i] = useVtxOff[i];
		}
	}

	uint32_t texBits = (uint32_t)entry->requiredTexMask;
	while ( texBits ) {
		uint32_t t = (uint32_t)__builtin_ctz( texBits );
		texBits &= texBits - 1u;
		VkDescriptorSet d = m->descCurrent[VK_DESC_TEXTURE0 + t];
		if ( d == VK_NULL_HANDLE && tr.whiteImage ) {
			d = tr.whiteImage->descriptor;
		}
		if ( d == VK_NULL_HANDLE ) {
			continue;
		}
		uintptr_t did = (uintptr_t)d;
		__unsafe_unretained id<MTLTexture> tex = ( did > 0 && did < MTL_MAX_DESCRIPTORS && m->descUsed[did] ) ? m->descTextures[did] : nil;
		__unsafe_unretained id<MTLSamplerState> smp = ( did > 0 && did < MTL_MAX_DESCRIPTORS && m->descUsed[did] ) ? m->descSamplers[did] : nil;
		if ( ( !tex || !smp ) && tr.whiteImage && tr.whiteImage->descriptor != VK_NULL_HANDLE ) {
			d = tr.whiteImage->descriptor;
			did = (uintptr_t)d;
			tex = ( did > 0 && did < MTL_MAX_DESCRIPTORS && m->descUsed[did] ) ? m->descTextures[did] : nil;
			smp = ( did > 0 && did < MTL_MAX_DESCRIPTORS && m->descUsed[did] ) ? m->descSamplers[did] : nil;
		}
		if ( tex && m->encTex[t] != tex ) {
			mtl_image_mark_desc_bound( m, d );
			[enc setFragmentTexture:tex atIndex:(NSUInteger)t];
			m->encTex[t] = tex;
		}
		if ( smp && m->encSampler[t] != smp ) {
			[enc setFragmentSamplerState:smp atIndex:(NSUInteger)t];
			m->encSampler[t] = smp;
		}
	}

	if ( outPrimType ) {
		*outPrimType = (MTLPrimitiveType)entry->primitiveType;
	}
	return YES;
}

static void mtl_bind_attr( MtlRuntime *m, uint32_t attrIdx, unsigned int itemSize, const void *src ) {
	uint32_t offset;
	uint32_t size;

	if ( !m || !vk.cmd || !vk.cmd->vertex_buffer_ptr || !src || tess.numVertexes <= 0 ) {
		return;
	}
	offset = PAD( vk.cmd->vertex_buffer_offset, 32u );
	size = (uint32_t)tess.numVertexes * itemSize;

	if ( (uint64_t)offset + (uint64_t)size > (uint64_t)vk.geometry_buffer_size ) {
		m->vtxValidMask &= ~( 1u << attrIdx );
		m->vtxBuf[attrIdx] = nil;
		m->vtxCount[attrIdx] = 0;
		m->drawOverflowed = YES;
		mtl_buffers_request_grow( m, (uint64_t)offset + (uint64_t)size );
		return;
	}

	Com_Memcpy( vk.cmd->vertex_buffer_ptr + offset, src, size );
	vk.cmd->vertex_buffer_offset = offset + size;

	m->vtxBuf[attrIdx] = m->geomBuf[m->frameSlot];
	m->vtxOff[attrIdx] = offset;
	m->vtxCount[attrIdx] = (uint32_t)tess.numVertexes;
	m->vtxValidMask |= ( 1u << attrIdx );
}

void vk_bind_pipeline( uint32_t pipeline ) {
	MtlRuntime *m = g_mtl;

	if ( !m || pipeline >= vk.pipelines_count ) {
		return;
	}
	m->currentPipeline = pipeline;
	m->currentPipelineValid = YES;
	vk_world.dirty_depth_attachment |= ( m->pipelineEntries[pipeline].def.state_bits & GLS_DEPTHMASK_TRUE );
}

void vk_bind_index_buffer( VkBuffer buffer, uint32_t offset ) {
	MtlRuntime *m = g_mtl;

	if ( !m ) {
		return;
	}
	m->idxBuf = buffer ? (__bridge id<MTLBuffer>)buffer : nil;
	m->idxOff = offset;
}

void vk_bind_index( void ) {
	MtlRuntime *m = g_mtl;

	if ( !m ) {
		return;
	}
#ifdef USE_VBO
	if ( tess.vboIndex ) {
		m->numIndexes = 0;
		return;
	}
#endif
	vk_bind_index_ext( tess.numIndexes, tess.indexes );
}

void vk_bind_index_ext( const int numIndexes, const uint32_t *indexes ) {
	MtlRuntime *m = g_mtl;

	if ( !m || numIndexes <= 0 || !indexes ) {
		if ( m ) {
			m->numIndexes = 0;
		}
		return;
	}
	uint32_t offset = vk_tess_index( (uint32_t)numIndexes, indexes );
	if ( offset != ~0U && vk.cmd ) {
		vk_bind_index_buffer( vk.cmd->vertex_buffer, offset );
		m->numIndexes = (uint32_t)numIndexes;
	} else {
		m->numIndexes = 0;
	}
}

void vk_bind_geometry( uint32_t flags ) {
	MtlRuntime *m = g_mtl;

	if ( !m ) {
		return;
	}
	if ( ( flags & ( TESS_XYZ | TESS_RGBA0 | TESS_ST0 | TESS_ST1 | TESS_ST2 |
	                 TESS_NNN | TESS_RGBA1 | TESS_RGBA2 ) ) == 0 ) {
		return;
	}

#ifdef USE_VBO
	if ( tess.vboIndex ) {
		if ( !m->vboBuf || !tess.shader ) {
			return;
		}
		if ( flags & TESS_XYZ ) {
			m->vtxBuf[0] = m->vboBuf;
			m->vtxOff[0] = (uint32_t)tess.shader->vboOffset;
			m->vtxCount[0] = ~0u;
			m->vtxValidMask |= ( 1u << 0 );
		}
		if ( flags & TESS_RGBA0 ) {
			m->vtxBuf[1] = m->vboBuf;
			m->vtxOff[1] = (uint32_t)tess.shader->stages[tess.vboStage]->rgb_offset[0];
			m->vtxCount[1] = ~0u;
			m->vtxValidMask |= ( 1u << 1 );
		}
		if ( flags & TESS_ST0 ) {
			m->vtxBuf[2] = m->vboBuf;
			m->vtxOff[2] = (uint32_t)tess.shader->stages[tess.vboStage]->tex_offset[0];
			m->vtxCount[2] = ~0u;
			m->vtxValidMask |= ( 1u << 2 );
		}
		if ( flags & TESS_ST1 ) {
			m->vtxBuf[3] = m->vboBuf;
			m->vtxOff[3] = (uint32_t)tess.shader->stages[tess.vboStage]->tex_offset[1];
			m->vtxCount[3] = ~0u;
			m->vtxValidMask |= ( 1u << 3 );
		}
		if ( flags & TESS_ST2 ) {
			m->vtxBuf[4] = m->vboBuf;
			m->vtxOff[4] = (uint32_t)tess.shader->stages[tess.vboStage]->tex_offset[2];
			m->vtxCount[4] = ~0u;
			m->vtxValidMask |= ( 1u << 4 );
		}
		if ( flags & TESS_NNN ) {
			m->vtxBuf[5] = m->vboBuf;
			m->vtxOff[5] = (uint32_t)tess.shader->normalOffset;
			m->vtxCount[5] = ~0u;
			m->vtxValidMask |= ( 1u << 5 );
		}
		if ( flags & TESS_RGBA1 ) {
			m->vtxBuf[6] = m->vboBuf;
			m->vtxOff[6] = (uint32_t)tess.shader->stages[tess.vboStage]->rgb_offset[1];
			m->vtxCount[6] = ~0u;
			m->vtxValidMask |= ( 1u << 6 );
		}
		if ( flags & TESS_RGBA2 ) {
			m->vtxBuf[7] = m->vboBuf;
			m->vtxOff[7] = (uint32_t)tess.shader->stages[tess.vboStage]->rgb_offset[2];
			m->vtxCount[7] = ~0u;
			m->vtxValidMask |= ( 1u << 7 );
		}
		return;
	}
#endif

	if ( flags & TESS_XYZ ) {
		mtl_bind_attr( m, 0, sizeof( tess.xyz[0] ), &tess.xyz[0] );
	}
	if ( flags & TESS_RGBA0 ) {
		mtl_bind_attr( m, 1, sizeof( color4ub_t ), tess.svars.colors[0][0].rgba );
	}
	if ( flags & TESS_ST0 ) {
		mtl_bind_attr( m, 2, sizeof( vec2_t ), tess.svars.texcoordPtr[0] );
	}
	if ( flags & TESS_ST1 ) {
		mtl_bind_attr( m, 3, sizeof( vec2_t ), tess.svars.texcoordPtr[1] );
	}
	if ( flags & TESS_ST2 ) {
		mtl_bind_attr( m, 4, sizeof( vec2_t ), tess.svars.texcoordPtr[2] );
	}
	if ( flags & TESS_NNN ) {
		mtl_bind_attr( m, 5, sizeof( tess.normal[0] ), tess.normal );
	}
	if ( flags & TESS_RGBA1 ) {
		mtl_bind_attr( m, 6, sizeof( color4ub_t ), tess.svars.colors[1][0].rgba );
	}
	if ( flags & TESS_RGBA2 ) {
		mtl_bind_attr( m, 7, sizeof( color4ub_t ), tess.svars.colors[2][0].rgba );
	}
}

void vk_bind_lighting( int stage, int bundle ) {
	MtlRuntime *m = g_mtl;

	if ( !m ) {
		return;
	}

#ifdef USE_VBO
	if ( tess.vboIndex ) {
		if ( !m->vboBuf || !tess.shader ) {
			return;
		}
		m->vtxBuf[0] = m->vboBuf;
		m->vtxOff[0] = (uint32_t)tess.shader->vboOffset;
		m->vtxCount[0] = ~0u;
		m->vtxBuf[1] = m->vboBuf;
		m->vtxOff[1] = (uint32_t)tess.shader->stages[stage]->tex_offset[bundle];
		m->vtxCount[1] = ~0u;
		m->vtxBuf[2] = m->vboBuf;
		m->vtxOff[2] = (uint32_t)tess.shader->normalOffset;
		m->vtxCount[2] = ~0u;
		m->vtxValidMask |= 0x7u;
		return;
	}
#endif

	(void)stage;
	mtl_bind_attr( m, 0, sizeof( tess.xyz[0] ), &tess.xyz[0] );
	mtl_bind_attr( m, 1, sizeof( vec2_t ), tess.svars.texcoordPtr[bundle] );
	mtl_bind_attr( m, 2, sizeof( tess.normal[0] ), tess.normal );
}

void vk_reset_descriptor( int index ) {
	MtlRuntime *m = g_mtl;

	if ( !m || index < 0 || index >= VK_DESC_COUNT ) {
		return;
	}
	m->descCurrent[index] = VK_NULL_HANDLE;
	if ( index == VK_DESC_UNIFORM ) {
		m->descUniformSet = NO;
	}
}

void vk_update_descriptor( int index, VkDescriptorSet descriptor ) {
	MtlRuntime *m = g_mtl;

	if ( !m || index < 0 || index >= VK_DESC_COUNT ) {
		return;
	}
	m->descCurrent[index] = descriptor;
	if ( index == VK_DESC_UNIFORM ) {
		m->descUniformSet = ( descriptor != VK_NULL_HANDLE ) ? YES : NO;
	}
}

void vk_update_descriptor_offset( int index, uint32_t offset ) {
	MtlRuntime *m = g_mtl;

	if ( !m || index < 0 || index >= VK_DESC_COUNT ) {
		return;
	}
	if ( index == VK_DESC_UNIFORM ) {
		m->descUniformOffset = offset;
		m->descUniformSet = YES;
	}
}

static void mtl_count_pipeline_draw( MtlRuntime *m ) {
	if ( !m || !m->currentPipelineValid || m->currentPipeline >= vk.pipelines_count ) {
		return;
	}
	const Vk_Pipeline_Def *def = &m->pipelineEntries[m->currentPipeline].def;
	if ( def->shadow_phase != SHADOW_DISABLED ) {
		m->shadowDraws++;
	}
	if ( m->currentPipeline == vk.skybox_pipeline ||
	     ( vk.cmd && vk.cmd->depth_range == DEPTH_RANGE_ONE ) ) {
		m->skyDraws++;
	}
	if ( def->shader_type == TYPE_FOG_ONLY || def->fog_stage != 0 ) {
		m->fogDraws++;
	}
	if ( def->shader_type == TYPE_SIGNLE_TEXTURE_LIGHTING ||
	     def->shader_type == TYPE_SIGNLE_TEXTURE_LIGHTING_LINEAR ) {
		m->dlightDraws++;
	}
#ifdef USE_LEGACY_DLIGHTS
	else if ( def->shader_type == TYPE_SIGNLE_TEXTURE &&
	          ( def->state_bits & GLS_DEPTHFUNC_EQUAL ) &&
	          ( ( def->state_bits & ( GLS_SRCBLEND_BITS | GLS_DSTBLEND_BITS ) ) == ( GLS_SRCBLEND_DST_COLOR | GLS_DSTBLEND_ONE ) ||
	            ( def->state_bits & ( GLS_SRCBLEND_BITS | GLS_DSTBLEND_BITS ) ) == ( GLS_SRCBLEND_ONE | GLS_DSTBLEND_ONE ) ) ) {
		for ( int i = 0; i < 2; i++ ) {
			for ( int j = 0; j < 3; j++ ) {
				for ( int k = 0; k < 2; k++ ) {
					if ( m->currentPipeline == vk.dlight_pipelines[i][j][k] ) {
						m->dlightDraws++;
						return;
					}
				}
			}
		}
	}
#endif
}

void vk_draw_geometry( Vk_Depth_Range depth_range, qboolean indexed ) {
	MtlRuntime *m = g_mtl;

	if ( !m || m->geomBufSizeNew > 0 ) {
		return;
	}
	if ( m->drawOverflowed ) {
		m->drawOverflowed = NO;
		return;
	}

	{
		MTLPrimitiveType primType = MTLPrimitiveTypeTriangle;
		__unsafe_unretained id<MTLRenderCommandEncoder> enc;

#ifdef USE_VBO
		if ( tess.vboIndex ) {
			if ( vk.cmd ) {
				vk.cmd->depth_range = depth_range;
			}
			VBO_RenderIBOItems();
			return;
		}
#endif

		if ( indexed ) {
			if ( m->numIndexes == 0 || !m->idxBuf ) {
				return;
			}
			if ( (NSUInteger)m->idxOff + (NSUInteger)m->numIndexes * sizeof( glIndex_t ) > m->idxBuf.length ) {
				return;
			}
			if ( !mtl_flush_draw_state( m, depth_range, (uint32_t)MAX( tess.numVertexes, 0 ), &primType ) ) {
				return;
			}
			enc = m->activeEncoder;
			[enc drawIndexedPrimitives:primType
			                indexCount:(NSUInteger)m->numIndexes
			                 indexType:MTLIndexTypeUInt32
			               indexBuffer:m->idxBuf
			         indexBufferOffset:(NSUInteger)m->idxOff];
			m->drawCalls++;
			m->indexedDrawCalls++;
			m->statsDraws++;
			mtl_count_pipeline_draw( m );
		} else {
			if ( tess.numVertexes <= 0 ) {
				return;
			}
			if ( !mtl_flush_draw_state( m, depth_range, (uint32_t)tess.numVertexes, &primType ) ) {
				return;
			}
			enc = m->activeEncoder;
			[enc drawPrimitives:primType
			        vertexStart:0
			        vertexCount:(NSUInteger)tess.numVertexes];
			m->drawCalls++;
			m->statsDraws++;
			mtl_count_pipeline_draw( m );
		}
	}
}

#ifdef USE_VBO
void vk_draw_indexed( uint32_t indexCount, uint32_t firstIndex ) {
	MtlRuntime *m = g_mtl;

	if ( !m || m->geomBufSizeNew > 0 || indexCount == 0 || !m->idxBuf ) {
		return;
	}
	if ( m->drawOverflowed ) {
		m->drawOverflowed = NO;
		return;
	}
	NSUInteger byteOff = (NSUInteger)m->idxOff + (NSUInteger)firstIndex * sizeof( glIndex_t );
	if ( byteOff + (NSUInteger)indexCount * sizeof( glIndex_t ) > m->idxBuf.length ) {
		return;
	}
	{
		MTLPrimitiveType primType = MTLPrimitiveTypeTriangle;
		Vk_Depth_Range depthRange = ( vk.cmd && vk.cmd->depth_range < DEPTH_RANGE_COUNT )
			? vk.cmd->depth_range
			: tess.depthRange;
		if ( !mtl_flush_draw_state( m, depthRange, 0u, &primType ) ) {
			return;
		}
		__unsafe_unretained id<MTLRenderCommandEncoder> enc = m->activeEncoder;
		[enc drawIndexedPrimitives:primType
		                indexCount:(NSUInteger)indexCount
		                 indexType:MTLIndexTypeUInt32
		               indexBuffer:m->idxBuf
		         indexBufferOffset:byteOff];
		m->drawCalls++;
		m->indexedDrawCalls++;
		m->statsDraws++;
		m->vboDraws++;
		m->statsVboDraws++;
		m->vboIndices += (uint64_t)indexCount;
		m->statsVboIndices += (uint64_t)indexCount;
		if ( m->vboBuf && m->idxBuf == m->vboBuf ) {
			m->vboIboDraws++;
			m->statsVboIboDraws++;
		}
		mtl_count_pipeline_draw( m );
	}
}
#endif

void vk_draw_dot( uint32_t storage_offset ) {
	MtlRuntime *m = g_mtl;

	if ( !m || !m->activeCB || m->geomBufSizeNew > 0 || tess.numVertexes <= 0 ||
	     vk.storage_alignment == 0 || vk.renderPassIndex == RENDER_PASS_SCREENMAP ) {
		return;
	}
	if ( m->drawOverflowed ) {
		m->drawOverflowed = NO;
		return;
	}

	uint32_t flareIdx = storage_offset / vk.storage_alignment;
	uint32_t slot = m->frameSlot;
	if ( flareIdx >= MAX_FLARES || slot >= MTL_FRAME_SLOTS || !m->visBuf[slot] ) {
		return;
	}

	{
		MTLPrimitiveType primType = MTLPrimitiveTypePoint;
		if ( !mtl_flush_draw_state( m, DEPTH_RANGE_NORMAL,
		                            (uint32_t)tess.numVertexes, &primType ) ) {
			return;
		}
		if ( !m->encHasVisBuf ) {
			return;
		}
		__unsafe_unretained id<MTLRenderCommandEncoder> enc = m->activeEncoder;
		[enc setVisibilityResultMode:MTLVisibilityResultModeBoolean
		                      offset:(NSUInteger)flareIdx * sizeof( uint64_t )];
		[enc drawPrimitives:MTLPrimitiveTypePoint
		        vertexStart:0
		        vertexCount:(NSUInteger)tess.numVertexes];
		[enc setVisibilityResultMode:MTLVisibilityResultModeDisabled offset:0];

		m->slotVisMask[slot][flareIdx >> 6] |= ( 1ull << ( flareIdx & 63u ) );
		m->slotVisAny[slot] = YES;
		m->flareDots++;
		m->drawCalls++;
		m->statsDraws++;
	}
}
