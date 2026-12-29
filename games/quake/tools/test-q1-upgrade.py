from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
from time import monotonic

root = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(root / "iwmtl/tests"))
from fixture import WINDOWED_OFFLINE, assets, level, pak, progs, registered

released, staged, qw_fixture = (Path(arg).resolve() for arg in sys.argv[1:4])
full = pak(registered(root / "work/iw-metal/src/Quake/common.c"))
campaign = assets() | {"maps/start.bsp": level(), "progs.dat": progs(), "quake.rc": b"exec config.cfg\necho staged engine ran\nquit\n"}
campaign["progs/player.mdl"] = campaign["progs/triangle.mdl"]
SAVED = "fps=231", "metal_hud=1", "skip_launcher=1", "debug_logging=1"
OFFSCREEN = {"SDL_VIDEODRIVER": "dummy", "SDL_AUDIODRIVER": "dummy", "Q1M_OFFSCREEN": "1", "Q1M_VIDEO": WINDOWED_OFFLINE}


def expect(condition, message, output=""):
    if not condition:
        sys.exit(f"{output[-6000:]}\nupgrade: {message}")


def write(path, content):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(content)
    os.utime(path, (1767225600, 1767225600))


def files(folder):
    return {name: sha256(path.read_bytes()).hexdigest() for path in folder.rglob("*")
            if path.is_file() and not (name := str(path.relative_to(folder))).startswith("home/Library/")}


def copy(app, folder):
    folder.mkdir(parents=True)
    subprocess.run(["ditto", app, folder / app.name], check=True)
    return folder / app.name


def upgrade(box, source):
    old, new = copy(released, box / "old"), copy(staged, box / "new")
    home, nquake, starts = box / "user home", box / "nquake", []
    player = home / "Library/Application Support/Quakes on Mac/games/quake-metal"
    logs = home / "Library/Logs/Quakes on Mac"
    (box / "tmp").mkdir()
    subprocess.run([qw_fixture, box / "qw"], check=True, stdout=subprocess.DEVNULL)
    shareware = (box / "qw/id1/pak0.pak").read_bytes()
    listed = {"gpl/ezquake/configs/default.cfg": b"// nQuake\n", "gpl/id1/readme.txt": b"nQuake\n",
              "non-gpl/qw/autoexec.cfg": b"// nQuake start\n", "qsw106/ID1/PAK0.PAK": shareware, "qsw106/SLICNSE.TXT": b"license\n"}
    for name, content in listed.items():
        write(nquake / name, content)
    (box / "list").write_text("".join(f"{sha256(content).hexdigest()} {len(content)} {name}\n" for name, content in listed.items()))
    write(box / "retail/id1/pak0.pak", pak(campaign))
    write(box / "retail/id1/pak1.pak", full)
    write(box / "configs/config.cfg", b'bind f "+moveup"\nsensitivity "4.75"\n')

    def run(*command, stderr=subprocess.STDOUT, **extra):
        env = {"PATH": os.environ["PATH"], "HOME": str(home), "TMPDIR": str(box / "tmp")}
        return subprocess.run(command, env=env | extra, stdout=subprocess.PIPE, stderr=stderr, text=True, errors="replace", timeout=120)

    def script(app, *args, stderr=subprocess.STDOUT):
        result = run("zsh", app / "Contents/Resources/scripts/q1-metal.zsh", *args, stderr=stderr, QOM_SHARED="1", Q1M_APP=str(app), Q1M_NQUAKE_URL=str(nquake),
                     Q1M_NQUAKE_LIST=str(box / "list"), Q1M_DEPOT_DIR="", Q1M_STEAM_NATIVE=str(box / "no steam"))
        expect(result.returncode == 0, f"{source}: {' '.join(map(str, args))} exited with {result.returncode}", result.stdout + (result.stderr or ""))
        return result

    def prefs(app):
        return script(app, "pref").stdout.splitlines()

    def launch(app, *args, **extra):
        for log in logs.glob("q1-metal*.log"):
            log.unlink()
        result = run(app / "Contents/MacOS/launch", *args, APPLAUNCHER_PLAY="1", APPLAUNCHER_NO_ALERT="1", APPLAUNCHER_NO_DAILY="1", **OFFSCREEN, **extra)
        output = result.stdout + "".join(log.read_text(errors="replace") for log in sorted(logs.glob("q1-metal*.log")))
        expect(result.returncode == 0, f"{source}: {app.name} exited with {result.returncode}", output)
        return output

    def quakeworld(app):
        began = monotonic()
        output = launch(app, "+sensitivity", "+quit", Q1M_LAUNCH_ARGS="-condebug")
        starts.append(monotonic() - began)
        console = player / "game/qw/qconsole.log"
        output += console.read_text(errors="replace")
        console.unlink()
        expect("q1mtl: init complete" in output and '"4.75"' in output, f"{source}: ezQuake lost the saved settings", output)

    def single(app):
        output = launch(app, "-noudp", "-noaddons", APPLAUNCHER_PROFILE="sp", Q1M_SP_FLAVOR="classic", Q1M_SP_GAME="id1")
        expect("Playing registered version" in output and "staged engine ran" in output, f"{source}: Ironwail did not start", output)

    def status(app):
        result = script(app, "source", stderr=subprocess.PIPE)
        return {line for line in result.stdout.splitlines() if not line.startswith("pref_game=")}, result.stderr

    def upgraded(before, step):
        after, errors = status(new)
        wanted = {line for line in before[0] if not line.startswith("steam=")} | {"steam=absent"}
        expect(after == wanted, f"{source}: {step} changed {sorted(after ^ wanted)}")
        expect(not errors, f"{source}: source wrote to stderr after {step}", errors)

    def kept(before, after, step):
        changed = sorted(name for name in before if after.get(name) != before[name] and name != "prefs.conf")
        expect(not changed, f"{source}: {step} changed {changed}")

    script(old, "use", *(("free",) if source == "free" else ("folder", box / "retail")))
    script(old, "import-config", box / "configs")
    script(old, "pref", "set", *SAVED)
    quakeworld(old)
    chosen, profile = status(old), files(player)
    expect(f"source={source}" in chosen[0], f"1.0.0 did not choose {source}", "\n".join(sorted(chosen[0])))

    upgraded(chosen, "the upgrade")
    expect(prefs(new) == [*SAVED, "game=qw"], f"{source}: the upgrade did not default to QuakeWorld")
    quakeworld(new)
    kept(profile, files(player), "the upgrade")

    script(new, "sp", "import", "folder", box / "retail")
    script(new, "pref", "set", "game=classic/id1")
    single(new)
    kept(profile, files(player), "single player")
    store = files(player / "sp")

    rolled_back = status(old)
    expect(rolled_back == chosen, f"{source}: the rollback reports {sorted(rolled_back[0] ^ chosen[0])}", rolled_back[1])
    expect(prefs(old) == list(SAVED), f"{source}: the rollback lost preferences")
    script(old, "pref", "set", "fps=154")
    quakeworld(old)
    kept(profile, files(player), "the rollback")
    expect(files(player / "sp") == store, f"{source}: the rollback touched single player")

    upgraded(status(old), "the second upgrade")
    expect(prefs(new) == ["fps=154", *SAVED[1:], "game=classic/id1"], f"{source}: the second upgrade lost preferences")
    single(new)
    quakeworld(new)
    kept(profile, files(player), "the second upgrade")
    print(f"upgrade: 1.0.0 with {source} data kept its QuakeWorld files, settings and choices through 1.1.0, back, and 1.1.0 again; "
          f"ezQuake started and quit in {', '.join(f'{seconds:.1f}' for seconds in starts)} s")


before, after = (plistlib.loads((app / "Contents/Info.plist").read_bytes()) for app in (released, staged))
expect((before["CFBundleVersion"], after["CFBundleVersion"]) == ("1.0.0", "1.1.0"), "wrong versions")
for key in "CFBundleIdentifier", "CFBundleName", "SUFeedURL", "LSMinimumSystemVersion":
    expect(before[key] == after[key], f"{key} changed from {before[key]} to {after[key]}")
with tempfile.TemporaryDirectory(prefix="q1 upgrade ") as temp, ThreadPoolExecutor(2) as pool:
    for run in [pool.submit(upgrade, Path(temp).resolve() / source, source) for source in ("free", "folder")]:
        run.result()
