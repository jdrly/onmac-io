#!/bin/zsh
set -euo pipefail

repo="${0:A:h:h}"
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
    "sprite.metal",
    "world.metal",
]
actual_metal_files = sorted(os.path.basename(p) for p in glob.glob(os.path.join(shader_dir, "*.metal")))
check("q1mtl/shaders/ has exact 8 .metal files", actual_metal_files == expected_metal_files,
      f"got {actual_metal_files}")
check("q1mtl/shaders/q1_common.h exists", os.path.isfile(os.path.join(shader_dir, "q1_common.h")))
check("q1mtl/tools/q1mtlshadercheck.m exists", os.path.isfile(check_m))

cmake_text = open(cmake_file).read()
m_cmake_names = re.search(r'set\(Q1MTL_SHADER_NAMES\s+(.*?)\)', cmake_text, flags=re.S)
cmake_shader_files = sorted(f"{n}.metal" for n in m_cmake_names.group(1).split()) if m_cmake_names else []
included = {"fxaa.metal"}
check("CMakeLists.q1mtl.cmake Q1MTL_SHADER_NAMES matches the .metal files that define entry points",
      cmake_shader_files == [f for f in expected_metal_files if f not in included], f"got {cmake_shader_files}")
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

check("every function constant in q1mtl_shared.h is declared in MSL and the reverse",
      set(msl_fc_uses) == set(header_fcs), f"diff={set(msl_fc_uses) ^ set(header_fcs)}")
for fcid, used_types in sorted(msl_fc_uses.items()):
    check(f"function constant {fcid} has one MSL type", len(used_types) == 1, f"found types={used_types}")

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

with tempfile.TemporaryDirectory(prefix="q1m-shader-test-") as td:
    cc = os.environ.get("CC", "cc")
    cmd = [cc, "-std=c11", "-Wall", "-Wextra", "-Werror", "-include", shared_h, f"-I{q1mtl_dir}",
           "-c", shaders_c, "-o", os.path.join(td, "shaders.o")]
    r_cc = subprocess.run(cmd, capture_output=True, text=True)
    check("q1mtl_shared.h static_asserts + mtl_shaders.c compile cleanly under C11 -Werror",
          r_cc.returncode == 0, r_cc.stderr.strip())

print(f"{pass_cnt} checks, {fail_cnt} failures")
sys.exit(0 if fail_cnt == 0 else 1)
PY
