#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Compiled production C++ and generated-UI behavioral tests for #212."""

from __future__ import annotations

import json
import os
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]


def _load_rui_json(path: Path) -> dict:
    raw = path.read_text(encoding="utf-8")
    stripped = re.sub(r"^\s*//.*$", "", raw, flags=re.M)
    return json.loads(stripped)


def _walk_nodes(node: dict):
    yield node
    for child in node.get("children", ()):
        yield from _walk_nodes(child)


def _compile_and_run(cpp_src: str, stem: str, extra_args: list[str] | None = None) -> subprocess.CompletedProcess[str]:
    compiler = os.environ.get("CXX") or shutil.which("clang++") or shutil.which("g++")
    if not compiler:
        raise unittest.SkipTest("no C++ compiler available")
    with tempfile.TemporaryDirectory(prefix=f"q4-i212-{stem}-") as tmp_dir:
        tmp = Path(tmp_dir)
        cpp_file = tmp / f"{stem}.cpp"
        exe_file = tmp / stem
        cpp_file.write_text(cpp_src, encoding="utf-8")
        cmd = [
            compiler,
            "-std=c++17",
            "-O2",
            "-Wall",
            "-Wextra",
            "-Wno-unused-variable",
            "-Wno-unused-function",
            *(extra_args or []),
            str(cpp_file),
            "-o",
            str(exe_file),
        ]
        comp = subprocess.run(cmd, capture_output=True, text=True)
        if comp.returncode != 0:
            raise AssertionError(f"compile failed for {stem}:\n{comp.stderr}")
        return subprocess.run([str(exe_file)], capture_output=True, text=True)


class TestIssue212(unittest.TestCase):
    def _require_src_root(self) -> Path:
        q4m_work = Path(os.environ.get("Q4M_WORK", str(REPO_ROOT / "work" / "q4m")))
        src_root = q4m_work / "src"
        if not (src_root / "src/game/Player.cpp").is_file():
            self.skipTest(f"openQ4 source not fetched at {src_root}")
        return src_root

    def test_compiled_q4m_sched_hoisting_and_hazards(self) -> None:
        cpp_src = r"""
#include <cassert>
#include <cstdio>
#include <cstring>
#include <vector>

#include "q4m_sched.h"

struct Builder {
	std::vector<q4m_segment_t> segs;
	std::vector<q4m_cmd_t> cmds;
	std::vector<q4m_cmd_t> uploads;

	uint32_t addSeg( uint32_t colorH, uint32_t clearMask, bool hasDraws,
	                 uint32_t w = 3840u, uint32_t h = 2160u, uint32_t samples = 1u ) {
		q4m_segment_t s;
		std::memset( &s, 0, sizeof( s ) );
		s.color_handle = colorH;
		if ( colorH != 0u ) {
			s.color_count = 1u;
			s.color_handles[ 0 ] = colorH;
		}
		s.clear_mask = clearMask;
		s.has_draws = hasDraws ? 1u : 0u;
		s.cmd_first = static_cast<uint32_t>( cmds.size() );
		s.width = w;
		s.height = h;
		s.samples = samples;
		segs.push_back( s );
		return static_cast<uint32_t>( segs.size() - 1u );
	}

	void addDrawTex( uint32_t segIdx, uint16_t tex0, uint16_t tex1 = 0u ) {
		q4m_cmd_t c;
		std::memset( &c, 0, sizeof( c ) );
		c.op = Q4M_CMD_DRAW_INDEXED;
		c.u.draw.count = 6u;
		c.u.draw.tex[ 0 ] = tex0;
		c.u.draw.tex[ 1 ] = tex1;
		cmds.push_back( c );
		segs[ segIdx ].cmd_count++;
		segs[ segIdx ].has_draws = 1u;
	}

	void addCopy( uint32_t segIdx, uint32_t dstH, bool isDepth = false ) {
		q4m_segment_t &s = segs[ segIdx ];
		assert( s.copy_count < Q4M_MAX_SEG_COPIES );
		q4m_seg_copy_t &cp = s.copies[ s.copy_count++ ];
		std::memset( &cp, 0, sizeof( cp ) );
		cp.dst_handle = dstH;
		cp.is_depth = isDepth ? 1u : 0u;
	}

	void addUpload( uint32_t segIdx, uint32_t imgH ) {
		q4m_cmd_t u;
		std::memset( &u, 0, sizeof( u ) );
		u.op = Q4M_CMD_UPLOAD_TEX;
		u.u.upload.seg_index = segIdx;
		u.u.upload.image_handle = imgH;
		uploads.push_back( u );
	}

	void run( std::vector<uint32_t> &order, std::vector<q4m_seg_plan_t> &plans ) {
		q4m_cmd_list_t list;
		std::memset( &list, 0, sizeof( list ) );
		list.segments = segs.data();
		list.seg_count = static_cast<uint32_t>( segs.size() );
		list.cmds = cmds.data();
		list.cmd_count = static_cast<uint32_t>( cmds.size() );
		list.uploads = uploads.data();
		list.upload_count = static_cast<uint32_t>( uploads.size() );
		order.resize( segs.size() );
		plans.resize( segs.size() );
		q4m_schedule_segments( &list, order.data(), plans.data() );
	}
};

static uint32_t countDefaultPasses( const Builder &b, const std::vector<uint32_t> &order,
                                    const std::vector<q4m_seg_plan_t> &plans ) {
	uint32_t passes = 0u;
	for ( size_t i = 0; i < order.size(); ++i ) {
		const q4m_segment_t &seg = b.segs[ order[ i ] ];
		const bool isDefault = ( seg.color_handle == 0u && seg.depth_handle == 0u );
		if ( isDefault && !plans[ i ].skip_encoder && !plans[ i ].merge_with_prev ) {
			passes++;
		}
	}
	return passes;
}

static size_t posOf( const std::vector<uint32_t> &order, uint32_t segIdx ) {
	for ( size_t i = 0; i < order.size(); ++i ) {
		if ( order[ i ] == segIdx ) return i;
	}
	assert( false );
	return 0;
}

int main() {
	{
		Builder b;
		uint32_t world = b.addSeg( 0u, Q4M_CLEAR_COLOR | Q4M_CLEAR_DEPTH, true );
		b.addDrawTex( world, 10u );
		for ( uint32_t i = 0; i < 17u; ++i ) {
			uint16_t layerTex = static_cast<uint16_t>( 100u + i );
			uint32_t off = b.addSeg( layerTex, Q4M_CLEAR_COLOR, true, 256u, 128u );
			b.addDrawTex( off, 20u );
			uint32_t comp = b.addSeg( 0u, 0u, true );
			b.addDrawTex( comp, layerTex );
		}
		std::vector<uint32_t> order;
		std::vector<q4m_seg_plan_t> plans;
		b.run( order, plans );
		assert( countDefaultPasses( b, order, plans ) == 1u );
		for ( uint32_t i = 0; i < 17u; ++i ) {
			assert( posOf( order, 1u + i * 2u ) < posOf( order, world ) );
		}
	}

	{
		Builder b;
		uint32_t off1 = b.addSeg( 100u, Q4M_CLEAR_COLOR, true, 128u, 128u );
		b.addDrawTex( off1, 10u );
		uint32_t d0 = b.addSeg( 0u, Q4M_CLEAR_COLOR, true );
		b.addDrawTex( d0, 100u );
		uint32_t d1 = b.addSeg( 0u, 0u, true );
		b.addDrawTex( d1, 11u );
		uint32_t off2 = b.addSeg( 100u, Q4M_CLEAR_COLOR, true, 128u, 128u );
		b.addDrawTex( off2, 12u );
		uint32_t d2 = b.addSeg( 0u, 0u, true );
		b.addDrawTex( d2, 100u );

		std::vector<uint32_t> order;
		std::vector<q4m_seg_plan_t> plans;
		b.run( order, plans );
		assert( posOf( order, off1 ) < posOf( order, d0 ) );
		assert( posOf( order, d0 ) < posOf( order, d1 ) );
		assert( posOf( order, d1 ) < posOf( order, off2 ) );
		assert( posOf( order, off2 ) < posOf( order, d2 ) );
		assert( countDefaultPasses( b, order, plans ) == 2u );
	}

	{
		Builder b;
		uint32_t d0 = b.addSeg( 0u, Q4M_CLEAR_COLOR, true );
		b.addDrawTex( d0, 10u );
		b.addCopy( d0, 200u, false );
		uint32_t d1 = b.addSeg( 0u, 0u, true );
		b.addDrawTex( d1, 11u );
		uint32_t blur = b.addSeg( 201u, Q4M_CLEAR_COLOR, true, 960u, 540u );
		b.addDrawTex( blur, 200u );
		uint32_t d2 = b.addSeg( 0u, 0u, true );
		b.addDrawTex( d2, 201u );

		std::vector<uint32_t> order;
		std::vector<q4m_seg_plan_t> plans;
		b.run( order, plans );
		assert( posOf( order, d0 ) < posOf( order, blur ) );
		assert( posOf( order, blur ) < posOf( order, d1 ) );
		assert( posOf( order, d1 ) < posOf( order, d2 ) );
		assert( countDefaultPasses( b, order, plans ) == 2u );
	}

	{
		Builder b;
		uint32_t world = b.addSeg( 0u, Q4M_CLEAR_COLOR, true );
		b.addDrawTex( world, 10u );
		uint32_t child = b.addSeg( 300u, Q4M_CLEAR_COLOR, true, 128u, 128u );
		b.addDrawTex( child, 20u );
		uint32_t parent = b.addSeg( 301u, Q4M_CLEAR_COLOR, true, 256u, 256u );
		b.addDrawTex( parent, 300u );
		uint32_t comp = b.addSeg( 0u, 0u, true );
		b.addDrawTex( comp, 301u );

		std::vector<uint32_t> order;
		std::vector<q4m_seg_plan_t> plans;
		b.run( order, plans );
		assert( posOf( order, child ) < posOf( order, parent ) );
		assert( posOf( order, parent ) < posOf( order, world ) );
		assert( countDefaultPasses( b, order, plans ) == 1u );
	}

	{
		Builder b;
		uint32_t d0 = b.addSeg( 0u, Q4M_CLEAR_COLOR, true );
		b.addDrawTex( d0, 400u );
		uint32_t d1 = b.addSeg( 0u, 0u, true );
		b.addUpload( d1, 400u );
		b.addDrawTex( d1, 400u );
		uint32_t off = b.addSeg( 401u, Q4M_CLEAR_COLOR, true, 128u, 128u );
		b.addDrawTex( off, 400u );

		std::vector<uint32_t> order;
		std::vector<q4m_seg_plan_t> plans;
		b.run( order, plans );
		assert( posOf( order, d1 ) < posOf( order, off ) );
		assert( countDefaultPasses( b, order, plans ) == 2u );
	}

	{
		Builder b;
		uint32_t d0 = b.addSeg( 0u, Q4M_CLEAR_COLOR, true );
		b.addDrawTex( d0, 10u );
		uint32_t off = b.addSeg( 5000u, Q4M_CLEAR_COLOR, true, 128u, 128u );
		b.addDrawTex( off, 20u );
		uint32_t d1 = b.addSeg( 0u, 0u, true );
		b.addDrawTex( d1, 5000u );

		std::vector<uint32_t> order;
		std::vector<q4m_seg_plan_t> plans;
		b.run( order, plans );
		assert( posOf( order, d0 ) < posOf( order, off ) );
		assert( posOf( order, off ) < posOf( order, d1 ) );
		assert( countDefaultPasses( b, order, plans ) == 2u );
	}

	{
		Builder b;
		uint32_t world = b.addSeg( 0u, Q4M_CLEAR_COLOR | Q4M_CLEAR_DEPTH, true );
		b.addDrawTex( world, 10u );
		b.addCopy( world, 500u, true );
		uint32_t post3d = b.addSeg( 0u, 0u, true );
		b.addDrawTex( post3d, 500u );
		uint32_t hudOff = b.addSeg( 600u, Q4M_CLEAR_COLOR, true, 256u, 128u );
		b.addDrawTex( hudOff, 20u );
		uint32_t hudComp = b.addSeg( 0u, 0u, true );
		b.addDrawTex( hudComp, 600u );

		std::vector<uint32_t> order;
		std::vector<q4m_seg_plan_t> plans;
		b.run( order, plans );
		assert( posOf( order, world ) < posOf( order, hudOff ) );
		assert( posOf( order, hudOff ) < posOf( order, post3d ) );
		assert( posOf( order, post3d ) < posOf( order, hudComp ) );
		assert( countDefaultPasses( b, order, plans ) == 2u );
	}

	std::printf( "ok q4m_sched-all-cases\n" );
	return 0;
}
"""
        res = _compile_and_run(cpp_src, "q4m_sched", [f"-I{REPO_ROOT / 'q4mtl'}"])
        self.assertEqual(res.returncode, 0, f"stdout:\n{res.stdout}\nstderr:\n{res.stderr}")
        self.assertIn("ok q4m_sched-all-cases", res.stdout)

    def test_compiled_retained_bounded_layer_sizing_and_linearmask_guard(self) -> None:
        src_root = self._require_src_root()
        runtime_cpp = (src_root / "src/ui/retained/Runtime.cpp").read_text(encoding="utf-8").replace("\r\n", "\n")
        m_bucket = re.search(r"static int BucketLayerDim\(int req, int limit\) \{.*?\n\t\}", runtime_cpp, re.S)
        m_haslm = re.search(r"static bool HasLinearMask\(const std::vector<RecordedDraw>& draws\) \{.*?\n\t\}", runtime_cpp, re.S)
        m_evict = re.search(r"bool EvictLayerCacheFor\(std::uint64_t frame, int targetW, int targetH\) \{.*?\n\t\}", runtime_cpp, re.S)
        m_alloc = re.search(r"std::uint32_t AllocateSlot\(bool preserveFrame=false, int originX=0, int originY=0, int reqW=0, int reqH=0\) \{.*?\n\t\}", runtime_cpp, re.S)
        self.assertIsNotNone(m_bucket, "missing BucketLayerDim in Runtime.cpp")
        self.assertIsNotNone(m_haslm, "missing HasLinearMask in Runtime.cpp")
        self.assertIsNotNone(m_evict, "missing EvictLayerCacheFor in Runtime.cpp")
        self.assertIsNotNone(m_alloc, "missing AllocateSlot in Runtime.cpp")
        assert m_bucket is not None and m_haslm is not None and m_evict is not None and m_alloc is not None
        cpp_src = f"""
#include <algorithm>
#include <array>
#include <cassert>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <optional>
#include <vector>

struct RecordedDraw {{ std::optional<int> linearMask; }};

{m_bucket.group(0)}
{m_haslm.group(0)}

struct MockHost {{
	std::uint64_t frame = 1;
	int logErrors = 0;
	int lastX = -1, lastY = -1, lastW = -1, lastH = -1;
	std::array<std::pair<int,int>, 97> dims{{}};
	int resizesOnSameFrame = 0;
	std::array<std::uint64_t, 97> lastFrame{{}};
	std::uint64_t RenderFrame() const {{ return frame; }}
	bool SupportsBoundedLayers() const {{ return true; }}
	bool BeginLayer(std::uint32_t id, int w, int h) {{ return BeginLayerRegion(id, 0, 0, w, h); }}
	bool BeginLayerRegion(std::uint32_t id, int ox, int oy, int w, int h) {{
		if (!id || id > 96 || w <= 0 || h <= 0) return false;
		if (dims[id].first != 0 && (dims[id].first != w || dims[id].second != h) && lastFrame[id] == frame) {{
			resizesOnSameFrame++;
		}}
		dims[id] = {{w, h}};
		lastFrame[id] = frame;
		lastX = ox; lastY = oy; lastW = w; lastH = h;
		return true;
	}}
	bool TrimLayer(std::uint32_t) {{ return false; }}
	void Log(bool err, const char*) {{ if (err) logErrors++; }}
}};

struct HarnessRenderer;
struct LayerPool {{
	struct Slot {{ HarnessRenderer* owner = nullptr; int width = 0, height = 0; std::uint64_t frame = 0; bool cached = false; }};
	std::array<Slot, 97> slots{{}};
}};
struct HarnessStats {{ std::uint64_t peakLayerTargets = 0; }};

struct HarnessRenderer {{
	MockHost host;
	LayerPool* pool = nullptr;
	HarnessStats statistics;
	int viewportWidth = 3840, viewportHeight = 2160;
	bool failed = false;
	struct CachedLayer {{ std::uint32_t slot = 0; std::uint64_t used = 0; }};
	std::vector<CachedLayer> layerCache;
	void InvalidateFrame() {{}}
	void ReleaseSlot(std::uint32_t id) {{
		if (pool && id && id < pool->slots.size() && pool->slots[id].owner == this) {{
			pool->slots[id].owner = nullptr;
			pool->slots[id].cached = false;
		}}
	}}
	{m_evict.group(0)}
	{m_alloc.group(0)}
}};

int main() {{
	assert( BucketLayerDim( 48, 3840 ) == 64 );
	assert( BucketLayerDim( 32, 2160 ) == 64 );
	assert( BucketLayerDim( 100, 3840 ) == 128 );
	assert( BucketLayerDim( 200, 3840 ) == 256 );
	assert( BucketLayerDim( 420, 3840 ) == 512 );
	assert( BucketLayerDim( 600, 3840 ) == 768 );
	assert( BucketLayerDim( 1025, 3840 ) == 1536 );
	assert( BucketLayerDim( 3800, 3840 ) == 3840 );
	assert( BucketLayerDim( 5000, 2160 ) == 2160 );
	assert( BucketLayerDim( 0, 2160 ) == 64 );

	std::vector<RecordedDraw> plain{{ RecordedDraw{{}}, RecordedDraw{{}} }};
	assert( !HasLinearMask( plain ) );
	std::vector<RecordedDraw> masked{{ RecordedDraw{{}}, RecordedDraw{{ 1 }} }};
	assert( HasLinearMask( masked ) );

	LayerPool pool;
	HarnessRenderer r;
	r.pool = &pool;
	r.host.frame = 10;
	for (std::uint32_t i = 1; i <= 96; ++i) {{
		pool.slots[i] = {{nullptr, 128, 128, 10, false}};
		r.host.dims[i] = {{128, 128}};
		r.host.lastFrame[i] = 10;
	}}
	pool.slots[5] = {{nullptr, 512, 512, 10, false}};
	r.host.dims[5] = {{512, 512}};
	pool.slots[9] = {{nullptr, 1024, 512, 10, false}};
	r.host.dims[9] = {{1024, 512}};
	pool.slots[20] = {{&r, 128, 128, 10, true}};
	r.layerCache.push_back({{20, 1}});
	std::uint32_t picked = r.AllocateSlot(false, 3700, 2000, 256, 256);
	assert( picked == 5 );
	assert( r.host.lastW == 512 && r.host.lastH == 512 );
	assert( r.host.lastX == 3840 - 512 && r.host.lastY == 2160 - 512 );
	assert( r.host.resizesOnSameFrame == 0 );
	assert( r.layerCache.size() == 1 );
	assert( r.host.logErrors == 0 );

	std::printf( "ok bounded-layer-bucketing-and-linearmask\\n" );
	return 0;
}}
"""
        res = _compile_and_run(cpp_src, "bounded_layers")
        self.assertEqual(res.returncode, 0, f"stdout:\n{res.stdout}\nstderr:\n{res.stderr}")
        self.assertIn("ok bounded-layer-bucketing-and-linearmask", res.stdout)

    def test_compiled_q4max_pmskin_mapping_and_clear_guard(self) -> None:
        src_root = self._require_src_root()
        player_cpp = (src_root / "src/game/Player.cpp").read_text(encoding="utf-8").replace("\r\n", "\n")
        m_map = re.search(r"static const char \*Player_Q4MaxPMSkinName\( const char \*modelName \) \{.*?\n\}", player_cpp, re.S)
        m_ispm = re.search(r"static bool Player_IsQ4MaxPMSkinDecl\( const idDeclSkin \*skinDecl \) \{.*?\n\}", player_cpp, re.S)
        m_clr = re.search(r"static void Player_ClearQ4MaxPMSkin\( renderEntity_t \*renderEnt, const idDeclSkin \*baseSkin, bool hasOverrideSkin \) \{.*?\n\}", player_cpp, re.S)
        self.assertIsNotNone(m_map)
        self.assertIsNotNone(m_ispm)
        self.assertIsNotNone(m_clr)
        assert m_map is not None and m_ispm is not None and m_clr is not None
        cpp_src = f"""
#include <cassert>
#include <cstdio>
#include <cstring>
#include <string>

enum {{ SHADERPARM_RED = 0, SHADERPARM_GREEN = 1, SHADERPARM_BLUE = 2, SHADERPARM_DIVERSITY = 5 }};

struct idDeclSkin {{
	const char *name;
	const char *GetName() const {{ return name; }}
}};

struct renderEntity_t {{
	const idDeclSkin *customSkin;
	float shaderParms[ 8 ];
}};

struct idStr {{
	static int Icmp( const char *a, const char *b ) {{ return strcasecmp( a, b ); }}
	static int Icmpn( const char *a, const char *b, int n ) {{ return strncasecmp( a, b, static_cast<size_t>( n ) ); }}
}};

{m_map.group(0)}
{m_ispm.group(0)}
{m_clr.group(0)}

int main() {{
	assert( std::strcmp( Player_Q4MaxPMSkinName( "model_player_marine" ), "skins/pmskins/marine_pm" ) == 0 );
	assert( std::strcmp( Player_Q4MaxPMSkinName( "model_player_marine_medic" ), "skins/pmskins/medic_pm" ) == 0 );
	assert( std::strcmp( Player_Q4MaxPMSkinName( "model_player_marine_tech" ), "skins/pmskins/tech_pm" ) == 0 );
	assert( std::strcmp( Player_Q4MaxPMSkinName( "model_player_marine_fatigues" ), "skins/pmskins/bidwell_pm" ) == 0 );
	assert( std::strcmp( Player_Q4MaxPMSkinName( "model_player_marine_officer" ), "skins/pmskins/harper_pm" ) == 0 );
	assert( std::strcmp( Player_Q4MaxPMSkinName( "model_player_marine_helmeted_bright" ), "skins/pmskins/marine_pm" ) == 0 );
	assert( std::strcmp( Player_Q4MaxPMSkinName( "model_player_tactical_transfer" ), "skins/pmskins/tactical_pm" ) == 0 );
	assert( std::strcmp( Player_Q4MaxPMSkinName( "model_player_tactical_transfer_bright" ), "skins/pmskins/tactical_pm" ) == 0 );
	assert( std::strcmp( Player_Q4MaxPMSkinName( "model_player_kane_strogg" ), "skins/pmskins/kane_stroggified_pm" ) == 0 );
	assert( std::strcmp( Player_Q4MaxPMSkinName( "model_player_tactical_elite" ), "skins/pmskins/tactical_elite_pm" ) == 0 );
	assert( std::strcmp( Player_Q4MaxPMSkinName( "model_player_tactical_command" ), "skins/pmskins/tactical_command_pm" ) == 0 );
	assert( std::strcmp( Player_Q4MaxPMSkinName( "model_player_failed_transfer" ), "skins/pmskins/failed_transfer_PM" ) == 0 );
	assert( Player_Q4MaxPMSkinName( nullptr ) == nullptr );

	idDeclSkin baseSkin{{ "skins/multiplayer/marine_base" }};
	idDeclSkin pmSkin{{ "skins/pmskins/marine_pm" }};
	idDeclSkin helmetPm{{ "skins/multiplayer/helmet_mp_pm" }};

	renderEntity_t untouched{{ &baseSkin, {{ 1.0f, 1.0f, 1.0f, 1.0f, 0.0f, 1.0f, 0.0f, 0.0f }} }};
	Player_ClearQ4MaxPMSkin( &untouched, &baseSkin, false );
	assert( untouched.shaderParms[ SHADERPARM_DIVERSITY ] == 1.0f );
	assert( untouched.customSkin == &baseSkin );

	renderEntity_t applied{{ &pmSkin, {{ 0.0f, 1.0f, 0.2f, 1.0f, 0.0f, 1.0f, 0.0f, 0.0f }} }};
	Player_ClearQ4MaxPMSkin( &applied, &baseSkin, false );
	assert( applied.shaderParms[ SHADERPARM_DIVERSITY ] == 0.0f );
	assert( applied.shaderParms[ SHADERPARM_RED ] == 1.0f );
	assert( applied.customSkin == &baseSkin );

	renderEntity_t helmet{{ &helmetPm, {{ 0.0f, 1.0f, 0.2f, 1.0f, 0.0f, 1.0f, 0.0f, 0.0f }} }};
	Player_ClearQ4MaxPMSkin( &helmet, nullptr, false );
	assert( helmet.customSkin == nullptr );
	assert( helmet.shaderParms[ SHADERPARM_DIVERSITY ] == 0.0f );

	std::printf( "ok q4max-pmskin-map-and-clear\\n" );
	return 0;
}}
"""
        res = _compile_and_run(cpp_src, "pmskin_map")
        self.assertEqual(res.returncode, 0, f"stdout:\n{res.stdout}\nstderr:\n{res.stderr}")
        self.assertIn("ok q4max-pmskin-map-and-clear", res.stdout)

    def test_generated_settings_game_rui_toggles_and_lang_strings(self) -> None:
        src_root = self._require_src_root()
        game_doc = _load_rui_json(src_root / "content/baseoq4/pak0/guis/menu/settings/game.rui")
        game_nodes = {n["id"]: n for n in _walk_nodes(game_doc["root"])}
        for ctrl_id, cvar_name in (
            ("game_doublevision", "g_doubleVision"),
            ("game_classicdynamiclights", "g_classicDynamicLights"),
        ):
            self.assertIn(ctrl_id, game_nodes, f"missing {ctrl_id} in settings/game.rui")
            self.assertIn(f"cvar.{cvar_name}", game_doc["state"], f"missing state cvar.{cvar_name}")
            self.assertIn(f"set.{cvar_name}", game_doc["actions"], f"missing action set.{cvar_name}")
            self.assertTrue(game_nodes[ctrl_id]["control"].get("tooltip"), f"missing tooltip on {ctrl_id}")

        for lang_path in sorted((src_root / "content/baseoq4/pak0/strings").glob("*_openq4.lang")):
            text = lang_path.read_text(encoding="utf-8")
            for sid in ("#str_234262", "#str_234263", "#str_234264", "#str_234265"):
                self.assertIn(f'"{sid}"', text, f"{sid} missing from {lang_path.name}")


if __name__ == "__main__":
    unittest.main()
