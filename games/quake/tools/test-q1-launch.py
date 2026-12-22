import os
from pathlib import Path
import re
from struct import pack
import subprocess
import sys
import tempfile
import zipfile

root = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(root / "iwmtl/tests"))
from fixture import assets, level, pak, progs

app = Path(sys.argv[1]).resolve() / "Contents"
qw_fixture = Path(sys.argv[2]).resolve() if len(sys.argv) > 2 else None
source = (root / "work/iw-metal/src/Quake/common.c").read_text(errors="replace")
pop = [int(word, 16) for word in re.findall(r"0x[0-9a-f]{4}", source.split("pop[] =")[1].split("};")[0])]
base = assets() | {"maps/start.bsp": level(), "progs.dat": progs(), "quake.rc": b"echo staged engine ran\nquit\n"}
base["progs/player.mdl"] = base["progs/triangle.mdl"]
registered = {"maps/e2m1.bsp": level(), "gfx/pop.lmp": pack(">128H", *pop)}
foreign = {"Q1M_LAUNCH_ARGS": "+cl_maxfps 231 -condebug", "Q1M_FPS_IN_ARGS": "1", "Q1M_FPS": "231", "Q1M_VIDEO": "+set vid_fullscreen 0"}


def expect(condition, message, output=""):
    if not condition:
        sys.exit(f"{output[-6000:]}\nlaunch: {message}")


def write(path, content):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(content)
    os.utime(path, (1767225600, 1767225600))


def tree(player):
    return {str(path.relative_to(player)) for path in player.rglob("*") if path.is_file()}


with tempfile.TemporaryDirectory(prefix="q1 launch ") as temp:
    box = Path(temp).resolve()
    player, logs = box / "player dir", box / "my logs"
    store = player / "sp"

    def launch(*args, **extra):
        env = {name: os.environ[name] for name in ("PATH", "TMPDIR") if name in os.environ} | {
            "HOME": str(box / "user home"), "QOM_GAME_DIR": str(player), "QOM_LOGS": str(logs), "APPLAUNCHER_PLAY": "1",
            "APPLAUNCHER_NO_ALERT": "1", "APPLAUNCHER_NO_DAILY": "1", "SDL_VIDEODRIVER": "dummy", "SDL_AUDIODRIVER": "dummy"}
        for log in logs.glob("*"):
            log.unlink()
        try:
            result = subprocess.run([app / "MacOS/launch", *args], env=env | extra, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=60)
            code, output = result.returncode, result.stdout
        except subprocess.TimeoutExpired as error:
            code, output = "a timeout", error.stdout or b""
        return code, output.decode(errors="replace") + "".join(log.read_text(errors="replace") for log in sorted(logs.glob("*")))

    def single(flavor, game, *args):
        return launch(*args, APPLAUNCHER_PROFILE="sp", Q1M_SP_FLAVOR=flavor, Q1M_SP_GAME=game, **foreign)

    code, output = launch(APPLAUNCHER_PROFILE="sp")
    expect(code == 1 and "(Q1M_SP_FLAVOR)" in output, "started single player without a flavor", output)
    code, output = single("classic", "id1")
    expect(code == 1 and "Quake single player has no game data yet." in output and not player.exists(), "started without data", output)

    write(box / "classic/id1/pak0.pak", pak(base))
    write(box / "classic/id1/pak1.pak", pak(registered))
    write(box / "remaster/id1/pak0.pak", pak(base | registered))
    with zipfile.ZipFile(box / "remaster/QuakeEX.kpf", "w") as kpf:
        kpf.writestr("localization/loc_english.txt", "a = b\n")
    write(box / "remaster/QuakeEX.kpf", (box / "remaster/QuakeEX.kpf").read_bytes())
    write(box / "my mod/progs.dat", progs())
    player.mkdir()
    sp = app / "Helpers/q1-sp"
    subprocess.run([sp, "import", store, "folder", "settled", box / "classic", "folder", "settled", box / "remaster"], check=True, stdout=subprocess.DEVNULL)
    subprocess.run([sp, "mod", store, "rerelease", box / "my mod", "my-mod"], check=True, stdout=subprocess.DEVNULL)

    for flavor, game in (("classic", "id1"), ("rerelease", "id1"), ("rerelease", "my-mod")):
        before = tree(player)
        code, output = single(flavor, game, "-noudp")
        expect(code == 0 and "Playing registered version" in output and "staged engine ran" in output, f"{flavor}/{game} exited with {code}", output)
        command = f"{sp.parent.parent / 'MacOS'}/../Helpers/q1-sp run {store} {flavor} {game} {app / 'MacOS/ironwail'} -fullscreen -noudp"
        expect(output.splitlines()[0].endswith(f" {command}"), f"wrong command, wanted {command}", output)
        expect([log.name for log in logs.glob("*")] == ["q1-metal-sp.log"], "wrong logs", output)
        written = {name for name in tree(player) - before if not name.startswith(("sp/home/", f"sp/profiles/{flavor}/"))}
        expect(not written, f"{flavor}/{game} wrote {sorted(written)}", output)
        expect(f"sp/profiles/{flavor}/{game}/ironwail.cfg" in tree(player), f"{flavor}/{game} saved no settings in its profile", output)
    code, output = single("classic", "hipnotic")
    expect(code == 1 and "classic/hipnotic is not imported" in output, "started a game that is not imported", output)
    print("launch: started the staged Ironwail on classic, rerelease and a mod with its own arguments, home, log and profiles")

    if qw_fixture:
        subprocess.run([qw_fixture, player / "game"], check=True, stdout=subprocess.DEVNULL)
        before = tree(store)
        code, output = launch("+quit", Q1M_OFFSCREEN="1", Q1M_SP_FLAVOR="classic", Q1M_SP_GAME="id1", Q1M_VIDEO="+set vid_fullscreen 0")
        expect(code == 0 and "q1mtl: init complete" in output and "q1mtl: shutdown complete" in output, f"ezQuake exited with {code}", output)
        expect([log.name for log in logs.glob("*")] == ["q1-metal.log"] and tree(store) == before, "ezQuake touched single player", output)
        print("launch: plain play started the staged ezQuake and left single player alone")
