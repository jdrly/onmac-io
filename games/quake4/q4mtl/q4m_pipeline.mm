// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#ifdef OPENQ4_RENDERER_MTL_MODULE

#include <unordered_map>

#include "q4m_metal.h"

#include <CommonCrypto/CommonDigest.h>
#include <dlfcn.h>
#include <libgen.h>
#include <limits.h>
#include <mach-o/dyld.h>

struct q4mPipelineGlobalCache_t {
	os_unfair_lock                                        lock;
	uint64_t                                              deviceRegistryID;
	__strong id<MTLLibrary>                               library;
	__strong NSString                                    *metallibPath;
	__strong NSMutableDictionary<NSString *, id<MTLFunction>> *fnCache;
	std::unordered_map<uint64_t, __strong id<MTLRenderPipelineState>> psoCache;
	std::unordered_map<uint32_t, __strong id<MTLDepthStencilState>>   dssCache;
	__strong id<MTLBinaryArchive>                         binArchive;
	uint32_t                                              binArchiveSamples;
	BOOL                                                  binArchiveLoaded;
	BOOL                                                  binArchiveDirty;
	__strong NSString                                    *binArchivePath;
	__strong NSString                                    *binArchiveMetaPath;
	__strong NSString                                    *binArchiveMetaContent;
};

static q4mPipelineGlobalCache_t s_pipeCache = {
	OS_UNFAIR_LOCK_INIT,
	0u,
	nil,
	nil,
	nil,
	{},
	{},
	nil,
	0u,
	NO,
	NO,
	nil,
	nil,
	nil
};

static void q4m_pipe_reset_for_device_locked( uint64_t regID ) {
	s_pipeCache.library = nil;
	s_pipeCache.metallibPath = nil;
	[s_pipeCache.fnCache removeAllObjects];
	s_pipeCache.fnCache = [NSMutableDictionary new];
	s_pipeCache.psoCache.clear();
	s_pipeCache.dssCache.clear();
	s_pipeCache.binArchive = nil;
	s_pipeCache.binArchiveSamples = 0u;
	s_pipeCache.binArchiveLoaded = NO;
	s_pipeCache.binArchiveDirty = NO;
	s_pipeCache.binArchivePath = nil;
	s_pipeCache.binArchiveMetaPath = nil;
	s_pipeCache.binArchiveMetaContent = nil;
	s_pipeCache.deviceRegistryID = regID;
}

static BOOL q4m_binarchive_env_enabled( void ) {
	const char *env = getenv( "Q4M_BINARY_ARCHIVE" );
	if ( env && *env && strcmp( env, "0" ) == 0 ) {
		return NO;
	}
	// macOS Metal shader validation (MTLGPUDebugDevice) expects instrumented
	// AIRNT validation scripts and crashes in -[_MTLBinaryArchive
	// getScriptsWithAIRNTObject:] if it opens a non-validation archive. Skip
	// binary archive persistence whenever shader validation is active so debug
	// runs neither crash on production caches nor poison them.
	const char *shaderVal = getenv( "MTL_SHADER_VALIDATION" );
	if ( shaderVal && *shaderVal && strcmp( shaderVal, "0" ) != 0 ) {
		return NO;
	}
	return YES;
}

static NSString *q4m_binarchive_bundle_id( void ) {
	NSString *bid = [[NSBundle mainBundle] bundleIdentifier];
	if ( bid && bid.length > 0u && bid.length <= 128u &&
	     ![bid isEqualToString:@"."] && ![bid isEqualToString:@".."] &&
	     ![bid containsString:@".."] ) {
		BOOL ok = YES;
		for ( NSUInteger i = 0u; i < bid.length; ++i ) {
			const unichar ch = [bid characterAtIndex:i];
			const BOOL valid =
				( ch >= 'A' && ch <= 'Z' ) ||
				( ch >= 'a' && ch <= 'z' ) ||
				( ch >= '0' && ch <= '9' ) ||
				ch == '.' || ch == '_' || ch == '-';
			if ( !valid ) {
				ok = NO;
				break;
			}
		}
		if ( ok ) {
			return bid;
		}
	}
	return @"cz.jandrly.quake4native";
}

static NSString *q4m_binarchive_cache_dir( void ) {
	const char *home = getenv( "HOME" );
	NSString *homeStr = ( home && *home ) ? [NSString stringWithUTF8String:home] : NSHomeDirectory();
	if ( !homeStr || homeStr.length == 0u || ![homeStr hasPrefix:@"/"] ) {
		return nil;
	}
	if ( [[homeStr pathComponents] containsObject:@".."] ) {
		return nil;
	}
	NSString *stdHome = [homeStr stringByStandardizingPath];
	if ( !stdHome || ![stdHome hasPrefix:@"/"] ) {
		return nil;
	}
	NSString *caches = [stdHome stringByAppendingPathComponent:@"Library/Caches"];
	return [caches stringByAppendingPathComponent:q4m_binarchive_bundle_id()];
}

static NSString *q4m_sha256_file( NSString *path ) {
	if ( !path || path.length == 0u ) {
		return nil;
	}
	NSData *data = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil];
	if ( !data || data.length == 0u || data.length > UINT32_MAX ) {
		return nil;
	}
	unsigned char digest[ CC_SHA256_DIGEST_LENGTH ];
	CC_SHA256( data.bytes, (CC_LONG)data.length, digest );
	char hex[ CC_SHA256_DIGEST_LENGTH * 2 + 1 ];
	for ( int i = 0; i < CC_SHA256_DIGEST_LENGTH; ++i ) {
		snprintf( hex + i * 2, 3u, "%02x", digest[ i ] );
	}
	hex[ CC_SHA256_DIGEST_LENGTH * 2 ] = '\0';
	return [NSString stringWithUTF8String:hex];
}

static NSString *q4m_current_binary_sha256( void ) {
	Dl_info info;
	if ( dladdr( reinterpret_cast<const void *>( &q4m_current_binary_sha256 ), &info ) != 0 &&
	     info.dli_fname != NULL && info.dli_fname[ 0 ] != '\0' ) {
		NSString *modPath = [NSString stringWithUTF8String:info.dli_fname];
		NSString *hash = q4m_sha256_file( modPath );
		if ( hash ) {
			return hash;
		}
	}
	char exeRaw[ PATH_MAX ] = {};
	uint32_t exeSize = (uint32_t)sizeof( exeRaw );
	if ( _NSGetExecutablePath( exeRaw, &exeSize ) == 0 ) {
		char exeReal[ PATH_MAX ] = {};
		const char *exeUse = realpath( exeRaw, exeReal ) ? exeReal : exeRaw;
		NSString *hash = q4m_sha256_file( [NSString stringWithUTF8String:exeUse] );
		if ( hash ) {
			return hash;
		}
	}
	return @"unknown";
}

static id<MTLBinaryArchive> q4m_binarchive_prepare( id<MTLDevice> dev, uint32_t samples, BOOL *outWasLoaded ) {
	if ( outWasLoaded ) {
		*outWasLoaded = NO;
	}
	if ( !dev || !q4m_binarchive_env_enabled() ) {
		return nil;
	}

	NSString *metallibPath = nil;
	os_unfair_lock_lock( &s_pipeCache.lock );
	if ( s_pipeCache.binArchive && s_pipeCache.deviceRegistryID == dev.registryID &&
	     s_pipeCache.binArchiveSamples == samples ) {
		id<MTLBinaryArchive> existing = s_pipeCache.binArchive;
		const BOOL loaded = s_pipeCache.binArchiveLoaded;
		os_unfair_lock_unlock( &s_pipeCache.lock );
		if ( outWasLoaded ) {
			*outWasLoaded = loaded;
		}
		return existing;
	}
	if ( s_pipeCache.deviceRegistryID == dev.registryID ) {
		metallibPath = s_pipeCache.metallibPath;
	}
	os_unfair_lock_unlock( &s_pipeCache.lock );

	NSString *cacheDir = q4m_binarchive_cache_dir();
	NSString *libHash = q4m_sha256_file( metallibPath );
	if ( !cacheDir || !libHash ) {
		return nil;
	}

	NSFileManager *fm = [NSFileManager defaultManager];
	NSError *dirErr = nil;
	if ( ![fm createDirectoryAtPath:cacheDir withIntermediateDirectories:YES attributes:nil error:&dirErr] ) {
		Q4M_LogWarning( "q4m: binary archive cache dir unavailable (%s): %s",
			cacheDir.UTF8String, dirErr ? dirErr.localizedDescription.UTF8String : "nil" );
		return nil;
	}
	BOOL isDir = NO;
	if ( ![fm fileExistsAtPath:cacheDir isDirectory:&isDir] || !isDir ) {
		return nil;
	}

	NSString *arcPath = [cacheDir stringByAppendingPathComponent:
		[NSString stringWithFormat:@"pso-s%u.binarchive", (unsigned)samples]];
	NSString *metaPath = [cacheDir stringByAppendingPathComponent:
		[NSString stringWithFormat:@"pso-s%u.meta", (unsigned)samples]];

	NSString *devName = dev.name ? dev.name : @"unknown";
	NSString *osVer = [[NSProcessInfo processInfo] operatingSystemVersionString];
	NSString *binHash = q4m_current_binary_sha256();
	NSString *expectedMeta = [NSString stringWithFormat:@"v1\n%@\n%@\n%@\n%@\n%u\n",
		devName, osVer ? osVer : @"", libHash, binHash, (unsigned)samples];

	NSString *storedMeta = [NSString stringWithContentsOfFile:metaPath encoding:NSUTF8StringEncoding error:nil];
	NSDictionary *arcAttrs = [fm attributesOfItemAtPath:arcPath error:nil];
	const BOOL arcIsRegular = ( arcAttrs && [arcAttrs[ NSFileType ] isEqualToString:NSFileTypeRegular] ) ? YES : NO;

	id<MTLBinaryArchive> archive = nil;
	BOOL loaded = NO;

	if ( storedMeta && [storedMeta isEqualToString:expectedMeta] && arcIsRegular && [fm isReadableFileAtPath:arcPath] ) {
		MTLBinaryArchiveDescriptor *bdesc = [MTLBinaryArchiveDescriptor new];
		bdesc.url = [NSURL fileURLWithPath:arcPath];
		NSError *loadErr = nil;
		archive = [dev newBinaryArchiveWithDescriptor:bdesc error:&loadErr];
		if ( archive ) {
			loaded = YES;
		} else {
			Q4M_LogWarning( "q4m: binary archive invalid at %s (%s); rebuilding",
				arcPath.UTF8String, loadErr ? loadErr.localizedDescription.UTF8String : "nil" );
			[fm removeItemAtPath:arcPath error:nil];
			[fm removeItemAtPath:metaPath error:nil];
		}
	} else if ( [fm fileExistsAtPath:arcPath] || [fm fileExistsAtPath:metaPath] ) {
		[fm removeItemAtPath:arcPath error:nil];
		[fm removeItemAtPath:metaPath error:nil];
	}

	if ( !archive ) {
		MTLBinaryArchiveDescriptor *emptyDesc = [MTLBinaryArchiveDescriptor new];
		emptyDesc.url = nil;
		NSError *newErr = nil;
		archive = [dev newBinaryArchiveWithDescriptor:emptyDesc error:&newErr];
		if ( !archive ) {
			Q4M_LogWarning( "q4m: binary archive unavailable: %s",
				newErr ? newErr.localizedDescription.UTF8String : "nil" );
			return nil;
		}
	}

	os_unfair_lock_lock( &s_pipeCache.lock );
	if ( s_pipeCache.deviceRegistryID == dev.registryID ) {
		s_pipeCache.binArchive = archive;
		s_pipeCache.binArchiveSamples = samples;
		s_pipeCache.binArchiveLoaded = loaded;
		s_pipeCache.binArchiveDirty = NO;
		s_pipeCache.binArchivePath = arcPath;
		s_pipeCache.binArchiveMetaPath = metaPath;
		s_pipeCache.binArchiveMetaContent = expectedMeta;
	}
	os_unfair_lock_unlock( &s_pipeCache.lock );

	if ( outWasLoaded ) {
		*outWasLoaded = loaded;
	}
	return archive;
}

static BOOL q4m_binarchive_save( void ) {
	os_unfair_lock_lock( &s_pipeCache.lock );
	id<MTLBinaryArchive> archive = s_pipeCache.binArchive;
	const BOOL dirty = s_pipeCache.binArchiveDirty;
	NSString *arcPath = s_pipeCache.binArchivePath;
	NSString *metaPath = s_pipeCache.binArchiveMetaPath;
	NSString *metaContent = s_pipeCache.binArchiveMetaContent;
	os_unfair_lock_unlock( &s_pipeCache.lock );

	if ( !archive || !dirty || !arcPath || !metaPath || !metaContent ) {
		return NO;
	}

	NSFileManager *fm = [NSFileManager defaultManager];
	NSString *tmpPath = [NSString stringWithFormat:@"%@.tmp.%d", arcPath, (int)getpid()];
	[fm removeItemAtPath:tmpPath error:nil];
	NSURL *tmpUrl = [NSURL fileURLWithPath:tmpPath];
	NSError *serErr = nil;
	if ( ![archive serializeToURL:tmpUrl error:&serErr] ) {
		[fm removeItemAtPath:tmpPath error:nil];
		Q4M_LogWarning( "q4m: binary archive serialize failed: %s",
			serErr ? serErr.localizedDescription.UTF8String : "nil" );
		return NO;
	}

	if ( rename( tmpPath.fileSystemRepresentation, arcPath.fileSystemRepresentation ) != 0 ) {
		[fm removeItemAtPath:tmpPath error:nil];
		return NO;
	}

	NSError *metaErr = nil;
	if ( ![metaContent writeToFile:metaPath atomically:YES encoding:NSUTF8StringEncoding error:&metaErr] ) {
		[fm removeItemAtPath:arcPath error:nil];
		Q4M_LogWarning( "q4m: binary archive meta write failed: %s",
			metaErr ? metaErr.localizedDescription.UTF8String : "nil" );
		return NO;
	}

	os_unfair_lock_lock( &s_pipeCache.lock );
	if ( s_pipeCache.binArchive == archive ) {
		s_pipeCache.binArchiveDirty = NO;
		s_pipeCache.binArchiveLoaded = YES;
	}
	os_unfair_lock_unlock( &s_pipeCache.lock );
	return YES;
}

static id<MTLLibrary> q4m_load_metallib_from_path( id<MTLDevice> dev, const char *path ) {
	if ( !dev || !path || !*path ) {
		return nil;
	}
	if ( access( path, R_OK ) != 0 ) {
		return nil;
	}
	NSError *err = nil;
	NSURL *url = [NSURL fileURLWithPath:[NSString stringWithUTF8String:path]];
	id<MTLLibrary> lib = [dev newLibraryWithURL:url error:&err];
	if ( lib ) {
		return lib;
	}
	NSData *raw = [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:path]];
	if ( !raw || raw.length < 4u ) {
		return nil;
	}
	if ( memcmp( raw.bytes, "MTLB", 4u ) != 0 ) {
		return nil;
	}
	dispatch_data_t dd = dispatch_data_create( raw.bytes, raw.length,
		dispatch_get_main_queue(), DISPATCH_DATA_DESTRUCTOR_DEFAULT );
	if ( !dd ) {
		return nil;
	}
	err = nil;
	return [dev newLibraryWithData:dd error:&err];
}

static void q4m_append_tried( char *buf, size_t cap, const char *path ) {
	if ( !buf || cap == 0u || !path || !*path ) {
		return;
	}
	const size_t cur = strlen( buf );
	if ( cur + 4u >= cap ) {
		return;
	}
	snprintf( buf + cur, cap - cur, "%s%s", cur > 0u ? ", " : "", path );
}

static id<MTLLibrary> q4m_load_metallib_locked( id<MTLDevice> dev, char *outReason, int reasonLength ) {
	if ( s_pipeCache.library && s_pipeCache.deviceRegistryID == dev.registryID ) {
		return s_pipeCache.library;
	}
	if ( s_pipeCache.deviceRegistryID != dev.registryID ) {
		q4m_pipe_reset_for_device_locked( dev.registryID );
	}

	char tried[ 2048 ] = {};
	char loadedPath[ PATH_MAX ] = {};
	id<MTLLibrary> lib = nil;

	const char *envPath = getenv( "Q4M_METALLIB" );
	if ( envPath && *envPath ) {
		q4m_append_tried( tried, sizeof( tried ), envPath );
		lib = q4m_load_metallib_from_path( dev, envPath );
		if ( lib ) {
			snprintf( loadedPath, sizeof( loadedPath ), "%s", envPath );
		}
	}

	Dl_info dli;
	if ( !lib && dladdr( reinterpret_cast<const void *>( &q4m_load_metallib_locked ), &dli ) != 0
			&& dli.dli_fname != NULL ) {
		char modCopy[ PATH_MAX ];
		snprintf( modCopy, sizeof( modCopy ), "%s", dli.dli_fname );
		const char *modDir = dirname( modCopy );
		char cand[ PATH_MAX ];

		snprintf( cand, sizeof( cand ), "%s/q4mtl.metallib", modDir );
		q4m_append_tried( tried, sizeof( tried ), cand );
		lib = q4m_load_metallib_from_path( dev, cand );
		if ( lib ) {
			snprintf( loadedPath, sizeof( loadedPath ), "%s", cand );
		}

		if ( !lib ) {
			snprintf( cand, sizeof( cand ), "%s/../Resources/q4mtl.metallib", modDir );
			q4m_append_tried( tried, sizeof( tried ), cand );
			lib = q4m_load_metallib_from_path( dev, cand );
			if ( lib ) {
				snprintf( loadedPath, sizeof( loadedPath ), "%s", cand );
			}
		}
		if ( !lib ) {
			snprintf( cand, sizeof( cand ), "%s/shaders/q4mtl.metallib", modDir );
			q4m_append_tried( tried, sizeof( tried ), cand );
			lib = q4m_load_metallib_from_path( dev, cand );
			if ( lib ) {
				snprintf( loadedPath, sizeof( loadedPath ), "%s", cand );
			}
		}
	}

	if ( !lib ) {
		NSString *resPath = [[NSBundle mainBundle] pathForResource:@"q4mtl" ofType:@"metallib"];
		if ( resPath && resPath.length > 0 ) {
			q4m_append_tried( tried, sizeof( tried ), resPath.UTF8String );
			lib = q4m_load_metallib_from_path( dev, resPath.UTF8String );
			if ( lib ) {
				snprintf( loadedPath, sizeof( loadedPath ), "%s", resPath.UTF8String );
			}
		}
	}

	if ( !lib ) {
		char exeRaw[ PATH_MAX ] = {};
		uint32_t exeSize = (uint32_t)sizeof( exeRaw );
		if ( _NSGetExecutablePath( exeRaw, &exeSize ) == 0 ) {
			char exeReal[ PATH_MAX ] = {};
			const char *exeUse = realpath( exeRaw, exeReal ) ? exeReal : exeRaw;
			char exeCopy[ PATH_MAX ];
			snprintf( exeCopy, sizeof( exeCopy ), "%s", exeUse );
			const char *exeDir = dirname( exeCopy );
			char cand[ PATH_MAX ];

			snprintf( cand, sizeof( cand ), "%s/q4mtl.metallib", exeDir );
			q4m_append_tried( tried, sizeof( tried ), cand );
			lib = q4m_load_metallib_from_path( dev, cand );
			if ( lib ) {
				snprintf( loadedPath, sizeof( loadedPath ), "%s", cand );
			}

			if ( !lib ) {
				snprintf( cand, sizeof( cand ), "%s/../Resources/q4mtl.metallib", exeDir );
				q4m_append_tried( tried, sizeof( tried ), cand );
				lib = q4m_load_metallib_from_path( dev, cand );
				if ( lib ) {
					snprintf( loadedPath, sizeof( loadedPath ), "%s", cand );
				}
			}
		}
	}

	if ( !lib ) {
		if ( outReason != NULL && reasonLength > 0 ) {
			snprintf( outReason, static_cast<size_t>( reasonLength ),
				"q4m: failed to load prebuilt q4mtl.metallib (tried: %s)", tried );
		}
		return nil;
	}

	s_pipeCache.library = lib;
	s_pipeCache.metallibPath = loadedPath[ 0 ] ? [NSString stringWithUTF8String:loadedPath] : nil;
	return lib;
}

static MTLFunctionConstantValues *q4m_make_fcs( q4m_pso_key_t key ) {
	MTLFunctionConstantValues *fcs = [MTLFunctionConstantValues new];
	int  at  = (int)key.alphaTest;
	int  vc  = (int)key.vertexColor;
	int  tg  = (int)key.texgen;
	bool cb  = key.cube != 0u;
	bool amb = key.ambientLight != 0u;
	bool par = key.parallax != 0u;
	bool lo  = key.lowerOrigin != 0u;
	int  hz  = (int)key.haze;
	bool tgm = key.tileGamma != 0u;

	[fcs setConstantValue:&at  type:MTLDataTypeInt  atIndex:Q4M_FC_ALPHATEST];
	[fcs setConstantValue:&vc  type:MTLDataTypeInt  atIndex:Q4M_FC_VERTEXCOLOR];
	[fcs setConstantValue:&tg  type:MTLDataTypeInt  atIndex:Q4M_FC_TEXGEN];
	[fcs setConstantValue:&cb  type:MTLDataTypeBool atIndex:Q4M_FC_CUBE];
	[fcs setConstantValue:&amb type:MTLDataTypeBool atIndex:Q4M_FC_AMBIENTLIGHT];
	[fcs setConstantValue:&par type:MTLDataTypeBool atIndex:Q4M_FC_PARALLAX];
	[fcs setConstantValue:&lo  type:MTLDataTypeBool atIndex:Q4M_FC_LOWERORIGIN];
	[fcs setConstantValue:&hz  type:MTLDataTypeInt  atIndex:Q4M_FC_HAZE];
	[fcs setConstantValue:&tgm type:MTLDataTypeBool atIndex:Q4M_FC_TILEGAMMA];
	return fcs;
}

static id<MTLFunction> q4m_get_fn_locked( const char *name, uint32_t fcMask, q4m_pso_key_t key ) {
	if ( !name || !s_pipeCache.library ) {
		return nil;
	}
	NSString *cacheKey = fcMask != 0u
		? [NSString stringWithFormat:@"%s:%u:%u:%u:%u:%u:%u:%u:%u:%u",
			name,
			(unsigned)key.alphaTest, (unsigned)key.vertexColor, (unsigned)key.texgen,
			(unsigned)key.cube, (unsigned)key.ambientLight, (unsigned)key.parallax,
			(unsigned)key.lowerOrigin, (unsigned)key.haze, (unsigned)key.tileGamma]
		: [NSString stringWithUTF8String:name];

	id<MTLFunction> cached = s_pipeCache.fnCache[ cacheKey ];
	if ( cached ) {
		return cached;
	}
	NSError *err = nil;
	id<MTLFunction> fn = nil;
	if ( fcMask != 0u ) {
		MTLFunctionConstantValues *fcs = q4m_make_fcs( key );
		fn = [s_pipeCache.library newFunctionWithName:[NSString stringWithUTF8String:name]
		                               constantValues:fcs
		                                        error:&err];
	} else {
		fn = [s_pipeCache.library newFunctionWithName:[NSString stringWithUTF8String:name]];
	}
	if ( fn ) {
		s_pipeCache.fnCache[ cacheKey ] = fn;
	}
	return fn;
}

static void q4m_set_attr( MTLVertexDescriptor *vd, NSUInteger idx, MTLVertexFormat fmt,
                          NSUInteger offset, NSUInteger buf ) {
	vd.attributes[ idx ].format = fmt;
	vd.attributes[ idx ].offset = offset;
	vd.attributes[ idx ].bufferIndex = buf;
}

static void q4m_set_layout( MTLVertexDescriptor *vd, NSUInteger buf, NSUInteger stride ) {
	vd.layouts[ buf ].stride = stride;
	vd.layouts[ buf ].stepFunction = MTLVertexStepFunctionPerVertex;
	vd.layouts[ buf ].stepRate = 1u;
}

static MTLVertexDescriptor *q4m_make_vertex_desc( q4m_layout_t layout ) {
	if ( layout == Q4M_LAYOUT_NONE ) {
		return nil;
	}
	MTLVertexDescriptor *vd = [MTLVertexDescriptor vertexDescriptor];
	switch ( layout ) {
		case Q4M_LAYOUT_DRAWVERT:
			q4m_set_attr( vd, Q4M_ATTR_POSITION, MTLVertexFormatFloat3, Q4M_DRAWVERT_OFF_XYZ, Q4M_VBUF_DRAWVERT );
			q4m_set_attr( vd, Q4M_ATTR_COLOR,    MTLVertexFormatUChar4Normalized, Q4M_DRAWVERT_OFF_COLOR, Q4M_VBUF_DRAWVERT );
			q4m_set_attr( vd, Q4M_ATTR_NORMAL,   MTLVertexFormatFloat3, Q4M_DRAWVERT_OFF_NORMAL, Q4M_VBUF_DRAWVERT );
			q4m_set_attr( vd, Q4M_ATTR_TANGENT0, MTLVertexFormatFloat3, Q4M_DRAWVERT_OFF_TANGENT0, Q4M_VBUF_DRAWVERT );
			q4m_set_attr( vd, Q4M_ATTR_TANGENT1, MTLVertexFormatFloat3, Q4M_DRAWVERT_OFF_TANGENT1, Q4M_VBUF_DRAWVERT );
			q4m_set_attr( vd, Q4M_ATTR_TEXCOORD, MTLVertexFormatFloat2, Q4M_DRAWVERT_OFF_ST, Q4M_VBUF_DRAWVERT );
			q4m_set_layout( vd, Q4M_VBUF_DRAWVERT, Q4M_DRAWVERT_STRIDE );
			break;
		case Q4M_LAYOUT_DRAWVERT_GUI_COLOR:
			q4m_set_attr( vd, Q4M_ATTR_POSITION, MTLVertexFormatFloat3, Q4M_DRAWVERT_OFF_XYZ, Q4M_VBUF_DRAWVERT );
			q4m_set_attr( vd, Q4M_ATTR_COLOR,    MTLVertexFormatUChar4Normalized, 0u, Q4M_VBUF_AUX );
			q4m_set_attr( vd, Q4M_ATTR_TEXCOORD, MTLVertexFormatFloat2, Q4M_DRAWVERT_OFF_ST, Q4M_VBUF_DRAWVERT );
			q4m_set_layout( vd, Q4M_VBUF_DRAWVERT, Q4M_DRAWVERT_STRIDE );
			q4m_set_layout( vd, Q4M_VBUF_AUX, 4u );
			break;
		case Q4M_LAYOUT_DRAWVERT_SKYDIR:
			q4m_set_attr( vd, Q4M_ATTR_POSITION, MTLVertexFormatFloat3, Q4M_DRAWVERT_OFF_XYZ, Q4M_VBUF_DRAWVERT );
			q4m_set_attr( vd, Q4M_ATTR_COLOR,    MTLVertexFormatUChar4Normalized, Q4M_DRAWVERT_OFF_COLOR, Q4M_VBUF_DRAWVERT );
			q4m_set_attr( vd, Q4M_ATTR_NORMAL,   MTLVertexFormatFloat3, 0u, Q4M_VBUF_AUX );
			q4m_set_attr( vd, Q4M_ATTR_TEXCOORD, MTLVertexFormatFloat2, Q4M_DRAWVERT_OFF_ST, Q4M_VBUF_DRAWVERT );
			q4m_set_layout( vd, Q4M_VBUF_DRAWVERT, Q4M_DRAWVERT_STRIDE );
			q4m_set_layout( vd, Q4M_VBUF_AUX, 12u );
			break;
		case Q4M_LAYOUT_SHADOW:
			q4m_set_attr( vd, Q4M_ATTR_POSITION, MTLVertexFormatFloat4, 0u, Q4M_VBUF_DRAWVERT );
			q4m_set_layout( vd, Q4M_VBUF_DRAWVERT, Q4M_SHADOWVERT_STRIDE );
			break;
		case Q4M_LAYOUT_DEBUG:
			q4m_set_attr( vd, Q4M_ATTR_POSITION, MTLVertexFormatFloat4, Q4M_DEBUGVERT_OFF_POS, Q4M_VBUF_DRAWVERT );
			q4m_set_attr( vd, Q4M_ATTR_COLOR,    MTLVertexFormatFloat4, Q4M_DEBUGVERT_OFF_COLOR, Q4M_VBUF_DRAWVERT );
			q4m_set_attr( vd, Q4M_ATTR_TEXCOORD, MTLVertexFormatFloat2, Q4M_DEBUGVERT_OFF_ST, Q4M_VBUF_DRAWVERT );
			q4m_set_layout( vd, Q4M_VBUF_DRAWVERT, Q4M_DEBUGVERT_STRIDE );
			break;
		default:
			return nil;
	}
	return vd;
}

static void q4m_configure_blend( MTLRenderPipelineColorAttachmentDescriptor *att, q4m_blend_t blend ) {
	switch ( blend ) {
		case Q4M_BLEND_OPAQUE:
			att.blendingEnabled = NO;
			break;
		case Q4M_BLEND_ALPHA:
			att.blendingEnabled = YES;
			att.sourceRGBBlendFactor = MTLBlendFactorSourceAlpha;
			att.destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
			att.sourceAlphaBlendFactor = MTLBlendFactorSourceAlpha;
			att.destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
			break;
		case Q4M_BLEND_ADD:
			att.blendingEnabled = YES;
			att.sourceRGBBlendFactor = MTLBlendFactorOne;
			att.destinationRGBBlendFactor = MTLBlendFactorOne;
			att.sourceAlphaBlendFactor = MTLBlendFactorOne;
			att.destinationAlphaBlendFactor = MTLBlendFactorOne;
			break;
		case Q4M_BLEND_FILTER:
			att.blendingEnabled = YES;
			att.sourceRGBBlendFactor = MTLBlendFactorDestinationColor;
			att.destinationRGBBlendFactor = MTLBlendFactorZero;
			att.sourceAlphaBlendFactor = MTLBlendFactorDestinationColor;
			att.destinationAlphaBlendFactor = MTLBlendFactorZero;
			break;
		case Q4M_BLEND_MUL2X:
			att.blendingEnabled = YES;
			att.sourceRGBBlendFactor = MTLBlendFactorDestinationColor;
			att.destinationRGBBlendFactor = MTLBlendFactorSourceColor;
			att.sourceAlphaBlendFactor = MTLBlendFactorDestinationColor;
			att.destinationAlphaBlendFactor = MTLBlendFactorSourceColor;
			break;
		case Q4M_BLEND_SRC_ALPHA_ADD:
			att.blendingEnabled = YES;
			att.sourceRGBBlendFactor = MTLBlendFactorSourceAlpha;
			att.destinationRGBBlendFactor = MTLBlendFactorOne;
			att.sourceAlphaBlendFactor = MTLBlendFactorSourceAlpha;
			att.destinationAlphaBlendFactor = MTLBlendFactorOne;
			break;
		case Q4M_BLEND_PREMUL:
			att.blendingEnabled = YES;
			att.sourceRGBBlendFactor = MTLBlendFactorOne;
			att.destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
			att.sourceAlphaBlendFactor = MTLBlendFactorOne;
			att.destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
			break;
		case Q4M_BLEND_ZERO_SRC_ALPHA:
			att.blendingEnabled = YES;
			att.sourceRGBBlendFactor = MTLBlendFactorZero;
			att.destinationRGBBlendFactor = MTLBlendFactorSourceAlpha;
			att.sourceAlphaBlendFactor = MTLBlendFactorZero;
			att.destinationAlphaBlendFactor = MTLBlendFactorSourceAlpha;
			break;
		case Q4M_BLEND_ALPHA_COVERAGE:
			att.blendingEnabled = YES;
			att.sourceRGBBlendFactor = MTLBlendFactorSourceAlpha;
			att.destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
			att.sourceAlphaBlendFactor = MTLBlendFactorOne;
			att.destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
			break;
		case Q4M_BLEND_ONE_MINUS_DST_COLOR_ONE:
			att.blendingEnabled = YES;
			att.sourceRGBBlendFactor = MTLBlendFactorOneMinusDestinationColor;
			att.destinationRGBBlendFactor = MTLBlendFactorOne;
			att.sourceAlphaBlendFactor = MTLBlendFactorOneMinusDestinationColor;
			att.destinationAlphaBlendFactor = MTLBlendFactorOne;
			break;
		case Q4M_BLEND_DST_COLOR_ONE:
			att.blendingEnabled = YES;
			att.sourceRGBBlendFactor = MTLBlendFactorDestinationColor;
			att.destinationRGBBlendFactor = MTLBlendFactorOne;
			att.sourceAlphaBlendFactor = MTLBlendFactorDestinationColor;
			att.destinationAlphaBlendFactor = MTLBlendFactorOne;
			break;
		case Q4M_BLEND_ZERO_ONE_MINUS_SRC_COLOR:
			att.blendingEnabled = YES;
			att.sourceRGBBlendFactor = MTLBlendFactorZero;
			att.destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceColor;
			att.sourceAlphaBlendFactor = MTLBlendFactorZero;
			att.destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceColor;
			break;
		case Q4M_BLEND_DST_ALPHA_ONE:
			att.blendingEnabled = YES;
			att.sourceRGBBlendFactor = MTLBlendFactorDestinationAlpha;
			att.destinationRGBBlendFactor = MTLBlendFactorOne;
			att.sourceAlphaBlendFactor = MTLBlendFactorDestinationAlpha;
			att.destinationAlphaBlendFactor = MTLBlendFactorOne;
			break;
		case Q4M_BLEND_DST_ALPHA_INV_DST_ALPHA:
			att.blendingEnabled = YES;
			att.sourceRGBBlendFactor = MTLBlendFactorDestinationAlpha;
			att.destinationRGBBlendFactor = MTLBlendFactorOneMinusDestinationAlpha;
			att.sourceAlphaBlendFactor = MTLBlendFactorDestinationAlpha;
			att.destinationAlphaBlendFactor = MTLBlendFactorOneMinusDestinationAlpha;
			break;
		case Q4M_BLEND_ZERO_ZERO:
			att.blendingEnabled = YES;
			att.sourceRGBBlendFactor = MTLBlendFactorZero;
			att.destinationRGBBlendFactor = MTLBlendFactorZero;
			att.sourceAlphaBlendFactor = MTLBlendFactorZero;
			att.destinationAlphaBlendFactor = MTLBlendFactorZero;
			break;
		case Q4M_BLEND_SRC_COLOR_ONE:
			att.blendingEnabled = YES;
			att.sourceRGBBlendFactor = MTLBlendFactorSourceColor;
			att.destinationRGBBlendFactor = MTLBlendFactorOne;
			att.sourceAlphaBlendFactor = MTLBlendFactorSourceColor;
			att.destinationAlphaBlendFactor = MTLBlendFactorOne;
			break;
		case Q4M_BLEND_DST_ALPHA_DST_ALPHA:
			att.blendingEnabled = YES;
			att.sourceRGBBlendFactor = MTLBlendFactorDestinationAlpha;
			att.destinationRGBBlendFactor = MTLBlendFactorDestinationAlpha;
			att.sourceAlphaBlendFactor = MTLBlendFactorDestinationAlpha;
			att.destinationAlphaBlendFactor = MTLBlendFactorDestinationAlpha;
			break;
		case Q4M_BLEND_ONE_INV_SRC_COLOR:
			att.blendingEnabled = YES;
			att.sourceRGBBlendFactor = MTLBlendFactorOne;
			att.destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceColor;
			att.sourceAlphaBlendFactor = MTLBlendFactorOne;
			att.destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceColor;
			break;
		case Q4M_BLEND_DST_COLOR_ONE_MINUS_SRC_ALPHA:
			att.blendingEnabled = YES;
			att.sourceRGBBlendFactor = MTLBlendFactorDestinationColor;
			att.destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
			att.sourceAlphaBlendFactor = MTLBlendFactorDestinationColor;
			att.destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
			break;
		default:
			att.blendingEnabled = NO;
			break;
	}
}

static id<MTLRenderPipelineState> q4m_build_pso_locked( id<MTLDevice> dev, q4m_pso_key_t key,
                                                        id<MTLBinaryArchive> archive,
                                                        BOOL recordToArchive ) {
	const char *vsName = q4m_vs_entry_name( (q4m_vs_t)key.vs );
	const char *fsName = q4m_fs_entry_name( (q4m_fs_t)key.fs );
	if ( !vsName ) {
		return nil;
	}
	id<MTLFunction> vs = q4m_get_fn_locked( vsName, q4m_vs_fc_mask( (q4m_vs_t)key.vs ), key );
	if ( !vs ) {
		return nil;
	}
	id<MTLFunction> fs = nil;
	if ( fsName ) {
		fs = q4m_get_fn_locked( fsName, q4m_fs_fc_mask( (q4m_fs_t)key.fs ), key );
		if ( !fs ) {
			return nil;
		}
	}

	MTLRenderPipelineDescriptor *desc = [MTLRenderPipelineDescriptor new];
	desc.vertexFunction = vs;
	desc.fragmentFunction = fs;
	desc.vertexDescriptor = q4m_make_vertex_desc( (q4m_layout_t)key.layout );
	desc.rasterSampleCount = key.samples ? key.samples : 1u;

	MTLPixelFormat colorFmt = MTLPixelFormatBGRA8Unorm;
	if ( key.colorFormat == Q4M_COLOR_FMT_RGBA16F ) {
		colorFmt = MTLPixelFormatRGBA16Float;
	} else if ( key.colorFormat == Q4M_COLOR_FMT_RGBA8 ) {
		colorFmt = MTLPixelFormatRGBA8Unorm;
	}
	desc.colorAttachments[ 0 ].pixelFormat = colorFmt;

	MTLColorWriteMask wmask = MTLColorWriteMaskNone;
	if ( key.colorMask & 0x1u ) wmask |= MTLColorWriteMaskRed;
	if ( key.colorMask & 0x2u ) wmask |= MTLColorWriteMaskGreen;
	if ( key.colorMask & 0x4u ) wmask |= MTLColorWriteMaskBlue;
	if ( key.colorMask & 0x8u ) wmask |= MTLColorWriteMaskAlpha;
	desc.colorAttachments[ 0 ].writeMask = wmask;
	q4m_configure_blend( desc.colorAttachments[ 0 ], (q4m_blend_t)key.blend );

	if ( key.depthFormat == Q4M_DEPTH_FMT_D32S8 ) {
		desc.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float_Stencil8;
		desc.stencilAttachmentPixelFormat = MTLPixelFormatDepth32Float_Stencil8;
	}

	if ( archive && recordToArchive ) {
		if ( [archive addRenderPipelineFunctionsWithDescriptor:desc error:nil] &&
		     s_pipeCache.binArchive == archive ) {
			s_pipeCache.binArchiveDirty = YES;
		}
	}
	if ( archive ) {
		desc.binaryArchives = @[ archive ];
	}

	NSError *err = nil;
	id<MTLRenderPipelineState> pso = [dev newRenderPipelineStateWithDescriptor:desc error:&err];
	if ( !pso && archive ) {
		desc.binaryArchives = nil;
		err = nil;
		pso = [dev newRenderPipelineStateWithDescriptor:desc error:&err];
	}
	if ( !pso ) {
		char keyBuf[ 256 ];
		q4m_pso_key_format( key, keyBuf, sizeof( keyBuf ) );
		Q4M_LogFatal( "q4m: PSO creation failed [%s]: %s",
			keyBuf, err ? err.localizedDescription.UTF8String : "nil" );
	}
	return pso;
}

static MTLCompareFunction q4m_mtl_compare( uint32_t cmp ) {
	switch ( cmp ) {
		case Q4M_CMP_NEVER:         return MTLCompareFunctionNever;
		case Q4M_CMP_LESS:          return MTLCompareFunctionLess;
		case Q4M_CMP_EQUAL:         return MTLCompareFunctionEqual;
		case Q4M_CMP_LESS_EQUAL:    return MTLCompareFunctionLessEqual;
		case Q4M_CMP_GREATER:       return MTLCompareFunctionGreater;
		case Q4M_CMP_NOT_EQUAL:     return MTLCompareFunctionNotEqual;
		case Q4M_CMP_GREATER_EQUAL: return MTLCompareFunctionGreaterEqual;
		case Q4M_CMP_ALWAYS:
		default:                    return MTLCompareFunctionAlways;
	}
}

static MTLStencilOperation q4m_mtl_stencil_op( uint32_t op ) {
	switch ( op ) {
		case Q4M_STENCIL_ZERO:            return MTLStencilOperationZero;
		case Q4M_STENCIL_REPLACE:         return MTLStencilOperationReplace;
		case Q4M_STENCIL_INCREMENT_CLAMP: return MTLStencilOperationIncrementClamp;
		case Q4M_STENCIL_DECREMENT_CLAMP: return MTLStencilOperationDecrementClamp;
		case Q4M_STENCIL_INVERT:          return MTLStencilOperationInvert;
		case Q4M_STENCIL_INCREMENT_WRAP:  return MTLStencilOperationIncrementWrap;
		case Q4M_STENCIL_DECREMENT_WRAP:  return MTLStencilOperationDecrementWrap;
		case Q4M_STENCIL_KEEP:
		default:                          return MTLStencilOperationKeep;
	}
}

static id<MTLDepthStencilState> q4m_build_dss_locked( id<MTLDevice> dev, uint32_t packed ) {
	const q4m_dss_key_t k = q4m_dss_key_unpack( packed );
	MTLDepthStencilDescriptor *desc = [MTLDepthStencilDescriptor new];
	desc.depthCompareFunction = k.depthTest ? q4m_mtl_compare( k.depthFunc ) : MTLCompareFunctionAlways;
	desc.depthWriteEnabled = ( k.depthTest && k.depthWrite ) ? YES : NO;
	if ( k.stencilTest ) {
		MTLStencilDescriptor *front = [MTLStencilDescriptor new];
		front.stencilCompareFunction = q4m_mtl_compare( k.stencilFunc );
		front.stencilFailureOperation = q4m_mtl_stencil_op( k.stencilFail );
		front.depthFailureOperation = q4m_mtl_stencil_op( k.stencilDepthFail );
		front.depthStencilPassOperation = q4m_mtl_stencil_op( k.stencilPass );
		front.readMask = 0xffu;
		front.writeMask = 0xffu;
		desc.frontFaceStencil = front;

		if ( k.twoSidedStencil ) {
			MTLStencilDescriptor *back = [MTLStencilDescriptor new];
			back.stencilCompareFunction = q4m_mtl_compare( k.stencilFunc );
			back.stencilFailureOperation = q4m_mtl_stencil_op( k.backStencilFail );
			back.depthFailureOperation = q4m_mtl_stencil_op( k.backStencilDepthFail );
			back.depthStencilPassOperation = q4m_mtl_stencil_op( k.backStencilPass );
			back.readMask = 0xffu;
			back.writeMask = 0xffu;
			desc.backFaceStencil = back;
		} else {
			desc.backFaceStencil = front;
		}
	}
	return [dev newDepthStencilStateWithDescriptor:desc];
}

struct q4m_warmup_ctx_t {
	__unsafe_unretained id<MTLDevice>        device;
	__unsafe_unretained id<MTLBinaryArchive> archive;
	BOOL                                     recordToArchive;
	uint32_t                                 built;
	uint32_t                                 cached;
};

static void q4m_warmup_cb( q4m_pso_key_t key, void *raw ) {
	q4m_warmup_ctx_t *ctx = static_cast<q4m_warmup_ctx_t *>( raw );
	const uint64_t packed = q4m_pso_key_pack( key );
	auto it = s_pipeCache.psoCache.find( packed );
	if ( it != s_pipeCache.psoCache.end() ) {
		ctx->cached++;
		return;
	}
	@autoreleasepool {
		id<MTLRenderPipelineState> pso = q4m_build_pso_locked(
			ctx->device, key, ctx->archive, ctx->recordToArchive );
		if ( pso ) {
			s_pipeCache.psoCache.emplace( packed, pso );
			ctx->built++;
		}
	}
}

bool q4m_pipeline_init( Q4MRuntime *m, char *outReason, int reasonLength ) {
	if ( !m || !m->device ) {
		return false;
	}
	@autoreleasepool {
		os_unfair_lock_lock( &s_pipeCache.lock );
		id<MTLLibrary> lib = q4m_load_metallib_locked( m->device, outReason, reasonLength );
		os_unfair_lock_unlock( &s_pipeCache.lock );
		return lib != nil;
	}
}

void q4m_pipeline_warmup( Q4MRuntime *m, uint32_t samples ) {
	if ( !m || !m->device ) {
		return;
	}
	@autoreleasepool {
		const uint32_t clamped = samples > 1u ? samples : 1u;
		const BOOL archiveEnabled = q4m_binarchive_env_enabled();
		BOOL archiveWasLoaded = NO;
		id<MTLBinaryArchive> archive = archiveEnabled
			? q4m_binarchive_prepare( m->device, clamped, &archiveWasLoaded )
			: nil;
		q4m_warmup_ctx_t ctx = {
			m->device,
			archive,
			( archive && !archiveWasLoaded ) ? YES : NO,
			0u,
			0u
		};

		os_unfair_lock_lock( &s_pipeCache.lock );
		if ( !s_pipeCache.library ) {
			os_unfair_lock_unlock( &s_pipeCache.lock );
			return;
		}

		q4m_variant_cfg_t cfgBg1 = { true, true, true, Q4M_COLOR_FMT_BGRA8, 1u };
		q4m_variants_enumerate( &cfgBg1, q4m_warmup_cb, &ctx );

		if ( clamped > 1u ) {
			q4m_variant_cfg_t cfgBgMsaa = { true, true, true, Q4M_COLOR_FMT_BGRA8, (uint8_t)clamped };
			q4m_variants_enumerate( &cfgBgMsaa, q4m_warmup_cb, &ctx );
		}

		q4m_variant_cfg_t cfgRgba = { true, true, true, Q4M_COLOR_FMT_RGBA8, 1u };
		q4m_variants_enumerate( &cfgRgba, q4m_warmup_cb, &ctx );
		if ( clamped > 1u ) {
			cfgRgba.samples = (uint8_t)clamped;
			q4m_variants_enumerate( &cfgRgba, q4m_warmup_cb, &ctx );
		}

		q4m_dss_key_t dssClear;
		memset( &dssClear, 0, sizeof( dssClear ) );
		dssClear.stencilTest = 1u;
		dssClear.stencilFunc = Q4M_CMP_ALWAYS;
		dssClear.stencilFail = Q4M_STENCIL_KEEP;
		dssClear.stencilDepthFail = Q4M_STENCIL_KEEP;
		dssClear.stencilPass = Q4M_STENCIL_REPLACE;

		q4m_dss_key_t dssShadowExtNorm;
		memset( &dssShadowExtNorm, 0, sizeof( dssShadowExtNorm ) );
		dssShadowExtNorm.depthTest = 1u;
		dssShadowExtNorm.depthFunc = Q4M_CMP_LESS_EQUAL;
		dssShadowExtNorm.stencilTest = 1u;
		dssShadowExtNorm.stencilFunc = Q4M_CMP_ALWAYS;
		dssShadowExtNorm.twoSidedStencil = 1u;
		dssShadowExtNorm.stencilPass = Q4M_STENCIL_DECREMENT_WRAP;
		dssShadowExtNorm.backStencilPass = Q4M_STENCIL_INCREMENT_WRAP;

		q4m_dss_key_t dssShadowExtFlip = dssShadowExtNorm;
		dssShadowExtFlip.stencilPass = Q4M_STENCIL_INCREMENT_WRAP;
		dssShadowExtFlip.backStencilPass = Q4M_STENCIL_DECREMENT_WRAP;

		q4m_dss_key_t dssShadowIntNorm;
		memset( &dssShadowIntNorm, 0, sizeof( dssShadowIntNorm ) );
		dssShadowIntNorm.depthTest = 1u;
		dssShadowIntNorm.depthFunc = Q4M_CMP_LESS_EQUAL;
		dssShadowIntNorm.stencilTest = 1u;
		dssShadowIntNorm.stencilFunc = Q4M_CMP_ALWAYS;
		dssShadowIntNorm.twoSidedStencil = 1u;
		dssShadowIntNorm.stencilDepthFail = Q4M_STENCIL_INCREMENT_WRAP;
		dssShadowIntNorm.backStencilDepthFail = Q4M_STENCIL_DECREMENT_WRAP;

		q4m_dss_key_t dssShadowIntFlip = dssShadowIntNorm;
		dssShadowIntFlip.stencilDepthFail = Q4M_STENCIL_DECREMENT_WRAP;
		dssShadowIntFlip.backStencilDepthFail = Q4M_STENCIL_INCREMENT_WRAP;

		q4m_dss_key_t dssInterEqStencil;
		memset( &dssInterEqStencil, 0, sizeof( dssInterEqStencil ) );
		dssInterEqStencil.depthTest = 1u;
		dssInterEqStencil.depthFunc = Q4M_CMP_EQUAL;
		dssInterEqStencil.stencilTest = 1u;
		dssInterEqStencil.stencilFunc = Q4M_CMP_GREATER_EQUAL;

		q4m_dss_key_t dssInterLeStencil = dssInterEqStencil;
		dssInterLeStencil.depthFunc = Q4M_CMP_LESS_EQUAL;

		q4m_dss_key_t dssOutlineMaskLe;
		memset( &dssOutlineMaskLe, 0, sizeof( dssOutlineMaskLe ) );
		dssOutlineMaskLe.depthTest = 1u;
		dssOutlineMaskLe.depthFunc = Q4M_CMP_LESS_EQUAL;
		dssOutlineMaskLe.stencilTest = 1u;
		dssOutlineMaskLe.stencilFunc = Q4M_CMP_ALWAYS;
		dssOutlineMaskLe.stencilPass = Q4M_STENCIL_REPLACE;

		q4m_dss_key_t dssOutlineMaskAlways = dssOutlineMaskLe;
		dssOutlineMaskAlways.depthFunc = Q4M_CMP_ALWAYS;

		q4m_dss_key_t dssOutlineShellLess;
		memset( &dssOutlineShellLess, 0, sizeof( dssOutlineShellLess ) );
		dssOutlineShellLess.depthTest = 1u;
		dssOutlineShellLess.depthFunc = Q4M_CMP_LESS;
		dssOutlineShellLess.stencilTest = 1u;
		dssOutlineShellLess.stencilFunc = Q4M_CMP_NOT_EQUAL;
		dssOutlineShellLess.stencilPass = Q4M_STENCIL_REPLACE;

		q4m_dss_key_t dssOutlineShellAlways = dssOutlineShellLess;
		dssOutlineShellAlways.depthFunc = Q4M_CMP_ALWAYS;

		const uint32_t commonDss[ 16 ] = {
			q4m_dss_key_pack( q4m_state_dss_2d() ),
			q4m_dss_key_pack( q4m_state_dss_from_gls( 0, true, false ) ),
			q4m_dss_key_pack( q4m_state_dss_from_gls( 0x00000100, true, false ) ),
			q4m_dss_key_pack( q4m_state_dss_from_gls( 0x00020100, true, false ) ),
			q4m_dss_key_pack( q4m_state_dss_from_gls( 0x00010100, true, false ) ),
			q4m_dss_key_pack( dssClear ),
			q4m_dss_key_pack( dssShadowExtNorm ),
			q4m_dss_key_pack( dssShadowExtFlip ),
			q4m_dss_key_pack( dssShadowIntNorm ),
			q4m_dss_key_pack( dssShadowIntFlip ),
			q4m_dss_key_pack( dssInterEqStencil ),
			q4m_dss_key_pack( dssInterLeStencil ),
			q4m_dss_key_pack( dssOutlineMaskLe ),
			q4m_dss_key_pack( dssOutlineMaskAlways ),
			q4m_dss_key_pack( dssOutlineShellLess ),
			q4m_dss_key_pack( dssOutlineShellAlways ),
		};
		for ( int i = 0; i < 16; ++i ) {
			if ( s_pipeCache.dssCache.find( commonDss[ i ] ) == s_pipeCache.dssCache.end() ) {
				id<MTLDepthStencilState> dss = q4m_build_dss_locked( m->device, commonDss[ i ] );
				if ( dss ) {
					s_pipeCache.dssCache.emplace( commonDss[ i ], dss );
				}
			}
		}
		os_unfair_lock_unlock( &s_pipeCache.lock );

		BOOL archiveSaved = NO;
		if ( archive && !archiveWasLoaded ) {
			archiveSaved = q4m_binarchive_save();
		}

		m->warmedUp = YES;
		if ( m->debug || m->statsInterval > 0 || m->offscreen ) {
			const char *archState = !archiveEnabled ? "off"
				: !archive ? "unavail"
				: archiveWasLoaded ? "hit"
				: archiveSaved ? "saved" : "miss";
			Q4M_LogPrintf( "q4m: pipeline warmup built=%u cached=%u samples=%u archive=%s\n",
				ctx.built, ctx.cached, clamped, archState );
		}
	}
}

id<MTLRenderPipelineState> q4m_pipeline_get_pso( Q4MRuntime *m, q4m_pso_key_t key ) {
	if ( !m || !m->device ) {
		return nil;
	}
	const uint64_t packed = q4m_pso_key_pack( key );
	os_unfair_lock_lock( &s_pipeCache.lock );
	auto it = s_pipeCache.psoCache.find( packed );
	if ( it != s_pipeCache.psoCache.end() ) {
		id<MTLRenderPipelineState> found = it->second;
		os_unfair_lock_unlock( &s_pipeCache.lock );
		return found;
	}
	id<MTLBinaryArchive> archive = nil;
	if ( q4m_binarchive_env_enabled() && s_pipeCache.binArchive && s_pipeCache.binArchiveLoaded &&
	     s_pipeCache.deviceRegistryID == m->device.registryID ) {
		archive = s_pipeCache.binArchive;
	}
	id<MTLRenderPipelineState> created = q4m_build_pso_locked( m->device, key, archive, NO );
	if ( created ) {
		s_pipeCache.psoCache.emplace( packed, created );
	}
	os_unfair_lock_unlock( &s_pipeCache.lock );

	if ( created && m->framesRendered >= 1u ) {
		m->psoAfterFrame1++;
		if ( m->debug ) {
			char buf[ 256 ];
			q4m_pso_key_format( key, buf, sizeof( buf ) );
			Q4M_LogWarning( "q4m: mid-frame PSO creation (%s)", buf );
		}
	}
	return created;
}

id<MTLDepthStencilState> q4m_pipeline_get_dss( Q4MRuntime *m, uint32_t packedDss ) {
	if ( !m || !m->device ) {
		return nil;
	}
	os_unfair_lock_lock( &s_pipeCache.lock );
	auto it = s_pipeCache.dssCache.find( packedDss );
	if ( it != s_pipeCache.dssCache.end() ) {
		id<MTLDepthStencilState> found = it->second;
		os_unfair_lock_unlock( &s_pipeCache.lock );
		return found;
	}
	id<MTLDepthStencilState> created = q4m_build_dss_locked( m->device, packedDss );
	if ( created ) {
		s_pipeCache.dssCache.emplace( packedDss, created );
	}
	os_unfair_lock_unlock( &s_pipeCache.lock );
	return created;
}

#endif /* OPENQ4_RENDERER_MTL_MODULE */
