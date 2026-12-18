#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Unit and compiled production C++ tests for #197 RetainedUI competitive settings and cl_gunBob."""

from __future__ import annotations

import hashlib
import json
import os
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
GUNBOB_FIXTURE = Path(__file__).resolve().parent / "gunbob_fixture.cpp"


def _load_rui_json(path: Path) -> dict:
    raw = path.read_text(encoding="utf-8")
    stripped = re.sub(r"^\s*//.*$", "", raw, flags=re.M)
    return json.loads(stripped)


def _walk_nodes(node: dict):
    yield node
    for child in node.get("children", ()):
        yield from _walk_nodes(child)


def _compile_and_run(cpp_src: str, stem: str) -> subprocess.CompletedProcess[str]:
    compiler = os.environ.get("CXX") or shutil.which("clang++") or shutil.which("g++")
    if not compiler:
        raise unittest.SkipTest("no C++ compiler available")
    with tempfile.TemporaryDirectory(prefix=f"q4-rui197-{stem}-") as tmp_dir:
        tmp = Path(tmp_dir)
        cpp_file = tmp / f"{stem}.cpp"
        exe_file = tmp / stem
        cpp_file.write_text(cpp_src, encoding="utf-8")
        comp = subprocess.run(
            [
                compiler,
                "-std=c++17",
                "-O2",
                "-Wall",
                "-Wextra",
                "-Wno-unused-variable",
                "-Wno-unused-function",
                str(cpp_file),
                "-o",
                str(exe_file),
            ],
            capture_output=True,
            text=True,
        )
        if comp.returncode != 0:
            raise AssertionError(f"compile failed for {stem}:\n{comp.stderr}")
        return subprocess.run([str(exe_file)], capture_output=True, text=True)


class TestRetainedCompetitive240(unittest.TestCase):
    def _require_src_root(self) -> Path:
        q4m_work = Path(os.environ.get("Q4M_WORK", str(REPO_ROOT / "work" / "q4m")))
        src_root = q4m_work / "src"
        if not (src_root / "src/game/Player.cpp").is_file():
            self.skipTest(f"openQ4 source not fetched at {src_root}")
        return src_root

    def test_compiled_production_cl_gunbob_scaling_and_steady_weapon_pose(self) -> None:
        src_root = self._require_src_root()
        game = src_root / "src/game"
        player = (game / "Player.cpp").read_text(encoding="utf-8")
        weapon = (game / "Weapon.cpp").read_text(encoding="utf-8")
        header = (game / "Player.h").read_text(encoding="utf-8")

        def function(source: str, signature: str) -> str:
            start = source.index(signature)
            return source[start:source.index("\n}", start) + 2]

        cpp_src = GUNBOB_FIXTURE.read_text(encoding="utf-8")
        cpp_src = cpp_src.replace("@STEADY_VIEW@", "\n".join(
            line for line in header.splitlines() if "GetSteadyWeaponView(" in line
        ))
        cpp_src = cpp_src.replace("@PRODUCTION_GUNBOB_BLOCK@", "\n".join((
            function(player, "void idPlayer::CalculateViewWeaponPos("),
            function(player, "void idPlayer::ApplyPresentationLookToEyeAttachment("),
            function(weapon, "void rvWeapon::UpdatePresentationViewModelState("),
            function(weapon, "void rvWeapon::GetPresentationViewModelTransform("),
            function(weapon, "void rvWeapon::GetPresentationEye("),
        )))
        res = _compile_and_run(cpp_src, "cl_gunbob")
        self.assertEqual(res.returncode, 0, f"cl_gunBob test failed:\nstdout:\n{res.stdout}\nstderr:\n{res.stderr}")
        self.assertIn("ok cl_gunBob-production-scaling", res.stdout)

    def test_generated_retained_ui_documents_and_allowlist(self) -> None:
        src_root = self._require_src_root()

        cs_doc = _load_rui_json(src_root / "content/baseoq4/pak0/guis/menu/createserver.rui")
        cs_nodes = {n["id"]: n for n in _walk_nodes(cs_doc["root"])}
        tick_options = cs_nodes["create-tickrate"]["control"]["options"]
        self.assertEqual([e["value"] for e in tick_options], [30, 40, 60, 90, 240])
        match_options = cs_nodes["create-matchtype"]["control"]["options"]
        self.assertEqual([e["value"] for e in match_options], [0, 1, 2])

        game_doc = _load_rui_json(src_root / "content/baseoq4/pak0/guis/menu/settings/game.rui")
        game_nodes = {n["id"]: n for n in _walk_nodes(game_doc["root"])}
        for ctrl_id, cvar_name in (
            ("game_gunviewstyle", "g_gunViewStyle"),
            ("game_weaponfoveffect", "g_weaponFovEffect"),
            ("game_gunbob", "cl_gunBob"),
            ("game_weaponkick", "g_weaponMuzzleKick"),
            ("game_viewbob", "cl_viewBob"),
            ("game_viewkick", "g_viewKick"),
            ("game_showgun", "ui_showGun"),
        ):
            self.assertIn(ctrl_id, game_nodes, f"missing control {ctrl_id} in settings/game.rui")
            self.assertIn(f"cvar.{cvar_name}", game_doc["state"], f"missing cvar state {cvar_name}")
            self.assertIn(f"set.{cvar_name}", game_doc["actions"], f"missing action set.{cvar_name}")
            self.assertTrue(game_nodes[ctrl_id]["control"].get("tooltip"), f"missing tooltip on {ctrl_id}")

        for name in ("mp_preferences.rui", "touch/mp_preferences.rui"):
            prefs = _load_rui_json(src_root / "content/baseoq4/pak0/guis/menu" / name)
            nodes = {n["id"]: n for n in _walk_nodes(prefs["root"])}
            self.assertTrue(nodes["mpprefs_hidecorpses"]["control"]["tooltip"])
            self.assertIn("set.cl_hideCorpses", prefs["actions"])

        adapter = (src_root / "src/ui/UserInterfaceRetained.cpp").read_text(encoding="utf-8")
        for cvar in ("g_gunViewStyle", "g_weaponFovEffect", "cl_gunBob", "cl_viewBob", "cl_hideCorpses"):
            self.assertIn(f'{{"{cvar}"', adapter)

        match_rules = (src_root / "src/game/mp/match/MatchRules.cpp").read_text(encoding="utf-8")
        self.assertIn('"competitive_q4max_240"', match_rules)
        self.assertNotIn("r_forceAmbient", match_rules)

        syscvar = (src_root / "src/game/gamesys/SysCvar.cpp").read_text(encoding="utf-8")
        m_bob = re.search(r'idCVar cl_gunBob\([^;]+;', syscvar)
        self.assertIsNotNone(m_bob)
        assert m_bob is not None
        self.assertNotIn("CVAR_NETWORKSYNC", m_bob.group(0))
        self.assertIn("PC_CVAR_ARCHIVE", m_bob.group(0))
        self.assertIn("CVAR_NOCHEAT", m_bob.group(0))

        en_lang = (src_root / "content/baseoq4/pak0/strings/english_openq4.lang").read_text(encoding="utf-8")
        self.assertIn('"#str_233835"\t"30 Hz;40 Hz;60 Hz;90 Hz;240 Hz (Q4Max)"', en_lang)
        self.assertIn('"#str_233802"\t"Casual;Competitive;Q4Max 240 (Bots OK)"', en_lang)

    def test_pak0_md5_matches_generated_header_if_built(self) -> None:
        q4m_work = Path(os.environ.get("Q4M_WORK", str(REPO_ROOT / "work" / "q4m")))
        build_dirs = list((q4m_work / "build").glob("*/openq4_paks_generated.h"))
        if not build_dirs:
            self.skipTest("no built openq4_paks_generated.h under Q4M_WORK/build")
        for header_path in build_dirs:
            build_dir = header_path.parent
            pak0_path = build_dir / "content/baseoq4/pak0.pk4"
            if not pak0_path.is_file():
                pak0_path = build_dir / "baseoq4/pak0.pk4"
            self.assertTrue(pak0_path.is_file(), f"missing pak0.pk4 beside {header_path}")
            actual_md5 = hashlib.md5(pak0_path.read_bytes()).hexdigest()
            header_text = header_path.read_text(encoding="utf-8")
            self.assertIn(actual_md5, header_text, f"pak0.pk4 MD5 {actual_md5} missing from {header_path}")


if __name__ == "__main__":
    unittest.main()
