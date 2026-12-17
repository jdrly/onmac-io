// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#ifdef OPENQ4_RENDERER_MTL_MODULE

#include "q4m_metal.h"

void q4m_rt_resolve_textures( Q4MRuntime *m, const q4m_segment_t *seg, uint32_t slot,
                              id<MTLTexture> __autoreleasing *outResolveColor,
                              id<MTLTexture> __autoreleasing *outResolveDepth ) {
	id<MTLTexture> resolveColor = nil;
	id<MTLTexture> resolveDepth = nil;
	if ( m && seg != NULL ) {
		const bool isDefault = ( seg->color_handle == 0u && seg->depth_handle == 0u );
		if ( isDefault ) {
			resolveColor = m->color[ slot ];
			const bool wantMemless = ( m->depthMemoryless && seg->depth_persistent == 0u );
			if ( !wantMemless ) {
				resolveDepth = m->depth;
			}
		} else {
			const uint32_t ch = ( seg->color_count > 0u && seg->color_handles[ 0 ] != 0u )
				? seg->color_handles[ 0 ] : seg->color_handle;
			if ( ch != 0u ) {
				resolveColor = q4m_texture_get_attachment( m, seg->resolve_color ? seg->resolve_color : ch );
			}
			if ( seg->depth_handle != 0u ) {
				resolveDepth = q4m_texture_get_attachment( m, seg->resolve_depth ? seg->resolve_depth : seg->depth_handle );
			}
		}
	}
	if ( outResolveColor ) *outResolveColor = resolveColor;
	if ( outResolveDepth ) *outResolveDepth = resolveDepth;
}

MTLRenderPassDescriptor *q4m_rt_prepare_pass( Q4MRuntime *m, const q4m_segment_t *seg, uint32_t slot,
                                              const q4m_seg_plan_t *plan,
                                              id<MTLTexture> __autoreleasing *outColorTex,
                                              id<MTLTexture> __autoreleasing *outResolveColor,
                                              id<MTLTexture> __autoreleasing *outDepthTex,
                                              id<MTLTexture> __autoreleasing *outResolveDepth,
                                              uint32_t *outW, uint32_t *outH ) {
	if ( !m || seg == NULL ) {
		return nil;
	}

	const bool isDefault = ( seg->color_handle == 0u && seg->depth_handle == 0u );
	const bool clearColor = ( seg->clear_mask & Q4M_CLEAR_COLOR ) != 0u;
	const bool clearDepth = ( seg->clear_mask & Q4M_CLEAR_DEPTH ) != 0u;
	const bool clearStencil = ( seg->clear_mask & Q4M_CLEAR_STENCIL ) != 0u;
	const bool storeColor = plan ? plan->store_color : true;
	const bool storeMsaaColor = plan ? plan->store_msaa_color : true;
	const bool loadDepthDontCare = plan ? plan->load_depth_dontcare : false;
	const bool storeDepth = plan ? plan->store_depth : true;
	const bool storeMsaaDepth = plan ? plan->store_msaa_depth : true;
	const bool loadStencilDontCare = plan ? plan->load_stencil_dontcare : false;
	const bool storeStencil = plan ? plan->store_stencil : true;

	MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
	id<MTLTexture> colorTex = nil;
	id<MTLTexture> resolveColor = nil;
	id<MTLTexture> depthTex = nil;
	id<MTLTexture> resolveDepth = nil;
	uint32_t rtW = 0u;
	uint32_t rtH = 0u;

	if ( isDefault ) {
		resolveColor = m->color[ slot ];
		if ( !resolveColor ) {
			return nil;
		}
		const bool useMsaa = ( seg->samples > 1u ) && ( m->msaaColor != nil ) && ( m->msaaDepth != nil );
		colorTex = useMsaa ? m->msaaColor : resolveColor;
		rtW = (uint32_t)colorTex.width;
		rtH = (uint32_t)colorTex.height;

		rpd.colorAttachments[ 0 ].texture = colorTex;
		rpd.colorAttachments[ 0 ].loadAction = clearColor ? MTLLoadActionClear : MTLLoadActionLoad;
		rpd.colorAttachments[ 0 ].clearColor = MTLClearColorMake(
			seg->clear_rgba[ 0 ], seg->clear_rgba[ 1 ], seg->clear_rgba[ 2 ], seg->clear_rgba[ 3 ] );
		if ( useMsaa ) {
			if ( storeMsaaColor && storeColor ) {
				rpd.colorAttachments[ 0 ].resolveTexture = resolveColor;
				rpd.colorAttachments[ 0 ].storeAction = MTLStoreActionStoreAndMultisampleResolve;
			} else if ( storeColor ) {
				rpd.colorAttachments[ 0 ].resolveTexture = resolveColor;
				rpd.colorAttachments[ 0 ].storeAction = MTLStoreActionMultisampleResolve;
				m->statsDontCareStores++;
			} else if ( storeMsaaColor ) {
				rpd.colorAttachments[ 0 ].storeAction = MTLStoreActionStore;
			} else {
				rpd.colorAttachments[ 0 ].storeAction = MTLStoreActionDontCare;
				m->statsDontCareStores++;
			}
		} else {
			if ( storeColor ) {
				rpd.colorAttachments[ 0 ].storeAction = MTLStoreActionStore;
			} else {
				rpd.colorAttachments[ 0 ].storeAction = MTLStoreActionDontCare;
				m->statsDontCareStores++;
			}
		}

		const bool wantMemless = ( m->depthMemoryless && seg->depth_persistent == 0u );
		if ( useMsaa ) {
			if ( wantMemless && m->msaaDepthMemorylessTex != nil ) {
				depthTex = m->msaaDepthMemorylessTex;
				resolveDepth = nil;
			} else {
				depthTex = m->msaaDepth;
				resolveDepth = m->depth;
			}
		} else {
			if ( wantMemless && m->depthMemorylessTex != nil ) {
				depthTex = m->depthMemorylessTex;
				resolveDepth = nil;
			} else {
				depthTex = m->depth;
				resolveDepth = m->depth;
			}
		}

		if ( depthTex ) {
			const bool memless = ( depthTex.storageMode == MTLStorageModeMemoryless );
			rpd.depthAttachment.texture = depthTex;
			rpd.depthAttachment.clearDepth = seg->clear_depth;
			if ( memless ) {
				rpd.depthAttachment.loadAction = loadDepthDontCare ? MTLLoadActionDontCare : MTLLoadActionClear;
				rpd.depthAttachment.storeAction = MTLStoreActionDontCare;
			} else {
				rpd.depthAttachment.loadAction = loadDepthDontCare
					? MTLLoadActionDontCare
					: ( clearDepth ? MTLLoadActionClear : MTLLoadActionLoad );
				if ( useMsaa && resolveDepth != nil && resolveDepth != depthTex ) {
					if ( storeMsaaDepth && storeDepth ) {
						rpd.depthAttachment.resolveTexture = resolveDepth;
						rpd.depthAttachment.depthResolveFilter = MTLMultisampleDepthResolveFilterSample0;
						rpd.depthAttachment.storeAction = MTLStoreActionStoreAndMultisampleResolve;
					} else if ( storeDepth ) {
						rpd.depthAttachment.resolveTexture = resolveDepth;
						rpd.depthAttachment.depthResolveFilter = MTLMultisampleDepthResolveFilterSample0;
						rpd.depthAttachment.storeAction = MTLStoreActionMultisampleResolve;
						m->statsDontCareStores++;
					} else if ( storeMsaaDepth ) {
						rpd.depthAttachment.storeAction = MTLStoreActionStore;
					} else {
						rpd.depthAttachment.storeAction = MTLStoreActionDontCare;
						m->statsDontCareStores++;
					}
				} else {
					if ( storeDepth ) {
						rpd.depthAttachment.storeAction = MTLStoreActionStore;
					} else {
						rpd.depthAttachment.storeAction = MTLStoreActionDontCare;
						m->statsDontCareStores++;
					}
				}
			}
			if ( depthTex.pixelFormat == MTLPixelFormatDepth32Float_Stencil8 ) {
				rpd.stencilAttachment.texture = depthTex;
				rpd.stencilAttachment.clearStencil = seg->clear_stencil;
				if ( memless ) {
					rpd.stencilAttachment.loadAction = loadStencilDontCare ? MTLLoadActionDontCare : MTLLoadActionClear;
					rpd.stencilAttachment.storeAction = MTLStoreActionDontCare;
				} else {
					rpd.stencilAttachment.loadAction = loadStencilDontCare
						? MTLLoadActionDontCare
						: ( clearStencil ? MTLLoadActionClear : MTLLoadActionLoad );
					if ( storeStencil ) {
						rpd.stencilAttachment.storeAction = MTLStoreActionStore;
					} else {
						rpd.stencilAttachment.storeAction = MTLStoreActionDontCare;
						m->statsDontCareStores++;
					}
				}
			}
		}
	} else {
		uint32_t attachCount = 0u;
		if ( seg->has_draws == 0u && seg->color_count > 1u ) {
			attachCount = seg->color_count <= Q4M_MAX_COLOR_ATTACHMENTS
				? seg->color_count : Q4M_MAX_COLOR_ATTACHMENTS;
		} else if ( seg->color_handle != 0u ) {
			attachCount = 1u;
		}

		for ( uint32_t i = 0u; i < attachCount; ++i ) {
			const uint32_t h = ( i < seg->color_count && seg->color_handles[ i ] != 0u )
				? seg->color_handles[ i ] : seg->color_handle;
			id<MTLTexture> cTex = q4m_texture_get_attachment( m, h );
			if ( !cTex ) {
				continue;
			}
			rpd.colorAttachments[ i ].texture = cTex;
			if ( cTex.textureType == MTLTextureTypeCube ) {
				rpd.colorAttachments[ i ].slice = (NSUInteger)( seg->cube_face < 6u ? seg->cube_face : 0u );
			}
			rpd.colorAttachments[ i ].loadAction = clearColor ? MTLLoadActionClear : MTLLoadActionLoad;
			rpd.colorAttachments[ i ].storeAction = MTLStoreActionStore;
			rpd.colorAttachments[ i ].clearColor = MTLClearColorMake(
				seg->clear_rgba[ 0 ], seg->clear_rgba[ 1 ], seg->clear_rgba[ 2 ], seg->clear_rgba[ 3 ] );
			if ( i == 0u ) {
				colorTex = cTex;
				resolveColor = cTex;
				if ( seg->resolve_color ) {
					resolveColor = q4m_texture_get_attachment( m, seg->resolve_color );
					rpd.colorAttachments[ i ].resolveTexture = resolveColor;
					rpd.colorAttachments[ i ].storeAction = seg->final_resolve
						? MTLStoreActionMultisampleResolve : MTLStoreActionStoreAndMultisampleResolve;
				}
				rtW = (uint32_t)cTex.width;
				rtH = (uint32_t)cTex.height;
			}
		}

		if ( seg->depth_handle != 0u ) {
			depthTex = q4m_texture_get_attachment( m, seg->depth_handle );
			resolveDepth = depthTex;
			if ( depthTex ) {
				if ( rtW == 0u ) {
					rtW = (uint32_t)depthTex.width;
					rtH = (uint32_t)depthTex.height;
				}
				rpd.depthAttachment.texture = depthTex;
				rpd.depthAttachment.loadAction = loadDepthDontCare
					? MTLLoadActionDontCare
					: ( clearDepth ? MTLLoadActionClear : MTLLoadActionLoad );
				if ( seg->resolve_depth ) {
					resolveDepth = q4m_texture_get_attachment( m, seg->resolve_depth );
					rpd.depthAttachment.resolveTexture = resolveDepth;
					rpd.depthAttachment.depthResolveFilter = MTLMultisampleDepthResolveFilterSample0;
					rpd.depthAttachment.storeAction = seg->final_resolve
						? MTLStoreActionMultisampleResolve : MTLStoreActionStoreAndMultisampleResolve;
				} else if ( storeDepth ) {
					rpd.depthAttachment.storeAction = MTLStoreActionStore;
				} else {
					rpd.depthAttachment.storeAction = MTLStoreActionDontCare;
					m->statsDontCareStores++;
				}
				rpd.depthAttachment.clearDepth = seg->clear_depth;
				if ( depthTex.pixelFormat == MTLPixelFormatDepth32Float_Stencil8 ) {
					rpd.stencilAttachment.texture = depthTex;
					rpd.stencilAttachment.loadAction = loadStencilDontCare
						? MTLLoadActionDontCare
						: ( clearStencil ? MTLLoadActionClear : MTLLoadActionLoad );
					if ( storeStencil ) {
						rpd.stencilAttachment.storeAction = MTLStoreActionStore;
					} else {
						rpd.stencilAttachment.storeAction = MTLStoreActionDontCare;
						m->statsDontCareStores++;
					}
					rpd.stencilAttachment.clearStencil = seg->clear_stencil;
				}
			}
		}
		if ( !colorTex && !depthTex ) {
			return nil;
		}
	}

	if ( outColorTex ) *outColorTex = colorTex;
	if ( outResolveColor ) *outResolveColor = resolveColor;
	if ( outDepthTex ) *outDepthTex = depthTex;
	if ( outResolveDepth ) *outResolveDepth = resolveDepth;
	if ( outW ) *outW = rtW;
	if ( outH ) *outH = rtH;
	return rpd;
}

void q4m_rt_encode_copy_render( Q4MRuntime *m, id<MTLCommandBuffer> cb, const q4m_segment_t *seg,
                                id<MTLTexture> resolveColor, id<MTLTexture> resolveDepth,
                                BOOL *ioFencePending ) {
	if ( !m || !cb || seg == NULL || seg->copy_count == 0u ) {
		return;
	}
	id<MTLBlitCommandEncoder> blit = nil;
	const uint32_t count = seg->copy_count <= Q4M_MAX_SEG_COPIES ? seg->copy_count : Q4M_MAX_SEG_COPIES;
	for ( uint32_t ci = 0u; ci < count; ++ci ) {
		const q4m_seg_copy_t &cp = seg->copies[ ci ];
		if ( cp.dst_handle == 0u ) {
			continue;
		}
		id<MTLTexture> src = cp.is_depth ? resolveDepth : resolveColor;
		id<MTLTexture> dst = q4m_texture_get_attachment( m, cp.dst_handle );
		if ( !src || !dst || src == dst || src.sampleCount > 1 ) {
			continue;
		}
		if ( dst.pixelFormat != src.pixelFormat ) {
			m->copyRenderSkipped++;
			if ( m->copyRenderSkipped == 1u || m->debug ) {
				Q4M_LogWarning( "q4m: CopyRender skipped due to pixel format mismatch (depth=%u src=%u dst=%u skipped=%llu)",
					static_cast<unsigned>( cp.is_depth ),
					static_cast<unsigned>( src.pixelFormat ),
					static_cast<unsigned>( dst.pixelFormat ),
					static_cast<unsigned long long>( m->copyRenderSkipped ) );
			}
			continue;
		}

		const int32_t srcW = (int32_t)src.width;
		const int32_t srcH = (int32_t)src.height;
		const int32_t dstW = (int32_t)dst.width;
		const int32_t dstH = (int32_t)dst.height;
		int32_t reqW = cp.width;
		int32_t reqH = cp.height;
		int32_t sx = cp.src_x;
		int32_t syGL = cp.src_y;
		int32_t dx = cp.dst_x;
		int32_t dyGL = cp.dst_y;
		if ( sx < 0 ) { reqW += sx; dx -= sx; sx = 0; }
		if ( syGL < 0 ) { reqH += syGL; dyGL -= syGL; syGL = 0; }
		if ( dx < 0 ) { reqW += dx; sx -= dx; dx = 0; }
		if ( dyGL < 0 ) { reqH += dyGL; syGL -= dyGL; dyGL = 0; }
		if ( dx + reqW > dstW ) reqW = dstW - dx;
		if ( dyGL + reqH > dstH ) reqH = dstH - dyGL;
		if ( sx + reqW > srcW ) reqW = srcW - sx;
		if ( syGL + reqH > srcH ) reqH = srcH - syGL;
		const int32_t sy = srcH - syGL - reqH;
		const int32_t dy = dstH - dyGL - reqH;
		if ( reqW <= 0 || reqH <= 0 || sx < 0 || sy < 0 || dx < 0 || dy < 0 ) {
			continue;
		}

		const NSUInteger srcSlice = ( !cp.is_depth && src.textureType == MTLTextureTypeCube && seg->cube_face < 6u )
			? (NSUInteger)seg->cube_face : 0u;
		const NSUInteger dstSlice = ( !cp.is_depth && cp.cube_face >= 0 && cp.cube_face < 6
				&& dst.textureType == MTLTextureTypeCube )
			? (NSUInteger)cp.cube_face : 0u;

		if ( !blit ) {
			blit = [cb blitCommandEncoder];
			if ( !blit ) {
				return;
			}
			blit.label = ( count > 1u ) ? @"q4m.copyPair" : ( cp.is_depth ? @"q4m.copyDepth" : @"q4m.copyRender" );
		}
		[blit copyFromTexture:src
		          sourceSlice:srcSlice
		          sourceLevel:0u
		         sourceOrigin:MTLOriginMake( (NSUInteger)sx, (NSUInteger)sy, 0u )
		           sourceSize:MTLSizeMake( (NSUInteger)reqW, (NSUInteger)reqH, 1u )
		            toTexture:dst
		     destinationSlice:dstSlice
		     destinationLevel:0u
		    destinationOrigin:MTLOriginMake( (NSUInteger)dx, (NSUInteger)dy, 0u )];
		if ( cp.is_depth ) {
			m->statsCopiesDepth++;
		} else {
			m->statsCopiesColor++;
		}
	}
	if ( blit ) {
		if ( m->blitFence ) {
			[blit updateFence:m->blitFence];
			if ( ioFencePending ) *ioFencePending = YES;
		}
		[blit endEncoding];
	}
}

#endif /* OPENQ4_RENDERER_MTL_MODULE */
