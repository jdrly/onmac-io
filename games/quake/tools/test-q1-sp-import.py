from hashlib import sha256
from http.server import BaseHTTPRequestHandler
import io
import json
import os
from pathlib import Path
import shutil
import signal
from struct import pack
import subprocess
import sys
import tempfile
from threading import Thread
import time
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

root = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(root / "iwmtl/tests"))
from fixture import assets, level, pak, progs
from loopback import LoopbackServer
from music import mod, mp3, umx, wav

script = Path(sys.argv[1] if len(sys.argv) > 1 else root / "scripts/q1-metal.zsh").resolve()
engines = root / "work/iw-metal/build"
mac = sys.platform == "darwin"
checks = failures = 0


def ok(name, condition, detail=""):
    global checks, failures
    checks += 1
    failures += not condition
    print(f"ok   import: {name}" if condition else f"FAIL import: {name}: {detail}", flush=True)


def equal(name, got, wanted):
    ok(name, got == wanted, f"got {got!r}, wanted {wanted!r}")


def write(path, content):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(content.encode() if isinstance(content, str) else content)


def settle(path):
    for entry in [path, *path.rglob("*")]:
        if not entry.is_symlink():
            os.utime(entry, (1767225600, 1767225600))


def snapshot(path, skip=()):
    return {str(entry.relative_to(path)): sha256(entry.read_bytes()).hexdigest() if entry.is_file() else entry.is_symlink()
            for entry in path.rglob("*") if entry.relative_to(path).parts[0] not in skip}


def crc(data, polynomial, width):
    value = 0
    for byte in data:
        value ^= byte << (width - 8)
        for _ in range(8):
            value = (value << 1 ^ (polynomial if value >> (width - 1) else 0)) & ((1 << width) - 1)
    return value


def ogg(head, pages=3):
    out = b""
    for number in range(pages):
        body = head.ljust(30, b"\0") if not number else bytes([number]) * 400
        lacing = bytes([255] * (len(body) // 255) + [len(body) % 255])
        page = pack("<4sBBqIII", b"OggS", 0, 2 if not number else 4 if number == pages - 1 else 0, number, 7, number, 0)
        page += bytes([len(lacing)]) + lacing + body
        out += page[:22] + pack("<I", crc(page, 0x04c11db7, 32)) + page[26:]
    return out


def flac(frames=3):
    info = pack(">HH", 4096, 4096) + bytes(6) + ((44100 << 44 | 15 << 36 | 4096 * frames).to_bytes(8, "big")) + bytes(16)
    out = b"fLaC\x80\0\0\x22" + info
    for number in range(frames):
        head = bytes([0xff, 0xf8, 0xc0, 0x08, number])
        frame = head + bytes([crc(head, 7, 8), 0, 1, number])
        out += frame + crc(frame, 0x8005, 16).to_bytes(2, "big")
    return out


def s3m():
    header = b"tone".ljust(28, b"\0") + pack("<BB2xHHHHHH4s", 0x1a, 16, 2, 1, 1, 0, 0x1320, 2, b"SCRM")
    header = (header + bytes([64, 6, 125, 48, 0, 0])).ljust(64, b"\0") + bytes([0]) + bytes([255]) * 31
    out = (header + bytes([0, 255]) + pack("<HH", 8, 16)).ljust(128, b"\0")
    sample = pack("<B12sBHIIIBBBBI", 1, b"tone", 0, 21, 32, 0, 32, 64, 0, 0, 1, 8363).ljust(76, b"\0") + b"SCRS"
    out = (out + sample).ljust(256, b"\0") + pack("<H", 66) + bytes(64)
    return out.ljust(336, b"\0") + bytes(range(32))


def xm():
    out = b"Extended Module: " + b"tone".ljust(20) + b"\x1a" + b"test".ljust(20) + pack("<H", 0x104)
    out += pack("<I8H", 276, 1, 0, 2, 1, 1, 1, 6, 125) + bytes(256)
    out += pack("<IBHH", 9, 0, 1, 2) + bytes([0x80, 0x80])
    out += pack("<I22sBHI", 263, b"tone", 0, 1, 40).ljust(263, b"\0")
    return out + pack("<IIIBbBBbB22s", 32, 0, 32, 64, 0, 1, 128, 0, 0, b"tone") + bytes(32)


def it():
    out = b"IMPM" + b"tone".ljust(26, b"\0") + pack("<HHHHHHHHHBBBBBBHII", 0x1004, 1, 0, 1, 1, 0x214, 0x200, 1, 0, 128, 48, 6, 125, 128, 0, 0, 0, 0)
    out = out.ljust(64, b"\0") + bytes([32] * 64 + [64] * 64) + bytes([0]) + pack("<II", 201, 281)
    out += (b"IMPS" + b"tone".ljust(13, b"\0") + pack("<BBB26sBB7I4B", 64, 1, 64, b"tone", 1, 32, 32, 0, 32, 8363, 0, 0, 290, 0, 0, 0, 0))
    return out + pack("<HH4x", 1, 1) + b"\0" + bytes(range(32))


def kpf(broken=False):
    out = io.BytesIO()
    with ZipFile(out, "w", ZIP_DEFLATED) as archive:
        archive.writestr(ZipInfo("localization/loc_english.txt"), "a = b\nc = d\n", ZIP_DEFLATED)
        archive.writestr(ZipInfo("filler.bin"), bytes(200000) + b"end", ZIP_DEFLATED)
        archive.writestr(ZipInfo("stored.bin"), b"stored text")
    data = bytearray(out.getvalue())
    if broken:
        data[data.index(b"stored text")] ^= 1
    return bytes(data)


def ape(header):
    items = pack("<II", 4, 0) + b"Title\0tone"
    tag = b"APETAGEX" + pack("<IIII8x", 2000, len(items) + 32, 1, 1 << 31 if header else 0)
    return (tag[:20] + pack("<I", 0xa0000000) + tag[24:] if header else b"") + items + tag


def musicmatch(header):
    version, image = b"18273645\0\0".ljust(30, b"\0").ljust(256), pack("<II", 0, 40) + bytes(40)
    tag = image + bytes(4) + version + bytes(7936) + pack("<IIIII", 257, 261, 305, 309, 565)
    return (version if header else b"") + tag + b"Brava Software Inc.".ljust(32) + b"3.00".ljust(16)


def tagged():
    song, title = mp3(30), b"TAG".ljust(128, b" ")
    lyrics = b"LYRICSBEGININD0000200LYR00010[00:01]one"
    first, second = b"LYRICSBEGIN[00:01]oneLYRICSEND", lyrics + b"%06dLYRICS200" % len(lyrics)
    return {"ID3v2 and ID3v1": b"ID3\3\0\0\0\0\0\4text" + bytes(9) + song + title, "leading APE": ape(True) + song,
            "APE": song + ape(True), "APE without a header": song + ape(False), "APE and ID3v1": song + ape(False) + title,
            "Lyrics3v1": song + first + title, "Lyrics3v2": song + second + title, "Lyrics3v2 and APE": song + second + ape(False) + title,
            "MusicMatch": song + musicmatch(False), "MusicMatch with a header": song + musicmatch(True) + title}


vorbis, opus = ogg(b"\1vorbis"), ogg(b"OpusHead\1")
codecs = {"ogg": vorbis, "opus": opus, "mp3": mp3(30), "flac": flac(), "wav": wav(700), "it": it(), "s3m": s3m(), "xm": xm(),
          "mod": mod(), "umx": umx(b"MOD", mod())}
base = assets() | {"maps/start.bsp": level(), "progs.dat": progs(), "quake.rc": b"\n"}
base["progs/player.mdl"] = base["progs/triangle.mdl"]
registered = {"maps/e2m1.bsp": level(), "gfx/pop.lmp": bytes(256)}
expansions = ("hipnotic", "rogue", "dopa", "mg1", "mg3")


def expansion(name, size=2000):
    return pak({"maps/any.bsp": level(), f"{name}.txt": name.encode() * size})


def remaster(tree, games=expansions):
    write(tree / "id1/pak0.pak", pak(base | registered))
    write(tree / "QuakeEX.kpf", kpf())
    for number, (kind, content) in enumerate(codecs.items(), 2):
        write(tree / f"id1/music/track{number:02}.{kind}", content)
    for name in games:
        write(tree / name / "pak0.pak", expansion(name))
        write(tree / name / "music/Track02.OGG", vorbis)
    write(tree / "localization/loc_english.txt", "root = text\n")
    if "mg3" in games:
        write(tree / "mg3/Localization/LOC_French.txt", "game = text\n")
    settle(tree)


def classic(tree):
    write(tree / "Id1/PAK0.PAK", pak(base))
    write(tree / "Id1/PAK1.PAK", pak(registered))
    for name in ("hipnotic", "rogue"):
        write(tree / name / "pak0.pak", expansion(name))
    settle(tree)


def depot(tree):
    classic(tree)
    remaster(tree / "rerelease")
    for name in ("PartyWin.dll", "quake_x64_steam.exe", "ctf/pak0.pak", "id1/config.cfg", "id1/s0.sav", "id1/music/readme.txt",
                 "id1/music/track2.ogg", "localization/notes.txt", "mg1/steam_api64.dll"):
        write(tree / "rerelease" / name, "never import this\n")
    settle(tree)


class Player:
    def __init__(self, name):
        self.dir = box / name
        self.store = self.dir / "sp"
        for path in ("game/id1/pak0.pak", "game/id1/without-pak1/gpl_maps.pk3", "game/id1/gpl_maps.pk3", "game/ezquake/configs/config.cfg",
                     "data/pak1.pak", "prefs.conf", "source.conf", "source", "home/.ezquake/history", "state/imported_from"):
            write(self.dir / path, f"quakeworld {path}\n")
        self.quakeworld = snapshot(self.dir)

    def env(self, **extra):
        keep = {name: os.environ[name] for name in ("LANG", "TMPDIR") if name in os.environ}
        return keep | {"PATH": f"{box / 'no tools'}:{os.environ['PATH']}", "HOME": str(box / "user home"), "QL_WORK": str(box / "work dir"),
                       "QOM_GAME_DIR": str(self.dir), "Q1M_EXTRA_BOTTLES": "", "SDL_VIDEODRIVER": "dummy", "SDL_AUDIODRIVER": "dummy"} | extra

    def sp(self, *args, stdin=None, **env):
        result = subprocess.run([script, "sp", *args], env=self.env(**env), input=stdin, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                timeout=120)
        return result.returncode, result.stdout.decode(errors="replace")

    def fault(self, *args, **env):
        result = subprocess.run([fault, args[0], self.store, *args[1:]], env=self.env(**env), stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, timeout=120)
        return result.returncode, result.stdout.decode(errors="replace")

    def status(self):
        return dict(line.split("=", 1) for line in self.sp("status")[1].splitlines())

    def data(self):
        generations = [entry for entry in (self.store / "data").glob("*") if entry.name.isdigit()]
        return generations[0] if len(generations) == 1 else None

    def clean(self, name):
        leftovers = [str(entry) for entry in (self.store / "data/.new", self.store / "mods/.new") if entry.exists()]
        equal(f"{name}: nothing staged is left behind", leftovers, [])
        equal(f"{name}: QuakeWorld data, kept pak1, Free maps and preferences are unchanged", snapshot(self.dir, ("sp",)), self.quakeworld)


def contents(player):
    return {name: digest for name, digest in snapshot(player.data()).items() if digest and not name.endswith(".manifest")}


def refused(name, result, message):
    ok(name, result[0] == 1 and message in result[1], result)


all_classic = ",".join(f"classic/{name}" for name in ("id1", "hipnotic", "rogue"))
all_remaster = ",".join(f"rerelease/{name}" for name in ("id1", *expansions))


def test_import():
    player = Player("importing player")
    moved = box / "Steam moved é/depot_2311"
    depot(box / "Steam/depot_2311")
    (box / "Steam").rename(moved.parent)
    before = snapshot(moved)
    code, output = player.sp("import", "depot", Q1M_DEPOT_DIR=str(moved))
    equal("a moved Steam depot imports", code, 0)
    lines = dict(line.split("=", 1) for line in output.splitlines())
    done, total = lines["progress"].split("/")
    equal("progress ends at the total", done, total)
    equal("the import reports what it installed", (lines["sp_installed"], lines["sp_problem"]), (f"{all_classic},{all_remaster}", ""))
    equal("the source is unchanged", snapshot(moved), before)
    wanted = {"classic/id1/pak0.pak": "Id1/PAK0.PAK", "classic/id1/pak1.pak": "Id1/PAK1.PAK"}
    wanted |= {f"classic/{name}/pak0.pak": f"{name}/pak0.pak" for name in ("hipnotic", "rogue")}
    wanted |= {f"rerelease/{name}/pak0.pak": f"rerelease/{name}/pak0.pak" for name in ("id1", *expansions)}
    wanted |= {f"rerelease/{name}/music/track02.ogg": f"rerelease/{name}/music/Track02.OGG" for name in expansions}
    wanted |= {f"rerelease/id1/music/track{number:02}.{kind}": f"rerelease/id1/music/track{number:02}.{kind}"
               for number, kind in enumerate(codecs, 2)}
    wanted |= {"rerelease/QuakeEX.kpf": "rerelease/QuakeEX.kpf",
               "rerelease/localization/loc_english.txt": "rerelease/localization/loc_english.txt",
               "rerelease/mg3/localization/loc_french.txt": "rerelease/mg3/Localization/LOC_French.txt"}
    equal("only allowlisted files are staged, byte for byte", contents(player), {name: before[source] for name, source in wanted.items()})
    manifest = (player.data() / "classic/.manifest").read_text().splitlines()
    equal("each flavor has a manifest", manifest[0:1] + sorted(manifest[1:]), ["sp_manifest=1"] + sorted(
        f"{(moved / source).stat().st_size} {name.removeprefix('classic/')}" for name, source in wanted.items() if name.startswith("classic/")))
    shutil.rmtree(moved.parent)
    status = player.status()
    equal("everything stays installed after the source is gone",
          (status["sp_installed"], status["sp_available"], status["sp_classic_ready"], status["sp_problem"]),
          (f"{all_classic},{all_remaster}", "", "0", ""))
    player.clean("depot import")

    folder = box / "chosen folder"
    remaster(folder / "rerelease", ("mg1",))
    write(folder / "rerelease/hipnotic/pak0.pak", "not a pack file")
    settle(folder)
    old = contents(player)
    code, output = player.sp("import", "folder", folder / "rerelease/id1")
    ok("a partial folder imports and names what is broken", code == 0 and "rerelease/hipnotic/pak0.pak:bad-header" in output, output)
    equal("a refresh keeps games the new source does not have", contents(player), old)
    equal("and they are still installed", player.status()["sp_installed"], f"{all_classic},{all_remaster}")

    only = box / "only an expansion"
    write(only / "rerelease/rogue/pak0.pak", expansion("rogue", 1000))
    settle(only)
    code, output = player.sp("import", "folder", only)
    ok("an expansion alone refreshes an installed base", code == 0 and
       (player.data() / "rerelease/rogue/pak0.pak").read_bytes() == expansion("rogue", 1000), output)
    ok("a replaced game takes nothing from the old one", not (player.data() / "rerelease/rogue/music").exists())
    fresh = Player("fresh player")
    refused("an expansion alone is not enough for the first import", fresh.sp("import", "folder", only), "no complete game data")
    equal("a refused first import installs nothing", fresh.status()["sp_installed"], "")
    (player.data() / "rerelease/mg1/pak0.pak").unlink()
    status = player.status()
    equal("a file missing from the generation is reported",
          (status["sp_installed"], status["sp_problem"]),
          (f"{all_classic},{all_remaster}".replace("rerelease/mg1,", ""), "installed/rerelease/mg1/pak0.pak:missing"))
    data = player.data() / "rerelease"
    for name in ("QuakeEX.kpf", "id1/pak0.pak"):
        content = (data / name).read_bytes()
        (data / name).unlink()
        status = player.status()
        ok(f"without {name} no rerelease game is installed", status["sp_installed"] == all_classic and
           f"installed/rerelease/{name}:missing" in status["sp_problem"], status)
        write(data / name, content)
    manifest = (data / ".manifest").read_bytes()
    for name, broken in (("a line without a size", manifest + b"id1/pak9.pak\n"), ("a path that leaves", manifest + b"1 ../x\n"),
                         ("a cut last line", manifest[:-1])):
        write(data / ".manifest", broken)
        equal(f"a manifest with {name} is not trusted", player.status()["sp_installed"], all_classic)
    write(data / ".manifest", manifest)
    (data / "QuakeEX.kpf").unlink()
    repair = box / "only a base"
    remaster(repair / "rerelease", ())
    equal("a new base repairs a broken one and keeps its games",
          (player.sp("import", "folder", repair)[0], player.status()["sp_installed"]),
          (0, f"{all_classic},{all_remaster}".replace("rerelease/mg1,", "")))
    player.clean("folder import")
    steam = box / "user home/Library/Application Support/Steam/steamapps/common/Quake"
    classic(steam)
    code, output = fresh.sp("import", "steam")
    equal("an installed Steam copy imports", (code, fresh.status()["sp_installed"]), (0, all_classic))
    shutil.rmtree(steam)
    refused("a missing Steam copy is refused", fresh.sp("import", "steam"), "no complete game data")
    equal("and the import stays", fresh.status()["sp_installed"], all_classic)


def test_content():
    player = Player("codec player")
    good = box / "good music"
    remaster(good, ())
    equal("every codec is accepted", player.sp("import", "folder", good)[1].splitlines()[-1], "sp_problem=")
    for kind, content in codecs.items():
        number = list(codecs).index(kind) + 2
        flipped = bytearray(content)
        flipped[-6] ^= 0x10
        broken = {"cut": umx(b"MOD", mod()[:-1]) if kind == "umx" else content[:-1], "half": content[:len(content) // 2 - 1], "empty": b""}
        if kind in ("ogg", "opus", "flac"):
            broken["damaged"] = bytes(flipped)
        for how, damaged in broken.items():
            tree = box / "bad music"
            shutil.rmtree(tree, ignore_errors=True)
            shutil.copytree(good, tree)
            write(tree / f"id1/music/track{number:02}.{kind}", damaged)
            settle(tree)
            code, output = player.sp("import", "folder", tree)
            track = f"id1/music/track{number:02}.{kind}"
            ok(f"{how} {kind} is left out and reported", code == 0 and f"sp_problem=rerelease/{track}:" in output
               and not (player.data() / "rerelease" / track).exists(), output)
    tree = box / "tagged music"
    remaster(tree, ())
    shutil.rmtree(tree / "id1/music")
    for number, content in enumerate(tagged().values(), 2):
        write(tree / f"id1/music/track{number:02}.mp3", content)
    write(tree / "id1/music/track20.mp3", mp3(30)[:-1] + tagged()["APE"][len(mp3(30)):])
    write(tree / "id1/music/track21.mp3", mp3(30) + ape(False)[:-32].ljust(200) + ape(False)[-32:-20] + pack("<I", 1 << 30) + ape(False)[-16:])
    write(tree / "id1/music/track22.wav", b"RIFF" + pack("<I", 4084) + b"WAVEJUNK" + pack("<I", 4068) + bytes(4068) + b"fmt " + bytes(4))
    dense = bytearray(it())
    dense[36:38] = pack("<H", 200)
    sample = bytearray(dense[201:281])
    sample[18], sample[48:52], sample[72:76] = 9, pack("<I", 0x8000 * 300), pack("<I", 1100)
    write(tree / "id1/music/track23.it", bytes(dense[:193]) + pack("<201I", *[1000] * 200, 0) + bytes(3) + bytes(sample) + bytes(2000))
    settle(tree)
    code, output = player.sp("import", "folder", tree)
    kept = sorted(entry.name for entry in (player.data() / "rerelease/id1/music").glob("*"))
    equal("every MP3 tag Ironwail skips is accepted", (code, kept), (0, [f"track{number:02}.mp3" for number in range(2, 2 + len(tagged()))]))
    for track in ("track20.mp3:truncated", "track21.mp3:truncated", "track22.wav:bad-header", "track23.it:truncated"):
        ok(f"{track} is reported", f"id1/music/{track}" in output, output)
    tree = box / "bad codec"
    remaster(tree, ())
    write(tree / "id1/music/track02.ogg", opus)
    write(tree / "id1/music/track12.umx", umx(b"IT", it()))
    settle(tree)
    ok("Opus inside .ogg is left out, IT inside .umx is kept", "sp_problem=rerelease/id1/music/track02.ogg:bad-header\n"
       in player.sp("import", "folder", tree)[1])
    before = snapshot(player.store / "data")
    write(tree / "QuakeEX.kpf", kpf(broken=True))
    settle(tree)
    refused("a KPF with a damaged entry is refused", player.sp("import", "folder", tree), "QuakeEX.kpf is damaged")
    equal("and the previous generation stays", snapshot(player.store / "data"), before)
    write(tree / "QuakeEX.kpf", kpf())
    write(tree / "id1/pak1.pak", pak(base)[:-1])
    settle(tree)
    refused("a base with a truncated pack is refused", player.sp("import", "folder", tree), "no complete game data")
    linked = box / "linked"
    remaster(linked, ("mg1",))
    write(box / "elsewhere/pak0.pak", expansion("mg3"))
    (linked / "mg3").symlink_to(box / "elsewhere")
    (linked / "id1/music/track02.ogg").unlink()
    (linked / "id1/music/track02.ogg").symlink_to(good / "id1/music/track02.ogg")
    settle(linked)
    other = Player("linked player")
    equal("symbolic links are never imported", (other.sp("import", "folder", linked)[0], other.status()["sp_installed"],
          (other.data() / "rerelease/id1/music/track02.ogg").exists()), (0, "rerelease/id1,rerelease/mg1", False))
    refused("an installed generation is not a source", player.sp("import", "folder", player.data()), "inside the import folder")
    deep = player.data()
    start = os.getcwd()
    levels = (os.pathconf(deep, "PC_PATH_MAX") - len(os.fsencode(deep))) // 4
    os.chdir(deep)
    for _ in range(levels):
        os.mkdir("d")
        os.chdir("d")
    shutil.copytree(good, ".", dirs_exist_ok=True)
    os.chdir(start)
    refused("a source too deep to place is refused", player.sp("import", "folder", str(deep) + "/d" * levels), "inside the import folder")
    shutil.rmtree(deep / "d")
    trap = Player("trapped player")
    trap.store.mkdir()
    (box / "outside").mkdir()
    (trap.store / "data").symlink_to(box / "outside")
    refused("a linked store folder is refused", trap.sp("import", "folder", good), "not a real folder")
    equal("and nothing is written through the link", list((box / "outside").iterdir()), [])
    other.clean("content checks")


def test_faults():
    player = Player("interrupted player")
    source = box / "fault source"
    remaster(source, ("mg1",))
    first = ("import", "folder", "settled", source)
    equal("the fault build imports", player.fault(*first)[0], 0)
    write(player.store / "profiles/rerelease/id1/save.sav", "saved game\n")
    before = snapshot(player.store, ("lock",))

    def survives(name):
        equal(f"{name}: the previous generation, saves and mods stay", snapshot(player.store, ("lock",)), before)
        player.clean(name)

    for name, number in (("INT", signal.SIGINT), ("TERM", signal.SIGTERM), ("HUP", signal.SIGHUP)):
        code, output = player.fault(*first, FAULT_AT="3", FAULT_RUN=f"kill -{name} $PPID")
        equal(f"SIG{name} cancels the import", code, 128 + number)
        survives(f"SIG{name}")
    refused("a full disk stops the import", player.fault(*first, FAULT_DISK="9000"), "No space left on device")
    survives("full disk")
    changes = {"written": f"printf x >>'{source}/id1/pak0.pak'",
               "replaced": f"cp '{source}/mg1/pak0.pak' '{source}/x' && mv '{source}/x' '{source}/mg1/pak0.pak'",
               "touched after its copy": f"touch '{source}/QuakeEX.kpf'",
               "removed": f"rm -r '{source}/mg1'"}
    for name, command in changes.items():
        shutil.rmtree(source)
        remaster(source, ("mg1",))
        refused(f"a source file {name} during the copy is refused", player.fault(*first, FAULT_AT="3", FAULT_RUN=command),
                "changed during the import")
        survives(f"source {name}")
    shutil.rmtree(source)
    remaster(source, ("mg1",))
    old = contents(player)
    equal("a plain copy imports the same files", (player.fault(*first, FAULT_COPY="1")[0], contents(player)), (0, old))
    before = snapshot(player.store, ("lock",))

    for name, env in (("mid-copy", {"FAULT_AT": "3", "FAULT_RUN": "kill -KILL $PPID"}), ("before activation", {"FAULT_RENAME": "before"})):
        equal(f"killed {name}", player.fault(*first, **env)[0], -signal.SIGKILL)
        equal(f"killed {name}: the staged files are not a generation", player.status()["sp_installed"], "rerelease/id1,rerelease/mg1")
        equal(f"killed {name}: the previous generation stays", snapshot(player.store / "data", (".new",)),
              {entry.removeprefix("data/"): digest for entry, digest in before.items() if entry.startswith("data/")})
    equal("killed after activation", player.fault(*first, FAULT_RENAME="after")[0], -signal.SIGKILL)
    equal("killed after activation: the new generation is active", player.status()["sp_installed"], "rerelease/id1,rerelease/mg1")
    code, output = player.sp("import", "folder", source)
    ok("the next import recovers and leaves one generation", code == 0 and player.data() is not None, output)
    player.clean("recovery")

    peers = box / "peers"
    peers.mkdir()
    command = f"'{script}' sp import folder '{source}' >'{peers}/import' 2>&1; '{script}' sp run rerelease id1 /bin/echo >'{peers}/run' 2>&1; " \
              f"'{script}' sp mod rerelease '{source}/mg1' other >'{peers}/mod' 2>&1; '{script}' sp status >'{peers}/status'"
    equal("an import finishes while others try to start", player.fault(*first, FAULT_AT="3", FAULT_RUN=command)[0], 0)
    ok("another import, a launch and a mod import are refused meanwhile",
       all("an import is running" in (peers / name).read_text() for name in ("import", "run", "mod")),
       [(peers / name).read_text() for name in ("import", "run", "mod")])
    status = dict(line.split("=", 1) for line in (peers / "status").read_text().splitlines())
    ok("status shows the running import and the installed games", status["sp_busy"] == "import" and
       0 < int(status["sp_import_total"]) and status["sp_installed"] == "rerelease/id1,rerelease/mg1", status)
    equal("status is idle afterwards", (player.status()["sp_busy"], player.status()["sp_import_total"]), ("", "0"))

    process = subprocess.Popen([script, "sp", "import", "folder", source], env=player.env(), stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    process.stdout.close()
    equal("a closed progress pipe does not stop the import", process.wait(60), 0)


def test_play():
    player = Player("playing player")
    source = box / "play source"
    remaster(source, ("mg1",))
    refused("nothing runs before an import", player.sp("run", "rerelease", "id1", "/bin/echo"), "nothing is imported")
    player.sp("import", "folder", source)
    engine = box / "engine"
    write(engine, f"#!/bin/sh\nprintf '%s\\n' \"$@\" >'{box}/argv'\nwhile [ ! -e '{box}/stop' ]; do sleep 0.05; done\n")
    engine.chmod(0o755)
    game = subprocess.Popen([script, "sp", "run", "rerelease", "mg1", engine, "+echo", "a b"], env=player.env())
    while not (box / "argv").exists() or not (box / "argv").read_text().endswith("a b\n"):
        time.sleep(0.05)
    store = player.store.resolve()
    equal("the engine gets the generation, mods and profile", (box / "argv").read_text().splitlines(),
          ["-basedir", f"{store}/data/1/rerelease", "-basedir", f"{store}/mods/rerelease", "-profile", f"{store}/profiles/rerelease",
           "-game", "mg1", "+echo", "a b"])
    equal("status shows the running game", player.status()["sp_busy"], "play")
    before = snapshot(player.store)
    refused("an import waits for the game", player.sp("import", "folder", source), "Quake is running")
    refused("a mod import waits for the game", player.sp("mod", "rerelease", source / "mg1", "other"), "Quake is running")
    equal("a second game starts beside the first", player.sp("run", "rerelease", "id1", "/bin/echo")[0], 0)
    equal("nothing changed while the game ran", snapshot(player.store), before)
    write(box / "stop", "")
    game.wait(20)
    equal("the import works after the game ends", player.sp("import", "folder", source)[0], 0)
    refused("a missing campaign does not start", player.sp("run", "rerelease", "mg3", "/bin/echo"), "is not imported")
    refused("a missing flavor does not start", player.sp("run", "classic", "id1", "/bin/echo"), "is not imported")
    refused("a path is not a game", player.sp("run", "rerelease", "../profiles", "/bin/echo"), "is not imported")
    player.clean("launches")


def test_mods():
    player = Player("modding player")
    source = box / "mod source"
    remaster(source, ())
    player.sp("import", "folder", source)
    custom = box / "My mod"
    files = {"PAK0.PAK": pak({"maps/packed.bsp": level()}), "maps/arena.bsp": level(), "progs.dat": progs(), "progs/thing.mdl": b"IDPO",
             "textures/wall.tga": b"image", "sound/misc/hit.wav": wav(700), "music/track02.flac": flac(), "readme é.txt": b"MZ is no program here" * 9}
    for name, content in files.items():
        write(custom / name, content)
    write(custom / ".DS_Store", "hidden")
    settle(custom)
    refused("a mod folder with a space needs a name", player.sp("mod", "rerelease", custom), "needs another name")
    code, output = player.sp("mod", "rerelease", custom, "arena")
    ok("a local mod imports", code == 0 and output.endswith("sp_mod=rerelease/arena\n"), output)
    staged = player.store / "mods/rerelease/arena"
    equal("the mod keeps its files and folders", {name: digest for name, digest in snapshot(staged).items() if digest and name != ".manifest"},
          {name.replace("PAK0.PAK", "pak0.pak"): sha256(content).hexdigest() for name, content in files.items()})
    write(player.store / "mods/rerelease/fetched/pak0.pak", expansion("fetched"))
    write(player.store / "mods/rerelease/partial/pak0.0001.tmp", "half")
    write(player.store / "mods/rerelease/broken/pak0.pak", "nothing")
    (player.store / "mods/rerelease/link").symlink_to(custom)
    write(player.store / "mods/rerelease/bad name/pak0.pak", expansion("bad"))
    status = player.status()
    equal("local and downloaded mods are discovered", status["sp_rerelease_mods"], "arena:local,fetched:downloaded")
    equal("broken and unsafe mods are reported", sorted(status["sp_problem"].split(",")),
          ["mods/rerelease/broken:truncated", "mods/rerelease/link:unsafe", "mods/rerelease:unsafe"])
    for name in ("broken", "partial", "bad name"):
        shutil.rmtree(player.store / "mods/rerelease" / name)
    (player.store / "mods/rerelease/link").unlink()
    write(player.store / "profiles/rerelease/arena/quick.sav", "saved game\n")
    before = snapshot(player.store, ("lock", "data"))
    equal("the base refreshes", player.sp("import", "folder", source)[0], 0)
    equal("saves, local and downloaded mods survive the refresh", snapshot(player.store, ("lock", "data")), before)
    equal("a mod starts by name", player.sp("run", "rerelease", "fetched", "/bin/echo")[1].split()[-2:], ["-game", "fetched"])

    refused("a downloaded add-on is never replaced", player.sp("mod", "rerelease", custom, "fetched"), "used by a downloaded add-on")
    refused("a name that differs only in case is refused", player.sp("mod", "rerelease", custom, "Arena"), "already imported as arena")
    for name in ("mg1", "ID1", "../up", "a..b", "a..", "a/b", ".hidden", "-game", "x" * 64, "new\nline"):
        refused(f"{name[:9]!r} is not a mod name", player.sp("mod", "rerelease", custom, name), "needs another name")
    refused("the import folder is not a mod", player.sp("mod", "rerelease", player.store / "mods/rerelease/arena", "copy"), "inside the import folder")
    refused("a parent of the import folder is not a mod", player.sp("mod", "rerelease", player.dir, "copy"), "contains the import folder")

    def link(path):
        path.symlink_to(custom / "progs.dat")

    pe = b"MZ".ljust(60, b"\0") + pack("<I", 64) + b"PE\0\0"
    bad = {"run.exe": (b"x", "program or library"), "sub/Tool.DLL": (b"x", "program or library"), "a.dylib": (b"x", "program or library"),
           "lib.so": (b"x", "program or library"), "lib.so.1": (b"x", "program or library"), "elf": (b"\x7fELF" + bytes(60), "is unsafe"),
           "thin.dat": (b"\xcf\xfa\xed\xfe" + bytes(60), "is unsafe"), "fat.dat": (b"\xca\xfe\xba\xbe" + bytes(60), "is unsafe"),
           "renamed.txt": (pe, "is unsafe"), "pak1.pak": (b"PACK", "is truncated"), "maps/new.bsp.part": (b"x", "still being written"),
           "back\\slash": (b"x", "backslash"), "new\nline": (b"x", "control characters"), "maps/link": (link, "symbolic link"),
           "pipe": (os.mkfifo, "not a regular file")}
    before = snapshot(player.store, ("lock",))
    for name, (content, message) in bad.items():
        tree = box / "bad mod"
        shutil.rmtree(tree, ignore_errors=True)
        shutil.copytree(custom, tree)
        content(tree / name) if callable(content) else write(tree / name, content)
        refused(f"a mod with {name!r} is refused", player.sp("mod", "rerelease", tree, "arena"), message)
    equal("a refused mod leaves no old progress behind", (player.store / "lock").read_bytes(), b"")
    write(box / "documents/readme.txt", "no game\n")
    refused("a folder Quake cannot load is refused", player.sp("mod", "rerelease", box / "documents"), "nothing Quake can load")
    equal("refused mods change nothing", snapshot(player.store, ("lock",)), before)
    write(custom / "PROGS.dat", "x")
    if len([entry for entry in custom.iterdir() if entry.name.lower() == "progs.dat"]) == 2:
        refused("names that differ only in case are refused", player.sp("mod", "rerelease", custom, "arena"), "differ only in case")
        (custom / "PROGS.dat").unlink()
    write(custom / "progs.dat", progs())
    (custom / "maps/arena.bsp").unlink()
    refused("a full disk keeps the old mod", player.fault("mod", "rerelease", custom, "arena", FAULT_DISK="300"), "No space left on device")
    equal("the old mod is still whole", snapshot(player.store, ("lock",)), before)
    equal("the same name replaces a local mod", (player.sp("mod", "rerelease", custom, "arena")[0], (staged / "maps").exists()), (0, False))
    write(box / "dopa/pak0.pak", expansion("dopa"))
    helper = {"cwd": box, "env": player.env(), "stdout": subprocess.DEVNULL}
    equal("the helper takes folders relative to where it starts",
          [subprocess.run([fault, *args], **helper).returncode for args in (("mod", player.store, "classic", "dopa", "near"),
           ("import", player.store, "folder", "settled", source.name))], [0, 0])
    shutil.rmtree(player.store / "mods/classic/near")
    equal("a classic player can add a remaster campaign as a mod", player.sp("mod", "classic", box / "dopa")[0], 0)
    equal("mods stay in their own flavor", player.status()["sp_classic_mods"], "dopa:local")
    player.clean("mods")


def test_volume():
    source = box / "volume source"
    remaster(source, ("mg1",))
    write(source / "mg1/pak0.pak", expansion("mg1", 14000000))
    settle(source)
    image, mount = box / "small.dmg", box / "small volume"
    mount.mkdir()
    subprocess.run(["hdiutil", "create", "-quiet", "-size", "32m", "-fs", "APFS", "-volname", "q1spsmall", image], check=True)
    subprocess.run(["hdiutil", "attach", "-quiet", "-nobrowse", "-mountpoint", mount, image], check=True)
    try:
        player = Player("small volume/player")
        small = box / "small source"
        remaster(small, ("mg1",))
        equal("another volume gets a plain copy", player.sp("import", "folder", small)[0], 0)
        before = snapshot(player.store, ("lock",))
        refused("a volume without room refuses the import", player.sp("import", "folder", source), "No space left on device")
        equal("and keeps the previous generation", snapshot(player.store, ("lock",)), before)
        player.clean("small volume")
    finally:
        subprocess.run(["hdiutil", "detach", "-quiet", "-force", mount], check=False)
    locked = Player("locked player")
    small = box / "small source"
    subprocess.run(["chflags", "-R", "uchg", small], check=True)
    try:
        equal("files locked in Finder import", locked.sp("import", "folder", small)[0], 0)
        equal("and can be refreshed", locked.sp("import", "folder", small)[0], 0)
    finally:
        subprocess.run(["chflags", "-R", "nouchg", small], check=True)


class Server(BaseHTTPRequestHandler):
    addon = pak({"addon.cfg": b"echo add-on content\n", "maps/any.bsp": level()})

    def do_GET(self):
        listing = {"addons": [{"gamedir": "good", "download": "good.pak", "name": "good", "size": len(self.addon)}]}
        content = json.dumps(listing).encode() if self.path.endswith("content.json") else self.addon
        self.send_response(200)
        self.send_header("Content-Length", str(len(content)))
        self.end_headers()
        self.wfile.write(content)

    def log_message(self, *args):
        pass


def test_engine():
    missing = [name for name in ("audio-test", "addons-test", "encode-test", "profile-test") if not os.access(engines / name, os.X_OK)]
    if missing and not os.environ.get("CI"):
        print(f"skip import: no Ironwail test clients ({', '.join(missing)}): run scripts/iw-metal.zsh build")
        return
    ok("the Ironwail test clients are built", not missing, missing)
    if missing:
        return
    player = Player("engine player")
    source = box / "engine depot"

    def encode(kind, hz):
        subprocess.run([engines / "encode-test", kind, str(hz), box / "tone"], check=True)
        return (box / "tone").read_bytes()

    tones = {"ogg": 900, "opus": 1800, "flac": 1500}
    tracks = {kind: (hz, encode(kind, hz)) for kind, hz in tones.items()}
    tracks |= {"wav": (700, wav(700)), "mp3": (30.5 * 44100 / 1152, mp3(30))}
    tracks |= {kind: (3546895 / 428 / 16, content) for kind, content in (("mod", mod()), ("umx", umx(b"MOD", mod())))}
    tracks = [(kind, *track) for kind, track in tracks.items()] + [("mp3", 30.5 * 44100 / 1152, content) for content in tagged().values()]
    tree = source / "rerelease"
    remaster(tree, ("mg1",))
    write(tree / "id1/pak0.pak", pak(base | registered | {"quake.rc": b"exec default.cfg\nexec config.cfg\nexec first.cfg\n",
                                                        "sound/quakeworld.wav": wav(700)}))
    shutil.rmtree(tree / "id1/music")
    for number, (kind, _, content) in enumerate(tracks, 2):
        write(tree / f"id1/music/track{number:02}.{kind}", content)
    shutil.rmtree(tree / "mg1/music")
    write(tree / "mg1/music/track02.wav", wav(1100))
    settle(source)
    moved = box / "engine depot moved"
    source.rename(moved)
    code, output = player.sp("import", "depot", moved)
    ok("tracks from real encoders import", code == 0 and output.endswith("sp_problem=\n"), output)
    shutil.rmtree(moved)

    steps = [">bgmvolume 1"]
    for number, (_, hz, _) in enumerate(tracks, 2):
        steps += [f"track {number}", f"hear {hz}", ">music_stop", "idle"]
    steps += [">game mg1", "idle", "track 2", "hear 1100", "track 3", f"hear {tones['opus']}", ">music_stop", "idle"]
    code, output = player.sp("run", "rerelease", "id1", engines / "audio-test", "-noaddons", "-noudp", stdin="\n".join(steps).encode())
    ok("the engine plays every imported codec without the source", code == 0 and "every audio step passed" in output, output[-3000:])
    ok("the engine reads the imported localization", "strings from" in output, output[-3000:])

    server = LoopbackServer(("127.0.0.1", 0), Server)
    Thread(target=server.serve_forever, daemon=True).start()
    code, output = player.sp("run", "rerelease", "id1", engines / "addons-test", "-noudp", "-addons", f"http://127.0.0.1:{server.server_port}",
                             stdin=b"install good\nlist\n")
    server.shutdown()
    ok("the engine downloads an add-on into the store", code == 0 and "clean exit" in output, output[-3000:])
    arena = box / "arena"
    write(arena / "first.cfg", "echo mod config\nmap arena\nmusic hum\nsave arena_save\ndisconnect\ntoggleconsole\nquit\n")
    write(arena / "maps/arena.bsp", level())
    write(arena / "progs.dat", progs())
    write(arena / "textures/wall.tga", b"image")
    write(arena / "music/hum.wav", wav(700))
    equal("a local mod joins it", (player.sp("mod", "rerelease", arena)[0], player.status()["sp_rerelease_mods"]),
          (0, "arena:local,good:downloaded"))
    code, output = player.sp("run", "rerelease", "arena", engines / "profile-test", "-noudp", "-noaddons", IW_TEST_PASSWD_HOME=str(box))
    save = player.store / "profiles/rerelease/arena/arena_save.sav"
    ok("the local mod mounts its config, map, progs and music and saves into its profile",
       code == 0 and "mod config" in output and save.exists() and "Couldn't handle music" not in output, output[-3000:])
    saved = save.read_bytes() if save.exists() else b""
    tree = box / "engine refresh"
    remaster(tree, ())
    write(tree / "id1/pak0.pak", pak(base | registered | {"quake.rc": b"exec addon.cfg\nexec again.cfg\n",
                                                        "again.cfg": b"load arena_save\nquit\n"}))
    settle(tree)
    equal("the base refreshes from a folder", player.sp("import", "folder", tree)[0], 0)
    shutil.rmtree(tree)
    code, output = player.sp("run", "rerelease", "arena", engines / "profile-test", "-noudp", "-noaddons", IW_TEST_PASSWD_HOME=str(box))
    ok("the save loads after the refresh", code == 0 and "Loading game from arena_save.sav" in output and "ERROR" not in output and
       save.read_bytes() == saved, output[-3000:])
    code, output = player.sp("run", "rerelease", "good", engines / "profile-test", "-noudp", "-noaddons", IW_TEST_PASSWD_HOME=str(box))
    ok("the downloaded add-on mounts after the refresh", code == 0 and "add-on content" in output, output[-3000:])
    equal("only the store and nothing in HOME was written", sorted(str(entry) for entry in (box / "user home").rglob("*") if entry.is_file()), [])
    player.clean("engine")


with tempfile.TemporaryDirectory(dir=sys.argv[2] if len(sys.argv) > 2 else None, prefix="q1-sp import ") as temp:
    box = Path(temp).resolve()
    (box / "user home").mkdir()
    for tool in ("cc", "clang", "gcc", "xcrun", "python3", "python", "perl", "git", "make", "strip"):
        write(box / "no tools" / tool, f'#!/bin/sh\necho "$0" >>"{box}/tools.calls"\nexit 97\n')
        (box / "no tools" / tool).chmod(0o755)
    if len(sys.argv) == 1:
        subprocess.run([script, "sp", "status"], env=os.environ | {"QL_WORK": str(box / "work dir"), "HOME": str(box / "user home")},
                       check=True, stdout=subprocess.DEVNULL)
    fault = box / "q1-sp-fault"
    sources = sorted((root / "tools").glob("q1-sp-*.c"))
    subprocess.run(["cc", "-std=c99", "-O1", "-include", root / "tools/test-q1-sp-fault.h", "-o", fault, *sources, "-lz"], check=True)
    test_import()
    test_content()
    test_faults()
    test_play()
    test_mods()
    if mac:
        test_volume()
    test_engine()
    ok("no developer tools at runtime", not (box / "tools.calls").exists(), (box / "tools.calls").exists() and (box / "tools.calls").read_text())

print(f"import: {checks} checks, {failures} failures")
sys.exit(failures > 0)
