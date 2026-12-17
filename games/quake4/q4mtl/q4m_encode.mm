// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#ifdef OPENQ4_RENDERER_MTL_MODULE

#include "q4m_metal.h"

static MTLPrimitiveType q4m_mtl_prim( uint8_t prim ) {
	switch ( prim ) {
		case Q4M_PRIM_TRISTRIP:  return MTLPrimitiveTypeTriangleStrip;
		case Q4M_PRIM_LINES:     return MTLPrimitiveTypeLine;
		case Q4M_PRIM_LINESTRIP: return MTLPrimitiveTypeLineStrip;
		case Q4M_PRIM_POINTS:    return MTLPrimitiveTypePoint;
		case Q4M_PRIM_TRIANGLES:
		default:                 return MTLPrimitiveTypeTriangle;
	}
}

static MTLCullMode q4m_mtl_cull( q4m_cull_t cull ) {
	switch ( cull ) {
		case Q4M_CULL_BACK:  return MTLCullModeBack;
		case Q4M_CULL_FRONT: return MTLCullModeFront;
		case Q4M_CULL_NONE:
		default:             return MTLCullModeNone;
	}
}

static void q4m_encode_hoisted_uploads( Q4MRuntime *m, id<MTLCommandBuffer> cb,
                                        const q4m_cmd_list_t *list, uint32_t segIdx,
                                        uint32_t slot, BOOL *outUpdatedFence ) {
	BOOL any = NO;
	for ( uint32_t i = 0u; i < list->upload_count; ++i ) {
		if ( list->uploads[ i ].u.upload.seg_index == segIdx ) {
			any = YES;
			break;
		}
	}
	if ( !any || !m->stageBuf[ slot ] ) {
		return;
	}
	id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
	if ( !blit ) {
		return;
	}
	blit.label = [NSString stringWithFormat:@"q4m.hoist.seg%u", segIdx];
	for ( uint32_t i = 0u; i < list->upload_count; ++i ) {
		const q4m_cmd_t &c = list->uploads[ i ];
		if ( c.u.upload.seg_index != segIdx ) {
			continue;
		}
		const uint32_t h = c.u.upload.image_handle;
		if ( h == 0u || h >= Q4M_MAX_TEXTURES || !q4m_texture_get_attachment( m, h ) ) {
			continue;
		}
		const bool is3D = ( m->texSlots[ h ].desc.tex_type == Q4M_TEXTYPE_3D );
		const NSUInteger dstSlice = is3D ? 0u : (NSUInteger)c.u.upload.z;
		const NSUInteger dstZ = is3D ? (NSUInteger)c.u.upload.z : 0u;
		[blit copyFromBuffer:m->stageBuf[ slot ]
		        sourceOffset:(NSUInteger)c.u.upload.staging_offset
		   sourceBytesPerRow:(NSUInteger)c.u.upload.bytes_per_row
		 sourceBytesPerImage:(NSUInteger)c.u.upload.bytes_per_image
		          sourceSize:MTLSizeMake( (NSUInteger)c.u.upload.copy_width, (NSUInteger)c.u.upload.copy_height, 1u )
		           toTexture:m->texSlots[ h ].baseTex
		    destinationSlice:dstSlice
		    destinationLevel:(NSUInteger)c.u.upload.mip_level
		   destinationOrigin:MTLOriginMake( (NSUInteger)c.u.upload.x, (NSUInteger)c.u.upload.y, dstZ )];
	}
	if ( m->blitFence ) {
		[blit updateFence:m->blitFence];
		if ( outUpdatedFence ) *outUpdatedFence = YES;
	}
	[blit endEncoding];
}

static inline bool q4m_resolve_dyn( Q4MRuntime *m, uint32_t slot, uint32_t encoded,
                                    id<MTLBuffer> __autoreleasing *outBuf, NSUInteger *outOff ) {
	if ( encoded == Q4M_OFFSET_NONE ) {
		return false;
	}
	const uint32_t chunk = encoded >> Q4M_DYN_CHUNK_SHIFT;
	const NSUInteger off = (NSUInteger)( encoded & Q4M_DYN_OFFSET_MASK );
	if ( chunk == 0u ) {
		if ( !m->dynBuf[ slot ] ) {
			return false;
		}
		*outBuf = m->dynBuf[ slot ];
		*outOff = off;
		return true;
	}
	const uint32_t ci = chunk - 1u;
	if ( ci >= m->dynOverflowCount[ slot ] || !m->dynOverflowBuf[ slot ][ ci ] ) {
		return false;
	}
	*outBuf = m->dynOverflowBuf[ slot ][ ci ];
	*outOff = off;
	return true;
}

static void q4m_build_segment_plans( Q4MRuntime *m, const q4m_cmd_list_t *list,
                                     const uint32_t *order, q4m_seg_plan_t *plans, BOOL endOfFrame ) {
	const uint32_t n = list->seg_count;

	if ( Q4M_InplaceGammaEnabled() && q4m_post_color_mapping_needed( list ) ) {
		for ( uint32_t s = n; s > 0u; --s ) {
			const uint32_t pos = s - 1u;
			const uint32_t idx = order[ pos ];
			const q4m_segment_t &seg = list->segments[ idx ];
			if ( plans[ pos ].skip_encoder ) {
				if ( seg.copy_count != 0u && seg.color_handle == 0u && seg.depth_handle == 0u ) {
					break;
				}
				continue;
			}
			if ( q4m_post_can_use_inplace_gamma( m, list, idx ) ) {
				plans[ pos ].apply_inplace_gamma = true;
			}
			break;
		}
	}

	const bool preserveAll = !endOfFrame;
	bool defaultColorLive = true;
	bool defaultMsaaColorLive = preserveAll;
	bool defaultDepthLive = preserveAll;
	bool defaultMsaaDepthLive = preserveAll;
	bool defaultStencilLive = preserveAll;
	uint8_t rtDepthLive[ Q4M_MAX_TEXTURES ];
	uint8_t rtStencilLive[ Q4M_MAX_TEXTURES ];
	memset( rtDepthLive, preserveAll ? 1 : 0, sizeof( rtDepthLive ) );
	memset( rtStencilLive, preserveAll ? 1 : 0, sizeof( rtStencilLive ) );

	for ( uint32_t s = n; s > 0u; --s ) {
		const uint32_t pos = s - 1u;
		const uint32_t idx = order[ pos ];
		const q4m_segment_t &tailSeg = list->segments[ idx ];
		q4m_seg_plan_t &tailPlan = plans[ pos ];

		if ( tailPlan.skip_encoder ) {
			const bool isDefault = ( tailSeg.color_handle == 0u && tailSeg.depth_handle == 0u );
			const uint32_t copyCount = tailSeg.copy_count <= Q4M_MAX_SEG_COPIES ? tailSeg.copy_count : Q4M_MAX_SEG_COPIES;
			for ( uint32_t ci = 0u; ci < copyCount; ++ci ) {
				if ( tailSeg.copies[ ci ].dst_handle == 0u ) {
					continue;
				}
				if ( tailSeg.copies[ ci ].is_depth ) {
					if ( isDefault ) {
						defaultDepthLive = true;
					} else if ( tailSeg.depth_handle < Q4M_MAX_TEXTURES ) {
						rtDepthLive[ tailSeg.depth_handle ] = 1u;
					}
				} else if ( isDefault ) {
					defaultColorLive = true;
				}
			}
			continue;
		}

		if ( tailPlan.keep_encoder_open ) {
			continue;
		}

		const uint32_t gStart = tailPlan.group_head;
		const uint32_t gEnd = pos;
		const q4m_segment_t &headSeg = list->segments[ order[ gStart ] ];
		q4m_seg_plan_t &pl = plans[ gStart ];
		const bool isDefault = ( headSeg.color_handle == 0u && headSeg.depth_handle == 0u );
		const bool useMsaa = isDefault && ( headSeg.samples > 1u ) && ( m->msaaColor != nil ) && ( m->msaaDepth != nil );

		const uint32_t copyCount = tailSeg.copy_count <= Q4M_MAX_SEG_COPIES ? tailSeg.copy_count : Q4M_MAX_SEG_COPIES;
		for ( uint32_t ci = 0u; ci < copyCount; ++ci ) {
			if ( tailSeg.copies[ ci ].dst_handle == 0u ) {
				continue;
			}
			if ( tailSeg.copies[ ci ].is_depth ) {
				if ( isDefault ) {
					defaultDepthLive = true;
				} else if ( headSeg.depth_handle < Q4M_MAX_TEXTURES ) {
					rtDepthLive[ headSeg.depth_handle ] = 1u;
				}
			} else if ( isDefault ) {
				defaultColorLive = true;
			}
		}

		const bool clearColor = ( headSeg.clear_mask & Q4M_CLEAR_COLOR ) != 0u;
		const bool clearDepth = ( headSeg.clear_mask & Q4M_CLEAR_DEPTH ) != 0u;
		const bool clearStencil = ( headSeg.clear_mask & Q4M_CLEAR_STENCIL ) != 0u;

		bool segUsesDepth = clearDepth || headSeg.resolve_depth != 0u;
		bool segUsesStencil = clearStencil;
		for ( uint32_t gp = gStart; gp <= gEnd; ++gp ) {
			if ( plans[ gp ].skip_encoder ) {
				continue;
			}
			const q4m_segment_t &gseg = list->segments[ order[ gp ] ];
			const uint32_t endIdx = gseg.cmd_first + gseg.cmd_count;
			for ( uint32_t ci = gseg.cmd_first; ci < endIdx && ci < list->cmd_count; ++ci ) {
				const q4m_cmd_t &cmd = list->cmds[ ci ];
				if ( cmd.op != Q4M_CMD_DRAW_INDEXED && cmd.op != Q4M_CMD_DRAW_ARRAYS ) {
					continue;
				}
				const q4m_dss_key_t dss = q4m_dss_key_unpack( cmd.dss_key );
				if ( dss.depthTest || dss.depthWrite ) {
					segUsesDepth = true;
				}
				if ( dss.stencilTest ) {
					segUsesStencil = true;
				}
				for ( uint32_t t = 0u; t < 6u; ++t ) {
					const uint16_t th = cmd.u.draw.tex[ t ];
					if ( th != 0u && th < Q4M_MAX_TEXTURES ) {
						rtDepthLive[ th ] = 1u;
					}
				}
			}
		}

		if ( isDefault ) {
			pl.store_color = defaultColorLive;
			pl.store_msaa_color = useMsaa ? defaultMsaaColorLive : false;
			pl.store_depth = defaultDepthLive;
			pl.store_msaa_depth = useMsaa ? defaultMsaaDepthLive : false;
			pl.store_stencil = defaultStencilLive;
			pl.load_depth_dontcare = !clearDepth && !segUsesDepth && !pl.store_depth && !pl.store_msaa_depth;
			pl.load_stencil_dontcare = !clearStencil && !segUsesStencil && !pl.store_stencil;

			if ( clearColor || headSeg.scene_handle ) {
				defaultColorLive = false;
				defaultMsaaColorLive = false;
			} else {
				defaultColorLive = true;
				if ( useMsaa ) {
					defaultMsaaColorLive = true;
				}
			}
			if ( clearDepth ) {
				defaultDepthLive = false;
				defaultMsaaDepthLive = false;
			} else if ( segUsesDepth ) {
				defaultDepthLive = true;
				if ( useMsaa ) {
					defaultMsaaDepthLive = true;
				}
			}
			if ( clearStencil ) {
				defaultStencilLive = false;
			} else if ( segUsesStencil ) {
				defaultStencilLive = true;
			}
		} else {
			pl.store_color = true;
			pl.store_msaa_color = false;
			if ( headSeg.depth_handle != 0u && headSeg.depth_handle < Q4M_MAX_TEXTURES ) {
				pl.store_depth = ( headSeg.color_handle == 0u ) ? true : ( rtDepthLive[ headSeg.depth_handle ] != 0u );
				pl.store_stencil = ( rtStencilLive[ headSeg.depth_handle ] != 0u );
				pl.load_depth_dontcare = !clearDepth && !segUsesDepth && !pl.store_depth;
				pl.load_stencil_dontcare = !clearStencil && !segUsesStencil && !pl.store_stencil;
				if ( clearDepth ) {
					rtDepthLive[ headSeg.depth_handle ] = 0u;
				} else if ( segUsesDepth ) {
					rtDepthLive[ headSeg.depth_handle ] = 1u;
				}
				if ( clearStencil ) {
					rtStencilLive[ headSeg.depth_handle ] = 0u;
				} else if ( segUsesStencil ) {
					rtStencilLive[ headSeg.depth_handle ] = 1u;
				}
			} else {
				pl.store_depth = false;
				pl.store_stencil = false;
				pl.load_depth_dontcare = true;
				pl.load_stencil_dontcare = true;
			}
		}
	}
}

struct q4m_active_pass_t {
	__strong id<MTLTexture> boundTextures[6];
	__strong id<MTLSamplerState> boundSamplers[6];
	__strong id<MTLRenderCommandEncoder> enc;
	__strong id<MTLTexture>              colorTex;
	__strong id<MTLTexture>              resolveColor;
	__strong id<MTLTexture>              depthTex;
	__strong id<MTLTexture>              resolveDepth;
	__strong id<MTLRenderPipelineState>  boundPso;
	__strong id<MTLDepthStencilState>    boundDss;
	uint32_t                             rtW;
	uint32_t                             rtH;
	uint8_t                              boundRaster;
	uint32_t                             boundStencilRef;
};

static void q4m_encode_segment( Q4MRuntime *m, id<MTLCommandBuffer> cb,
                                const q4m_cmd_list_t *list, uint32_t segIdx,
                                const q4m_seg_plan_t *plan, uint32_t slot,
                                q4m_active_pass_t *active,
                                BOOL *ioFencePending, BOOL *ioAppliedInplaceGamma ) {
	const q4m_segment_t &seg = list->segments[ segIdx ];
	const bool mergeWithPrev = ( plan && plan->merge_with_prev );
	const bool keepOpen = ( plan && plan->keep_encoder_open );

	if ( plan && plan->skip_encoder ) {
		if ( !active->enc ) {
			q4m_encode_hoisted_uploads( m, cb, list, segIdx, slot, ioFencePending );
		}
		m->statsSkippedSegs++;
		if ( seg.copy_count > 0u ) {
			id<MTLTexture> resolveColor = nil;
			id<MTLTexture> resolveDepth = nil;
			q4m_rt_resolve_textures( m, &seg, slot, &resolveColor, &resolveDepth );
			q4m_rt_encode_copy_render( m, cb, &seg, resolveColor, resolveDepth, ioFencePending );
		}
		return;
	}

	bool upscaled = false;
	if ( !mergeWithPrev ) {
		q4m_encode_hoisted_uploads( m, cb, list, segIdx, slot, ioFencePending );

		id<MTLTexture> colorTex = nil;
		id<MTLTexture> resolveColor = nil;
		id<MTLTexture> depthTex = nil;
		id<MTLTexture> resolveDepth = nil;
		uint32_t rtW = 0u;
		uint32_t rtH = 0u;
		MTLRenderPassDescriptor *rpd = q4m_rt_prepare_pass(
			m, &seg, slot, plan, &colorTex, &resolveColor, &depthTex, &resolveDepth, &rtW, &rtH );
		if ( !rpd ) {
			return;
		}

		if ( seg.scene_handle ) {
			upscaled = q4m_post_upscale( m, cb, seg.scene_handle, colorTex );
		}
		id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rpd];
		if ( !enc ) {
			return;
		}
		m->statsSegments++;
		enc.label = [NSString stringWithFormat:@"q4m.seg%u", segIdx];
		if ( ioFencePending && *ioFencePending && m->blitFence ) {
			[enc waitForFence:m->blitFence beforeStages:MTLRenderStageVertex | MTLRenderStageFragment];
			*ioFencePending = NO;
		}
		active->enc = enc;
		for ( int t = 0; t < 6; ++t ) {
			active->boundTextures[t] = nil;
			active->boundSamplers[t] = nil;
		}
		active->colorTex = colorTex;
		active->resolveColor = resolveColor;
		active->depthTex = depthTex;
		active->resolveDepth = resolveDepth;
		active->rtW = rtW;
		active->rtH = rtH;
		active->boundPso = nil;
		active->boundDss = nil;
		active->boundRaster = 0xffu;
		active->boundStencilRef = 0xffffffffu;
	}

	if ( !active->enc ) {
		return;
	}

	id<MTLRenderCommandEncoder> enc = active->enc;
	const uint32_t rtW = active->rtW;
	const uint32_t rtH = active->rtH;

	MTLViewport initVp = { 0.0, 0.0, (double)rtW, (double)rtH, 0.0, 1.0 };
	MTLScissorRect initSc = { 0u, 0u, rtW, rtH };
	[enc setViewport:initVp];
	[enc setScissorRect:initSc];
	[enc setDepthBias:0.0f slopeScale:0.0f clamp:0.0f];
	[enc setDepthClipMode:MTLDepthClipModeClip];
	active->boundRaster = 0xffu;

	const uint32_t endIdx = seg.cmd_first + seg.cmd_count;
	for ( uint32_t ci = seg.cmd_first; ci < endIdx && ci < list->cmd_count; ++ci ) {
		const q4m_cmd_t &cmd = list->cmds[ ci ];
		switch ( cmd.op ) {
			case Q4M_CMD_VIEWPORT: {
				double vx = cmd.u.viewport.x;
				double vy = cmd.u.viewport.y;
				double vw = cmd.u.viewport.w;
				double vh = cmd.u.viewport.h;
				if ( vw > 0.0 && vh > 0.0 ) {
					MTLViewport vp = { vx, vy, vw, vh, cmd.u.viewport.min_z, cmd.u.viewport.max_z };
					[enc setViewport:vp];
				}
				break;
			}
			case Q4M_CMD_SCISSOR: {
				int32_t sx = cmd.u.scissor.x;
				int32_t sy = cmd.u.scissor.y;
				int32_t sw = cmd.u.scissor.w;
				int32_t sh = cmd.u.scissor.h;
				if ( sx < 0 ) { sw += sx; sx = 0; }
				if ( sy < 0 ) { sh += sy; sy = 0; }
				if ( sx >= (int32_t)rtW ) { sx = (int32_t)rtW; sw = 0; }
				if ( sy >= (int32_t)rtH ) { sy = (int32_t)rtH; sh = 0; }
				if ( sw < 0 ) sw = 0;
				if ( sh < 0 ) sh = 0;
				if ( sx + sw > (int32_t)rtW ) sw = (int32_t)rtW - sx;
				if ( sy + sh > (int32_t)rtH ) sh = (int32_t)rtH - sy;
				MTLScissorRect sr = { (NSUInteger)sx, (NSUInteger)sy, (NSUInteger)sw, (NSUInteger)sh };
				[enc setScissorRect:sr];
				break;
			}
			case Q4M_CMD_DEPTH_BIAS: {
				[enc setDepthBias:cmd.u.depth_bias.depth_bias
				       slopeScale:cmd.u.depth_bias.slope_scale
				            clamp:cmd.u.depth_bias.clamp];
				break;
			}
			case Q4M_CMD_DRAW_INDEXED:
			case Q4M_CMD_DRAW_ARRAYS: {
				if ( cmd.u.draw.count == 0u ) {
					break;
				}
				q4m_pso_key_t psoKey = q4m_pso_key_unpack( cmd.pso_key );
				if ( upscaled && psoKey.fs == Q4M_FS_SCALE ) break;
				const uint32_t attSamples = active->colorTex ? (uint32_t)active->colorTex.sampleCount : 1u;
				psoKey.samples = attSamples > 1u ? attSamples : 1u;
				psoKey.depthFormat = active->depthTex ? Q4M_DEPTH_FMT_D32S8 : Q4M_DEPTH_FMT_NONE;

				id<MTLRenderPipelineState> pso = q4m_pipeline_get_pso( m, psoKey );
				if ( !pso ) {
					break;
				}
				if ( pso != active->boundPso ) {
					[enc setRenderPipelineState:pso];
					active->boundPso = pso;
				}
				if ( active->depthTex ) {
					id<MTLDepthStencilState> dss = q4m_pipeline_get_dss( m, cmd.dss_key );
					if ( dss && dss != active->boundDss ) {
						[enc setDepthStencilState:dss];
						active->boundDss = dss;
					}
					if ( cmd.u.draw.stencil_ref != active->boundStencilRef ) {
						[enc setStencilReferenceValue:cmd.u.draw.stencil_ref];
						active->boundStencilRef = cmd.u.draw.stencil_ref;
					}
				}
				if ( cmd.raster != active->boundRaster ) {
					[enc setCullMode:q4m_mtl_cull( Q4M_RASTER_CULL( cmd.raster ) )];
					[enc setFrontFacingWinding:Q4M_RASTER_CCW( cmd.raster )
						? MTLWindingCounterClockwise : MTLWindingClockwise];
					[enc setTriangleFillMode:Q4M_RASTER_POLYLINE( cmd.raster )
						? MTLTriangleFillModeLines : MTLTriangleFillModeFill];
					[enc setDepthClipMode:Q4M_RASTER_DEPTH_CLAMP( cmd.raster )
						? MTLDepthClipModeClamp : MTLDepthClipModeClip];
					active->boundRaster = cmd.raster;
				}

				if ( psoKey.layout != Q4M_LAYOUT_NONE ) {
					id<MTLBuffer> vb = nil;
					NSUInteger vbOff = 0u;
					if ( ( cmd.flags & Q4M_DRAW_FLAG_VB_STATIC ) != 0u
							&& cmd.u.draw.vb_offset > 0u && cmd.u.draw.vb_offset < Q4M_MAX_STATIC_BUFS
							&& m->staticBufs[ cmd.u.draw.vb_offset ] ) {
						vb = m->staticBufs[ cmd.u.draw.vb_offset ];
						vbOff = 0u;
					} else if ( !q4m_resolve_dyn( m, slot, cmd.u.draw.vb_offset, &vb, &vbOff ) ) {
						break;
					}
					[enc setVertexBuffer:vb offset:vbOff atIndex:Q4M_VBUF_DRAWVERT];
					if ( ( cmd.flags & Q4M_DRAW_FLAG_HAS_AUX ) != 0u && cmd.u.draw.aux_offset != Q4M_OFFSET_NONE ) {
						id<MTLBuffer> auxBuf = nil;
						NSUInteger auxOff = 0u;
						if ( !q4m_resolve_dyn( m, slot, cmd.u.draw.aux_offset, &auxBuf, &auxOff ) ) {
							break;
						}
						[enc setVertexBuffer:auxBuf offset:auxOff atIndex:Q4M_VBUF_AUX];
					}
				}
				if ( cmd.u.draw.ubo_draw_offset != Q4M_OFFSET_NONE ) {
					id<MTLBuffer> drawBuf = nil;
					NSUInteger drawOff = 0u;
					if ( !q4m_resolve_dyn( m, slot, cmd.u.draw.ubo_draw_offset, &drawBuf, &drawOff ) ) {
						break;
					}
					[enc setVertexBuffer:drawBuf offset:drawOff atIndex:Q4M_BUF_DRAW];
					[enc setFragmentBuffer:drawBuf offset:drawOff atIndex:Q4M_BUF_DRAW];
				}
				if ( cmd.u.draw.ubo_stage_offset != Q4M_OFFSET_NONE ) {
					id<MTLBuffer> stBuf = nil;
					NSUInteger stOff = 0u;
					if ( !q4m_resolve_dyn( m, slot, cmd.u.draw.ubo_stage_offset, &stBuf, &stOff ) ) {
						break;
					}
					if ( ( cmd.flags & Q4M_DRAW_FLAG_UBO_INTERACTION ) != 0u ) {
						[enc setVertexBuffer:stBuf offset:stOff atIndex:Q4M_BUF_INTERACTION];
						[enc setFragmentBuffer:stBuf offset:stOff atIndex:Q4M_BUF_INTERACTION];
					} else if ( ( cmd.flags & Q4M_DRAW_FLAG_UBO_STAGE ) != 0u ) {
						[enc setVertexBuffer:stBuf offset:stOff atIndex:Q4M_BUF_STAGE];
						[enc setFragmentBuffer:stBuf offset:stOff atIndex:Q4M_BUF_STAGE];
					}
				}

				for ( NSUInteger t = 0u; t < 6u; ++t ) {
					const uint32_t th = cmd.u.draw.tex[ t ];
					id<MTLSamplerState> smp = nil;
					id<MTLTexture> tex = nil;
					if ( th != 0u ) {
						tex = q4m_texture_get_sample( m, th, &smp );
						if ( psoKey.fs == Q4M_FS_SCALE && m->postSamplerLinear ) {
							smp = m->postSamplerLinear;
						}
					} else if ( ( t == 0u && psoKey.fs != Q4M_FS_NONE && psoKey.cube == 0u )
							|| psoKey.fs == Q4M_FS_INTERACTION
							|| ( psoKey.fs == Q4M_FS_HEATHAZE && ( t == 2u || t == 5u ) )
							|| ( psoKey.fs == Q4M_FS_PLAYER_BRIGHTSKIN && t == 1u ) ) {
						tex = m->whiteTex;
						smp = m->defaultSampler;
					}
					if ( tex && tex != active->boundTextures[t] ) {
						[enc setFragmentTexture:tex atIndex:t];
						active->boundTextures[t] = tex;
					}
					if ( smp && smp != active->boundSamplers[t] ) {
						[enc setFragmentSamplerState:smp atIndex:t];
						active->boundSamplers[t] = smp;
					}
				}

				const MTLPrimitiveType ptype = q4m_mtl_prim( cmd.prim );
				if ( cmd.op == Q4M_CMD_DRAW_INDEXED ) {
					id<MTLBuffer> ib = nil;
					NSUInteger ibOff = 0u;
					if ( ( cmd.flags & Q4M_DRAW_FLAG_IB_STATIC ) != 0u
							&& cmd.u.draw.ib_offset > 0u && cmd.u.draw.ib_offset < Q4M_MAX_STATIC_BUFS
							&& m->staticBufs[ cmd.u.draw.ib_offset ] ) {
						ib = m->staticBufs[ cmd.u.draw.ib_offset ];
						ibOff = 0u;
					} else if ( !q4m_resolve_dyn( m, slot, cmd.u.draw.ib_offset, &ib, &ibOff ) ) {
						break;
					}
					const MTLIndexType itype = ( cmd.flags & Q4M_DRAW_FLAG_INDEX_U32 ) != 0u
						? MTLIndexTypeUInt32 : MTLIndexTypeUInt16;
					[enc drawIndexedPrimitives:ptype
					                indexCount:(NSUInteger)cmd.u.draw.count
					                 indexType:itype
					               indexBuffer:ib
					         indexBufferOffset:ibOff];
				} else {
					[enc drawPrimitives:ptype
					        vertexStart:(NSUInteger)cmd.u.draw.first_vertex
					        vertexCount:(NSUInteger)cmd.u.draw.count];
				}
				m->drawCalls++;
				m->statsDraws++;
				break;
			}
			default:
				break;
		}
	}

	if ( !keepOpen ) {
		if ( plan && plan->apply_inplace_gamma ) {
			if ( q4m_post_encode_inplace_tile_gamma( m, enc, list, rtW, rtH, active->depthTex != nil ) ) {
				if ( ioAppliedInplaceGamma ) {
					*ioAppliedInplaceGamma = YES;
				}
			}
		}

		[enc endEncoding];
		id<MTLTexture> resolveColor = active->resolveColor;
		id<MTLTexture> resolveDepth = active->resolveDepth;
		active->enc = nil;
		active->colorTex = nil;
		active->resolveColor = nil;
		active->depthTex = nil;
		active->resolveDepth = nil;
		active->boundPso = nil;
		active->boundDss = nil;
		active->rtW = 0u;
		active->rtH = 0u;
		active->boundRaster = 0xffu;
		active->boundStencilRef = 0xffffffffu;

		q4m_rt_encode_copy_render( m, cb, &seg, resolveColor, resolveDepth, ioFencePending );
	}
}

static const bool s_profile = getenv( "Q4M_PROFILE" ) != nullptr;
static double s_buildStart, s_frameWait;

static id<MTLCommandBuffer> q4m_submit_list( Q4MRuntime *m, const q4m_cmd_list_t *list,
                                             BOOL countForPresent, BOOL advanceSlot ) {
	if ( !m || !m->device || !m->queue ) {
		return nil;
	}
	if ( !m->frameSemHeld ) {
		dispatch_semaphore_wait( m->frameSem, DISPATCH_TIME_FOREVER );
		m->frameSemHeld = YES;
		const uint32_t slot = m->frameSlot;
		[m->slotRetired[ slot ] removeAllObjects];
		q4m_buffers_begin_slot( m, slot );
	}

	q4m_buffers_flush_uploads( m, NO );

	const uint32_t slot = m->frameSlot;
	id<MTLTexture> target = m->color[ slot ];
	id<MTLCommandBuffer> cb = target ? [m->queue commandBuffer] : nil;
	if ( !cb ) {
		dispatch_semaphore_signal( m->frameSem );
		m->frameSemHeld = NO;
		return nil;
	}
	cb.label = [NSString stringWithFormat:@"q4m.frame[%u]", slot];

	if ( m->uploadEvent && m->uploadEventPending > 0u ) {
		[cb encodeWaitForEvent:m->uploadEvent value:m->uploadEventPending];
		m->uploadEventPending = 0u;
	}

	const double encoding = s_profile ? CACurrentMediaTime() : 0;
	unsigned blocked = 0;
	BOOL fencePending = NO;
	BOOL appliedInplaceGamma = NO;
	if ( list != NULL && list->seg_count > 0u ) {
		uint32_t stackOrder[ 64 ];
		q4m_seg_plan_t stackPlans[ 64 ];
		uint32_t *order = stackOrder;
		q4m_seg_plan_t *plans = stackPlans;
		if ( list->seg_count > 64u ) {
			order = static_cast<uint32_t *>( malloc( sizeof( uint32_t ) * list->seg_count ) );
			plans = static_cast<q4m_seg_plan_t *>( malloc( sizeof( q4m_seg_plan_t ) * list->seg_count ) );
		}
		if ( order != NULL && plans != NULL ) {
			q4m_schedule_segments( list, order, plans, s_profile ? &blocked : nullptr );
			q4m_build_segment_plans( m, list, order, plans, advanceSlot );
			q4m_active_pass_t active = {};
			active.boundRaster = 0xffu;
			active.boundStencilRef = 0xffffffffu;
			for ( uint32_t pos = 0u; pos < list->seg_count; ++pos ) {
				q4m_encode_segment( m, cb, list, order[ pos ], &plans[ pos ], slot, &active,
					&fencePending, &appliedInplaceGamma );
			}
			if ( active.enc ) {
				[active.enc endEncoding];
				active.enc = nil;
			}
		}
		if ( order != stackOrder ) {
			free( order );
		}
		if ( plans != stackPlans ) {
			free( plans );
		}
	} else {
		MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
		rpd.colorAttachments[ 0 ].texture = target;
		rpd.colorAttachments[ 0 ].loadAction = MTLLoadActionClear;
		rpd.colorAttachments[ 0 ].storeAction = MTLStoreActionStore;
		rpd.colorAttachments[ 0 ].clearColor = MTLClearColorMake( 0.0, 0.0, 0.0, 1.0 );
		id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rpd];
		if ( enc ) {
			enc.label = @"q4m.clear";
			[enc endEncoding];
		}
	}

	if ( !appliedInplaceGamma && q4m_post_color_mapping_needed( list ) ) {
		target = q4m_post_encode_fallback_gamma( m, cb, list, slot, target );
	}

	const double submitTime = CACurrentMediaTime();
	const BOOL isOffscreen = ( m->offscreen || !m->layer ) ? YES : NO;
	const uintptr_t texId = (uintptr_t)(__bridge void *)target;
	dispatch_semaphore_t sem = m->frameSem;
	const int frame = countForPresent && list ? list->frame_count : -1;
	const unsigned int generation = Q4M_GpuFrameTiming_Generation();
	__weak Q4MRuntime *weakM = m;
	[cb addCompletedHandler:^( id<MTLCommandBuffer> completed ) {
		Q4MRuntime *live = weakM;
		if ( live ) {
			const double gpuSec = completed.GPUEndTime - completed.GPUStartTime;
			if ( completed.status == MTLCommandBufferStatusCompleted && gpuSec > 0.0 ) {
				q4m_present_record_gpu_time( live, gpuSec, frame, generation );
			}
			if ( isOffscreen && countForPresent ) {
				q4m_present_notify_offscreen_complete( live, submitTime, texId, frame );
			}
		}
		dispatch_semaphore_signal( sem );
	}];

	m->slotFrame[ slot ] = frame;
	m->slotSubmitTime[ slot ] = submitTime;
	m->slotPresentTex[ slot ] = target;
	m->slotGameCB[ slot ] = cb;
	m->frameSemHeld = NO;
	const double committing = s_profile ? CACurrentMediaTime() : 0;
	[cb commit];
	if ( s_profile && list ) {
		fprintf( stderr, "q4mp frame=%d build=%.3f encode=%.3f commit=%.3f frameSem=%.3f blocked=%u "
			"ui=%llu depth=%llu ambient=%llu interaction=%llu shadow=%llu fog=%llu blend=%llu soft=%llu material=%llu scale=%llu player=%llu\n",
			list->frame_count, ( encoding - s_buildStart ) * 1000, ( committing - encoding ) * 1000,
			( CACurrentMediaTime() - committing ) * 1000, s_frameWait * 1000, blocked,
			(unsigned long long)list->draws_2d, (unsigned long long)list->draws_depth, (unsigned long long)list->draws_ambient, (unsigned long long)list->draws_interaction,
			(unsigned long long)list->draws_shadow, (unsigned long long)list->draws_fog, (unsigned long long)list->draws_blendlight, (unsigned long long)list->draws_soft_particle,
			(unsigned long long)list->draws_material, (unsigned long long)list->draws_post_scale, (unsigned long long)list->draws_player_vis );
		s_buildStart = CACurrentMediaTime();
		s_frameWait = 0;
	}

	m->lastSubmittedSlot = slot;
	if ( advanceSlot ) {
		m->frameSlot = ( slot + 1u ) % Q4M_FRAME_SLOTS;
	}
	if ( countForPresent ) {
		m->framesRendered++;
	}
	return cb;
}

bool Q4M_Backend_BeginFrame( int frameCount ) {
	(void)frameCount;
	Q4MRuntime *m = g_q4m;
	if ( !m || !m->device || !m->queue ) {
		return false;
	}
	@autoreleasepool {
		m->sceneScale = 100;
		s_frameWait = 0;
		if ( m->dynGrowTarget > 0u ) {
			q4m_buffers_grow_if_needed( m );
		}
		if ( !m->frameSemHeld ) {
			const double before = s_profile ? CACurrentMediaTime() : 0;
			dispatch_semaphore_wait( m->frameSem, DISPATCH_TIME_FOREVER );
			if ( s_profile ) s_frameWait = CACurrentMediaTime() - before;
			m->frameSemHeld = YES;
			const uint32_t slot = m->frameSlot;
			[m->slotRetired[ slot ] removeAllObjects];
			q4m_buffers_begin_slot( m, slot );
		}
		if ( s_profile ) s_buildStart = CACurrentMediaTime();
		return true;
	}
}

void Q4M_Backend_EndFrame( const q4m_cmd_list_t *list, int swapInterval ) {
	Q4MRuntime *m = g_q4m;
	if ( !m || !m->device || !m->queue ) {
		return;
	}
	@autoreleasepool {
		id<MTLCommandBuffer> cb = q4m_submit_list( m, list, YES, YES );
		if ( cb ) {
			q4m_present_frame( m, swapInterval );
		}
	}
}

bool Q4M_Backend_ReadPixels( const q4m_cmd_list_t *pendingList, int x, int y, int width, int height,
                             void *pixels, int components, bool takingScreenshot ) {
	Q4MRuntime *m = g_q4m;
	if ( !m || !m->device || !m->queue || width <= 0 || height <= 0 || pixels == NULL
			|| ( components != 3 && components != 4 ) ) {
		return false;
	}

	@autoreleasepool {
		if ( pendingList != NULL ) {
			const BOOL advance = takingScreenshot ? YES : NO;
			id<MTLCommandBuffer> cb = q4m_submit_list( m, pendingList, NO, advance );
			if ( cb ) {
				[cb waitUntilCompleted];
			}
			if ( !advance ) {
				dispatch_semaphore_wait( m->frameSem, DISPATCH_TIME_FOREVER );
				m->frameSemHeld = YES;
				const uint32_t keepSlot = m->frameSlot;
				[m->slotRetired[ keepSlot ] removeAllObjects];
				q4m_buffers_begin_slot( m, keepSlot );
			}
		}

		const uint32_t slot = m->lastSubmittedSlot;
		id<MTLTexture> src = ( slot < Q4M_FRAME_SLOTS ) ? m->slotPresentTex[ slot ] : nil;
		if ( !src ) {
			src = m->color[ 0 ];
		}
		if ( !src ) {
			return false;
		}
		if ( m->slotGameCB[ slot ] ) {
			[m->slotGameCB[ slot ] waitUntilCompleted];
		}

		const int fbW = (int)src.width;
		const int fbH = (int)src.height;
		if ( x < 0 || y < 0 || width > fbW || height > fbH || x > fbW - width || y > fbH - height ) {
			return false;
		}

		const NSUInteger srcX = (NSUInteger)x;
		const NSUInteger srcY = (NSUInteger)( fbH - y - height );
		const NSUInteger copyW = (NSUInteger)width;
		const NSUInteger copyH = (NSUInteger)height;
		const NSUInteger rowBytes = ( copyW * 4u + 255u ) & ~255u;
		const NSUInteger totalBytes = rowBytes * copyH;

		id<MTLBuffer> staging = [m->device newBufferWithLength:totalBytes options:MTLResourceStorageModeShared];
		if ( !staging ) {
			return false;
		}
		id<MTLCommandBuffer> cb = [m->queue commandBuffer];
		id<MTLBlitCommandEncoder> blit = cb ? [cb blitCommandEncoder] : nil;
		if ( !blit ) {
			return false;
		}
		[blit copyFromTexture:src
		          sourceSlice:0u
		          sourceLevel:0u
		         sourceOrigin:MTLOriginMake( srcX, srcY, 0u )
		           sourceSize:MTLSizeMake( copyW, copyH, 1u )
		             toBuffer:staging
		    destinationOffset:0u
		destinationBytesPerRow:rowBytes
		destinationBytesPerImage:totalBytes];
		[blit endEncoding];
		[cb commit];
		[cb waitUntilCompleted];

		const uint8_t *srcBytes = static_cast<const uint8_t *>( staging.contents );
		uint8_t *dstBytes = static_cast<uint8_t *>( pixels );
		const size_t dstStride = ( (size_t)width * (size_t)components + 3u ) & ~(size_t)3u;
		for ( NSUInteger row = 0u; row < copyH; row++ ) {
			const uint8_t *srcRow = srcBytes + ( copyH - 1u - row ) * rowBytes;
			uint8_t *dstRow = dstBytes + row * dstStride;
			for ( NSUInteger col = 0u; col < copyW; col++ ) {
				const uint8_t b = srcRow[ col * 4u + 0u ];
				const uint8_t g = srcRow[ col * 4u + 1u ];
				const uint8_t r = srcRow[ col * 4u + 2u ];
				dstRow[ col * (NSUInteger)components + 0u ] = r;
				dstRow[ col * (NSUInteger)components + 1u ] = g;
				dstRow[ col * (NSUInteger)components + 2u ] = b;
				if ( components == 4 ) {
					dstRow[ col * 4u + 3u ] = 255u;
				}
			}
			if ( dstStride > (size_t)width * (size_t)components ) {
				memset( dstRow + (size_t)width * (size_t)components, 0,
					dstStride - (size_t)width * (size_t)components );
			}
		}
		return true;
	}
}

#endif /* OPENQ4_RENDERER_MTL_MODULE */
