// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#ifdef OPENQ4_RENDERER_MTL_MODULE

#include "q4m_metal.h"

static MTLPixelFormat q4m_mtl_pixel_format( q4m_pixfmt_t fmt ) {
	switch ( fmt ) {
		case Q4M_PIXFMT_RGBA8:             return MTLPixelFormatRGBA8Unorm;
		case Q4M_PIXFMT_BGRA8:             return MTLPixelFormatBGRA8Unorm;
		case Q4M_PIXFMT_SRGBA8:            return MTLPixelFormatRGBA8Unorm_sRGB;
		case Q4M_PIXFMT_RGBA16F:           return MTLPixelFormatRGBA16Float;
		case Q4M_PIXFMT_B5G6R5:            return MTLPixelFormatB5G6R5Unorm;
		case Q4M_PIXFMT_R8:                return MTLPixelFormatR8Unorm;
		case Q4M_PIXFMT_RG8:               return MTLPixelFormatRG8Unorm;
		case Q4M_PIXFMT_R16:               return MTLPixelFormatR16Unorm;
		case Q4M_PIXFMT_RG16:              return MTLPixelFormatRG16Unorm;
		case Q4M_PIXFMT_BC1_RGBA:          return MTLPixelFormatBC1_RGBA;
		case Q4M_PIXFMT_BC3_RGBA:          return MTLPixelFormatBC3_RGBA;
		case Q4M_PIXFMT_BC7_RGBA:          return MTLPixelFormatBC7_RGBAUnorm;
		case Q4M_PIXFMT_BC6H_UFLOAT:       return MTLPixelFormatBC6H_RGBUfloat;
		case Q4M_PIXFMT_BC6H_SFLOAT:       return MTLPixelFormatBC6H_RGBFloat;
		case Q4M_PIXFMT_ETC2_RGB8:         return MTLPixelFormatETC2_RGB8;
		case Q4M_PIXFMT_ETC2_RGBA8:        return MTLPixelFormatEAC_RGBA8;
		case Q4M_PIXFMT_EAC_RG11:          return MTLPixelFormatEAC_RG11Unorm;
		case Q4M_PIXFMT_DEPTH32F:          return MTLPixelFormatDepth32Float;
		case Q4M_PIXFMT_DEPTH32F_STENCIL8: return MTLPixelFormatDepth32Float_Stencil8;
		default:                           return MTLPixelFormatInvalid;
	}
}

static MTLTextureSwizzle q4m_mtl_swizzle_ch( uint8_t ch ) {
	switch ( ch ) {
		case Q4M_SWIZZLE_ZERO:  return MTLTextureSwizzleZero;
		case Q4M_SWIZZLE_ONE:   return MTLTextureSwizzleOne;
		case Q4M_SWIZZLE_RED:   return MTLTextureSwizzleRed;
		case Q4M_SWIZZLE_GREEN: return MTLTextureSwizzleGreen;
		case Q4M_SWIZZLE_BLUE:  return MTLTextureSwizzleBlue;
		case Q4M_SWIZZLE_ALPHA: return MTLTextureSwizzleAlpha;
		default:                return MTLTextureSwizzleRed;
	}
}

static MTLTextureSwizzleChannels q4m_mtl_swizzle( q4m_swizzle_t s ) {
	return MTLTextureSwizzleChannelsMake(
		q4m_mtl_swizzle_ch( s.r ),
		q4m_mtl_swizzle_ch( s.g ),
		q4m_mtl_swizzle_ch( s.b ),
		q4m_mtl_swizzle_ch( s.a ) );
}

static bool q4m_pixfmt_is_depth( q4m_pixfmt_t fmt ) {
	return fmt == Q4M_PIXFMT_DEPTH32F || fmt == Q4M_PIXFMT_DEPTH32F_STENCIL8;
}

static bool q4m_swizzle_is_identity( q4m_swizzle_t s ) {
	return s.r == Q4M_SWIZZLE_RED
		&& s.g == Q4M_SWIZZLE_GREEN
		&& s.b == Q4M_SWIZZLE_BLUE
		&& s.a == Q4M_SWIZZLE_ALPHA;
}

static MTLSamplerAddressMode q4m_mtl_address_mode( uint8_t mode ) {
	switch ( mode ) {
		case Q4M_ADDR_CLAMP:        return MTLSamplerAddressModeClampToEdge;
		case Q4M_ADDR_CLAMP_ZERO:   return MTLSamplerAddressModeClampToZero;
		case Q4M_ADDR_CLAMP_ALPHA0: return MTLSamplerAddressModeClampToZero;
		case Q4M_ADDR_REPEAT:
		default:                    return MTLSamplerAddressModeRepeat;
	}
}

id<MTLSamplerState> q4m_texture_get_sampler( Q4MRuntime *m, const q4m_sampler_desc_t *desc ) {
	if ( !m || !m->device ) {
		return nil;
	}
	q4m_sampler_desc_t key;
	if ( desc != NULL ) {
		key = *desc;
	} else {
		memset( &key, 0, sizeof( key ) );
		key.min_linear = 1u;
		key.mag_linear = 1u;
		key.mip_mode = Q4M_MIP_NONE;
		key.address_mode = Q4M_ADDR_CLAMP;
		key.max_anisotropy = 1u;
	}
	if ( key.max_anisotropy < 1u ) key.max_anisotropy = 1u;
	if ( key.max_anisotropy > 16u ) key.max_anisotropy = 16u;

	for ( uint32_t i = 0; i < m->samplerCount; i++ ) {
		if ( m->samplerCache[ i ].used
				&& memcmp( &m->samplerCache[ i ].key, &key, sizeof( key ) ) == 0 ) {
			return m->samplerCache[ i ].state;
		}
	}

	MTLSamplerDescriptor *sd = [MTLSamplerDescriptor new];
	sd.minFilter = key.min_linear ? MTLSamplerMinMagFilterLinear : MTLSamplerMinMagFilterNearest;
	sd.magFilter = key.mag_linear ? MTLSamplerMinMagFilterLinear : MTLSamplerMinMagFilterNearest;
	if ( key.mip_mode == Q4M_MIP_LINEAR ) {
		sd.mipFilter = MTLSamplerMipFilterLinear;
	} else if ( key.mip_mode == Q4M_MIP_NEAREST ) {
		sd.mipFilter = MTLSamplerMipFilterNearest;
	} else {
		sd.mipFilter = MTLSamplerMipFilterNotMipmapped;
	}
	const MTLSamplerAddressMode addr = q4m_mtl_address_mode( key.address_mode );
	sd.sAddressMode = addr;
	sd.tAddressMode = addr;
	sd.rAddressMode = addr;
	sd.maxAnisotropy = (NSUInteger)key.max_anisotropy;
	sd.normalizedCoordinates = YES;

	id<MTLSamplerState> state = [m->device newSamplerStateWithDescriptor:sd];
	if ( !state ) {
		return m->defaultSampler;
	}
	if ( m->samplerCount < Q4M_MAX_SAMPLERS ) {
		const uint32_t idx = m->samplerCount++;
		m->samplerCache[ idx ].key = key;
		m->samplerCache[ idx ].state = state;
		m->samplerCache[ idx ].used = YES;
	}
	return state;
}

bool q4m_texture_init( Q4MRuntime *m, char *outReason, int reasonLength ) {
	if ( !m || !m->device ) {
		return false;
	}
	@autoreleasepool {
		q4m_sampler_desc_t defSmp;
		memset( &defSmp, 0, sizeof( defSmp ) );
		defSmp.min_linear = 1u;
		defSmp.mag_linear = 1u;
		defSmp.mip_mode = Q4M_MIP_NONE;
		defSmp.address_mode = Q4M_ADDR_CLAMP;
		defSmp.max_anisotropy = 1u;
		m->defaultSampler = q4m_texture_get_sampler( m, &defSmp );
		if ( !m->defaultSampler ) {
			if ( outReason != NULL && reasonLength > 0 ) {
				snprintf( outReason, static_cast<size_t>( reasonLength ),
					"q4m: failed to create default MTLSamplerState" );
			}
			return false;
		}

		MTLTextureDescriptor *wd = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
		                                                                              width:1
		                                                                             height:1
		                                                                          mipmapped:NO];
		wd.storageMode = MTLStorageModePrivate;
		wd.hazardTrackingMode = MTLHazardTrackingModeUntracked;
		wd.usage = MTLTextureUsageShaderRead;
		m->whiteTex = [m->device newTextureWithDescriptor:wd];
		if ( !m->whiteTex ) {
			if ( outReason != NULL && reasonLength > 0 ) {
				snprintf( outReason, static_cast<size_t>( reasonLength ),
					"q4m: failed to allocate 1x1 fallback white texture" );
			}
			return false;
		}
		m->whiteTex.label = @"q4m.white1x1";

		id<MTLBuffer> stage = nil;
		uint32_t stageOff = 0u;
		void *mapped = q4m_buffers_alloc_staging( m, 4u, 16u, &stage, &stageOff );
		if ( mapped && stage ) {
			const uint8_t white[4] = { 255u, 255u, 255u, 255u };
			memcpy( mapped, white, 4u );
			id<MTLBlitCommandEncoder> blit = q4m_buffers_ensure_upload_blit( m );
			if ( blit ) {
				[blit copyFromBuffer:stage
				        sourceOffset:(NSUInteger)stageOff
				   sourceBytesPerRow:4u
				 sourceBytesPerImage:4u
				          sourceSize:MTLSizeMake( 1u, 1u, 1u )
				           toTexture:m->whiteTex
				    destinationSlice:0u
				    destinationLevel:0u
				   destinationOrigin:MTLOriginMake( 0u, 0u, 0u )];
			}
		}
		return true;
	}
}

void q4m_texture_shutdown( Q4MRuntime *m ) {
	if ( !m ) {
		return;
	}
	for ( uint32_t i = 0; i < Q4M_MAX_TEXTURES; i++ ) {
		m->texSlots[ i ].pending = nil;
		m->texSlots[ i ].poolKey = nil;
		m->texSlots[ i ].baseTex = nil;
		m->texSlots[ i ].sampleTex = nil;
		m->texSlots[ i ].sampler = nil;
		m->texSlots[ i ].used = NO;
	}
	for ( uint32_t i = 0; i < Q4M_MAX_SAMPLERS; i++ ) {
		m->samplerCache[ i ].state = nil;
		m->samplerCache[ i ].used = NO;
	}
	m->samplerCount = 0u;
	m->whiteTex = nil;
	m->defaultSampler = nil;
}

static bool q4m_scene_target( const char *name ) {
	return name && ( !strncasecmp( name, "_forwardRender", 14 )
		|| !strncasecmp( name, "_postProcess", 12 )
		|| !strcasecmp( name, "_currentRender" ) || !strcasecmp( name, "_currentDepth" ) );
}

static void q4m_materialize_target( Q4MRuntime *m, q4m_tex_slot_t &slot ) {
	if ( !slot.pending ) return;
	id<MTLTexture> tex = m->sceneTargets[ slot.poolKey ];
	if ( tex ) {
		[m->sceneTargets removeObjectForKey:slot.poolKey];
		[m->sceneKeys removeObject:slot.poolKey];
	} else {
		tex = [m->device newTextureWithDescriptor:slot.pending];
		if ( !tex ) {
			Q4M_LogWarning( "q4m: failed to allocate %s", slot.poolKey.UTF8String );
			return;
		}
		m->statsTargetNew++;
		tex.label = slot.poolKey;
	}
	slot.baseTex = tex;
	slot.sampleTex = tex;
	slot.pending = nil;
}

id<MTLTexture> q4m_texture_get_sample( Q4MRuntime *m, uint32_t handle, id<MTLSamplerState> __autoreleasing *outSampler ) {
	if ( !m ) {
		if ( outSampler ) *outSampler = nil;
		return nil;
	}
	if ( handle > 0u && handle < Q4M_MAX_TEXTURES && q4m_texture_get_attachment( m, handle ) ) {
		if ( outSampler ) {
			*outSampler = m->texSlots[ handle ].sampler ? m->texSlots[ handle ].sampler : m->defaultSampler;
		}
		return m->texSlots[ handle ].sampleTex;
	}
	if ( outSampler ) {
		*outSampler = m->defaultSampler;
	}
	return m->whiteTex;
}

id<MTLTexture> q4m_texture_get_attachment( Q4MRuntime *m, uint32_t handle ) {
	if ( !m || handle == 0u || handle >= Q4M_MAX_TEXTURES || !m->texSlots[ handle ].used ) {
		return nil;
	}
	if ( m->texSlots[ handle ].pending ) q4m_materialize_target( m, m->texSlots[ handle ] );
	return m->texSlots[ handle ].baseTex;
}

bool Q4M_Backend_ImageAlloc( unsigned int handle, const q4m_image_desc_t *desc ) {
	Q4MRuntime *m = g_q4m;
	if ( !m || !m->device || handle == 0u || handle >= Q4M_MAX_TEXTURES || desc == NULL ) {
		return false;
	}
	const MTLPixelFormat fmt = q4m_mtl_pixel_format( desc->pixel_format );
	if ( fmt == MTLPixelFormatInvalid || desc->width == 0u || desc->height == 0u ) {
		return false;
	}

	@autoreleasepool {
		Q4M_Backend_ImagePurge( handle );

		MTLTextureDescriptor *td = [MTLTextureDescriptor new];
		td.pixelFormat = fmt;
		td.width = (NSUInteger)desc->width;
		td.height = (NSUInteger)desc->height;
		td.mipmapLevelCount = (NSUInteger)( desc->mip_levels > 0u ? desc->mip_levels : 1u );

		if ( desc->samples > 1u && desc->tex_type == Q4M_TEXTYPE_2D ) {
			td.textureType = MTLTextureType2DMultisample;
			td.sampleCount = (NSUInteger)q4m_device_clamp_samples( m->device, (int)desc->samples );
			td.mipmapLevelCount = 1u;
		} else if ( desc->tex_type == Q4M_TEXTYPE_CUBE ) {
			td.textureType = MTLTextureTypeCube;
			td.height = td.width;
		} else if ( desc->tex_type == Q4M_TEXTYPE_2D_ARRAY ) {
			td.textureType = MTLTextureType2DArray;
			td.arrayLength = (NSUInteger)( desc->depth > 0u ? desc->depth : 1u );
		} else if ( desc->tex_type == Q4M_TEXTYPE_3D ) {
			td.textureType = MTLTextureType3D;
			td.depth = (NSUInteger)( desc->depth > 0u ? desc->depth : 1u );
		} else {
			td.textureType = MTLTextureType2D;
		}

		td.storageMode = MTLStorageModePrivate;
		td.hazardTrackingMode = desc->is_dynamic ? MTLHazardTrackingModeTracked : MTLHazardTrackingModeUntracked;

		const bool isDepth = q4m_pixfmt_is_depth( desc->pixel_format );
		const bool needsSwizzle = !isDepth && !q4m_swizzle_is_identity( desc->swizzle );
		const bool isRT = desc->is_render_target != 0u;

		MTLTextureUsage usage = MTLTextureUsageShaderRead;
		if ( isRT ) {
			usage |= MTLTextureUsageRenderTarget;
			if ( needsSwizzle ) {
				usage |= MTLTextureUsagePixelFormatView;
			}
		} else if ( needsSwizzle ) {
			td.swizzle = q4m_mtl_swizzle( desc->swizzle );
		}
		td.usage = usage;

		q4m_tex_slot_t &slot = m->texSlots[ handle ];
		id<MTLTexture> baseTex = nil;
		if ( isRT && desc->is_dynamic && !needsSwizzle && desc->tex_type == Q4M_TEXTYPE_2D
				&& td.mipmapLevelCount == 1 && q4m_scene_target( desc->debug_name ) ) {
			slot.poolKey = [NSString stringWithFormat:@"%s:%ux%u:%u:%u", desc->debug_name,
				desc->width, desc->height, (unsigned)fmt, desc->samples];
			slot.poolGeneration = m->poolGeneration;
			slot.pending = td;
		} else {
			baseTex = [m->device newTextureWithDescriptor:td];
			if ( !baseTex ) return false;
			if ( isRT ) m->statsTargetNew++;
			if ( desc->debug_name && desc->debug_name[ 0 ] ) {
				baseTex.label = [NSString stringWithUTF8String:desc->debug_name];
			}
		}

		id<MTLTexture> sampleTex = baseTex;
		if ( isRT && needsSwizzle ) {
			const NSUInteger sliceCount = ( td.textureType == MTLTextureTypeCube ) ? 6u : td.arrayLength;
			id<MTLTexture> view = [baseTex newTextureViewWithPixelFormat:fmt
			                                                 textureType:td.textureType
			                                                      levels:NSMakeRange( 0u, td.mipmapLevelCount )
			                                                      slices:NSMakeRange( 0u, sliceCount )
			                                                     swizzle:q4m_mtl_swizzle( desc->swizzle )];
			if ( view ) {
				sampleTex = view;
			}
		}

		q4m_sampler_desc_t effSampler = desc->sampler;
		if ( isDepth ) {
			effSampler.min_linear = 0u;
			effSampler.mag_linear = 0u;
			effSampler.mip_mode = Q4M_MIP_NONE;
			effSampler.max_anisotropy = 1u;
		}

		m->texSlots[ handle ].baseTex = baseTex;
		m->texSlots[ handle ].sampleTex = sampleTex;
		m->texSlots[ handle ].sampler = q4m_texture_get_sampler( m, &effSampler );
		m->texSlots[ handle ].desc = *desc;
		m->texSlots[ handle ].desc.sampler = effSampler;
		m->texSlots[ handle ].desc.debug_name = NULL;
		m->texSlots[ handle ].used = YES;
		return true;
	}
}

bool Q4M_Backend_ImageUpload( unsigned int handle, const q4m_image_upload_t *upload ) {
	Q4MRuntime *m = g_q4m;
	if ( !m || !m->device || handle == 0u || handle >= Q4M_MAX_TEXTURES
			|| !q4m_texture_get_attachment( m, handle )
			|| upload == NULL || upload->data == NULL || upload->total_bytes == 0u ) {
		return false;
	}
	@autoreleasepool {
		id<MTLTexture> dst = m->texSlots[ handle ].baseTex;
		id<MTLBuffer> stage = nil;
		uint32_t stageOff = 0u;
		void *mapped = q4m_buffers_alloc_staging( m, (size_t)upload->total_bytes, 16u, &stage, &stageOff );
		if ( !mapped || !stage ) {
			return false;
		}
		memcpy( mapped, upload->data, (size_t)upload->total_bytes );

		id<MTLBlitCommandEncoder> blit = q4m_buffers_ensure_upload_blit( m );
		if ( !blit ) {
			return false;
		}

		const bool is3D = ( m->texSlots[ handle ].desc.tex_type == Q4M_TEXTYPE_3D );
		const NSUInteger dstSlice = is3D ? 0u : (NSUInteger)upload->z;
		const NSUInteger dstZ = is3D ? (NSUInteger)upload->z : 0u;
		[blit copyFromBuffer:stage
		        sourceOffset:(NSUInteger)stageOff
		   sourceBytesPerRow:(NSUInteger)upload->bytes_per_row
		 sourceBytesPerImage:(NSUInteger)upload->bytes_per_image
		          sourceSize:MTLSizeMake( (NSUInteger)upload->copy_width, (NSUInteger)upload->copy_height, 1u )
		           toTexture:dst
		    destinationSlice:dstSlice
		    destinationLevel:(NSUInteger)upload->mip_level
		   destinationOrigin:MTLOriginMake( (NSUInteger)upload->x, (NSUInteger)upload->y, dstZ )];
		return true;
	}
}

bool Q4M_Backend_ImageStageUpload( unsigned int handle, const q4m_image_upload_t *upload, uint32_t *outStagingOffset ) {
	Q4MRuntime *m = g_q4m;
	if ( !m || !m->device || handle == 0u || handle >= Q4M_MAX_TEXTURES
			|| !m->texSlots[ handle ].used || upload == NULL || upload->data == NULL || upload->total_bytes == 0u ) {
		return false;
	}
	const uint32_t slot = m->frameSlot % Q4M_FRAME_SLOTS;
	const size_t alignedOff = ( (size_t)m->stageCursor[ slot ] + 15u ) & ~(size_t)15u;
	const size_t needed = alignedOff + (size_t)upload->total_bytes;
	if ( m->stagePtr[ slot ] == NULL || needed > (size_t)m->stageSize[ slot ] ) {
		@autoreleasepool {
			size_t nextSize = m->stageSize[ slot ] > 0u ? (size_t)m->stageSize[ slot ] : ( 16u * 1024u * 1024u );
			while ( nextSize < needed && nextSize < ( 64u * 1024u * 1024u ) ) {
				nextSize <<= 1;
			}
			if ( nextSize < needed ) {
				return false;
			}
			id<MTLBuffer> grown = [m->device newBufferWithLength:(NSUInteger)nextSize
			                                             options:MTLResourceStorageModeShared];
			if ( !grown ) {
				return false;
			}
			grown.label = [NSString stringWithFormat:@"q4m.stage[%u]", slot];
			uint8_t *newPtr = static_cast<uint8_t *>( grown.contents );
			if ( m->stagePtr[ slot ] != NULL && m->stageCursor[ slot ] > 0u ) {
				memcpy( newPtr, m->stagePtr[ slot ], (size_t)m->stageCursor[ slot ] );
			}
			if ( m->stageBuf[ slot ] ) {
				q4m_device_retire_object( m, m->stageBuf[ slot ] );
			}
			m->stageBuf[ slot ] = grown;
			m->stagePtr[ slot ] = newPtr;
			m->stageSize[ slot ] = (uint32_t)nextSize;
		}
	}
	uint8_t *base = m->stagePtr[ slot ];
	if ( base == NULL ) {
		return false;
	}
	memcpy( base + alignedOff, upload->data, (size_t)upload->total_bytes );
	m->stageCursor[ slot ] = (uint32_t)needed;
	if ( outStagingOffset != NULL ) {
		*outStagingOffset = (uint32_t)alignedOff;
	}
	return true;
}

void Q4M_Backend_ImageSetSampler( unsigned int handle, const q4m_sampler_desc_t *sampler ) {
	Q4MRuntime *m = g_q4m;
	if ( !m || handle == 0u || handle >= Q4M_MAX_TEXTURES || !m->texSlots[ handle ].used || sampler == NULL ) {
		return;
	}
	@autoreleasepool {
		q4m_sampler_desc_t effSampler = *sampler;
		if ( q4m_pixfmt_is_depth( m->texSlots[ handle ].desc.pixel_format ) ) {
			effSampler.min_linear = 0u;
			effSampler.mag_linear = 0u;
			effSampler.mip_mode = Q4M_MIP_NONE;
			effSampler.max_anisotropy = 1u;
		}
		m->texSlots[ handle ].desc.sampler = effSampler;
		m->texSlots[ handle ].sampler = q4m_texture_get_sampler( m, &effSampler );
	}
}

void Q4M_Backend_ImagePurge( unsigned int handle ) {
	Q4MRuntime *m = g_q4m;
	if ( !m || handle == 0u || handle >= Q4M_MAX_TEXTURES || !m->texSlots[ handle ].used ) {
		return;
	}
	@autoreleasepool {
		q4m_tex_slot_t &slot = m->texSlots[ handle ];
		if ( slot.poolKey && slot.baseTex && slot.poolGeneration == m->poolGeneration ) {
			if ( m->sceneKeys.count >= 12 * Q4M_SCALE_SLOTS ) {
				[m->sceneTargets removeObjectForKey:m->sceneKeys.firstObject];
				[m->sceneKeys removeObjectAtIndex:0];
			}
			[m->sceneKeys removeObject:slot.poolKey];
			m->sceneTargets[ slot.poolKey ] = slot.baseTex;
			[m->sceneKeys addObject:slot.poolKey];
		}
		slot.poolKey = nil;
		slot.pending = nil;
		if ( m->texSlots[ handle ].baseTex ) {
			q4m_device_retire_object( m, m->texSlots[ handle ].baseTex );
		}
		if ( m->texSlots[ handle ].sampleTex && m->texSlots[ handle ].sampleTex != m->texSlots[ handle ].baseTex ) {
			q4m_device_retire_object( m, m->texSlots[ handle ].sampleTex );
		}
		m->texSlots[ handle ].baseTex = nil;
		m->texSlots[ handle ].sampleTex = nil;
		m->texSlots[ handle ].sampler = nil;
		m->texSlots[ handle ].used = NO;
	}
}

static float q4m_half_to_float( uint16_t h ) {
	const uint32_t sign = ( (uint32_t)h & 0x8000u ) << 16;
	const uint32_t exp  = ( h >> 10 ) & 0x1fu;
	const uint32_t mant = h & 0x3ffu;
	uint32_t f = 0u;
	if ( exp == 0u ) {
		if ( mant != 0u ) {
			float v = (float)mant / 1024.0f * ( 1.0f / 16384.0f );
			return sign ? -v : v;
		}
		f = sign;
	} else if ( exp == 31u ) {
		f = sign | 0x7f800000u | ( mant << 13 );
	} else {
		f = sign | ( ( exp + 112u ) << 23 ) | ( mant << 13 );
	}
	float out = 0.0f;
	memcpy( &out, &f, sizeof( out ) );
	return out;
}

static uint8_t q4m_float_to_u8( float v ) {
	if ( v <= 0.0f ) return 0u;
	if ( v >= 1.0f ) return 255u;
	return (uint8_t)( v * 255.0f + 0.5f );
}

bool Q4M_Backend_ImageReadPixelsRGBA8( unsigned int handle, int width, int height, bool flipY, void *outPixels ) {
	Q4MRuntime *m = g_q4m;
	if ( !m || !m->device || !m->queue || handle == 0u || handle >= Q4M_MAX_TEXTURES
			|| !q4m_texture_get_attachment( m, handle )
			|| width <= 0 || height <= 0 || outPixels == NULL ) {
		return false;
	}
	@autoreleasepool {
		q4m_buffers_flush_uploads( m, YES );
		id<MTLTexture> src = m->texSlots[ handle ].baseTex;
		const MTLPixelFormat fmt = src.pixelFormat;
		const bool isHalf = ( fmt == MTLPixelFormatRGBA16Float );
		const bool isBGRA = ( fmt == MTLPixelFormatBGRA8Unorm || fmt == MTLPixelFormatBGRA8Unorm_sRGB );
		const NSUInteger bpp = isHalf ? 8u : 4u;
		const NSUInteger copyW = (NSUInteger)width < src.width ? (NSUInteger)width : src.width;
		const NSUInteger copyH = (NSUInteger)height < src.height ? (NSUInteger)height : src.height;
		const NSUInteger rowBytes = ( copyW * bpp + 255u ) & ~255u;
		const NSUInteger totalBytes = rowBytes * copyH;

		id<MTLBuffer> readBuf = [m->device newBufferWithLength:totalBytes options:MTLResourceStorageModeShared];
		if ( !readBuf ) {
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
		         sourceOrigin:MTLOriginMake( 0u, 0u, 0u )
		           sourceSize:MTLSizeMake( copyW, copyH, 1u )
		             toBuffer:readBuf
		    destinationOffset:0u
		destinationBytesPerRow:rowBytes
		destinationBytesPerImage:totalBytes];
		[blit endEncoding];
		[cb commit];
		[cb waitUntilCompleted];

		const uint8_t *srcBytes = static_cast<const uint8_t *>( readBuf.contents );
		uint8_t *dstBytes = static_cast<uint8_t *>( outPixels );
		memset( dstBytes, 0, (size_t)width * (size_t)height * 4u );
		for ( NSUInteger y = 0u; y < copyH; y++ ) {
			const NSUInteger srcY = flipY ? ( copyH - 1u - y ) : y;
			const uint8_t *sRow = srcBytes + srcY * rowBytes;
			uint8_t *dRow = dstBytes + y * (NSUInteger)width * 4u;
			if ( isHalf ) {
				const uint16_t *hRow = reinterpret_cast<const uint16_t *>( sRow );
				for ( NSUInteger x = 0u; x < copyW; x++ ) {
					dRow[ x * 4u + 0u ] = q4m_float_to_u8( q4m_half_to_float( hRow[ x * 4u + 0u ] ) );
					dRow[ x * 4u + 1u ] = q4m_float_to_u8( q4m_half_to_float( hRow[ x * 4u + 1u ] ) );
					dRow[ x * 4u + 2u ] = q4m_float_to_u8( q4m_half_to_float( hRow[ x * 4u + 2u ] ) );
					dRow[ x * 4u + 3u ] = q4m_float_to_u8( q4m_half_to_float( hRow[ x * 4u + 3u ] ) );
				}
			} else if ( isBGRA ) {
				for ( NSUInteger x = 0u; x < copyW; x++ ) {
					dRow[ x * 4u + 0u ] = sRow[ x * 4u + 2u ];
					dRow[ x * 4u + 1u ] = sRow[ x * 4u + 1u ];
					dRow[ x * 4u + 2u ] = sRow[ x * 4u + 0u ];
					dRow[ x * 4u + 3u ] = sRow[ x * 4u + 3u ];
				}
			} else {
				memcpy( dRow, sRow, copyW * 4u );
			}
		}
		return true;
	}
}

bool Q4M_Backend_ImageReadLevelBytes( unsigned int handle, int level, int sliceCount,
                                      int width, int height, size_t expectedBytes, void *outBytes ) {
	Q4MRuntime *m = g_q4m;
	if ( !m || !m->device || !m->queue || handle == 0u || handle >= Q4M_MAX_TEXTURES
			|| !q4m_texture_get_attachment( m, handle )
			|| level < 0 || sliceCount <= 0 || width <= 0 || height <= 0
			|| expectedBytes == 0u || outBytes == NULL ) {
		return false;
	}
	@autoreleasepool {
		q4m_buffers_flush_uploads( m, YES );
		id<MTLTexture> src = m->texSlots[ handle ].baseTex;
		const q4m_image_desc_t &d = m->texSlots[ handle ].desc;
		const NSUInteger blk = d.block_dim > 0u ? (NSUInteger)d.block_dim : 1u;
		const NSUInteger blocksW = ( (NSUInteger)width + blk - 1u ) / blk;
		const NSUInteger blocksH = ( (NSUInteger)height + blk - 1u ) / blk;
		const NSUInteger packedRow = blocksW * (NSUInteger)d.bytes_per_block;
		const NSUInteger packedSlice = packedRow * blocksH;
		if ( packedSlice * (NSUInteger)sliceCount != expectedBytes ) {
			return false;
		}
		const NSUInteger alignedRow = ( packedRow + 255u ) & ~255u;
		const NSUInteger alignedSlice = alignedRow * blocksH;
		const NSUInteger totalBuf = alignedSlice * (NSUInteger)sliceCount;

		id<MTLBuffer> readBuf = [m->device newBufferWithLength:totalBuf options:MTLResourceStorageModeShared];
		if ( !readBuf ) {
			return false;
		}
		id<MTLCommandBuffer> cb = [m->queue commandBuffer];
		id<MTLBlitCommandEncoder> blit = cb ? [cb blitCommandEncoder] : nil;
		if ( !blit ) {
			return false;
		}
		const bool is3D = ( d.tex_type == Q4M_TEXTYPE_3D );
		for ( int s = 0; s < sliceCount; ++s ) {
			[blit copyFromTexture:src
			          sourceSlice:is3D ? 0u : (NSUInteger)s
			          sourceLevel:(NSUInteger)level
			         sourceOrigin:MTLOriginMake( 0u, 0u, is3D ? (NSUInteger)s : 0u )
			           sourceSize:MTLSizeMake( (NSUInteger)width, (NSUInteger)height, 1u )
			             toBuffer:readBuf
			    destinationOffset:(NSUInteger)s * alignedSlice
			destinationBytesPerRow:alignedRow
			destinationBytesPerImage:alignedSlice];
		}
		[blit endEncoding];
		[cb commit];
		[cb waitUntilCompleted];

		const uint8_t *srcBase = static_cast<const uint8_t *>( readBuf.contents );
		uint8_t *dstBase = static_cast<uint8_t *>( outBytes );
		for ( int s = 0; s < sliceCount; ++s ) {
			const uint8_t *sSlice = srcBase + (NSUInteger)s * alignedSlice;
			uint8_t *dSlice = dstBase + (NSUInteger)s * packedSlice;
			for ( NSUInteger row = 0u; row < blocksH; ++row ) {
				memcpy( dSlice + row * packedRow, sSlice + row * alignedRow, packedRow );
			}
		}
		return true;
	}
}

#endif /* OPENQ4_RENDERER_MTL_MODULE */
