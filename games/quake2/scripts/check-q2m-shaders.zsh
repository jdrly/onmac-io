#!/bin/zsh
# Static MSL shader, uniform-layout, GLS-bit, and 3-tier variant manifest audit for q2-metal.
#
#   scripts/check-q2m-shaders.zsh
#   scripts/check-q2m-shaders.zsh --keys <keylog> [--strict-core]
#   scripts/check-q2m-shaders.zsh --keys-only [--strict-core] <keylog>
set -euo pipefail

repo="${0:A:h:h}"
shared="${repo:h}/shared"
keys_only=0
strict_core=0
keylog=""

while (( $# )); do
  case "$1" in
    --keys-only)
      keys_only=1 ;;
    --keys)
      shift
      (( $# )) || { print -u2 -r -- "[check-q2m-shaders] --keys requires a file argument"; exit 1; }
      keylog="$1" ;;
    --strict-core)
      strict_core=1 ;;
    -*)
      print -u2 -r -- "[check-q2m-shaders] unknown option: $1"
      exit 1 ;;
    *)
      keylog="$1" ;;
  esac
  shift
done

if [[ -n "$keylog" && ! -f "$keylog" ]]; then
  print -u2 -r -- "[check-q2m-shaders] keylog file not found: $keylog"
  exit 1
fi

if (( keys_only )) && [[ -z "$keylog" ]]; then
  print -u2 -r -- "[check-q2m-shaders] --keys-only requires a keylog file"
  exit 1
fi

if (( ! keys_only )); then
  python3 - "$repo" <<'PY'
import glob, os, re, sys

repo = sys.argv[1]
q2mtl = os.path.join(repo, "q2mtl")
shdir = os.path.join(q2mtl, "shaders")
toolsdir = os.path.join(q2mtl, "tools")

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
    text = re.sub(r'/\*.*?\*/', '', text, flags=re.S)
    text = re.sub(r'//.*', '', text)
    return text

req_files = [
    "q2mtl/shaders/q2m_common.h",
    "q2mtl/shaders/q2m_world.metal",
    "q2mtl/shaders/q2m_util.metal",
    "q2mtl/shaders/meson.build",
    "q2mtl/tools/q2mshadercheck.m",
    "q2mtl/tools/meson.build",
]
for rel in req_files:
    check(f"{rel} exists", os.path.isfile(os.path.join(repo, rel)))

if fail_cnt:
    print(f"check-q2m-shaders (static): {pass_cnt} checks, {fail_cnt} failures", file=sys.stderr)
    sys.exit(1)

for pattern in ("q2mtl/*.[chm]", "q2mtl/shaders/*", "q2mtl/tools/*"):
    for path in sorted(glob.glob(os.path.join(repo, pattern))):
        if not os.path.isfile(path):
            continue
        rel = os.path.relpath(path, repo)
        raw = open(path).read()
        body = strip_comments(raw)
        bad_inc = re.findall(
            r'#\s*(?:include|import)\s*[<"]([^>"]*(?:GL/|qgl\.h|SDL_opengl|glext|glcorearb|OpenGL/|vulkan|MoltenVK|glmt)[^>"]*)[>"]',
            body, flags=re.I
        )
        check(f"{rel} includes zero OpenGL/Vulkan/glmt headers", not bad_inc, str(bad_inc))
        check(f"{rel} has zero newLibraryWithSource references", "newLibraryWithSource" not in body)

variants_h = strip_comments(open(os.path.join(q2mtl, "q2m_variants.h")).read())
variants_c = strip_comments(open(os.path.join(q2mtl, "q2m_variants.c")).read())
gl_h = strip_comments(open(os.path.join(q2mtl, "q2m_gl.h")).read())
common_h = strip_comments(open(os.path.join(shdir, "q2m_common.h")).read())
world_metal = strip_comments(open(os.path.join(shdir, "q2m_world.metal")).read())
util_metal = strip_comments(open(os.path.join(shdir, "q2m_util.metal")).read())
shaders_meson = open(os.path.join(shdir, "meson.build")).read()

vh_fc = {}
for m in re.finditer(r'\bQ2M_FC_([A-Z0-9_]+)\s*=\s*(\d+)', variants_h):
    name, idx = m.group(1), int(m.group(2))
    if name == "COUNT":
        continue
    vh_fc[idx] = "fc_" + name.lower()

msl_fc = {}
for m in re.finditer(r'constant\s+bool\s+(fc_[a-z0-9_]+)\s*\[\[\s*function_constant\s*\(\s*(\d+)\s*\)\s*\]\]', common_h):
    msl_fc[int(m.group(2))] = m.group(1)

check("q2m_variants.h defines 21 function constants (0..20)",
      len(vh_fc) == 21 and sorted(vh_fc.keys()) == list(range(21)),
      f"got {len(vh_fc)} keys={sorted(vh_fc.keys())}")
check("q2m_common.h defines 21 function constants (0..20)",
      len(msl_fc) == 21 and sorted(msl_fc.keys()) == list(range(21)),
      f"got {len(msl_fc)} keys={sorted(msl_fc.keys())}")
check("function constant indices and names match 1:1 between q2m_variants.h and q2m_common.h",
      vh_fc == msl_fc, f"diff={set(vh_fc.items()) ^ set(msl_fc.items())}")

vc_entries = sorted(set(re.findall(r'"(q2m_(?:vs|fs)_[a-z0-9_]+)"', variants_c)))
msl_world_entries = re.findall(r'\b(?:vertex|fragment)\s+\w+\s+(q2m_(?:vs|fs)_[a-z0-9_]+)\s*\(', world_metal)
msl_util_entries = re.findall(r'\b(?:vertex|fragment)\s+\w+\s+(q2m_(?:vs|fs)_[a-z0-9_]+)\s*\(', util_metal)
all_msl_entries = sorted(msl_world_entries + msl_util_entries)

expected_8 = sorted([
    "q2m_vs_generic",
    "q2m_vs_md2",
    "q2m_vs_md5",
    "q2m_vs_fullscreen",
    "q2m_fs_main",
    "q2m_fs_tile_gamma",
    "q2m_fs_gamma_fallback",
    "q2m_fs_clear",
])
check("q2m_variants.c names exact 8 shader entry points", vc_entries == expected_8, f"got {vc_entries}")
check("q2m_world.metal defines 4 entry points", len(msl_world_entries) == 4, f"got {msl_world_entries}")
check("q2m_util.metal defines 4 entry points", len(msl_util_entries) == 4, f"got {msl_util_entries}")
check("all 8 entry points in q2m_variants.c exist in .metal sources with no extras",
      all_msl_entries == vc_entries, f"msl={all_msl_entries} c={vc_entries}")

def extract_struct_body(text, pattern):
    m = re.search(pattern, text)
    if not m:
        return None
    i = m.end() - 1
    depth = 0
    start = i + 1
    while i < len(text):
        if text[i] == '{':
            depth += 1
        elif text[i] == '}':
            depth -= 1
            if depth == 0:
                return text[start:i]
        i += 1
    return None

def parse_field_names(body):
    out = []
    if not body:
        return out
    body_flat = re.sub(r'union\s*\{([^}]*)\}\s*;', r'\1', body, flags=re.S)
    for stmt in body_flat.split(';'):
        s = stmt.strip()
        if not s:
            continue
        m = re.search(r'([A-Za-z_][A-Za-z0-9_]*)(?:\s*\[\s*\d+\s*\])?\s*$', s)
        if m:
            out.append(m.group(1))
    return out

c_mesh_body = extract_struct_body(gl_h, r'typedef\s+struct\s*\{(?=[^}]*oldscale)')
c_ubo_body = extract_struct_body(gl_h, r'typedef\s+struct\s*\{(?=[^}]*m_vp)')
msl_mesh_body = extract_struct_body(common_h, r'struct\s+Q2MMeshBlock\s*\{')
msl_ubo_body = extract_struct_body(common_h, r'struct\s+Q2MUniforms\s*\{')

c_mesh_fields = parse_field_names(c_mesh_body)
msl_mesh_fields = parse_field_names(msl_mesh_body)
check("Q2MMeshBlock member order matches glMeshBlock_t",
      len(c_mesh_fields) == 14 and c_mesh_fields == msl_mesh_fields,
      f"c={c_mesh_fields} msl={msl_mesh_fields}")

c_ubo_fields = parse_field_names(c_ubo_body)
msl_ubo_fields = parse_field_names(msl_ubo_body)
check("Q2MUniforms member order matches glUniformBlock_t",
      len(c_ubo_fields) == 20 and c_ubo_fields == msl_ubo_fields,
      f"c={c_ubo_fields} msl={msl_ubo_fields}")

check("q2m_common.h asserts sizeof(Q2MMeshBlock) == 128",
      "sizeof(Q2MMeshBlock) == 128" in common_h)
check("q2m_common.h asserts sizeof(Q2MUniforms) == 384",
      "sizeof(Q2MUniforms) == 384" in common_h)
check("q2m_common.h asserts sizeof(Q2MBlurParams) == 412",
      "sizeof(Q2MBlurParams) == 412" in common_h)
check("q2m_common.h asserts Q2MUniforms member offsets",
      common_h.count("__builtin_offsetof(Q2MUniforms,") >= 18)

gls_shifts = {}
for m in re.finditer(r'#\s*define\s+(GLS_[A-Z0-9_]+)\s+BIT_ULL\((\d+)\)', gl_h):
    gls_shifts[m.group(1)] = int(m.group(2))

shader_mask_bits = {name: shift for name, shift in gls_shifts.items() if shift >= 6}
mapped_shifts = {}
for m in re.finditer(r'\{\s*(\d+)\s*,\s*(Q2M_FC_[A-Z0-9_]+)\s*\}', variants_c):
    mapped_shifts[int(m.group(1))] = m.group(2)

cpu_only_gls = {
    "GLS_MESH_MD2",
    "GLS_MESH_MD5",
    "GLS_SHADE_SMOOTH",
    "GLS_SCROLL_X",
    "GLS_SCROLL_Y",
    "GLS_SCROLL_FLIP",
    "GLS_SCROLL_SLOW",
}

unaccounted = []
for name, shift in sorted(shader_mask_bits.items(), key=lambda kv: kv[1]):
    in_map = shift in mapped_shifts
    in_cpu = name in cpu_only_gls
    if in_map == in_cpu:
        unaccounted.append(f"{name}(bit {shift}: mapped={in_map}, cpu_only={in_cpu})")

check("every GLS_* bit in GLS_SHADER_MASK (6..33) maps to a function constant or is CPU-only",
      len(shader_mask_bits) == 28 and len(mapped_shifts) == 21 and not unaccounted,
      f"bits={len(shader_mask_bits)} mapped={len(mapped_shifts)} bad={unaccounted}")

check("shaders/meson.build compiles with -std=metal3.1 -O2 -Werror and links q2pro.metallib",
      "-std=metal3.1" in shaders_meson and "-O2" in shaders_meson and "-Werror" in shaders_meson
      and "q2pro.metallib" in shaders_meson and "metallib" in shaders_meson)

print(f"check-q2m-shaders (static): {pass_cnt} checks, {fail_cnt} failures")
sys.exit(0 if fail_cnt == 0 else 1)
PY
fi

work_dir="${Q2M_WORK:-$repo/work/q2-metal}/tools"
mkdir -p "$work_dir"
tool="$work_dir/q2m_variant_check"
src_c="$work_dir/q2m_variant_check.c"

cat >"$src_c" <<'EOF'
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "q2m_variants.h"

typedef struct {
    uint64_t *items;
    size_t    len;
    size_t    cap;
} key_vec_t;

static void vec_push(key_vec_t *v, uint64_t val)
{
    if (v->len == v->cap) {
        size_t next = v->cap ? v->cap * 2u : 256u;
        uint64_t *p = (uint64_t *)realloc(v->items, next * sizeof(uint64_t));
        if (!p) {
            fprintf(stderr, "OOM\n");
            exit(2);
        }
        v->items = p;
        v->cap = next;
    }
    v->items[v->len++] = val;
}

static void collect_cb(q2m_pso_key_t key, void *ctx)
{
    vec_push((key_vec_t *)ctx, q2m_pso_key_pack(key));
}

static int cmp_u64(const void *a, const void *b)
{
    uint64_t x = *(const uint64_t *)a;
    uint64_t y = *(const uint64_t *)b;
    return (x > y) - (x < y);
}

static bool vec_contains_sorted(const key_vec_t *v, uint64_t val)
{
    size_t lo = 0, hi = v->len;
    while (lo < hi) {
        size_t mid = lo + (hi - lo) / 2u;
        if (v->items[mid] == val)
            return true;
        if (v->items[mid] < val)
            lo = mid + 1u;
        else
            hi = mid;
    }
    return false;
}

static int verify_manifest(void)
{
    int errs = 0;

    if (!q2m_vs_entry_name(Q2M_VS_GENERIC) || !q2m_vs_entry_name(Q2M_VS_MD2) ||
        !q2m_vs_entry_name(Q2M_VS_MD5) || !q2m_vs_entry_name(Q2M_VS_FULLSCREEN) ||
        !q2m_fs_entry_name(Q2M_FS_MAIN) || q2m_fs_entry_name(Q2M_FS_NONE) != NULL ||
        !q2m_fs_entry_name(Q2M_FS_TILE_GAMMA) || !q2m_fs_entry_name(Q2M_FS_GAMMA_FALLBACK) ||
        !q2m_fs_entry_name(Q2M_FS_CLEAR)) {
        fprintf(stderr, "FAIL: entry point name lookup mismatch\n");
        errs++;
    }

    const uint8_t samples_list[2] = { 1, 4 };
    for (int si = 0; si < 2; si++) {
        uint8_t s = samples_list[si];
        q2m_variant_cfg_t cfgs[4] = {
            { .fog = false, .bloom = false, .samples = s },
            { .fog = true,  .bloom = false, .samples = s },
            { .fog = false, .bloom = true,  .samples = s },
            { .fog = true,  .bloom = true,  .samples = s },
        };
        key_vec_t vecs[4];
        memset(vecs, 0, sizeof(vecs));

        for (int ci = 0; ci < 4; ci++) {
            size_t n = q2m_variants_enumerate(&cfgs[ci], collect_cb, &vecs[ci]);
            if (n == 0 || n != vecs[ci].len) {
                fprintf(stderr, "FAIL: empty/count mismatch tier=%d samples=%u\n", ci, s);
                errs++;
            }
            qsort(vecs[ci].items, vecs[ci].len, sizeof(uint64_t), cmp_u64);
            for (size_t i = 1; i < vecs[ci].len; i++) {
                if (vecs[ci].items[i] == vecs[ci].items[i - 1]) {
                    char fmt[160];
                    q2m_pso_key_format(q2m_pso_key_unpack(vecs[ci].items[i]), fmt, sizeof(fmt));
                    fprintf(stderr, "FAIL: duplicate key in tier=%d samples=%u: %s\n", ci, s, fmt);
                    errs++;
                    break;
                }
            }
        }

        if (!(vecs[0].len < vecs[1].len && vecs[0].len < vecs[2].len &&
              vecs[1].len < vecs[3].len && vecs[2].len < vecs[3].len)) {
            fprintf(stderr, "FAIL: tier counts not monotonic samples=%u (%zu, %zu, %zu, %zu)\n",
                    s, vecs[0].len, vecs[1].len, vecs[2].len, vecs[3].len);
            errs++;
        }

        for (size_t i = 0; i < vecs[0].len; i++) {
            q2m_pso_key_t k = q2m_pso_key_unpack(vecs[0].items[i]);
            if (q2m_pso_key_is_deferred_tier(k)) {
                char fmt[160];
                q2m_pso_key_format(k, fmt, sizeof(fmt));
                fprintf(stderr, "FAIL: core key marked deferred: %s\n", fmt);
                errs++;
                break;
            }
            if (!vec_contains_sorted(&vecs[3], vecs[0].items[i])) {
                fprintf(stderr, "FAIL: core key missing from all-tiers\n");
                errs++;
                break;
            }
        }

        for (size_t i = 0; i < vecs[3].len; i++) {
            q2m_pso_key_t k = q2m_pso_key_unpack(vecs[3].items[i]);
            bool single_tgt = (k.target == Q2M_TGT_QUARTER_0 || k.target == Q2M_TGT_QUARTER_1 || k.target == Q2M_TGT_PRESENT);
            if (single_tgt && k.samples != 1) {
                char fmt[160];
                q2m_pso_key_format(k, fmt, sizeof(fmt));
                fprintf(stderr, "FAIL: expected samples=1 for single-sample target: %s\n", fmt);
                errs++;
                break;
            }
            if (!single_tgt && k.samples != s) {
                char fmt[160];
                q2m_pso_key_format(k, fmt, sizeof(fmt));
                fprintf(stderr, "FAIL: expected samples=%u for multi-sample-capable target: %s\n", s, fmt);
                errs++;
                break;
            }
            if (!vec_contains_sorted(&vecs[0], vecs[3].items[i]) && !q2m_pso_key_is_deferred_tier(k)) {
                char fmt[160];
                q2m_pso_key_format(k, fmt, sizeof(fmt));
                fprintf(stderr, "FAIL: non-core key not marked deferred: %s\n", fmt);
                errs++;
                break;
            }
        }

        q2m_pso_key_t lit_water_opaque = {
            .fc      = Q2M_FC_BIT(Q2M_FC_REPLACE) | Q2M_FC_BIT(Q2M_FC_LIGHTMAP) | Q2M_FC_BIT(Q2M_FC_WARP) | Q2M_FC_BIT(Q2M_FC_INTENSITY),
            .vs      = Q2M_VS_GENERIC,
            .fs      = Q2M_FS_MAIN,
            .wmask   = 0xf,
            .layout  = Q2M_LAYOUT_VA_3D,
            .blend   = Q2M_BLEND_NONE,
            .target  = Q2M_TGT_FRAME,
            .samples = s,
        };
        q2m_pso_key_t lit_water_trans = {
            .fc      = Q2M_FC_BIT(Q2M_FC_LIGHTMAP) | Q2M_FC_BIT(Q2M_FC_WARP) | Q2M_FC_BIT(Q2M_FC_INTENSITY) | Q2M_FC_BIT(Q2M_FC_FOG_GLOBAL) | Q2M_FC_BIT(Q2M_FC_BLOOM_GEN),
            .vs      = Q2M_VS_GENERIC,
            .fs      = Q2M_FS_MAIN,
            .wmask   = 0xf,
            .layout  = Q2M_LAYOUT_VA_3D,
            .blend   = Q2M_BLEND_BLEND,
            .target  = Q2M_TGT_SCENE_BLOOM,
            .samples = s,
        };
        if (!vec_contains_sorted(&vecs[0], q2m_pso_key_pack(lit_water_opaque))) {
            fprintf(stderr, "FAIL: missing BSPX opaque lit-warp key for samples=%u\n", s);
            errs++;
        }
        if (!vec_contains_sorted(&vecs[3], q2m_pso_key_pack(lit_water_trans))) {
            fprintf(stderr, "FAIL: missing BSPX translucent lit-warp key for samples=%u\n", s);
            errs++;
        }

        if (s == 1) {
            printf("check-q2m-shaders (manifest): core=%zu fog=%zu bloom=%zu all=%zu (0 duplicates)\n",
                   vecs[0].len, vecs[1].len, vecs[2].len, vecs[3].len);
        }

        for (int ci = 0; ci < 4; ci++)
            free(vecs[ci].items);
    }

    return errs;
}

static int verify_keylog(const char *path, bool strict_core)
{
    FILE *fp = fopen(path, "r");
    if (!fp) {
        perror("fopen");
        return 2;
    }

    char line[256];
    key_vec_t seen = { 0 };
    int total = 0, covered = 0, unknown = 0;

    while (fgets(line, sizeof(line), fp)) {
        unsigned long long raw = 0;
        if (sscanf(line, "key=0x%llx", &raw) != 1)
            continue;
        uint64_t v = (uint64_t)raw;
        bool dup = false;
        for (size_t i = 0; i < seen.len; i++) {
            if (seen.items[i] == v) {
                dup = true;
                break;
            }
        }
        if (dup)
            continue;
        vec_push(&seen, v);
        total++;

        q2m_pso_key_t key = q2m_pso_key_unpack(v);
        q2m_variant_cfg_t cfg = {
            .fog     = !strict_core,
            .bloom   = !strict_core,
            .samples = key.samples ? key.samples : 1,
        };
        if (q2m_variants_contains(&cfg, key)) {
            covered++;
        } else {
            char fmt[160];
            q2m_pso_key_format(key, fmt, sizeof(fmt));
            fprintf(stderr, "FAIL: key not in %s enumerator: %s\n",
                    strict_core ? "core" : "all-tiers", fmt);
            unknown++;
        }
    }

    free(seen.items);
    fclose(fp);

    if (total == 0) {
        fprintf(stderr, "FAIL: keylog contained 0 keys\n");
        return 1;
    }

    printf("check-q2m-shaders (%s): total=%d covered=%d unknown=%d\n",
           strict_core ? "strict-core" : "all-tiers", total, covered, unknown);
    return unknown == 0 ? 0 : 1;
}

int main(int argc, char **argv)
{
    int run_manifest = (argc < 2) || (strcmp(argv[1], "keys-only") != 0);
    int errs = 0;

    if (run_manifest)
        errs += verify_manifest();

    if (argc >= 4 && argv[3][0]) {
        bool strict_core = (strcmp(argv[2], "strict-core") == 0);
        errs += verify_keylog(argv[3], strict_core);
    }

    return errs == 0 ? 0 : 1;
}
EOF

cc -std=c11 -O2 -Wall -Wextra -Werror -I"$repo/q2mtl" "$src_c" "$repo/q2mtl/q2m_variants.c" -o "$tool"

mode_arg="all"
(( ! strict_core )) || mode_arg="strict-core"
if (( keys_only )); then
  "$tool" keys-only "$mode_arg" "$keylog"
else
  "$tool" full "$mode_arg" "$keylog"
fi
