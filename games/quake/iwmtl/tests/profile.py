from hashlib import sha256
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile
from zipfile import ZipFile

from fixture import assets, level, pak, progs


build = Path(sys.argv[1]).resolve()
games = ("id1", "hipnotic", "arcane")
language = "localization/loc_english.txt"


def strings(count):
    return "".join(f"entry{index} = text\n" for index in range(count))


def write(path, content):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(content if isinstance(content, (bytes, bytearray)) else content.encode())


def kpf(path, count):
    path.parent.mkdir(parents=True, exist_ok=True)
    with ZipFile(path, "w") as archive:
        archive.writestr(language, strings(count))


def script(game, following):
    return f"""echo first {game}
cl_screenshotname
cl_screenshotname "../../escape"
screenshot png
writeconfig ../../escape
condump ../../escape
cl_screenshotname "{game}_shot"
screenshot png
map start
save ../../escape
save {game}_save
{following}
"""


def content(root, remaster):
    files = assets()
    files |= {
        "progs/player.mdl": files["progs/triangle.mdl"],
        "quake.rc": b"exec default.cfg\nexec config.cfg\nexec first.cfg\n",
        "maps/start.bsp": level(),
        "progs.dat": progs(),
    }
    write(root / "id1/pak0.pak", pak(files))
    write(root / "id1/first.cfg", script("id1", "game hipnotic"))
    write(root / "hipnotic/first.cfg", script("hipnotic", "game arcane"))
    if remaster:
        kpf(root / "QuakeEX.kpf", 2)


def conflicts(home):
    settings = 'cl_screenshotname "conflict"\n'
    for engine in (".ironwail", "Library/Application Support/Ironwail"):
        for flavor in ("", ".original", ".rerelease"):
            for name in ("ironwail.cfg", "config.cfg", "autoexec.cfg", "id1_save.sav"):
                write(home / engine / flavor / "id1" / name, settings)
            write(home / engine / flavor / "history.txt", "conflict\n")
    library = home / ".steam/steam"
    write(library / "config/libraryfolders.vdf",
          f'"libraryfolders" {{ "0" {{ "path" "{library}" "apps" {{ "2310" "1" }} }} }}')
    write(library / "steamapps/appmanifest_2310.acf", '"AppState" { "installdir" "Quake" }')
    write(library / "steamapps/compatdata/2310/pfx/drive_c/users/steamuser/Saved Games/Nightdive Studios/Quake"
          "/id1/ironwail.cfg", settings)
    content(library / "steamapps/common/Quake", False)
    content(library / "steamapps/common/Quake/rerelease", False)
    kpf(library / "steamapps/common/Quake/rerelease/QuakeEX.kpf", 5)


def snapshot(root):
    return {str(path.relative_to(root)): path.is_file() and sha256(path.read_bytes()).hexdigest()
            for path in root.rglob("*")}


def run(tree, exe, *args):
    env = dict(os.environ, HOME=str(tree / "home"), IW_TEST_PASSWD_HOME=str(tree / "passwd home"),
               SDL_VIDEODRIVER="dummy", SDL_AUDIODRIVER="dummy", LC_ALL="en_US.UTF-8")
    try:
        result = subprocess.run([tree / "Quake Native.app/Contents/MacOS" / exe, "-noudp", "-noaddons", *args],
                                cwd=tree / "ambient", env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, timeout=20)
    except subprocess.TimeoutExpired as error:
        sys.exit((error.stdout or b"").decode(errors="replace") + f"\n{exe} timed out")
    return result.returncode, result.stdout.decode(errors="replace")


def roots(tree, flavor):
    return ("-basedir", tree / "data" / flavor, "-basedir", tree / "mods" / flavor,
            "-profile", tree / "profiles" / flavor)


def expect(condition, message, output=""):
    if not condition:
        sys.exit(f"{output}\n{message}")


def play(tree, flavor, *args):
    before = snapshot(tree)
    code, output = run(tree, "profile-test", *roots(tree, flavor), "-condebug", *args)
    expect(code == 0, f"{flavor} exited with {code}", output)
    after = snapshot(tree)
    profile = f"profiles/{flavor}"
    changed = {name for name in before.keys() | after.keys() if before.get(name) != after.get(name)}
    outside = {name for name in changed if name != profile and not name.startswith(profile + "/")}
    expect(not outside, f"{flavor} touched {sorted(outside)}", output)
    return output, {name.removeprefix(profile + "/") for name in after if name.startswith(profile + "/")}


def switches(tree, flavor):
    output, files = play(tree, flavor)
    expected = {"history.txt", "qconsole.log", *games}
    for game in games:
        expected.update(f"{game}/{name}" for name in ("ironwail.cfg", f"{game}_save.sav", f"{game}_shot0000.png"))
        config = tree / "profiles" / flavor / game / "ironwail.cfg"
        expect(f'cl_screenshotname "{game}_shot"' in config.read_text(errors="replace"), f"wrong settings in {config}")
    expect(files == expected, f"unexpected {flavor} profile: {sorted(files ^ expected)}", output)
    expect(output.count("Relative pathnames are not allowed") == 3 and output.count("escape.txt") == 3
           and output.count("Couldn't write ../../escape.cfg") == 3 and output.count("Couldn't create ../../escape") == 3,
           "an escaping write was not rejected", output)
    loaded = [line.split()[1] for line in output.splitlines() if "strings from" in line]
    expect(loaded == (["2", "2", "1"] if flavor == "remaster" else ["1"]), f"wrong localization roots: {loaded}", output)
    expect("conflict" not in output, "read conflicting settings", output)


def reload(tree, flavor):
    for game in games[:2]:
        args = () if game == "id1" else ("-game", game)
        output, _ = play(tree, flavor, *args)
        expect(f'"{game}_shot"' in output and f"Loading game from {game}_save.sav" in output and "ERROR" not in output,
               f"{flavor} {game} did not reload its profile", output)


def reject(tree):
    data, mods, profile = (tree / name / "classic" for name in ("data", "mods", "profiles"))
    locked = tree / "locked"
    write(profile / "saved/ironwail.cfg", "")
    write(tree / "file", "")
    locked.mkdir(mode=0o555)
    alias = tree / "alias"
    alias.symlink_to(data)
    base = ("-basedir", data)
    cases = [
        ((*base, "-profile", tree / "missing"), "Directory not found"),
        ((*base, "-profile", tree / "file"), "Directory not found"),
        ((*base, "-profile", ""), "Directory not found"),
        ((*base, "-profile"), "Directory not found"),
        ((*base, "-profile", locked), "Profile is not writable"),
        (("-profile", profile), "-profile requires -basedir"),
        (("-basedir", tree / "missing", "-profile", profile), "Directory not found"),
        (("-basedir", mods, "-profile", profile), "not a valid Quake directory"),
        ((*base, "-basedir", tree / "missing", "-profile", profile), "Directory not found"),
        ((*base, "-profile", data), "overlaps profile"),
        ((*base, "-profile", data / "id1"), "overlaps profile"),
        ((*base, "-profile", alias), "overlaps profile"),
        ((*base, "-basedir", "/", "-profile", profile), "overlaps profile"),
        ((*base, "-basedir", profile.parent, "-profile", profile), "overlaps profile"),
        ((*base, "-profile", profile, "-game", "missing"), "No such game directory"),
        ((*base, "-profile", profile, "-game", "saved"), "No such game directory"),
        ((*base, "-profile", profile, "-rogue"), "No such game directory"),
    ]
    before = snapshot(tree)
    for args, message in cases:
        code, output = run(tree, "profile-test", "-dedicated", "-condebug", *args)
        expect(code == 1 and message in output, f"expected {message!r} for {args}, got {code}", output)
    code, output = run(tree, "ironwail", "-dedicated", "-condebug", *base, "-basedir", mods, "-profile", profile)
    expect(code == 1 and "registered version to use modified games" in output, "production start failed", output)
    expect(snapshot(tree) == before, "a rejected start wrote files")
    return len(cases)


with tempfile.TemporaryDirectory(dir=build) as temp:
    tree = Path(temp).resolve() / "Quake Native"
    for exe in ("ironwail", "profile-test"):
        target = tree / "Quake Native.app/Contents/MacOS" / exe
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy(build / exe, target)
    if sys.platform == "darwin":
        contents = tree / "Quake Native.app/Contents"
        (contents / "Resources").mkdir()
        shutil.copy(build / "iwmtl.metallib", contents / "Resources")
        (contents / "Info.plist").write_bytes(plistlib.dumps({"CFBundleExecutable": "ironwail", "CFBundlePackageType": "APPL"}))
    for flavor in ("classic", "remaster"):
        content(tree / "data" / flavor, flavor == "remaster")
        write(tree / "mods" / flavor / "arcane/first.cfg", script("arcane", "disconnect\ntoggleconsole\nquit"))
        write(tree / "mods" / flavor / "arcane" / language, strings(1))
        (tree / "profiles" / flavor).mkdir(parents=True)
    write(tree / "data/qw/ezquake/configs/config.cfg", "quakeworld\n")
    content(tree / "ambient", False)
    kpf(tree / "ambient/QuakeEX.kpf", 5)
    for home in ("home", "passwd home"):
        conflicts(tree / home)

    control = tree.with_name("control")
    shutil.copytree(tree, control, symlinks=True)
    _, output = run(control, "profile-test", "-basedir", control / "data/classic", "-basedir", control / "mods/classic")
    expect("Loaded 5 strings" in output and (control / "mods/escape.cfg").exists(),
           "the unmanaged control ignored its conflicts", output)

    for flavor in ("classic", "remaster"):
        switches(tree, flavor)
    print("two switches kept config, save and screenshot writes in each flavor's own profile")

    tree = tree.rename(tree.with_name("Moved é tree"))
    for flavor in ("classic", "remaster"):
        for game in games[:2]:
            again = f"cl_screenshotname\nload {game}_save\nquit\n"
            write(tree / "data" / flavor / game / "first.cfg", again)
        reload(tree, flavor)
    print("the moved tree reloaded each profile")
    print(f"rejected {reject(tree)} unsafe starts without a write")
