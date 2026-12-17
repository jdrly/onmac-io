"""Loopback match recording and optional retail demo checks against a built client."""
import argparse
import os
from pathlib import Path
import re
import tempfile

import e2e_client_285 as harness


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--q4m-work", default=Path(os.environ.get("Q4M_WORK", "work/q4m")), type=Path)
    parser.add_argument("--demo", type=Path, help="retail demo with missing server paks")
    parser.add_argument("--retail-dir", type=Path, help="contains q4base with the demo map")
    args = parser.parse_args()
    client, build, deps, fixture = harness.resolve_q4m_paths(args.q4m_work.resolve())
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        base = harness._build_live_llab_base(fixture, root)
        save = root / "player"

        def run(lines, data=base, force=True, mount=None):
            harness.write_cfg(save, "probe.cfg", [*lines, "wait 5", "quit"])
            cmd = harness.build_client_cmd(client, data, save, "probe.cfg", {
                "net_master0": "127.0.0.1:1", "net_retailMaster": "", "net_LANServer": "1",
                "sys_allowMultipleInstances": "1", "net_allowCheats": "1", "net_port": str(harness._alloc_free_udp_port()), "si_pure": "0",
                **(mount or {}), "com_nextGameModule": "game_mp", "com_hiddenWindowCap": "0", "r_swapInterval": "0",
            })
            env = harness.make_client_env(deps)
            env["Q4M_TEST_AUTORECORD"] = str(int(force))
            rc, log = harness.run_client_until(cmd, build, env, root / "probe.log", lambda _: False,
                                               timeout_secs=100, expect_self_exit=True)
            assert rc == 0, log[-3000:]
            return log

        match = ["set si_useReady 1", "set si_minPlayers 2", "set si_warmup 1",
                 "set si_gameType Duel", "set si_maxPlayers 2", "set bot_enable 1", "set bot_pause 1",
                 "set bot_minPlayers 2", "set si_autoJoin 1", "set si_ownerAutoJoin 1", "set si_countDown 3",
                 "spawnServer mp/liquid_lab", "waitMsec 5800", "openq4_reportMPState", "ready",
                 "waitMsec 13000", "openq4_reportMPState", "disconnect", "wait 10"]
        log = run(match, force=False)
        assert "phase=3 " in log and "Recording multi-view demo" not in log and not list(save.rglob("*.mvd*")), log[-3000:]
        for ending in ("disconnect", "match ended"):
            finish = ["forfeit a", "waitMsec 1600", "openq4_reportMPState"] if ending == "match ended" else []
            log = run(match[:-2] + finish + match[-2:])
            assert re.search(r"MP_STATE [^\n]*phase=1 .*MP match phase: 2 -> 3 .*Recording multi-view demo "
                             r".*MP_STATE [^\n]*phase=3 ", log, re.S), log[-3500:]
            if finish:
                assert "Stopped MVD recording (match ended)" in log and "phase=5 " in log, log[-3000:]
            demos = list(save.rglob("*.mvd"))
            assert len(demos) == 1 and not list(save.rglob("*.part")), log[-3000:]
            demo = demos[0]
            assert re.fullmatch(r"\d{8}-\d{6}_liquid_lab_duel\.mvd", demo.name), demo
            info = run([f'mvdInfo "{demo.name}"'])
            assert "clean end: yes" in info and re.search(r"snapshots: [1-9]", info), info[-2500:]
            print("PASS GAMEON to", ending, demo.name)
            demo.unlink()
        if args.demo:
            assert args.retail_dir
            target = demo.parent / "probe.ndmo85"
            raw = args.demo.read_bytes()
            mount = {}
            if b"q4max/zz-q4max-media-" in raw[:4096]:
                mount = {"net_clientRetail285": "1", "fs_game": "q4max", "fs_searchAddons": "1"}
            target.write_bytes(raw)
            probe = ["set mvd_enforceContent 1", "mvdInfo probe.ndmo85",
                     "set mvd_enforceContent 0", "mvdInfo probe.ndmo85"]
            info = run(probe, args.retail_dir.resolve(), mount=mount)
            assert "playable: no" in info and "playable: yes" in info and "Playing without recorded server paks" in info, info[-3000:]
            rate = b"si_fps" + (2).to_bytes(4, "little")
            if rate + b"90" in raw:
                target.write_bytes(raw.replace(rate + b"90", rate + b"60", 1))
                info = run(probe, args.retail_dir.resolve(), mount=mount)
            assert "playable: no - needs paks" in info and "playable: yes" in info, info[-3000:]
            info = run(probe)
            assert info.count("playable: no") == 2 and ".map" in info, info[-3000:]
            print("PASS strict, relaxed with map, relaxed without map")


if __name__ == "__main__":
    main()
