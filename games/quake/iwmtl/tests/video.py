import os
from pathlib import Path
import subprocess
import sys
import tempfile

from fixture import assets, pak


build = Path(sys.argv[1]).resolve()
darwin = sys.platform == "darwin"
with tempfile.TemporaryDirectory(dir=build) as temp:
    (Path(temp) / "id1").mkdir()
    (Path(temp) / "id1/pak0.pak").write_bytes(pak(assets() | {
        "quake.rc": b"\n",
        "localization/loc_english.txt": b"fixture = test\n",
    }))
    config = Path(temp) / "id1/ironwail.cfg"
    for driver, spaces in (("dummy", "0"), ("cocoa", "0"), ("cocoa", "1")) if darwin else (("dummy", "0"),):
        args = []
        if spaces == "1":
            args = ["-fullscreen"]
            config.write_text('vid_fullscreen "1"\nvid_desktopfullscreen "0"\nvid_borderless "0"\nvid_width "800"\nvid_height "600"\n')
        env = dict(os.environ, HOME=temp, SDL_VIDEODRIVER=driver, SDL_AUDIODRIVER="dummy",
                   SDL_VIDEO_MAC_FULLSCREEN_SPACES=spaces, MTL_DEBUG_LAYER="1")
        try:
            result = subprocess.run([build / "video-test", "-basedir", temp, "-nolan", "-nosteam", "-noaddons", *args],
                                    cwd=temp, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=120)
        except subprocess.TimeoutExpired as error:
            sys.exit((error.stdout or b"").decode(errors="replace")[-6000:] + f"\n{driver} timed out")
        output = result.stdout.decode(errors="replace")
        if result.returncode or "20 restarts" not in output:
            sys.exit(output[-6000:] + f"\n{driver} video failed ({result.returncode})")
        if darwin and "Metal API Validation Enabled" not in output:
            sys.exit(output[-6000:] + "\nran without Metal validation")
        if args and 'vid_desktopfullscreen "0"' not in config.read_text():
            sys.exit(output[-6000:] + "\nlost the fullscreen preference")
        print(f"{driver}{' Space' if args else ''}: {output.strip().splitlines()[-1]}")
