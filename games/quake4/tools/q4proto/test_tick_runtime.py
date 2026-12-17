#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Compiled production C++ tests for runtime tick rate, timing bounds, air timers, and prediction."""

from __future__ import annotations

import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
TOOLS_DIR = Path(__file__).resolve().parent
PREDICTION_FIXTURE = TOOLS_DIR / "prediction_tick_fixture.cpp"
COMMON_FIXTURE = TOOLS_DIR / "common_tick_fixture.cpp"
AIR_FIXTURE = TOOLS_DIR / "air_timer_fixture.cpp"


def _extract_function(source: str, signature: str) -> str:
    start = source.index(signature)
    end = source.index("\n}\n", start) + 3
    return source[start:end]


def _extract_range(source: str, start_marker: str, end_marker: str) -> str:
    start = source.index(start_marker)
    end = source.index(end_marker, start) + len(end_marker)
    return source[start:end]


def _compile_and_run(cpp_src: str, stem: str) -> subprocess.CompletedProcess[str]:
    compiler = os.environ.get("CXX") or shutil.which("clang++") or shutil.which("g++")
    if not compiler:
        raise unittest.SkipTest("no C++ compiler available")
    with tempfile.TemporaryDirectory(prefix=f"q4-tick-{stem}-") as tmp_dir:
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


class TestTickRuntime(unittest.TestCase):
    def _require_src_root(self) -> Path:
        q4m_work = Path(os.environ.get("Q4M_WORK", str(REPO_ROOT / "work" / "q4m")))
        src_root = q4m_work / "src"
        if not (src_root / "src/framework/Common.cpp").is_file():
            self.skipTest(f"openQ4 source not fetched at {src_root}")
        return src_root

    def test_compiled_production_common_tick_and_bounds(self) -> None:
        src_root = self._require_src_root()
        common_src = (src_root / "src/framework/Common.cpp").read_text(encoding="utf-8").replace("\r\n", "\n")
        client_src = (src_root / "src/framework/async/AsyncClient.cpp").read_text(encoding="utf-8").replace("\r\n", "\n")
        template_src = COMMON_FIXTURE.read_text(encoding="utf-8").replace("\r\n", "\n")

        common_block = _extract_range(
            common_src,
            "static const int OPENQ4_MIN_SI_FPS = 30;",
            "int Common_GetMonotonicTicTime( int ticNumber ) {\n\tSys_EnterCriticalSection();\n\tconst int result = Common_MonotonicTicTimeLocked( ticNumber );\n\tSys_LeaveCriticalSection();\n\treturn result;\n}",
        )
        timing_fn = _extract_function(
            client_src,
            "static ID_INLINE bool AsyncClient_ValidNetworkTimingForRate( int gameFrame, int gameTime, int siFps, bool retailIntegerMsec ) {",
        )

        cpp_src = (
            template_src
            .replace("@PRODUCTION_COMMON_TICK@", common_block)
            .replace("@PRODUCTION_VALID_NETWORK_TIMING@", timing_fn)
        )
        res = _compile_and_run(cpp_src, "common_bounds")
        self.assertEqual(res.returncode, 0, f"common tick/bounds failed:\nstdout:\n{res.stdout}\nstderr:\n{res.stderr}")
        self.assertIn("ok common-tick-and-bounds", res.stdout)

    def test_compiled_production_air_timer_60_90_240(self) -> None:
        src_root = self._require_src_root()
        player_src = (src_root / "src/game/Player.cpp").read_text(encoding="utf-8").replace("\r\n", "\n")
        template_src = AIR_FIXTURE.read_text(encoding="utf-8").replace("\r\n", "\n")

        air_block = _extract_range(
            player_src,
            "\tconst bool drowning = ( physicsObj.GetWaterLevel() == WATERLEVEL_HEAD ) && !noclip && !spectating;",
            "\t\tnewAirless = true;\n\t}",
        )
        cpp_src = template_src.replace("@PRODUCTION_UPDATE_AIR_DRAIN@", air_block)
        res = _compile_and_run(cpp_src, "air_timer")
        self.assertEqual(res.returncode, 0, f"air timer failed:\nstdout:\n{res.stdout}\nstderr:\n{res.stderr}")
        for expected in (
            "ok 60hz-openq4",
            "ok 60hz-sp-slowtime",
            "ok 60hz-retail",
            "ok 90hz-11ms",
            "ok 240hz-4ms",
            "ok 30hz-33ms",
        ):
            self.assertIn(expected, res.stdout)

    def test_compiled_production_prediction_controller_60_90_240(self) -> None:
        src_root = self._require_src_root()
        client_src = (src_root / "src/framework/async/AsyncClient.cpp").read_text(encoding="utf-8").replace("\r\n", "\n")
        margin_src = (src_root / "src/framework/async/PredictionMargin.h").read_text(encoding="utf-8").replace("\r\n", "\n")
        template_src = PREDICTION_FIXTURE.read_text(encoding="utf-8").replace("\r\n", "\n")

        cpp_src = (
            template_src
            .replace("@PRODUCTION_PREDICTION_MARGIN@", margin_src)
            .replace(
                "@PRODUCTION_PREDICTION_COVER@",
                _extract_function(client_src, "static ID_INLINE int AsyncClient_PredictionCoverMsec( int gameFrame ) {"),
            )
            .replace(
                "@PRODUCTION_USERCMDS_PER_PACKET@",
                _extract_function(
                    client_src,
                    "static ID_INLINE int AsyncClient_UsercmdsPerPacket( int backupUsercmds, int sentThisFrame ) {",
                ),
            )
            .replace(
                "@PRODUCTION_SNAPSHOT_TIMING@",
                _extract_range(
                    client_src,
                    "const int maximumPredictionMsec = AsyncClient_MaxPredictionMsec();",
                    "static_cast<int>( adjustedPredictTime ) );",
                ),
            )
        )
        res = _compile_and_run(cpp_src, "pred_60_90_240")
        self.assertEqual(res.returncode, 0, f"prediction controller failed:\nstdout:\n{res.stdout}\nstderr:\n{res.stderr}")
        self.assertIn("ok 60hz-openq4", res.stdout)
        self.assertIn("ok 90hz-11ms", res.stdout)
        self.assertIn("ok 240hz-4ms", res.stdout)


if __name__ == "__main__":
    unittest.main()
