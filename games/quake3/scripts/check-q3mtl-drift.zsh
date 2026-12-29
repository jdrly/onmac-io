#!/bin/zsh
set -euo pipefail

repo="${Q3MTL_DRIFT_REPO:-${0:A:h:h}}"
(( $# == 0 )) || { print -u2 -r -- "usage: check-q3mtl-drift.zsh"; exit 2; }

python3 -B - "$repo" <<'PY'
import difflib, os, sys

repo = sys.argv[1]
ref_dir = os.path.join(os.path.dirname(repo), "quake-live", "renderermtl")
q3_dir = os.path.join(repo, "q3mtl")
delta_md = os.path.join(q3_dir, "DELTA.md")

pass_cnt = 0
fail_cnt = 0

def check(desc, cond, detail=""):
    global pass_cnt, fail_cnt
    if cond:
        pass_cnt += 1
    else:
        fail_cnt += 1
        print(f"FAIL: {desc}" + (f"\n{detail}" if detail else ""))

def normalize_ref(text):
    text = text.replace("QLM_", "Q3M_")
    text = text.replace("qlm.", "q3m.")
    text = text.replace('"qlm present"', '"q3m present"')
    text = text.replace("renderermtl", "q3mtl")
    return text

exact_shared = [
    "mtl_present.m",
    "mtl_pipeline.m",
    "mtl_draw.m",
    "shaders/gen_vert.metal",
    "shaders/gen_frag.metal",
    "shaders/light_vert.metal",
    "shaders/light_frag.metal",
    "shaders/util.metal",
    "shaders/mtl_common.h",
]

check("q3mtl/DELTA.md exists and is non-empty", os.path.isfile(delta_md) and os.path.getsize(delta_md) > 0)
delta_text = open(delta_md, encoding="utf-8").read() if os.path.isfile(delta_md) else ""

for rel in exact_shared:
    ref_p = os.path.join(ref_dir, rel)
    q3_p = os.path.join(q3_dir, rel)
    check(f"q3mtl/{rel} exists", os.path.isfile(q3_p))
    check(f"reference renderermtl/{rel} exists", os.path.isfile(ref_p), ref_p)
    check(f"q3mtl/DELTA.md documents {rel}", rel in delta_text)
    if not os.path.isfile(ref_p) or not os.path.isfile(q3_p):
        continue
    ref_norm = normalize_ref(open(ref_p, encoding="utf-8").read()).splitlines(keepends=True)
    q3_lines = open(q3_p, encoding="utf-8").read().splitlines(keepends=True)
    diff = list(difflib.unified_diff(ref_norm, q3_lines, fromfile=f"renderermtl/{rel} (normalized)", tofile=f"q3mtl/{rel}"))
    check(f"zero unintended drift in q3mtl/{rel}", not diff, "".join(diff[:60]))

rel_chk = "tools/mtlshadercheck.m"
ref_chk = os.path.join(ref_dir, rel_chk)
q3_chk = os.path.join(q3_dir, rel_chk)
check(f"q3mtl/{rel_chk} exists", os.path.isfile(q3_chk))
check(f"reference renderermtl/{rel_chk} exists", os.path.isfile(ref_chk), ref_chk)
check(f"q3mtl/DELTA.md documents {rel_chk}", rel_chk in delta_text)

if os.path.isfile(ref_chk) and os.path.isfile(q3_chk):
    ql_only_post_shaders = (
        '"qlbloomgamma_frag_spv"',
        '"qlblur_frag_spv"',
        '"qlbright_frag_spv"',
        '"qlbloom_frag_spv"',
        '"qlcombine_frag_spv"',
        '"qlcopy_frag_spv"',
    )
    expected_lines = []
    for line in normalize_ref(open(ref_chk, encoding="utf-8").read()).splitlines(keepends=True):
        if any(tok in line for tok in ql_only_post_shaders):
            continue
        expected_lines.append(line)
        if '"post-blend-1x"' in line:
            expected_lines.append(
                '\t\t\ttest_pso(&ctx, "gamma_vert_spv", "blend_frag_spv", nil, fc_post, &post_sdr4, false, false, 1, "post-blend-sdr4x");\n'
            )
    q3_lines = open(q3_chk, encoding="utf-8").read().splitlines(keepends=True)
    diff = list(difflib.unified_diff(expected_lines, q3_lines,
                                     fromfile=f"renderermtl/{rel_chk} (normalized, 75-variant)",
                                     tofile=f"q3mtl/{rel_chk}"))
    check(f"zero unintended drift in q3mtl/{rel_chk} (10th shared file, 75-variant delta only)",
          not diff, "".join(diff[:60]))

print(f"{pass_cnt} checks, {fail_cnt} failures")
sys.exit(0 if fail_cnt == 0 else 1)
PY
