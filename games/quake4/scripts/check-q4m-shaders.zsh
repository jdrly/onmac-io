#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail

repo="${0:A:h:h}"
keys_only=0
keylog=""

while (( $# )); do
  case "$1" in
    --keys-only)
      keys_only=1 ;;
    --keys)
      shift
      (( $# )) || { print -u2 -r -- "[check-q4m-shaders] --keys requires a file argument"; exit 1; }
      keylog="$1" ;;
    -*)
      print -u2 -r -- "[check-q4m-shaders] unknown option: $1"
      exit 1 ;;
    *)
      keylog="$1" ;;
  esac
  shift
done

if [[ -n "$keylog" && ! -f "$keylog" ]]; then
  print -u2 -r -- "[check-q4m-shaders] keylog file not found: $keylog"
  exit 1
fi

if (( keys_only )) && [[ -z "$keylog" ]]; then
  print -u2 -r -- "[check-q4m-shaders] --keys-only requires a keylog file"
  exit 1
fi

run_throttled() {
  if [[ "$(uname -s)" == Linux ]]; then
    nice -n 19 "$@"
  else
    "$@"
  fi
}

if (( ! keys_only )); then
  python3 - "$repo" <<'PY'
import glob
import os
import re
import sys

repo = sys.argv[1]
q4mtl = os.path.join(repo, "q4mtl")
shdir = os.path.join(q4mtl, "shaders")
toolsdir = os.path.join(q4mtl, "tools")

pass_cnt = 0
fail_cnt = 0

def check(desc, cond, detail=""):
    global pass_cnt, fail_cnt
    if cond:
        pass_cnt += 1
    else:
        fail_cnt += 1
        print(f"FAIL: {desc}" + (f": {detail}" if detail else ""), file=sys.stderr)

def strip_comments(text):
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    text = re.sub(r"//[^\n]*", "", text)
    return text

expected_metal_files = [
    "q4m_gui.metal",
    "q4m_ambient.metal",
    "q4m_interaction.metal",
    "q4m_shadow.metal",
    "q4m_fog.metal",
    "q4m_blendlight.metal",
    "q4m_softparticle.metal",
    "q4m_material.metal",
    "q4m_post.metal",
    "q4m_debug.metal",
    "q4m_playervis.metal",
]

req_files = [
    "q4mtl/shaders/q4m_common.h",
    "q4mtl/shaders/meson.build",
    "q4mtl/q4m_variants.h",
    "q4mtl/q4m_pipeline_desc.h",
    "q4mtl/q4m_variants.cpp",
    "q4mtl/tools/q4mshadercheck.m",
] + [f"q4mtl/shaders/{f}" for f in expected_metal_files]

for rel in req_files:
    check(f"{rel} exists", os.path.isfile(os.path.join(repo, rel)))

if fail_cnt:
    print(f"check-q4m-shaders (static): {pass_cnt} checks, {fail_cnt} failures", file=sys.stderr)
    sys.exit(1)

actual_metal_files = sorted(os.path.basename(p) for p in glob.glob(os.path.join(shdir, "*.metal")))
check("q4mtl/shaders/ has exact 11 .metal files", actual_metal_files == sorted(expected_metal_files),
      f"got {actual_metal_files}")

for rel in req_files:
    raw = open(os.path.join(repo, rel), encoding="utf-8").read()
    check(f"{rel} carries SPDX GPL-3.0-or-later header",
          "SPDX-License-Identifier: GPL-3.0-or-later" in raw.splitlines()[0:3][0]
          or any("SPDX-License-Identifier: GPL-3.0-or-later" in ln for ln in raw.splitlines()[:5]))

for pattern in ("q4mtl/*.[chm]", "q4mtl/*.cpp", "q4mtl/*.mm", "q4mtl/shaders/*", "q4mtl/tools/*"):
    for path in sorted(glob.glob(os.path.join(repo, pattern))):
        if not os.path.isfile(path):
            continue
        rel = os.path.relpath(path, repo)
        body = strip_comments(open(path, encoding="utf-8").read())
        check(f"{rel} has zero newLibraryWithSource references", "newLibraryWithSource" not in body)
        check(f"{rel} has zero MTLCompileOptions references", "MTLCompileOptions" not in body)
        if rel.startswith(("q4mtl/shaders/", "q4mtl/q4m_variants.", "q4mtl/tools/q4mshadercheck.m")):
            bad_inc = re.findall(
                r'#\s*(?:include|import)\s*[<"]([^>"]*(?:GL/|qgl\.h|SDL_opengl|SDL_vulkan|glext|glcorearb|OpenGL/|vulkan|MoltenVK|glmt)[^>"]*)[>"]',
                body,
                flags=re.I,
            )
            check(f"{rel} includes zero OpenGL/Vulkan/glmt headers", not bad_inc, str(bad_inc))

common_h = strip_comments(open(os.path.join(shdir, "q4m_common.h"), encoding="utf-8").read())
variants_h = strip_comments(open(os.path.join(q4mtl, "q4m_variants.h"), encoding="utf-8").read())
variants_cpp = strip_comments(open(os.path.join(q4mtl, "q4m_variants.cpp"), encoding="utf-8").read())
buffers = open(os.path.join(q4mtl, "q4m_buffers.mm"), encoding="utf-8").read()
ring = buffers.split("static bool q4m_alloc_dyn_ring", 1)[1].split("bool q4m_buffers_init", 1)[0]
for field in ("dynBuf", "dynPtr", "dynCursor"):
    check(f"ring growth publishes {field} only after all allocations succeed",
          ring.find("m->" + field) > ring.rfind("return false;") > ring.find("newBufferWithLength:") > 0)

encode = open(os.path.join(q4mtl, "q4m_encode.mm"), encoding="utf-8").read()
for kind in ("vb", "ib"):
    branch = encode.split(f"Q4M_DRAW_FLAG_{kind.upper()}_STATIC", 1)[1].split("q4m_resolve_dyn", 1)[0]
    check(f"invalid static {kind} skips draw before dynamic lookup",
          "break;" in branch and "} else if" in branch and "Q4M_MAX_STATIC_BUFS" in branch
          and "== 0u" in branch and "!m->staticBufs" in branch)

interaction = open(os.path.join(q4mtl, "q4m_interaction.cpp"), encoding="utf-8").read()
for fn in ("Q4M_StencilShadowPass", "Q4M_CreateSingleDrawInteractions"):
    body = interaction.split(fn + "(", 1)[1].split("\n}", 1)[0]
    check(f"{fn} clips against the stencil clear rectangle", "Q4M_EmitLightScissor(" in body
          and "Q4M_EmitSurfScissor(" not in body)
check("stencil clear and light draws share the view/light intersection",
      "s_inter.lightClip = viewDef->scissor;" in interaction
      and "s_inter.lightClip.Intersect( vLight->scissorRect );" in interaction
      and "Q4M_EmitStencilClearQuad( viewDef, s_inter.lightClip," in interaction
      and "clip.Intersect( surf->scissorRect );" in interaction)
stages = interaction.split("for ( int surfaceStageNum", 1)[1].split("switch ( surfaceStage->lighting )", 1)[0]
flush = stages.split("Q4M_SubmitInteraction(", 1)
for stage in ("diffuse", "specular"):
    check(f"repeated {stage} flushes and clears both images",
          len(flush) == 2 and f"SL_{stage.upper()} && inter.{stage}Image != NULL" in flush[0]
          and all(f"inter.{image}Image = NULL;" in flush[1] for image in ("diffuse", "specular"))
          and "inter.flatDiffuseParams.Zero();" in flush[1])

shaders_meson = open(os.path.join(shdir, "meson.build"), encoding="utf-8").read()
q4mtl_meson = open(os.path.join(q4mtl, "meson.build"), encoding="utf-8").read()

check("q4mtl/meson.build compiles q4m_variants.cpp", "'q4m_variants.cpp'" in q4mtl_meson)
check("q4mtl/meson.build includes subdir('shaders') on darwin", "subdir('shaders')" in q4mtl_meson)

check("shaders/meson.build uses -std=metal3.1", "'-std=metal3.1'" in shaders_meson)
check("shaders/meson.build uses -O2 and -Werror", "'-O2'" in shaders_meson and "'-Werror'" in shaders_meson)
check("shaders/meson.build produces q4mtl.metallib", "'q4mtl.metallib'" in shaders_meson)
check("shaders/meson.build tracks q4m_common.h as depend_files", "files('q4m_common.h')" in shaders_meson)

meson_stems = re.findall(r"'(q4m_[a-z]+)'", shaders_meson.split("q4m_shader_sources", 1)[1].split("]", 1)[0])
expected_stems = [f[:-6] for f in expected_metal_files]
check("shaders/meson.build lists exact 11 .metal stems", meson_stems == expected_stems,
      f"got {meson_stems} want {expected_stems}")

fc_macros = {}
for m in re.finditer(r"#define\s+Q4M_FC_([A-Z0-9_]+)\s+(\d+)", common_h):
    if m.group(1) != "COUNT":
        fc_macros[int(m.group(2))] = m.group(1)

expected_fc = {
    0: "ALPHATEST",
    1: "VERTEXCOLOR",
    2: "TEXGEN",
    3: "CUBE",
    4: "AMBIENTLIGHT",
    5: "PARALLAX",
    6: "LOWERORIGIN",
    7: "HAZE",
    8: "TILEGAMMA",
}
check("q4m_common.h defines Q4M_FC_0..8 matching architecture spec", fc_macros == expected_fc,
      f"got {fc_macros}")

descriptor = open(os.path.join(q4mtl, "q4m_pipeline_desc.h"), encoding="utf-8").read()
bindings = re.findall(r"atIndex:Q4M_FC_(\w+)", descriptor)
check("shared PSO descriptor binds all function constants in index order",
      bindings == list(expected_fc.values()), str(bindings))

msl_fcs = {}
for m in re.finditer(
    r"constant\s+(?:int|bool)\s+(fc_[A-Za-z0-9_]+)\s*\[\[\s*function_constant\s*\(\s*Q4M_FC_([A-Z0-9_]+)\s*\)\s*\]\]",
    common_h,
):
    msl_fcs[m.group(2)] = m.group(1)

expected_msl_fcs = {
    "ALPHATEST": "fc_alphaTest",
    "VERTEXCOLOR": "fc_vertexColor",
    "TEXGEN": "fc_texgen",
    "CUBE": "fc_cube",
    "AMBIENTLIGHT": "fc_ambientLight",
    "PARALLAX": "fc_parallax",
    "LOWERORIGIN": "fc_lowerOrigin",
    "HAZE": "fc_haze",
    "TILEGAMMA": "fc_tileGamma",
}
check("q4m_common.h declares MSL [[function_constant(0..8)]] with exact names",
      msl_fcs == expected_msl_fcs, f"got {msl_fcs}")

manifest_rows = re.findall(
    r'\{\s*"([a-z0-9_]+)"\s*,\s*Q4M_STAGE_(VERTEX|FRAGMENT)\s*,\s*"([^"]+)"\s*,\s*Q4M_TIER_(CORE|MATERIAL|POST)\s*,',
    variants_cpp,
)
check("q4m_variants.cpp defines exact 56 manifest entries", len(manifest_rows) == 56, f"got {len(manifest_rows)}")
manifest_map = {}
for name, stage, mfile, tier in manifest_rows:
    manifest_map[name] = (stage, mfile, tier)
check("q4m_variants.cpp manifest names are unique", len(manifest_map) == len(manifest_rows))

msl_entries = {}
msl_texts = {}
for fname in expected_metal_files:
    txt = strip_comments(open(os.path.join(shdir, fname), encoding="utf-8").read())
    msl_texts[fname] = txt
    for m in re.finditer(r"\b(vertex|fragment)\s+[A-Za-z0-9_<>]+\s+([a-z0-9_]+)\s*\(", txt):
        stage = "VERTEX" if m.group(1) == "vertex" else "FRAGMENT"
        ename = m.group(2)
        check(f"no duplicate MSL entry point {ename}", ename not in msl_entries)
        msl_entries[ename] = (stage, fname)

check("MSL entry points match q4m_variants.cpp manifest names 1:1",
      set(msl_entries.keys()) == set(manifest_map.keys()),
      f"diff={set(msl_entries.keys()) ^ set(manifest_map.keys())}")

for ename, (m_stage, m_file, _) in manifest_map.items():
    if ename in msl_entries:
        s_stage, s_file = msl_entries[ename]
        check(f"entry {ename} stage & file match ({m_stage}, {m_file})",
              (s_stage, s_file) == (m_stage, m_file),
              f"msl={(s_stage, s_file)} manifest={(m_stage, m_file)}")

for fname, txt in msl_texts.items():
    for struct_ty, buf_idx in re.findall(r"constant\s+(Q4M[A-Za-z]+)\s*&\s*\w+\s*\[\[\s*buffer\s*\(\s*(\d+)\s*\)\s*\]\]", txt):
        idx = int(buf_idx)
        if struct_ty == "Q4MDraw":
            check(f"{fname}: Q4MDraw bound at buffer(2)", idx == 2, f"got buffer({idx})")
        elif struct_ty == "Q4MInteraction":
            check(f"{fname}: Q4MInteraction bound at buffer(3)", idx == 3, f"got buffer({idx})")
        elif struct_ty in ("Q4MStage", "Q4MMaterialParms"):
            check(f"{fname}: {struct_ty} bound at buffer(4)", idx == 4, f"got buffer({idx})")
        else:
            check(f"{fname}: known uniform struct {struct_ty}", False, f"buffer({idx})")

    for attr_idx in re.findall(r"\[\[\s*attribute\s*\(\s*(\d+)\s*\)\s*\]\]", txt):
        idx = int(attr_idx)
        check(f"{fname}: attribute({idx}) in valid 0..5 range", 0 <= idx <= 5)

inter_txt = msl_texts["q4m_interaction.metal"]
inter_tex = sorted(int(x) for x in re.findall(r"texture2d<float>\s+\w+\s*\[\[\s*texture\s*\(\s*(\d+)\s*\)\s*\]\]", inter_txt))
inter_smp = sorted(int(x) for x in re.findall(r"sampler\s+\w+\s*\[\[\s*sampler\s*\(\s*(\d+)\s*\)\s*\]\]", inter_txt))
check("q4m_interaction.metal binds t0..t5 and s0..s5", inter_tex == [0, 1, 2, 3, 4, 5] and inter_smp == [0, 1, 2, 3, 4, 5],
      f"tex={inter_tex} smp={inter_smp}")

pvis_txt = msl_texts["q4m_playervis.metal"]
pvis_tex = sorted(int(x) for x in re.findall(r"texture2d<float>\s+\w+\s*\[\[\s*texture\s*\(\s*(\d+)\s*\)\s*\]\]", pvis_txt))
pvis_smp = sorted(int(x) for x in re.findall(r"sampler\s+\w+\s*\[\[\s*sampler\s*\(\s*(\d+)\s*\)\s*\]\]", pvis_txt))
check("q4m_playervis.metal binds t0..t1 and s0..s1", pvis_tex == [0, 1] and pvis_smp == [0, 1],
      f"tex={pvis_tex} smp={pvis_smp}")

shadow_txt = msl_texts["q4m_shadow.metal"]
check("q4m_shadow.metal is vertex-only (no fragment stage)", "fragment " not in shadow_txt)

meson_build_txt = strip_comments(open(os.path.join(shdir, "meson.build"), encoding="utf-8").read())
any_invariant = any("invariant" in txt for txt in msl_texts.values())
if any_invariant:
    check("q4mtl/shaders/meson.build passes -fpreserve-invariance when shaders use [[invariant]]",
          "-fpreserve-invariance" in meson_build_txt)
for fname, txt in msl_texts.items():
    if fname == "q4m_post.metal":
        continue
    for ret_ty in sorted(set(re.findall(r"\bvertex\s+([A-Za-z0-9_]+)\s+[a-z0-9_]+\s*\(", txt))):
        m_st = re.search(rf"\bstruct\s+{re.escape(ret_ty)}\s*\{{(.*?)\}};", txt, flags=re.S)
        check(f"{fname}: vertex output struct {ret_ty} uses [[position, invariant]]",
              m_st is not None and re.search(r"\[\[\s*position\s*,\s*invariant\s*\]\]", m_st.group(1)) is not None)

post_txt = msl_texts["q4m_post.metal"]
m_fs_vs = re.search(r"vertex\s+PostOut\s+fullscreen_vs\s*\((.*?)\)\s*\{", post_txt, flags=re.S)
check("q4m_post.metal fullscreen_vs uses [[vertex_id]] with 0 vertex attributes",
      bool(m_fs_vs) and "[[vertex_id]]" in m_fs_vs.group(1) and "[[stage_in]]" not in m_fs_vs.group(1))
m_tile = re.search(r"fragment\s+float4\s+colormap_tile_fs\s*\((.*?)\)\s*\{", post_txt, flags=re.S)
check("q4m_post.metal colormap_tile_fs reads [[color(0)]] with 0 textures/samplers",
      bool(m_tile) and "[[color(0)]]" in m_tile.group(1)
      and "[[texture(" not in m_tile.group(1) and "[[sampler(" not in m_tile.group(1))

vk_shdir = os.path.join(repo, "work/q4m/src/src/renderer/Vulkan/shaders")
if os.path.isdir(vk_shdir):
    def glsl_sampler_sets(fname):
        gtxt = strip_comments(open(os.path.join(vk_shdir, fname), encoding="utf-8").read())
        return sorted(int(s) for s in re.findall(r"layout\s*\(\s*set\s*=\s*(\d+)\s*,\s*binding\s*=\s*0\s*\)\s+uniform\s+sampler(?:2D|Cube)", gtxt))

    check("interaction_fs textures match openQ4 interaction.frag sets 0..5",
          glsl_sampler_sets("interaction.frag") == inter_tex,
          f"vk={glsl_sampler_sets('interaction.frag')} msl={inter_tex}")

    fog_tex = sorted(int(x) for x in re.findall(r"\[\[\s*texture\s*\(\s*(\d+)\s*\)\s*\]\]", msl_texts["q4m_fog.metal"]))
    check("fog_fs textures match openQ4 fog.frag sets 0..1",
          glsl_sampler_sets("fog.frag") == fog_tex,
          f"vk={glsl_sampler_sets('fog.frag')} msl={fog_tex}")

    bl_tex = sorted(int(x) for x in re.findall(r"\[\[\s*texture\s*\(\s*(\d+)\s*\)\s*\]\]", msl_texts["q4m_blendlight.metal"]))
    check("blendlight_fs textures match openQ4 blend_light.frag sets 0..1",
          glsl_sampler_sets("blend_light.frag") == bl_tex,
          f"vk={glsl_sampler_sets('blend_light.frag')} msl={bl_tex}")

    sp_tex = sorted(int(x) for x in re.findall(r"\[\[\s*texture\s*\(\s*(\d+)\s*\)\s*\]\]", msl_texts["q4m_softparticle.metal"]))
    check("softparticle_fs textures match openQ4 soft_particle.frag sets 0..1 (set 2 is r_smokeLighting only)",
          glsl_sampler_sets("soft_particle.frag") == [*sp_tex, 2] and sp_tex == [0, 1],
          f"vk={glsl_sampler_sets('soft_particle.frag')} msl={sp_tex}")

    vk_inter_v = strip_comments(open(os.path.join(vk_shdir, "interaction.vert"), encoding="utf-8").read())
    m_blk = re.search(r"uniform\s+InteractionBlock\s*\{(.*?)\}", vk_inter_v, flags=re.S)
    vk_fields = re.findall(r"\bvec4\s+(\w+)\s*;", m_blk.group(1)) if m_blk else []
    m_q4m_inter = re.search(r"typedef\s+struct\s*\{([^}]*)\}\s*Q4MInteraction\s*;", common_h, flags=re.S)
    msl_fields = re.findall(r"\bq4m_float4\s+(\w+)\s*;", m_q4m_inter.group(1)) if m_q4m_inter else []
    check("Q4MInteraction fields match openQ4 InteractionBlock 1:1 in exact order",
          vk_fields == msl_fields, f"vk={vk_fields} msl={msl_fields}")

print(f"check-q4m-shaders (static): {pass_cnt} checks, {fail_cnt} failures")
sys.exit(0 if fail_cnt == 0 else 1)
PY
fi

tmpdir="$(mktemp -d "${TMPDIR:-/tmp}/q4m-shaders-check-XXXXXX")"
trap 'rm -rf "$tmpdir"' EXIT

c11_probe="$tmpdir/c11_probe.c"
cat > "$c11_probe" <<'EOF'
#include "q4m_variants.h"
int q4m_c11_probe(void) {
    return (int)sizeof(Q4MInteraction) + (int)sizeof(Q4MDraw) + (int)sizeof(Q4MStage);
}
EOF
run_throttled cc -std=c11 -Wall -Wextra -Werror -fsyntax-only -I"$repo/q4mtl" "$c11_probe"

harness_cpp="$tmpdir/check_manifest.cpp"
harness_bin="$tmpdir/check_manifest"
cat > "$harness_cpp" <<'EOF'
#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>

#include "q4m_variants.h"

static void collect_cb(q4m_pso_key_t key, void *ctx) {
    auto *vec = static_cast<std::vector<uint64_t> *>(ctx);
    vec->push_back(q4m_pso_key_pack(key));
}

static int verify_manifest() {
    int errs = 0;
    const size_t nfn = q4m_shader_function_count();
    if (nfn != 56u) {
        std::fprintf(stderr, "FAIL: expected 56 manifest functions, got %zu\n", nfn);
        errs++;
    }
    for (size_t i = 0; i < nfn; ++i) {
        const q4m_shader_func_t *fn = q4m_shader_function_at(i);
        if (fn == nullptr || q4m_shader_function_find(fn->name) != fn) {
            std::fprintf(stderr, "FAIL: lookup failed for manifest index %zu\n", i);
            errs++;
        }
    }
    if (q4m_shader_function_find(nullptr) != nullptr || q4m_shader_function_find("nonexistent_fn") != nullptr) {
        std::fprintf(stderr, "FAIL: invalid lookup returned non-null\n");
        errs++;
    }

    std::vector<bool> covered(nfn, false);
    const q4m_color_fmt_t fmts[2] = { Q4M_COLOR_FMT_BGRA8, Q4M_COLOR_FMT_RGBA16F };
    const uint8_t sample_counts[2] = { 1u, 4u };

    size_t core_cnt = 0, mat_cnt = 0, post_cnt = 0, all_cnt = 0;
    for (int fi = 0; fi < 2; ++fi) {
        for (int si = 0; si < 2; ++si) {
            std::vector<uint64_t> keys;
            q4m_variant_cfg_t cfg = { true, true, true, fmts[fi], sample_counts[si] };
            q4m_variants_enumerate(&cfg, collect_cb, &keys);

            std::vector<uint64_t> sorted = keys;
            std::sort(sorted.begin(), sorted.end());
            for (size_t i = 1; i < sorted.size(); ++i) {
                if (sorted[i] == sorted[i - 1]) {
                    char buf[256];
                    q4m_pso_key_format(q4m_pso_key_unpack(sorted[i]), buf, sizeof(buf));
                    std::fprintf(stderr, "FAIL: duplicate key in manifest: %s\n", buf);
                    errs++;
                    break;
                }
            }

            for (uint64_t raw : keys) {
                q4m_pso_key_t k = q4m_pso_key_unpack(raw);
                if (q4m_pso_key_pack(k) != raw) {
                    std::fprintf(stderr, "FAIL: pack/unpack roundtrip mismatch for 0x%016llx\n",
                        static_cast<unsigned long long>(raw));
                    errs++;
                    break;
                }
                const char *vs = q4m_vs_entry_name(static_cast<q4m_vs_t>(k.vs));
                const char *fs = q4m_fs_entry_name(static_cast<q4m_fs_t>(k.fs));
                if (vs == nullptr) {
                    std::fprintf(stderr, "FAIL: null vs name for key 0x%016llx\n",
                        static_cast<unsigned long long>(raw));
                    errs++;
                    break;
                }
                for (size_t i = 0; i < nfn; ++i) {
                    const char *fn_name = q4m_shader_function_at(i)->name;
                    if (std::strcmp(fn_name, vs) == 0 || (fs != nullptr && std::strcmp(fn_name, fs) == 0)) {
                        covered[i] = true;
                    }
                }
            }

            if (fi == 0 && si == 0) {
                q4m_variant_cfg_t c_core = { true, false, false, fmts[fi], sample_counts[si] };
                q4m_variant_cfg_t c_mat  = { false, true, false, fmts[fi], sample_counts[si] };
                q4m_variant_cfg_t c_post = { false, false, true, fmts[fi], sample_counts[si] };
                core_cnt = q4m_variants_enumerate(&c_core, nullptr, nullptr);
                mat_cnt  = q4m_variants_enumerate(&c_mat, nullptr, nullptr);
                post_cnt = q4m_variants_enumerate(&c_post, nullptr, nullptr);
                all_cnt  = keys.size();
                if (core_cnt + mat_cnt + post_cnt != all_cnt) {
                    std::fprintf(stderr, "FAIL: tier counts do not sum to total (%zu+%zu+%zu != %zu)\n",
                        core_cnt, mat_cnt, post_cnt, all_cnt);
                    errs++;
                }
            }
        }
    }

    for (size_t i = 0; i < nfn; ++i) {
        if (!covered[i]) {
            std::fprintf(stderr, "FAIL: manifest function '%s' is never referenced by any PSO key\n",
                q4m_shader_function_at(i)->name);
            errs++;
        }
    }

    std::printf("check-q4m-shaders (manifest): functions=%zu core=%zu material=%zu post=%zu per_cfg=%zu total_4cfg=%zu (0 duplicates)\n",
        nfn, core_cnt, mat_cnt, post_cnt, all_cnt, all_cnt * 4u);
    return errs;
}

static int verify_keylog(const char *path) {
    FILE *fp = std::fopen(path, "r");
    if (fp == nullptr) {
        std::perror("fopen");
        return 2;
    }

    char line[512];
    std::vector<uint64_t> seen;
    int total = 0, covered = 0, unknown = 0;

    while (std::fgets(line, sizeof(line), fp) != nullptr) {
        unsigned long long raw = 0;
        if (std::sscanf(line, "key=0x%llx", &raw) != 1) {
            continue;
        }
        uint64_t v = static_cast<uint64_t>(raw);
        if (std::find(seen.begin(), seen.end(), v) != seen.end()) {
            continue;
        }
        seen.push_back(v);
        total++;

        q4m_pso_key_t key = q4m_pso_key_unpack(v);
        if (q4m_variants_contains_any(key)) {
            covered++;
        } else {
            char fmt[256];
            q4m_pso_key_format(key, fmt, sizeof(fmt));
            std::fprintf(stderr, "FAIL: keylog entry absent from manifest: %s\n", fmt);
            unknown++;
        }
    }
    std::fclose(fp);

    if (total == 0) {
        std::fprintf(stderr, "FAIL: keylog contained 0 keys: %s\n", path);
        return 1;
    }

    std::printf("check-q4m-shaders (keys): total=%d covered=%d unknown=%d\n", total, covered, unknown);
    return unknown == 0 ? 0 : 1;
}

int main(int argc, char **argv) {
    bool run_manifest = (argc < 2) || (std::strcmp(argv[1], "keys-only") != 0);
    int errs = 0;
    if (run_manifest) {
        errs += verify_manifest();
    }
    if (argc >= 3 && argv[2][0] != '\0') {
        errs += verify_keylog(argv[2]);
    }
    return errs == 0 ? 0 : 1;
}
EOF

run_throttled c++ -std=c++20 -O2 -Wall -Wextra -Werror \
  -I"$repo/q4mtl" "$harness_cpp" "$repo/q4mtl/q4m_variants.cpp" -o "$harness_bin"

if (( keys_only )); then
  "$harness_bin" keys-only "$keylog"
else
  "$harness_bin" full "$keylog"
fi
