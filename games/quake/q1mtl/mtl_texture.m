/*
 * mtl_texture.m - Metal texture_ref table (2D, 2D-array, cubemap), staging blits, mipmaps, and readback.
 * License: GPL-2.0-or-later
 */

#include "mtl_local.h"

typedef struct {
	BOOL                     isDynamic;
	BOOL                     clamp;
	int                      anisotropy;
	texture_minification_id  minFilter;
	texture_magnification_id magFilter;
	uint32_t                 width;
	uint32_t                 height;
	uint32_t                 depth;
	uint32_t                 mipLevels;
	r_texture_type_id        type;
} q1m_tex_meta_t;

static id<MTLTexture> s_textures[MAX_GLTEXTURES];
static q1m_tex_meta_t s_texMeta[MAX_GLTEXTURES];
static texture_ref    s_boundUnits[Q1M_MAX_TEXTURE_UNITS];
static unsigned int   s_nextTexnum = 1;

static uint32_t q1m_max_mip_levels(uint32_t w, uint32_t h)
{
	uint32_t dim = w > h ? w : h;
	uint32_t levels = 1u;

	while (dim > 1u) {
		dim >>= 1;
		levels++;
	}
	return levels;
}

static BOOL q1m_tex_is_dynamic_name(const char *name, qbool isLightmap)
{
	if (isLightmap) {
		return YES;
	}
	if (!name || !name[0]) {
		return NO;
	}
	if (strncmp(name, "cachepics:atlas", 15) == 0 ||
	    strncmp(name, "pic:charset", 11) == 0 ||
	    strncmp(name, "font:", 5) == 0 ||
	    strncmp(name, "lightmap", 8) == 0) {
		return YES;
	}
	return NO;
}

static MTLPixelFormat q1m_tex_pixel_format(int mode)
{
	if (mode & TEX_FLOAT) {
		return MTLPixelFormatRGBA16Float;
	}
	return MTLPixelFormatRGBA8Unorm;
}

static byte *q1m_tex_alloc_staging(Q1MRuntime *m, size_t size,
                                   id<MTLBuffer> __autoreleasing *outBuf,
                                   NSUInteger *outOffset)
{
	uint32_t slot = m->frameSlot % Q1M_FRAME_SLOTS;
	uint32_t alignedOff = (m->uploadBufOffset[slot] + 15u) & ~15u;
	size_t alignedSize = (size + 15u) & ~(size_t)15u;

	if (alignedSize == 0 || alignedSize > Q1M_UPLOAD_STAGING_MAX) {
		return NULL;
	}

	if (!m->uploadBuf[slot] || (size_t)alignedOff + alignedSize > (size_t)m->uploadBufSize[slot]) {
		uint32_t newSize = m->uploadBufSize[slot] ? m->uploadBufSize[slot] : Q1M_UPLOAD_STAGING_DEFAULT;
		while ((size_t)newSize < alignedSize && newSize < Q1M_UPLOAD_STAGING_MAX) {
			newSize <<= 1;
		}
		if ((size_t)newSize < alignedSize) {
			newSize = (uint32_t)alignedSize;
		}
		if (newSize > Q1M_UPLOAD_STAGING_MAX) {
			newSize = Q1M_UPLOAD_STAGING_MAX;
		}
		if (m->uploadBuf[slot]) {
			q1m_device_retire_object(m, m->uploadBuf[slot]);
		}
		id<MTLBuffer> buf = [m->device newBufferWithLength:(NSUInteger)newSize
		                                           options:MTLResourceStorageModeShared];
		if (!buf) {
			return NULL;
		}
		buf.label = [NSString stringWithFormat:@"q1m.texUpload[%u]", slot];
		m->uploadBuf[slot] = buf;
		m->uploadBufSize[slot] = newSize;
		m->uploadBufOffset[slot] = 0;
		alignedOff = 0;
	}

	m->uploadBufOffset[slot] = alignedOff + (uint32_t)alignedSize;
	if (outBuf) {
		*outBuf = m->uploadBuf[slot];
	}
	if (outOffset) {
		*outOffset = (NSUInteger)alignedOff;
	}
	return (byte *)m->uploadBuf[slot].contents + alignedOff;
}

static void q1m_tex_blit_2d_bpp(Q1MRuntime *m, id<MTLTexture> tex, NSUInteger slice,
                                uint32_t dstX, uint32_t dstY, uint32_t w, uint32_t h,
                                uint32_t bpp, const void *pixels, BOOL genMips)
{
	if (!m || !m->device || !m->queue || !tex || !pixels || w == 0 || h == 0 || bpp == 0) {
		return;
	}
	NSUInteger maxSlices = (tex.textureType == MTLTextureTypeCube)
		? 6u
		: ((tex.textureType == MTLTextureTypeCubeArray) ? (tex.arrayLength * 6u) : tex.arrayLength);
	if (slice >= maxSlices || (NSUInteger)dstX + (NSUInteger)w > tex.width || (NSUInteger)dstY + (NSUInteger)h > tex.height) {
		return;
	}

	@autoreleasepool {
		size_t rowBytes = (size_t)w * (size_t)bpp;
		size_t totalBytes = rowBytes * (size_t)h;
		BOOL untracked = (tex.hazardTrackingMode == MTLHazardTrackingModeUntracked) ? YES : NO;
		id<MTLCommandBuffer> cb = m->activeCB;
		BOOL ownCB = NO;
		id<MTLBuffer> stageBuf = nil;
		NSUInteger stageOff = 0;
		byte *dst = NULL;

		if (cb && !untracked) {
			q1m_device_end_render_pass(m, YES, YES);
			dst = q1m_tex_alloc_staging(m, totalBytes, &stageBuf, &stageOff);
		}
		if (!dst) {
			if (cb && untracked) {
				q1m_device_ensure_finished(m);
			}
			stageBuf = [m->device newBufferWithLength:totalBytes options:MTLResourceStorageModeShared];
			if (!stageBuf) {
				return;
			}
			stageOff = 0;
			dst = (byte *)stageBuf.contents;
			if (!cb || untracked) {
				cb = [m->queue commandBuffer];
				if (!cb) {
					return;
				}
				cb.label = @"q1m.texUploadCB";
				ownCB = YES;
			}
			else {
				q1m_device_end_render_pass(m, YES, YES);
			}
		}

		memcpy(dst, pixels, totalBytes);

		id<MTLBlitCommandEncoder> blit = ownCB ? [cb blitCommandEncoder] : q1m_device_ensure_blit_pass(m);
		if (!blit) {
			return;
		}
		[blit copyFromBuffer:stageBuf
		        sourceOffset:stageOff
		   sourceBytesPerRow:rowBytes
		 sourceBytesPerImage:totalBytes
		          sourceSize:MTLSizeMake(w, h, 1)
		           toTexture:tex
		    destinationSlice:slice
		    destinationLevel:0
		   destinationOrigin:MTLOriginMake(dstX, dstY, 0)];
		if (genMips && tex.mipmapLevelCount > 1u) {
			[blit generateMipmapsForTexture:tex];
		}

		if (ownCB) {
			[blit endEncoding];
			[cb commit];
			[cb waitUntilCompleted];
		}
		else {
			m->hasBlitWork = YES;
		}
	}
}

static void q1m_tex_blit_2d(Q1MRuntime *m, id<MTLTexture> tex, NSUInteger slice,
                            uint32_t dstX, uint32_t dstY, uint32_t w, uint32_t h,
                            const byte *rgba, BOOL genMips)
{
	q1m_tex_blit_2d_bpp(m, tex, slice, dstX, dstY, w, h, 4u, rgba, genMips);
}

static id<MTLTexture> q1m_create_fallback_white(Q1MRuntime *m)
{
	static const byte whitePx[4] = { 255, 255, 255, 255 };
	MTLTextureDescriptor *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
	                                                                                width:1
	                                                                               height:1
	                                                                            mipmapped:NO];
	desc.storageMode = MTLStorageModePrivate;
	desc.hazardTrackingMode = MTLHazardTrackingModeUntracked;
	desc.usage = MTLTextureUsageShaderRead;

	id<MTLTexture> tex = [m->device newTextureWithDescriptor:desc];
	if (tex) {
		tex.label = @"q1m.fallbackWhite";
		q1m_tex_blit_2d(m, tex, 0, 0, 0, 1, 1, whitePx, NO);
	}
	return tex;
}

static id<MTLTexture> q1m_create_fallback_white_array(Q1MRuntime *m)
{
	static const byte whitePx[4] = { 255, 255, 255, 255 };
	MTLTextureDescriptor *desc = [[MTLTextureDescriptor alloc] init];
	desc.textureType = MTLTextureType2DArray;
	desc.pixelFormat = MTLPixelFormatRGBA8Unorm;
	desc.width = 1;
	desc.height = 1;
	desc.arrayLength = 1;
	desc.mipmapLevelCount = 1;
	desc.storageMode = MTLStorageModePrivate;
	desc.hazardTrackingMode = MTLHazardTrackingModeUntracked;
	desc.usage = MTLTextureUsageShaderRead;

	id<MTLTexture> tex = [m->device newTextureWithDescriptor:desc];
	if (tex) {
		tex.label = @"q1m.fallbackWhiteArray";
		q1m_tex_blit_2d(m, tex, 0, 0, 0, 1, 1, whitePx, NO);
	}
	return tex;
}

static id<MTLTexture> q1m_create_fallback_white_cube(Q1MRuntime *m)
{
	static const byte whitePx[4] = { 255, 255, 255, 255 };
	MTLTextureDescriptor *desc = [MTLTextureDescriptor textureCubeDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
	                                                                                   size:1
	                                                                              mipmapped:NO];
	desc.storageMode = MTLStorageModePrivate;
	desc.hazardTrackingMode = MTLHazardTrackingModeUntracked;
	desc.usage = MTLTextureUsageShaderRead;

	id<MTLTexture> tex = [m->device newTextureWithDescriptor:desc];
	if (tex) {
		tex.label = @"q1m.fallbackWhiteCube";
		for (NSUInteger face = 0; face < 6; face++) {
			q1m_tex_blit_2d(m, tex, face, 0, 0, 1, 1, whitePx, NO);
		}
	}
	return tex;
}

void q1m_texture_init(Q1MRuntime *m)
{
	if (!m || !m->device) {
		return;
	}
	@autoreleasepool {
		for (uint32_t i = 0; i < Q1M_FRAME_SLOTS; i++) {
			m->uploadBuf[i] = nil;
			m->uploadBufSize[i] = 0;
			m->uploadBufOffset[i] = 0;
		}
		m->fallbackWhiteTex = q1m_create_fallback_white(m);
		m->fallbackWhiteArrayTex = q1m_create_fallback_white_array(m);
		m->fallbackWhiteCubeTex = q1m_create_fallback_white_cube(m);
	}
}

void q1m_texture_begin_slot(Q1MRuntime *m, uint32_t slot)
{
	if (!m || slot >= Q1M_FRAME_SLOTS) {
		return;
	}
	m->uploadBufOffset[slot] = 0;
}

void q1m_texture_shutdown(Q1MRuntime *m)
{
	@autoreleasepool {
		for (uint32_t i = 0; i < MAX_GLTEXTURES; i++) {
			s_textures[i] = nil;
		}
		memset(s_texMeta, 0, sizeof(s_texMeta));
		memset(s_boundUnits, 0, sizeof(s_boundUnits));

		if (m) {
			for (uint32_t s = 0; s < Q1M_FRAME_SLOTS; s++) {
				m->uploadBuf[s] = nil;
				m->uploadBufSize[s] = 0;
				m->uploadBufOffset[s] = 0;
			}
			m->fallbackWhiteTex = nil;
			m->fallbackWhiteArrayTex = nil;
			m->fallbackWhiteCubeTex = nil;
		}
	}
}

id<MTLTexture> q1m_texture_get_mtl(texture_ref ref)
{
	if (ref.index > 0 && ref.index < MAX_GLTEXTURES && s_textures[ref.index] &&
	    s_textures[ref.index].textureType == MTLTextureType2D) {
		return s_textures[ref.index];
	}
	return g_q1m ? g_q1m->fallbackWhiteTex : nil;
}

id<MTLTexture> q1m_texture_get_mtl_array(texture_ref ref)
{
	if (ref.index > 0 && ref.index < MAX_GLTEXTURES && s_textures[ref.index] &&
	    s_textures[ref.index].textureType == MTLTextureType2DArray) {
		return s_textures[ref.index];
	}
	return g_q1m ? g_q1m->fallbackWhiteArrayTex : nil;
}

id<MTLTexture> q1m_texture_get_mtl_cube(texture_ref ref)
{
	if (ref.index > 0 && ref.index < MAX_GLTEXTURES && s_textures[ref.index] &&
	    s_textures[ref.index].textureType == MTLTextureTypeCube) {
		return s_textures[ref.index];
	}
	return g_q1m ? g_q1m->fallbackWhiteCubeTex : nil;
}

id<MTLSamplerState> q1m_texture_get_sampler(Q1MRuntime *m, texture_ref ref, BOOL forceNearest)
{
	q1m_sampler_key_t key;

	memset(&key, 0, sizeof(key));
	key.maxAnisotropy = 1u;

	if (ref.index > 0 && ref.index < MAX_GLTEXTURES && s_textures[ref.index]) {
		const q1m_tex_meta_t *meta = &s_texMeta[ref.index];
		key.clamp = meta->clamp ? 1u : 0u;
		if (forceNearest) {
			key.minFilter = (uint8_t)MTLSamplerMinMagFilterNearest;
			key.magFilter = (uint8_t)MTLSamplerMinMagFilterNearest;
			key.mipFilter = (uint8_t)MTLSamplerMipFilterNotMipmapped;
			key.maxAnisotropy = 1u;
		}
		else {
			BOOL hasMips = (meta->mipLevels > 1u) ? YES : NO;
			key.magFilter = (meta->magFilter == texture_magnification_nearest)
				? (uint8_t)MTLSamplerMinMagFilterNearest
				: (uint8_t)MTLSamplerMinMagFilterLinear;

			switch (meta->minFilter) {
				case texture_minification_nearest:
					key.minFilter = (uint8_t)MTLSamplerMinMagFilterNearest;
					key.mipFilter = (uint8_t)MTLSamplerMipFilterNotMipmapped;
					break;
				case texture_minification_linear:
					key.minFilter = (uint8_t)MTLSamplerMinMagFilterLinear;
					key.mipFilter = (uint8_t)MTLSamplerMipFilterNotMipmapped;
					break;
				case texture_minification_nearest_mipmap_nearest:
					key.minFilter = (uint8_t)MTLSamplerMinMagFilterNearest;
					key.mipFilter = hasMips ? (uint8_t)MTLSamplerMipFilterNearest : (uint8_t)MTLSamplerMipFilterNotMipmapped;
					break;
				case texture_minification_linear_mipmap_nearest:
					key.minFilter = (uint8_t)MTLSamplerMinMagFilterLinear;
					key.mipFilter = hasMips ? (uint8_t)MTLSamplerMipFilterNearest : (uint8_t)MTLSamplerMipFilterNotMipmapped;
					break;
				case texture_minification_nearest_mipmap_linear:
					key.minFilter = (uint8_t)MTLSamplerMinMagFilterNearest;
					key.mipFilter = hasMips ? (uint8_t)MTLSamplerMipFilterLinear : (uint8_t)MTLSamplerMipFilterNotMipmapped;
					break;
				case texture_minification_linear_mipmap_linear:
				default:
					key.minFilter = (uint8_t)MTLSamplerMinMagFilterLinear;
					key.mipFilter = hasMips ? (uint8_t)MTLSamplerMipFilterLinear : (uint8_t)MTLSamplerMipFilterNotMipmapped;
					break;
			}
			int aniso = meta->anisotropy;
			if (!hasMips || aniso < 1) {
				aniso = 1;
			}
			if (aniso > 16) {
				aniso = 16;
			}
			key.maxAnisotropy = (uint8_t)aniso;
		}
	}
	else {
		key.minFilter = forceNearest ? (uint8_t)MTLSamplerMinMagFilterNearest : (uint8_t)MTLSamplerMinMagFilterLinear;
		key.magFilter = forceNearest ? (uint8_t)MTLSamplerMinMagFilterNearest : (uint8_t)MTLSamplerMinMagFilterLinear;
		key.mipFilter = (uint8_t)MTLSamplerMipFilterNotMipmapped;
		key.clamp = 1u;
	}

	return q1m_pipeline_get_sampler(m, &key);
}

static BOOL q1m_allocate_tex_storage_impl(gltexture_t *glt, qbool isLightmap)
{
	Q1MRuntime *m = g_q1m;
	uint32_t idx;
	uint32_t w, h, mips, maxMips;
	BOOL isDynamic;

	if (!glt || !m || !m->device) {
		return NO;
	}
	idx = (uint32_t)glt->reference.index;
	if (idx == 0 || idx >= MAX_GLTEXTURES) {
		return NO;
	}

	@autoreleasepool {
		w = (uint32_t)(glt->texture_width > 0 ? glt->texture_width : 1);
		h = (uint32_t)(glt->texture_height > 0 ? glt->texture_height : 1);
		if (glt->type == texture_type_cubemap) {
			uint32_t side = w > h ? w : h;
			w = side;
			h = side;
		}
		maxMips = q1m_max_mip_levels(w, h);
		mips = (uint32_t)(glt->miplevels > 0 ? glt->miplevels : 1);
		if (mips > maxMips) {
			mips = maxMips;
		}
		isDynamic = q1m_tex_is_dynamic_name(glt->identifier, isLightmap);

		MTLTextureDescriptor *desc = [[MTLTextureDescriptor alloc] init];
		desc.pixelFormat = q1m_tex_pixel_format(glt->texmode);
		desc.width = w;
		desc.height = h;
		desc.mipmapLevelCount = mips;
		desc.storageMode = MTLStorageModePrivate;
		desc.hazardTrackingMode = isDynamic ? MTLHazardTrackingModeTracked : MTLHazardTrackingModeUntracked;
		desc.usage = MTLTextureUsageShaderRead;

		if (glt->type == texture_type_cubemap) {
			desc.textureType = MTLTextureTypeCube;
			desc.arrayLength = 1;
		}
		else if (glt->type == texture_type_2d_array || glt->is_array) {
			uint32_t depth = (uint32_t)(glt->depth > 0 ? glt->depth : 1);
			desc.textureType = MTLTextureType2DArray;
			desc.arrayLength = depth;
		}
		else {
			desc.textureType = MTLTextureType2D;
			desc.arrayLength = 1;
		}

		id<MTLTexture> tex = [m->device newTextureWithDescriptor:desc];
		if (!tex) {
			return NO;
		}
		if (glt->identifier[0]) {
			tex.label = [NSString stringWithUTF8String:glt->identifier];
		}

		if (s_textures[idx]) {
			q1m_device_retire_object(m, s_textures[idx]);
		}
		s_textures[idx] = tex;
		s_texMeta[idx].isDynamic = isDynamic;
		s_texMeta[idx].clamp = (glt->type == texture_type_cubemap) ? YES : NO;
		s_texMeta[idx].anisotropy = 1;
		s_texMeta[idx].minFilter = (mips > 1u) ? texture_minification_linear_mipmap_linear : texture_minification_linear;
		s_texMeta[idx].magFilter = texture_magnification_linear;
		s_texMeta[idx].width = w;
		s_texMeta[idx].height = h;
		s_texMeta[idx].depth = (uint32_t)desc.arrayLength;
		s_texMeta[idx].mipLevels = mips;
		s_texMeta[idx].type = glt->type;
		glt->storage_allocated = true;
	}
	return YES;
}

void MTL_AllocateStorage(gltexture_t *glt)
{
	if (!glt) {
		return;
	}
	(void)q1m_allocate_tex_storage_impl(glt, false);
}

void MTL_AllocateTextureNames(gltexture_t *glt)
{
	if (!glt) {
		return;
	}
	glt->texnum = ++s_nextTexnum;
	g_q1m_counters.textures_created++;
}

qbool q1m_texture_alloc_array_storage(gltexture_t *glt)
{
	if (!glt) {
		return false;
	}
	glt->type = texture_type_2d_array;
	glt->is_array = true;
	return q1m_allocate_tex_storage_impl(glt, false) ? true : false;
}

qbool q1m_texture_alloc_lightmap_array(gltexture_t *glt, uint32_t width, uint32_t height, uint32_t depth)
{
	Q1MRuntime *m = g_q1m;
	uint32_t idx;

	if (!glt || !m || !m->device || width == 0 || height == 0 || depth == 0) {
		return false;
	}
	idx = (uint32_t)glt->reference.index;
	if (idx == 0 || idx >= MAX_GLTEXTURES) {
		return false;
	}

	@autoreleasepool {
		MTLTextureDescriptor *desc = [[MTLTextureDescriptor alloc] init];
		desc.textureType = MTLTextureType2DArray;
		desc.pixelFormat = MTLPixelFormatBGRA8Unorm;
		desc.width = width;
		desc.height = height;
		desc.arrayLength = depth;
		desc.mipmapLevelCount = 1;
		desc.storageMode = MTLStorageModePrivate;
		desc.hazardTrackingMode = MTLHazardTrackingModeTracked;
		desc.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;

		id<MTLTexture> tex = [m->device newTextureWithDescriptor:desc];
		if (!tex) {
			return false;
		}
		tex.label = glt->identifier[0]
			? [NSString stringWithUTF8String:glt->identifier]
			: @"q1m.lightmapArray";

		if (s_textures[idx]) {
			q1m_device_retire_object(m, s_textures[idx]);
		}
		s_textures[idx] = tex;
		s_texMeta[idx].isDynamic = YES;
		s_texMeta[idx].clamp = YES;
		s_texMeta[idx].anisotropy = 1;
		s_texMeta[idx].minFilter = texture_minification_linear;
		s_texMeta[idx].magFilter = texture_magnification_linear;
		s_texMeta[idx].width = width;
		s_texMeta[idx].height = height;
		s_texMeta[idx].depth = depth;
		s_texMeta[idx].mipLevels = 1;
		s_texMeta[idx].type = texture_type_2d_array;

		glt->type = texture_type_2d_array;
		glt->is_array = true;
		glt->depth = (int)depth;
		glt->texture_width = (int)width;
		glt->texture_height = (int)height;
		glt->miplevels = 1;
		glt->storage_allocated = true;
	}
	return true;
}

qbool q1m_texture_alloc_lightmap_compute_array(gltexture_t *glt, uint32_t width, uint32_t height, uint32_t depth, qbool isSigned)
{
	Q1MRuntime *m = g_q1m;
	uint32_t idx;

	if (!glt || !m || !m->device || width == 0 || height == 0 || depth == 0) {
		return false;
	}
	idx = (uint32_t)glt->reference.index;
	if (idx == 0 || idx >= MAX_GLTEXTURES) {
		return false;
	}

	@autoreleasepool {
		MTLTextureDescriptor *desc = [[MTLTextureDescriptor alloc] init];
		desc.textureType = MTLTextureType2DArray;
		desc.pixelFormat = isSigned ? MTLPixelFormatRGBA32Sint : MTLPixelFormatRGBA32Uint;
		desc.width = width;
		desc.height = height;
		desc.arrayLength = depth;
		desc.mipmapLevelCount = 1;
		desc.storageMode = MTLStorageModePrivate;
		desc.hazardTrackingMode = MTLHazardTrackingModeTracked;
		desc.usage = MTLTextureUsageShaderRead;

		id<MTLTexture> tex = [m->device newTextureWithDescriptor:desc];
		if (!tex) {
			return false;
		}
		tex.label = glt->identifier[0]
			? [NSString stringWithUTF8String:glt->identifier]
			: (isSigned ? @"q1m.lightmapDataArray" : @"q1m.lightmapSourceArray");

		if (s_textures[idx]) {
			q1m_device_retire_object(m, s_textures[idx]);
		}
		s_textures[idx] = tex;
		s_texMeta[idx].isDynamic = YES;
		s_texMeta[idx].clamp = YES;
		s_texMeta[idx].anisotropy = 1;
		s_texMeta[idx].minFilter = texture_minification_nearest;
		s_texMeta[idx].magFilter = texture_magnification_nearest;
		s_texMeta[idx].width = width;
		s_texMeta[idx].height = height;
		s_texMeta[idx].depth = depth;
		s_texMeta[idx].mipLevels = 1;
		s_texMeta[idx].type = texture_type_2d_array;

		glt->type = texture_type_2d_array;
		glt->is_array = true;
		glt->depth = (int)depth;
		glt->texture_width = (int)width;
		glt->texture_height = (int)height;
		glt->miplevels = 1;
		glt->storage_allocated = true;
	}
	return true;
}

void q1m_texture_copy_2d_to_array_slice(Q1MRuntime *m, texture_ref arrayRef, int slice, texture_ref srcRef, qbool tile)
{
	@autoreleasepool {
		uint32_t dstIdx = (uint32_t)arrayRef.index;
		uint32_t srcIdx = (uint32_t)srcRef.index;

		if (!m || !m->device || !m->queue || slice < 0 ||
		    dstIdx == 0 || dstIdx >= MAX_GLTEXTURES ||
		    srcIdx == 0 || srcIdx >= MAX_GLTEXTURES) {
			return;
		}

		id<MTLTexture> dstTex = s_textures[dstIdx];
		id<MTLTexture> srcTex = s_textures[srcIdx];
		if (!dstTex || !srcTex || dstTex.textureType != MTLTextureType2DArray ||
		    (NSUInteger)slice >= dstTex.arrayLength) {
			return;
		}

		uint32_t srcW = (uint32_t)srcTex.width;
		uint32_t srcH = (uint32_t)srcTex.height;
		uint32_t dstW = (uint32_t)dstTex.width;
		uint32_t dstH = (uint32_t)dstTex.height;
		if (srcW == 0 || srcH == 0 || dstW == 0 || dstH == 0) {
			return;
		}

		uint32_t copyW = srcW < dstW ? srcW : dstW;
		uint32_t copyH = srcH < dstH ? srcH : dstH;
		uint32_t ratioX = (tile && copyW > 0) ? (dstW / copyW) : 1u;
		uint32_t ratioY = (tile && copyH > 0) ? (dstH / copyH) : 1u;
		if (ratioX == 0) {
			ratioX = 1u;
		}
		if (ratioY == 0) {
			ratioY = 1u;
		}

		if (m->activeCB) {
			q1m_device_ensure_finished(m);
		}

		if (srcTex.pixelFormat == dstTex.pixelFormat) {
			id<MTLCommandBuffer> cb = [m->queue commandBuffer];
			if (!cb) {
				return;
			}
			cb.label = @"q1m.arrayCopy";

			id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
			if (!blit) {
				return;
			}

			if (copyW * ratioX < dstW || copyH * ratioY < dstH) {
				size_t rowBytes = (size_t)dstW * 4u;
				size_t totalBytes = rowBytes * (size_t)dstH;
				id<MTLBuffer> zeroBuf = [m->device newBufferWithLength:totalBytes options:MTLResourceStorageModeShared];
				if (zeroBuf) {
					memset(zeroBuf.contents, 0, totalBytes);
					[blit copyFromBuffer:zeroBuf
					        sourceOffset:0
					   sourceBytesPerRow:rowBytes
					 sourceBytesPerImage:totalBytes
					          sourceSize:MTLSizeMake(dstW, dstH, 1)
					           toTexture:dstTex
					    destinationSlice:(NSUInteger)slice
					    destinationLevel:0
					   destinationOrigin:MTLOriginMake(0, 0, 0)];
				}
			}

			for (uint32_t tx = 0; tx < ratioX; tx++) {
				for (uint32_t ty = 0; ty < ratioY; ty++) {
					[blit copyFromTexture:srcTex
					          sourceSlice:0
					          sourceLevel:0
					         sourceOrigin:MTLOriginMake(0, 0, 0)
					           sourceSize:MTLSizeMake(copyW, copyH, 1)
					            toTexture:dstTex
					     destinationSlice:(NSUInteger)slice
					     destinationLevel:0
					    destinationOrigin:MTLOriginMake((NSUInteger)(tx * copyW), (NSUInteger)(ty * copyH), 0)];
				}
			}

			[blit endEncoding];
			[cb commit];
			[cb waitUntilCompleted];
			g_q1m_counters.texture_uploads++;
			return;
		}

		{
			size_t srcBytes = (size_t)srcW * (size_t)srcH * 4u;
			byte *tmp = (byte *)Q_malloc(srcBytes);
			MTL_TextureGet(srcRef, (int)srcBytes, tmp, 4);
			q1m_tex_blit_2d(m, dstTex, (NSUInteger)slice, 0, 0, copyW, copyH, tmp, NO);
			Q_free(tmp);
			g_q1m_counters.texture_uploads++;
		}
	}
}

static void q1m_texture_upload_slice_bpp(Q1MRuntime *m, texture_ref ref, uint32_t slice, uint32_t dstX, uint32_t dstY, uint32_t w, uint32_t h, uint32_t bpp, const void *data)
{
	@autoreleasepool {
		uint32_t idx = (uint32_t)ref.index;

		if (!m || !data || idx == 0 || idx >= MAX_GLTEXTURES || w == 0 || h == 0) {
			return;
		}
		id<MTLTexture> tex = s_textures[idx];
		if (!tex || tex.textureType != MTLTextureType2DArray || slice >= tex.arrayLength) {
			return;
		}
		q1m_tex_blit_2d_bpp(m, tex, slice, dstX, dstY, w, h, bpp, data, NO);
		g_q1m_counters.texture_uploads++;
	}
}

void q1m_texture_upload_slice_bgra(Q1MRuntime *m, texture_ref ref, uint32_t slice, uint32_t dstX, uint32_t dstY, uint32_t w, uint32_t h, const byte *bgra)
{
	q1m_texture_upload_slice_bpp(m, ref, slice, dstX, dstY, w, h, 4u, bgra);
}

void q1m_texture_upload_slice_rgba(Q1MRuntime *m, texture_ref ref, uint32_t slice, uint32_t dstX, uint32_t dstY, uint32_t w, uint32_t h, const byte *rgba)
{
	q1m_texture_upload_slice_bpp(m, ref, slice, dstX, dstY, w, h, 4u, rgba);
}

void q1m_texture_upload_slice_16bpp(Q1MRuntime *m, texture_ref ref, uint32_t slice, uint32_t dstX, uint32_t dstY, uint32_t w, uint32_t h, const void *data)
{
	q1m_texture_upload_slice_bpp(m, ref, slice, dstX, dstY, w, h, 16u, data);
}

void MTL_UploadTexture(texture_ref ref, int mode, int width, int height, byte *data)
{
	@autoreleasepool {
		Q1MRuntime *m = g_q1m;
		gltexture_t *glt;
		uint32_t idx = (uint32_t)ref.index;

		if (!m || !data || idx == 0 || idx >= MAX_GLTEXTURES || width <= 0 || height <= 0) {
			return;
		}

		glt = &gltextures[idx];
		glt->texture_width = width;
		glt->texture_height = height;

		id<MTLTexture> tex = s_textures[idx];
		uint32_t wantMips = (mode & TEX_MIPMAP) ? q1m_max_mip_levels((uint32_t)width, (uint32_t)height) : 1u;
		if (!tex || tex.width != (NSUInteger)width || tex.height != (NSUInteger)height || tex.mipmapLevelCount != (NSUInteger)wantMips) {
			glt->miplevels = (int)wantMips;
			if (!q1m_allocate_tex_storage_impl(glt, false)) {
				return;
			}
			tex = s_textures[idx];
		}

		BOOL genMips = ((mode & TEX_MIPMAP) && tex.mipmapLevelCount > 1u) ? YES : NO;
		q1m_tex_blit_2d(m, tex, 0, 0, 0, (uint32_t)width, (uint32_t)height, data, genMips);
		if (genMips) {
			glt->mipmaps_generated = true;
		}
		g_q1m_counters.texture_uploads++;
	}
}

void MTL_TextureInitialiseState(void)
{
	memset(s_boundUnits, 0, sizeof(s_boundUnits));
}

void MTL_TextureDelete(texture_ref texture)
{
	@autoreleasepool {
		uint32_t idx = (uint32_t)texture.index;

		if (idx == 0 || idx >= MAX_GLTEXTURES) {
			return;
		}
		if (s_textures[idx]) {
			if (g_q1m) {
				q1m_device_retire_object(g_q1m, s_textures[idx]);
			}
			s_textures[idx] = nil;
		}
		memset(&s_texMeta[idx], 0, sizeof(s_texMeta[idx]));
		gltextures[idx].texnum = 0;
		gltextures[idx].storage_allocated = false;
		for (uint32_t u = 0; u < Q1M_MAX_TEXTURE_UNITS; u++) {
			if (s_boundUnits[u].index == texture.index) {
				s_boundUnits[u] = null_texture_reference;
			}
		}
	}
}

void MTL_TextureMipmapGenerate(texture_ref texture)
{
	Q1MRuntime *m = g_q1m;
	uint32_t idx = (uint32_t)texture.index;

	if (!m || !m->queue || idx == 0 || idx >= MAX_GLTEXTURES) {
		return;
	}
	id<MTLTexture> tex = s_textures[idx];
	if (!tex || tex.mipmapLevelCount <= 1u) {
		gltextures[idx].mipmaps_generated = true;
		return;
	}

	@autoreleasepool {
		BOOL untracked = (tex.hazardTrackingMode == MTLHazardTrackingModeUntracked) ? YES : NO;
		id<MTLCommandBuffer> cb = m->activeCB;
		BOOL ownCB = NO;

		if (cb && !untracked) {
			q1m_device_end_render_pass(m, YES, YES);
		}
		else {
			if (cb && untracked) {
				q1m_device_ensure_finished(m);
			}
			cb = [m->queue commandBuffer];
			if (!cb) {
				return;
			}
			cb.label = @"q1m.genMips";
			ownCB = YES;
		}

		id<MTLBlitCommandEncoder> blit = ownCB ? [cb blitCommandEncoder] : q1m_device_ensure_blit_pass(m);
		if (!blit) {
			return;
		}
		[blit generateMipmapsForTexture:tex];

		if (ownCB) {
			[blit endEncoding];
			[cb commit];
			[cb waitUntilCompleted];
		}
		else {
			m->hasBlitWork = YES;
		}
		gltextures[idx].mipmaps_generated = true;
	}
}

void MTL_TextureWrapModeClamp(texture_ref tex)
{
	uint32_t idx = (uint32_t)tex.index;
	if (idx > 0 && idx < MAX_GLTEXTURES) {
		s_texMeta[idx].clamp = YES;
	}
}

void MTL_TextureLabelSet(texture_ref texnum, const char *identifier)
{
	uint32_t idx = (uint32_t)texnum.index;
	if (idx > 0 && idx < MAX_GLTEXTURES && s_textures[idx] && identifier && identifier[0]) {
		@autoreleasepool {
			s_textures[idx].label = [NSString stringWithUTF8String:identifier];
		}
	}
}

qbool MTL_TextureUnitBind(int unit, texture_ref texture)
{
	if (unit >= 0 && unit < (int)Q1M_MAX_TEXTURE_UNITS) {
		s_boundUnits[unit] = texture;
	}
	return true;
}

qbool MTL_TextureIsUnitBound(int unit, texture_ref texture)
{
	if (unit < 0 || unit >= (int)Q1M_MAX_TEXTURE_UNITS) {
		return false;
	}
	return s_boundUnits[unit].index == texture.index;
}

void MTL_TextureUnitMultiBind(int first_unit, int num_textures, texture_ref *textures)
{
	int i;

	if (!textures) {
		return;
	}
	for (i = 0; i < num_textures; i++) {
		int u = first_unit + i;
		if (u >= 0 && u < (int)Q1M_MAX_TEXTURE_UNITS) {
			s_boundUnits[u] = textures[i];
		}
	}
}

void MTL_TextureGet(texture_ref tex, int buffer_size, byte *buffer, int bpp)
{
	Q1MRuntime *m = g_q1m;
	uint32_t idx = (uint32_t)tex.index;

	if (!buffer || buffer_size <= 0) {
		return;
	}
	memset(buffer, 0, (size_t)buffer_size);
	if (!m || !m->device || !m->queue || idx == 0 || idx >= MAX_GLTEXTURES) {
		return;
	}

	id<MTLTexture> mtlTex = s_textures[idx];
	if (!mtlTex || mtlTex.width == 0 || mtlTex.height == 0) {
		return;
	}

	@autoreleasepool {
		if (m->activeCB && m->hasBlitWork) {
			q1m_device_ensure_finished(m);
		}

		uint32_t w = (uint32_t)mtlTex.width;
		uint32_t h = (uint32_t)mtlTex.height;
		size_t rowBytes = ((size_t)w * 4u + 15u) & ~(size_t)15u;
		size_t totalBytes = rowBytes * (size_t)h;

		id<MTLBuffer> readback = [m->device newBufferWithLength:totalBytes
		                                                options:MTLResourceStorageModeShared];
		if (!readback) {
			return;
		}
		readback.label = @"q1m.texGet";

		id<MTLCommandBuffer> cb = [m->queue commandBuffer];
		if (!cb) {
			return;
		}
		cb.label = @"q1m.texGetCB";

		id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
		if (!blit) {
			return;
		}
		[blit copyFromTexture:mtlTex
		          sourceSlice:0
		          sourceLevel:0
		         sourceOrigin:MTLOriginMake(0, 0, 0)
		           sourceSize:MTLSizeMake(w, h, 1)
		             toBuffer:readback
		    destinationOffset:0
		       destinationBytesPerRow:rowBytes
		     destinationBytesPerImage:totalBytes];
		[blit endEncoding];

		[cb commit];
		[cb waitUntilCompleted];

		const byte *raw = (const byte *)readback.contents;
		size_t outStride = (size_t)w * (size_t)(bpp == 3 ? 3u : 4u);

		for (uint32_t y = 0; y < h; y++) {
			size_t dstOff = (size_t)y * outStride;
			if (dstOff + outStride > (size_t)buffer_size) {
				break;
			}
			const byte *srcRow = raw + (size_t)y * rowBytes;
			byte *dstRow = buffer + dstOff;
			if (bpp == 3) {
				for (uint32_t x = 0; x < w; x++) {
					dstRow[x * 3u + 0u] = srcRow[x * 4u + 0u];
					dstRow[x * 3u + 1u] = srcRow[x * 4u + 1u];
					dstRow[x * 3u + 2u] = srcRow[x * 4u + 2u];
				}
			}
			else {
				memcpy(dstRow, srcRow, (size_t)w * 4u);
			}
		}
	}
}

void MTL_TextureCompressionSet(qbool enabled)
{
	(void)enabled;
}

void MTL_TexturesCreate(r_texture_type_id type, int count, texture_ref *texture)
{
	int i;

	if (!texture) {
		return;
	}
	for (i = 0; i < count; i++) {
		gltexture_t *glt = R_NextTextureSlot(type);
		if (!glt) {
			texture[i] = null_texture_reference;
			continue;
		}
		glt->texnum = ++s_nextTexnum;
		glt->type = type;
		texture[i] = glt->reference;
		g_q1m_counters.textures_created++;
	}
}

void MTL_TextureCreate2D(texture_ref *reference, int width, int height, const char *name, qbool is_lightmap)
{
	gltexture_t *glt;

	if (!reference) {
		return;
	}
	MTL_TexturesCreate(texture_type_2d, 1, reference);
	if (reference->index > 0 && reference->index < MAX_GLTEXTURES) {
		glt = &gltextures[reference->index];
		glt->image_width = glt->texture_width = width;
		glt->image_height = glt->texture_height = height;
		glt->bpp = 4;
		glt->miplevels = 1;
		if (name) {
			strlcpy(glt->identifier, name, sizeof(glt->identifier));
		}
		(void)q1m_allocate_tex_storage_impl(glt, is_lightmap);
		MTL_TextureSetFiltering(*reference, texture_minification_linear, texture_magnification_linear);
		MTL_TextureWrapModeClamp(*reference);
	}
}

void MTL_TextureReplaceSubImageRGBA(texture_ref ref, int offsetx, int offsety, int width, int height, byte *buffer)
{
	@autoreleasepool {
		Q1MRuntime *m = g_q1m;
		uint32_t idx = (uint32_t)ref.index;

		if (!m || !buffer || idx == 0 || idx >= MAX_GLTEXTURES || width <= 0 || height <= 0 || offsetx < 0 || offsety < 0) {
			return;
		}
		id<MTLTexture> tex = s_textures[idx];
		if (!tex) {
			return;
		}
		if ((NSUInteger)(offsetx + width) > tex.width || (NSUInteger)(offsety + height) > tex.height) {
			return;
		}
		q1m_tex_blit_2d(m, tex, 0, (uint32_t)offsetx, (uint32_t)offsety, (uint32_t)width, (uint32_t)height, buffer, NO);
		g_q1m_counters.texture_uploads++;
	}
}

void MTL_TextureSetFiltering(texture_ref texture, texture_minification_id minification_filter, texture_magnification_id magnification_filter)
{
	uint32_t idx = (uint32_t)texture.index;

	if (idx > 0 && idx < MAX_GLTEXTURES) {
		gltextures[idx].minification_filter = minification_filter;
		gltextures[idx].magnification_filter = magnification_filter;
		s_texMeta[idx].minFilter = minification_filter;
		s_texMeta[idx].magFilter = magnification_filter;
	}
}

void MTL_TextureSetAnisotropy(texture_ref texture, int anisotropy)
{
	uint32_t idx = (uint32_t)texture.index;

	if (idx > 0 && idx < MAX_GLTEXTURES) {
		s_texMeta[idx].anisotropy = anisotropy > 0 ? anisotropy : 1;
	}
}

void MTL_TextureLoadCubemapFace(texture_ref cubemap, r_cubemap_direction_id direction, const byte *data, int width, int height)
{
	@autoreleasepool {
		Q1MRuntime *m = g_q1m;
		uint32_t idx = (uint32_t)cubemap.index;

		if (!m || !data || idx == 0 || idx >= MAX_GLTEXTURES || direction < 0 || direction >= r_cubemap_direction_count || width <= 0 || height <= 0) {
			return;
		}
		id<MTLTexture> tex = s_textures[idx];
		if (!tex || tex.textureType != MTLTextureTypeCube) {
			return;
		}
		if ((NSUInteger)width > tex.width || (NSUInteger)height > tex.height) {
			return;
		}
		q1m_tex_blit_2d(m, tex, (NSUInteger)direction, 0, 0, (uint32_t)width, (uint32_t)height, data, NO);
		g_q1m_counters.texture_uploads++;
	}
}
