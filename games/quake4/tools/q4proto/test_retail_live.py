#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Compiled production C++ unit tests for S1.7 retail live decl remapping and reverse lookup."""

from __future__ import annotations

import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
TOOLS_DIR = Path(__file__).resolve().parent
RETAIL_LIVE_FIXTURE = TOOLS_DIR / "retail_live_fixture.cpp"


def _extract_range(source: str, start_marker: str, end_marker: str) -> str:
    start = source.index(start_marker)
    end = source.index(end_marker, start) + len(end_marker)
    return source[start:end]


class TestRetailLive(unittest.TestCase):
    def _require_src_root(self) -> Path:
        q4m_work = Path(os.environ.get("Q4M_WORK", str(REPO_ROOT / "work" / "q4m")))
        src_root = q4m_work / "src"
        if not (src_root / "src/framework/async/RetailNetDemo.cpp").is_file():
            self.skipTest(f"openQ4 source not fetched at {src_root}")
        return src_root

    def test_compiled_production_decl_remap_forward_and_reverse(self) -> None:
        compiler = os.environ.get("CXX") or shutil.which("clang++") or shutil.which("g++")
        if not compiler:
            self.skipTest("no C++ compiler available")
        src_root = self._require_src_root()
        retail_src = (src_root / "src/framework/async/RetailNetDemo.cpp").read_text(encoding="utf-8").replace("\r\n", "\n")
        template_src = RETAIL_LIVE_FIXTURE.read_text(encoding="utf-8").replace("\r\n", "\n")

        struct_block = _extract_range(
            retail_src,
            "struct declRemap_t {",
            "static declRemap_t &DeclRemap() {\n\tstatic declRemap_t remap = { false, std::vector< std::vector<int> >(), std::vector< std::vector<int> >() };\n\treturn remap;\n}",
        )
        remap_block = _extract_range(
            retail_src,
            "static void BuildDeclTables(",
            "int RetailDeclCount( int declType ) {\n\tconst declRemap_t &remap = DeclRemap();\n\tif ( !remap.active ) {\n\t\treturn declManager != NULL ? declManager->GetNumDecls( static_cast<declType_t>( declType ) ) : 0;\n\t}\n\tif ( declType < 0 || declType >= static_cast<int>( remap.tables.size() ) ) {\n\t\treturn 0;\n\t}\n\treturn static_cast<int>( remap.tables[declType].size() );\n}",
        )
        cpp_src = (
            template_src
            .replace("@PRODUCTION_DECL_REMAP_STRUCT@", struct_block)
            .replace("@PRODUCTION_BUILD_DECL_REMAP@", remap_block)
        )
        with tempfile.TemporaryDirectory(prefix="q4-retail-live-") as tmp_dir:
            tmp = Path(tmp_dir)
            cpp_file = tmp / "retail_live.cpp"
            exe_file = tmp / "retail_live"
            cpp_file.write_text(cpp_src, encoding="utf-8")
            comp = subprocess.run(
                [compiler, "-std=c++17", "-O2", "-Wall", "-Wextra", str(cpp_file), "-o", str(exe_file)],
                capture_output=True,
                text=True,
            )
            self.assertEqual(comp.returncode, 0, f"compile failed:\n{comp.stderr}")
            res = subprocess.run([str(exe_file)], capture_output=True, text=True)
            self.assertEqual(res.returncode, 0, f"run failed:\nstdout:\n{res.stdout}\nstderr:\n{res.stderr}")
            self.assertIn("ok retail-decl-remap-roundtrip", res.stdout)

    def test_compiled_production_protected_ui_paths_and_vote_gate(self) -> None:
        compiler = os.environ.get("CXX") or shutil.which("clang++") or shutil.which("g++")
        if not compiler:
            self.skipTest("no C++ compiler available")
        src_root = self._require_src_root()
        fs_src = (src_root / "src/framework/FileSystem.cpp").read_text(encoding="utf-8").replace("\r\n", "\n")
        mp_src = (src_root / "src/game/MultiplayerGame.cpp").read_text(encoding="utf-8").replace("\r\n", "\n")

        path_helpers = _extract_range(
            fs_src,
            "static bool FS_PathMatchesLower(",
            "\treturn false;\n}\n\nbool idFileSystemLocal::PackContainsWindowsGameDLL",
        )
        path_helpers = path_helpers[: path_helpers.rindex("\n\nbool idFileSystemLocal::PackContainsWindowsGameDLL")]

        vote_refusal_block = _extract_range(
            mp_src,
            "const char *idMultiplayerGame::RetainedVoteRefusal( bool refreshChoices ) {",
            "\treturn NULL;\n}",
        )
        self.assertIn("!gameLocal.RetailSnapshotFormat()", vote_refusal_block)
        self.assertIn('si_uiTargetProtocol', vote_refusal_block)

        harness_cpp = f"""
#include <cassert>
#include <cstddef>
#include <cstdio>

{path_helpers}

int main() {{
    assert(FS_IsProtectedRetailUIPath("guis/mainmenu.gui"));
    assert(FS_IsProtectedRetailUIPath("GUIS\\\\MPMAIN.GUI"));
    assert(FS_IsProtectedRetailUIPath("guis/menu/title.rui"));
    assert(FS_IsProtectedRetailUIPath("guis/menu/mp_welcome.rui"));
    assert(FS_IsProtectedRetailUIPath("guis/loading/mplevel.gui"));
    assert(FS_IsProtectedRetailUIPath("guis/hud/remastered_mp.rui"));
    assert(FS_IsProtectedRetailUIPath("guis/summary.gui"));
    assert(FS_IsProtectedRetailUIPath("guis/mphud.gui"));
    assert(FS_IsProtectedRetailUIPath("default.cfg"));
    assert(!FS_IsProtectedRetailUIPath("def/player.def"));
    assert(!FS_IsProtectedRetailUIPath("materials/max_gui.mtr"));
    assert(!FS_IsProtectedRetailUIPath("guis/weapons/railgun.gui"));
    assert(!FS_IsProtectedRetailUIPath("maps/mp/q4dm1.map"));
    std::puts("ok retail-protected-ui-paths");
    return 0;
}}
"""
        with tempfile.TemporaryDirectory(prefix="q4-retail-ui-") as tmp_dir:
            tmp = Path(tmp_dir)
            cpp_file = tmp / "retail_ui.cpp"
            exe_file = tmp / "retail_ui"
            cpp_file.write_text(harness_cpp, encoding="utf-8")
            comp = subprocess.run(
                [compiler, "-std=c++17", "-O2", "-Wall", "-Wextra", str(cpp_file), "-o", str(exe_file)],
                capture_output=True,
                text=True,
            )
            self.assertEqual(comp.returncode, 0, f"compile failed:\n{comp.stderr}")
            res = subprocess.run([str(exe_file)], capture_output=True, text=True)
            self.assertEqual(res.returncode, 0, f"run failed:\nstdout:\n{res.stdout}\nstderr:\n{res.stderr}")
            self.assertIn("ok retail-protected-ui-paths", res.stdout)

    def test_compiled_production_dlcache_name_and_safe_lang_path(self) -> None:
        compiler = os.environ.get("CXX") or shutil.which("clang++") or shutil.which("g++")
        if not compiler:
            self.skipTest("no C++ compiler available")
        src_root = self._require_src_root()
        fs_src = (src_root / "src/framework/FileSystem.cpp").read_text(encoding="utf-8").replace("\r\n", "\n")

        dlcache_helper = _extract_range(
            fs_src,
            "static idStr FS_BuildDlCachePakName(",
            "\treturn va( \"%s_%08x.pk4\", stem.c_str(), static_cast<unsigned int>( expectedChecksum ) );\n}",
        )
        lang_helper = _extract_range(
            fs_src,
            "static bool FS_IsSafeLangRelativePath(",
            "\treturn len > 13 && idStr::Icmpn( relativePath, \"strings/\", 8 ) == 0 &&\n\t\tidStr::Icmp( relativePath + len - 5, \".lang\" ) == 0;\n}",
        )

        harness_cpp = f"""
#include <cassert>
#include <cctype>
#include <cstdarg>
#include <cstdio>
#include <cstring>
#include <string>

struct idStr {{
    std::string s;
    idStr() = default;
    idStr(const char *p) : s(p ? p : "") {{}}
    idStr(const std::string &v) : s(v) {{}}
    int Length() const {{ return static_cast<int>(s.size()); }}
    void CapLength(int n) {{ if (n >= 0 && static_cast<size_t>(n) < s.size()) s.resize(static_cast<size_t>(n)); }}
    const char *c_str() const {{ return s.c_str(); }}
    static int Length(const char *p) {{ return p ? static_cast<int>(std::strlen(p)) : 0; }}
    static int Icmp(const char *a, const char *b) {{
        while (*a && *b) {{
            int ca = std::tolower(static_cast<unsigned char>(*a++));
            int cb = std::tolower(static_cast<unsigned char>(*b++));
            if (ca != cb) return ca - cb;
        }}
        return std::tolower(static_cast<unsigned char>(*a)) - std::tolower(static_cast<unsigned char>(*b));
    }}
    static int Icmpn(const char *a, const char *b, int n) {{
        for (int i = 0; i < n; i++) {{
            int ca = std::tolower(static_cast<unsigned char>(a[i]));
            int cb = std::tolower(static_cast<unsigned char>(b[i]));
            if (ca != cb) return ca - cb;
            if (ca == 0) return 0;
        }}
        return 0;
    }}
}};

static const char *va(const char *fmt, ...) {{
    static char buf[1024];
    va_list ap;
    va_start(ap, fmt);
    std::vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);
    return buf;
}}

{dlcache_helper}

{lang_helper}

int main() {{
    assert(std::string(FS_BuildDlCachePakName("xtrafe.pk4", static_cast<int>(0xf925ec5cu)).c_str()) == "xtrafe_f925ec5c.pk4");
    assert(std::string(FS_BuildDlCachePakName("Xtrafe.PK4", 0x00001234).c_str()) == "Xtrafe_00001234.pk4");
    std::string longName(240, 'a');
    longName += ".pk4";
    idStr capped = FS_BuildDlCachePakName(longName.c_str(), 0x12345678);
    assert(capped.Length() == 180 + 1 + 8 + 4);
    assert(std::string(capped.c_str()).substr(180) == "_12345678.pk4");

    assert(FS_IsSafeLangRelativePath("strings/english_openq4.lang"));
    assert(FS_IsSafeLangRelativePath("STRINGS/Czech_OpenQ4.LANG"));
    assert(!FS_IsSafeLangRelativePath(nullptr));
    assert(!FS_IsSafeLangRelativePath(""));
    assert(!FS_IsSafeLangRelativePath("strings/.lang"));
    assert(!FS_IsSafeLangRelativePath("strings/../evil.lang"));
    assert(!FS_IsSafeLangRelativePath("strings/a::b.lang"));
    assert(!FS_IsSafeLangRelativePath("def/player.def"));
    assert(!FS_IsSafeLangRelativePath("strings/english_openq4.lang.bak"));
    std::puts("ok dlcache-name-and-safe-lang-path");
    return 0;
}}
"""
        with tempfile.TemporaryDirectory(prefix="q4-dlcache-lang-") as tmp_dir:
            tmp = Path(tmp_dir)
            cpp_file = tmp / "dlcache_lang.cpp"
            exe_file = tmp / "dlcache_lang"
            cpp_file.write_text(harness_cpp, encoding="utf-8")
            comp = subprocess.run(
                [compiler, "-std=c++17", "-O2", "-Wall", "-Wextra", str(cpp_file), "-o", str(exe_file)],
                capture_output=True,
                text=True,
            )
            self.assertEqual(comp.returncode, 0, f"compile failed:\n{comp.stderr}")
            res = subprocess.run([str(exe_file)], capture_output=True, text=True)
            self.assertEqual(res.returncode, 0, f"run failed:\nstdout:\n{res.stdout}\nstderr:\n{res.stderr}")
            self.assertIn("ok dlcache-name-and-safe-lang-path", res.stdout)


if __name__ == "__main__":
    unittest.main()
