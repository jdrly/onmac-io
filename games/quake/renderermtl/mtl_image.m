#include "mtl_local.h"

static inline byte mtl_float_to_u8( float v ) {
	if ( v <= 0.0f ) {
		return 0;
	}
	if ( v >= 1.0f ) {
		return 255;
	}
	return (byte)( v * 255.0f + 0.5f );
}

static uint32_t mtl_max_mip_levels( int width, int height ) {
	uint32_t dim = (uint32_t)( width > height ? width : height );
	uint32_t levels = 1u;

	while ( dim > 1u ) {
		dim >>= 1;
		levels++;
	}
	return levels;
}

void mtl_image_init( MtlRuntime *m ) {
	uint32_t i;

	if ( !m ) {
		return;
	}
	m->nextTextureHint = 1u;
	m->nextDescHint = MTL_DESC_SCREENMAP_ID + 1u;
	Com_Memset( m->texBound, 0, sizeof( m->texBound ) );
	Com_Memset( m->descTexSlot, 0, sizeof( m->descTexSlot ) );
	Com_Memset( m->descUsed, 0, sizeof( m->descUsed ) );
	m->descUsed[MTL_DESC_SCREENMAP_ID] = 1u;

	for ( i = 0; i < MTL_FRAME_SLOTS; i++ ) {
		m->uploadBuf[i] = nil;
		m->uploadBufSize[i] = 0;
		m->uploadBufOffset[i] = 0;
		m->slotRetired[i] = [NSMutableArray array];
	}
}

void mtl_image_shutdown( MtlRuntime *m ) {
	uint32_t i;

	if ( !m ) {
		return;
	}
	for ( i = 0; i < MTL_MAX_TEXTURES; i++ ) {
		m->textures[i] = nil;
		m->texBound[i] = 0;
	}
	for ( i = 0; i < MTL_MAX_DESCRIPTORS; i++ ) {
		m->descTextures[i] = nil;
		m->descSamplers[i] = nil;
		m->descTexSlot[i] = 0;
		m->descUsed[i] = 0;
	}
	for ( i = 0; i < MTL_FRAME_SLOTS; i++ ) {
		m->uploadBuf[i] = nil;
		m->uploadBufSize[i] = 0;
		m->uploadBufOffset[i] = 0;
		[m->slotRetired[i] removeAllObjects];
		m->slotRetired[i] = nil;
	}
}

void mtl_image_begin_slot( MtlRuntime *m, uint32_t slot ) {
	if ( !m || slot >= MTL_FRAME_SLOTS ) {
		return;
	}
	m->uploadBufOffset[slot] = 0;
	[m->slotRetired[slot] removeAllObjects];
}

void mtl_image_retire_object( MtlRuntime *m, id obj ) {
	if ( !m || !obj ) {
		return;
	}
	uint32_t slot = m->frameSlot % MTL_FRAME_SLOTS;
	if ( m->slotRetired[slot] ) {
		[m->slotRetired[slot] addObject:obj];
	}
}

static uint32_t mtl_alloc_texture_slot( MtlRuntime *m ) {
	uint32_t i, slot;

	for ( i = 0; i < MTL_MAX_TEXTURES - 1u; i++ ) {
		slot = 1u + ( ( m->nextTextureHint - 1u + i ) % ( MTL_MAX_TEXTURES - 1u ) );
		if ( !m->textures[slot] ) {
			m->nextTextureHint = 1u + ( slot % ( MTL_MAX_TEXTURES - 1u ) );
			return slot;
		}
	}
	return 0;
}

static uint32_t mtl_alloc_desc_slot( MtlRuntime *m ) {
	uint32_t first = MTL_DESC_SCREENMAP_ID + 1u;
	uint32_t span = MTL_MAX_DESCRIPTORS - first;
	uint32_t i, slot;

	for ( i = 0; i < span; i++ ) {
		slot = first + ( ( m->nextDescHint - first + i ) % span );
		if ( !m->descUsed[slot] ) {
			m->descUsed[slot] = 1u;
			m->nextDescHint = first + ( ( slot - first + 1u ) % span );
			return slot;
		}
	}
	return 0;
}

static id<MTLTexture> mtl_lookup_texture( MtlRuntime *m, VkImage handle ) {
	uintptr_t idVal = (uintptr_t)handle;

	if ( !m || idVal == 0 || idVal >= MTL_MAX_TEXTURES ) {
		return nil;
	}
	return m->textures[idVal];
}

id<MTLTexture> mtl_image_desc_texture( MtlRuntime *m, VkDescriptorSet desc ) {
	uintptr_t idVal = (uintptr_t)desc;

	if ( !m || idVal == 0 || idVal >= MTL_MAX_DESCRIPTORS || !m->descUsed[idVal] ) {
		return nil;
	}
	return m->descTextures[idVal];
}

id<MTLSamplerState> mtl_image_desc_sampler( MtlRuntime *m, VkDescriptorSet desc ) {
	uintptr_t idVal = (uintptr_t)desc;

	if ( !m || idVal == 0 || idVal >= MTL_MAX_DESCRIPTORS || !m->descUsed[idVal] ) {
		return nil;
	}
	return m->descSamplers[idVal];
}

void mtl_image_mark_desc_bound( MtlRuntime *m, VkDescriptorSet desc ) {
	uintptr_t idVal = (uintptr_t)desc;

	if ( !m || idVal == 0 || idVal >= MTL_MAX_DESCRIPTORS || !m->descUsed[idVal] ) {
		return;
	}
	uint16_t tid = m->descTexSlot[idVal];
	if ( tid > 0 && tid < MTL_MAX_TEXTURES ) {
		m->texBound[tid] = 1u;
	}
}

static byte *mtl_alloc_upload_staging( MtlRuntime *m, size_t size,
                                       id<MTLBuffer> __autoreleasing *outBuf,
                                       NSUInteger *outOffset ) {
	uint32_t slot = m->frameSlot % MTL_FRAME_SLOTS;
	uint32_t alignedOff = ( m->uploadBufOffset[slot] + 15u ) & ~15u;
	size_t alignedSize = ( size + 15u ) & ~(size_t)15u;

	if ( alignedSize == 0 || alignedSize > MTL_UPLOAD_STAGING_MAX ) {
		return NULL;
	}

	if ( !m->uploadBuf[slot] || (size_t)alignedOff + alignedSize > (size_t)m->uploadBufSize[slot] ) {
		uint32_t newSize = m->uploadBufSize[slot] ? m->uploadBufSize[slot] : MTL_UPLOAD_STAGING_DEFAULT;
		while ( (size_t)newSize < alignedSize && newSize < MTL_UPLOAD_STAGING_MAX ) {
			newSize <<= 1;
		}
		if ( (size_t)newSize < alignedSize ) {
			newSize = (uint32_t)alignedSize;
		}
		if ( newSize > MTL_UPLOAD_STAGING_MAX ) {
			newSize = MTL_UPLOAD_STAGING_MAX;
		}
		if ( m->uploadBuf[slot] ) {
			mtl_image_retire_object( m, m->uploadBuf[slot] );
		}
		id<MTLBuffer> buf = [m->device newBufferWithLength:newSize
		                                           options:MTLResourceStorageModeShared];
		if ( !buf ) {
			return NULL;
		}
		buf.label = [NSString stringWithFormat:@"qlm.upload[%u]", slot];
		m->uploadBuf[slot] = buf;
		m->uploadBufSize[slot] = newSize;
		m->uploadBufOffset[slot] = 0;
		alignedOff = 0;
	}

	m->uploadBufOffset[slot] = alignedOff + (uint32_t)alignedSize;
	if ( outBuf ) {
		*outBuf = m->uploadBuf[slot];
	}
	if ( outOffset ) {
		*outOffset = (NSUInteger)alignedOff;
	}
	return (byte *)m->uploadBuf[slot].contents + alignedOff;
}

void vk_flush_upload_batch( void ) {
}

void vk_set_upload_batch( qboolean enable ) {
	(void)enable;
}

void vk_create_image( image_t *image, int width, int height, int mip_levels ) {
	MtlRuntime *m = g_mtl;
	uint32_t slot;
	uint32_t dslot = 0;
	qboolean poolFull = qfalse;
	qboolean descFull = qfalse;

	if ( !image || !m || !m->device ) {
		return;
	}

	slot = (uint32_t)(uintptr_t)image->handle;
	if ( !( slot > 0 && slot < MTL_MAX_TEXTURES && m->textures[slot] ) ) {
		slot = mtl_alloc_texture_slot( m );
		if ( slot == 0 ) {
			poolFull = qtrue;
		}
	}
	if ( !poolFull && image->descriptor == VK_NULL_HANDLE ) {
		dslot = mtl_alloc_desc_slot( m );
		if ( dslot == 0 ) {
			descFull = qtrue;
		}
	}
	if ( poolFull ) {
		ri.Error( ERR_DROP, "renderermtl: texture pool exhausted (%u)", (unsigned int)MTL_MAX_TEXTURES );
		return;
	}
	if ( descFull ) {
		ri.Error( ERR_DROP, "renderermtl: descriptor table exhausted (%u)", (unsigned int)MTL_MAX_DESCRIPTORS );
		return;
	}

	@autoreleasepool {
		uint32_t safeW = (uint32_t)( width > 0 ? width : 1 );
		uint32_t safeH = (uint32_t)( height > 0 ? height : 1 );
		uint32_t maxMips = mtl_max_mip_levels( (int)safeW, (int)safeH );
		uint32_t mips = (uint32_t)( mip_levels > 0 ? mip_levels : 1 );
		if ( mips > maxMips ) {
			mips = maxMips;
		}

		BOOL isDynamic = ( Q_stricmpn( image->imgName, "*fontstash", 10 ) == 0 ||
		                   Q_stricmpn( image->imgName, "*scratch", 8 ) == 0 ) ? YES : NO;
		image->internalFormat = VK_FORMAT_R8G8B8A8_UNORM;

		MTLTextureDescriptor *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
		                                                                                width:(NSUInteger)safeW
		                                                                               height:(NSUInteger)safeH
		                                                                            mipmapped:( mips > 1u )];
		desc.mipmapLevelCount = (NSUInteger)mips;
		desc.storageMode = MTLStorageModeShared;
		desc.hazardTrackingMode = isDynamic ? MTLHazardTrackingModeTracked : MTLHazardTrackingModeUntracked;
		desc.usage = MTLTextureUsageShaderRead;

		id<MTLTexture> tex = [m->device newTextureWithDescriptor:desc];
		if ( !tex ) {
			if ( dslot != 0 ) {
				m->descUsed[dslot] = 0;
			}
			ri.Error( ERR_FATAL, "renderermtl: failed creating texture %s (%ux%u, mips=%u)",
				image->imgName, safeW, safeH, mips );
			return;
		}
		if ( !isDynamic ) {
			m->staticTexUntracked++;
		}
		if ( image->imgName[0] ) {
			tex.label = [NSString stringWithUTF8String:image->imgName];
		}

		if ( m->textures[slot] ) {
			mtl_image_retire_object( m, m->textures[slot] );
		}
		m->textures[slot] = tex;
		m->texBound[slot] = 0;
		image->handle = (VkImage)(uintptr_t)slot;
		image->view = (VkImageView)(uintptr_t)slot;

		if ( dslot != 0 ) {
			image->descriptor = (VkDescriptorSet)(uintptr_t)dslot;
		}

		vk_update_descriptor_set( image, mips > 1u ? qtrue : qfalse );
	}
}

void vk_upload_image_data( image_t *image, int x, int y, int width, int height,
                           int miplevels, byte *pixels, int size, qboolean update ) {
	MtlRuntime *m = g_mtl;

	if ( !image || !pixels || !m || !m->device || width <= 0 || height <= 0 || miplevels <= 0 || size <= 0 ) {
		return;
	}

	@autoreleasepool {
		id<MTLTexture> tex = mtl_lookup_texture( m, image->handle );
		if ( !tex ) {
			return;
		}

		uint32_t maxMips = (uint32_t)tex.mipmapLevelCount;
		uint32_t numLevels = (uint32_t)miplevels;
		if ( numLevels > maxMips ) {
			numLevels = maxMips;
		}

		uintptr_t tid = (uintptr_t)image->handle;
		BOOL neverBound = ( tid > 0 && tid < MTL_MAX_TEXTURES && !m->texBound[tid] ) ? YES : NO;
		if ( !update || ( !m->activeCB && ( m->framesRendered == 0 || neverBound ) ) ) {
			size_t offset = 0;
			int rx = x, ry = y, rw = width, rh = height;

			for ( uint32_t lvl = 0; lvl < numLevels; lvl++ ) {
				size_t rowBytes = (size_t)rw * 4u;
				size_t levelBytes = rowBytes * (size_t)rh;
				if ( offset + levelBytes > (size_t)size ) {
					break;
				}
				if ( rx >= 0 && ry >= 0 &&
				     (NSUInteger)( rx + rw ) <= MAX( tex.width >> lvl, 1u ) &&
				     (NSUInteger)( ry + rh ) <= MAX( tex.height >> lvl, 1u ) ) {
					[tex replaceRegion:MTLRegionMake2D( (NSUInteger)rx, (NSUInteger)ry,
					                                    (NSUInteger)rw, (NSUInteger)rh )
					       mipmapLevel:(NSUInteger)lvl
					         withBytes:pixels + offset
					       bytesPerRow:rowBytes];
				}
				offset += levelBytes;
				if ( rw == 1 && rh == 1 ) {
					break;
				}
				rx >>= 1;
				ry >>= 1;
				rw = MAX( rw >> 1, 1 );
				rh = MAX( rh >> 1, 1 );
			}
			return;
		}

		size_t totalBytes = 0;
		{
			int rw = width, rh = height;
			for ( uint32_t lvl = 0; lvl < numLevels; lvl++ ) {
				size_t levelBytes = (size_t)rw * (size_t)rh * 4u;
				if ( totalBytes + levelBytes > (size_t)size ) {
					break;
				}
				totalBytes += levelBytes;
				if ( rw == 1 && rh == 1 ) {
					break;
				}
				rw = MAX( rw >> 1, 1 );
				rh = MAX( rh >> 1, 1 );
			}
		}
		if ( totalBytes == 0 ) {
			return;
		}

		id<MTLCommandBuffer> cb = m->activeCB;
		BOOL ownCB = NO;
		BOOL untracked = ( tex.hazardTrackingMode == MTLHazardTrackingModeUntracked ) ? YES : NO;
		id<MTLBuffer> stageBuf = nil;
		NSUInteger stageOff = 0;
		byte *dst = NULL;

		if ( cb && !untracked ) {
			vk_end_render_pass();
			dst = mtl_alloc_upload_staging( m, totalBytes, &stageBuf, &stageOff );
		}
		if ( !dst ) {
			stageBuf = [m->device newBufferWithLength:totalBytes options:MTLResourceStorageModeShared];
			if ( !stageBuf ) {
				return;
			}
			stageOff = 0;
			dst = (byte *)stageBuf.contents;
			if ( !cb || untracked ) {
				cb = [m->queue commandBuffer];
				if ( !cb ) {
					return;
				}
				cb.label = @"qlm.uploadImage";
				ownCB = YES;
			}
		}

		Com_Memcpy( dst, pixels, totalBytes );

		id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
		if ( !blit ) {
			return;
		}
		size_t offset = 0;
		int rx = x, ry = y, rw = width, rh = height;
		for ( uint32_t lvl = 0; lvl < numLevels; lvl++ ) {
			size_t rowBytes = (size_t)rw * 4u;
			size_t levelBytes = rowBytes * (size_t)rh;
			if ( offset + levelBytes > totalBytes ) {
				break;
			}
			if ( rx >= 0 && ry >= 0 &&
			     (NSUInteger)( rx + rw ) <= MAX( tex.width >> lvl, 1u ) &&
			     (NSUInteger)( ry + rh ) <= MAX( tex.height >> lvl, 1u ) ) {
				[blit copyFromBuffer:stageBuf
				        sourceOffset:stageOff + offset
				   sourceBytesPerRow:rowBytes
				 sourceBytesPerImage:levelBytes
				          sourceSize:MTLSizeMake( (NSUInteger)rw, (NSUInteger)rh, 1 )
				           toTexture:tex
				    destinationSlice:0
				    destinationLevel:(NSUInteger)lvl
				   destinationOrigin:MTLOriginMake( (NSUInteger)rx, (NSUInteger)ry, 0 )];
			}
			offset += levelBytes;
			if ( rw == 1 && rh == 1 ) {
				break;
			}
			rx >>= 1;
			ry >>= 1;
			rw = MAX( rw >> 1, 1 );
			rh = MAX( rh >> 1, 1 );
		}
		[blit endEncoding];
		if ( tid > 0 && tid < MTL_MAX_TEXTURES ) {
			m->texBound[tid] = true;
		}

		if ( ownCB ) {
			[cb commit];
			[cb waitUntilCompleted];
		}
	}
}

qboolean vk_can_upload_in_frame( const image_t *image ) {
	if ( !image || image->handle == VK_NULL_HANDLE ) {
		return qfalse;
	}
	return ( image->internalFormat == VK_FORMAT_R8G8B8A8_UNORM ||
	         image->internalFormat == VK_FORMAT_B8G8R8A8_UNORM ) ? qtrue : qfalse;
}

void vk_upload_alpha_in_frame( image_t *image, int x, int y, int width, int height, const byte *alpha ) {
	MtlRuntime *m = g_mtl;

	if ( !image || !alpha || !m || !m->device || width <= 0 || height <= 0 ) {
		return;
	}

	@autoreleasepool {
		id<MTLTexture> tex = mtl_lookup_texture( m, image->handle );
		if ( !tex || x < 0 || y < 0 ||
		     (NSUInteger)( x + width ) > tex.width ||
		     (NSUInteger)( y + height ) > tex.height ) {
			return;
		}

		size_t count = (size_t)width * (size_t)height;
		size_t totalBytes = count * 4u;
		id<MTLCommandBuffer> cb = m->activeCB;
		BOOL ownCB = NO;
		id<MTLBuffer> stageBuf = nil;
		NSUInteger stageOff = 0;
		byte *dst = NULL;

		if ( cb ) {
			vk_end_render_pass();
			dst = mtl_alloc_upload_staging( m, totalBytes, &stageBuf, &stageOff );
		}
		if ( !dst ) {
			stageBuf = [m->device newBufferWithLength:totalBytes options:MTLResourceStorageModeShared];
			if ( !stageBuf ) {
				return;
			}
			stageOff = 0;
			dst = (byte *)stageBuf.contents;
			if ( !cb ) {
				cb = [m->queue commandBuffer];
				if ( !cb ) {
					return;
				}
				cb.label = @"qlm.uploadAlpha";
				ownCB = YES;
			}
		}

		for ( size_t i = 0; i < count; i++, dst += 4 ) {
			dst[0] = 255;
			dst[1] = 255;
			dst[2] = 255;
			dst[3] = alpha[i];
		}

		id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
		if ( !blit ) {
			return;
		}
		[blit copyFromBuffer:stageBuf
		        sourceOffset:stageOff
		   sourceBytesPerRow:(NSUInteger)width * 4u
		 sourceBytesPerImage:totalBytes
		          sourceSize:MTLSizeMake( (NSUInteger)width, (NSUInteger)height, 1 )
		           toTexture:tex
		    destinationSlice:0
		    destinationLevel:0
		   destinationOrigin:MTLOriginMake( (NSUInteger)x, (NSUInteger)y, 0 )];
		[blit endEncoding];
		{
			uintptr_t tid = (uintptr_t)image->handle;
			if ( tid > 0 && tid < MTL_MAX_TEXTURES ) {
				m->texBound[tid] = true;
			}
		}

		if ( ownCB ) {
			[cb commit];
			[cb waitUntilCompleted];
		}
		m->alphaUploads++;
	}
}

qboolean vk_upload_video_in_frame( image_t *image, int width, int height, const byte *pixels ) {
	MtlRuntime *m = g_mtl;

	if ( !m || !m->activeCB || !pixels || !vk_can_upload_in_frame( image ) ) {
		return qfalse;
	}
	if ( width <= 0 || height <= 0 || width != image->width || height != image->height ) {
		return qfalse;
	}

	@autoreleasepool {
		id<MTLTexture> oldTex = mtl_lookup_texture( m, image->handle );
		if ( !oldTex || (NSUInteger)width > oldTex.width || (NSUInteger)height > oldTex.height ) {
			return qfalse;
		}

		MTLTextureDescriptor *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
		                                                                                width:(NSUInteger)width
		                                                                               height:(NSUInteger)height
		                                                                            mipmapped:NO];
		desc.storageMode = MTLStorageModeShared;
		desc.hazardTrackingMode = MTLHazardTrackingModeUntracked;
		desc.usage = MTLTextureUsageShaderRead;

		id<MTLTexture> newTex = [m->device newTextureWithDescriptor:desc];
		if ( !newTex ) {
			return qfalse;
		}
		if ( oldTex.label ) {
			newTex.label = oldTex.label;
		}
		[newTex replaceRegion:MTLRegionMake2D( 0, 0, (NSUInteger)width, (NSUInteger)height )
		          mipmapLevel:0
		            withBytes:pixels
		          bytesPerRow:(NSUInteger)width * 4u];

		uintptr_t tid = (uintptr_t)image->handle;
		mtl_image_retire_object( m, oldTex );
		if ( tid > 0 && tid < MTL_MAX_TEXTURES ) {
			m->textures[tid] = newTex;
			m->texBound[tid] = 0;
		}
		uintptr_t dslot = (uintptr_t)image->descriptor;
		if ( dslot > 0 && dslot < MTL_MAX_DESCRIPTORS && m->descUsed[dslot] ) {
			m->descTextures[dslot] = newTex;
		}
		for ( uint32_t t = 0; t < 4u; t++ ) {
			if ( m->encTex[t] == oldTex ) {
				m->encTex[t] = nil;
			}
		}

		m->videoUploads++;
		return qtrue;
	}
}

void vk_update_descriptor_set( image_t *image, qboolean mipmap ) {
	MtlRuntime *m = g_mtl;
	uint32_t dslot;

	if ( !image || !m ) {
		return;
	}

	if ( image->descriptor == VK_NULL_HANDLE ) {
		dslot = mtl_alloc_desc_slot( m );
		if ( dslot == 0 ) {
			ri.Error( ERR_DROP, "renderermtl: descriptor table exhausted (%u)", (unsigned int)MTL_MAX_DESCRIPTORS );
			return;
		}
		image->descriptor = (VkDescriptorSet)(uintptr_t)dslot;
	} else {
		dslot = (uint32_t)(uintptr_t)image->descriptor;
		if ( dslot == 0 || dslot >= MTL_MAX_DESCRIPTORS ) {
			return;
		}
		m->descUsed[dslot] = 1u;
	}

	@autoreleasepool {
		Vk_Sampler_Def sd;

		Com_Memset( &sd, 0, sizeof( sd ) );
		sd.address_mode = image->wrapClampMode;

		if ( image->flags & IMGFLAG_UI ) {
			sd.gl_mag_filter = GL_LINEAR;
			sd.gl_min_filter = GL_LINEAR_MIPMAP_LINEAR;
			sd.noAnisotropy = qtrue;
			sd.ui = qtrue;
		} else if ( mipmap ) {
			sd.gl_mag_filter = gl_filter_max;
			sd.gl_min_filter = gl_filter_min;
		} else {
			sd.gl_mag_filter = GL_LINEAR;
			sd.gl_min_filter = GL_LINEAR;
			sd.noAnisotropy = qtrue;
		}

		uintptr_t tid = (uintptr_t)image->handle;
		m->descTextures[dslot] = mtl_lookup_texture( m, image->handle );
		m->descSamplers[dslot] = mtl_find_sampler( m, &sd );
		m->descTexSlot[dslot] = ( tid > 0 && tid < MTL_MAX_TEXTURES ) ? (uint16_t)tid : 0u;
	}
}

void vk_update_attachment_descriptors( void ) {
	MtlRuntime *m = g_mtl;

	if ( !m ) {
		return;
	}
	@autoreleasepool {
		Vk_Sampler_Def sd;

		Com_Memset( &sd, 0, sizeof( sd ) );
		sd.address_mode = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE;
		sd.gl_mag_filter = GL_LINEAR;
		sd.gl_min_filter = GL_LINEAR;
		sd.noAnisotropy = qtrue;

		m->descUsed[MTL_DESC_SCREENMAP_ID] = 1u;
		m->descTextures[MTL_DESC_SCREENMAP_ID] = m->screenMapColor;
		m->descSamplers[MTL_DESC_SCREENMAP_ID] = mtl_find_sampler( m, &sd );
		vk.screenMap.color_descriptor = (VkDescriptorSet)(uintptr_t)MTL_DESC_SCREENMAP_ID;
	}
}

void vk_destroy_image_resources( VkImage *image, VkImageView *imageView ) {
	MtlRuntime *m = g_mtl;

	if ( m && image && *image != VK_NULL_HANDLE ) {
		uintptr_t tid = (uintptr_t)( *image );
		if ( tid > 0 && tid < MTL_MAX_TEXTURES ) {
			id<MTLTexture> oldTex = m->textures[tid];
			m->textures[tid] = nil;
			m->texBound[tid] = 0;
			if ( oldTex ) {
				for ( uint32_t d = MTL_DESC_SCREENMAP_ID + 1u; d < MTL_MAX_DESCRIPTORS; d++ ) {
					if ( m->descUsed[d] && m->descTextures[d] == oldTex ) {
						m->descTextures[d] = nil;
						m->descSamplers[d] = nil;
						m->descTexSlot[d] = 0;
						m->descUsed[d] = 0;
					}
				}
			}
		}
	}
	if ( image ) {
		*image = VK_NULL_HANDLE;
	}
	if ( imageView ) {
		*imageView = VK_NULL_HANDLE;
	}
}

void vk_read_pixels( byte *buffer, uint32_t width, uint32_t height ) {
	MtlRuntime *m = g_mtl;

	if ( !buffer || width == 0 || height == 0 ) {
		return;
	}
	Com_Memset( buffer, 0, (size_t)width * (size_t)height * 3u );

	if ( !m || !m->device || !m->queue ) {
		return;
	}

	@autoreleasepool {
		if ( m->activeCB ) {
			if ( !m->colorDrawn || m->pendingClearColor ) {
				(void)mtl_ensure_render_pass( m );
			}
			vk_end_render_pass();
			pthread_mutex_lock( &m->asyncLock );
			m->asyncPartial = YES;
			[m->activeCB commit];
			pthread_mutex_unlock( &m->asyncLock );
			[m->activeCB waitUntilCompleted];
			m->activeCB = [m->queue commandBuffer];
		}

		id<MTLTexture> src = ( m->captureRendered && m->capture )
			? m->capture
			: m->color[m->lastSubmittedSlot];
		if ( !src || src.width == 0 || src.height == 0 ) {
			return;
		}

		uint32_t copyW = MIN( width, (uint32_t)src.width );
		uint32_t copyH = MIN( height, (uint32_t)src.height );
		size_t bpp = ( src.pixelFormat == MTLPixelFormatRGBA16Float ) ? 8u : 4u;
		size_t rowBytes = ( (size_t)copyW * bpp + 15u ) & ~(size_t)15u;
		size_t totalBytes = rowBytes * (size_t)copyH;

		id<MTLBuffer> readback = [m->device newBufferWithLength:totalBytes
		                                                options:MTLResourceStorageModeShared];
		if ( !readback ) {
			return;
		}

		id<MTLCommandBuffer> cb = [m->queue commandBuffer];
		if ( !cb ) {
			return;
		}
		cb.label = @"qlm.readPixels";

		id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
		[blit copyFromTexture:src
		          sourceSlice:0
		          sourceLevel:0
		         sourceOrigin:MTLOriginMake( 0, 0, 0 )
		           sourceSize:MTLSizeMake( copyW, copyH, 1 )
		             toBuffer:readback
		    destinationOffset:0
		       destinationBytesPerRow:rowBytes
		     destinationBytesPerImage:totalBytes];
		[blit endEncoding];

		[cb commit];
		[cb waitUntilCompleted];

		const byte *raw = (const byte *)readback.contents;
		MTLPixelFormat fmt = src.pixelFormat;

		for ( uint32_t y = 0; y < copyH; y++ ) {
			byte *dstRow = buffer + (size_t)( height - 1u - y ) * (size_t)width * 3u;
			const byte *srcRow = raw + (size_t)y * rowBytes;

			if ( fmt == MTLPixelFormatBGRA8Unorm ) {
				for ( uint32_t x = 0; x < copyW; x++ ) {
					dstRow[x * 3u + 0u] = srcRow[x * 4u + 2u];
					dstRow[x * 3u + 1u] = srcRow[x * 4u + 1u];
					dstRow[x * 3u + 2u] = srcRow[x * 4u + 0u];
				}
			} else if ( fmt == MTLPixelFormatRGBA16Float ) {
				const __fp16 *fp = (const __fp16 *)srcRow;
				for ( uint32_t x = 0; x < copyW; x++ ) {
					dstRow[x * 3u + 0u] = mtl_float_to_u8( (float)fp[x * 4u + 0u] );
					dstRow[x * 3u + 1u] = mtl_float_to_u8( (float)fp[x * 4u + 1u] );
					dstRow[x * 3u + 2u] = mtl_float_to_u8( (float)fp[x * 4u + 2u] );
				}
			} else {
				for ( uint32_t x = 0; x < copyW; x++ ) {
					dstRow[x * 3u + 0u] = srcRow[x * 4u + 0u];
					dstRow[x * 3u + 1u] = srcRow[x * 4u + 1u];
					dstRow[x * 3u + 2u] = srcRow[x * 4u + 2u];
				}
			}
		}
	}
}
