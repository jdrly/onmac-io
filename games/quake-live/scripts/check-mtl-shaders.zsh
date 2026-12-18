#!/bin/zsh
set -euo pipefail

repo="${0:A:h:h}"
shared="${repo:h}/shared"
src="${1:-${QLN_SRC:-$repo/work/ql-native/src/ioquakezero}}"
shdir="$src/code/renderervk/shaders"

[[ -f "$shdir/compile.bat" && -f "$shdir/spirv/shader_data.c" ]] || {
  print -r -- "[check-mtl-shaders] upstream shaders not found under $shdir (run scripts/ql-native.zsh fetch or pass ioquakezero source path)" >&2
  exit 1
}

python3 - "$repo" "$shdir" <<'PY'
import glob, os, re, subprocess, sys, tempfile

repo, shdir = sys.argv[1], sys.argv[2]
mtl_shdir = os.path.join(repo, "renderermtl/shaders")
manifest_c = os.path.join(repo, "renderermtl/mtl_shaders.c")
shaders_mk = os.path.join(repo, "renderermtl/shaders.mk")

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

def norm_macros(s):
    toks = sorted(t for t in s.split() if t.startswith("-D"))
    return tuple(toks)

expected_metal_files = [
    "gen_vert.metal",
    "gen_frag.metal",
    "light_vert.metal",
    "light_frag.metal",
    "util.metal",
    "qlpost.metal",
]
actual_metal_files = sorted(os.path.basename(p) for p in glob.glob(os.path.join(mtl_shdir, "*.metal")))
check("renderermtl/shaders/ has exact 6 .metal files", actual_metal_files == sorted(expected_metal_files),
      f"got {actual_metal_files}")
check("renderermtl/shaders/mtl_common.h exists", os.path.isfile(os.path.join(mtl_shdir, "mtl_common.h")))

for p in sorted(glob.glob(os.path.join(mtl_shdir, "*"))):
    if os.path.isfile(p):
        body = strip_comments(open(p).read())
        bad = re.findall(r'#\s*include\s*[<"]([^>"]*(?:vulkan|SDL_opengl|GL/gl|OpenGL/gl|MoltenVK)[^>"]*)[>"]', body, flags=re.I)
        check(f"shaders/{os.path.basename(p)} includes zero Vulkan/OpenGL headers", not bad, str(bad))

sd_text = open(os.path.join(shdir, "spirv/shader_data.c")).read()
up_names = re.findall(r'^const unsigned char ([a-zA-Z0-9_]+)\[\d+\]\s*=\s*\{', sd_text, flags=re.M)
check("upstream shader_data.c defines 80 shader arrays", len(up_names) == 80, f"got {len(up_names)}")
check("upstream shader_data.c names are unique", len(set(up_names)) == len(up_names))

up_variants = {}
for vf in sorted(glob.glob(os.path.join(shdir, "*.vert"))):
    base = os.path.splitext(os.path.basename(vf))[0]
    up_variants[f"{base}_vert_spv"] = ("VERTEX", os.path.basename(vf), ())
for ff in sorted(glob.glob(os.path.join(shdir, "*.frag"))):
    base = os.path.splitext(os.path.basename(ff))[0]
    up_variants[f"{base}_frag_spv"] = ("FRAGMENT", os.path.basename(ff), ())

bat_lines = open(os.path.join(shdir, "compile.bat")).read().splitlines()
pending_cl = None
for raw in bat_lines:
    line = raw.strip()
    if not line or line.lower().startswith("@rem") or line.lower().startswith("rem "):
        continue
    m_cl = re.match(r'^"%cl%"\s+-S\s+(vert|frag)\s+-V\s+-o\s+"%tmpf%"\s+(\S+)(.*)$', line)
    if m_cl:
        stage = "VERTEX" if m_cl.group(1) == "vert" else "FRAGMENT"
        srcfile = m_cl.group(2)
        macros = norm_macros(m_cl.group(3))
        pending_cl = (stage, srcfile, macros)
        continue
    m_bh = re.match(r'^"%bh%"\s+"%tmpf%"\s+%outf%\s+([a-zA-Z0-9_]+)$', line)
    if m_bh and pending_cl is not None:
        up_variants[m_bh.group(1)] = pending_cl
        pending_cl = None

check("compile.bat + *.vert/*.frag yields 80 variants", len(up_variants) == 80, f"got {len(up_variants)}")
check("compile.bat names match shader_data.c set 1:1", set(up_variants.keys()) == set(up_names),
      f"diff={set(up_variants.keys()) ^ set(up_names)}")

mtl_extra_variants = {
    "gamma_inplace_frag_spv": ("FRAGMENT", "qlpost.metal", ()),
}
expected_total = 80 + len(mtl_extra_variants)

mc_text = strip_comments(open(manifest_c).read())
mc_rows = re.findall(
    r'\{\s*"([^"]+)"\s*,\s*MTL_SHADER_STAGE_(VERTEX|FRAGMENT)\s*,\s*"([^"]+)"\s*,\s*"([^"]*)"\s*\}',
    mc_text
)
check(f"mtl_shaders.c has {expected_total} manifest rows", len(mc_rows) == expected_total, f"got {len(mc_rows)}")
mc_map = {}
for name, stage, mfile, macros in mc_rows:
    mc_map[name] = (stage, mfile, norm_macros(macros))
check(f"mtl_shaders.c has {expected_total} unique names", len(mc_map) == expected_total)
expected_all_names = set(up_names) | set(mtl_extra_variants.keys())
check("mtl_shaders.c names match shader_data.c + Metal-specific set 1:1", set(mc_map.keys()) == expected_all_names,
      f"diff={set(mc_map.keys()) ^ expected_all_names}")

expected_file_map = {
    "gen_vert.tmpl": "gen_vert.metal",
    "gen_frag.tmpl": "gen_frag.metal",
    "light_vert.tmpl": "light_vert.metal",
    "light_frag.tmpl": "light_frag.metal",
    "color.vert": "util.metal",
    "color.frag": "util.metal",
    "dot.vert": "util.metal",
    "dot.frag": "util.metal",
    "fog.vert": "util.metal",
    "fog.frag": "util.metal",
    "gamma.vert": "qlpost.metal",
    "gamma.frag": "qlpost.metal",
    "bloom.frag": "qlpost.metal",
    "blur.frag": "qlpost.metal",
    "blend.frag": "qlpost.metal",
    "qlbright.frag": "qlpost.metal",
    "qlblur.frag": "qlpost.metal",
    "qlbloom.frag": "qlpost.metal",
    "qlcombine.frag": "qlpost.metal",
    "qlbloomgamma.frag": "qlpost.metal",
    "qlcopy.frag": "qlpost.metal",
}

for name in up_names:
    if name not in mc_map or name not in up_variants:
        continue
    up_stage, up_file, up_macros = up_variants[name]
    m_stage, m_file, m_macros = mc_map[name]
    check(f"manifest {name}: stage={up_stage}", m_stage == up_stage, f"got {m_stage}")
    check(f"manifest {name}: file={expected_file_map[up_file]}", m_file == expected_file_map[up_file], f"got {m_file}")
    check(f"manifest {name}: macros match compile.bat", m_macros == up_macros, f"got {m_macros} want {up_macros}")

for name, (ex_stage, ex_file, ex_macros) in mtl_extra_variants.items():
    if name not in mc_map:
        continue
    m_stage, m_file, m_macros = mc_map[name]
    check(f"manifest {name}: stage={ex_stage}", m_stage == ex_stage, f"got {m_stage}")
    check(f"manifest {name}: file={ex_file}", m_file == ex_file, f"got {m_file}")
    check(f"manifest {name}: macros match Metal-specific spec", m_macros == ex_macros, f"got {m_macros} want {ex_macros}")

mk_text = open(shaders_mk).read()
mk_rows = re.findall(r'\$\(eval \$\(call RMTL_ADD_SHADER,([^,]+),([^,]+),([^)]*)\)\)', mk_text)
check(f"shaders.mk has {expected_total} RMTL_ADD_SHADER rules", len(mk_rows) == expected_total, f"got {len(mk_rows)}")
mk_map = {n.strip(): (f.strip(), norm_macros(m.strip())) for n, f, m in mk_rows}
check("shaders.mk names match mtl_shaders.c 1:1", set(mk_map.keys()) == set(mc_map.keys()))
for name, (_, m_file, m_macros) in mc_map.items():
    if name in mk_map:
        kf, km = mk_map[name]
        check(f"shaders.mk {name}: file & macros match mtl_shaders.c", (kf, km) == (m_file, m_macros),
              f"got {(kf, km)} want {(m_file, m_macros)}")

def glsl_in_attrs(text):
    return {int(loc): name for loc, name in re.findall(r'layout\s*\(\s*location\s*=\s*(\d+)\s*\)\s+(?:centroid\s+)?in\s+\w+\s+(\w+)\s*;', text)}

def glsl_out_attrs(text):
    return {int(loc): name for loc, name in re.findall(r'layout\s*\(\s*location\s*=\s*(\d+)\s*\)\s+(?:centroid\s+)?out\s+\w+\s+(\w+)\s*;', text)}

def msl_in_attrs(text):
    return {int(loc): name for name, loc in re.findall(r'\b(\w+)\s*\[\[\s*attribute\s*\(\s*(\d+)\s*\)\s*\]\]', text)}

def msl_user_locs(text):
    return {int(loc): name for name, loc in re.findall(r'\b(\w+)\s*\[\[\s*user\s*\(\s*loc(\d+)\s*\)(?:\s*,\s*[^\]]+)?\s*\]\]', text)}

def glsl_samplers(text):
    return {int(s): name for s, name in re.findall(r'layout\s*\(\s*set\s*=\s*(\d+)\s*,\s*binding\s*=\s*0\s*\)\s+uniform\s+sampler2D\s+(\w+)\s*;', text)}

def msl_textures(text):
    return {int(idx): name for name, idx in re.findall(r'texture2d<float>\s+(\w+)\s*\[\[\s*texture\s*\(\s*(\d+)\s*\)\s*\]\]', text)}

def msl_samplers(text):
    return {int(idx): name for name, idx in re.findall(r'sampler\s+(\w+)\s*\[\[\s*sampler\s*\(\s*(\d+)\s*\)\s*\]\]', text)}

def glsl_spec_consts(text):
    return {int(cid): (ty, name) for cid, ty, name in re.findall(r'layout\s*\(\s*constant_id\s*=\s*(\d+)\s*\)\s+const\s+(int|float)\s+(\w+)\s*=', text)}

def msl_func_consts(text):
    out = {}
    for ty, name, cid in re.findall(r'MTL_FC_DECL\s*\(\s*(int|float)\s*,\s*(\w+)\s*,\s*(\d+)\s*\)', text):
        out[int(cid)] = (ty, name)
    for ty, name, cid in re.findall(r'constant\s+(int|float)\s+(\w+)\s*\[\[\s*function_constant\s*\(\s*(\d+)\s*\)\s*\]\]', text):
        out[int(cid)] = (ty, name)
    return out

def extract_shader_block(msl_text, shader_name):
    blocks = re.findall(rf'#ifdef\s+MTL_SHADER_{re.escape(shader_name)}\b(.*?)^#endif\b', msl_text, flags=re.S | re.M)
    for guard, body in re.findall(r'^#if (defined\(MTL_SHADER_[^\n]+)\n(.*?)^#endif\b', msl_text, flags=re.S | re.M):
        if f"defined(MTL_SHADER_{shader_name})" in guard.split(" || "):
            blocks.append(body)
    return "\n".join(blocks)

gen_v_glsl = strip_comments(open(os.path.join(shdir, "gen_vert.tmpl")).read())
gen_v_msl  = strip_comments(open(os.path.join(mtl_shdir, "gen_vert.metal")).read())
check("gen_vert [[attribute(0..7)]] matches GLSL layout(location)",
      glsl_in_attrs(gen_v_glsl) == msl_in_attrs(gen_v_msl),
      f"glsl={glsl_in_attrs(gen_v_glsl)} msl={msl_in_attrs(gen_v_msl)}")
check("gen_vert [[user(locN)]] stage-out matches GLSL layout(location) out",
      glsl_out_attrs(gen_v_glsl) == msl_user_locs(gen_v_msl),
      f"glsl={glsl_out_attrs(gen_v_glsl)} msl={msl_user_locs(gen_v_msl)}")
check("gen_vert binds UBO at buffer(0) and MtlTransform at buffer(1)",
      "[[buffer(0)]]" in gen_v_msl and "[[buffer(1)]]" in gen_v_msl)
check("gen_vert marks frag_tex_coord0..2 centroid_perspective",
      len(re.findall(r'frag_tex_coord[012]\s*\[\[user\(loc[123]\),\s*centroid_perspective\]\]', gen_v_msl)) == 3)

light_v_glsl = strip_comments(open(os.path.join(shdir, "light_vert.tmpl")).read())
light_v_msl  = strip_comments(open(os.path.join(mtl_shdir, "light_vert.metal")).read())
check("light_vert [[attribute(0..2)]] matches GLSL layout(location)",
      glsl_in_attrs(light_v_glsl) == msl_in_attrs(light_v_msl),
      f"glsl={glsl_in_attrs(light_v_glsl)} msl={msl_in_attrs(light_v_msl)}")
check("light_vert [[user(locN)]] stage-out matches GLSL layout(location) out",
      glsl_out_attrs(light_v_glsl) == msl_user_locs(light_v_msl),
      f"glsl={glsl_out_attrs(light_v_glsl)} msl={msl_user_locs(light_v_msl)}")
check("light_vert binds UBO at buffer(0) and MtlTransform at buffer(1)",
      "[[buffer(0)]]" in light_v_msl and "[[buffer(1)]]" in light_v_msl)

gen_f_glsl = strip_comments(open(os.path.join(shdir, "gen_frag.tmpl")).read())
gen_f_msl  = strip_comments(open(os.path.join(mtl_shdir, "gen_frag.metal")).read())
gen_f_glsl_tex = {s - 1: n for s, n in glsl_samplers(gen_f_glsl).items()}
check("gen_frag [[user(locN)]] stage-in matches GLSL layout(location) in and gen_vert stage-out",
      glsl_in_attrs(gen_f_glsl) == msl_user_locs(gen_f_msl) == msl_user_locs(gen_v_msl),
      f"glsl={glsl_in_attrs(gen_f_glsl)} msl_f={msl_user_locs(gen_f_msl)} msl_v={msl_user_locs(gen_v_msl)}")
check("gen_frag texture(0..3) matches GLSL set=1..4",
      gen_f_glsl_tex == msl_textures(gen_f_msl),
      f"glsl={gen_f_glsl_tex} msl={msl_textures(gen_f_msl)}")
check("gen_frag sampler(0..3) matches texture(0..3)",
      set(msl_samplers(gen_f_msl).keys()) == set(msl_textures(gen_f_msl).keys()))
gen_f_active_fc = {k: v[0] for k, v in glsl_spec_consts(gen_f_glsl).items() if k != 3}
check("gen_frag active [[function_constant]] IDs & types match GLSL constant_id",
      gen_f_active_fc == {k: v[0] for k, v in msl_func_consts(gen_f_msl).items()},
      f"glsl={gen_f_active_fc} msl={msl_func_consts(gen_f_msl)}")
check("gen_frag marks frag_tex_coord0..2 centroid_perspective",
      len(re.findall(r'frag_tex_coord[012]\s*\[\[user\(loc[123]\),\s*centroid_perspective\]\]', gen_f_msl)) == 3)
check("gen_frag USE_DF outputs [[depth(less)]]", "[[depth(less)]]" in gen_f_msl)
check("gen_frag binds UBO at buffer(0)", "[[buffer(0)]]" in gen_f_msl)

light_f_glsl = strip_comments(open(os.path.join(shdir, "light_frag.tmpl")).read())
light_f_msl  = strip_comments(open(os.path.join(mtl_shdir, "light_frag.metal")).read())
light_f_glsl_tex = {s - 1 for s in glsl_samplers(light_f_glsl).keys()}
check("light_frag [[user(locN)]] stage-in matches GLSL layout(location) in and light_vert stage-out",
      glsl_in_attrs(light_f_glsl) == msl_user_locs(light_f_msl) == msl_user_locs(light_v_msl),
      f"glsl={glsl_in_attrs(light_f_glsl)} msl_f={msl_user_locs(light_f_msl)} msl_v={msl_user_locs(light_v_msl)}")
check("light_frag texture(0..1) matches GLSL set=1..2",
      light_f_glsl_tex == set(msl_textures(light_f_msl).keys()),
      f"glsl={light_f_glsl_tex} msl={set(msl_textures(light_f_msl).keys())}")
check("light_frag sampler(0..1) matches texture(0..1)",
      set(msl_samplers(light_f_msl).keys()) == set(msl_textures(light_f_msl).keys()))
check("light_frag [[function_constant]] IDs & types match GLSL constant_id",
      {k: v[0] for k, v in glsl_spec_consts(light_f_glsl).items()} == {k: v[0] for k, v in msl_func_consts(light_f_msl).items()},
      f"glsl={glsl_spec_consts(light_f_glsl)} msl={msl_func_consts(light_f_msl)}")
check("light_frag marks frag_tex_coord centroid_perspective",
      bool(re.search(r'frag_tex_coord\s*\[\[user\(loc0\),\s*centroid_perspective\]\]', light_f_msl)))
check("light_frag binds UBO at buffer(0)", "[[buffer(0)]]" in light_f_msl)

util_msl = strip_comments(open(os.path.join(mtl_shdir, "util.metal")).read())
for vname, gfile in [("color_vert_spv", "color.vert"), ("dot_vert_spv", "dot.vert"), ("fog_vert_spv", "fog.vert")]:
    blk = extract_shader_block(util_msl, vname)
    gtxt = strip_comments(open(os.path.join(shdir, gfile)).read())
    check(f"util.metal {vname} [[attribute]] matches {gfile}",
          glsl_in_attrs(gtxt) == msl_in_attrs(blk),
          f"glsl={glsl_in_attrs(gtxt)} msl={msl_in_attrs(blk)}")
    check(f"util.metal {vname} binds MtlTransform at buffer(1)", "[[buffer(1)]]" in blk)

color_f_blk = extract_shader_block(util_msl, "color_frag_spv")
color_f_glsl = strip_comments(open(os.path.join(shdir, "color.frag")).read())
check("util.metal color_frag_spv [[function_constant(4)]] matches color.frag",
      {k: v[0] for k, v in glsl_spec_consts(color_f_glsl).items()} == {k: v[0] for k, v in msl_func_consts(color_f_blk).items()})

dot_f_blk = extract_shader_block(util_msl, "dot_frag_spv")
check("util.metal dot_frag_spv has [[early_fragment_tests]] and no discard/SSBO",
      "[[early_fragment_tests]]" in dot_f_blk and "discard_fragment" not in dot_f_blk and "device " not in dot_f_blk)

fog_v_blk = extract_shader_block(util_msl, "fog_vert_spv")
fog_v_glsl = strip_comments(open(os.path.join(shdir, "fog.vert")).read())
fog_f_blk = extract_shader_block(util_msl, "fog_frag_spv")
fog_f_glsl = strip_comments(open(os.path.join(shdir, "fog.frag")).read())
check("util.metal fog_vert/fog_frag [[user(loc4)]] matches fog.vert/fog.frag",
      glsl_out_attrs(fog_v_glsl) == msl_user_locs(fog_v_blk) == msl_user_locs(fog_f_blk) == glsl_in_attrs(fog_f_glsl))
check("util.metal fog_frag_spv texture(1) matches fog.frag set=2",
      {s - 1 for s in glsl_samplers(fog_f_glsl).keys()} == set(msl_textures(fog_f_blk).keys()))
check("util.metal fog_frag_spv binds UBO at buffer(0)", "[[buffer(0)]]" in fog_f_blk)

qlpost_msl = strip_comments(open(os.path.join(mtl_shdir, "qlpost.metal")).read())
gamma_v_glsl = strip_comments(open(os.path.join(shdir, "gamma.vert")).read())
gamma_v_blk = extract_shader_block(qlpost_msl, "gamma_vert_spv")
check("qlpost.metal PostVaryings [[user(loc0)]] matches gamma.vert layout(location) out",
      glsl_out_attrs(gamma_v_glsl) == msl_user_locs(qlpost_msl))
check("qlpost.metal gamma_vert_spv uses [[vertex_id]] with 0 vertex attributes",
      "[[vertex_id]]" in gamma_v_blk and not msl_in_attrs(gamma_v_blk))

post_frags = [
    ("gamma_frag_spv", "gamma.frag"),
    ("bloom_frag_spv", "bloom.frag"),
    ("blur_frag_spv", "blur.frag"),
    ("blend_frag_spv", "blend.frag"),
    ("qlbright_frag_spv", "qlbright.frag"),
    ("qlblur_frag_spv", "qlblur.frag"),
    ("qlbloom_frag_spv", "qlbloom.frag"),
    ("qlcombine_frag_spv", "qlcombine.frag"),
    ("qlbloomgamma_frag_spv", "qlbloomgamma.frag"),
    ("qlcopy_frag_spv", "qlcopy.frag"),
]
for sname, gfile in post_frags:
    blk = extract_shader_block(qlpost_msl, sname)
    gtxt = strip_comments(open(os.path.join(shdir, gfile)).read())
    g_tex = set(glsl_samplers(gtxt).keys())
    m_tex = set(msl_textures(blk).keys())
    m_smp = set(msl_samplers(blk).keys())
    check(f"qlpost.metal {sname} texture(n) matches {gfile} set=n", g_tex == m_tex and m_tex == m_smp,
          f"glsl={g_tex} msl_tex={m_tex} msl_smp={m_smp}")
    g_fc = {k: v[0] for k, v in glsl_spec_consts(gtxt).items()}
    m_fc = {k: v[0] for k, v in msl_func_consts(blk).items()}
    check(f"qlpost.metal {sname} [[function_constant]] matches {gfile}", g_fc == m_fc,
          f"glsl={g_fc} msl={m_fc}")
    if "push_constant" in gtxt:
        check(f"qlpost.metal {sname} binds push constant at buffer(1)", "[[buffer(1)]]" in blk)

gamma_in_blk = extract_shader_block(qlpost_msl, "gamma_inplace_frag_spv")
gamma_f_glsl = strip_comments(open(os.path.join(shdir, "gamma.frag")).read())
check("qlpost.metal gamma_inplace_frag_spv reads [[color(0)]] with 0 textures/samplers",
      "[[color(0)]]" in gamma_in_blk and not msl_textures(gamma_in_blk) and not msl_samplers(gamma_in_blk))
check("qlpost.metal gamma_inplace_frag_spv [[function_constant]] matches gamma.frag",
      {k: v[0] for k, v in glsl_spec_consts(gamma_f_glsl).items()} == {k: v[0] for k, v in msl_func_consts(gamma_in_blk).items()},
      f"glsl={glsl_spec_consts(gamma_f_glsl)} msl={msl_func_consts(gamma_in_blk)}")

with tempfile.TemporaryDirectory(prefix="mtl-shaders-test-") as tmp:
    drv = os.path.join(tmp, "test_shaders.c")
    exe = os.path.join(tmp, "test_shaders")
    with open(drv, "w") as f:
        f.write(r'''
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "mtl_shaders.h"

int main(void) {
    assert(mtl_shader_variant_count() == 81);
    assert(mtl_shader_find("gamma_inplace_frag_spv") != NULL);
    for (size_t i = 0; i < mtl_shader_variant_count(); i++) {
        const mtl_shader_variant_t *v = mtl_shader_find(mtl_shader_variants[i].name);
        assert(v == &mtl_shader_variants[i]);
    }
    assert(mtl_shader_find(NULL) == NULL);
    assert(mtl_shader_find("") == NULL);
    assert(mtl_shader_find("no_such_shader") == NULL);

    assert(strcmp(mtl_shader_gen_vert(0, 0, 0, 0)->name, "vert_tx0") == 0);
    assert(strcmp(mtl_shader_gen_vert(0, 0, 1, 1)->name, "vert_tx0_env_fog") == 0);
    assert(mtl_shader_gen_vert(0, 1, 0, 0) == NULL);
    assert(strcmp(mtl_shader_gen_vert(1, 1, 1, 1)->name, "vert_tx1_cl_env_fog") == 0);
    assert(strcmp(mtl_shader_gen_vert(2, 1, 1, 1)->name, "vert_tx2_cl_env_fog") == 0);
    assert(mtl_shader_gen_vert(3, 0, 0, 0) == NULL);

    assert(strcmp(mtl_shader_gen_vert_ident(1, 1, 1)->name, "vert_tx1_ident1_env_fog") == 0);
    assert(mtl_shader_gen_vert_ident(2, 0, 0) == NULL);
    assert(strcmp(mtl_shader_gen_vert_fixed(1, 1, 0)->name, "vert_tx1_fixed_env") == 0);
    assert(mtl_shader_gen_vert_fixed(2, 0, 0) == NULL);

    assert(strcmp(mtl_shader_gen_frag(0, 0, 1)->name, "frag_tx0_fog") == 0);
    assert(mtl_shader_gen_frag(0, 1, 0) == NULL);
    assert(strcmp(mtl_shader_gen_frag(2, 1, 1)->name, "frag_tx2_cl_fog") == 0);
    assert(strcmp(mtl_shader_gen_frag_ident(1, 1)->name, "frag_tx1_ident1_fog") == 0);
    assert(strcmp(mtl_shader_gen_frag_fixed(0, 1)->name, "frag_tx0_fixed_fog") == 0);
    assert(strcmp(mtl_shader_gen_frag_ent(1)->name, "frag_tx0_ent_fog") == 0);
    assert(strcmp(mtl_shader_light_vert(1)->name, "vert_light_fog") == 0);
    assert(strcmp(mtl_shader_light_frag(1, 1)->name, "frag_light_line_fog") == 0);
    return 0;
}
''')
    res_cc = subprocess.run(
        ["cc", "-std=c99", "-Wall", "-Wextra", "-Werror",
         "-I", os.path.join(repo, "renderermtl"),
         drv, manifest_c, "-o", exe],
        capture_output=True, text=True
    )
    check("mtl_shaders.c compiles cleanly with cc -std=c99 -Wall -Wextra -Werror",
          res_cc.returncode == 0, res_cc.stderr.strip())
    if res_cc.returncode == 0:
        res_run = subprocess.run([exe], capture_output=True, text=True)
        check("mtl_shaders.c lookup helpers pass assertions", res_run.returncode == 0, res_run.stderr.strip())

    mk_test = os.path.join(tmp, "test.mk")
    with open(mk_test, "w") as f:
        f.write(f"""
RMTL_SHADER_SRC_DIR := {mtl_shdir}
RMTL_SHADER_OBJ_DIR := {tmp}/air
RMTL_METALLIB       := {tmp}/renderermtl.metallib
Q :=
include {shaders_mk}
.PHONY: all
all: $(RMTL_METALLIB)
""")
    res_mk = subprocess.run(
        ["make", "-n", "-f", mk_test, "all"],
        capture_output=True, text=True
    )
    check("shaders.mk dry-run expands cleanly with GNU make", res_mk.returncode == 0, res_mk.stderr.strip())
    if res_mk.returncode == 0:
        metal_cmds = [l for l in res_mk.stdout.splitlines() if "xcrun -sdk macosx metal " in l]
        metallib_cmds = [l for l in res_mk.stdout.splitlines() if "xcrun -sdk macosx metallib " in l]
        check(f"shaders.mk dry-run emits {expected_total} xcrun metal -Werror commands",
              len(metal_cmds) == expected_total and all("-Werror" in l for l in metal_cmds),
              f"got {len(metal_cmds)}")
        check(f"shaders.mk dry-run emits 1 xcrun metallib link command with {expected_total} .air inputs",
              len(metallib_cmds) == 1 and metallib_cmds[0].count(".air") == expected_total,
              f"cmds={len(metallib_cmds)}")

print(f"{pass_cnt} checks, {fail_cnt} failures")
sys.exit(0 if fail_cnt == 0 else 1)
PY
