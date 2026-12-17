#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 ql-on-mac / q4-metal contributors

import argparse
import hashlib
import re
import sys
import tempfile
import zipfile
from collections import defaultdict
from pathlib import Path

MAX_MEMBER_BYTES = 4 * 1024 * 1024

CANONICAL_ARB_FAMILIES = {
    "bumpyenvironment": "BUMPY_ENVIRONMENT",
    "heathaze": "HEAT_HAZE",
    "heathazewithmask": "HEAT_HAZE_WITH_MASK",
    "heathazegraywithmask": "HEAT_HAZE_GRAY_WITH_MASK",
    "heathazewithmaskandvertex": "HEAT_HAZE_WITH_MASK_VERTEX",
    "monochrome": "MONOCHROME",
    "arbfp1_glass": "REFRACTIVE_GLASS",
    "nvfp20_glass": "REFRACTIVE_GLASS",
}

RE_ARB_REF = re.compile(
    r'(?:^|[\s{;])(?:program|vertexProgram|fragmentProgram|fp20Program)\s+"?([^\s"{};]+)"?',
    re.IGNORECASE,
)
RE_GLSL_REF = re.compile(
    r'(?:^|[\s{;])glslProgram\s+"?([^\s"{};]+)"?',
    re.IGNORECASE,
)
RE_GLSL_SIG = re.compile(
    r'\{\s*"([^"]+)"\s*,\s*(?:VK_GLSL_PROGRAM_FAMILY_|Q4M_GLSL_FAMILY_)([A-Z0-9_]+)\s*,\s*"([0-9a-f]*)"\s*,\s*"([0-9a-f]*)"\s*\}'
)
RE_ARB_SIG = re.compile(
    r'\{\s*"([^"]+)"\s*,\s*Q4M_ARB_FAMILY_([A-Z0-9_]+)\s*,\s*"([0-9a-f]{64})"\s*\}'
)


def sha256_normalized(raw: bytes) -> str:
    normalized = raw.replace(b"\r\n", b"\n")
    return hashlib.sha256(normalized).hexdigest()


def strip_comments(text: str) -> str:
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    text = re.sub(r"//[^\n]*", "", text)
    return text


def normalize_program_name(name: str) -> str:
    s = name.strip().replace("\\", "/").lower()
    if s.startswith("glprogs/"):
        s = s[len("glprogs/") :]
    return s


def strip_extension(name: str) -> str:
    dot = name.rfind(".")
    slash = name.rfind("/")
    return name[:dot] if dot > slash else name


def base_no_ext(name: str) -> str:
    base = name.rsplit("/", 1)[-1]
    dot = base.rfind(".")
    return base[:dot] if dot > 0 else base


def load_program_tables(programs_cpp: Path, signatures_h: Path):
    glsl_sigs = defaultdict(list)
    if signatures_h is not None and signatures_h.is_file():
        sig_text = signatures_h.read_text(encoding="utf-8", errors="replace")
        for prog, fam, vhash, fhash in RE_GLSL_SIG.findall(sig_text):
            glsl_sigs[prog.lower()].append((fam, vhash, fhash))

    arb_hash_sigs = {}
    if programs_cpp is not None and programs_cpp.is_file():
        cpp_text = programs_cpp.read_text(encoding="utf-8", errors="replace")
        if not glsl_sigs:
            for prog, fam, vhash, fhash in RE_GLSL_SIG.findall(cpp_text):
                glsl_sigs[prog.lower()].append((fam, vhash, fhash))
        for prog, fam, digest in RE_ARB_SIG.findall(cpp_text):
            arb_hash_sigs[digest.lower()] = (prog.lower(), fam)

    return glsl_sigs, arb_hash_sigs


def is_decl_source(low: str) -> bool:
    return (low.startswith("materials/") and low.endswith(".mtr")) or (
        low.startswith("guides/") and low.endswith(".guide")
    )


def collect_vfs(dirs):
    decl_files = {}
    glprog_files = {}
    skipped_large = 0
    for root_str in dirs:
        root = Path(root_str)
        if not root.exists():
            continue
        pk4s = sorted(
            [p for p in root.rglob("*") if p.is_file() and p.suffix.lower() == ".pk4"],
            key=lambda p: str(p).lower(),
        )
        for pk4 in pk4s:
            try:
                with zipfile.ZipFile(pk4, "r") as zf:
                    for info in zf.infolist():
                        if info.is_dir():
                            continue
                        rel = info.filename.replace("\\", "/").lstrip("/")
                        low = rel.lower()
                        if not is_decl_source(low) and not low.startswith("glprogs/"):
                            continue
                        if info.file_size > MAX_MEMBER_BYTES:
                            skipped_large += 1
                            continue
                        data = zf.read(info)
                        if is_decl_source(low):
                            decl_files[low] = data
                        else:
                            glprog_files[low[len("glprogs/") :]] = data
            except zipfile.BadZipFile:
                continue
        loose = sorted(
            [p for p in root.rglob("*") if p.is_file()],
            key=lambda p: str(p).lower(),
        )
        for p in loose:
            rel = p.relative_to(root).as_posix()
            low = rel.lower()
            if not is_decl_source(low) and not low.startswith("glprogs/"):
                continue
            try:
                if p.stat().st_size > MAX_MEMBER_BYTES:
                    skipped_large += 1
                    continue
                data = p.read_bytes()
            except OSError:
                continue
            if is_decl_source(low):
                decl_files[low] = data
            else:
                glprog_files[low[len("glprogs/") :]] = data
    return decl_files, glprog_files, skipped_large


def glsl_source_candidates(prog_norm: str):
    stripped = strip_extension(prog_norm)
    dot = prog_norm.rfind(".")
    slash = prog_norm.rfind("/")
    ext = prog_norm[dot + 1 :] if dot > slash else ""

    candidates = []
    if ext == "glsl":
        candidates.append((stripped + ".glslvp", stripped + ".glslfp"))
        candidates.append((stripped + ".vs", stripped + ".fs"))
    elif ext == "fs":
        candidates.append((stripped + ".vs", prog_norm))
    elif ext == "vs":
        candidates.append((prog_norm, stripped + ".fs"))
    elif ext == "fp":
        candidates.append((stripped + ".vp", prog_norm))
    elif ext == "vp":
        candidates.append((prog_norm, stripped + ".fp"))

    candidates.append((prog_norm + ".vs", prog_norm + ".fs"))
    candidates.append((prog_norm + ".glslvp", prog_norm + ".glslfp"))
    candidates.append((prog_norm + ".vp", prog_norm + ".fp"))
    candidates.append((stripped + ".vs", stripped + ".fs"))
    candidates.append((stripped + ".glslvp", stripped + ".glslfp"))
    candidates.append((stripped + ".vp", stripped + ".fp"))
    return candidates


def find_glsl_pair_hashes(prog_norm: str, glprog_files: dict):
    any_src = False
    for vp, fp in glsl_source_candidates(prog_norm):
        has_v = vp in glprog_files
        has_f = fp in glprog_files
        if has_v or has_f:
            any_src = True
        if has_v and has_f:
            return sha256_normalized(glprog_files[vp]), sha256_normalized(glprog_files[fp]), True
    return "", "", any_src


def scan_dirs(dirs, programs_cpp: Path, signatures_h: Path):
    glsl_sigs, arb_hash_sigs = load_program_tables(programs_cpp, signatures_h)
    decl_files, glprog_files, skipped_large = collect_vfs(dirs)

    arb_refs = defaultdict(int)
    glsl_refs = defaultdict(int)

    for raw in decl_files.values():
        text = strip_comments(raw.decode("utf-8", errors="replace"))
        for line in text.splitlines():
            for m in RE_ARB_REF.finditer(line):
                arb_refs[normalize_program_name(m.group(1))] += 1
            for m in RE_GLSL_REF.finditer(line):
                glsl_refs[normalize_program_name(m.group(1))] += 1

    rows = []
    for prog in sorted(arb_refs.keys()):
        refs = arb_refs[prog]
        base = base_no_ext(prog)
        raw_bytes = glprog_files.get(prog)
        digest = sha256_normalized(raw_bytes) if raw_bytes is not None else "-"
        fam = CANONICAL_ARB_FAMILIES.get(base)
        if fam is not None:
            status = "covered"
        elif digest != "-" and digest in arb_hash_sigs:
            fam = arb_hash_sigs[digest][1]
            status = "covered"
        else:
            fam = "UNKNOWN"
            status = "uncovered"
        rows.append(("ARB", prog, refs, status, fam, digest))

    for prog in sorted(glsl_refs.keys()):
        refs = glsl_refs[prog]
        vhash, fhash, any_src = find_glsl_pair_hashes(prog, glprog_files)
        sigs = glsl_sigs.get(prog, [])
        if not sigs:
            status = "uncovered"
            fam = "UNKNOWN"
        elif vhash and fhash:
            matched_fam = None
            for sfam, sv, sf in sigs:
                if sv == vhash and sf == fhash:
                    matched_fam = sfam
                    break
            if matched_fam is not None:
                status = "covered"
                fam = matched_fam
            else:
                status = "hash-mismatch"
                fam = "UNKNOWN"
        elif not any_src:
            status = "covered"
            fam = sigs[0][0]
        else:
            status = "hash-mismatch"
            fam = "UNKNOWN"
        digest = f"{vhash}:{fhash}" if (vhash and fhash) else "-"
        rows.append(("GLSL", prog, refs, status, fam, digest))

    return rows, len(decl_files), len(glprog_files), skipped_large


def run_self_test(programs_cpp: Path, signatures_h: Path) -> int:
    with tempfile.TemporaryDirectory(prefix="q4m_arbscan_test_") as td:
        root = Path(td)
        (root / "materials").mkdir(parents=True)
        (root / "guides").mkdir(parents=True)
        (root / "glprogs" / "glsl").mkdir(parents=True)

        sentinel_body = "SECRET_SHADER_BODY_DO_NOT_LEAK_TOKEN_98765"
        (root / "glprogs" / "unknown_mod.vfp").write_text(
            f"!!ARBfp1.0\n# {sentinel_body}\nEND\n", encoding="utf-8"
        )
        (root / "glprogs" / "glsl" / "sniperstretch2.vs").write_text(
            f"// {sentinel_body}\nvoid main() {{}}\n", encoding="utf-8"
        )
        (root / "glprogs" / "glsl" / "sniperstretch2.fs").write_text(
            f"// {sentinel_body}\nvoid main() {{}}\n", encoding="utf-8"
        )
        (root / "glprogs" / "glsl" / "sniperstretch2.vp").write_text(
            "void main() { /* lower priority */ }\n", encoding="utf-8"
        )
        (root / "glprogs" / "glsl" / "sniperstretch2.fp").write_text(
            "void main() { /* lower priority */ }\n", encoding="utf-8"
        )
        (root / "materials" / "test.mtr").write_text(
            "test/ok\n{\n  { program heatHaze.vfp }\n}\n"
            "test/fp20\n{\n  { fp20Program nvFP20_Glass.vfp }\n}\n"
            "test/inline_bad\n{\n  { fragmentProgram unknown_mod.vfp }\n}\n"
            "test/bad_glsl\n{\n  {\n    glslProgram glsl/SniperStretch2.glsl\n  }\n}\n",
            encoding="utf-8",
        )
        (root / "guides" / "test.guide").write_text(
            "guide test/guide_arb( Parm0 ) {\n  { program unknown_guide.vfp }\n}\n",
            encoding="utf-8",
        )

        rows, _, _, skipped_large = scan_dirs([str(root)], programs_cpp, signatures_h)
        by_key = {(k, p): (r, s, f, d) for k, p, r, s, f, d in rows}
        rendered = "\n".join(f"{k} {p} {r} {s} {f} {d}" for k, p, r, s, f, d in rows)
        if skipped_large != 0:
            print(f"q4m-arbscan self-test FAIL: expected skipped_large=0, got {skipped_large}", file=sys.stderr)
            return 1
        if sentinel_body in rendered:
            print("q4m-arbscan self-test FAIL: shader text leaked into output", file=sys.stderr)
            return 1
        if by_key.get(("ARB", "heathaze.vfp"), (0, "", "", ""))[1] != "covered":
            print("q4m-arbscan self-test FAIL: program heatHaze.vfp not covered", file=sys.stderr)
            return 1
        if by_key.get(("ARB", "nvfp20_glass.vfp"), (0, "", "", ""))[1] != "covered":
            print("q4m-arbscan self-test FAIL: fp20Program nvFP20_Glass.vfp not covered", file=sys.stderr)
            return 1
        if by_key.get(("ARB", "unknown_mod.vfp"), (0, "", "", ""))[1] != "uncovered":
            print("q4m-arbscan self-test FAIL: inline unknown_mod.vfp not flagged uncovered", file=sys.stderr)
            return 1
        if by_key.get(("ARB", "unknown_guide.vfp"), (0, "", "", ""))[1] != "uncovered":
            print("q4m-arbscan self-test FAIL: guides/*.guide unknown_guide.vfp not flagged uncovered", file=sys.stderr)
            return 1
        glsl_entry = by_key.get(("GLSL", "glsl/sniperstretch2.glsl"), (0, "", "", ""))
        expected_vs = sha256_normalized(
            (root / "glprogs" / "glsl" / "sniperstretch2.vs").read_bytes()
        )
        expected_fs = sha256_normalized(
            (root / "glprogs" / "glsl" / "sniperstretch2.fs").read_bytes()
        )
        if glsl_entry[1] != "hash-mismatch" or glsl_entry[3] != f"{expected_vs}:{expected_fs}":
            print(
                f"q4m-arbscan self-test FAIL: GLSL search order/hash mismatch ({glsl_entry})",
                file=sys.stderr,
            )
            return 1
        (root / "materials" / "oversized.mtr").write_bytes(b" " * (MAX_MEMBER_BYTES + 1))
        _, _, _, skipped_after = scan_dirs([str(root)], programs_cpp, signatures_h)
        if skipped_after != 1:
            print(
                f"q4m-arbscan self-test FAIL: expected skipped_large=1 for >4MB member, got {skipped_after}",
                file=sys.stderr,
            )
            return 1
    print(
        "q4m-arbscan: self-test ok (program/fp20Program/inline/guides, "
        "exact R_FindGLSLSourcePair order, hash-mismatch, skipped_large, zero text leak)"
    )
    return 0


def main() -> int:
    default_cpp = Path(__file__).resolve().parent.parent / "q4m_programs.cpp"
    default_sig = (
        Path(__file__).resolve().parent.parent.parent
        / "work"
        / "q4m"
        / "src"
        / "src"
        / "renderer"
        / "Vulkan"
        / "vk_MaterialSourceSignatures.h"
    )
    ap = argparse.ArgumentParser(description="Hash-only Quake 4 material program coverage scanner")
    ap.add_argument("dirs", nargs="*", help="Directories to scan (loose + .pk4)")
    ap.add_argument("--programs-cpp", type=Path, default=default_cpp)
    ap.add_argument("--signatures-h", type=Path, default=default_sig)
    ap.add_argument("--fail-uncovered", action="store_true")
    ap.add_argument("--self-test", action="store_true")
    args = ap.parse_args()

    if args.self_test:
        rc = run_self_test(args.programs_cpp, args.signatures_h)
        if rc != 0 or not args.dirs:
            return rc

    if not args.dirs:
        ap.error("specify at least one directory or --self-test")

    rows, decl_count, glprog_count, skipped_large = scan_dirs(
        args.dirs, args.programs_cpp, args.signatures_h
    )
    covered = sum(1 for r in rows if r[3] == "covered")
    uncovered = sum(1 for r in rows if r[3] != "covered")

    print("KIND PROGRAM REFS STATUS FAMILY SHA256")
    for kind, prog, refs, status, fam, digest in rows:
        print(f"{kind} {prog} {refs} {status} {fam} {digest}")
    print(
        f"q4m-arbscan: decl_files={decl_count} glprogs={glprog_count} "
        f"skipped_large={skipped_large} programs={len(rows)} covered={covered} uncovered={uncovered}"
    )

    if args.fail_uncovered and (uncovered > 0 or skipped_large > 0):
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
