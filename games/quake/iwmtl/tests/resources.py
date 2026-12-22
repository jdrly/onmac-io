import os
from pathlib import Path
import subprocess
import sys
import tempfile

from fixture import assets, level, pak, progs


build = Path(sys.argv[1]).resolve()
darwin = sys.platform == "darwin"
skin = bytes([*range(16, 32), *range(96, 112), *range(16), *range(240, 256)])
plain, bright = bytes(range(200)) + bytes(56), bytes(range(256))
files = assets(skin)
files |= {
    "quake.rc": b"\n",
    "localization/loc_english.txt": b"fixture = test\n",
    "gfx/colormap.lmp": b"".join(bytes(index if index >= 224 else (index + row) % 224 for index in range(256))
                                 for row in range(64)),
    "progs/player.mdl": files["progs/triangle.mdl"],
    "progs.dat": progs(),
    "maps/start.bsp": level({"wall": plain, "lamp": bright, "{fence": bright}),
    "maps/other.bsp": level({"wall": plain}),
}
with tempfile.TemporaryDirectory(dir=build) as temp:
    (Path(temp) / "id1").mkdir()
    (Path(temp) / "id1/pak0.pak").write_bytes(pak(files))
    env = dict(os.environ, HOME=temp, SDL_VIDEODRIVER="dummy", SDL_AUDIODRIVER="dummy", MTL_DEBUG_LAYER="1")
    try:
        result = subprocess.run([build / "resources-test", "-basedir", temp, "-noudp", "-nosteam", "-noaddons"],
                                cwd=temp, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=120)
    except subprocess.TimeoutExpired as error:
        sys.exit((error.stdout or b"").decode(errors="replace")[-6000:] + "\nresources timed out")
    output = result.stdout.decode(errors="replace")
    if result.returncode or "textures and buffers" not in output:
        sys.exit(output[-6000:] + f"\nresources failed ({result.returncode})")
    if darwin and "Metal API Validation Enabled" not in output:
        sys.exit(output[-6000:] + "\nran without Metal validation")
    faces = sorted(path.name for path in Path(temp).rglob("imagedump/*.tga"))
    if faces != sorted(f"cube{side}.tga" for side in ("ft", "bk", "up", "dn", "rt", "lf")):
        sys.exit(f"unexpected image dump: {faces}")
    print(*(line for line in output.splitlines() if "sampled level" in line or "textures and buffers" in line), sep="\n")
