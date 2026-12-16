#!/bin/zsh
# Static shader manifest, function-constant, upstream program coverage, and C11 layout audit for q1mtl.
set -euo pipefail

repo="${0:A:h:h}"
shared="${repo:h}/shared"
ez_src="${1:-${Q1M_SRC:-$repo/work/q1-metal/src/ezquake}}"

python3 - "$repo" "$ez_src" <<'PY'
import glob, os, re, subprocess, sys, tempfile

repo, ez_src = sys.argv[1], sys.argv[2]
q1mtl_dir = os.path.join(repo, "q1mtl")
shader_dir = os.path.join(q1mtl_dir, "shaders")
shared_h = os.path.join(q1mtl_dir, "q1mtl_shared.h")
shaders_h = os.path.join(q1mtl_dir, "mtl_shaders.h")
shaders_c = os.path.join(q1mtl_dir, "mtl_shaders.c")
cmake_file = os.path.join(q1mtl_dir, "CMakeLists.q1mtl.cmake")
check_m = os.path.join(q1mtl_dir, "tools", "q1mtlshadercheck.m")
docs_md = os.path.join(repo, "docs", "q1-metal.md")

pass_cnt = 0
fail_cnt = 0

def check(desc, cond, detail=""):
    global pass_cnt, fail_cnt
    if cond:
        pass_cnt += 1
    else:
        fail_cnt += 1
        print(f"FAIL: {desc}" + (f": {detail}" if detail else ""))

def strip_comments(text):
    text = re.sub(r'/\*.*?\*/', '', text, flags=re.S)
    text = re.sub(r'//.*', '', text)
    return text

expected_metal_files = [
    "alias.metal",
    "fxaa.metal",
    "hud.metal",
    "lighting.metal",
    "outline.metal",
    "post.metal",
    "simple.metal",
    "sprite.metal",
    "world.metal",
]
actual_metal_files = sorted(os.path.basename(p) for p in glob.glob(os.path.join(shader_dir, "*.metal")))
check("q1mtl/shaders/ has exact 9 .metal files", actual_metal_files == expected_metal_files,
      f"got {actual_metal_files}")
check("q1mtl/shaders/q1_common.h exists", os.path.isfile(os.path.join(shader_dir, "q1_common.h")))
check("q1mtl/tools/q1mtlshadercheck.m exists", os.path.isfile(check_m))

cmake_text = open(cmake_file).read()
m_cmake_names = re.search(r'set\(Q1MTL_SHADER_NAMES\s+(.*?)\)', cmake_text, flags=re.S)
cmake_shader_files = sorted(f"{n}.metal" for n in m_cmake_names.group(1).split()) if m_cmake_names else []
check("CMakeLists.q1mtl.cmake Q1MTL_SHADER_NAMES matches all .metal files",
      cmake_shader_files == expected_metal_files, f"got {cmake_shader_files}")
check("CMakeLists.q1mtl.cmake compiles shaders with -std=metal3.1 -O2 -Werror",
      "xcrun -sdk macosx metal -std=metal3.1 -O2 -Werror" in cmake_text)
check("CMakeLists.q1mtl.cmake links q1mtl.metallib with xcrun -sdk macosx metallib",
      "xcrun -sdk macosx metallib" in cmake_text and "q1mtl.metallib" in cmake_text)

for p in sorted(glob.glob(os.path.join(shader_dir, "*"))) + [check_m, shared_h, shaders_h, shaders_c]:
    if os.path.isfile(p):
        raw = open(p).read()
        body = strip_comments(raw)
        bad_inc = re.findall(r'#\s*(?:include|import)\s*[<"]([^>"]*(?:OpenGL/|GL/gl|SDL_opengl|vulkan|MoltenVK|glmt)[^>"]*)[>"]', body, flags=re.I)
        check(f"{os.path.relpath(p, repo)} includes zero OpenGL/Vulkan/MoltenVK/glmt headers", not bad_inc, str(bad_inc))
        check(f"{os.path.relpath(p, repo)} has zero newLibraryWithSource references", "newLibraryWithSource" not in raw)

fxaa_raw = open(os.path.join(shader_dir, "fxaa.metal")).read()
check("fxaa.metal preserves NVIDIA FXAA 3.11 copyright and BSD-3-Clause notice",
      "NVIDIA CORPORATION" in fxaa_raw and "FXAA 3.11" in fxaa_raw and "Redistribution and use in source and binary forms" in fxaa_raw)
docs_raw = open(docs_md).read()
check("docs/q1-metal.md records NVIDIA FXAA 3.11 license",
      "NVIDIA" in docs_raw and "FXAA 3.11" in docs_raw)

msl_entries = {}
msl_fc_uses = {}
entry_re = re.compile(r'^\s*(vertex|fragment|kernel)\s+[A-Za-z0-9_<>:,\s]+\s+([A-Za-z_][A-Za-z0-9_]*)\s*\(', re.M)
fc_decl_re = re.compile(r'Q1M_FC_DECL\(\s*(bool|int)\s*,\s*([A-Za-z0-9_]+)\s*,\s*(Q1M_FC_[A-Z0-9_]+)\s*\)')

for mfile in expected_metal_files:
    body = strip_comments(open(os.path.join(shader_dir, mfile)).read())
    for stage_kw, name in entry_re.findall(body):
        stage = stage_kw.upper()
        check(f"unique MSL entry point {name}", name not in msl_entries, f"duplicate in {mfile}")
        msl_entries[name] = (stage, mfile)
    for fctype, fcvar, fcid in fc_decl_re.findall(body):
        msl_fc_uses.setdefault(fcid, set()).add(fctype.upper())

mc_text = strip_comments(open(shaders_c).read())
manifest_rows = re.findall(
    r'\{\s*"([^"]+)"\s*,\s*Q1M_SHADER_STAGE_(VERTEX|FRAGMENT|KERNEL)\s*,\s*"([^"]+)"\s*\}',
    mc_text
)
manifest_entries = {}
for name, stage, mfile in manifest_rows:
    check(f"unique manifest entry {name}", name not in manifest_entries)
    manifest_entries[name] = (stage, mfile)

check("manifest entry points match MSL [[vertex|fragment|kernel]] definitions 1:1",
      manifest_entries == msl_entries,
      f"manifest_only={set(manifest_entries) - set(msl_entries)} msl_only={set(msl_entries) - set(manifest_entries)} diffs={[k for k in set(manifest_entries) & set(msl_entries) if manifest_entries[k] != msl_entries[k]]}")

sh_text = strip_comments(open(shared_h).read())
m_fc_enum = re.search(r'enum\s+Q1M_FunctionConstantIndex\s*\{(.*?)\};', sh_text, flags=re.S)
check("Q1M_FunctionConstantIndex enum present in q1mtl_shared.h", m_fc_enum is not None)
header_fcs = {}
fc_count_val = None
if m_fc_enum:
    for name, val in re.findall(r'(Q1M_FC_[A-Z0-9_]+)\s*=\s*(\d+)', m_fc_enum.group(1)):
        if name == "Q1M_FC_COUNT":
            fc_count_val = int(val)
        else:
            header_fcs[name] = int(val)

check("Q1M_FC_COUNT matches number of Q1M_FC_* constants", fc_count_val == len(header_fcs),
      f"Q1M_FC_COUNT={fc_count_val}, entries={len(header_fcs)}")
check("Q1M_FC_* IDs are contiguous 0..Q1M_FC_COUNT-1",
      sorted(header_fcs.values()) == list(range(len(header_fcs))),
      f"ids={sorted(header_fcs.values())}")

manifest_fc_rows = re.findall(
    r'\{\s*(Q1M_FC_[A-Z0-9_]+)\s*,\s*"(Q1M_FC_[A-Z0-9_]+)"\s*,\s*Q1M_FC_TYPE_(BOOL|INT)\s*\}',
    mc_text
)
manifest_fcs = {}
for sym, strname, fctype in manifest_fc_rows:
    check(f"manifest FC symbol matches string name ({sym})", sym == strname)
    manifest_fcs[sym] = fctype

check("manifest function constants match q1mtl_shared.h 1:1",
      set(manifest_fcs.keys()) == set(header_fcs.keys()),
      f"diff={set(manifest_fcs.keys()) ^ set(header_fcs.keys())}")

for fcid, fctype in sorted(manifest_fcs.items()):
    used_types = msl_fc_uses.get(fcid, set())
    check(f"function constant {fcid} declared in MSL with matching type {fctype}",
          used_types == {fctype}, f"found types={used_types}")

expected_modern_programs = [
    "r_program_aliasmodel",
    "r_program_brushmodel",
    "r_program_brushmodel_alphatested",
    "r_program_sprite3d",
    "r_program_hud_images",
    "r_program_hud_circles",
    "r_program_post_process",
    "r_program_lightmap_compute",
    "r_program_fx_world_geometry",
    "r_program_simple",
    "r_program_simple3d",
]

gl_program_c = os.path.join(ez_src, "src", "gl_program.c")
if os.path.isfile(gl_program_c):
    gp_text = open(gl_program_c).read()
    up_modern = re.findall(
        r'GL_DefineProgram_(?:VF|CS)\(\s*(r_program_[a-z0-9_]+)\s*,[^;\n]*\brenderer_modern\b',
        gp_text
    )
    check("fetched ezQuake gl_program.c modern program list matches expected 11",
          sorted(up_modern) == sorted(expected_modern_programs), f"got {up_modern}")
else:
    print(f"SKIP: {gl_program_c} not fetched; skipping upstream gl_program.c comparison")

prog_rows = re.findall(
    r'\{\s*"(r_program_[a-z0-9_]+|q1m_program_[a-z0-9_]+)"\s*,\s*(?:"([^"]+)"|NULL)\s*,\s*(?:"([^"]+)"|NULL)\s*,\s*(?:"([^"]+)"|NULL)\s*\}',
    mc_text
)
modern_mapped = {}
for pname, vs, fs, cs in prog_rows:
    if pname.startswith("r_program_"):
        modern_mapped[pname] = (vs, fs, cs)
    if vs:
        check(f"program {pname} vertex '{vs}' exists in manifest as VERTEX",
              manifest_entries.get(vs, (None,))[0] == "VERTEX")
    if fs:
        check(f"program {pname} fragment '{fs}' exists in manifest as FRAGMENT",
              manifest_entries.get(fs, (None,))[0] == "FRAGMENT")
    if cs:
        check(f"program {pname} compute '{cs}' exists in manifest as KERNEL",
              manifest_entries.get(cs, (None,))[0] == "KERNEL")

check("all 11 modern upstream r_program_id entries are mapped in mtl_shaders.c",
      set(modern_mapped.keys()) == set(expected_modern_programs),
      f"diff={set(modern_mapped.keys()) ^ set(expected_modern_programs)}")

with tempfile.TemporaryDirectory(prefix="q1m-shader-test-") as td:
    harness_c = os.path.join(td, "harness.c")
    harness_bin = os.path.join(td, "harness")
    open(harness_c, "w").write(r'''
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "mtl_shaders.h"
#include "q1mtl_shared.h"

int main(void) {
    assert(q1m_shader_entry_count() == Q1M_SHADER_ENTRY_COUNT);
    assert(q1m_modern_program_count() == Q1M_MODERN_PROGRAM_COUNT);
    assert(q1m_shader_find("world_vs") != NULL);
    assert(q1m_shader_find("world_vs")->stage == Q1M_SHADER_STAGE_VERTEX);
    assert(q1m_shader_find("world_geom_fs") != NULL);
    assert(q1m_shader_find("gamma_inplace_fs") != NULL);
    assert(q1m_shader_find("fxaa_fs") != NULL);
    assert(q1m_shader_find("lighting_cs") != NULL);
    assert(q1m_shader_find("lighting_cs")->stage == Q1M_SHADER_STAGE_KERNEL);
    assert(q1m_shader_find("nonexistent") == NULL);
    assert(q1m_shader_find("") == NULL);
    assert(q1m_shader_find(NULL) == NULL);

    assert(q1m_program_find("r_program_brushmodel") != NULL);
    assert(q1m_program_find("r_program_lightmap_compute")->compute_entry != NULL);
    assert(q1m_program_find("q1m_program_gamma_inplace") != NULL);
    assert(q1m_program_find("unknown") == NULL);

    for (uint32_t i = 0; i < Q1M_FC_COUNT; i++) {
        const q1m_fc_desc_t *d = q1m_fc_find(i);
        assert(d != NULL && d->id == i && d->name != NULL);
    }
    assert(q1m_fc_find(Q1M_FC_COUNT) == NULL);
    return 0;
}
''')
    cc = os.environ.get("CC", "cc")
    cmd = [cc, "-std=c11", "-Wall", "-Wextra", "-Werror", f"-I{q1mtl_dir}", harness_c, shaders_c, "-o", harness_bin]
    r_cc = subprocess.run(cmd, capture_output=True, text=True)
    check("q1mtl_shared.h static_asserts + mtl_shaders.c compile cleanly under C11 -Werror",
          r_cc.returncode == 0, r_cc.stderr.strip())
    if r_cc.returncode == 0:
        r_run = subprocess.run([harness_bin], capture_output=True, text=True)
        check("mtl_shaders.c lookup harness passes", r_run.returncode == 0, r_run.stderr.strip())

print(f"{pass_cnt} checks, {fail_cnt} failures")
sys.exit(0 if fail_cnt == 0 else 1)
PY
