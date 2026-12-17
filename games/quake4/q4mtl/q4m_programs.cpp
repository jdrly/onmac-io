// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#ifdef OPENQ4_RENDERER_MTL_MODULE

#include "../../idlib/precompiled.h"
#include "../../idlib/CryptoHash.h"

#include "../tr_local.h"
#include "q4m_backend.h"
#include "q4m_cmd.h"
#include "q4m_programs.h"
#include "q4m_state.h"
#include "q4m_variants.h"

#include <atomic>
#include <climits>
#include <cstring>
#include <map>
#include <mutex>
#include <set>
#include <string>

static_assert( static_cast<int>( Q4M_ARB_FAMILY_UNKNOWN ) == static_cast<int>( VK_MATERIAL_PROGRAM_FAMILY_UNKNOWN ), "ARB family enum mismatch" );
static_assert( static_cast<int>( Q4M_ARB_FAMILY_REFRACTIVE_GLASS ) == static_cast<int>( VK_MATERIAL_PROGRAM_FAMILY_REFRACTIVE_GLASS ), "ARB family enum mismatch" );
static_assert( static_cast<int>( Q4M_GLSL_FAMILY_UNKNOWN ) == static_cast<int>( VK_GLSL_PROGRAM_FAMILY_UNKNOWN ), "GLSL family enum mismatch" );
static_assert( static_cast<int>( Q4M_GLSL_FAMILY_SMAA_BLEND ) == static_cast<int>( VK_GLSL_PROGRAM_FAMILY_SMAA_BLEND ), "GLSL family enum mismatch" );

#define vkNativeMaterialSourceSignature_t q4mGlslSourceSig_t
#define vkNativeMaterialSources k_q4m_glsl_signatures
#include "../Vulkan/vk_MaterialSourceSignatures.h"
#undef vkNativeMaterialSources
#undef vkNativeMaterialSourceSignature_t

struct q4mArbHashSig_t {
	const char       *program;
	q4m_arb_family_t  family;
	const char       *sha256;
};

static const q4mArbHashSig_t k_q4m_arb_hash_signatures[] = {
	{ "bumpyEnvironment.vfp", Q4M_ARB_FAMILY_BUMPY_ENVIRONMENT, "837b014cb13cc3d9681d4543be10a94b3340cf485162b4d70b6b4ae814da47bc" },
	{ "heatHaze.vfp", Q4M_ARB_FAMILY_HEAT_HAZE, "df7dcbfbefee4c71b3995e1117a92d1a04176257ced601a3c8a7f716d744c392" },
	{ "heatHazeWithMask.vfp", Q4M_ARB_FAMILY_HEAT_HAZE_WITH_MASK, "0b4ef3a9537ebb0b19a7fc6cfefec56b4158f47a75798be2d1efef3c75ad9853" },
	{ NULL, Q4M_ARB_FAMILY_UNKNOWN, NULL }
};

static const int Q4M_MAX_ARB_PROGRAMS = 1024;
static const size_t Q4M_MAX_DIAGNOSTICS = 512u;
static const size_t Q4M_MAX_SOURCE_BYTES = 1024u * 1024u;
static const size_t Q4M_MAX_GLSL_CACHE = 512u;

struct q4mArbRecord_t {
	unsigned int     target;
	char             name[ MAX_OSPATH ];
	char             rawName[ MAX_OSPATH ];
	q4m_arb_family_t family;
	uint64_t         drawn;
};

static q4mArbRecord_t s_arbRecords[ Q4M_MAX_ARB_PROGRAMS ];
static int s_arbCount = 0;

static std::mutex s_glslMutex;
static std::map<std::string, q4m_glsl_family_t> s_glslCache;
static uint64_t s_glslDrawn[ Q4M_GLSL_FAMILY_COUNT ];

static std::mutex s_diagMutex;
static std::set<std::string> s_diagSeen;
static std::atomic<uint64_t> s_diagFastRing[ Q4M_MAX_DIAGNOSTICS ];
static uint64_t s_diagSuppressed = 0u;
static std::atomic<uint64_t> s_progSkip( 0u );

static uint64_t Q4M_DiagHash( const char *kind, const char *name, const char *reason ) {
	uint64_t h = 14695981039346656037ull;
	const char *parts[ 3 ] = {
		kind != NULL ? kind : "program",
		( name != NULL && name[ 0 ] != '\0' ) ? name : "<unnamed>",
		reason != NULL ? reason : "unsupported"
	};
	for ( int p = 0; p < 3; ++p ) {
		for ( const unsigned char *c = reinterpret_cast<const unsigned char *>( parts[ p ] ); *c != 0u; ++c ) {
			h ^= static_cast<uint64_t>( *c );
			h *= 1099511628211ull;
		}
		h ^= 0xffu;
		h *= 1099511628211ull;
	}
	return h != 0ull ? h : 1ull;
}

static void Q4M_ClearDiagState( void ) {
	std::lock_guard<std::mutex> lock( s_diagMutex );
	s_diagSeen.clear();
	s_diagSuppressed = 0u;
	for ( size_t i = 0; i < Q4M_MAX_DIAGNOSTICS; ++i ) {
		s_diagFastRing[ i ].store( 0ull, std::memory_order_relaxed );
	}
}

static const char *Q4M_BaseName( const char *name ) {
	if ( name == NULL ) {
		return "";
	}
	const char *base = name;
	for ( const char *c = name; *c != '\0'; ++c ) {
		if ( *c == '/' || *c == '\\' ) {
			base = c + 1;
		}
	}
	return base;
}

static std::string Q4M_SourceDigest( const char *source, int bytes ) {
	if ( source == NULL || bytes <= 0 || static_cast<size_t>( bytes ) > Q4M_MAX_SOURCE_BYTES ) {
		return "";
	}
	std::string normalized;
	normalized.reserve( static_cast<size_t>( bytes ) );
	for ( int i = 0; i < bytes; ++i ) {
		if ( source[ i ] == '\r' && i + 1 < bytes && source[ i + 1 ] == '\n' ) {
			continue;
		}
		normalized += source[ i ];
	}
	uint8_t digest[ idCrypto::SHA256_DIGEST_BYTES ];
	idCrypto::SHA256( normalized.data(), normalized.size(), digest );
	static const char kHex[] = "0123456789abcdef";
	std::string out;
	out.reserve( idCrypto::SHA256_DIGEST_BYTES * 2u );
	for ( size_t i = 0; i < idCrypto::SHA256_DIGEST_BYTES; ++i ) {
		out += kHex[ digest[ i ] >> 4 ];
		out += kHex[ digest[ i ] & 15u ];
	}
	return out;
}

static bool Q4M_ReportOnce( const char *subject, const char *reason ) {
	std::lock_guard<std::mutex> lock( s_diagMutex );
	const std::string key = std::string( subject != NULL ? subject : "" )
		+ "\n" + ( reason != NULL ? reason : "" );
	if ( s_diagSeen.count( key ) != 0u ) {
		return false;
	}
	if ( s_diagSeen.size() >= Q4M_MAX_DIAGNOSTICS ) {
		if ( s_diagSuppressed++ == 0u ) {
			Q4M_LogWarning( "q4m: material program diagnostic limit reached; suppressing further warnings until reload" );
		}
		return false;
	}
	s_diagSeen.insert( key );
	return true;
}

void Q4M_Programs_RecordSkip( const char *kind, const char *name, const char *reason ) {
	s_progSkip.fetch_add( 1u, std::memory_order_relaxed );
	const uint64_t h = Q4M_DiagHash( kind, name, reason );
	const size_t slot = static_cast<size_t>( h % Q4M_MAX_DIAGNOSTICS );
	if ( s_diagFastRing[ slot ].load( std::memory_order_acquire ) == h ) {
		return;
	}
	const char *effKind = kind != NULL ? kind : "program";
	const char *effName = ( name != NULL && name[ 0 ] != '\0' ) ? name : "<unnamed>";
	const char *effReason = reason != NULL ? reason : "unsupported";
	const std::string subject = std::string( effKind ) + "|" + effName;
	const bool report = Q4M_ReportOnce( subject.c_str(), effReason );
	s_diagFastRing[ slot ].store( h, std::memory_order_release );
	if ( report ) {
		Q4M_LogWarning( "q4m: skipping %s '%s': %s", effKind, effName, effReason );
	}
}

uint64_t Q4M_Programs_GetSkipCount( void ) {
	return s_progSkip.load( std::memory_order_relaxed );
}

void Q4M_Programs_ResetStats( void ) {
	s_progSkip.store( 0u, std::memory_order_relaxed );
	for ( int i = 0; i < s_arbCount; ++i ) {
		s_arbRecords[ i ].drawn = 0u;
	}
	std::memset( s_glslDrawn, 0, sizeof( s_glslDrawn ) );
}

static q4m_arb_family_t Q4M_ARBCanonicalFamily( const char *strippedName ) {
	const char *base = Q4M_BaseName( strippedName );
	if ( idStr::Icmp( base, "bumpyEnvironment" ) == 0 ) {
		return Q4M_ARB_FAMILY_BUMPY_ENVIRONMENT;
	}
	if ( idStr::Icmp( base, "heatHaze" ) == 0 ) {
		return Q4M_ARB_FAMILY_HEAT_HAZE;
	}
	if ( idStr::Icmp( base, "heatHazeWithMask" ) == 0 ) {
		return Q4M_ARB_FAMILY_HEAT_HAZE_WITH_MASK;
	}
	if ( idStr::Icmp( base, "heatHazeGrayWithMask" ) == 0 ) {
		return Q4M_ARB_FAMILY_HEAT_HAZE_GRAY_WITH_MASK;
	}
	if ( idStr::Icmp( base, "heatHazeWithMaskAndVertex" ) == 0 ) {
		return Q4M_ARB_FAMILY_HEAT_HAZE_WITH_MASK_VERTEX;
	}
	if ( idStr::Icmp( base, "monochrome" ) == 0 ) {
		return Q4M_ARB_FAMILY_MONOCHROME;
	}
	if ( idStr::Icmp( base, "arbFP1_Glass" ) == 0
			|| idStr::Icmp( base, "nvFP20_Glass" ) == 0 ) {
		return Q4M_ARB_FAMILY_REFRACTIVE_GLASS;
	}
	return Q4M_ARB_FAMILY_UNKNOWN;
}

static q4m_arb_family_t Q4M_ARBLookupByHash( const char *rawName ) {
	if ( rawName == NULL || rawName[ 0 ] == '\0' || fileSystem == NULL ) {
		return Q4M_ARB_FAMILY_UNKNOWN;
	}
	if ( k_q4m_arb_hash_signatures[ 0 ].sha256 == NULL ) {
		return Q4M_ARB_FAMILY_UNKNOWN;
	}
	idStr path = "glprogs/";
	path += rawName;
	path.BackSlashesToSlashes();
	void *buf = NULL;
	const int len = fileSystem->ReadFile( path.c_str(), &buf, NULL );
	if ( buf == NULL || len <= 0 ) {
		if ( buf != NULL ) {
			fileSystem->FreeFile( buf );
		}
		return Q4M_ARB_FAMILY_UNKNOWN;
	}
	const std::string digest = Q4M_SourceDigest( static_cast<const char *>( buf ), len );
	fileSystem->FreeFile( buf );
	if ( digest.empty() ) {
		return Q4M_ARB_FAMILY_UNKNOWN;
	}
	for ( size_t i = 0; k_q4m_arb_hash_signatures[ i ].sha256 != NULL; ++i ) {
		if ( digest == k_q4m_arb_hash_signatures[ i ].sha256 ) {
			return k_q4m_arb_hash_signatures[ i ].family;
		}
	}
	return Q4M_ARB_FAMILY_UNKNOWN;
}

static q4m_arb_family_t Q4M_ResolveARBFamily( unsigned int target, const char *strippedName, const char *rawName ) {
	if ( target != GL_VERTEX_PROGRAM_ARB && target != GL_FRAGMENT_PROGRAM_ARB ) {
		return Q4M_ARB_FAMILY_UNKNOWN;
	}
	q4m_arb_family_t family = Q4M_ARBCanonicalFamily( strippedName );
	if ( family != Q4M_ARB_FAMILY_UNKNOWN ) {
		return family;
	}
	return Q4M_ARBLookupByHash( rawName );
}

static bool Q4M_IsHeatHazeFamily( q4m_arb_family_t family ) {
	return family == Q4M_ARB_FAMILY_HEAT_HAZE
		|| family == Q4M_ARB_FAMILY_HEAT_HAZE_WITH_MASK
		|| family == Q4M_ARB_FAMILY_HEAT_HAZE_GRAY_WITH_MASK
		|| family == Q4M_ARB_FAMILY_HEAT_HAZE_WITH_MASK_VERTEX;
}

q4m_arb_family_t Q4M_Programs_GetARBFamily( unsigned int target, unsigned int handle ) {
	if ( handle == 0u || handle > static_cast<unsigned int>( s_arbCount ) ) {
		return Q4M_ARB_FAMILY_UNKNOWN;
	}
	const q4mArbRecord_t &rec = s_arbRecords[ handle - 1u ];
	if ( rec.target != target ) {
		return Q4M_ARB_FAMILY_UNKNOWN;
	}
	return rec.family;
}

static const char *Q4M_ARBRecordName( unsigned int handle ) {
	if ( handle == 0u || handle > static_cast<unsigned int>( s_arbCount ) ) {
		return "<invalid>";
	}
	return s_arbRecords[ handle - 1u ].rawName[ 0 ] != '\0'
		? s_arbRecords[ handle - 1u ].rawName
		: s_arbRecords[ handle - 1u ].name;
}

q4m_glsl_family_t Q4M_Programs_GetGLSLFamily( const char *program ) {
	if ( program == NULL || program[ 0 ] == '\0' ) {
		return Q4M_GLSL_FAMILY_UNKNOWN;
	}
	{
		std::lock_guard<std::mutex> lock( s_glslMutex );
		const auto it = s_glslCache.find( program );
		if ( it != s_glslCache.end() ) {
			return it->second;
		}
	}

	idStr canonical = program;
	canonical.BackSlashesToSlashes();
	canonical.ToLower();
	if ( canonical.Cmpn( "glprogs/", 8 ) == 0 ) {
		canonical = canonical.Mid( 8, canonical.Length() - 8 );
	}

	q4m_glsl_family_t candidate = Q4M_GLSL_FAMILY_UNKNOWN;
	for ( size_t i = 0; i < sizeof( k_q4m_glsl_signatures ) / sizeof( k_q4m_glsl_signatures[ 0 ] ); ++i ) {
		if ( canonical == k_q4m_glsl_signatures[ i ].program ) {
			candidate = static_cast<q4m_glsl_family_t>( k_q4m_glsl_signatures[ i ].family );
			break;
		}
	}
	if ( candidate == Q4M_GLSL_FAMILY_UNKNOWN ) {
		std::lock_guard<std::mutex> lock( s_glslMutex );
		if ( s_glslCache.size() < Q4M_MAX_GLSL_CACHE ) {
			s_glslCache.emplace( program, Q4M_GLSL_FAMILY_UNKNOWN );
		}
		return Q4M_GLSL_FAMILY_UNKNOWN;
	}

	std::string vSrc;
	std::string fSrc;
	int vBytes = 0;
	int fBytes = 0;
	bool anySource = false;
	idStr vPath;
	idStr fPath;
	const bool pair = R_FindGLSLSourcePair( program, vPath, fPath, vSrc, fSrc, &vBytes, &fBytes, &anySource );

	q4m_glsl_family_t selected = Q4M_GLSL_FAMILY_UNKNOWN;
	if ( pair ) {
		const std::string vHash = Q4M_SourceDigest( vSrc.data(), vBytes );
		const std::string fHash = Q4M_SourceDigest( fSrc.data(), fBytes );
		if ( !vHash.empty() && !fHash.empty() ) {
			for ( size_t i = 0; i < sizeof( k_q4m_glsl_signatures ) / sizeof( k_q4m_glsl_signatures[ 0 ] ); ++i ) {
				if ( canonical == k_q4m_glsl_signatures[ i ].program
						&& vHash == k_q4m_glsl_signatures[ i ].vertexSHA256
						&& fHash == k_q4m_glsl_signatures[ i ].fragmentSHA256 ) {
					selected = static_cast<q4m_glsl_family_t>( k_q4m_glsl_signatures[ i ].family );
					break;
				}
			}
		}
	} else if ( !anySource ) {
		selected = candidate;
	}

	{
		std::lock_guard<std::mutex> lock( s_glslMutex );
		const auto existing = s_glslCache.find( program );
		if ( existing != s_glslCache.end() ) {
			return existing->second;
		}
		if ( s_glslCache.size() < Q4M_MAX_GLSL_CACHE ) {
			s_glslCache.emplace( program, selected );
		}
	}
	return selected;
}

bool Q4M_Programs_StageIsHeatHaze( const shaderStage_t *stage ) {
	if ( stage == NULL || stage->newStage == NULL ) {
		return false;
	}
	const newShaderStage_t *ns = stage->newStage;
	if ( ns->glslProgram || ns->customLighting ) {
		return false;
	}
	q4m_arb_family_t fam = Q4M_Programs_GetARBFamily( GL_FRAGMENT_PROGRAM_ARB, ns->fragmentProgram );
	if ( fam == Q4M_ARB_FAMILY_UNKNOWN ) {
		fam = Q4M_Programs_GetARBFamily( GL_VERTEX_PROGRAM_ARB, ns->vertexProgram );
	}
	return Q4M_IsHeatHazeFamily( fam );
}

bool Q4M_Programs_StageWantsHeatHazeDepth( const shaderStage_t *stage ) {
	if ( !R_HeatHazeDepthRejectEnabled() ) {
		return false;
	}
	return Q4M_Programs_StageIsHeatHaze( stage );
}

void Q4M_Programs_Init( void ) {
	Q4M_Programs_ResetStats();
	{
		std::lock_guard<std::mutex> lock( s_glslMutex );
		s_glslCache.clear();
	}
	Q4M_ClearDiagState();
}

void Q4M_Programs_Shutdown( void ) {
	Q4M_Programs_Init();
}

void R_ARB2_Init( void ) {
	Q4M_Programs_Init();
}

int R_FindARBProgram( unsigned int target, const char *program ) {
	if ( program == NULL || program[ 0 ] == '\0' ) {
		return 0;
	}
	idStr normalized = program;
	normalized.StripFileExtension();
	for ( int i = 0; i < s_arbCount; ++i ) {
		if ( s_arbRecords[ i ].target == target
				&& idStr::Icmp( s_arbRecords[ i ].name, normalized.c_str() ) == 0 ) {
			return i + 1;
		}
	}
	if ( s_arbCount >= Q4M_MAX_ARB_PROGRAMS ) {
		Q4M_LogWarning( "q4m: ARB program table full (%d); '%s' unavailable", Q4M_MAX_ARB_PROGRAMS, program );
		return Q4M_MAX_ARB_PROGRAMS + 1;
	}
	q4mArbRecord_t &rec = s_arbRecords[ s_arbCount ];
	std::memset( &rec, 0, sizeof( rec ) );
	rec.target = target;
	idStr::Copynz( rec.name, normalized.c_str(), sizeof( rec.name ) );
	idStr::Copynz( rec.rawName, program, sizeof( rec.rawName ) );
	rec.family = Q4M_ResolveARBFamily( target, rec.name, rec.rawName );
	s_arbCount++;
	return s_arbCount;
}

bool R_IsARBProgramValid( unsigned int target, unsigned int handle ) {
	return Q4M_Programs_GetARBFamily( target, handle ) != Q4M_ARB_FAMILY_UNKNOWN;
}

vkMaterialProgramFamily_t R_GetARBProgramFamily( unsigned int target, unsigned int handle ) {
	return static_cast<vkMaterialProgramFamily_t>( Q4M_Programs_GetARBFamily( target, handle ) );
}

bool R_ARBProgramUsesSceneDepthReject( int ident ) {
	if ( ident <= 0 ) {
		return false;
	}
	const q4m_arb_family_t fam = Q4M_Programs_GetARBFamily( GL_FRAGMENT_PROGRAM_ARB, static_cast<unsigned int>( ident ) );
	return Q4M_IsHeatHazeFamily( fam );
}

vkGLSLProgramFamily_t R_GetGLSLProgramFamily( const char *program ) {
	return static_cast<vkGLSLProgramFamily_t>( Q4M_Programs_GetGLSLFamily( program ) );
}

void R_ReloadARBPrograms_f( const idCmdArgs &args ) {
	(void)args;
	for ( int i = 0; i < s_arbCount; ++i ) {
		s_arbRecords[ i ].family = Q4M_ResolveARBFamily(
			s_arbRecords[ i ].target, s_arbRecords[ i ].name, s_arbRecords[ i ].rawName );
		s_arbRecords[ i ].drawn = 0u;
	}
	Q4M_ClearDiagState();
}

void R_ReloadGLSLPrograms_f( const idCmdArgs &args ) {
	(void)args;
	{
		std::lock_guard<std::mutex> lock( s_glslMutex );
		s_glslCache.clear();
	}
	Q4M_ClearDiagState();
	std::memset( s_glslDrawn, 0, sizeof( s_glslDrawn ) );
}

void R_PrecacheLevelMaterialPrograms( void ) {
	if ( declManager == NULL ) {
		return;
	}
	const int count = declManager->GetNumDecls( DECL_MATERIAL );
	for ( int i = 0; i < count; ++i ) {
		const idMaterial *mat = static_cast<const idMaterial *>( declManager->DeclByIndex( DECL_MATERIAL, i, false ) );
		if ( mat == NULL ) {
			continue;
		}
		for ( int s = 0; s < mat->GetNumStages(); ++s ) {
			const shaderStage_t *st = mat->GetStage( s );
			if ( st != NULL && st->newStage != NULL && st->newStage->glslProgram ) {
				(void)Q4M_Programs_GetGLSLFamily( st->newStage->glslProgramName );
			}
		}
	}
}

void R_FreeGLSLProgram( newShaderStage_t *stage ) {
	if ( stage == NULL ) {
		return;
	}
	stage->glslProgramObject = 0;
	stage->glslVertexShaderObject = 0;
	stage->glslFragmentShaderObject = 0;
	stage->glslSharedProgram = 0;
	stage->glslProgramLoaded = false;
	stage->glslProgramValid = false;
	stage->glslProgramGeneration = 0;
}

void R_ListGLSLPrograms_f( const idCmdArgs &args ) {
	(void)args;
	std::lock_guard<std::mutex> lock( s_glslMutex );
	common->Printf( "q4m GLSL material cache (%zu entries):\n", s_glslCache.size() );
	for ( const auto &kv : s_glslCache ) {
		common->Printf( "  %s -> family %d\n", kv.first.c_str(), static_cast<int>( kv.second ) );
	}
}

void R_ReportShaderPrograms_f( const idCmdArgs &args ) {
	(void)args;
	int arbNative = 0;
	for ( int i = 0; i < s_arbCount; ++i ) {
		if ( s_arbRecords[ i ].family != Q4M_ARB_FAMILY_UNKNOWN ) {
			arbNative++;
		}
	}
	size_t glslCached = 0u;
	size_t glslNative = 0u;
	{
		std::lock_guard<std::mutex> lock( s_glslMutex );
		glslCached = s_glslCache.size();
		for ( const auto &kv : s_glslCache ) {
			if ( kv.second != Q4M_GLSL_FAMILY_UNKNOWN ) {
				glslNative++;
			}
		}
	}
	common->Printf( "q4m material programs: arb=%d/%d glsl=%zu/%zu prog_skip=%llu\n",
		arbNative, s_arbCount, glslNative, glslCached,
		static_cast<unsigned long long>( Q4M_Programs_GetSkipCount() ) );
}

bool R_ValidateGLSLProgram( newShaderStage_t *stage ) {
	if ( stage == NULL || !stage->glslProgram ) {
		return false;
	}
	const q4m_glsl_family_t fam = Q4M_Programs_GetGLSLFamily( stage->glslProgramName );
	const bool valid = ( fam != Q4M_GLSL_FAMILY_UNKNOWN && fam < Q4M_GLSL_FAMILY_COUNT );
	stage->glslProgramLoaded = true;
	stage->glslProgramValid = valid;
	stage->glslProgramGeneration = tr.glContextGeneration;
	stage->glslProgramObject = valid ? static_cast<unsigned int>( fam ) : 0u;
	stage->glslVertexShaderObject = 0u;
	stage->glslFragmentShaderObject = 0u;
	return valid;
}

idImage *RB_ResolveGLSLShaderTextureImage( const newShaderStage_t *stage, int slot, const drawInteraction_t *din ) {
	if ( stage == NULL || slot < 0 || slot >= stage->numShaderTextures ) {
		return NULL;
	}
	idImage *img = stage->shaderTextureImages[ slot ];
	if ( img == NULL && din != NULL ) {
		const char *name = stage->shaderTextureNames[ slot ];
		if ( name != NULL ) {
			if ( idStr::Icmp( name, "Bump" ) == 0 || idStr::Icmp( name, "Normal" ) == 0 ) {
				img = din->bumpImage;
			} else if ( idStr::Icmp( name, "Diffuse" ) == 0 ) {
				img = din->diffuseImage;
			} else if ( idStr::Icmp( name, "Specular" ) == 0 ) {
				img = din->specularImage;
			} else if ( idStr::Icmp( name, "LightImage" ) == 0 ) {
				img = din->lightImage;
			} else if ( idStr::Icmp( name, "LightFalloff" ) == 0 ) {
				img = din->lightFalloffImage;
			}
		}
	}
	if ( img != NULL && !img->IsLoaded() ) {
		img->ActuallyLoadImage( true );
	}
	return img;
}

static unsigned int Q4M_EnsureLoadedTexture( idImage *img, bool expectCube ) {
	if ( img == NULL ) {
		return 0u;
	}
	if ( !img->IsLoaded() ) {
		img->ActuallyLoadImage( true );
	}
	if ( !img->IsLoaded() ) {
		return 0u;
	}
	const bool isCube = ( img->GetOpts().textureType == TT_CUBIC );
	if ( isCube != expectCube ) {
		return 0u;
	}
	const unsigned int h = img->GetDeviceHandle();
	return Q4M_Image_IsAllocated( h ) ? h : 0u;
}

static unsigned int Q4M_WhiteTexHandle( void ) {
	if ( globalImages == NULL || globalImages->whiteImage == NULL ) {
		return 0u;
	}
	return Q4M_EnsureLoadedTexture( globalImages->whiteImage, false );
}

static uint32_t Q4M_MatAlphaTestMode( const shaderStage_t *stage ) {
	if ( stage == NULL || !stage->hasAlphaTest ) {
		return Q4M_AT_OFF;
	}
	return Q4M_AT_GREATER;
}

static uint32_t Q4M_MatVertexColorMode( stageVertexColor_t vc ) {
	if ( vc == SVC_MODULATE ) {
		return Q4M_VC_MODULATE;
	}
	return Q4M_VC_NONE;
}

static void Q4M_FillStageColor( const drawSurf_t *drawSurf, const shaderStage_t *stage, q4m_float4 &outColor ) {
	const float *regs = drawSurf->shaderRegisters;
	if ( regs != NULL ) {
		outColor.x = idMath::ClampFloat( 0.0f, 1.0f, regs[ stage->color.registers[ 0 ] ] );
		outColor.y = idMath::ClampFloat( 0.0f, 1.0f, regs[ stage->color.registers[ 1 ] ] );
		outColor.z = idMath::ClampFloat( 0.0f, 1.0f, regs[ stage->color.registers[ 2 ] ] );
		outColor.w = idMath::ClampFloat( 0.0f, 1.0f, regs[ stage->color.registers[ 3 ] ] );
	} else {
		outColor.x = 1.0f;
		outColor.y = 1.0f;
		outColor.z = 1.0f;
		outColor.w = 1.0f;
	}
}

static int Q4M_GLSLCanonicalParmSlot( q4m_glsl_family_t family, const char *name ) {
	if ( name == NULL ) {
		return -1;
	}
	static const char *const kDisplacementParms[] = {
		"scrollX", "scrollY", "sizeX", "sizeY", "texCoordSize"
	};
	static const char *const kTwoStageParms[] = {
		"scrollX", "scrollY", "sizeX", "sizeY", "texCoordSize",
		"scrollX2", "scrollY2", "sizeX2", "sizeY2", "texCoordSize2"
	};
	static const char *const kGhostParms[] = {
		"scrollX", "scrollY", "sizeX", "sizeY", "distortionLength"
	};
	static const char *const kDisplacement2Parms[] = {
		"OffsetScrollSpeed", "EffectAScrollSpeed", "EffectBScrollSpeed",
		"OffsetScale", "EffectAScale", "EffectBScale", "BaseFlicker",
		"EffectAFlicker", "EffectBFlicker"
	};
	static const char *const kSniperParms[] = {
		"textureScale", "textureHalfScale", "backgroundColor"
	};
	static const char *const kBlurParms[] = {
		"textureScale", "sampleDist"
	};
	static const char *const kMedLabsParms[] = {
		"range", "focus", "Scroll", "ApproachColor", "ApproachPercent"
	};
	static const char *const kAlParms[] = {
		"distanceScale", "textureScale", "LightLoc", "LightColor",
		"LightSize", "LightBehind", "LightMinDistance"
	};
	static const char *const kWaterParms[] = {
		"fRefractionIndexAndPower", "vColorLight", "vColorDark",
		"POTCorrection", "TextureTranslateScale",
		"TextureTranslateScale2", "vFogColor", "vDistortionScale",
		"localEyePos"
	};
	static const char *const kDepthAwareBlurParms[] = {
		"invTexSize", "range", "focus", "approachColor",
		"approachPercent", "distanceScale"
	};
	static const char *const kSmaaEdgeParms[] = {
		"invTexSize", "sourceColorSpace", "quality"
	};
	static const char *const kSmaaWeightsParms[] = {
		"invTexSize", "texSize", "quality"
	};

	const char *const *names = NULL;
	int count = 0;
	switch ( family ) {
		case Q4M_GLSL_FAMILY_DISPLACEMENT:
			names = kDisplacementParms;
			count = sizeof( kDisplacementParms ) / sizeof( kDisplacementParms[ 0 ] );
			break;
		case Q4M_GLSL_FAMILY_DISPLACEMENT_TWO_STAGE:
			names = kTwoStageParms;
			count = sizeof( kTwoStageParms ) / sizeof( kTwoStageParms[ 0 ] );
			break;
		case Q4M_GLSL_FAMILY_GHOST_PULLING:
			names = kGhostParms;
			count = sizeof( kGhostParms ) / sizeof( kGhostParms[ 0 ] );
			break;
		case Q4M_GLSL_FAMILY_DISPLACEMENT2:
			names = kDisplacement2Parms;
			count = sizeof( kDisplacement2Parms ) / sizeof( kDisplacement2Parms[ 0 ] );
			break;
		case Q4M_GLSL_FAMILY_DISPLACEMENT_CUBE:
			names = kDisplacementParms;
			count = sizeof( kDisplacementParms ) / sizeof( kDisplacementParms[ 0 ] );
			if ( idStr::Icmp( name, "EyeVector" ) == 0 ) {
				return 5;
			}
			break;
		case Q4M_GLSL_FAMILY_SNIPER_STRETCH2:
			if ( idStr::Icmp( name, "currentRenderViewportOrigin" ) == 0 ) {
				return 13;
			}
			if ( idStr::Icmp( name, "currentRenderViewportSize" ) == 0 ) {
				return 14;
			}
			if ( idStr::Icmp( name, "currentRenderTextureScale" ) == 0 ) {
				return 15;
			}
			names = kSniperParms;
			count = sizeof( kSniperParms ) / sizeof( kSniperParms[ 0 ] );
			break;
		case Q4M_GLSL_FAMILY_DEPTH_TEXTURE:
		case Q4M_GLSL_FAMILY_DEPTH_TEXTURE2:
			if ( idStr::Icmp( name, "distanceScale" ) == 0 ) {
				return 0;
			}
			break;
		case Q4M_GLSL_FAMILY_BLUR:
			names = kBlurParms;
			count = sizeof( kBlurParms ) / sizeof( kBlurParms[ 0 ] );
			break;
		case Q4M_GLSL_FAMILY_MEDLABS:
			names = kMedLabsParms;
			count = sizeof( kMedLabsParms ) / sizeof( kMedLabsParms[ 0 ] );
			break;
		case Q4M_GLSL_FAMILY_AL:
			names = kAlParms;
			count = sizeof( kAlParms ) / sizeof( kAlParms[ 0 ] );
			break;
		case Q4M_GLSL_FAMILY_WATER:
			names = kWaterParms;
			count = sizeof( kWaterParms ) / sizeof( kWaterParms[ 0 ] );
			break;
		case Q4M_GLSL_FAMILY_DEPTH_AWARE_BLUR:
			names = kDepthAwareBlurParms;
			count = sizeof( kDepthAwareBlurParms ) / sizeof( kDepthAwareBlurParms[ 0 ] );
			break;
		case Q4M_GLSL_FAMILY_SMAA_EDGE:
			names = kSmaaEdgeParms;
			count = sizeof( kSmaaEdgeParms ) / sizeof( kSmaaEdgeParms[ 0 ] );
			break;
		case Q4M_GLSL_FAMILY_SMAA_WEIGHTS:
			names = kSmaaWeightsParms;
			count = sizeof( kSmaaWeightsParms ) / sizeof( kSmaaWeightsParms[ 0 ] );
			break;
		case Q4M_GLSL_FAMILY_SMAA_BLEND:
			if ( idStr::Icmp( name, "invTexSize" ) == 0 ) {
				return 0;
			}
			break;
		default:
			break;
	}
	for ( int i = 0; i < count; ++i ) {
		if ( idStr::Icmp( name, names[ i ] ) == 0 ) {
			return i;
		}
	}
	return -1;
}

static bool Q4M_EvaluateGLSLParm( const viewDef_t *viewDef, const drawSurf_t *drawSurf,
                                  const shaderStage_t *stage, int authoredSlot, float value[ 4 ] ) {
	const newShaderStage_t *ns = stage->newStage;
	std::memset( value, 0, sizeof( float ) * 4u );
	const glslShaderParmBinding_t binding = ns->shaderParmBindings[ authoredSlot ];
	const float *regs = drawSurf->shaderRegisters;
	switch ( binding ) {
		case GLSL_SHADERPARM_COLOR_MATRIX0:
		case GLSL_SHADERPARM_COLOR_MATRIX1:
		case GLSL_SHADERPARM_COLOR_MATRIX2:
			value[ binding - GLSL_SHADERPARM_COLOR_MATRIX0 ] = 1.0f;
			return true;
		case GLSL_SHADERPARM_COLOR_MODULATE:
		case GLSL_SHADERPARM_COLOR_ADD: {
			const stageVertexColor_t mode = stage->vertexColor;
			const float comp = binding == GLSL_SHADERPARM_COLOR_MODULATE
				? ( mode == SVC_IGNORE ? 0.0f : ( mode == SVC_MODULATE ? 1.0f : -1.0f ) )
				: ( mode == SVC_MODULATE ? 0.0f : 1.0f );
			for ( int i = 0; i < 4; ++i ) {
				value[ i ] = comp;
			}
			return true;
		}
		case GLSL_SHADERPARM_PROJECTION_ROW_0:
		case GLSL_SHADERPARM_PROJECTION_ROW_1:
		case GLSL_SHADERPARM_PROJECTION_ROW_2:
		case GLSL_SHADERPARM_PROJECTION_ROW_3:
			for ( int i = 0; i < 4; ++i ) {
				value[ i ] = viewDef->projectionMatrix[ binding - GLSL_SHADERPARM_PROJECTION_ROW_0 + i * 4 ];
			}
			return true;
		case GLSL_SHADERPARM_MODEL_ROW_0:
		case GLSL_SHADERPARM_MODEL_ROW_1:
		case GLSL_SHADERPARM_MODEL_ROW_2:
			if ( drawSurf->space == NULL ) {
				return false;
			}
			for ( int i = 0; i < 4; ++i ) {
				value[ i ] = drawSurf->space->modelMatrix[ binding - GLSL_SHADERPARM_MODEL_ROW_0 + i * 4 ];
			}
			return true;
		case GLSL_SHADERPARM_REGISTERS: {
			const int count = ns->shaderParmNumRegisters[ authoredSlot ];
			if ( regs == NULL || count <= 0 ) {
				return false;
			}
			for ( int i = 0; i < count && i < 4; ++i ) {
				value[ i ] = regs[ ns->shaderParmRegisters[ authoredSlot ][ i ] ];
			}
			return true;
		}
		case GLSL_SHADERPARM_VIEW_ORIGIN:
			value[ 0 ] = viewDef->renderView.vieworg[ 0 ];
			value[ 1 ] = viewDef->renderView.vieworg[ 1 ];
			value[ 2 ] = viewDef->renderView.vieworg[ 2 ];
			value[ 3 ] = 1.0f;
			return true;
		case GLSL_SHADERPARM_CURRENT_RENDER_VIEWPORT_ORIGIN:
			value[ 0 ] = static_cast<float>( viewDef->viewport.x1 );
			value[ 1 ] = static_cast<float>( viewDef->viewport.y1 );
			return true;
		case GLSL_SHADERPARM_CURRENT_RENDER_VIEWPORT_SIZE:
			value[ 0 ] = static_cast<float>( Max( 1, viewDef->viewport.x2 - viewDef->viewport.x1 + 1 ) );
			value[ 1 ] = static_cast<float>( Max( 1, viewDef->viewport.y2 - viewDef->viewport.y1 + 1 ) );
			return true;
		case GLSL_SHADERPARM_CURRENT_RENDER_TEXTURE_SCALE: {
			const int vpW = Max( 1, viewDef->viewport.x2 - viewDef->viewport.x1 + 1 );
			const int vpH = Max( 1, viewDef->viewport.y2 - viewDef->viewport.y1 + 1 );
			int texW = vpW;
			int texH = vpH;
			if ( globalImages != NULL && globalImages->currentRenderImage != NULL ) {
				texW = Max( 1, globalImages->currentRenderImage->GetUploadWidth() );
				texH = Max( 1, globalImages->currentRenderImage->GetUploadHeight() );
			}
			value[ 0 ] = static_cast<float>( vpW ) / static_cast<float>( texW );
			value[ 1 ] = static_cast<float>( vpH ) / static_cast<float>( texH );
			return true;
		}
		case GLSL_SHADERPARM_POSTPROCESS_INV_TEX_SIZE:
			value[ 0 ] = backEnd.postProcessTexelSize[ 0 ];
			value[ 1 ] = backEnd.postProcessTexelSize[ 1 ];
			return true;
		case GLSL_SHADERPARM_POSTPROCESS_TEX_SIZE:
			value[ 0 ] = backEnd.postProcessTexelSize[ 2 ];
			value[ 1 ] = backEnd.postProcessTexelSize[ 3 ];
			return true;
		case GLSL_SHADERPARM_POSTPROCESS_SOURCE_COLOR_SPACE:
			std::memcpy( value, backEnd.postProcessSourceColorSpace.ToFloatPtr(), sizeof( float ) * 4u );
			return true;
		case GLSL_SHADERPARM_POSTPROCESS_SMAA_QUALITY:
			std::memcpy( value, backEnd.postProcessSMAAQuality.ToFloatPtr(), sizeof( float ) * 4u );
			return true;
		default:
			return false;
	}
}

static int Q4M_GLSLTextureSlot( q4m_glsl_family_t family, const char *name, bool &cube ) {
	cube = false;
	if ( name == NULL ) {
		return -1;
	}
	if ( idStr::Icmp( name, "Image" ) == 0
			|| idStr::Icmp( name, "BackgroundImage" ) == 0
			|| idStr::Icmp( name, "Depth" ) == 0
			|| idStr::Icmp( name, "Scene" ) == 0
			|| idStr::Icmp( name, "ColorTex" ) == 0
			|| idStr::Icmp( name, "EdgesTex" ) == 0
			|| idStr::Icmp( name, "RT" ) == 0 ) {
		return 0;
	}
	if ( idStr::Icmp( name, "DisplacementMap" ) == 0
			|| idStr::Icmp( name, "Scope" ) == 0
			|| idStr::Icmp( name, "DepthTex" ) == 0
			|| idStr::Icmp( name, "Blur1" ) == 0
			|| idStr::Icmp( name, "AreaTex" ) == 0
			|| idStr::Icmp( name, "BlendTex" ) == 0
			|| idStr::Icmp( name, "LightImage" ) == 0 ) {
		return 1;
	}
	if ( idStr::Icmp( name, "DisplacementMap2" ) == 0
			|| idStr::Icmp( name, "EffectA" ) == 0
			|| idStr::Icmp( name, "SearchTex" ) == 0
			|| idStr::Icmp( name, "Variance" ) == 0
			|| idStr::Icmp( name, "ReflectTexture" ) == 0 ) {
		return 2;
	}
	if ( idStr::Icmp( name, "CubeImage" ) == 0 ) {
		cube = true;
		return family == Q4M_GLSL_FAMILY_DISPLACEMENT_CUBE ? 2 : -1;
	}
	if ( idStr::Icmp( name, "EffectB" ) == 0
			|| idStr::Icmp( name, "RefractTexture" ) == 0 ) {
		return 3;
	}
	if ( idStr::Icmp( name, "NoiseNormalTexture" ) == 0 ) {
		return family == Q4M_GLSL_FAMILY_WATER ? 0 : -1;
	}
	if ( idStr::Icmp( name, "NoiseNormalTexture2" ) == 0 ) {
		return family == Q4M_GLSL_FAMILY_WATER ? 1 : -1;
	}
	if ( idStr::Icmp( name, "Mask" ) == 0 ) {
		return 4;
	}
	return -1;
}

static unsigned int Q4M_GLSLRequiredTexMask( q4m_glsl_family_t family ) {
	switch ( family ) {
		case Q4M_GLSL_FAMILY_DISPLACEMENT:
		case Q4M_GLSL_FAMILY_GHOST_PULLING:
		case Q4M_GLSL_FAMILY_SNIPER_STRETCH2:
		case Q4M_GLSL_FAMILY_AL:
		case Q4M_GLSL_FAMILY_DEPTH_AWARE_BLUR:
		case Q4M_GLSL_FAMILY_SMAA_BLEND:
			return 0x03u;
		case Q4M_GLSL_FAMILY_DISPLACEMENT_TWO_STAGE:
		case Q4M_GLSL_FAMILY_DISPLACEMENT_CUBE:
		case Q4M_GLSL_FAMILY_MEDLABS:
		case Q4M_GLSL_FAMILY_SMAA_WEIGHTS:
			return 0x07u;
		case Q4M_GLSL_FAMILY_DISPLACEMENT2:
			return 0x1fu;
		case Q4M_GLSL_FAMILY_WATER:
			return 0x0fu;
		case Q4M_GLSL_FAMILY_MULTIPLY_BLEND:
		case Q4M_GLSL_FAMILY_BLUR:
		case Q4M_GLSL_FAMILY_DEPTH_TEXTURE:
		case Q4M_GLSL_FAMILY_DEPTH_TEXTURE2:
		case Q4M_GLSL_FAMILY_SMAA_EDGE:
			return 0x01u;
		default:
			return 0xffffffffu;
	}
}

static bool Q4M_EmitMaterialDraw( const drawSurf_t *drawSurf, const shaderStage_t *stage,
                                  const Q4MDraw &drawData, const Q4MMaterialParms *matParms,
                                  q4m_pso_key_t key, const uint16_t tex[ 6 ],
                                  uint32_t vbOff, uint32_t ibOff, uint8_t geoFlags,
                                  bool worldDepthState, q4m_cull_t cull, bool ccw, bool polyOffset ) {
	uint32_t uboDrawOff = 0u;
	void *dDst = Q4M_Backend_AllocDynamic( sizeof( Q4MDraw ), 16u, &uboDrawOff );
	if ( dDst == NULL ) {
		return false;
	}
	std::memcpy( dDst, &drawData, sizeof( Q4MDraw ) );

	uint32_t uboStageOff = Q4M_OFFSET_NONE;
	uint8_t drawFlags = geoFlags | ( sizeof( glIndex_t ) == 4u ? static_cast<uint8_t>( Q4M_DRAW_FLAG_INDEX_U32 ) : 0u );
	if ( matParms != NULL ) {
		void *sDst = Q4M_Backend_AllocDynamic( sizeof( Q4MMaterialParms ), 16u, &uboStageOff );
		if ( sDst == NULL ) {
			return false;
		}
		std::memcpy( sDst, matParms, sizeof( Q4MMaterialParms ) );
		drawFlags |= static_cast<uint8_t>( Q4M_DRAW_FLAG_UBO_STAGE );
	}

	uint32_t targetW = 0u, targetH = 0u;
	uint8_t colorFmt = 0u, hasDepth = 0u, samples = 1u;
	Q4M_GetActiveTargetInfo( targetW, targetH, colorFmt, hasDepth, samples );
	key.colorFormat = colorFmt;
	key.depthFormat = hasDepth ? Q4M_DEPTH_FMT_D32S8 : Q4M_DEPTH_FMT_NONE;
	key.samples     = samples;
	key.colorMask   = 0xFu;

	const q4m_dss_key_t dss = worldDepthState
		? q4m_state_dss_from_gls( stage->drawStateBits, hasDepth != 0u, false )
		: q4m_state_dss_2d();

	q4m_cmd_t cmd;
	std::memset( &cmd, 0, sizeof( cmd ) );
	cmd.op                      = static_cast<uint8_t>( Q4M_CMD_DRAW_INDEXED );
	cmd.prim                    = static_cast<uint8_t>( Q4M_PRIM_TRIANGLES );
	cmd.raster                  = Q4M_RASTER_PACK( cull, ccw, false, polyOffset );
	cmd.flags                   = drawFlags;
	cmd.dss_key                 = q4m_dss_key_pack( dss );
	cmd.u.draw.vb_offset        = vbOff;
	cmd.u.draw.aux_offset       = Q4M_OFFSET_NONE;
	cmd.u.draw.ib_offset        = ibOff;
	cmd.u.draw.count            = static_cast<uint32_t>( drawSurf->geo->numIndexes );
	cmd.u.draw.ubo_draw_offset  = uboDrawOff;
	cmd.u.draw.ubo_stage_offset = uboStageOff;
	for ( int i = 0; i < 6; ++i ) {
		cmd.u.draw.tex[ i ] = tex[ i ];
	}
	cmd.u.draw.pass_tag         = static_cast<uint32_t>( Q4M_PASS_MATERIAL );
	return Q4M_EmitDrawCmd( cmd, key );
}

static bool Q4M_DrawARBStage( const viewDef_t *viewDef, const drawSurf_t *drawSurf,
                              const shaderStage_t *stage, const float mvp[ 16 ],
                              uint32_t vbOff, uint32_t ibOff, uint8_t geoFlags,
                              bool worldDepthState, q4m_cull_t cull, bool ccw, bool polyOffset,
                              int fbW, int fbH ) {
	(void)fbW;
	const newShaderStage_t *ns = stage->newStage;
	const q4m_arb_family_t fragFam = ns->fragmentProgram != 0
		? Q4M_Programs_GetARBFamily( GL_FRAGMENT_PROGRAM_ARB, ns->fragmentProgram )
		: Q4M_ARB_FAMILY_UNKNOWN;
	const q4m_arb_family_t vertFam = ns->vertexProgram != 0
		? Q4M_Programs_GetARBFamily( GL_VERTEX_PROGRAM_ARB, ns->vertexProgram )
		: Q4M_ARB_FAMILY_UNKNOWN;

	if ( ( ns->fragmentProgram != 0 && fragFam == Q4M_ARB_FAMILY_UNKNOWN )
			|| ( ns->vertexProgram != 0 && vertFam == Q4M_ARB_FAMILY_UNKNOWN )
			|| ( fragFam != Q4M_ARB_FAMILY_UNKNOWN && vertFam != Q4M_ARB_FAMILY_UNKNOWN && fragFam != vertFam ) ) {
		const char *progName = ns->fragmentProgram != 0
			? Q4M_ARBRecordName( ns->fragmentProgram )
			: Q4M_ARBRecordName( ns->vertexProgram );
		Q4M_Programs_RecordSkip( "ARB", progName, "no native Metal shader family" );
		return false;
	}

	const q4m_arb_family_t family = fragFam != Q4M_ARB_FAMILY_UNKNOWN ? fragFam : vertFam;
	if ( family == Q4M_ARB_FAMILY_UNKNOWN ) {
		Q4M_Programs_RecordSkip( "ARB", drawSurf->material->GetName(), "empty program handle" );
		return false;
	}

	const int vpX = viewDef->viewport.x1;
	const int vpYGL = viewDef->viewport.y1;
	const int vpW = Max( 1, viewDef->viewport.x2 - viewDef->viewport.x1 + 1 );
	const int vpH = Max( 1, viewDef->viewport.y2 - viewDef->viewport.y1 + 1 );
	const int vpYTop = fbH - vpYGL - vpH;

	Q4MDraw drawData;
	std::memset( &drawData, 0, sizeof( drawData ) );
	std::memcpy( &drawData.mvp, mvp, sizeof( float ) * 16u );
	Q4M_FillStageColor( drawSurf, stage, drawData.a );
	drawData.d.z = ( stage->hasAlphaTest && drawSurf->shaderRegisters != NULL )
		? drawSurf->shaderRegisters[ stage->alphaTestRegister ] : 0.0f;

	Q4MMaterialParms parms;
	std::memset( &parms, 0, sizeof( parms ) );
	uint16_t tex[ 6 ] = { 0u, 0u, 0u, 0u, 0u, 0u };

	q4m_blend_t rawBlend = q4m_state_blend_from_gls( stage->drawStateBits, false );
	if ( rawBlend == Q4M_BLEND_UNKNOWN ) {
		Q4M_CmdList_RecordUnknownBlend( stage->drawStateBits );
		rawBlend = Q4M_BLEND_ALPHA;
	}

	q4m_pso_key_t key;
	std::memset( &key, 0, sizeof( key ) );
	key.layout    = Q4M_LAYOUT_DRAWVERT;
	key.alphaTest = Q4M_MatAlphaTestMode( stage );

	const float *regs = drawSurf->shaderRegisters;
	const unsigned int whiteHandle = Q4M_WhiteTexHandle();

	if ( Q4M_IsHeatHazeFamily( family ) ) {
		const bool hasMask = ( family != Q4M_ARB_FAMILY_HEAT_HAZE );
		const bool hasVertex = ( family == Q4M_ARB_FAMILY_HEAT_HAZE_WITH_MASK_VERTEX );

		idImage *curRenderImg = ns->numFragmentProgramImages > 0 && ns->fragmentProgramImages[ 0 ] != NULL
			? ns->fragmentProgramImages[ 0 ]
			: ( globalImages != NULL ? globalImages->currentRenderImage : NULL );
		idImage *normImg = ns->numFragmentProgramImages > 1 ? ns->fragmentProgramImages[ 1 ] : NULL;
		idImage *maskImg = ( hasMask && ns->numFragmentProgramImages > 2 ) ? ns->fragmentProgramImages[ 2 ] : NULL;

		const unsigned int t0 = Q4M_EnsureLoadedTexture( curRenderImg, false );
		const unsigned int t1 = Q4M_EnsureLoadedTexture( normImg, false );
		const unsigned int t2 = hasMask ? Q4M_EnsureLoadedTexture( maskImg, false ) : whiteHandle;
		if ( t0 == 0u || t1 == 0u || t2 == 0u ) {
			Q4M_Programs_RecordSkip( "ARB", Q4M_ARBRecordName( ns->fragmentProgram ), "missing heatHaze texture" );
			return false;
		}

		bool depthReject = false;
		unsigned int t5 = whiteHandle;
		if ( R_HeatHazeDepthRejectEnabled() && backEnd.currentDepthCopied
				&& globalImages != NULL && globalImages->currentDepthImage != NULL ) {
			const unsigned int dh = Q4M_EnsureLoadedTexture( globalImages->currentDepthImage, false );
			if ( dh != 0u ) {
				t5 = dh;
				depthReject = true;
			}
		}

		if ( regs != NULL ) {
			for ( int p = 0; p < 2 && p < ns->numVertexParms; ++p ) {
				parms.shaderParms[ p ].x = regs[ ns->vertexParms[ p ][ 0 ] ];
				parms.shaderParms[ p ].y = regs[ ns->vertexParms[ p ][ 1 ] ];
				parms.shaderParms[ p ].z = regs[ ns->vertexParms[ p ][ 2 ] ];
				parms.shaderParms[ p ].w = regs[ ns->vertexParms[ p ][ 3 ] ];
			}
		} else {
			parms.shaderParms[ 1 ].x = 1.0f;
			parms.shaderParms[ 1 ].y = 1.0f;
		}

		if ( drawSurf->space != NULL ) {
			const float *mv = drawSurf->space->modelViewMatrix;
			parms.shaderParms[ 2 ].x = mv[ 2 ];
			parms.shaderParms[ 2 ].y = mv[ 6 ];
			parms.shaderParms[ 2 ].z = mv[ 10 ];
			parms.shaderParms[ 2 ].w = mv[ 14 ];
		} else {
			parms.shaderParms[ 2 ].z = 1.0f;
		}

		float proj[ 16 ];
		R_GetDepthHackProjectionMatrix( viewDef,
			drawSurf->space != NULL && drawSurf->space->weaponDepthHack,
			drawSurf->space != NULL ? drawSurf->space->modelDepthHack : 0.0f, proj );
		parms.shaderParms[ 3 ].x = proj[ 0 ];
		parms.shaderParms[ 3 ].y = proj[ 4 ];
		parms.shaderParms[ 3 ].z = 0.0f;
		parms.shaderParms[ 3 ].w = proj[ 12 ];
		parms.shaderParms[ 4 ].x = proj[ 3 ];
		parms.shaderParms[ 4 ].y = proj[ 7 ];
		parms.shaderParms[ 4 ].z = proj[ 11 ];
		parms.shaderParms[ 4 ].w = proj[ 15 ];

		const float curW = static_cast<float>( Max( 1, curRenderImg->GetUploadWidth() ) );
		const float curH = static_cast<float>( Max( 1, curRenderImg->GetUploadHeight() ) );
		parms.shaderParms[ 5 ].x = static_cast<float>( vpW ) / curW;
		parms.shaderParms[ 5 ].y = static_cast<float>( vpH ) / curH;
		parms.shaderParms[ 5 ].z = 0.0f;
		parms.shaderParms[ 5 ].w = 1.0f;

		parms.shaderParms[ 6 ].x = 1.0f / static_cast<float>( vpW );
		parms.shaderParms[ 6 ].y = 1.0f / static_cast<float>( vpH );
		parms.shaderParms[ 6 ].z = static_cast<float>( fbH );
		parms.shaderParms[ 6 ].w = 0.0f;

		float depthScaleX = 1.0f;
		float depthScaleY = 1.0f;
		if ( depthReject && globalImages->currentDepthImage != NULL ) {
			depthScaleX = static_cast<float>( vpW ) / static_cast<float>( Max( 1, globalImages->currentDepthImage->GetUploadWidth() ) );
			depthScaleY = static_cast<float>( vpH ) / static_cast<float>( Max( 1, globalImages->currentDepthImage->GetUploadHeight() ) );
		}
		parms.shaderParms[ 7 ].x = static_cast<float>( vpX );
		parms.shaderParms[ 7 ].y = static_cast<float>( vpYTop );
		parms.shaderParms[ 7 ].z = depthScaleX;
		parms.shaderParms[ 7 ].w = depthScaleY;

		tex[ 0 ] = static_cast<uint16_t>( t0 );
		tex[ 1 ] = static_cast<uint16_t>( t1 );
		tex[ 2 ] = static_cast<uint16_t>( t2 );
		tex[ 5 ] = static_cast<uint16_t>( t5 );

		const uint32_t hazeBase = hasVertex ? Q4M_HAZE_MASK_VERTEX : ( hasMask ? Q4M_HAZE_MASK : Q4M_HAZE_PLAIN );
		key.vs          = Q4M_VS_HEATHAZE;
		key.fs          = Q4M_FS_HEATHAZE;
		key.haze        = hazeBase + ( depthReject ? 3u : 0u );
		key.lowerOrigin = 1u;
		key.blend       = ( rawBlend == Q4M_BLEND_ALPHA ) ? Q4M_BLEND_ALPHA : Q4M_BLEND_OPAQUE;
	} else if ( family == Q4M_ARB_FAMILY_BUMPY_ENVIRONMENT ) {
		idImage *envImg = ns->numFragmentProgramImages > 0 ? ns->fragmentProgramImages[ 0 ] : NULL;
		idImage *normImg = ns->numFragmentProgramImages > 1 ? ns->fragmentProgramImages[ 1 ] : NULL;
		const unsigned int t0 = Q4M_EnsureLoadedTexture( envImg, true );
		const unsigned int t1 = Q4M_EnsureLoadedTexture( normImg, false );
		if ( t0 == 0u || t1 == 0u ) {
			Q4M_Programs_RecordSkip( "ARB", Q4M_ARBRecordName( ns->fragmentProgram ), "missing bumpyEnvironment texture" );
			return false;
		}
		idVec3 localEye = viewDef->renderView.vieworg;
		if ( drawSurf->space != NULL ) {
			R_GlobalPointToLocal( drawSurf->space->modelMatrix, viewDef->renderView.vieworg, localEye );
			const float *mm = drawSurf->space->modelMatrix;
			for ( int row = 0; row < 3; ++row ) {
				parms.shaderParms[ 1 + row ].x = mm[ row + 0 ];
				parms.shaderParms[ 1 + row ].y = mm[ row + 4 ];
				parms.shaderParms[ 1 + row ].z = mm[ row + 8 ];
				parms.shaderParms[ 1 + row ].w = mm[ row + 12 ];
			}
		} else {
			parms.shaderParms[ 1 ].x = 1.0f;
			parms.shaderParms[ 2 ].y = 1.0f;
			parms.shaderParms[ 3 ].z = 1.0f;
		}
		parms.shaderParms[ 0 ].x = localEye.x;
		parms.shaderParms[ 0 ].y = localEye.y;
		parms.shaderParms[ 0 ].z = localEye.z;
		parms.shaderParms[ 0 ].w = 1.0f;

		tex[ 0 ] = static_cast<uint16_t>( t0 );
		tex[ 1 ] = static_cast<uint16_t>( t1 );
		key.vs    = Q4M_VS_BUMPYENV;
		key.fs    = Q4M_FS_BUMPYENV;
		key.blend = ( rawBlend == Q4M_BLEND_ADD ) ? Q4M_BLEND_ADD
			: ( rawBlend == Q4M_BLEND_ALPHA ? Q4M_BLEND_ALPHA : Q4M_BLEND_OPAQUE );
	} else if ( family == Q4M_ARB_FAMILY_MONOCHROME ) {
		idImage *img = ns->numFragmentProgramImages > 0 ? ns->fragmentProgramImages[ 0 ] : stage->texture.image;
		const unsigned int t0 = Q4M_EnsureLoadedTexture( img, false );
		if ( t0 == 0u ) {
			Q4M_Programs_RecordSkip( "ARB", Q4M_ARBRecordName( ns->fragmentProgram ), "missing monochrome texture" );
			return false;
		}
		tex[ 0 ]  = static_cast<uint16_t>( t0 );
		key.vs    = Q4M_VS_MATERIAL_ST;
		key.fs    = Q4M_FS_MONOCHROME;
		key.blend = ( rawBlend == Q4M_BLEND_ALPHA ) ? Q4M_BLEND_ALPHA : Q4M_BLEND_OPAQUE;
	} else if ( family == Q4M_ARB_FAMILY_REFRACTIVE_GLASS ) {
		idImage *offsetImg = ns->numFragmentProgramImages > 0 ? ns->fragmentProgramImages[ 0 ] : NULL;
		idImage *curImg = ns->numFragmentProgramImages > 1 && ns->fragmentProgramImages[ 1 ] != NULL
			? ns->fragmentProgramImages[ 1 ]
			: ( globalImages != NULL ? globalImages->currentRenderImage : NULL );
		idImage *envImg = ns->numFragmentProgramImages > 2 ? ns->fragmentProgramImages[ 2 ] : NULL;

		const unsigned int t0 = Q4M_EnsureLoadedTexture( offsetImg, false );
		const unsigned int t1 = Q4M_EnsureLoadedTexture( curImg, false );
		const unsigned int t2 = Q4M_EnsureLoadedTexture( envImg, true );
		if ( t0 == 0u || t1 == 0u || t2 == 0u ) {
			Q4M_Programs_RecordSkip( "ARB", Q4M_ARBRecordName( ns->fragmentProgram ), "missing glass texture" );
			return false;
		}

		parms.shaderParms[ 0 ].x = 1.0f;
		parms.shaderParms[ 0 ].y = 1.0f;
		parms.shaderParms[ 1 ].x = 1.5f;
		parms.shaderParms[ 1 ].y = 3.0f;
		if ( regs != NULL ) {
			for ( int p = 0; p < 2 && p < ns->numVertexParms; ++p ) {
				parms.shaderParms[ p ].x = regs[ ns->vertexParms[ p ][ 0 ] ];
				parms.shaderParms[ p ].y = regs[ ns->vertexParms[ p ][ 1 ] ];
				parms.shaderParms[ p ].z = regs[ ns->vertexParms[ p ][ 2 ] ];
				parms.shaderParms[ p ].w = regs[ ns->vertexParms[ p ][ 3 ] ];
			}
		}

		idVec3 localEye = viewDef->renderView.vieworg;
		if ( drawSurf->space != NULL ) {
			R_GlobalPointToLocal( drawSurf->space->modelMatrix, viewDef->renderView.vieworg, localEye );
			const float *mm = drawSurf->space->modelMatrix;
			for ( int row = 0; row < 3; ++row ) {
				parms.shaderParms[ 3 + row ].x = mm[ row + 0 ];
				parms.shaderParms[ 3 + row ].y = mm[ row + 4 ];
				parms.shaderParms[ 3 + row ].z = mm[ row + 8 ];
				parms.shaderParms[ 3 + row ].w = mm[ row + 12 ];
			}
		} else {
			parms.shaderParms[ 3 ].x = 1.0f;
			parms.shaderParms[ 4 ].y = 1.0f;
			parms.shaderParms[ 5 ].z = 1.0f;
		}
		parms.shaderParms[ 2 ].x = localEye.x;
		parms.shaderParms[ 2 ].y = localEye.y;
		parms.shaderParms[ 2 ].z = localEye.z;
		parms.shaderParms[ 2 ].w = 1.0f;

		const float curW = static_cast<float>( Max( 1, curImg->GetUploadWidth() ) );
		const float curH = static_cast<float>( Max( 1, curImg->GetUploadHeight() ) );
		parms.shaderParms[ 12 ].x = static_cast<float>( fbH );
		parms.shaderParms[ 13 ].x = static_cast<float>( vpX );
		parms.shaderParms[ 13 ].y = static_cast<float>( vpYTop );
		parms.shaderParms[ 14 ].x = static_cast<float>( vpW );
		parms.shaderParms[ 14 ].y = static_cast<float>( vpH );
		parms.shaderParms[ 15 ].x = static_cast<float>( vpW ) / curW;
		parms.shaderParms[ 15 ].y = static_cast<float>( vpH ) / curH;

		tex[ 0 ] = static_cast<uint16_t>( t0 );
		tex[ 1 ] = static_cast<uint16_t>( t1 );
		tex[ 2 ] = static_cast<uint16_t>( t2 );

		key.vs          = Q4M_VS_GLASS;
		key.fs          = Q4M_FS_GLASS;
		key.lowerOrigin = 1u;
		key.blend       = ( rawBlend == Q4M_BLEND_ALPHA ) ? Q4M_BLEND_ALPHA : Q4M_BLEND_OPAQUE;
	} else {
		Q4M_Programs_RecordSkip( "ARB", drawSurf->material->GetName(), "unhandled ARB family" );
		return false;
	}

	const bool ok = Q4M_EmitMaterialDraw( drawSurf, stage, drawData,
		family == Q4M_ARB_FAMILY_MONOCHROME ? NULL : &parms,
		key, tex, vbOff, ibOff, geoFlags, worldDepthState, cull, ccw, polyOffset );
	if ( ok && ns->fragmentProgram > 0 && ns->fragmentProgram <= s_arbCount ) {
		s_arbRecords[ ns->fragmentProgram - 1 ].drawn++;
	}
	return ok;
}

static bool Q4M_DrawGLSLStage( const viewDef_t *viewDef, const drawSurf_t *drawSurf,
                               const shaderStage_t *stage, const float mvp[ 16 ],
                               uint32_t vbOff, uint32_t ibOff, uint8_t geoFlags,
                               bool worldDepthState, q4m_cull_t cull, bool ccw, bool polyOffset,
                               int fbW, int fbH ) {
	(void)fbW;
	const newShaderStage_t *ns = stage->newStage;
	const q4m_glsl_family_t family = Q4M_Programs_GetGLSLFamily( ns->glslProgramName );
	if ( family == Q4M_GLSL_FAMILY_UNKNOWN || family >= Q4M_GLSL_FAMILY_COUNT
			|| family == Q4M_GLSL_FAMILY_PARALLAX_BUMP || family == Q4M_GLSL_FAMILY_CUSTOM_LIT ) {
		Q4M_Programs_RecordSkip( "GLSL", ns->glslProgramName, "unverified or unsupported GLSL shader" );
		return false;
	}

	const int vpX = viewDef->viewport.x1;
	const int vpYGL = viewDef->viewport.y1;
	const int vpW = Max( 1, viewDef->viewport.x2 - viewDef->viewport.x1 + 1 );
	const int vpH = Max( 1, viewDef->viewport.y2 - viewDef->viewport.y1 + 1 );
	const int vpYTop = fbH - vpYGL - vpH;

	Q4MMaterialParms parms;
	std::memset( &parms, 0, sizeof( parms ) );
	bool hasEyeParm = false;
	for ( int i = 0; i < ns->numShaderParms; ++i ) {
		const int slot = Q4M_GLSLCanonicalParmSlot( family, ns->shaderParmNames[ i ] );
		if ( slot < 0 || slot >= 16 ) {
			continue;
		}
		float val[ 4 ];
		if ( Q4M_EvaluateGLSLParm( viewDef, drawSurf, stage, i, val ) ) {
			parms.shaderParms[ slot ].x = val[ 0 ];
			parms.shaderParms[ slot ].y = val[ 1 ];
			parms.shaderParms[ slot ].z = val[ 2 ];
			parms.shaderParms[ slot ].w = val[ 3 ];
			if ( ( family == Q4M_GLSL_FAMILY_WATER && slot == 8 )
					|| ( family == Q4M_GLSL_FAMILY_DISPLACEMENT_CUBE && slot == 5 ) ) {
				hasEyeParm = true;
			}
		}
	}

	if ( !hasEyeParm && ( family == Q4M_GLSL_FAMILY_WATER || family == Q4M_GLSL_FAMILY_DISPLACEMENT_CUBE ) ) {
		idVec3 localEye = viewDef->renderView.vieworg;
		if ( drawSurf->space != NULL ) {
			R_GlobalPointToLocal( drawSurf->space->modelMatrix, viewDef->renderView.vieworg, localEye );
		}
		const int eyeSlot = family == Q4M_GLSL_FAMILY_WATER ? 8 : 5;
		parms.shaderParms[ eyeSlot ].x = localEye.x;
		parms.shaderParms[ eyeSlot ].y = localEye.y;
		parms.shaderParms[ eyeSlot ].z = localEye.z;
		parms.shaderParms[ eyeSlot ].w = 1.0f;
	}

	int curW = vpW;
	int curH = vpH;
	if ( globalImages != NULL && globalImages->currentRenderImage != NULL ) {
		curW = Max( 1, globalImages->currentRenderImage->GetUploadWidth() );
		curH = Max( 1, globalImages->currentRenderImage->GetUploadHeight() );
	}
	parms.shaderParms[ 12 ].x = static_cast<float>( fbH );
	parms.shaderParms[ 13 ].x = static_cast<float>( vpX );
	parms.shaderParms[ 13 ].y = static_cast<float>( vpYTop );
	parms.shaderParms[ 14 ].x = static_cast<float>( vpW );
	parms.shaderParms[ 14 ].y = static_cast<float>( vpH );
	parms.shaderParms[ 15 ].x = static_cast<float>( vpW ) / static_cast<float>( curW );
	parms.shaderParms[ 15 ].y = static_cast<float>( vpH ) / static_cast<float>( curH );

	uint16_t tex[ 6 ] = { 0u, 0u, 0u, 0u, 0u, 0u };
	unsigned int boundMask = 0u;
	unsigned int flipMask = 0u;
	for ( int i = 0; i < ns->numShaderTextures; ++i ) {
		bool expectCube = false;
		const int slot = Q4M_GLSLTextureSlot( family, ns->shaderTextureNames[ i ], expectCube );
		if ( slot < 0 || slot >= 6 ) {
			continue;
		}
		idImage *img = RB_ResolveGLSLShaderTextureImage( ns, i, NULL );
		if ( img == NULL ) {
			continue;
		}
		img->SetSamplerState( ns->shaderTextureFilters[ i ], ns->shaderTextureRepeats[ i ] );
		const unsigned int h = Q4M_EnsureLoadedTexture( img, expectCube );
		if ( h == 0u ) {
			continue;
		}
		tex[ slot ] = static_cast<uint16_t>( h );
		boundMask |= ( 1u << slot );
		if ( !expectCube && Q4M_Image_GetSampleFlipY( h ) ) {
			flipMask |= ( 1u << slot );
		}
		if ( family == Q4M_GLSL_FAMILY_AL && slot == 0
				&& globalImages != NULL && img == globalImages->currentDepthImage ) {
			parms.shaderParms[ 7 ].x = 1.0f;
		}
	}

	if ( family == Q4M_GLSL_FAMILY_DEPTH_TEXTURE && ( boundMask & 0x01u ) == 0u ) {
		const unsigned int wh = Q4M_WhiteTexHandle();
		if ( wh != 0u ) {
			tex[ 0 ] = static_cast<uint16_t>( wh );
			boundMask |= 0x01u;
		}
	}

	const unsigned int reqMask = Q4M_GLSLRequiredTexMask( family );
	if ( reqMask == 0xffffffffu || ( boundMask & reqMask ) != reqMask ) {
		Q4M_Programs_RecordSkip( "GLSL", ns->glslProgramName, "missing required shader texture binding" );
		return false;
	}
	parms.shaderParms[ 12 ].y = static_cast<float>( flipMask );

	Q4MDraw drawData;
	std::memset( &drawData, 0, sizeof( drawData ) );
	std::memcpy( &drawData.mvp, mvp, sizeof( float ) * 16u );
	Q4M_FillStageColor( drawSurf, stage, drawData.a );
	drawData.d.z = ( stage->hasAlphaTest && drawSurf->shaderRegisters != NULL )
		? drawSurf->shaderRegisters[ stage->alphaTestRegister ] : 0.0f;

	q4m_pso_key_t key;
	std::memset( &key, 0, sizeof( key ) );
	key.layout = Q4M_LAYOUT_DRAWVERT;

	q4m_blend_t rawBlend = q4m_state_blend_from_gls( stage->drawStateBits, false );
	if ( rawBlend == Q4M_BLEND_UNKNOWN ) {
		Q4M_CmdList_RecordUnknownBlend( stage->drawStateBits );
		rawBlend = Q4M_BLEND_ALPHA;
	}

	switch ( family ) {
		case Q4M_GLSL_FAMILY_AL:
			key.vs          = Q4M_VS_MATERIAL_ST;
			key.fs          = Q4M_FS_MATERIAL_AL;
			key.lowerOrigin = 1u;
			key.blend       = Q4M_BLEND_ADD;
			break;
		case Q4M_GLSL_FAMILY_BLUR:
			key.vs    = Q4M_VS_MATERIAL_ST;
			key.fs    = Q4M_FS_MATERIAL_BLUR;
			key.blend = Q4M_BLEND_OPAQUE;
			break;
		case Q4M_GLSL_FAMILY_DEPTH_AWARE_BLUR:
			key.vs    = Q4M_VS_MATERIAL_ST;
			key.fs    = Q4M_FS_MATERIAL_DEPTH_AWARE_BLUR;
			key.blend = Q4M_BLEND_OPAQUE;
			break;
		case Q4M_GLSL_FAMILY_DEPTH_TEXTURE:
			key.vs        = Q4M_VS_MATERIAL_ST;
			key.fs        = Q4M_FS_MATERIAL_DEPTH_TEXTURE;
			key.alphaTest = Q4M_MatAlphaTestMode( stage );
			key.blend     = Q4M_BLEND_OPAQUE;
			break;
		case Q4M_GLSL_FAMILY_DEPTH_TEXTURE2:
			key.vs        = Q4M_VS_MATERIAL_ST;
			key.fs        = Q4M_FS_MATERIAL_DEPTH_TEXTURE2;
			key.alphaTest = Q4M_MatAlphaTestMode( stage );
			key.blend     = Q4M_BLEND_OPAQUE;
			break;
		case Q4M_GLSL_FAMILY_MEDLABS:
			key.vs    = Q4M_VS_MATERIAL_ST;
			key.fs    = Q4M_FS_MATERIAL_MEDLABS;
			key.blend = Q4M_BLEND_ALPHA;
			break;
		case Q4M_GLSL_FAMILY_SMAA_EDGE:
			key.vs    = Q4M_VS_MATERIAL_ST;
			key.fs    = Q4M_FS_MATERIAL_SMAA_EDGE;
			key.blend = Q4M_BLEND_OPAQUE;
			break;
		case Q4M_GLSL_FAMILY_SMAA_WEIGHTS:
			key.vs    = Q4M_VS_MATERIAL_ST;
			key.fs    = Q4M_FS_MATERIAL_SMAA_WEIGHTS;
			key.blend = Q4M_BLEND_OPAQUE;
			break;
		case Q4M_GLSL_FAMILY_SMAA_BLEND:
			key.vs    = Q4M_VS_MATERIAL_ST;
			key.fs    = Q4M_FS_MATERIAL_SMAA_BLEND;
			key.blend = Q4M_BLEND_OPAQUE;
			break;
		case Q4M_GLSL_FAMILY_DISPLACEMENT:
			key.vs          = Q4M_VS_MATERIAL_COLOR;
			key.fs          = Q4M_FS_MATERIAL_DISPLACEMENT;
			key.vertexColor = Q4M_MatVertexColorMode( stage->vertexColor );
			key.blend       = Q4M_BLEND_ALPHA;
			break;
		case Q4M_GLSL_FAMILY_DISPLACEMENT2:
			key.vs          = Q4M_VS_MATERIAL_COLOR;
			key.fs          = Q4M_FS_MATERIAL_DISPLACEMENT2;
			key.vertexColor = Q4M_MatVertexColorMode( stage->vertexColor );
			key.blend       = Q4M_BLEND_ALPHA;
			break;
		case Q4M_GLSL_FAMILY_DISPLACEMENT_TWO_STAGE:
			key.vs          = Q4M_VS_MATERIAL_COLOR;
			key.fs          = Q4M_FS_MATERIAL_DISPLACEMENT_TWO_STAGE;
			key.vertexColor = Q4M_MatVertexColorMode( stage->vertexColor );
			key.blend       = Q4M_BLEND_ALPHA;
			break;
		case Q4M_GLSL_FAMILY_GHOST_PULLING:
			key.vs          = Q4M_VS_MATERIAL_COLOR;
			key.fs          = Q4M_FS_MATERIAL_GHOST_PULLING;
			key.vertexColor = Q4M_MatVertexColorMode( stage->vertexColor );
			key.blend       = Q4M_BLEND_ALPHA;
			break;
		case Q4M_GLSL_FAMILY_MULTIPLY_BLEND:
			key.vs          = Q4M_VS_MATERIAL_COLOR;
			key.fs          = Q4M_FS_MATERIAL_MULTIPLY_BLEND;
			key.vertexColor = Q4M_MatVertexColorMode( stage->vertexColor );
			key.blend       = Q4M_BLEND_MUL2X;
			break;
		case Q4M_GLSL_FAMILY_DISPLACEMENT_CUBE:
			key.vs          = Q4M_VS_MATERIAL_DISPLACEMENT_CUBE;
			key.fs          = Q4M_FS_MATERIAL_DISPLACEMENT_CUBE;
			key.vertexColor = Q4M_MatVertexColorMode( stage->vertexColor );
			key.blend       = Q4M_BLEND_OPAQUE;
			break;
		case Q4M_GLSL_FAMILY_SNIPER_STRETCH2:
			key.vs          = Q4M_VS_MATERIAL_SNIPER_STRETCH2;
			key.fs          = Q4M_FS_MATERIAL_SNIPER_STRETCH2;
			key.lowerOrigin = 1u;
			key.blend       = ( rawBlend == Q4M_BLEND_ALPHA ) ? Q4M_BLEND_ALPHA : Q4M_BLEND_OPAQUE;
			break;
		case Q4M_GLSL_FAMILY_WATER:
			key.vs          = Q4M_VS_MATERIAL_WATER;
			key.fs          = Q4M_FS_MATERIAL_WATER;
			key.lowerOrigin = 1u;
			key.blend       = ( rawBlend == Q4M_BLEND_ALPHA ) ? Q4M_BLEND_ALPHA : Q4M_BLEND_OPAQUE;
			break;
		default:
			Q4M_Programs_RecordSkip( "GLSL", ns->glslProgramName, "unhandled GLSL family" );
			return false;
	}

	const bool ok = Q4M_EmitMaterialDraw( drawSurf, stage, drawData, &parms,
		key, tex, vbOff, ibOff, geoFlags, worldDepthState, cull, ccw, polyOffset );
	if ( ok ) {
		s_glslDrawn[ family ]++;
	}
	return ok;
}

bool Q4M_Programs_DrawStage( const viewDef_t *viewDef, const drawSurf_t *drawSurf,
                             const shaderStage_t *stage, int stageNum, const float mvp[ 16 ],
                             uint32_t vbOff, uint32_t ibOff, uint8_t geoFlags,
                             bool worldDepthState, q4m_cull_t cull, bool ccw, bool polyOffset,
                             int fbW, int fbH ) {
	(void)stageNum;
	if ( viewDef == NULL || drawSurf == NULL || drawSurf->geo == NULL || drawSurf->material == NULL
			|| stage == NULL || stage->newStage == NULL ) {
		return false;
	}
	const newShaderStage_t *ns = stage->newStage;
	if ( ns->customLighting ) {
		Q4M_Programs_RecordSkip( ns->glslProgram ? "GLSL" : "ARB",
			ns->glslProgram ? ns->glslProgramName : drawSurf->material->GetName(),
			"custom lighting material program unsupported" );
		return false;
	}
	if ( ns->glslProgram ) {
		return Q4M_DrawGLSLStage( viewDef, drawSurf, stage, mvp, vbOff, ibOff, geoFlags,
			worldDepthState, cull, ccw, polyOffset, fbW, fbH );
	}
	return Q4M_DrawARBStage( viewDef, drawSurf, stage, mvp, vbOff, ibOff, geoFlags,
		worldDepthState, cull, ccw, polyOffset, fbW, fbH );
}

#endif
