import os
from pathlib import Path
import subprocess
import sys
import tempfile

from fixture import assets, level, pak, progs


build = Path(sys.argv[1]).resolve()
files = assets() | {
    "maps/start.bsp": level(),
    "progs.dat": progs(),
    "quake.rc": b"in_disablemacosxmouseaccel 1\n",
    "localization/loc_english.txt": b"fixture = test\n",
}
files["progs/player.mdl"] = files["progs/triangle.mdl"]
with tempfile.TemporaryDirectory(dir=build) as temp:
    (Path(temp) / "id1").mkdir()
    (Path(temp) / "id1/pak0.pak").write_bytes(pak(files))
    env = dict(os.environ, HOME=temp, SDL_VIDEODRIVER="dummy", SDL_AUDIODRIVER="dummy")
    result = subprocess.run([build / "input-test", "-basedir", temp, "-nolan", "-nosteam", "-noaddons"],
                            cwd=temp, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=60)
    output = result.stdout.decode(errors="replace")
    if result.returncode or "mouse input passed" not in output:
        sys.exit(output[-6000:] + f"\ninput failed ({result.returncode})")
    if sys.platform == "darwin" and "Unknown command" in output:
        sys.exit(output[-6000:] + "\nan archived setting is unknown")
    print(output.strip().splitlines()[-1])
