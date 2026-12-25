from functools import partial
from http.server import SimpleHTTPRequestHandler
import json
import os
from pathlib import Path
import re
import shutil
from struct import pack, unpack_from
import subprocess
import sys
import tempfile
from threading import Thread
from time import monotonic

from bsp import BSP2, BSP29, PSB2, Face, Map, cube, rect
from fixture import assets, colormap, md3, mdl, pak, tga
from loopback import LoopbackServer
from md5 import Skeleton, Surface
from music import mod, mp3, umx, wav


build = Path(sys.argv[1]).resolve()
bundle = Path(sys.argv[2]).resolve() if len(sys.argv) > 2 else None
quake = build.parent / "src/Quake"
darwin = sys.platform == "darwin"
WIDTH, HEIGHT, AHEAD = 640, 480, 128
RESIZES = WIDTH + 8, WIDTH, WIDTH + 8, WIDTH
COLORS = {"gray": (110, 110, 110), "red": (200, 20, 20), "green": (20, 200, 20), "blue": (20, 20, 200), "purple": (180, 20, 180),
          "cyan": (20, 180, 180), "gold": (200, 180, 20)}
INDEX = {name: 16 * (place + 1) for place, name in enumerate(COLORS)}
SPOTS = {"red": 90, "green": 50, "blue": 10, "purple": -30}
VEIL = -80
LASER, SIGIL = 1 << 23, 1 << 28
CODECS = "wav", "ogg", "mp3", "flac", "opus", "mod", "umx"
FORMS = {"plain": BSP29, "wide": PSB2, "huge": BSP2}
NEXT = {"plain": "wide", "wide": "huge", "huge": "plain"}
SCENE = {"brushes": 5, "models": 4, "sprites": 1, "layered": 1}
GAMES = {"hipnotic": ("BASE", "inv_laser"), "rogue": ("ROGUE", "r_lava"), "local": ("BASE", None), "addon": ("BASE", None)}
SCENES = {"plain": ("plain", 100), "sorted": ("plain", 100), "hurt": ("plain", 75), "worse": ("plain", 50), "loaded": ("plain", 75),
          "wide_again": ("wide", 75), "huge_again": ("huge", 75), "plain_again": ("plain", 75), "restarted": ("plain", 75)}
VIEW = ["host_maxfps 72; viewsize 100; hudstyle 0; scr_sbaralpha 0.9; fov 90; fov_adapt 0; crosshair 0; con_notifytime 0; scr_conspeed 100000; scr_centertime 0; r_dither 0; r_wateralpha 0.5; r_waterwarp 0; gl_polyblend 0"]
LEAVE = ["echo == end", "disconnect", "toggleconsole", "quit"]


def expect(condition, message, output=""):
    if not condition:
        sys.exit(f"{output[-8000:]}\nsession: {message}")


def layout(struct, first=0):
    slots = {}
    for kind, name in re.findall(r"^\{?\t(\w+)\s+(\w+)(?:\[28\])?;", struct, re.MULTILINE):
        slots[name] = first
        first += {"vec3_t": 3}.get(kind, 28 if name == "pad" else 1)
        TYPES[name] = {"float": 2, "string_t": 1, "vec3_t": 3, "func_t": 6}.get(kind, 4)
    return slots, first


TYPES = {}
SYSTEM, ENTITY = (quake / "progdefs.q1").read_text().split("globalvars_t;")
FIELDS, FIELD_COUNT = layout(ENTITY)
GLOBALS, GLOBAL_COUNT = layout(SYSTEM)
OPS = {"done": 0, "subtract": 8, "equal": 10, "load": 24, "address": 30, "copy": 31, "store": 37, "store_vector": 38, "unless": 50, "call": 51}
BUILTINS = {"setmodel": 3, "precache_model": 20, "stuffcmd": 21, "changelevel": 70, "centerprint": 73}
RESULT, FIRST, SECOND = 1, 4, 7


class Program:
    def __init__(self):
        self.strings, self.globals, self.known = bytearray(1), [0] * GLOBAL_COUNT, {}
        self.code, self.functions = [(0, 0, 0, 0)], [(0, 0)]
        for name, number in BUILTINS.items():
            self.functions.append((-number, self.string(name)))

    def string(self, text):
        self.strings += text.encode() + b"\0"
        return len(self.strings) - len(text) - 1

    def value(self, value):
        key = type(value), value
        if key not in self.known:
            self.known[key] = len(self.globals)
            if isinstance(value, tuple):
                self.globals += unpack_from("<3i", pack("<3f", *value))
            elif isinstance(value, float):
                self.globals += unpack_from("<i", pack("<f", value))
            else:
                self.globals.append(self.string(value) if isinstance(value, str) else value)
        return self.known[key]

    def emit(self, name, a=0, b=0, c=0):
        self.code.append((OPS[name], a, b, c))

    def temp(self):
        self.globals.append(0)
        return len(self.globals) - 1

    def field(self, name, entity="self"):
        found = self.temp()
        self.emit("load", GLOBALS[entity], self.value(FIELDS[name]), found)
        return found

    def assign(self, name, value):
        pointer = self.temp()
        self.emit("address", GLOBALS["self"], self.value(FIELDS[name]), pointer)
        self.emit("store_vector" if TYPES[name] == 3 else "store", value, pointer)

    def call(self, name, *arguments):
        for slot, argument in zip((FIRST, SECOND), arguments):
            self.emit("copy", argument, slot)
        self.code.append((OPS["call"] + len(arguments), self.value(1 + [*BUILTINS].index(name)), 0, 0))

    def define(self, name, body):
        start = len(self.code)
        body()
        self.emit("done")
        self.functions.append((start, self.string(name)))
        if name in GLOBALS:
            self.globals[GLOBALS[name]] = len(self.functions) - 1

    def when(self, name, value, then, body):
        same = self.temp()
        self.emit("equal", self.field(name), self.value(value), same)
        jump = len(self.code)
        self.emit("unless", same)
        self.assign(name, self.value(then))
        body()
        self.code[jump] = OPS["unless"], same, len(self.code) - jump, 0

    def build(self):
        def definitions(slots):
            return bytes(8) + b"".join(pack("<HHi", TYPES[name], slot, self.string(name)) for name, slot in slots.items() if name != "pad")

        system, entity = definitions(GLOBALS), definitions(FIELDS)
        sections = [
            (len(self.code), b"".join(pack("<H3h", *statement) for statement in self.code)), (len(system) // 8, system),
            (len(entity) // 8, entity),
            (len(self.functions), b"".join(pack("<7i8x", start, 0, 0, 0, name, 0, 0) for start, name in self.functions)),
        ]
        self.strings += bytes(-len(self.strings) % 4)
        sections += [(len(self.strings), bytes(self.strings)), (len(self.globals), pack(f"<{len(self.globals)}i", *self.globals))]
        header, data = pack("<2i", 6, 5927), b""
        for count, section in sections:
            header += pack("<2i", 60 + len(data), count)
            data += section
        return header + pack("<i", FIELD_COUNT) + data


def game(models):
    code = Program()
    parm = GLOBALS["parm1"]

    def arrive():
        code.call("setmodel", GLOBALS["self"], code.value("progs/player.mdl"))
        code.assign("origin", code.value((0.0, 0.0, 0.0)))
        code.assign("health", parm)
        code.assign("items", parm + 1)
        for name in ("weapon", "max_health"):
            code.assign(name, code.value(1.0))

    def leave():
        code.emit("copy", code.field("health"), parm)
        code.emit("copy", code.field("items"), parm + 1)

    def hurt():
        left = code.temp()
        code.emit("subtract", code.field("health"), code.value(25.0), left)
        code.assign("health", left)
        code.call("centerprint", GLOBALS["self"], code.value("$session_notice"))

    def begin():
        code.emit("copy", code.value(100.0), parm)
        code.emit("copy", code.value(float(LASER | SIGIL)), parm + 1)

    def think():
        code.when("max_health", 1.0, 100.0, lambda: code.call("stuffcmd", GLOBALS["self"], code.value("arrived\n")))
        code.when("impulse", 1.0, 0.0, lambda: code.call("changelevel", code.field("target", "world")))
        code.when("impulse", 2.0, 0.0, hurt)

    code.define("worldspawn", lambda: [code.call("precache_model", code.value(name)) for name in models])
    code.define("decor", lambda: code.call("setmodel", GLOBALS["self"], code.field("model")))
    code.define("PutClientInServer", arrive)
    code.define("SetNewParms", begin)
    code.define("SetChangeParms", leave)
    code.define("PlayerPreThink", think)
    for name in ("main", "StartFrame", "PlayerPostThink", "ClientKill", "ClientConnect", "ClientDisconnect"):
        code.define(name, lambda: None)
    return code.build()


def replacements():
    def box(low, high):
        return [point for axis in range(3) for side in range(2) for point in rect(axis, (low, high)[side], (low, low), (high, high), 1 if side else -1)]

    tris = [(face * 4, face * 4 + a, face * 4 + a + 1) for face in range(6) for a in (1, 2)]
    corners = box(-12, 12)

    def classic(color):
        return mdl((8, 8), [bytes(1) + bytes([INDEX[color]]) * 63], [(0, 4, 4)] * 24, [(1, *tri) for tri in tris],
                   [(0, [[(*point, 5) for point in box(0, 255)]])], (24 / 255,) * 3, (-12,) * 3)

    skeleton = Skeleton([("root", -1, (0, 0, 0), (0, 0, 0))], [("root", -1, 0, (0, 0, 0), (0, 0, 0))], [[()]],
                        [Surface("blue", [((0.5, 0.5), [(0, 1, point)]) for point in corners], tris)])
    files = {f"progs/{color}.mdl": classic("red" if color == "red" else "gold") for color in ("red", "green", "blue")}
    return files | {
        "progs/ghost.mdl": classic("gold"),
        "progs/green.md3": md3([("green", tris, [(0.5, 0.5)] * 24, [[(*(value * 64 for value in point), 0, 0) for point in corners]])]),
        "progs/blue.md5mesh": skeleton.mesh(), "progs/blue.md5anim": skeleton.anim(),
        "progs/green.tga": tga([(*COLORS["green"], 255)] * 64, 8), "progs/blue_00_00.tga": tga([(*COLORS["blue"], 255)] * 64, 8),
    }


def scene(name, following):
    light = 90, 90, 90
    world = [
        Face(rect(2, -64, (-256, -512), (512, 512), 1), "gray", light), Face(rect(0, 384, (-512, -64), (512, 512)), "gray", (140,) * 3),
        Face(rect(2, 64, (-256, -512), (512, 512)), "sky1", special=True), Face(rect(0, 112, (VEIL - 12, -24), (VEIL + 12, 24)), "*water", special=True),
        Face(rect(0, 200, (-60, -60), (60, -40)), "{fence", light),
    ]
    models = {"red": "progs/red.mdl", "green": "progs/green.mdl", "blue": "progs/blue.mdl", "purple": "*1"}
    entities = [{"classname": "decor", "model": models[color], "origin": f"{AHEAD} {y} 0"} for color, y in SPOTS.items()]
    entities += [{"classname": "decor", "model": "progs/ghost.mdl", "origin": f"{AHEAD + 16} {VEIL * 1.12:g} 0", "alpha": 0.8},
                 {"classname": "decor", "model": "progs/fixture.spr", "origin": f"{AHEAD} 0 40"}]
    textures = {"gray": INDEX["gray"], "purple": INDEX["purple"], "*water": INDEX["cyan"], "sky1": INDEX["cyan"], "{fence": INDEX["gray"]}
    return Map({title: bytes([index]) * (32768 if title == "sky1" else 256) for title, index in textures.items()},
               [world, cube((-12,) * 3, (12,) * 3, "purple", [light] * 6)], splits=(-64,), axis=2, ground=1,
               keys={"message": f"session {name}", "sounds": 2, "target": following}, entities=entities)


def content():
    base = assets() | replacements()
    base["progs/player.mdl"] = base["progs/triangle.mdl"]
    colors = bytearray(value for index in range(256) for value in [index] * 3)
    for name, color in COLORS.items():
        colors[INDEX[name] * 3:INDEX[name] * 3 + 3] = bytes(color)
    pop = re.findall(r"0x[0-9a-f]{4}", (quake / "common.c").read_text(errors="replace").split("pop[] =")[1].split("};")[0])
    base |= {
        "gfx/palette.lmp": bytes(colors), "gfx/colormap.lmp": colormap(), "gfx/pop.lmp": pack(">128H", *(int(word, 16) for word in pop)),
        "quake.rc": b"exec ironwail.cfg\nstuffcmds\n", "localization/loc_english.txt": b'session_notice = "LOCALIZED BASE"\n',
        "progs.dat": game([name for name in base if name.endswith((".mdl", ".spr"))]),
    }
    for name, version in FORMS.items():
        level = scene(name, NEXT[name])
        base |= {f"maps/{name}.bsp": level.bsp(version)} | ({} if version == PSB2 else {f"maps/{name}.lit": level.lit()})
    return base


def encoded(folder, kind, hz):
    subprocess.run([build / "encode-test", kind, str(hz), folder / "tone"], check=True)
    return (folder / "tone").read_bytes()


def frames(count):
    return ["wait"] * count


def shot(name):
    return [f"cl_screenshotname {name}", "screenshot tga", *frames(1)]


def visit(name):
    return [f"echo == {name}", *frames(8), "iwstats", "mapname", "edict 1", "imagelist", *shot(name), "iwstats"]


def scripts():
    setup = [*VIEW, "echo == start", "game", "sensitivity 7", "menu_options", *frames(3), "iwstats", *shot("menu"), "iwstats"]
    play = [*visit("plain"), "music", "r_oit 0", *visit("sorted"), "r_oit 1", "impulse 2", *frames(3), *visit("hurt"),
            "save session", *frames(6), "impulse 2", *frames(3), *visit("worse"), "load session", *visit("loaded")]
    final = visit("plain_again")
    for width in RESIZES:
        final += [f"vid_width {width}", "vid_restart", *frames(4)]
    final += visit("restarted")
    for kind in CODECS:
        final += [f"echo == {kind}", f"music tone.{kind}", *frames(2), "music"]
    legs = [setup, play, visit("wide_again"), visit("huge_again"), final + LEAVE]
    for number, leg in enumerate(legs[:-1]):
        leg += [f'alias arrived "exec leg{number + 1}.cfg"', "impulse 1" if number else "map plain"]
    return {f"leg{number}" if number else "main": leg for number, leg in enumerate(legs)}


def hop(name, following):
    return {"main": [*VIEW, f"echo == {name}", "game", 'alias arrived "exec leg1.cfg"', "map plain"],
            "leg1": ["impulse 2", *frames(3), *visit(name)[1:], f"game {following}"]}


def configs(texts):
    return {f"{name}.cfg": ("\n".join(lines) + "\n").encode() for name, lines in texts.items()}


def sections(output):
    parts = re.split(r"^== (\w+) *$", output, flags=re.MULTILINE)
    return dict(zip(parts[1::2], parts[2::2]))


def image(path):
    data = path.read_bytes()
    width, height = unpack_from("<2H", data, 12)
    expect(data[2] == 2 and data[16] in (24, 32) and len(data) >= 18 + width * height * data[16] // 8, f"{path.name} is not a whole image")
    step, down = data[16] // 8, data[17] & 32

    def at(x, y):
        start = 18 + data[0] + ((y if down else height - 1 - y) * width + x) * step
        return data[start + 2], data[start + 1], data[start]
    return (width, height), at


def spot(y, depth, z=0):
    return round(WIDTH / 2 * (1 - y / depth)), round(HEIGHT / 2 - WIDTH / 2 * z / depth)


def dominant(color, name):
    strong = [value for value, wanted in zip(color, COLORS[name]) if wanted > 100]
    weak = [value for value, wanted in zip(color, COLORS[name]) if wanted < 100]
    return min(strong) > 40 and min(strong) > 2 * max(weak)


def look(path):
    size, at = image(path)
    expect(size == (WIDTH, HEIGHT), f"{path.name} is {size}")
    seen = {name: at(*spot(y, AHEAD - 12)) for name, y in SPOTS.items()}
    good = {name: dominant(color, name) for name, color in seen.items()}
    wall, sprite, water, both = at(*spot(-180, 384)), at(*spot(0, AHEAD, 40)), at(*spot(VEIL, 112, 16)), at(*spot(VEIL, 112))
    seen |= {"wall": wall, "sprite": sprite, "water": water, "both": both}
    good |= {"wall": min(wall) > 30 and max(wall) - min(wall) < 12, "sprite": max(sprite) < 12, "water": min(water[1:]) > water[0] + 30,
             "both": both[0] > water[0] + 20 and both[2] < water[2] - 20 and both[1] > 60}
    wrong = [name for name, fine in good.items() if not fine]
    return [f"{path.name}: wrong {', '.join(wrong)} in {seen}"] if wrong else []


def measure(text):
    counters = [{key: int(value) for key, value in (pair.split("=") for pair in line.split())}
                for line in re.findall(r"^iwstats (.*)$", text, re.MULTILINE)]
    if len(counters) != 2 or counters[1]["frames"] <= counters[0]["frames"]:
        return None
    first, last = counters
    return last | {"quads": (last["quads"] - first["quads"]) / (last["frames"] - first["frames"])}


def check(output, scenes, shots, widths):
    modes = re.findall(r"^Video mode: (\d+) x (\d+) ", output, re.MULTILINE)
    expect(modes == [(str(width), str(HEIGHT)) for width in widths], f"wrong video modes: {modes}", output)
    parts, lives, wrong = sections(output), {}, []
    for name, (level, left) in scenes.items():
        expect(name in parts, f"never reached {name}", output)
        text = parts[name]
        now = measure(text)
        expect(now, f"{name} drew no frame", output)
        hud = 10 + len(str(left)) + (GAMES.get(name, ("", None))[1] is not None)
        drawn = SCENE | {"errors": 0, "layered": int(name != "sorted"), "quads": hud}
        expect({key: now.get(key) for key in drawn} == drawn, f"{name} drew {now} instead of {drawn}", output)
        health = re.search(r"^health +([\d.]+)", text, re.MULTILINE)
        expect(f'"mapname" is "{level}"' in text and health and float(health[1]) == left, f"{name}: not on {level} with {left} health", output)
        for image in ("progs/green", "progs/blue_00_00", f"maps/{level}.bsp:*water"):
            expect(re.search(rf"^ .* {re.escape(image)}$", text, re.MULTILINE), f"{name} did not load {image}", output)
        lives[name] = now["live"]
        if darwin:
            wrong += look(shots / (name if name in GAMES else "id1") / f"{name}0000.tga")
    expect(not wrong, "\n".join(wrong))
    expect(len({*lives.values()}) == 1, f"leaked resources: {lives}", output)
    return parts, lives


def launch(exe, *args, steps=""):
    env = {name: value for name, value in os.environ.items() if not name.lower().endswith("_proxy")}
    env |= {"HOME": str(box), "SDL_VIDEODRIVER": "dummy", "SDL_AUDIODRIVER": "dummy", "MTL_DEBUG_LAYER": "1"}
    began = monotonic()
    try:
        result = subprocess.run([exe, *args, "-basedir", box / "data", "-basedir", box / "mods", "-noudp", "-addons", url,
                                 "-width", str(WIDTH), "-height", str(HEIGHT)], cwd=box, env=env,
                                input=steps.encode(), stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=90)
        code, output = result.returncode, result.stdout
    except subprocess.TimeoutExpired as error:
        code, output = "a timeout", error.stdout or b""
    output = output.decode(errors="replace")
    expect(code == 0, f"{exe.name} exited with {code}", output)
    expect(not darwin or "Metal API Validation Enabled" in output, "ran without Metal validation", output)
    expect("Host_Error" not in output and "command buffer error" not in output, "the engine reported an error", output)
    return output, monotonic() - began


class Server(SimpleHTTPRequestHandler):
    def log_message(self, *args):
        served.append(self.path)


with tempfile.TemporaryDirectory(prefix="iw session ") as temp:
    box, served = Path(temp).resolve(), []
    for name in ("data/id1/music", "data/hipnotic", "data/rogue/localization", "mods/local", "server", "browser", "profile"):
        (box / name).mkdir(parents=True)
    tones = {"wav": wav(700), "mp3": mp3(30), "mod": mod(), "umx": umx(b"MOD", mod())} | {kind: encoded(box, kind, 900) for kind in ("ogg", "flac", "opus")}
    for kind, data in tones.items():
        (box / f"data/id1/music/tone.{kind}").write_bytes(data)
    (box / "data/id1/music/track02.ogg").write_bytes(tones["ogg"])
    again = ["echo == again", "sensitivity", *VIEW, "load session", *visit("reloaded"), *LEAVE]
    texts = scripts() | {"again": again}
    (box / "data/id1/pak0.pak").write_bytes(pak(content() | configs(texts)))
    for folder, following in (("data/hipnotic", "rogue"), ("data/rogue", "local"), ("mods/local", "addon")):
        name = Path(folder).name
        for file, data in configs(hop(name, following)).items():
            (box / folder / file).write_bytes(data)
    (box / "data/rogue/localization/loc_english.txt").write_text('session_notice = "LOCALIZED ROGUE"\n')
    (box / "server/addon.pak").write_bytes(pak(configs(hop("addon", "id1"))))
    (box / "server/content.json").write_text(json.dumps({"addons": [{"gamedir": "addon", "download": "addon.pak", "name": "Session"}]}))

    server = LoopbackServer(("127.0.0.1", 0), partial(Server, directory=box / "server"))
    Thread(target=server.serve_forever, daemon=True).start()
    url = f"http://127.0.0.1:{server.server_port}"
    _, fetched = launch(build / "addons-test", "-profile", box / "browser", steps="browse addon\n")
    expect("/addon.pak" in served and (box / "mods/addon/pak0.pak").read_bytes() == (box / "server/addon.pak").read_bytes(), "the add-on was not installed")

    engine = bundle / "Contents/MacOS/ironwail" if bundle else build / "ironwail"
    output, played = launch(engine, "+exec", "main.cfg", "-game", "hipnotic", "-profile", box / "profile")
    parts, lives = check(output, SCENES | {name: ("plain", 75) for name in GAMES}, box / "profile", (WIDTH, *RESIZES))
    menu = measure(parts["start"])
    expect(menu and menu["quads"] > 100, f"the Options menu drew {menu}", output)
    if darwin:
        size, at = image(box / "profile/id1/menu0000.tga")
        expect(size == (WIDTH, HEIGHT), f"the menu is {size}")
        expect(len({at(x, y) for x in range(0, WIDTH, 8) for y in range(0, HEIGHT, 8)}) > 2, "the menu is blank")
    earlier = dict(zip(parts, [output.partition("\n== ")[0], *parts.values()]))
    for name, (language, picture) in GAMES.items():
        expect(f'"game" is "id1;{name}"' in parts[name] and f"LOCALIZED {language}" in parts[name], f"{name} has the wrong game or language", output)
        wanted = {title for title in ("inv_laser", "r_lava") if f" {title} not found" in earlier[name]}
        expect(wanted == ({picture} if picture else set()), f"{name} asked for the pictures {wanted}", output)
    expect('"game" is "id1"' in parts["start"], "did not return to Quake", output)
    expect("Playing track02" in parts["plain"], "the map did not start its track", output)
    for kind in CODECS:
        expect("Playing tone" in parts[kind], f"{kind} did not play", output)
    output, reloaded = launch(engine, "+exec", "again.cfg", "-profile", box / "profile")
    parts, _ = check(output, {"reloaded": ("plain", 75)}, box / "profile", [WIDTH])
    expect('"sensitivity" is "7"' in parts["again"], "the profile lost its settings", output)
    print(f"{'GPU session with Metal API validation' if darwin else 'null session'}: {len(SCENES) + len(GAMES) + 1} scenes, {len(FORMS)} BSP forms, {len(GAMES)} game switches and {len(CODECS)} codecs, "
          f"{played:.1f} s, reloaded in {reloaded:.1f} s, add-on in {fetched:.1f} s, {lives['plain']} live resources, 0 errors")
