#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Reproducible 5-round alternating 4K off-screen A/B benchmark for q4-metal (#212)."""

from __future__ import annotations

import argparse
import os
import re
import shutil
import statistics
import subprocess
import sys
from pathlib import Path

STATS_RE = re.compile(
    r"q4m: stats frames=(\d+) fps=([0-9.]+) gpu_avg=([0-9.]+)ms gpu_p99=([0-9.]+)ms gpu_worst=([0-9.]+)ms "
    r"flip_p50=([0-9.]+)ms flip_p99=([0-9.]+)ms .*?draws=(\d+) pso_after_frame1=(\d+) prog_skip=(\d+) "
    r"ring_hw=(\d+)(?: ring_ovf=(\d+))? alloc=([0-9.]+)MB.*?segs=(\d+) skip_segs=(\d+) dontcare=(\d+) copy_c=(\d+) copy_d=(\d+)"
)

COMMON_HDR = """set net_LANServer 1
set net_allowCheats 1
set developer 1
set si_pure 0
set si_gameType DM
set si_maxPlayers 4
set si_autoJoin 1
set si_ownerAutoJoin 1
set si_useReady 0
set si_minPlayers 1
set si_fps 240
set ui_retained 1
set ui_hudLayout 1
set ui_retainedOpaqueBacking 0
set ui_hudDamageDirection 1
set hud_hitMarker 1
set hud_showSpeed 1
set cl_player_brightskin_enemy 1
set cl_player_outline_enemy 1
set r_shadows 0
set r_postAA 0
set r_multiSamples 0
set r_softParticles 1
set com_maxfps 0
set com_hiddenWindowCap 0
"""

WORKLOAD_CFGS = {
    "S1_ui": COMMON_HDR + """waitMsec 2000
waitMsec 2000
quit
""",
    "S2_q4dm1_wheel": COMMON_HDR + """set bot_enable 0
set g_doubleVision 0
set g_classicDynamicLights 1
spawnServer mp/q4dm1
waitMsec 1500
setviewpos -4216 5184 528 0
give all
testWeaponWheel open
testHudOverlays
echo ===MEAS_START===
testWeaponWheel slot 1
testHitMarker 50
waitMsec 150
testWeaponWheel slot 2
testHudOverlays
waitMsec 150
testWeaponWheel slot 3
testHitMarker 50
waitMsec 150
testWeaponWheel slot 4
testHudOverlays
waitMsec 150
testWeaponWheel slot 5
testHitMarker 50
waitMsec 150
testWeaponWheel slot 6
testHudOverlays
waitMsec 150
testWeaponWheel slot 7
testHitMarker 50
waitMsec 150
testWeaponWheel slot 8
testHudOverlays
waitMsec 150
testWeaponWheel slot 9
testHitMarker 50
waitMsec 150
testWeaponWheel slot 1
testHudOverlays
waitMsec 150
testWeaponWheel slot 2
testHitMarker 50
waitMsec 150
testWeaponWheel slot 3
testHudOverlays
waitMsec 150
echo ===MEAS_END===
testWeaponWheel cancel
disconnect
wait 5
quit
""",
    "S3_q4dm1_combat_dv1": COMMON_HDR + """set bot_enable 0
set g_doubleVision 1
set g_classicDynamicLights 1
spawnServer mp/q4dm1
waitMsec 1500
setviewpos -4216 5184 528 0
undying
give all
echo ===MEAS_START===
testHudOverlays
testHitMarker 50
testDamage dmg_shellshock
testDamage damage_lightninggun
testClassicLight
in_movementProbe "_attack"
waitMsec 250
testDamage dmg_shellshock
testDamage damage_lightninggun
testHitMarker 50
testClassicLight
waitMsec 250
testDamage dmg_shellshock
testDamage damage_lightninggun
testHitMarker 50
testClassicLight
waitMsec 250
testDamage dmg_shellshock
testDamage damage_lightninggun
testHitMarker 50
testClassicLight
waitMsec 250
testDamage dmg_shellshock
testDamage damage_lightninggun
testHitMarker 50
testClassicLight
waitMsec 250
testDamage dmg_shellshock
testDamage damage_lightninggun
testHitMarker 50
testClassicLight
waitMsec 250
testDamage dmg_shellshock
testDamage damage_lightninggun
testHitMarker 50
testClassicLight
waitMsec 250
testDamage dmg_shellshock
testDamage damage_lightninggun
testHitMarker 50
testClassicLight
waitMsec 250
in_movementProbe ""
echo ===MEAS_END===
disconnect
wait 5
quit
""",
    "S3_q4dm1_combat_dv0": COMMON_HDR + """set bot_enable 0
set g_doubleVision 0
set g_classicDynamicLights 1
spawnServer mp/q4dm1
waitMsec 1500
setviewpos -4216 5184 528 0
undying
give all
echo ===MEAS_START===
testHudOverlays
testHitMarker 50
testDamage dmg_shellshock
testDamage damage_lightninggun
testClassicLight
in_movementProbe "_attack"
waitMsec 250
testDamage dmg_shellshock
testDamage damage_lightninggun
testHitMarker 50
testClassicLight
waitMsec 250
testDamage dmg_shellshock
testDamage damage_lightninggun
testHitMarker 50
testClassicLight
waitMsec 250
testDamage dmg_shellshock
testDamage damage_lightninggun
testHitMarker 50
testClassicLight
waitMsec 250
testDamage dmg_shellshock
testDamage damage_lightninggun
testHitMarker 50
testClassicLight
waitMsec 250
testDamage dmg_shellshock
testDamage damage_lightninggun
testHitMarker 50
testClassicLight
waitMsec 250
testDamage dmg_shellshock
testDamage damage_lightninggun
testHitMarker 50
testClassicLight
waitMsec 250
testDamage dmg_shellshock
testDamage damage_lightninggun
testHitMarker 50
testClassicLight
waitMsec 250
in_movementProbe ""
echo ===MEAS_END===
disconnect
wait 5
quit
""",
}


# The movement probe rejects _attack. Use the actual held-button probe
# and check the server's live projectile list inside the measured interval.
PLASMA = COMMON_HDR + """set bot_enable 0
set g_doubleVision 0
set g_classicDynamicLights {lights}
spawnServer mp/q4dm1
waitMsec 1500
setviewpos -4216 5184 528 0
undying
give all
waitMsec 500
testWeaponWheel open
testWeaponWheel slot 3
testWeaponWheel release
waitMsec 700
set in_presentationViewProbeAttack 1
waitMsec 500
echo MEAS_START
testHudOverlays
""" + ("testHitMarker 50\ntestDamage damage_lightninggun\nwaitMsec 200\n" * 5 +
       "listEntities *hyper*\n") * 2 + """echo MEAS_END
set in_presentationViewProbeAttack 0
disconnect
wait 5
quit
"""


def check_mac_idle() -> None:
    r = subprocess.run(
        ["pgrep", "-xi", "ioquakezero[.]arm64|ioquakelive[.]arm64|quakelive[.]exe|q2pro|ezquake|openq4|wine|wine64|wineserver"],
        capture_output=True,
    )
    if r.returncode == 0:
        raise SystemExit("ABORT: host has a running game/Wine process")


def run_one(
    work_root: Path,
    retail_dir: Path,
    wl: str,
    lbl: str,
    bin_dir: Path,
    rnd: int,
    port: int,
    extra_env: dict[str, str] | None = None,
) -> dict[str, float | int]:
    check_mac_idle()
    save = work_root / f"r{rnd}_{wl}_{lbl}"
    (save / "q4base").mkdir(parents=True, exist_ok=True)
    cfg_name = f"{wl}.cfg"
    (save / "q4base" / cfg_name).write_text(WORKLOAD_CFGS[wl], encoding="utf-8")

    env = os.environ.copy()
    env.update({
        "CI": "1",
        "Q4M_OFFSCREEN": "3840x2160",
        "Q4M_STATS": "60",
        "SDL_VIDEODRIVER": "dummy",
        "SDL_AUDIODRIVER": "dummy",
    })
    if extra_env:
        env.update(extra_env)

    cmd = [
        str(bin_dir / "openQ4-client_arm64"),
        "+set", "fs_basepath", str(retail_dir),
        "+set", "fs_savepath", str(save),
        "+set", "in_tty", "0",
        "+set", "com_skipIntroVideos", "1",
        "+set", "com_skipLogoVideos", "1",
        "+set", "s_noSound", "1",
        "+set", "net_master0", "127.0.0.1:1",
        "+set", "net_retailMaster", "",
        "+set", "net_port", str(port),
        "+set", "net_allowCheats", "1",
        "+set", "developer", "1",
        "+set", "r_renderApi", "metal",
        "+set", "r_fullscreen", "0",
        "+set", "r_mode", "-1",
        "+set", "r_customWidth", "3840",
        "+set", "r_customHeight", "2160",
        "+set", "r_swapInterval", "0",
        "+set", "com_maxfps", "0",
        "+exec", cfg_name,
    ]
    if wl != "S1_ui":
        cmd[1:1] = ["+set", "com_nextGameModule", "game_mp"]

    p = subprocess.Popen(cmd, cwd=str(bin_dir), env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    try:
        out, _ = p.communicate(timeout=45)
    except subprocess.TimeoutExpired:
        p.kill()
        out, _ = p.communicate()
        raise RuntimeError(f"TIMEOUT r{rnd} {wl} {lbl}")

    (work_root / f"r{rnd}_{wl}_{lbl}.log").write_text(out, encoding="utf-8")
    if wl == "plasma":
        measured = out.partition("MEAS_START")[2].partition("MEAS_END")
        if ("openq4_launchTestProjectile" in WORKLOAD_CFGS[wl]
                and measured[0].count("openq4_launchTestProjectile: launched") != 75):
            raise RuntimeError(f"Incomplete burst r{rnd} {lbl}")
        if (p.returncode or "mode=offscreen size=3840x2160 samples=1" not in out
                or "WARNING" in measured[0] or "ERROR" in measured[0] or not measured[1] or "projectile_hyperblaster_mp idProjectile" not in measured[0]
                or "Unknown command" in measured[0] or "dynamic ring overflow" in out):
            raise RuntimeError(f"Failed plasma workload r{rnd} {lbl}, exit {p.returncode}")
    ring_warns = out.count("dynamic ring overflow")
    alloc_warns = out.count("Cannot allocate retained composition layer")
    if alloc_warns > 0:
        raise RuntimeError(f"Retained layer allocation failed {alloc_warns}x in r{rnd} {wl} {lbl}")
    oob_warns = out.count("clip model outside world bounds")
    if oob_warns > 0:
        raise RuntimeError(f"Player out of world bounds ({oob_warns}x) in r{rnd} {wl} {lbl}")

    rows: list[dict[str, float | int | bool]] = []
    in_meas = (wl == "S1_ui")
    for ln in out.splitlines():
        if "MEAS_START" in ln:
            in_meas = True
            continue
        if "MEAS_END" in ln:
            in_meas = False
            continue
        m = STATS_RE.search(ln)
        if m:
            rows.append({
                "frames": int(m.group(1)),
                "fps": float(m.group(2)),
                "gpu_avg": float(m.group(3)),
                "gpu_p99": float(m.group(4)),
                "flip_p50": float(m.group(6)),
                "flip_p99": float(m.group(7)),
                "draws": int(m.group(8)),
                "pso1": int(m.group(9)),
                "prog_skip": int(m.group(10)),
                "ring_ovf": int(m.group(12) or 0),
                "alloc_mb": float(m.group(13)),
                "segs": int(m.group(14)),
                "copy_c": int(m.group(17)),
                "copy_d": int(m.group(18)),
                "in_meas": in_meas,
            })

    full = [r for r in rows if r["frames"] == 60]
    if wl == "S1_ui":
        meas = [r for r in full[2:] if int(r["draws"]) >= 4000]
    else:
        meas = [r for r in full if r["in_meas"]]
    if wl == "plasma":
        meas = meas[1:]  # first window straddles the warm-up
        if any(r["ring_ovf"] for r in rows):
            raise RuntimeError("dynamic ring overflow")
    startup = full[0] if full else None
    if not meas:
        raise RuntimeError(f"No 60-frame measurement windows for r{rnd} {wl} {lbl}")
    if not all(int(r["pso1"]) == 0 and int(r["prog_skip"]) == 0 for r in rows):
        raise RuntimeError(f"Non-zero pso_after_frame1 or prog_skip in r{rnd} {wl} {lbl}")

    return {
        "n_win": len(meas),
        "fps": statistics.median(float(r["fps"]) for r in meas),
        "gpu_avg": statistics.median(float(r["gpu_avg"]) for r in meas),
        "gpu_p99": statistics.median(float(r["gpu_p99"]) for r in meas),
        "flip_p50": statistics.median(float(r["flip_p50"]) for r in meas),
        "flip_p99": statistics.median(float(r["flip_p99"]) for r in meas),
        "draws_pf": statistics.median(int(r["draws"]) / 60.0 for r in meas),
        "segs_pf": statistics.median(int(r["segs"]) / 60.0 for r in meas),
        "copy_c_sum": sum(int(r["copy_c"]) for r in meas),
        "copy_c_pf": statistics.median(int(r["copy_c"]) / 60.0 for r in meas),
        "copy_d_pf": statistics.median(int(r["copy_d"]) / 60.0 for r in meas),
        "alloc_mb": statistics.median(float(r["alloc_mb"]) for r in meas),
        "ring_ovf": max(int(r["ring_ovf"]) for r in rows),
        "ring_warns": ring_warns,
        "startup_segs": int(startup["segs"]) if startup else 0,
        "startup_gpu": float(startup["gpu_avg"]) if startup else 0.0,
    }


def main() -> int:
    ap = argparse.ArgumentParser(description="5-round alternating 4K off-screen A/B benchmark for q4-metal")
    ap.add_argument("--base-bin", type=Path, required=True, help="Directory with baseline openQ4-client_arm64")
    ap.add_argument("--new-bin", type=Path, required=True, help="Directory with new openQ4-client_arm64")
    ap.add_argument("--retail-dir", type=Path, required=True, help="Directory containing retail q4base/")
    ap.add_argument("--work-dir", type=Path, default=Path("/tmp/q4m-mac-work/ab212-repro"))
    ap.add_argument("--rounds", type=int, default=5)
    ap.add_argument("--port-base", type=int, default=28980)
    ap.add_argument("--plasma-burst", action="store_true", help="Stress overlapping classic lights with 75 extra test shots")
    ap.add_argument("--plasma", action="store_true", help="Compare sustained fire on baseline, lights-on and competitive")
    args = ap.parse_args()

    if args.plasma or args.plasma_burst:
        workload = PLASMA
        if args.plasma_burst:
            bursts = []
            for t in range(25):
                for j in range(3):
                    bursts.append(f"openq4_launchTestProjectile projectile_hyperblaster_mp pulse{t}_{j} weapon_hyperblaster_1")
                bursts.append("waitMsec 80")
            workload = (PLASMA.split("testHudOverlays")[0] + "testHudOverlays\n" + "\n".join(bursts)
                        + "\nlistEntities *hyper*\necho MEAS_END" + PLASMA.split("echo MEAS_END")[1])
        sides = [("base", args.base_bin, 1), ("budget", args.new_bin, 1), ("competitive", args.new_bin, 0)]
        port = args.port_base
        for rnd in range(1, args.rounds + 1):
            for label, binary, lights in (sides if rnd % 2 else reversed(sides)):
                if subprocess.run(["pgrep", "-f", "[Q]uake 4|[o]penQ4-client|[F]irstStart|q2pro|ioquake|vkQuake"],
                                  capture_output=True).returncode == 0:
                    raise SystemExit("Game running")
                port += 1
                WORKLOAD_CFGS["plasma"] = workload.format(lights=lights)
                print(rnd, label, run_one(args.work_dir, args.retail_dir, "plasma", label, binary, rnd, port), flush=True)
        return 0

    if args.work_dir.exists():
        shutil.rmtree(args.work_dir)
    args.work_dir.mkdir(parents=True)

    results: dict[tuple[str, str], list[dict[str, float | int]]] = {}
    port = args.port_base
    for rnd in range(1, args.rounds + 1):
        order = [("base", args.base_bin), ("new", args.new_bin)] if (rnd % 2 == 1) else [("new", args.new_bin), ("base", args.base_bin)]
        for wl in ("S1_ui", "S2_q4dm1_wheel", "S3_q4dm1_combat_dv1"):
            for lbl, bdir in order:
                port += 1
                r = run_one(args.work_dir, args.retail_dir, wl, lbl, bdir, rnd, port)
                results.setdefault((wl, lbl), []).append(r)
                print(
                    f"R{rnd} {wl:19s} {lbl:4s} | n={r['n_win']:2d} fps={r['fps']:6.1f} "
                    f"gpu_avg={r['gpu_avg']:.2f}ms gpu_p99={r['gpu_p99']:.2f}ms flip_p50={r['flip_p50']:.2f}ms "
                    f"segs/f={r['segs_pf']:4.1f} draws/f={r['draws_pf']:6.1f} copy_c={r['copy_c_sum']:4d} "
                    f"start={r['startup_segs']}/{r['startup_gpu']:.2f}ms ovf={r['ring_ovf']}/{r['ring_warns']}",
                    flush=True,
                )
        port += 1
        r0 = run_one(args.work_dir, args.retail_dir, "S3_q4dm1_combat_dv0", "new", args.new_bin, rnd, port)
        results.setdefault(("S3_q4dm1_combat_dv0", "new"), []).append(r0)
        print(
            f"R{rnd} {'S3_q4dm1_combat_dv0':19s} {'new':4s} | n={r0['n_win']:2d} fps={r0['fps']:6.1f} "
            f"gpu_avg={r0['gpu_avg']:.2f}ms gpu_p99={r0['gpu_p99']:.2f}ms flip_p50={r0['flip_p50']:.2f}ms "
            f"segs/f={r0['segs_pf']:4.1f} draws/f={r0['draws_pf']:6.1f} copy_c={r0['copy_c_sum']:4d} "
            f"start={r0['startup_segs']}/{r0['startup_gpu']:.2f}ms ovf={r0['ring_ovf']}/{r0['ring_warns']}",
            flush=True,
        )

    for lbl, bdir in (("base", args.base_bin), ("new", args.new_bin)):
        port += 1
        rd = run_one(args.work_dir, args.retail_dir, "S1_ui", f"dbg_{lbl}", bdir, 0, port, extra_env={"Q4M_DEBUG_LOG": "1"})
        print(f"DBG_RING {lbl:4s} | ring_ovf={rd['ring_ovf']} ring_warns={rd['ring_warns']} start_segs={rd['startup_segs']}", flush=True)

    print("\n=== SUMMARY (MEDIAN [MIN..MAX]) ===")
    summary_keys = [
        ("S1_ui", "base"),
        ("S1_ui", "new"),
        ("S2_q4dm1_wheel", "base"),
        ("S2_q4dm1_wheel", "new"),
        ("S3_q4dm1_combat_dv1", "base"),
        ("S3_q4dm1_combat_dv1", "new"),
        ("S3_q4dm1_combat_dv0", "new"),
    ]
    for key in summary_keys:
        arr = results[key]
        def fmt(k: str, d: int = 2) -> str:
            vals = [float(x[k]) for x in arr]
            return f"{statistics.median(vals):.{d}f} [{min(vals):.{d}f}..{max(vals):.{d}f}]"
        print(
            f"{key[0]:19s} {key[1]:4s} | fps={fmt('fps',1)} | gpu_avg={fmt('gpu_avg')}ms | "
            f"gpu_p99={fmt('gpu_p99')}ms | flip_p50={fmt('flip_p50')}ms | flip_p99={fmt('flip_p99')}ms | "
            f"segs/f={fmt('segs_pf',1)} | draws/f={fmt('draws_pf',1)} | copy_c={fmt('copy_c_sum',0)} | "
            f"start_segs={fmt('startup_segs',0)} | start_gpu={fmt('startup_gpu')}ms | "
            f"alloc={fmt('alloc_mb',1)}MB | ovf={max(int(x['ring_ovf']) for x in arr)}/{max(int(x['ring_warns']) for x in arr)}"
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
