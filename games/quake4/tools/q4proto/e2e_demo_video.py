"""Check fixed demo timing on Linux and the encoded Metal frames on macOS."""
import argparse
import json
import os
from pathlib import Path
import platform
import re
import shutil
import subprocess
import tempfile

import e2e_client_285 as harness
from q4max_diff import _parse_ndmo85_raw


def check_capture(client, build, deps, data, demo, fps, seek, max_prediction_ticks):
    metal = platform.system() == "Darwin"
    with tempfile.TemporaryDirectory() as tmp:
        save = Path(tmp)
        demos = save / "q4max" / "demos"
        demos.mkdir(parents=True)
        shutil.copyfile(demo, demos / "match.ndmo85")
        start = ["playNetDemo match.ndmo85", "openq4_tickInfo", "wait 10"]
        if seek:
            start.extend(["mvdPause 1", f"mvdSeek {seek}", "wait 200", "mvdPause 0"])
        frames = [f"wait {fps // 2}"]
        if metal and fps == 90:
            frames = ["wait 43", "set r_skipBackEnd 1", "wait 1", "set r_skipBackEnd 0", "wait 1"]
        harness.write_cfg(save, "video.cfg", [
            *start, "recordVideo probe",
            "mvdStatus", *frames, "mvdStatus", "stopVideo", "wait 5", "quit",
        ], ("q4max",))
        cmd = harness.build_client_cmd(client, data, save, "video.cfg", {
            "com_nextGameModule": "game_mp", "net_clientRetail285": "1", "fs_game": "q4max",
            "mvd_enforceContent": "0", "mvd_seekBudgetMS": "100", "fs_searchAddons": "1", "com_hiddenWindowCap": "0",
            "com_videoTiming": "fixed", "com_videoFPS": str(fps), "com_videoAudio": "0",
            "fs_videoPath": str(save), "com_videoFormat": "mp4" if metal else "avi",
            "com_videoEncoder": "ffmpeg" if metal else "builtin",
        })
        result = subprocess.run(cmd, cwd=build, env=harness.make_client_env(deps),
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=180)
        log = result.stdout.decode(errors="replace")
        assert result.returncode == 0 and f"{fps} fps, fixed timing" in log, log[-3000:]
        si_fps = int(_parse_ndmo85_raw(demo.read_bytes())["server_info"].get("si_fps", 60))
        hz = 60 if si_fps == 60 else 1000 // (1000 // si_fps)
        assert f"tickInfo: hz={hz} " in log, log[-3000:]
        times = re.findall(r"MVD_STATUS playing=1 paused=0 seeking=0 time=(\d+)", log)
        assert len(times) == 2 and abs(int(times[1]) - int(times[0]) - 500) <= 1, log[-3000:]
        if seek:
            views = re.findall(r"MVD_VIEW .* frame=(\d+) predicted=(\d+)", log)
            assert len(views) == 2 and int(times[0]) >= seek * 1000, log[-3000:]
            assert all(int(predicted) > int(frame) for frame, predicted in views), views
            if max_prediction_ticks is not None:
                assert all(int(predicted) - int(frame) <= max_prediction_ticks for frame, predicted in views), views
        if metal:
            path, = save.rglob("*.mp4")
            info = subprocess.check_output([
                "ffprobe", "-v", "error", "-select_streams", "v:0", "-count_frames",
                "-show_entries", "stream=duration,nb_read_frames", "-of", "json", str(path),
            ])
            stream = json.loads(info)["streams"][0]
            assert int(stream["nb_read_frames"]) == fps // 2 and float(stream["duration"]) == 0.5, stream
        print("PASS", fps, times, "Metal MP4" if metal else "null renderer timing")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--q4m-work", default=Path(os.environ.get("Q4M_WORK", "work/q4m")), type=Path)
    parser.add_argument("--retail-dir", required=True, type=Path)
    parser.add_argument("--seek", type=int, default=0, help="check prediction after a known clock jump in seconds")
    parser.add_argument("--max-prediction-ticks", type=int, help="bound the lead after seek (Cooller vs ash Q4CMP3, --seek 643 --max-prediction-ticks 6)")
    parser.add_argument("demo", type=Path)
    args = parser.parse_args()
    client, build, deps, _ = harness.resolve_q4m_paths(args.q4m_work.resolve())
    for rate in (60, 90, 240):
        check_capture(client, build, deps, args.retail_dir.resolve(), args.demo, rate, args.seek, args.max_prediction_ticks)
