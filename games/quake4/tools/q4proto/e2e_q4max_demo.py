"""Play a Q4Max 0.82 Duel recording and reject corrupt copies in an isolated save."""
import argparse
import os
from pathlib import Path
import re
import tempfile

import e2e_client_285 as harness
from q4max_diff import _parse_ndmo85_raw


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--q4m-work", default=Path(os.environ.get("Q4M_WORK", "work/q4m")), type=Path)
    parser.add_argument("--retail-dir", required=True, type=Path)
    parser.add_argument("demo", type=Path)
    args = parser.parse_args()
    client, build, deps, _ = harness.resolve_q4m_paths(args.q4m_work.resolve())
    raw = args.demo.read_bytes()
    media = b"q4max/zz-q4max-media-082.pk4"
    checksum = raw.index(media) + len(media)
    states = _parse_ndmo85_raw(raw)["initial_entity_states"]
    slot, state = next((i, s) for i, s in states.items() if i < 32)
    offset = raw.index(state) + 3

    with tempfile.TemporaryDirectory() as tmp:
        save = Path(tmp)
        demos = save / "q4max" / "demos"
        demos.mkdir(parents=True)
        (demos / "match.ndmo85").write_bytes(raw)
        (demos / "badreset.ndmo85").write_bytes(raw[:-4] + bytes(29) * 2 + raw[-4:])
        for name, pos, mask in (("badmedia", checksum, 1), ("baddef", offset, 0x80)):
            changed = bytearray(raw)
            changed[pos] ^= mask
            (demos / f"{name}.ndmo85").write_bytes(changed)

        harness.write_cfg(save, "probe.cfg", [
            "set mvd_enforceContent 0", "mvdInfo badmedia.ndmo85", "playNetDemo baddef.ndmo85",
            "playNetDemo badreset.ndmo85", "playNetTimeDemo match.ndmo85", "wait 40", "mvdStatus", "mvdSeek 9999", "wait 250", "quit",
        ], ("q4max",))
        cmd = harness.build_client_cmd(client, args.retail_dir.resolve(), save, "probe.cfg", {
            "net_master0": "127.0.0.1:1", "net_retailMaster": "", "sys_allowMultipleInstances": "1",
            "com_nextGameModule": "game_mp", "com_hiddenWindowCap": "0", "r_swapInterval": "0",
            "net_clientRetail285": "1", "fs_game": "q4max", "fs_searchAddons": "1", "mvd_seekBudgetMS": "100",
        })
        rc, log = harness.run_client_until(cmd, build, harness.make_client_env(deps), save / "probe.log",
                                           lambda _: False, timeout_secs=120, expect_self_exit=True)
        assert rc == 0, log[-2500:]
        assert re.search(r"playable: no .*zz-q4max-media-082.pk4", log), log[-2500:]
        assert f"invalid MVD client entity state {slot}" in log, log[-2500:]
        assert re.search(r"Cannot play 'demos/badreset.ndmo85': .*map change", log), log[-2500:]
        assert "MVD_STATUS playing=1" in log and "ERROR:" not in log, log[-2500:]
        result = re.search(r"MVD_TIMEDEMO frames=[1-9].*complete=1", log)
        assert result and "Stopped MVD playback of 'demos/match.ndmo85' (complete)" in log, log[-2500:]
        print("PASS", args.demo.name, result.group())


if __name__ == "__main__":
    main()
