// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <string>
#include <vector>

namespace fs = std::filesystem;

static uint32_t Crc32( const uint8_t *data, size_t len ) {
	uint32_t crc = 0xffffffffu;
	for ( size_t i = 0; i < len; ++i ) {
		crc ^= static_cast<uint32_t>( data[ i ] );
		for ( int b = 0; b < 8; ++b ) {
			crc = ( crc >> 1 ) ^ ( ( crc & 1u ) ? 0xedb88320u : 0u );
		}
	}
	return crc ^ 0xffffffffu;
}

static void PutU16( std::vector<uint8_t> &out, uint16_t v ) {
	out.push_back( static_cast<uint8_t>( v & 0xffu ) );
	out.push_back( static_cast<uint8_t>( ( v >> 8 ) & 0xffu ) );
}

static void PutU32( std::vector<uint8_t> &out, uint32_t v ) {
	out.push_back( static_cast<uint8_t>( v & 0xffu ) );
	out.push_back( static_cast<uint8_t>( ( v >> 8 ) & 0xffu ) );
	out.push_back( static_cast<uint8_t>( ( v >> 16 ) & 0xffu ) );
	out.push_back( static_cast<uint8_t>( ( v >> 24 ) & 0xffu ) );
}

struct ZipEntry {
	std::string          name;
	std::vector<uint8_t> data;
};

static bool WriteStoredZip( const fs::path &path, const std::vector<ZipEntry> &entries ) {
	std::vector<uint8_t> zip;
	std::vector<uint32_t> offsets;
	std::vector<uint32_t> crcs;
	offsets.reserve( entries.size() );
	crcs.reserve( entries.size() );

	for ( const auto &e : entries ) {
		const uint32_t off = static_cast<uint32_t>( zip.size() );
		const uint32_t crc = Crc32( e.data.data(), e.data.size() );
		const uint32_t sz = static_cast<uint32_t>( e.data.size() );
		const uint16_t nlen = static_cast<uint16_t>( e.name.size() );
		offsets.push_back( off );
		crcs.push_back( crc );

		PutU32( zip, 0x04034b50u );
		PutU16( zip, 20u );
		PutU16( zip, 0u );
		PutU16( zip, 0u );
		PutU16( zip, 0u );
		PutU16( zip, 0u );
		PutU32( zip, crc );
		PutU32( zip, sz );
		PutU32( zip, sz );
		PutU16( zip, nlen );
		PutU16( zip, 0u );
		zip.insert( zip.end(), e.name.begin(), e.name.end() );
		zip.insert( zip.end(), e.data.begin(), e.data.end() );
	}

	const uint32_t cdOffset = static_cast<uint32_t>( zip.size() );
	for ( size_t i = 0; i < entries.size(); ++i ) {
		const auto &e = entries[ i ];
		const uint32_t sz = static_cast<uint32_t>( e.data.size() );
		const uint16_t nlen = static_cast<uint16_t>( e.name.size() );
		PutU32( zip, 0x02014b50u );
		PutU16( zip, 20u );
		PutU16( zip, 20u );
		PutU16( zip, 0u );
		PutU16( zip, 0u );
		PutU16( zip, 0u );
		PutU16( zip, 0u );
		PutU32( zip, crcs[ i ] );
		PutU32( zip, sz );
		PutU32( zip, sz );
		PutU16( zip, nlen );
		PutU16( zip, 0u );
		PutU16( zip, 0u );
		PutU16( zip, 0u );
		PutU16( zip, 0u );
		PutU32( zip, 0u );
		PutU32( zip, offsets[ i ] );
		zip.insert( zip.end(), e.name.begin(), e.name.end() );
	}
	const uint32_t cdSize = static_cast<uint32_t>( zip.size() ) - cdOffset;

	PutU32( zip, 0x06054b50u );
	PutU16( zip, 0u );
	PutU16( zip, 0u );
	PutU16( zip, static_cast<uint16_t>( entries.size() ) );
	PutU16( zip, static_cast<uint16_t>( entries.size() ) );
	PutU32( zip, cdSize );
	PutU32( zip, cdOffset );
	PutU16( zip, 0u );

	std::ofstream out( path, std::ios::binary | std::ios::trunc );
	if ( !out ) {
		std::fprintf( stderr, "q4mfixture: failed to open %s\n", path.string().c_str() );
		return false;
	}
	out.write( reinterpret_cast<const char *>( zip.data() ), static_cast<std::streamsize>( zip.size() ) );
	out.close();
	return static_cast<bool>( out );
}

static std::vector<uint8_t> MakeTextBytes( const std::string &s ) {
	return std::vector<uint8_t>( s.begin(), s.end() );
}

static std::vector<uint8_t> MakeTgaRGBA( int w, int h, const std::vector<uint8_t> &rgba ) {
	std::vector<uint8_t> out( 18u + static_cast<size_t>( w ) * static_cast<size_t>( h ) * 4u, 0u );
	out[ 2 ] = 2u;
	out[ 12 ] = static_cast<uint8_t>( w & 0xff );
	out[ 13 ] = static_cast<uint8_t>( ( w >> 8 ) & 0xff );
	out[ 14 ] = static_cast<uint8_t>( h & 0xff );
	out[ 15 ] = static_cast<uint8_t>( ( h >> 8 ) & 0xff );
	out[ 16 ] = 32u;
	out[ 17 ] = 0x28u;
	for ( int y = 0; y < h; ++y ) {
		for ( int x = 0; x < w; ++x ) {
			const size_t si = ( static_cast<size_t>( y ) * static_cast<size_t>( w ) + static_cast<size_t>( x ) ) * 4u;
			const size_t di = 18u + si;
			out[ di + 0 ] = rgba[ si + 2 ];
			out[ di + 1 ] = rgba[ si + 1 ];
			out[ di + 2 ] = rgba[ si + 0 ];
			out[ di + 3 ] = rgba[ si + 3 ];
		}
	}
	return out;
}

static std::vector<uint8_t> MakeCyanOnBlackTga( int size ) {
	std::vector<uint8_t> px( static_cast<size_t>( size ) * static_cast<size_t>( size ) * 4u );
	const float half = static_cast<float>( size ) * 0.5f;
	for ( int y = 0; y < size; ++y ) {
		for ( int x = 0; x < size; ++x ) {
			const float dx = ( static_cast<float>( x ) + 0.5f - half ) / half;
			const float dy = ( static_cast<float>( y ) + 0.5f - half ) / half;
			const float r = std::sqrt( dx * dx + dy * dy );
			const size_t i = ( static_cast<size_t>( y ) * static_cast<size_t>( size ) + static_cast<size_t>( x ) ) * 4u;
			const uint8_t c = ( r < 0.42f ) ? 235u : 0u;
			px[ i + 0 ] = 0u;
			px[ i + 1 ] = c;
			px[ i + 2 ] = c;
			px[ i + 3 ] = 255u;
		}
	}
	return MakeTgaRGBA( size, size, px );
}

static std::vector<uint8_t> MakeCheckerTga( int size, uint8_t r0, uint8_t g0, uint8_t b0,
                                            uint8_t r1, uint8_t g1, uint8_t b1, bool alphaCutout ) {
	std::vector<uint8_t> px( static_cast<size_t>( size ) * static_cast<size_t>( size ) * 4u );
	for ( int y = 0; y < size; ++y ) {
		for ( int x = 0; x < size; ++x ) {
			const bool alt = ( ( ( x >> 3 ) ^ ( y >> 3 ) ) & 1 ) != 0;
			const size_t i = ( static_cast<size_t>( y ) * static_cast<size_t>( size ) + static_cast<size_t>( x ) ) * 4u;
			px[ i + 0 ] = alt ? r1 : r0;
			px[ i + 1 ] = alt ? g1 : g0;
			px[ i + 2 ] = alt ? b1 : b0;
			px[ i + 3 ] = ( alphaCutout && alt ) ? 0u : 255u;
		}
	}
	return MakeTgaRGBA( size, size, px );
}

static std::vector<uint8_t> MakeSolidTga( int size, uint8_t r, uint8_t g, uint8_t b, uint8_t a ) {
	std::vector<uint8_t> px( static_cast<size_t>( size ) * static_cast<size_t>( size ) * 4u );
	for ( size_t i = 0; i < px.size(); i += 4u ) {
		px[ i + 0 ] = r;
		px[ i + 1 ] = g;
		px[ i + 2 ] = b;
		px[ i + 3 ] = a;
	}
	return MakeTgaRGBA( size, size, px );
}

static std::vector<uint8_t> MakeRippleNormalTga( int size ) {
	std::vector<uint8_t> px( static_cast<size_t>( size ) * static_cast<size_t>( size ) * 4u );
	const float kTwoPi = 6.283185307f;
	for ( int y = 0; y < size; ++y ) {
		const float fy = static_cast<float>( y ) / static_cast<float>( size );
		for ( int x = 0; x < size; ++x ) {
			const float fx = static_cast<float>( x ) / static_cast<float>( size );
			const float nx = 0.70f * std::sin( kTwoPi * 3.0f * fx + kTwoPi * fy );
			const float ny = 0.70f * std::cos( kTwoPi * 3.0f * fy - kTwoPi * fx );
			const float nz2 = 1.0f - nx * nx - ny * ny;
			const float nz = nz2 > 0.04f ? std::sqrt( nz2 ) : 0.20f;
			const uint8_t rx = static_cast<uint8_t>( ( nx * 0.5f + 0.5f ) * 255.0f + 0.5f );
			const uint8_t gy = static_cast<uint8_t>( ( ny * 0.5f + 0.5f ) * 255.0f + 0.5f );
			const uint8_t bz = static_cast<uint8_t>( ( nz * 0.5f + 0.5f ) * 255.0f + 0.5f );
			const size_t i = ( static_cast<size_t>( y ) * static_cast<size_t>( size ) + static_cast<size_t>( x ) ) * 4u;
			px[ i + 0 ] = rx;
			px[ i + 1 ] = gy;
			px[ i + 2 ] = bz;
			px[ i + 3 ] = rx;
		}
	}
	return MakeTgaRGBA( size, size, px );
}

static std::vector<uint8_t> MakeFalloffTga( int w, int h ) {
	std::vector<uint8_t> px( static_cast<size_t>( w ) * static_cast<size_t>( h ) * 4u );
	const float half = static_cast<float>( w - 1 ) * 0.5f;
	for ( int y = 0; y < h; ++y ) {
		for ( int x = 0; x < w; ++x ) {
			const float dx = ( static_cast<float>( x ) - half ) / half;
			float v = 1.0f - dx * dx;
			if ( v < 0.0f || x == 0 || x == w - 1 ) v = 0.0f;
			const uint8_t c = static_cast<uint8_t>( v * 255.0f + 0.5f );
			const size_t i = ( static_cast<size_t>( y ) * static_cast<size_t>( w ) + static_cast<size_t>( x ) ) * 4u;
			px[ i + 0 ] = c;
			px[ i + 1 ] = c;
			px[ i + 2 ] = c;
			px[ i + 3 ] = 255u;
		}
	}
	return MakeTgaRGBA( w, h, px );
}

static std::vector<uint8_t> MakeLightProjTga( int size ) {
	std::vector<uint8_t> px( static_cast<size_t>( size ) * static_cast<size_t>( size ) * 4u );
	const float half = static_cast<float>( size - 1 ) * 0.5f;
	for ( int y = 0; y < size; ++y ) {
		for ( int x = 0; x < size; ++x ) {
			const float dx = ( static_cast<float>( x ) - half ) / half;
			const float dy = ( static_cast<float>( y ) - half ) / half;
			float v = 1.0f - ( dx * dx + dy * dy );
			if ( v < 0.0f || x == 0 || y == 0 || x == size - 1 || y == size - 1 ) v = 0.0f;
			const uint8_t c = static_cast<uint8_t>( v * 255.0f + 0.5f );
			const size_t i = ( static_cast<size_t>( y ) * static_cast<size_t>( size ) + static_cast<size_t>( x ) ) * 4u;
			px[ i + 0 ] = c;
			px[ i + 1 ] = c;
			px[ i + 2 ] = c;
			px[ i + 3 ] = 255u;
		}
	}
	return MakeTgaRGBA( size, size, px );
}

static std::vector<uint8_t> MakeFogTga( int size ) {
	std::vector<uint8_t> px( static_cast<size_t>( size ) * static_cast<size_t>( size ) * 4u );
	const float half = static_cast<float>( size - 1 ) * 0.5f;
	for ( int y = 0; y < size; ++y ) {
		for ( int x = 0; x < size; ++x ) {
			const float dx = ( static_cast<float>( x ) - half ) / half;
			const float dy = ( static_cast<float>( y ) - half ) / half;
			float v = 1.0f - ( dx * dx + dy * dy );
			if ( v < 0.0f ) v = 0.0f;
			const uint8_t a = static_cast<uint8_t>( v * 255.0f + 0.5f );
			const size_t i = ( static_cast<size_t>( y ) * static_cast<size_t>( size ) + static_cast<size_t>( x ) ) * 4u;
			px[ i + 0 ] = 255u;
			px[ i + 1 ] = 255u;
			px[ i + 2 ] = 255u;
			px[ i + 3 ] = a;
		}
	}
	return MakeTgaRGBA( size, size, px );
}

static std::vector<uint8_t> MakeParticleTga( int size ) {
	std::vector<uint8_t> px( static_cast<size_t>( size ) * static_cast<size_t>( size ) * 4u );
	const float half = static_cast<float>( size - 1 ) * 0.5f;
	for ( int y = 0; y < size; ++y ) {
		for ( int x = 0; x < size; ++x ) {
			const float dx = ( static_cast<float>( x ) - half ) / half;
			const float dy = ( static_cast<float>( y ) - half ) / half;
			const float r2 = dx * dx + dy * dy;
			float v = r2 < 1.0f ? ( 1.0f - r2 ) : 0.0f;
			v = v * v;
			const uint8_t a = static_cast<uint8_t>( v * 255.0f + 0.5f );
			const size_t i = ( static_cast<size_t>( y ) * static_cast<size_t>( size ) + static_cast<size_t>( x ) ) * 4u;
			px[ i + 0 ] = 255u;
			px[ i + 1 ] = 220u;
			px[ i + 2 ] = 140u;
			px[ i + 3 ] = a;
		}
	}
	return MakeTgaRGBA( size, size, px );
}

static std::vector<uint8_t> MakeBeamTga( int size ) {
	std::vector<uint8_t> px( static_cast<size_t>( size ) * static_cast<size_t>( size ) * 4u );
	const float half = static_cast<float>( size - 1 ) * 0.5f;
	for ( int y = 0; y < size; ++y ) {
		const float dy = ( static_cast<float>( y ) - half ) / half;
		float v = 1.0f - dy * dy;
		if ( v < 0.0f ) v = 0.0f;
		v = v * v;
		const uint8_t c = static_cast<uint8_t>( v * 255.0f + 0.5f );
		for ( int x = 0; x < size; ++x ) {
			const size_t i = ( static_cast<size_t>( y ) * static_cast<size_t>( size ) + static_cast<size_t>( x ) ) * 4u;
			px[ i + 0 ] = static_cast<uint8_t>( c / 3u );
			px[ i + 1 ] = c;
			px[ i + 2 ] = c;
			px[ i + 3 ] = c;
		}
	}
	return MakeTgaRGBA( size, size, px );
}

static std::vector<uint8_t> MakeBlendProjTga( int size ) {
	std::vector<uint8_t> px( static_cast<size_t>( size ) * static_cast<size_t>( size ) * 4u );
	const float half = static_cast<float>( size - 1 ) * 0.5f;
	for ( int y = 0; y < size; ++y ) {
		for ( int x = 0; x < size; ++x ) {
			const float dx = ( static_cast<float>( x ) - half ) / half;
			const float dy = ( static_cast<float>( y ) - half ) / half;
			const float r2 = dx * dx + dy * dy;
			float v = ( r2 < 0.85f && x > 0 && y > 0 && x < size - 1 && y < size - 1 ) ? ( 1.0f - r2 ) : 0.0f;
			if ( v < 0.0f ) v = 0.0f;
			const uint8_t c = static_cast<uint8_t>( v * 255.0f + 0.5f );
			const size_t i = ( static_cast<size_t>( y ) * static_cast<size_t>( size ) + static_cast<size_t>( x ) ) * 4u;
			px[ i + 0 ] = c;
			px[ i + 1 ] = static_cast<uint8_t>( ( c * 2u ) / 3u );
			px[ i + 2 ] = static_cast<uint8_t>( c / 4u );
			px[ i + 3 ] = c;
		}
	}
	return MakeTgaRGBA( size, size, px );
}

static std::vector<uint8_t> MakeArmorSeamsTga( int size ) {
	std::vector<uint8_t> px( static_cast<size_t>( size ) * static_cast<size_t>( size ) * 4u );
	const int seamStart = ( size * 3 ) / 8;
	const int seamEnd = ( size * 5 ) / 8;
	for ( int y = 0; y < size; ++y ) {
		const bool isSeam = ( y >= seamStart && y < seamEnd );
		const uint8_t v = isSeam ? 14u : 176u;
		for ( int x = 0; x < size; ++x ) {
			const size_t i = ( static_cast<size_t>( y ) * static_cast<size_t>( size ) + static_cast<size_t>( x ) ) * 4u;
			px[ i + 0 ] = v;
			px[ i + 1 ] = v;
			px[ i + 2 ] = v;
			px[ i + 3 ] = 255u;
		}
	}
	return MakeTgaRGBA( size, size, px );
}

static std::vector<uint8_t> MakeArmorBrightGlowTga( int size ) {
	std::vector<uint8_t> px( static_cast<size_t>( size ) * static_cast<size_t>( size ) * 4u );
	const int seamStart = ( size * 3 ) / 8;
	const int seamEnd = ( size * 5 ) / 8;
	for ( int y = 0; y < size; ++y ) {
		const bool isSeam = ( y >= seamStart && y < seamEnd );
		for ( int x = 0; x < size; ++x ) {
			const size_t i = ( static_cast<size_t>( y ) * static_cast<size_t>( size ) + static_cast<size_t>( x ) ) * 4u;
			px[ i + 0 ] = 0u;
			px[ i + 1 ] = isSeam ? 0u : 59u;
			px[ i + 2 ] = 0u;
			px[ i + 3 ] = 255u;
		}
	}
	return MakeTgaRGBA( size, size, px );
}

static std::vector<uint8_t> MakeSolidBCnDDS( int size, bool isBC3, uint16_t rgb565 ) {
	const int blocksW = ( size + 3 ) / 4;
	const int blocksH = ( size + 3 ) / 4;
	const int bpb = isBC3 ? 16 : 8;
	const uint32_t linearSize = static_cast<uint32_t>( blocksW * blocksH * bpb );

	std::vector<uint8_t> dds;
	dds.reserve( 128u + linearSize );

	dds.push_back( 'D' ); dds.push_back( 'D' ); dds.push_back( 'S' ); dds.push_back( ' ' );
	PutU32( dds, 124u );
	PutU32( dds, 0x00001007u | 0x00080000u );
	PutU32( dds, static_cast<uint32_t>( size ) );
	PutU32( dds, static_cast<uint32_t>( size ) );
	PutU32( dds, linearSize );
	PutU32( dds, 0u );
	PutU32( dds, 1u );
	for ( int i = 0; i < 11; ++i ) PutU32( dds, 0u );

	PutU32( dds, 32u );
	PutU32( dds, 0x00000004u );
	dds.push_back( 'D' ); dds.push_back( 'X' ); dds.push_back( 'T' ); dds.push_back( isBC3 ? '5' : '1' );
	for ( int i = 0; i < 5; ++i ) PutU32( dds, 0u );

	PutU32( dds, 0x00001000u );
	for ( int i = 0; i < 4; ++i ) PutU32( dds, 0u );

	for ( int by = 0; by < blocksH; ++by ) {
		for ( int bx = 0; bx < blocksW; ++bx ) {
			if ( isBC3 ) {
				dds.push_back( 255u );
				dds.push_back( 255u );
				for ( int k = 0; k < 6; ++k ) dds.push_back( 0u );
			}
			PutU16( dds, rgb565 );
			PutU16( dds, 0u );
			PutU32( dds, 0u );
		}
	}
	return dds;
}

static bool WriteTextFile( const fs::path &path, const std::string &content ) {
	std::ofstream out( path, std::ios::binary | std::ios::trunc );
	if ( !out ) {
		std::fprintf( stderr, "q4mfixture: failed to open %s\n", path.string().c_str() );
		return false;
	}
	out << content;
	out.close();
	return static_cast<bool>( out );
}

int main( int argc, char **argv ) {
	if ( argc < 2 ) {
		std::fprintf( stderr, "usage: q4mfixture <output-dir>\n" );
		return 2;
	}

	const fs::path outDir( argv[ 1 ] );
	const fs::path q4baseDir = outDir / "q4base";
	std::error_code ec;
	fs::create_directories( q4baseDir, ec );
	if ( ec ) {
		std::fprintf( stderr, "q4mfixture: failed to create %s: %s\n",
			q4baseDir.string().c_str(), ec.message().c_str() );
		return 1;
	}

	std::vector<ZipEntry> entries;

	const std::string mtr =
		"q4m/wall\n"
		"{\n"
		"  diffusemap textures/q4m/wall_d.tga\n"
		"  bumpmap textures/q4m/wall_local.tga\n"
		"  specularmap textures/q4m/wall_s.tga\n"
		"}\n"
		"\n"
		"q4m/additive\n"
		"{\n"
		"  translucent\n"
		"  {\n"
		"    blend add\n"
		"    map textures/q4m/checker.tga\n"
		"  }\n"
		"}\n"
		"\n"
		"q4m/alphatest\n"
		"{\n"
		"  {\n"
		"    blend diffusemap\n"
		"    map textures/q4m/alphatest.tga\n"
		"    alphaTest 0.5\n"
		"  }\n"
		"}\n"
		"\n"
		"q4m/heathaze\n"
		"{\n"
		"  translucent\n"
		"  {\n"
		"    vertexProgram heatHaze.vfp\n"
		"    vertexParm 0 0, 0\n"
		"    vertexParm 1 2.0\n"
		"    fragmentProgram heatHaze.vfp\n"
		"    fragmentMap 0 _currentRender\n"
		"    fragmentMap 1 textures/q4m/haze_local.tga\n"
		"  }\n"
		"}\n"
		"\n"
		"q4m/glass\n"
		"{\n"
		"  translucent\n"
		"  {\n"
		"    vertexProgram arbFP1_Glass.vfp\n"
		"    vertexParm 0 1.0, 1.0\n"
		"    vertexParm 1 1.5, 3.0\n"
		"    fragmentProgram arbFP1_Glass.vfp\n"
		"    fragmentMap 0 textures/q4m/haze_local.tga\n"
		"    fragmentMap 1 _currentRender\n"
		"    fragmentMap 2 cubeMap textures/q4m/sky\n"
		"  }\n"
		"}\n"
		"\n"
		"q4m/bumpyenv\n"
		"{\n"
		"  {\n"
		"    vertexProgram bumpyEnvironment.vfp\n"
		"    fragmentProgram bumpyEnvironment.vfp\n"
		"    fragmentMap 0 cubeMap textures/q4m/sky\n"
		"    fragmentMap 1 textures/q4m/haze_local.tga\n"
		"  }\n"
		"}\n"
		"\n"
		"q4m/monochrome\n"
		"{\n"
		"  {\n"
		"    vertexProgram monochrome.vfp\n"
		"    fragmentProgram monochrome.vfp\n"
		"    fragmentMap 0 textures/q4m/bright_red.tga\n"
		"  }\n"
		"}\n"
		"\n"
		"q4m/checker_wall\n"
		"{\n"
		"  {\n"
		"    map textures/q4m/checker.tga\n"
		"  }\n"
		"}\n"
		"\n"
		"q4m/fogLight\n"
		"{\n"
		"  fogLight\n"
		"  {\n"
		"    map textures/q4m/fog.tga\n"
		"    colored\n"
		"    zeroClamp\n"
		"  }\n"
		"}\n"
		"\n"
		"q4m/blendLight\n"
		"{\n"
		"  blendLight\n"
		"  lightFalloffImage textures/q4m/falloff.tga\n"
		"  {\n"
		"    blend add\n"
		"    map textures/q4m/blend_proj.tga\n"
		"    colored\n"
		"    zeroClamp\n"
		"  }\n"
		"}\n"
		"\n"
		"q4m/mirror_clean\n"
		"{\n"
		"  mirror\n"
		"  {\n"
		"    blend gl_zero, gl_one\n"
		"    map _white\n"
		"  }\n"
		"}\n"
		"\n"
		"q4m/mirror_tex\n"
		"{\n"
		"  {\n"
		"    mirrorRenderMap 256 256\n"
		"    blend blend\n"
		"    translate 0.5, 0.5\n"
		"    scale 0.5, 0.5\n"
		"  }\n"
		"}\n"
		"\n"
		"q4m/remote\n"
		"{\n"
		"  {\n"
		"    remoteRenderMap 256 256\n"
		"    scale -1, -1\n"
		"    translate 1, 1\n"
		"  }\n"
		"}\n"
		"\n"
		"q4m/currentrender_pass1\n"
		"{\n"
		"  translucent\n"
		"  sort medium\n"
		"  {\n"
		"    blend blend\n"
		"    map _currentRender\n"
		"    red 0.85\n"
		"    green 0.75\n"
		"    blue 1.0\n"
		"    alpha 0.75\n"
		"  }\n"
		"}\n"
		"\n"
		"q4m/currentrender_test\n"
		"{\n"
		"  translucent\n"
		"  sort postProcess\n"
		"  {\n"
		"    blend blend\n"
		"    map _currentRender\n"
		"    red 0.65\n"
		"    green 1.0\n"
		"    blue 0.80\n"
		"    alpha 0.85\n"
		"  }\n"
		"}\n"
		"\n"
		"q4m/particle_soft\n"
		"{\n"
		"  translucent\n"
		"  twoSided\n"
		"  sort far\n"
		"  {\n"
		"    blend blend\n"
		"    map textures/q4m/particle.tga\n"
		"    vertexColor\n"
		"  }\n"
		"}\n"
		"\n"
		"q4m/beam\n"
		"{\n"
		"  translucent\n"
		"  twoSided\n"
		"  sort far\n"
		"  {\n"
		"    blend add\n"
		"    map textures/q4m/beam.tga\n"
		"    vertexColor\n"
		"  }\n"
		"}\n"
		"\n"
		"q4m/portal_sky\n"
		"{\n"
		"  portalSky\n"
		"}\n"
		"\n"
		"q4m/bright_red\n"
		"{\n"
		"  {\n"
		"    map textures/q4m/bright_red.tga\n"
		"  }\n"
		"}\n"
		"\n"
		"q4m/bright_blue\n"
		"{\n"
		"  {\n"
		"    map textures/q4m/bright_blue.tga\n"
		"  }\n"
		"}\n"
		"\n"
		"q4m/gui\n"
		"{\n"
		"  {\n"
		"    blend blend\n"
		"    nopicmip\n"
		"    linear\n"
		"    map textures/q4m/checker.tga\n"
		"    colored\n"
		"  }\n"
		"}\n"
		"\n"
		"q4m/sky\n"
		"{\n"
		"  {\n"
		"    texgen skybox\n"
		"    cubeMap textures/q4m/sky\n"
		"  }\n"
		"}\n"
		"\n"
		"q4m/dxt1\n"
		"{\n"
		"  {\n"
		"    nopicmip\n"
		"    linear\n"
		"    map textures/q4m/bc1_test.dds\n"
		"    colored\n"
		"  }\n"
		"}\n"
		"\n"
		"q4m/dxt5\n"
		"{\n"
		"  {\n"
		"    blend blend\n"
		"    nopicmip\n"
		"    linear\n"
		"    map textures/q4m/bc3_test.dds\n"
		"    colored\n"
		"  }\n"
		"}\n"
		"\n"
		"q4m/scratch\n"
		"{\n"
		"  {\n"
		"    nopicmip\n"
		"    linear\n"
		"    map _scratch\n"
		"  }\n"
		"}\n"
		"\n"
		"q4m/glossy\n"
		"{\n"
		"  diffusemap textures/q4m/glossy_d.tga\n"
		"  bumpmap textures/q4m/wall_local.tga\n"
		"  specularmap textures/q4m/glossy_s.tga\n"
		"}\n"
		"\n"
		"q4m/decal\n"
		"{\n"
		"  polygonOffset\n"
		"  translucent\n"
		"  {\n"
		"    blend blend\n"
		"    map textures/q4m/checker.tga\n"
		"  }\n"
		"}\n"
		"\n"
		"q4m/decal_sub_vc\n"
		"{\n"
		"  polygonOffset\n"
		"  discrete\n"
		"  sort decal\n"
		"  noShadows\n"
		"  translucent\n"
		"  {\n"
		"    blend gl_zero, gl_one_minus_src_color\n"
		"    map textures/q4m/decal_cyan_on_black.tga\n"
		"    vertexColor\n"
		"  }\n"
		"}\n"
		"\n"
		"q4m/decal_add_vc\n"
		"{\n"
		"  polygonOffset\n"
		"  discrete\n"
		"  sort decal\n"
		"  noShadows\n"
		"  translucent\n"
		"  {\n"
		"    blend add\n"
		"    map textures/q4m/decal_cyan_on_black.tga\n"
		"    vertexColor\n"
		"  }\n"
		"}\n"
		"\n"
		"q4m/dst_alpha_glow\n"
		"{\n"
		"  translucent\n"
		"  {\n"
		"    maskcolor\n"
		"    map textures/q4m/particle.tga\n"
		"  }\n"
		"  {\n"
		"    blend gl_dst_alpha, gl_one\n"
		"    map textures/q4m/decal_cyan_on_black.tga\n"
		"  }\n"
		"}\n"
		"\n"
		"q4m/src_color_add\n"
		"{\n"
		"  translucent\n"
		"  {\n"
		"    blend gl_src_color, gl_one\n"
		"    map textures/q4m/decal_cyan_on_black.tga\n"
		"  }\n"
		"}\n"
		"\n"
		"q4m/pmskin_blend\n"
		"{\n"
		"  translucent\n"
		"  {\n"
		"    blend gl_dst_color, gl_one_minus_src_alpha\n"
		"    map textures/q4m/armor_seams_d.tga\n"
		"  }\n"
		"}\n"
		"\n"
		"q4m/armor_seams\n"
		"{\n"
		"  diffusemap textures/q4m/armor_seams_d.tga\n"
		"  bumpmap textures/q4m/wall_local.tga\n"
		"  specularmap textures/q4m/wall_s.tga\n"
		"}\n"
		"\n"
		"q4m/armor_bright_mp\n"
		"{\n"
		"  diffusemap textures/q4m/armor_seams_d.tga\n"
		"  bumpmap textures/q4m/wall_local.tga\n"
		"  specularmap textures/q4m/wall_s.tga\n"
		"  {\n"
		"    blend add\n"
		"    map textures/q4m/armor_bright_glow.tga\n"
		"  }\n"
		"}\n"
		"\n"
		"models/weapons/mp_guns/w_test_mat\n"
		"{\n"
		"  diffusemap textures/q4m/wall_d.tga\n"
		"  bumpmap textures/q4m/wall_local.tga\n"
		"  specularmap textures/q4m/wall_s.tga\n"
		"}\n"
		"\n"
		"models/characters/marine/eyes\n"
		"{\n"
		"  diffusemap textures/q4m/wall_d.tga\n"
		"  bumpmap textures/q4m/wall_local.tga\n"
		"  specularmap textures/q4m/wall_s.tga\n"
		"}\n"
		"\n"
		"lights/q4m_point\n"
		"{\n"
		"  lightFalloffImage textures/q4m/falloff.tga\n"
		"  {\n"
		"    map textures/q4m/light_proj.tga\n"
		"    colored\n"
		"    zeroClamp\n"
		"  }\n"
		"}\n"
		"\n"
		"lights/q4m_projected\n"
		"{\n"
		"  lightFalloffImage textures/q4m/falloff.tga\n"
		"  {\n"
		"    map textures/q4m/light_proj.tga\n"
		"    colored\n"
		"    zeroClamp\n"
		"  }\n"
		"}\n"
		"\n"
		"lights/q4m_ambient\n"
		"{\n"
		"  ambientLight\n"
		"  lightFalloffImage textures/q4m/falloff.tga\n"
		"  {\n"
		"    forceHighQuality\n"
		"    map textures/q4m/light_proj.tga\n"
		"    colored\n"
		"    zeroClamp\n"
		"  }\n"
		"}\n";

	entries.push_back( { "materials/q4m_fixture.mtr", MakeTextBytes( mtr ) } );

	entries.push_back( { "textures/q4m/wall_d.tga", MakeCheckerTga( 64, 180, 170, 160, 110, 105, 100, false ) } );
	entries.push_back( { "textures/q4m/wall_local.tga", MakeSolidTga( 64, 128, 128, 255, 255 ) } );
	entries.push_back( { "textures/q4m/haze_local.tga", MakeRippleNormalTga( 64 ) } );
	entries.push_back( { "textures/q4m/wall_s.tga", MakeSolidTga( 64, 200, 200, 200, 255 ) } );
	entries.push_back( { "textures/q4m/glossy_d.tga", MakeSolidTga( 64, 72, 76, 84, 255 ) } );
	entries.push_back( { "textures/q4m/glossy_s.tga", MakeSolidTga( 64, 255, 255, 255, 255 ) } );
	entries.push_back( { "textures/q4m/falloff.tga", MakeFalloffTga( 64, 8 ) } );
	entries.push_back( { "textures/q4m/light_proj.tga", MakeLightProjTga( 64 ) } );
	entries.push_back( { "textures/q4m/checker.tga", MakeCheckerTga( 64, 240, 240, 240, 24, 32, 48, false ) } );
	entries.push_back( { "textures/q4m/alphatest.tga", MakeCheckerTga( 64, 220, 220, 64, 32, 32, 32, true ) } );
	entries.push_back( { "textures/q4m/fog.tga", MakeFogTga( 64 ) } );
	entries.push_back( { "textures/q4m/particle.tga", MakeParticleTga( 64 ) } );
	entries.push_back( { "textures/q4m/beam.tga", MakeBeamTga( 64 ) } );
	entries.push_back( { "textures/q4m/blend_proj.tga", MakeBlendProjTga( 64 ) } );
	entries.push_back( { "textures/q4m/bright_red.tga", MakeSolidTga( 32, 240, 32, 32, 255 ) } );
	entries.push_back( { "textures/q4m/bright_blue.tga", MakeSolidTga( 32, 48, 128, 245, 255 ) } );
	entries.push_back( { "textures/q4m/decal_cyan_on_black.tga", MakeCyanOnBlackTga( 64 ) } );
	entries.push_back( { "textures/q4m/armor_seams_d.tga", MakeArmorSeamsTga( 64 ) } );
	entries.push_back( { "textures/q4m/armor_bright_glow.tga", MakeArmorBrightGlowTga( 64 ) } );

	const std::string fx =
		"effect effects/q4m_particles.fx\n"
		"{\n"
		"  size 256\n"
		"  spawner \"q4m_soft_sprites\"\n"
		"  {\n"
		"    count 4, 4\n"
		"    duration 5.0, 5.0\n"
		"    sprite\n"
		"    {\n"
		"      duration 5.0, 5.0\n"
		"      material \"q4m/particle_soft\"\n"
		"      start\n"
		"      {\n"
		"        position { box -12, -45, -18, 12, 45, 18 }\n"
		"        size { point 75, 75 }\n"
		"        tint { point 1.0, 0.72, 0.25 }\n"
		"        fade { point 0.95 }\n"
		"      }\n"
		"    }\n"
		"  }\n"
		"  spawner \"q4m_beam_line\"\n"
		"  {\n"
		"    count 1, 1\n"
		"    duration 5.0, 5.0\n"
		"    line\n"
		"    {\n"
		"      duration 5.0, 5.0\n"
		"      material \"q4m/beam\"\n"
		"      start\n"
		"      {\n"
		"        position { point 0, -100, 40 }\n"
		"        size { point 20 }\n"
		"        length { point 0, 200, 0 }\n"
		"        tint { point 0.25, 0.95, 1.0 }\n"
		"        fade { point 1.0 }\n"
		"      }\n"
		"    }\n"
		"  }\n"
		"}\n";
	entries.push_back( { "effects/q4m_particles.fx", MakeTextBytes( fx ) } );

	entries.push_back( { "textures/q4m/sky_px.tga", MakeSolidTga( 32, 220, 60, 60, 255 ) } );
	entries.push_back( { "textures/q4m/sky_nx.tga", MakeSolidTga( 32, 60, 220, 60, 255 ) } );
	entries.push_back( { "textures/q4m/sky_py.tga", MakeSolidTga( 32, 60, 60, 220, 255 ) } );
	entries.push_back( { "textures/q4m/sky_ny.tga", MakeSolidTga( 32, 220, 220, 60, 255 ) } );
	entries.push_back( { "textures/q4m/sky_pz.tga", MakeSolidTga( 32, 60, 220, 220, 255 ) } );
	entries.push_back( { "textures/q4m/sky_nz.tga", MakeSolidTga( 32, 220, 60, 220, 255 ) } );

	const uint16_t kBc1Rgb565_247_65_33 = 0xF204u;
	const uint16_t kBc3Rgb565_33_195_247 = 0x261Eu;
	entries.push_back( { "textures/q4m/bc1_test.dds", MakeSolidBCnDDS( 64, false, kBc1Rgb565_247_65_33 ) } );
	entries.push_back( { "textures/q4m/bc3_test.dds", MakeSolidBCnDDS( 64, true, kBc3Rgb565_33_195_247 ) } );

	const std::string gui =
		"windowDef Desktop\n"
		"{\n"
		"  rect      0, 0, 640, 480\n"
		"  menugui   1\n"
		"  backcolor 0.08, 0.12, 0.18, 1\n"
		"\n"
		"  windowDef HeaderBar\n"
		"  {\n"
		"    rect      20, 16, 600, 64\n"
		"    backcolor 0.14, 0.22, 0.34, 1\n"
		"    bordercolor 0.45, 0.72, 0.95, 1\n"
		"    bordersize 2\n"
		"    text      \"Q4-METAL FIXTURE TEST\"\n"
		"    font      \"fonts/marine\"\n"
		"    textscale 0.55\n"
		"    textalign 1\n"
		"    textaligny 14\n"
		"    forecolor 1, 1, 1, 1\n"
		"  }\n"
		"\n"
		"  windowDef CheckerQuad\n"
		"  {\n"
		"    rect       20, 110, 90, 220\n"
		"    background \"q4m/gui\"\n"
		"    matcolor   1, 1, 1, 1\n"
		"  }\n"
		"\n"
		"  windowDef BC1Quad\n"
		"  {\n"
		"    rect       120, 140, 180, 180\n"
		"    background \"q4m/dxt1\"\n"
		"    matcolor   1, 1, 1, 1\n"
		"  }\n"
		"\n"
		"  windowDef BC3Quad\n"
		"  {\n"
		"    rect       340, 140, 180, 180\n"
		"    background \"q4m/dxt5\"\n"
		"    matcolor   1, 1, 1, 1\n"
		"  }\n"
		"\n"
		"  windowDef FooterBar\n"
		"  {\n"
		"    rect      20, 360, 600, 96\n"
		"    backcolor 0.10, 0.18, 0.14, 1\n"
		"    text      \"METAL 3 NATIVE 2D + BCN VERIFICATION\"\n"
		"    font      \"fonts/lowpixel\"\n"
		"    textscale 0.42\n"
		"    textalign 1\n"
		"    textaligny 28\n"
		"    forecolor 0.92, 0.96, 0.85, 1\n"
		"  }\n"
		"}\n";

	entries.push_back( { "guis/q4m_test.gui", MakeTextBytes( gui ) } );
	entries.push_back( { "glprogs/heatHaze.vfp", MakeTextBytes( "!!ARBvp1.0\nEND\n" ) } );
	entries.push_back( { "glprogs/arbFP1_Glass.vfp", MakeTextBytes( "!!ARBfp1.0\nEND\n" ) } );
	entries.push_back( { "glprogs/bumpyEnvironment.vfp", MakeTextBytes( "!!ARBvp1.0\nEND\n" ) } );
	entries.push_back( { "glprogs/monochrome.vfp", MakeTextBytes( "!!ARBfp1.0\nEND\n" ) } );

	const std::string mapDefs =
		"mapDef mp/q4m_unflagged\n{\n\t\"name\" \"Q4M Unflagged\"\n}\n"
		"mapDef mp/q4m_hidden\n{\n\t\"name\" \"Q4M Hidden\"\n\t\"DM\" \"0\"\n}\n"
		"mapDef mp/q4m_flagged\n{\n\t\"name\" \"Q4M Flagged\"\n\t\"CTF\" \"1\"\n}\n"
		"mapDef game/q4m_campaign\n{\n\t\"name\" \"Q4M Campaign\"\n}\n";
	entries.push_back( { "def/q4m_maps.def", MakeTextBytes( mapDefs ) } );
	for ( const char *map : { "mp/q4m_unflagged", "mp/q4m_hidden", "mp/q4m_flagged", "game/q4m_campaign" } ) {
		entries.push_back( { std::string( "maps/" ) + map + ".map", MakeTextBytes( "Version 3\n" ) } );
	}

	const fs::path fixturePk4 = q4baseDir / "zz_q4mfixture.pk4";
	if ( !WriteStoredZip( fixturePk4, entries ) ) {
		return 1;
	}

	const fs::path cfgPath = q4baseDir / "autoexec_q4m.cfg";
	if ( !WriteTextFile( cfgPath,
		"wait 60\n"
		"toggleconsole\n"
		"echo q4-metal smoke console check\n"
		"wait 60\n"
		"toggleconsole\n"
		"testGUI guis/q4m_test.gui\n"
		"wait 180\n"
		"quit\n" ) ) {
		return 1;
	}

	const fs::path mapsCfgPath = q4baseDir / "q4m_maps.cfg";
	if ( !WriteTextFile( mapsCfgPath, "mapdb list\nlistMaps\nwait 10\nquit\n" ) ) {
		return 1;
	}

	std::string soakCfg;
	soakCfg += "r_softParticles 1\n";
	for ( int sh = 1; sh >= 0; --sh ) {
		soakCfg += "r_shadows " + std::to_string( sh ) + "\n";
		for ( int sc = 0; sc < 11; ++sc ) {
			soakCfg += "q4mTestScene " + std::to_string( sc ) + "\n";
		}
	}
	soakCfg += "r_shadows 1\n";
	soakCfg += "r_gamma 0.8\n";
	soakCfg += "q4mTestScene 8\n";
	soakCfg += "r_gamma 1.4\n";
	soakCfg += "q4mTestScene 8\n";
	soakCfg += "r_gamma 1.0\n";
	soakCfg += "r_softParticles 0\n";
	soakCfg += "q4mTestScene 6\n";
	soakCfg += "r_softParticles 1\n";
	soakCfg += "r_showTris 1\n";
	soakCfg += "q4mTestScene 0\n";
	soakCfg += "r_showTris 0\n";
	soakCfg += "r_showShadows 1\n";
	soakCfg += "q4mTestScene 0\n";
	soakCfg += "r_showShadows 0\n";
	soakCfg += "r_showLightCount 1\n";
	soakCfg += "q4mTestScene 1\n";
	soakCfg += "r_showLightCount 0\n";
	for ( int i = 0; i < 20; ++i ) {
		soakCfg += "wait 55\nvid_restart\n";
		if ( i < 18 && ( i % 2 ) == 0 ) {
			const int k = i / 2;
			soakCfg += "r_shadows " + std::to_string( k & 1 ) + "\n";
			soakCfg += "q4mTestScene " + std::to_string( k % 9 ) + "\n";
		}
	}
	soakCfg += "r_shadows 1\nq4mTestScene 8\nwait 55\nquit\n";
	const fs::path soakPath = q4baseDir / "q4m_soak.cfg";
	if ( !WriteTextFile( soakPath, soakCfg ) ) {
		return 1;
	}

	const fs::path shotPath = q4baseDir / "q4m_shot.cfg";
	if ( !WriteTextFile( shotPath,
		"disconnect\n"
		"wait 40\n"
		"screenshot \"screenshots/q4m_mainmenu.png\"\n"
		"wait 10\n"
		"toggleconsole\n"
		"echo Q4-METAL CONSOLE VERIFICATION LINE 1\n"
		"echo Q4-METAL CONSOLE VERIFICATION LINE 2\n"
		"echo Q4-METAL CONSOLE VERIFICATION LINE 3\n"
		"wait 20\n"
		"screenshot \"screenshots/q4m_console.png\"\n"
		"wait 10\n"
		"toggleconsole\n"
		"testGUI guis/q4m_test.gui\n"
		"wait 30\n"
		"screenshot \"screenshots/q4m_gui.png\"\n"
		"wait 10\n"
		"q4m_testCopyRender \"screenshots/q4m_copy.png\" \"screenshots/q4m_copy_crop.png\"\n"
		"wait 10\n"
		"r_shadows 1\n"
		"r_softParticles 1\n"
		"r_skipSpecular 0\n"
		"q4mTestScene 0 \"screenshots/q4m_scene0.png\"\n"
		"rendererGpuTimerSelfTest\n"
		"r_screenFraction 50\n"
		"q4mTestScene 6 \"screenshots/q4m_scaled.png\"\n"
		"r_screenFraction 100\n"
		"r_skipSpecular 1\n"
		"q4mTestScene 0 \"screenshots/q4m_scene0_nospec.png\"\n"
		"r_skipSpecular 0\n"
		"r_shadows 0\n"
		"q4mTestScene 0 \"screenshots/q4m_scene0_noshadow.png\"\n"
		"r_shadows 1\n"
		"q4mTestScene 1 \"screenshots/q4m_scene1.png\"\n"
		"q4mTestScene 2 \"screenshots/q4m_scene2.png\"\n"
		"q4mTestScene 3 \"screenshots/q4m_scene3.png\"\n"
		"r_shadows 0\n"
		"q4mTestScene 3 \"screenshots/q4m_scene3_noshadow.png\"\n"
		"r_shadows 1\n"
		"r_skipFogLights 0\n"
		"r_skipBlendLights 0\n"
		"q4mTestScene 4 \"screenshots/q4m_scene4.png\"\n"
		"r_skipFogLights 1\n"
		"q4mTestScene 4 \"screenshots/q4m_scene4_nofog.png\"\n"
		"r_skipFogLights 0\n"
		"r_skipBlendLights 1\n"
		"q4mTestScene 4 \"screenshots/q4m_scene4_noblend.png\"\n"
		"r_skipBlendLights 0\n"
		"r_skipSubviews 0\n"
		"q4mTestScene 5 \"screenshots/q4m_scene5.png\"\n"
		"r_skipSubviews 1\n"
		"q4mTestScene 5 \"screenshots/q4m_scene5_nosubview.png\"\n"
		"r_skipSubviews 0\n"
		"r_softParticles 1\n"
		"q4mTestScene 6 \"screenshots/q4m_scene6.png\"\n"
		"q4mTestScene 6 \"screenshots/q4m_scene6_crop.png\" crop\n"
		"r_softParticles 0\n"
		"q4mTestScene 6 \"screenshots/q4m_scene6_nosoft.png\"\n"
		"q4mTestScene 6 \"screenshots/q4m_scene6_crop_nosoft.png\" crop\n"
		"r_softParticles 1\n"
		"q4mTestScene 7 \"screenshots/q4m_scene7.png\"\n"
		"r_skipNewAmbient 0\n"
		"r_skipPostProcess 0\n"
		"q4mTestScene 8 \"screenshots/q4m_scene8.png\"\n"
		"r_skipNewAmbient 1\n"
		"r_skipPostProcess 1\n"
		"q4mTestScene 8 \"screenshots/q4m_scene8_nohaze.png\"\n"
		"r_skipNewAmbient 0\n"
		"r_skipPostProcess 0\n"
		"q4mTestScene 9 \"screenshots/q4m_scene9.png\"\n"
		"r_skipPlayerVisibilityEffects 0\n"
		"q4mTestScene 10 \"screenshots/q4m_scene10.png\"\n"
		"q4mTestScene 10 \"screenshots/q4m_scene10_outline.png\" outline\n"
		"q4mTestScene 10 \"screenshots/q4m_scene10_rimlight.png\" rimlight\n"
		"r_skipPlayerVisibilityEffects 1\n"
		"q4mTestScene 10 \"screenshots/q4m_scene10_skipvis.png\"\n"
		"r_skipPlayerVisibilityEffects 0\n"
		"r_gamma 0.8\n"
		"q4mTestScene 0 \"screenshots/q4m_gamma08.png\"\n"
		"r_gamma 1.0\n"
		"q4mTestScene 0 \"screenshots/q4m_gamma10.png\"\n"
		"r_gamma 1.4\n"
		"q4mTestScene 0 \"screenshots/q4m_gamma14.png\"\n"
		"r_gamma 1.0\n"
		"wait 10\n"
		"quit\n" ) ) {
		return 1;
	}

	const fs::path gammaFbPath = q4baseDir / "q4m_gamma_fb.cfg";
	if ( !WriteTextFile( gammaFbPath,
		"wait 20\n"
		"r_shadows 1\n"
		"r_skipSpecular 0\n"
		"r_gamma 0.8\n"
		"q4mTestScene 0 \"screenshots/q4m_gamma08_fb.png\"\n"
		"r_gamma 1.0\n"
		"q4mTestScene 0 \"screenshots/q4m_gamma10_fb.png\"\n"
		"r_gamma 1.4\n"
		"q4mTestScene 0 \"screenshots/q4m_gamma14_fb.png\"\n"
		"r_gamma 1.0\n"
		"wait 10\n"
		"quit\n" ) ) {
		return 1;
	}

	const fs::path pakPath = q4baseDir / "pak001.pk4";
	if ( !WriteStoredZip( pakPath, {} ) ) {
		std::fprintf( stderr, "q4mfixture: failed to write %s\n", pakPath.string().c_str() );
		return 1;
	}

	std::printf( "q4mfixture: wrote %s (%zu entries), %s, %s, %s, and %s\n",
		fixturePk4.string().c_str(), entries.size(),
		cfgPath.string().c_str(), soakPath.string().c_str(),
		shotPath.string().c_str(), pakPath.string().c_str() );
	return 0;
}
