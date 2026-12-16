#!/bin/zsh
# Verifies the 5 Tier C fork headers in q2mtl/ match the pinned upstream Q2PRO files
# and checks q2m_gl.h struct/enum alignment and hygiene against upstream src/refresh/gl.h.
#
#   scripts/check-q2m-forks.zsh [path-to-q2pro-src]
set -euo pipefail

repo="${0:A:h:h}"
shared="${repo:h}/shared"
src="${1:-${Q2M_SRC:-$repo/work/q2-metal/src/q2pro}}"
[[ -f "$src/src/refresh/gl.h" ]] || {
  print -u2 -r -- "[check-q2m-forks] upstream gl.h not found at $src/src/refresh/gl.h (run scripts/q2-metal.zsh fetch or pass path)"
  exit 1
}

python3 - "$repo" "$src" <<'PY'
import glob, hashlib, os, re, subprocess, sys

repo, src = sys.argv[1], sys.argv[2]
pinned_commit = "601a8df8433b0c50dbbe37c0716c3793fff140a7"

pass_cnt = 0
fail_cnt = 0

def check(desc, cond, detail=""):
    global pass_cnt, fail_cnt
    if cond:
        pass_cnt += 1
    else:
        fail_cnt += 1
        print(f"FAIL: {desc}" + (f": {detail}" if detail else ""))

def git_show(relpath):
    return subprocess.check_output(
        ["git", "-C", src, "show", f"{pinned_commit}:{relpath}"],
        stderr=subprocess.STDOUT,
    )

try:
    head = subprocess.check_output(["git", "-C", src, "rev-parse", "HEAD"], text=True).strip()
    check("Q2PRO source is at pinned commit", head == pinned_commit, f"got {head}")
except Exception as e:
    check("Q2PRO source is a git repo", False, str(e))

forks = [
    ("q2mtl/q2m_state.c",   "src/refresh/state.c"),
    ("q2mtl/q2m_tess.c",    "src/refresh/tess.c"),
    ("q2mtl/q2m_texture.c", "src/refresh/texture.c"),
    ("q2mtl/q2m_main.c",    "src/refresh/main.c"),
    ("q2mtl/q2m_mesh.c",    "src/refresh/mesh.c"),
]

for fork_rel, up_rel in forks:
    fork_path = os.path.join(repo, fork_rel)
    check(f"{fork_rel} exists", os.path.isfile(fork_path))
    if not os.path.isfile(fork_path):
        continue
    header = "".join(open(fork_path).readlines()[:20])
    m_commit = re.search(r'Upstream-Commit:\s*([0-9a-f]{40})', header)
    m_sha = re.search(r'Upstream-SHA256:\s*([0-9a-f]{64})', header)
    check(f"{fork_rel} pins Upstream-Commit {pinned_commit[:8]}",
          bool(m_commit and m_commit.group(1) == pinned_commit),
          f"got {m_commit.group(1) if m_commit else 'missing'}")

    up_bytes = git_show(up_rel)
    up_sha = hashlib.sha256(up_bytes).hexdigest()
    check(f"{fork_rel} Upstream-SHA256 matches {up_rel}",
          bool(m_sha and m_sha.group(1) == up_sha),
          f"header={m_sha.group(1) if m_sha else 'missing'} actual={up_sha}")

def strip_comments(text):
    text = re.sub(r'/\*.*?\*/', '', text, flags=re.S)
    text = re.sub(r'//.*', '', text)
    return text

def strip_strings(text):
    return re.sub(r'"(?:\\.|[^"\\])*"', '""', text)

for path in sorted(glob.glob(os.path.join(repo, "q2mtl/*.[chm]")) + glob.glob(os.path.join(repo, "q2mtl/tools/*.m"))):
    base = os.path.relpath(path, os.path.join(repo, "q2mtl"))
    raw_text = open(path).read()
    body = strip_comments(raw_text)
    bad_inc = re.findall(r'#\s*(?:include|import)\s*[<"]([^>"]*(?:GL/|qgl\.h|SDL_opengl|glext|glcorearb|OpenGL/|vulkan|MoltenVK|glmt)[^>"]*)[>"]', body, flags=re.I)
    check(f"{base} includes zero OpenGL/Vulkan/glmt headers", not bad_inc, str(bad_inc))

    code = strip_strings(body)
    bad_qgl = re.findall(r'\bqgl[A-Za-z0-9_]*\b', code)
    check(f"{base} has zero qgl* references", not bad_qgl, str(bad_qgl[:5]))

    bad_enum = re.findall(r'\bGL_[A-Z][A-Z0-9_]*\b', code)
    check(f"{base} has zero GL_<ENUM> tokens", not bad_enum, str(bad_enum[:5]))

    check(f"{base} has zero newLibraryWithSource references", "newLibraryWithSource" not in raw_text)
    check(f"{base} has zero capped command queue references", "newCommandQueueWithMaxCommandBufferCount" not in raw_text)

up_glh = strip_comments(git_show("src/refresh/gl.h").decode("utf-8"))
q2m_glh = strip_comments(open(os.path.join(repo, "q2mtl/q2m_gl.h")).read())

def extract_defines(text, prefix):
    out = {}
    for m in re.finditer(rf'^\s*#\s*define\s+({prefix}[A-Z0-9_]+)[ \t]+(.+?)(?:\n|$)', text, re.M):
        val = re.sub(r'\\\n', ' ', m.group(2))
        val = re.sub(r'\s+', ' ', val).strip()
        out[m.group(1)] = val
    return out

up_gls = {}
for m in re.finditer(r'^\s*#\s*define\s+(GLS_[A-Z0-9_]+)[ \t]+((?:0ULL|BIT_ULL\(\d+\)))\s*$', up_glh, re.M):
    up_gls[m.group(1)] = m.group(2)
q2m_gls = {}
for m in re.finditer(r'^\s*#\s*define\s+(GLS_[A-Z0-9_]+)[ \t]+((?:0ULL|BIT_ULL\(\d+\)))\s*$', q2m_glh, re.M):
    q2m_gls[m.group(1)] = m.group(2)

check("q2m_gl.h defines all 35 GLS_* bit constants identically to upstream gl.h",
      up_gls == q2m_gls and len(up_gls) == 35,
      f"up={len(up_gls)} q2m={len(q2m_gls)} diff={set(up_gls.items()) ^ set(q2m_gls.items())}")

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

def norm_body(s):
    s = re.sub(r'\bGLuint\b', 'uint32_t', s)
    s = re.sub(r'\s+', ' ', s).strip()
    return s

for ename in ("glcap_t", "glCullResult_t", "glVertexAttr_t", "glArrayBits_t", "glVertexArray_t", "glTmu_t", "glBufferBinding_t", "showtris_t"):
    e_up = extract_braced_typedef(up_glh, "enum", ename)
    e_q2m = extract_braced_typedef(q2m_glh, "enum", ename)
    check(f"enum {ename} matches upstream gl.h",
          e_up is not None and norm_body(e_up) == norm_body(e_q2m or ""),
          f"up={e_up is not None} q2m={e_q2m is not None}")

for sname in ("glRefdef_t", "glConfig_t", "statCounters_t", "maliastc_t", "maliasvert_t", "maliasframe_t",
              "maliasmesh_t", "mspriteframe_t", "glJoint_t", "md5_joint_t", "md5_vertex_t", "md5_weight_t",
              "md5_mesh_t", "md5_model_t", "model_t", "lightmap_t", "lightmap_builder_t",
              "glMeshBlock_t", "glUniformBlock_t", "glState_t", "glVaDesc_t", "drawStatic_t", "tesselator_t"):
    s_up = extract_braced_typedef(up_glh, "struct", sname)
    s_q2m = extract_braced_typedef(q2m_glh, "struct", sname)
    check(f"struct {sname} matches upstream gl.h (normalized handles)",
          s_up is not None and norm_body(s_up) == norm_body(s_q2m or ""),
          f"up={s_up is not None} q2m={s_q2m is not None}")

check("q2m_gl.h asserts sizeof(glUniformBlock_t) == 384",
      "sizeof(glUniformBlock_t) == 384" in q2m_glh)
check("q2m_gl.h asserts glUniformBlock_t member offsets",
      q2m_glh.count("offsetof(glUniformBlock_t,") >= 15)

print(f"{pass_cnt} checks, {fail_cnt} failures")
sys.exit(0 if fail_cnt == 0 else 1)
PY
