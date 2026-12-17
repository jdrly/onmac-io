#include <algorithm>
#include <cassert>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <map>
#include <string>
#include <vector>

using byte = unsigned char;

#define BASE_GAMEDIR "q4base"
#define OPENQ4_GAMEDIR "baseoq4"

enum declType_t {
	DECL_TABLE = 0,
	DECL_MATERIAL,
	DECL_ENTITYDEF,
	DECL_SKIN,
	DECL_MAX_TYPES
};

template <typename T>
struct idList : std::vector<T> {
	int Num() const { return static_cast<int>( this->size() ); }
	int FindIndex( T value ) const {
		auto it = std::find( this->begin(), this->end(), value );
		return it == this->end() ? -1 : static_cast<int>( it - this->begin() );
	}
};

struct idStr {
	static bool CheckExtension( const char *file, const char *extension ) {
		const char *dot = strrchr( file, '.' );
		return dot && !Icmp( dot, extension );
	}
	std::string s;
	idStr() = default;
	idStr( const char *p ) : s( p ? p : "" ) {}
	const char *c_str() const { return s.c_str(); }
	bool IsEmpty() const { return s.empty(); }
	void Clear() { s.clear(); }
	int Icmp( const char *o ) const { return Icmp( s.c_str(), o ? o : "" ); }
	int Icmp( const idStr &o ) const { return Icmp( s.c_str(), o.s.c_str() ); }
	static int Icmp( const char *a, const char *b ) {
		if ( !a ) a = "";
		if ( !b ) b = "";
		while ( *a && *b ) {
			char ca = ( *a >= 'A' && *a <= 'Z' ) ? static_cast<char>( *a - 'A' + 'a' ) : *a;
			char cb = ( *b >= 'A' && *b <= 'Z' ) ? static_cast<char>( *b - 'A' + 'a' ) : *b;
			if ( ca != cb ) return ca - cb;
			++a;
			++b;
		}
		return static_cast<unsigned char>( *a ) - static_cast<unsigned char>( *b );
	}
};

template <typename T>
static inline T Max( T a, T b ) { return a > b ? a : b; }

template <typename T>
struct idHashTable {
	std::map<std::string, T> m;
	bool Get( const char *key, T **out ) {
		auto it = m.find( key ? key : "" );
		if ( it == m.end() ) return false;
		if ( out ) *out = &it->second;
		return true;
	}
	void Set( const char *key, const T &val ) {
		m[ key ? key : "" ] = val;
	}
};

struct FakeDecl {
	declType_t type;
	int index;
	std::string name;
	std::string fileName;
	int lineNum;
	bool implicit;
	bool retailHidden;
	std::string shadowFile;
	int shadowLine;

	declType_t GetType() const { return type; }
	int Index() const { return index; }
	const char *GetName() const { return name.c_str(); }
	const char *GetFileName() const { return fileName.c_str(); }
	int GetLineNum() const { return lineNum; }
	bool IsImplicit() const { return implicit; }
};

using idDecl = FakeDecl;

struct FakeDeclManager {
	std::vector<FakeDecl> decls[DECL_MAX_TYPES];
	int GetNumDeclTypes() const { return DECL_MAX_TYPES; }
	int GetNumDecls( declType_t t ) const { return static_cast<int>( decls[t].size() ); }
	const idDecl *DeclByIndex( declType_t t, int idx, bool = true ) const {
		if ( idx < 0 || idx >= static_cast<int>( decls[t].size() ) ) return nullptr;
		return &decls[t][idx];
	}
	const char *GetDeclNameFromType( declType_t t ) const {
		switch ( t ) {
			case DECL_TABLE: return "table";
			case DECL_MATERIAL: return "material";
			case DECL_ENTITYDEF: return "entityDef";
			case DECL_SKIN: return "skin";
			default: return "unknown";
		}
	}
};

static FakeDeclManager g_declMgr;
static FakeDeclManager *declManager = &g_declMgr;

struct FakeCVarSystem {
	std::map<std::string, std::string> vals;
	const char *GetCVarString( const char *k ) const {
		auto it = vals.find( k ? k : "" );
		return it != vals.end() ? it->second.c_str() : "";
	}
};
static FakeCVarSystem g_cvarSys;
static FakeCVarSystem *cvarSystem = &g_cvarSys;

struct FakeCommon {
	void Printf( const char *, ... ) {}
};
static FakeCommon g_common;
static FakeCommon *common = &g_common;

struct FakeDebugCVar {
	int GetInteger() const { return 0; }
};
static FakeDebugCVar net_retailDemoDebug;

static std::map<std::string, std::string> g_fileGameDirs;

static bool FS_IsProtectedDownloadPakChecksum( int checksum ) {
	return static_cast<unsigned int>( checksum ) == 0xf5bf4e0c;
}

static bool FS_FilePack( const char *fileName, int &checksum, idStr &gameDir ) {
	auto it = g_fileGameDirs.find( fileName ? fileName : "" );
	if ( it == g_fileGameDirs.end() ) return false;
	checksum = it->first == "def/addon.def" ? 42 : 0x12345678;
	if ( it->first == "def/player.def" ) checksum = static_cast<int>( 0xf5bf4e0c );
	gameDir = it->second.c_str();
	return true;
}

static bool DeclManager_ShadowedSource( declType_t type, int index, idStr &fileName, int &line ) {
	const FakeDecl *d = g_declMgr.DeclByIndex( type, index, false );
	if ( !d || d->shadowFile.empty() ) return false;
	fileName = d->shadowFile.c_str();
	line = d->shadowLine;
	return true;
}

static bool DeclManager_IsRetailHiddenDecl( declType_t type, int index ) {
	const FakeDecl *d = g_declMgr.DeclByIndex( type, index, false );
	return !d || d->implicit || d->retailHidden;
}

namespace openq4_retail {

struct retailNetDemo_t {
	idStr fsGame;
	idStr fsGameBase;
	idList<int> pakChecksums;
};

namespace {
@PRODUCTION_DECL_REMAP_STRUCT@
}

@PRODUCTION_BUILD_DECL_REMAP@

}

int main() {
	g_fileGameDirs["def/openq4_extra.def"] = "baseoq4";
	g_fileGameDirs["def/player.def"] = "q4base";
	g_fileGameDirs["def/weapons.def"] = "q4base";
	g_fileGameDirs["def/q4mp_ext.def"] = "q4mp";
	g_fileGameDirs["def/q4max_ext.def"] = "q4max";

	auto addDecl = []( declType_t t, const char *name, const char *file, int line, bool impl = false, const char *sfile = "", int sline = 0, bool hidden = false ) {
		FakeDecl d;
		d.type = t;
		d.index = static_cast<int>( g_declMgr.decls[t].size() );
		d.name = name;
		d.fileName = file;
		d.lineNum = line;
		d.implicit = impl;
		d.retailHidden = hidden;
		d.shadowFile = sfile;
		d.shadowLine = sline;
		g_declMgr.decls[t].push_back( d );
		return d.index;
	};

	const int idxOpenQ4Only = addDecl( DECL_ENTITYDEF, "openq4_bot", "def/openq4_extra.def", 10 );
	const int idxShadowed = addDecl( DECL_ENTITYDEF, "player_marine_mp", "def/openq4_extra.def", 20, false, "def/player.def", 50 );
	const int idxWorld = addDecl( DECL_ENTITYDEF, "worldspawn", "def/player.def", 10 );
	const int idxImplicit = addDecl( DECL_ENTITYDEF, "_implicit", "def/player.def", 60, true );
	const int idxLayered = addDecl( DECL_ENTITYDEF, "aas32_layered", "def/player.def", 70, false, "", 0, true );
	const int idxWeapon = addDecl( DECL_ENTITYDEF, "weapon_blaster", "def/weapons.def", 5 );
	const int idxQ4MP = addDecl( DECL_ENTITYDEF, "mp_item", "def/q4mp_ext.def", 1 );
	const int idxQ4Max = addDecl( DECL_ENTITYDEF, "q4max_item", "def/q4max_ext.def", 1 );

	assert( openq4_retail::RemapDeclIndex( DECL_ENTITYDEF, idxWeapon ) == idxWeapon );
	assert( openq4_retail::ReverseDeclIndex( DECL_ENTITYDEF, idxWeapon ) == idxWeapon );

	openq4_retail::BuildDeclRemapForGame( "q4mp", "" );
	assert( openq4_retail::DeclRemapActive() );
	assert( openq4_retail::RetailDeclCount( DECL_ENTITYDEF ) == 4 );
	assert( openq4_retail::RemapDeclIndex( DECL_ENTITYDEF, 0 ) == idxWorld );
	assert( openq4_retail::RemapDeclIndex( DECL_ENTITYDEF, 1 ) == idxShadowed );
	assert( openq4_retail::RemapDeclIndex( DECL_ENTITYDEF, 2 ) == idxWeapon );
	assert( openq4_retail::RemapDeclIndex( DECL_ENTITYDEF, 3 ) == idxQ4MP );
	assert( openq4_retail::RemapDeclIndex( DECL_ENTITYDEF, 4 ) == -1 );

	assert( openq4_retail::ReverseDeclIndex( DECL_ENTITYDEF, idxWorld ) == 0 );
	assert( openq4_retail::ReverseDeclIndex( DECL_ENTITYDEF, idxShadowed ) == 1 );
	assert( openq4_retail::ReverseDeclIndex( DECL_ENTITYDEF, idxWeapon ) == 2 );
	assert( openq4_retail::ReverseDeclIndex( DECL_ENTITYDEF, idxQ4MP ) == 3 );
	assert( openq4_retail::ReverseDeclIndex( DECL_ENTITYDEF, idxOpenQ4Only ) == -1 );
	assert( openq4_retail::ReverseDeclIndex( DECL_ENTITYDEF, idxImplicit ) == -1 );
	assert( openq4_retail::ReverseDeclIndex( DECL_ENTITYDEF, idxLayered ) == -1 );
	assert( openq4_retail::ReverseDeclIndex( DECL_ENTITYDEF, idxQ4Max ) == -1 );
	assert( openq4_retail::ReverseDeclIndex( DECL_ENTITYDEF, -1 ) == -1 );
	assert( openq4_retail::ReverseDeclIndex( DECL_ENTITYDEF, 999 ) == -1 );

	for ( int r = 0; r < openq4_retail::RetailDeclCount( DECL_ENTITYDEF ); ++r ) {
		const int local = openq4_retail::RemapDeclIndex( DECL_ENTITYDEF, r );
		assert( local >= 0 );
		assert( openq4_retail::ReverseDeclIndex( DECL_ENTITYDEF, local ) == r );
	}

	openq4_retail::BuildDeclRemapForGame( "q4max", "q4mp" );
	assert( openq4_retail::RetailDeclCount( DECL_ENTITYDEF ) == 5 );
	assert( openq4_retail::ReverseDeclIndex( DECL_ENTITYDEF, idxQ4Max ) == 4 );
	assert( openq4_retail::ReverseDeclIndex( DECL_ENTITYDEF, idxQ4MP ) == 3 );
	assert( openq4_retail::ReverseDeclIndex( DECL_ENTITYDEF, idxOpenQ4Only ) == -1 );

	openq4_retail::BuildDeclRemapForGame( "baseoq4", "" );
	assert( openq4_retail::RetailDeclCount( DECL_ENTITYDEF ) == 3 );
	assert( openq4_retail::ReverseDeclIndex( DECL_ENTITYDEF, idxOpenQ4Only ) == -1 );

	g_cvarSys.vals["fs_game"] = "q4max";
	(void)cvarSystem;
	openq4_retail::BuildDeclRemapForGame( "", "" );
	assert( openq4_retail::RetailDeclCount( DECL_ENTITYDEF ) == 3 );
	assert( openq4_retail::ReverseDeclIndex( DECL_ENTITYDEF, idxQ4Max ) == -1 );
	assert( openq4_retail::ReverseDeclIndex( DECL_ENTITYDEF, idxQ4MP ) == -1 );

	g_fileGameDirs["def/addon.def"] = "q4base";
	const int addon = addDecl( DECL_ENTITYDEF, "addondef", "def/addon.def", 1 );
	openq4_retail::retailNetDemo_t demo;
	demo.fsGame = "q4max";
	demo.pakChecksums.push_back( 0x12345678 );
	openq4_retail::BuildDeclRemap( demo );
	assert( openq4_retail::ReverseDeclIndex( DECL_ENTITYDEF, addon ) == -1 );
	assert( openq4_retail::RemapDeclIndex( DECL_ENTITYDEF, 0 ) == idxWorld );
	assert( openq4_retail::RemapDeclIndex( DECL_ENTITYDEF, 1 ) == idxShadowed );
	assert( openq4_retail::RemapDeclIndex( DECL_ENTITYDEF, 3 ) == idxQ4Max );
	assert( openq4_retail::RemapDeclIndex( DECL_ENTITYDEF, 4 ) == -1 );
	openq4_retail::BuildDeclRemapForGame( "q4max", "" );
	assert( openq4_retail::RemapDeclIndex( DECL_ENTITYDEF, 4 ) == addon );

	openq4_retail::ClearDeclRemap();
	assert( !openq4_retail::DeclRemapActive() );
	assert( openq4_retail::ReverseDeclIndex( DECL_ENTITYDEF, idxOpenQ4Only ) == idxOpenQ4Only );

	std::printf( "ok retail-decl-remap-roundtrip\n" );
	return 0;
}
