#!/bin/zsh
set -euo pipefail

repo="${0:A:h:h}"
shared="${repo:h}/shared"
src="${1:-${Q3N_Q3E_SRC:-$repo/work/q3-native/src/quake3e}}"
[[ -f "$src/code/renderervk/vk.h" ]] || {
  print -r -- "[check-q3mtl-shim] upstream vk.h not found at $src/code/renderervk/vk.h (run scripts/q3-native.zsh fetch or pass Quake3e source path)" >&2
  exit 1
}

python3 -B - "$repo" "$src" <<'PY'
import glob, os, re, sys

repo, src = sys.argv[1], sys.argv[2]
vkh_path = os.path.join(src, "code/renderervk/vk.h")
mtlh_path = os.path.join(repo, "q3mtl/mtl_vk.h")
mtllocal_path = os.path.join(repo, "q3mtl/mtl_local.h")
mtlnull_path = os.path.join(repo, "q3mtl/mtl_null.c")
mtldev_path = os.path.join(repo, "q3mtl/mtl_device.m")
rvk_dir = os.path.join(src, "code/renderervk")

vkh = open(vkh_path).read()
mtlh = open(mtlh_path).read()
mtllocal = open(mtllocal_path).read()
mtlnull = open(mtlnull_path).read()
mtldev = open(mtldev_path).read()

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

def norm_proto(s):
    s = re.sub(r'\s+', ' ', s).strip()
    s = re.sub(r'\s*\(\s*', '(', s)
    s = re.sub(r'\s*\)\s*', ')', s)
    s = re.sub(r'\s*,\s*', ', ', s)
    s = re.sub(r'\s*\*\s*', ' *', s)
    return s

q3mtl_code_files = sorted(
    p for p in glob.glob(os.path.join(repo, "q3mtl/*"))
    if os.path.isfile(p) and p.endswith((".c", ".h", ".m"))
)
for path in q3mtl_code_files:
    body = strip_comments(open(path).read())
    bad = re.findall(r'#\s*(?:include|import)\s*[<"]([^>"]*(?:vulkan|SDL_opengl|GL/gl|OpenGL/gl|MoltenVK)[^>"]*)[>"]', body, flags=re.I)
    check(f"{os.path.basename(path)} includes zero Vulkan/OpenGL headers", not bad, str(bad))
    if path.endswith(".m"):
        check(f"{os.path.basename(path)} performs zero runtime MSL compilation",
              "newLibraryWithSource:" not in body)

ql_only_syms = (
    "web_browserActive",
    "r_colorCorrectActive",
    "r_contrast",
    "r_enablePostProcess",
    "r_enableBloom",
    "r_bloomActive",
    "r_bloomBrightThreshold",
    "r_bloomIntensity",
    "r_bloomSaturation",
    "r_bloomSceneSaturation",
    "r_bloomSceneIntensity",
    "r_bloomPasses",
    "r_fastSkyColor",
    "frameHasWorld",
    "RB_Font_RecordUpload",
    "RB_Font_UploadSubmitted",
    "IMGFLAG_UI",
    "r_ignorehwgamma",
)
for path in q3mtl_code_files:
    body = strip_comments(open(path).read())
    hits = [s for s in ql_only_syms if re.search(rf'\b{re.escape(s)}\b', body)]
    check(f"{os.path.basename(path)} references zero QL-only cvars/symbols", not hits, str(hits))

vkh_nc = strip_comments(vkh)
mtlh_nc = strip_comments(mtlh)
mtllocal_nc = strip_comments(mtllocal)
mtlnull_nc = strip_comments(mtlnull)
mtldev_nc = strip_comments(mtldev)

objc_files = sorted(glob.glob(os.path.join(repo, "q3mtl/mtl_*.m")))
check("q3mtl has 7 Darwin Objective-C backend files (mtl_*.m)", len(objc_files) == 7, f"got {len(objc_files)}")
objc_sources = {os.path.basename(p): strip_comments(open(p).read()) for p in objc_files}

proto_re = re.compile(r'^[ \t]*([a-zA-Z0-9_\* \t]+?\b(vk_[a-zA-Z0-9_]+)\s*\([^;]*\))\s*;', re.M)
vk_protos = {m.group(2): norm_proto(m.group(1)) for m in proto_re.finditer(vkh_nc)}
mtl_protos = {m.group(2): norm_proto(m.group(1)) for m in proto_re.finditer(mtlh_nc)}

check("upstream Quake3e vk.h has 42 vk_* prototypes", len(vk_protos) == 42, f"got {len(vk_protos)}")
check("q3mtl/mtl_vk.h declares exact same 42 vk_* prototypes", set(mtl_protos.keys()) == set(vk_protos.keys()),
      f"diff={set(mtl_protos.keys()) ^ set(vk_protos.keys())}")

for name, sig in sorted(vk_protos.items()):
    expected_mtl = "mtl_" + name[3:]
    has_def = bool(re.search(rf'^\s*#\s*define\s+{re.escape(name)}\s+{re.escape(expected_mtl)}\b', mtlh_nc, re.M))
    check(f"#define {name} {expected_mtl}", has_def)
    check(f"prototype {name} matches upstream vk.h", mtl_protos.get(name) == sig,
          f"got '{mtl_protos.get(name)}', want '{sig}'")
    has_impl = bool(re.search(rf'^[a-zA-Z0-9_\* \t]+\b{re.escape(name)}\s*\([^;]*\)\s*\{{', mtlnull_nc, re.M))
    check(f"mtl_null.c implements {name}", has_impl)
    objc_impls = [
        fname for fname, body in objc_sources.items()
        if re.search(rf'^[a-zA-Z0-9_\* \t]+\b{re.escape(name)}\s*\([^;]*\)\s*\{{', body, re.M)
    ]
    check(f"q3mtl/mtl_*.m implements {name} exactly once", len(objc_impls) == 1,
          f"found in {objc_impls}")

for forbidden_macro in ("VKimp_Init", "VKimp_Shutdown", "VKimp_Probe"):
    has_bad = bool(re.search(rf'^\s*#\s*define\s+{re.escape(forbidden_macro)}\b', mtlh_nc, re.M))
    check(f"mtl_vk.h does NOT macro-rename {forbidden_macro}", not has_bad)

required_renames = [
    ("vk", "mtl_state"),
    ("vk_world", "mtl_world"),
    ("VkInfo_f", "MtlInfo_f"),
    ("VK_LightingPass", "MTL_LightingPass"),
    ("VK_PushUniform", "MTL_PushUniform"),
    ("VK_SetFogParams", "MTL_SetFogParams"),
    ("VK_SetLightParams", "MTL_SetLightParams"),
    ("vk_ortho", "mtl_ortho"),
]
for old, new in required_renames:
    has_def = bool(re.search(rf'^\s*#\s*define\s+{re.escape(old)}\s+{re.escape(new)}\b', mtlh_nc, re.M))
    check(f"#define {old} {new}", has_def)

check("mtl_local.h routes GLimp_EndFrame() through ri.GLimp_EndFrame",
      bool(re.search(r'^\s*#\s*define\s+GLimp_EndFrame\s*\(\s*\).*ri\.GLimp_EndFrame', mtllocal_nc, re.M)))
check("mtl_local.h routes r_swapInterval through q3m_swapInterval",
      bool(re.search(r'^\s*#\s*define\s+r_swapInterval\s+q3m_swapInterval\b', mtllocal_nc, re.M)))
check("mtl_device.m fetches r_swapInterval via ri.Cvar_Get",
      bool(re.search(r'q3m_swapInterval\s*=\s*ri\.Cvar_Get\s*\(\s*"r_swapInterval"', mtldev_nc)))
check("mtl_device.m routes layer lookup through ri.MTLimp_GetLayer",
      "ri.MTLimp_GetLayer" in mtldev_nc and not re.search(r'(?<!\.)MTLimp_GetLayer\s*\(', mtldev_nc))
check("mtl_null.c routes layer lookup through ri.MTLimp_GetLayer and present through ri.GLimp_EndFrame",
      "ri.MTLimp_GetLayer" in mtlnull_nc and "ri.GLimp_EndFrame" in mtlnull_nc and
      not re.search(r'(?<!\.)MTLimp_GetLayer\s*\(', mtlnull_nc) and
      not re.search(r'(?<!\.)GLimp_EndFrame\s*\(', mtlnull_nc))
check("mtl_device.m forces vk.fboActive = qtrue and sets vk.fillModeNonSolid = qtrue",
      bool(re.search(r'\bvk\.fboActive\s*=\s*qtrue\s*;', mtldev_nc)) and
      bool(re.search(r'\bvk\.fillModeNonSolid\s*=\s*qtrue\s*;', mtldev_nc)))
check("mtl_null.c forces vk.fboActive = qtrue and sets vk.fillModeNonSolid = qtrue",
      bool(re.search(r'\bvk\.fboActive\s*=\s*qtrue\s*;', mtlnull_nc)) and
      bool(re.search(r'\bvk\.fillModeNonSolid\s*=\s*qtrue\s*;', mtlnull_nc)))

def extract_braced_typedef(text, kind, name):
    m = re.search(rf'\}}\s*{re.escape(name)}\s*;', text)
    if not m:
        return None
    end = m.start()
    depth = 0
    pos = end
    while pos >= 0:
        ch = text[pos]
        if ch == '}':
            depth += 1
        elif ch == '{':
            depth -= 1
            if depth == 0:
                prefix = text[max(0, pos - 64):pos]
                if re.search(rf'\btypedef\s+{re.escape(kind)}\b', prefix):
                    return text[pos + 1:end]
                return None
        pos -= 1
    return None

def extract_enum(text, name):
    body = extract_braced_typedef(text, "enum", name)
    if body is None:
        return None
    items = []
    for raw in body.split(","):
        s = re.sub(r'\s+', ' ', raw).strip()
        if s:
            items.append(s)
    return items

for ename in ("Vk_Shader_Type", "Vk_Shadow_Phase", "Vk_Primitive_Topology", "Vk_Depth_Range", "renderPass_t"):
    e_up = extract_enum(vkh_nc, ename)
    e_mtl = extract_enum(mtlh_nc, ename)
    check(f"enum {ename} matches upstream vk.h", e_up is not None and e_up == e_mtl,
          f"upstream={len(e_up or [])} mtl={len(e_mtl or [])}")

def extract_struct_body(text, tag_or_typedef):
    body = extract_braced_typedef(text, "struct", tag_or_typedef)
    if body is None:
        return None
    return re.sub(r'\s+', ' ', body).strip()

for sname in ("Vk_Pipeline_Def", "vkUniform_t", "Vk_Sampler_Def"):
    s_up = extract_struct_body(vkh_nc, sname)
    s_mtl = extract_struct_body(mtlh_nc, sname)
    check(f"struct {sname} matches upstream vk.h", s_up is not None and s_up == s_mtl)

def norm_expr(s):
    return re.sub(r'\s+', '', s)

def extract_defines(text):
    out = {}
    for m in re.finditer(r'^\s*#\s*define\s+([A-Z0-9_]+)[ \t]+(.+)$', text, re.M):
        out[m.group(1)] = norm_expr(m.group(2))
    return out

up_defs = extract_defines(vkh_nc)
mtl_defs = extract_defines(mtlh_nc)
for k, v in sorted(up_defs.items()):
    if k.startswith(("TESS_", "VK_DESC_", "VK_BLOOM_", "VK_NUM_BLOOM", "MAX_VK_", "VERTEX_BUFFER_", "NUM_COMMAND_")):
        check(f"#define {k} matches upstream ({v})", mtl_defs.get(k) == v,
              f"got '{mtl_defs.get(k)}', want '{v}'")

fe_files = [
    f for f in sorted(glob.glob(os.path.join(rvk_dir, "*.c")) + glob.glob(os.path.join(rvk_dir, "*.h")))
    if os.path.basename(f) not in ("vk.c", "vk.h")
]
vk_fields = set()
cmd_fields = set()
world_fields = set()
for path in fe_files:
    body = strip_comments(open(path).read())
    body = re.sub(r'"(?:\\.|[^"\\])*"', '""', body)
    for m in re.finditer(r'\bvk\.([a-zA-Z0-9_]+(?:\.[a-zA-Z0-9_]+)?)', body):
        vk_fields.add(m.group(1))
    for m in re.finditer(r'\bvk\.cmd->([a-zA-Z0-9_]+)', body):
        cmd_fields.add(m.group(1))
    for m in re.finditer(r'\bvk_world\.([a-zA-Z0-9_]+)', body):
        world_fields.add(m.group(1))

inst_body = extract_struct_body(mtlh_nc, "Vk_Instance") or ""
tess_body = extract_struct_body(mtlh_nc, "vk_tess_t") or ""
world_body = extract_struct_body(mtlh_nc, "Vk_World") or ""

check("Quake3e frontend references 50 vk.* fields (including fillModeNonSolid)",
      len(vk_fields) == 50 and "fillModeNonSolid" in vk_fields,
      f"got {len(vk_fields)}: {sorted(vk_fields)}")
for f in sorted(vk_fields):
    if "." in f:
        parent, leaf = f.split(".", 1)
        m_sub = re.search(rf'struct\s*\{{([^}}]*)\}}\s*{re.escape(parent)}\s*;', inst_body)
        if m_sub:
            ok_field = bool(re.search(rf'\b{re.escape(leaf)}\b', m_sub.group(1)))
        else:
            m_ty = re.search(rf'\b([A-Za-z_][A-Za-z0-9_]*)\s+{re.escape(parent)}\s*;', inst_body)
            ty_body = extract_struct_body(mtlh_nc, m_ty.group(1)) if m_ty else None
            ok_field = bool(ty_body and re.search(rf'\b{re.escape(leaf)}\b', ty_body))
    else:
        ok_field = bool(re.search(rf'\b{re.escape(f)}\b', inst_body))
    check(f"Vk_Instance has field vk.{f}", ok_field)

for f in sorted(cmd_fields):
    check(f"vk_tess_t has field vk.cmd->{f}", bool(re.search(rf'\b{re.escape(f)}\b', tess_body)))

for f in sorted(world_fields):
    check(f"Vk_World has field vk_world.{f}", bool(re.search(rf'\b{re.escape(f)}\b', world_body)))

print(f"{pass_cnt} checks, {fail_cnt} failures")
sys.exit(0 if fail_cnt == 0 else 1)
PY
