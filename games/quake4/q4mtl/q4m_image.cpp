// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#ifdef OPENQ4_RENDERER_MTL_MODULE

#include "../../idlib/precompiled.h"

#include "../tr_local.h"
#include "../../imagetools/BinaryImage.h"
#include "q4m_backend.h"

#include <cstring>
#include <vector>

extern idCVar image_anisotropy;

static const unsigned int Q4M_MAX_IMAGES = 4096u;

struct q4mImageSlot_t {
	bool               used;
	textureFormat_t    format;
	textureType_t      type;
	textureColor_t     colorFormat;
	textureUsage_t     usage;
	q4m_pixfmt_t       pixelFormat;
	q4m_swizzle_t      swizzle;
	uint8_t            blockDim;
	uint8_t            bytesPerBlock;
	int                width;
	int                height;
	int                depth;
	int                numLevels;
	int                droppedLevels;
	int                samples;
	bool               isDynamic;
	bool               isRenderTarget;
	bool               sampleFlipY;
	bool               pendingPurge;
	uint64_t           uploadedBytes;
	q4m_sampler_desc_t sampler;
};

static q4mImageSlot_t q4m_imageTable[ Q4M_MAX_IMAGES ];
static std::vector<unsigned int> q4m_deferredPurges;
static int q4m_residentImages = 0;
static uint64_t q4m_unknownFormatCount = 0;
static uint64_t q4m_uploadMismatchCount = 0;
static uint64_t q4m_totalUploadedBytes = 0;

static q4m_swizzle_t Q4M_Swizzle( q4m_swizzle_ch_t r, q4m_swizzle_ch_t g, q4m_swizzle_ch_t b, q4m_swizzle_ch_t a ) {
	q4m_swizzle_t s;
	s.r = static_cast<uint8_t>( r );
	s.g = static_cast<uint8_t>( g );
	s.b = static_cast<uint8_t>( b );
	s.a = static_cast<uint8_t>( a );
	return s;
}

static bool Q4M_MapFormat( const idImageOpts &opts, textureUsage_t usage,
                           q4m_pixfmt_t &outFmt, uint8_t &outBlockDim,
                           uint8_t &outBytesPerBlock, q4m_swizzle_t &outSwizzle ) {
	outFmt = Q4M_PIXFMT_UNKNOWN;
	outBlockDim = 1u;
	outBytesPerBlock = 4u;
	outSwizzle = Q4M_Swizzle( Q4M_SWIZZLE_RED, Q4M_SWIZZLE_GREEN, Q4M_SWIZZLE_BLUE, Q4M_SWIZZLE_ALPHA );

	switch ( opts.format ) {
		case FMT_RGBA8:
			outFmt = Q4M_PIXFMT_RGBA8;
			outBytesPerBlock = 4u;
			break;
		case FMT_XRGB8:
			outFmt = Q4M_PIXFMT_RGBA8;
			outBytesPerBlock = 4u;
			outSwizzle = Q4M_Swizzle( Q4M_SWIZZLE_RED, Q4M_SWIZZLE_GREEN, Q4M_SWIZZLE_BLUE, Q4M_SWIZZLE_ONE );
			break;
		case FMT_SRGBA8:
			outFmt = Q4M_PIXFMT_SRGBA8;
			outBytesPerBlock = 4u;
			break;
		case FMT_RGBA16F:
			outFmt = Q4M_PIXFMT_RGBA16F;
			outBytesPerBlock = 8u;
			break;
		case FMT_RGB565:
			outFmt = Q4M_PIXFMT_B5G6R5;
			outBytesPerBlock = 2u;
			break;
		case FMT_ALPHA:
			outFmt = Q4M_PIXFMT_R8;
			outBytesPerBlock = 1u;
			outSwizzle = Q4M_Swizzle( Q4M_SWIZZLE_ONE, Q4M_SWIZZLE_ONE, Q4M_SWIZZLE_ONE, Q4M_SWIZZLE_RED );
			break;
		case FMT_LUM8:
			outFmt = Q4M_PIXFMT_R8;
			outBytesPerBlock = 1u;
			outSwizzle = Q4M_Swizzle( Q4M_SWIZZLE_RED, Q4M_SWIZZLE_RED, Q4M_SWIZZLE_RED, Q4M_SWIZZLE_ONE );
			break;
		case FMT_INT8:
			outFmt = Q4M_PIXFMT_R8;
			outBytesPerBlock = 1u;
			outSwizzle = Q4M_Swizzle( Q4M_SWIZZLE_RED, Q4M_SWIZZLE_RED, Q4M_SWIZZLE_RED, Q4M_SWIZZLE_RED );
			break;
		case FMT_L8A8:
			outFmt = Q4M_PIXFMT_RG8;
			outBytesPerBlock = 2u;
			outSwizzle = Q4M_Swizzle( Q4M_SWIZZLE_RED, Q4M_SWIZZLE_RED, Q4M_SWIZZLE_RED, Q4M_SWIZZLE_GREEN );
			break;
		case FMT_X16:
			outFmt = Q4M_PIXFMT_R16;
			outBytesPerBlock = 2u;
			break;
		case FMT_Y16_X16:
			outFmt = Q4M_PIXFMT_RG16;
			outBytesPerBlock = 4u;
			break;
		case FMT_DXT1:
			outFmt = Q4M_PIXFMT_BC1_RGBA;
			outBlockDim = 4u;
			outBytesPerBlock = 8u;
			break;
		case FMT_DXT5:
			outFmt = Q4M_PIXFMT_BC3_RGBA;
			outBlockDim = 4u;
			outBytesPerBlock = 16u;
			break;
		case FMT_BC7:
			outFmt = Q4M_PIXFMT_BC7_RGBA;
			outBlockDim = 4u;
			outBytesPerBlock = 16u;
			break;
		case FMT_BC6H_UF16:
			outFmt = Q4M_PIXFMT_BC6H_UFLOAT;
			outBlockDim = 4u;
			outBytesPerBlock = 16u;
			break;
		case FMT_BC6H_SF16:
			outFmt = Q4M_PIXFMT_BC6H_SFLOAT;
			outBlockDim = 4u;
			outBytesPerBlock = 16u;
			break;
		case FMT_ETC2_RGB8:
			outFmt = Q4M_PIXFMT_ETC2_RGB8;
			outBlockDim = 4u;
			outBytesPerBlock = 8u;
			break;
		case FMT_ETC2_RGBA8:
			outFmt = Q4M_PIXFMT_ETC2_RGBA8;
			outBlockDim = 4u;
			outBytesPerBlock = 16u;
			break;
		case FMT_EAC_RG11:
			outFmt = Q4M_PIXFMT_EAC_RG11;
			outBlockDim = 4u;
			outBytesPerBlock = 16u;
			break;
		case FMT_DEPTH:
		case FMT_DEPTH_STENCIL:
			outFmt = Q4M_PIXFMT_DEPTH32F_STENCIL8;
			outBytesPerBlock = 4u;
			break;
		default:
			return false;
	}

	if ( opts.colorFormat == CFM_GREEN_ALPHA ) {
		outSwizzle = Q4M_Swizzle( Q4M_SWIZZLE_ONE, Q4M_SWIZZLE_ONE, Q4M_SWIZZLE_ONE, Q4M_SWIZZLE_GREEN );
	} else if ( usage == TD_BUMP && opts.colorFormat != CFM_NORMAL_DXT5 ) {
		outSwizzle.a = static_cast<uint8_t>( Q4M_SWIZZLE_RED );
	}
	return true;
}

static q4m_tex_type_t Q4M_MapTexType( textureType_t t ) {
	switch ( t ) {
		case TT_CUBIC:    return Q4M_TEXTYPE_CUBE;
		case TT_2D_ARRAY: return Q4M_TEXTYPE_2D_ARRAY;
		case TT_3D:       return Q4M_TEXTYPE_3D;
		case TT_2D:
		default:          return Q4M_TEXTYPE_2D;
	}
}

static q4m_sampler_desc_t Q4M_BuildSamplerDesc( textureFilter_t filter, textureRepeat_t repeat, bool hasMips ) {
	q4m_sampler_desc_t s;
	std::memset( &s, 0, sizeof( s ) );
	const imageFilterState_t def = R_GetDefaultImageFilterState();

	if ( filter == TF_NEAREST ) {
		s.min_linear = 0u;
		s.mag_linear = 0u;
		s.mip_mode = Q4M_MIP_NONE;
		s.max_anisotropy = 1u;
	} else if ( filter == TF_LINEAR ) {
		s.min_linear = 1u;
		s.mag_linear = 1u;
		s.mip_mode = Q4M_MIP_NONE;
		s.max_anisotropy = 1u;
	} else {
		s.min_linear = def.minLinear ? 1u : 0u;
		s.mag_linear = def.magLinear ? 1u : 0u;
		if ( !hasMips || !def.usesMipmaps ) {
			s.mip_mode = Q4M_MIP_NONE;
		} else {
			s.mip_mode = def.mipLinear ? Q4M_MIP_LINEAR : Q4M_MIP_NEAREST;
		}
		int aniso = ( hasMips && def.usesMipmaps && def.minLinear ) ? image_anisotropy.GetInteger() : 1;
		if ( aniso < 1 ) aniso = 1;
		if ( aniso > 16 ) aniso = 16;
		s.max_anisotropy = static_cast<uint8_t>( aniso );
	}

	switch ( repeat ) {
		case TR_CLAMP:
			s.address_mode = Q4M_ADDR_CLAMP;
			break;
		case TR_CLAMP_TO_ZERO:
			s.address_mode = Q4M_ADDR_CLAMP_ZERO;
			break;
		case TR_CLAMP_TO_ZERO_ALPHA:
			s.address_mode = Q4M_ADDR_CLAMP_ALPHA0;
			break;
		case TR_REPEAT:
		default:
			s.address_mode = Q4M_ADDR_REPEAT;
			break;
	}
	return s;
}

static bool Q4M_ClassifyDynamic( const idImage *img, const idImageOpts &opts, textureUsage_t usage ) {
	if ( img->IsScratchImage() || opts.isPersistant || opts.readback ) {
		return true;
	}
	if ( opts.format == FMT_DEPTH || opts.format == FMT_DEPTH_STENCIL || opts.numMSAASamples > 1 ) {
		return true;
	}
	if ( usage == TD_LOOKUP_TABLE_RGBA || usage == TD_DEPTH ) {
		return true;
	}
	const char *name = img->GetName();
	if ( name != NULL && name[0] == '_' ) {
		return true;
	}
	return false;
}

static bool Q4M_ClassifyRenderTarget( const idImage *img, const idImageOpts &opts, bool isDynamic, uint8_t blockDim ) {
	if ( blockDim > 1u || opts.textureType == TT_3D || opts.textureType == TT_2D_ARRAY ) {
		return false;
	}
	if ( opts.format == FMT_DEPTH || opts.format == FMT_DEPTH_STENCIL || opts.numMSAASamples > 1 ) {
		return true;
	}
	if ( !isDynamic ) {
		return false;
	}
	if ( opts.format == FMT_RGBA8 || opts.format == FMT_XRGB8 || opts.format == FMT_RGBA16F || opts.format == FMT_SRGBA8 ) {
		const char *name = img->GetName();
		if ( name != NULL && ( name[0] == '_' || opts.isPersistant || img->IsScratchImage() ) ) {
			return true;
		}
	}
	return false;
}

bool Q4M_Image_HasDroppedLevels( unsigned int handle ) {
	if ( handle == 0u || handle >= Q4M_MAX_IMAGES || !q4m_imageTable[ handle ].used ) {
		return false;
	}
	return q4m_imageTable[ handle ].droppedLevels > 0;
}

bool Q4M_Image_IsAllocated( unsigned int handle ) {
	return handle > 0u && handle < Q4M_MAX_IMAGES && q4m_imageTable[ handle ].used;
}

bool Q4M_Image_IsDynamic( unsigned int handle ) {
	if ( !Q4M_Image_IsAllocated( handle ) ) {
		return false;
	}
	return q4m_imageTable[ handle ].isDynamic;
}

bool Q4M_Image_GetSampleFlipY( unsigned int handle ) {
	if ( !Q4M_Image_IsAllocated( handle ) ) {
		return false;
	}
	return q4m_imageTable[ handle ].sampleFlipY;
}

void Q4M_Image_SetSampleFlipY( unsigned int handle, bool flipY ) {
	if ( Q4M_Image_IsAllocated( handle ) ) {
		q4m_imageTable[ handle ].sampleFlipY = flipY;
	}
}

q4m_pixfmt_t Q4M_Image_GetPixelFormat( unsigned int handle ) {
	if ( !Q4M_Image_IsAllocated( handle ) ) {
		return Q4M_PIXFMT_UNKNOWN;
	}
	return q4m_imageTable[ handle ].pixelFormat;
}

int Q4M_Image_GetWidth( unsigned int handle ) {
	return Q4M_Image_IsAllocated( handle ) ? q4m_imageTable[ handle ].width : 0;
}

int Q4M_Image_GetHeight( unsigned int handle ) {
	return Q4M_Image_IsAllocated( handle ) ? q4m_imageTable[ handle ].height : 0;
}

int Q4M_Image_GetResidentCount( void ) {
	return q4m_residentImages;
}

uint64_t Q4M_Image_GetUnknownFormatCount( void ) {
	return q4m_unknownFormatCount;
}

uint64_t Q4M_Image_GetUploadMismatchCount( void ) {
	return q4m_uploadMismatchCount;
}

uint64_t Q4M_Image_GetTotalUploadedBytes( void ) {
	return q4m_totalUploadedBytes;
}

void Q4M_Image_FlushDeferredPurges( void ) {
	for ( size_t i = 0; i < q4m_deferredPurges.size(); ++i ) {
		const unsigned int h = q4m_deferredPurges[ i ];
		if ( h > 0u && h < Q4M_MAX_IMAGES && q4m_imageTable[ h ].used && q4m_imageTable[ h ].pendingPurge ) {
			q4m_imageTable[ h ].used = false;
			q4m_imageTable[ h ].pendingPurge = false;
			if ( q4m_residentImages > 0 ) {
				q4m_residentImages--;
			}
			Q4M_Backend_ImagePurge( h );
		}
	}
	q4m_deferredPurges.clear();
}

void Q4M_Image_ShutdownAll( void ) {
	q4m_deferredPurges.clear();
	for ( unsigned int i = 1u; i < Q4M_MAX_IMAGES; ++i ) {
		if ( q4m_imageTable[ i ].used ) {
			Q4M_Backend_ImagePurge( i );
		}
	}
	std::memset( q4m_imageTable, 0, sizeof( q4m_imageTable ) );
	q4m_residentImages = 0;
}

bool R_ImageFormatAllowedInVolume( textureFormat_t format ) {
	return format == FMT_RGBA8 || format == FMT_XRGB8 || format == FMT_SRGBA8
		|| format == FMT_RGBA16F || format == FMT_LUM8 || format == FMT_L8A8
		|| format == FMT_ALPHA || format == FMT_INT8;
}

void idImage::PurgeImage( void ) {
	if ( texnum != TEXTURE_NOT_LOADED && texnum > 0u && texnum < Q4M_MAX_IMAGES ) {
		if ( q4m_imageTable[ texnum ].used ) {
			if ( Q4M_CmdList_IsFrameOpen() ) {
				if ( !q4m_imageTable[ texnum ].pendingPurge ) {
					q4m_imageTable[ texnum ].pendingPurge = true;
					q4m_deferredPurges.push_back( texnum );
				}
			} else {
				q4m_imageTable[ texnum ].used = false;
				q4m_imageTable[ texnum ].pendingPurge = false;
				if ( q4m_residentImages > 0 ) {
					q4m_residentImages--;
				}
				Q4M_Backend_ImagePurge( texnum );
			}
		}
	}
	texnum = TEXTURE_NOT_LOADED;
	storageGeneration++;
}

static q4m_pixfmt_t q4m_overrideAllocPixFmt = Q4M_PIXFMT_UNKNOWN;
static bool q4m_overrideAllocDynamic = false;

void idImage::AllocImage( void ) {
	PurgeImage();
	if ( opts.width <= 0 || opts.height <= 0 ) {
		return;
	}

	q4m_pixfmt_t pixFmt = Q4M_PIXFMT_UNKNOWN;
	uint8_t blockDim = 1u;
	uint8_t bytesPerBlock = 4u;
	q4m_swizzle_t swizzle;
	if ( !Q4M_MapFormat( opts, usage, pixFmt, blockDim, bytesPerBlock, swizzle ) ) {
		q4m_unknownFormatCount++;
		common->Warning( "q4m: unsupported textureFormat_t %d for '%s'", static_cast<int>( opts.format ), GetName() );
		return;
	}
	if ( q4m_overrideAllocPixFmt != Q4M_PIXFMT_UNKNOWN ) {
		pixFmt = q4m_overrideAllocPixFmt;
		if ( pixFmt == Q4M_PIXFMT_BGRA8 || pixFmt == Q4M_PIXFMT_DEPTH32F
				|| pixFmt == Q4M_PIXFMT_DEPTH32F_STENCIL8 ) {
			swizzle = { Q4M_SWIZZLE_RED, Q4M_SWIZZLE_GREEN, Q4M_SWIZZLE_BLUE, Q4M_SWIZZLE_ALPHA };
			blockDim = 1u;
			bytesPerBlock = 4u;
		}
	}

	unsigned int slot = 0u;
	for ( unsigned int i = 1u; i < Q4M_MAX_IMAGES; ++i ) {
		if ( !q4m_imageTable[ i ].used ) {
			slot = i;
			break;
		}
	}
	if ( slot == 0u ) {
		common->Warning( "q4m: image table full (%u entries)", Q4M_MAX_IMAGES );
		return;
	}

	const int maxDim = opts.width > opts.height ? opts.width : opts.height;
	int maxMips = 1;
	for ( int d = maxDim; d > 1; d >>= 1 ) {
		maxMips++;
	}
	int numLevels = opts.numLevels > 0 ? opts.numLevels : 1;
	if ( opts.numMSAASamples > 1 ) {
		numLevels = 1;
	} else if ( numLevels > maxMips ) {
		numLevels = maxMips;
	}

	const bool isDynamic = q4m_overrideAllocDynamic || Q4M_ClassifyDynamic( this, opts, usage );
	const bool isRT = q4m_overrideAllocDynamic || Q4M_ClassifyRenderTarget( this, opts, isDynamic, blockDim );
	const int depth = ( opts.textureType == TT_3D || opts.textureType == TT_2D_ARRAY )
		? ( opts.depth > 1 ? opts.depth : 1 )
		: ( opts.textureType == TT_CUBIC ? 6 : 1 );

	q4m_image_desc_t desc;
	std::memset( &desc, 0, sizeof( desc ) );
	desc.pixel_format     = pixFmt;
	desc.tex_type         = Q4M_MapTexType( opts.textureType );
	desc.swizzle          = swizzle;
	desc.width            = static_cast<uint32_t>( opts.width );
	desc.height           = static_cast<uint32_t>( opts.textureType == TT_CUBIC ? opts.width : opts.height );
	desc.depth            = static_cast<uint32_t>( depth );
	desc.mip_levels       = static_cast<uint32_t>( numLevels );
	desc.samples          = static_cast<uint32_t>( opts.numMSAASamples > 1 ? opts.numMSAASamples : 1 );
	desc.is_dynamic       = isDynamic ? 1u : 0u;
	desc.is_render_target = isRT ? 1u : 0u;
	desc.block_dim        = blockDim;
	desc.bytes_per_block  = bytesPerBlock;
	const bool isDepthFmt = ( pixFmt == Q4M_PIXFMT_DEPTH32F || pixFmt == Q4M_PIXFMT_DEPTH32F_STENCIL8 );
	desc.sampler = isDepthFmt
		? Q4M_BuildSamplerDesc( TF_NEAREST, TR_CLAMP, false )
		: Q4M_BuildSamplerDesc( filter, repeat, numLevels > 1 );
	desc.debug_name       = GetName();

	if ( !Q4M_Backend_ImageAlloc( slot, &desc ) ) {
		common->Warning( "q4m: failed to allocate GPU texture '%s' (%dx%d fmt=%d)",
			GetName(), opts.width, opts.height, static_cast<int>( opts.format ) );
		return;
	}

	q4mImageSlot_t &entry = q4m_imageTable[ slot ];
	std::memset( &entry, 0, sizeof( entry ) );
	entry.used           = true;
	entry.format         = opts.format;
	entry.type           = opts.textureType;
	entry.colorFormat    = opts.colorFormat;
	entry.usage          = usage;
	entry.pixelFormat    = pixFmt;
	entry.swizzle        = swizzle;
	entry.blockDim       = blockDim;
	entry.bytesPerBlock  = bytesPerBlock;
	entry.width          = static_cast<int>( desc.width );
	entry.height         = static_cast<int>( desc.height );
	entry.depth          = depth;
	entry.numLevels      = numLevels;
	entry.samples        = static_cast<int>( desc.samples );
	entry.isDynamic      = isDynamic;
	entry.isRenderTarget = isRT;
	entry.sampleFlipY    = false;
	entry.sampler        = desc.sampler;

	texnum = slot;
	storageGeneration++;
	q4m_residentImages++;
}

void idImage::UploadWholeImage( const idBinaryImage &im ) const {
	for ( int i = 0; i < im.NumImages(); ++i ) {
		const bimageImage_t &image = im.GetImageHeader( i );
		SubImageUpload( image.level, 0, 0, image.destZ, image.width, image.height, im.GetImageData( i ) );
	}
}

void idImage::SubImageUpload( int mipLevel, int x, int y, int z, int width, int height, const void *pic, int pixelPitch ) const {
	if ( pic == NULL || width <= 0 || height <= 0 ) {
		return;
	}
	if ( texnum == TEXTURE_NOT_LOADED || texnum == 0u || texnum >= Q4M_MAX_IMAGES || !q4m_imageTable[ texnum ].used ) {
		return;
	}

	q4mImageSlot_t &entry = q4m_imageTable[ texnum ];
	if ( mipLevel < 0 || mipLevel >= entry.numLevels ) {
		q4m_uploadMismatchCount++;
		return;
	}
	const int zLimit = entry.type == TT_3D
		? Max( 1, entry.depth >> mipLevel )
		: ( entry.type == TT_CUBIC ? 6 : ( entry.type == TT_2D_ARRAY ? entry.depth : 1 ) );
	if ( z < 0 || z >= zLimit || x < 0 || y < 0
			|| pixelPitch < 0 || ( pixelPitch != 0 && pixelPitch < width ) ) {
		q4m_uploadMismatchCount++;
		return;
	}

	const int mipW = Max( 1, entry.width >> mipLevel );
	const int mipH = Max( 1, entry.height >> mipLevel );
	if ( x >= mipW || y >= mipH ) {
		q4m_uploadMismatchCount++;
		return;
	}

	int copyW = width;
	int copyH = height;
	uint32_t bytesPerRow = 0u;
	uint32_t bytesPerImage = 0u;
	uint32_t totalBytes = 0u;
	const bool compressed = entry.blockDim > 1u;

	if ( compressed ) {
		const int blk = entry.blockDim;
		const int remW = mipW - x;
		const int remH = mipH - y;
		const int padW = ( ( remW + blk - 1 ) / blk ) * blk;
		const int padH = ( ( remH + blk - 1 ) / blk ) * blk;
		if ( x % blk != 0 || y % blk != 0 || pixelPitch != 0
				|| width > padW || height > padH
				|| ( width % blk != 0 && width != remW )
				|| ( height % blk != 0 && height != remH ) ) {
			q4m_uploadMismatchCount++;
			return;
		}
		copyW = Min( width, remW );
		copyH = Min( height, remH );
		const uint32_t blocksW = static_cast<uint32_t>( ( width + blk - 1 ) / blk );
		const uint32_t blocksH = static_cast<uint32_t>( ( height + blk - 1 ) / blk );
		bytesPerRow = blocksW * static_cast<uint32_t>( entry.bytesPerBlock );
		bytesPerImage = bytesPerRow * blocksH;
		totalBytes = bytesPerImage;
	} else {
		if ( width > mipW - x || height > mipH - y ) {
			q4m_uploadMismatchCount++;
			return;
		}
		bytesPerRow = static_cast<uint32_t>( width ) * static_cast<uint32_t>( entry.bytesPerBlock );
		bytesPerImage = bytesPerRow * static_cast<uint32_t>( height );
		totalBytes = bytesPerImage;
	}

	const void *uploadPtr = pic;
	std::vector<uint8_t> scratch;
	if ( !compressed && ( ( pixelPitch > 0 && pixelPitch != width ) || entry.format == FMT_RGB565 ) ) {
		scratch.resize( totalBytes );
		const size_t srcPitchBytes = static_cast<size_t>( pixelPitch > 0 ? pixelPitch : width ) *
			static_cast<size_t>( entry.bytesPerBlock );
		const uint8_t *srcBase = static_cast<const uint8_t *>( pic );
		for ( int row = 0; row < height; ++row ) {
			const uint8_t *srcRow = srcBase + static_cast<size_t>( row ) * srcPitchBytes;
			uint8_t *dstRow = scratch.data() + static_cast<size_t>( row ) * static_cast<size_t>( bytesPerRow );
			if ( entry.format == FMT_RGB565 ) {
				for ( int col = 0; col < width; ++col ) {
					dstRow[ col * 2 + 0 ] = srcRow[ col * 2 + 1 ];
					dstRow[ col * 2 + 1 ] = srcRow[ col * 2 + 0 ];
				}
			} else {
				std::memcpy( dstRow, srcRow, bytesPerRow );
			}
		}
		uploadPtr = scratch.data();
	}

	q4m_image_upload_t upload;
	std::memset( &upload, 0, sizeof( upload ) );
	upload.mip_level       = static_cast<uint32_t>( mipLevel );
	upload.x               = static_cast<uint32_t>( x );
	upload.y               = static_cast<uint32_t>( y );
	upload.z               = static_cast<uint32_t>( z );
	upload.width           = static_cast<uint32_t>( width );
	upload.height          = static_cast<uint32_t>( height );
	upload.copy_width      = static_cast<uint32_t>( copyW );
	upload.copy_height     = static_cast<uint32_t>( copyH );
	upload.bytes_per_row   = bytesPerRow;
	upload.bytes_per_image = bytesPerImage;
	upload.total_bytes     = totalBytes;
	upload.is_compressed   = compressed ? 1u : 0u;
	upload.data            = uploadPtr;

	bool ok = false;
	if ( entry.isDynamic && Q4M_CmdList_IsFrameOpen() ) {
		ok = Q4M_CmdList_TryHoistDynamicUpload( texnum, &upload );
		if ( !ok ) {
			q4m_uploadMismatchCount++;
		}
	} else {
		ok = Q4M_Backend_ImageUpload( texnum, &upload );
	}
	if ( ok ) {
		entry.sampleFlipY = false;
		entry.uploadedBytes += totalBytes;
		q4m_totalUploadedBytes += totalBytes;
	}
}

void idImage::SetTexParameters( void ) {
	if ( texnum == TEXTURE_NOT_LOADED || texnum == 0u || texnum >= Q4M_MAX_IMAGES || !q4m_imageTable[ texnum ].used ) {
		return;
	}
	q4mImageSlot_t &entry = q4m_imageTable[ texnum ];
	const bool isDepthFmt = ( entry.pixelFormat == Q4M_PIXFMT_DEPTH32F
		|| entry.pixelFormat == Q4M_PIXFMT_DEPTH32F_STENCIL8 );
	const q4m_sampler_desc_t next = isDepthFmt
		? Q4M_BuildSamplerDesc( TF_NEAREST, TR_CLAMP, false )
		: Q4M_BuildSamplerDesc( filter, repeat, entry.numLevels > 1 );
	if ( std::memcmp( &entry.sampler, &next, sizeof( next ) ) != 0 ) {
		entry.sampler = next;
		Q4M_Backend_ImageSetSampler( texnum, &next );
	}
}

void idImage::RefreshSamplerState( void ) {
	if ( IsLoaded() ) {
		SetTexParameters();
	}
}

void idImage::Resize( int width, int height ) {
	if ( opts.width == width && opts.height == height ) {
		return;
	}
	opts.width = width;
	opts.height = height;
	AllocImage();
}

void idImage::RespecifyColorCopyTarget( int width, int height ) {
	if ( width <= 0 || height <= 0 ) {
		return;
	}
	opts.width = width;
	opts.height = height;
	opts.format = FMT_RGBA8;
	opts.numLevels = 1;
	AllocImage();
}

bool Q4M_Image_EnsureCopyTarget( idImage *image, int width, int height, q4m_pixfmt_t srcFmt, bool isCube, bool copyDepth ) {
	if ( image == NULL || width <= 0 || height <= 0 ) {
		return false;
	}
	const int dstH = isCube ? width : height;
	if ( srcFmt == Q4M_PIXFMT_UNKNOWN ) {
		srcFmt = copyDepth ? Q4M_PIXFMT_DEPTH32F_STENCIL8 : Q4M_PIXFMT_RGBA8;
	}
	if ( image->IsLoaded() ) {
		const unsigned int h = image->GetDeviceHandle();
		if ( h > 0u && h < Q4M_MAX_IMAGES && q4m_imageTable[ h ].used ) {
			const q4mImageSlot_t &e = q4m_imageTable[ h ];
			const bool typeOk = isCube ? ( e.type == TT_CUBIC ) : ( e.type == TT_2D );
			if ( typeOk && e.width == width && e.height == dstH && e.numLevels == 1
					&& e.pixelFormat == srcFmt && e.isDynamic ) {
				return true;
			}
		}
	}
	idImageOpts copyOpts = image->GetOpts();
	copyOpts.textureType = isCube ? TT_CUBIC : TT_2D;
	copyOpts.width = width;
	copyOpts.height = dstH;
	copyOpts.depth = 1;
	copyOpts.numLevels = 1;
	copyOpts.numMSAASamples = 1;
	if ( copyDepth ) {
		copyOpts.format = ( srcFmt == Q4M_PIXFMT_DEPTH32F ) ? FMT_DEPTH : FMT_DEPTH_STENCIL;
	} else {
		copyOpts.format = ( srcFmt == Q4M_PIXFMT_RGBA16F ) ? FMT_RGBA16F : FMT_RGBA8;
	}
	q4m_overrideAllocPixFmt = srcFmt;
	q4m_overrideAllocDynamic = true;
	image->AllocImage( copyOpts, copyDepth ? TF_NEAREST : image->GetFilter(), copyDepth ? TR_CLAMP : image->GetRepeat() );
	q4m_overrideAllocPixFmt = Q4M_PIXFMT_UNKNOWN;
	q4m_overrideAllocDynamic = false;
	return image->IsLoaded();
}

bool idImage::ReadPixelsRGBA8( idList<byte> &pixels ) {
	pixels.Clear();
	if ( !IsLoaded() || opts.textureType != TT_2D
			|| ( opts.format != FMT_RGBA8 && opts.format != FMT_RGBA16F )
			|| opts.numMSAASamples > 1 || opts.width < 1 || opts.height < 1
			|| opts.width > 8192 || opts.height > 8192 ) {
		return false;
	}
	if ( !Q4M_Image_IsAllocated( texnum ) ) {
		return false;
	}
	const int w = opts.width;
	const int h = opts.height;
	pixels.SetNum( w * h * 4 );
	const bool flipY = q4m_imageTable[ texnum ].sampleFlipY;
	if ( !Q4M_Backend_ImageReadPixelsRGBA8( texnum, w, h, flipY, pixels.Ptr() ) ) {
		pixels.Clear();
		return false;
	}
	return true;
}

bool idImage::ReadLevelBytes( int level, idList<byte> &bytes, bool decodeRGBA8 ) {
	bytes.Clear();
	if ( !IsLoaded() || ( opts.textureType != TT_3D && opts.textureType != TT_2D_ARRAY )
			|| level < 0 || level >= opts.numLevels || decodeRGBA8 ) {
		return false;
	}
	if ( !Q4M_Image_IsAllocated( texnum ) ) {
		return false;
	}
	const q4mImageSlot_t &entry = q4m_imageTable[ texnum ];
	const int w = Max( 1, entry.width >> level );
	const int h = Max( 1, entry.height >> level );
	const int slices = R_ImageLevelDepth( entry.type, entry.depth, level );
	const int blk = entry.blockDim > 0u ? entry.blockDim : 1;
	const int64 blocksW = static_cast<int64>( ( w + blk - 1 ) / blk );
	const int64 blocksH = static_cast<int64>( ( h + blk - 1 ) / blk );
	const int64 levelBytes = blocksW * blocksH * static_cast<int64>( entry.bytesPerBlock ) * static_cast<int64>( slices );
	if ( levelBytes <= 0 || levelBytes > 0x7fffffff ) {
		return false;
	}
	bytes.SetNum( static_cast<int>( levelBytes ) );
	if ( !Q4M_Backend_ImageReadLevelBytes( texnum, level, slices, w, h,
			static_cast<size_t>( levelBytes ), bytes.Ptr() ) ) {
		bytes.Clear();
		return false;
	}
	return true;
}

#endif /* OPENQ4_RENDERER_MTL_MODULE */
