import os
from pathlib import Path
from struct import pack
import subprocess
import sys
import tempfile


def fixture(base):
    chars = bytes(range(256)) * 64
    wad = pack("<4sii", b"WAD2", 1, 12 + len(chars)) + chars
    wad += pack("<iiiB3x16s", 12, len(chars), len(chars), 64, b"conchars")
    sprite = pack("<4siifiiif6i", b"IDSP", 1, 0, 6, 8, 8, 1, 0, 0, 0, -4, 4, 8, 8)
    model = pack("<4si10f8if", b"IDPO", 6, 1, 1, 1, 0, 0, 0, 8, 0, 0, 0, 1, 8, 8, 3, 1, 1, 0, 0, 1)
    model += pack("<i", 0) + bytes(range(64))
    model += pack("<9i4i", 0, 0, 0, 0, 7, 0, 0, 0, 7, 1, 0, 1, 2)
    model += pack("<i4s4s16s", 0, bytes(4), bytes([7, 7, 0, 0]), b"triangle")
    model += bytes([0, 0, 0, 0, 7, 0, 0, 0, 0, 7, 0, 0])
    files = {
        b"progs/triangle.mdl": model,
        b"gfx.wad": wad,
        b"gfx/palette.lmp": bytes(range(256)) * 3,
        b"gfx/colormap.lmp": chars + pack("<i", 32),
        b"gfx/conback.lmp": pack("<ii", 64, 64) + bytes(4096),
        b"progs/fixture.spr": sprite + bytes(64),
        b"quake.rc": b"\n",
        b"localization/loc_english.txt": b"fixture = test\n",
    }
    directory = bytearray()
    data = bytearray()
    for name, content in files.items():
        directory += pack("<56sii", name, len(data) + 12, len(content))
        data += content
    (base / "id1").mkdir()
    (base / "id1/pak0.pak").write_bytes(pack("<4sii", b"PACK", len(data) + 12, len(directory)) + data + directory)


build = Path(sys.argv[1]).resolve()
with tempfile.TemporaryDirectory(dir=build) as temp:
    base = Path(temp)
    fixture(base)
    env = dict(os.environ, HOME=temp, SDL_VIDEODRIVER="dummy", SDL_AUDIODRIVER="dummy")
    for exe in ("ironwail", "ironwail-test"):
        result = subprocess.run([build / exe, "-basedir", temp, "-nolan", "-nosteam", "-noaddons"],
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
