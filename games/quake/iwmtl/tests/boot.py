import os
from pathlib import Path
import subprocess
import sys
import tempfile

from fixture import assets, pak


build = Path(sys.argv[1]).resolve()
with tempfile.TemporaryDirectory(dir=build) as temp:
    base = Path(temp)
    (base / "id1").mkdir()
    (base / "id1/pak0.pak").write_bytes(pak(assets() | {
        "quake.rc": b"\n",
        "localization/loc_english.txt": b"fixture = test\n",
    }))
    env = dict(os.environ, HOME=temp, SDL_VIDEODRIVER="dummy", SDL_AUDIODRIVER="dummy")
    for exe in ("ironwail", "ironwail-test"):
        mode = ["-dedicated"] if exe == "ironwail" else []
        result = subprocess.run([build / exe, *mode, "-basedir", temp, "-nolan", "-nosteam", "-noaddons"],
                                cwd=temp, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=20)
        output = result.stdout.decode(errors="replace")
        if exe == "ironwail":
            if result.returncode != 1 or "registered version to use modified games" not in output:
                sys.exit(output + "production registration check failed")
            print("production rejected modified unregistered data")
        else:
            if result.returncode or "dummy sprite frames=1" not in output:
                sys.exit(output + f"boot failed ({result.returncode})")
            print(output.strip().splitlines()[-1])
