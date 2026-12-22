from array import array
from concurrent.futures import ProcessPoolExecutor
import json
from math import floor
from multiprocessing import get_context
import os
from pathlib import Path
from statistics import median
from struct import iter_unpack
import subprocess
import sys
import tempfile

from bsp import BSP2, BSP29, Face, Map, cube, rect
from fixture import assets, colormap, pak, progs, tga
from oracle import (CUBE_SKY, LAYERED_SKY, LIT_WATER, LIT_WATER_BLEND, SKY_MASK, TEXTURES, WATER, WATER_BLEND, WINDY_SKY, Entity,
                    Lighting, Skybox, angle_vectors, compare, darwin, expect, rasterize, read)


FIXED = {
    "layered_east": {(90, 170): (240, 241, 242), (330, 310): (28, 29, 30)},
    "layered_later": {(30, 170): (5, 6, 7), (50, 410): (219, 220, 221)},
    "cube_east": {(30, 10): (40, 20, 250), (190, 170): (40, 95, 205), (510, 230): (119, 159, 199), (590, 470): (40, 245, 115)},
    "cube_north": {(30, 10): (78, 20, 242), (590, 470): (78, 245, 107)}, "cube_west": {(30, 10): (116, 20, 234), (590, 470): (116, 245, 99)},
    "cube_south": {(30, 10): (154, 20, 226), (590, 470): (154, 245, 91)}, "cube_above": {(30, 10): (192, 20, 218), (590, 470): (192, 245, 83)},
    "cube_below": {(30, 10): (230, 20, 210), (590, 470): (230, 245, 75)}, "mixed_east": {(10, 10): (40, 20, 250), (570, 470): (40, 245, 115)},
    "mixed_north": {(10, 10): (78, 20, 242), (590, 470): (78, 245, 107)}, "mixed_west": {(10, 10): (0, 0, 0), (10, 410): (0, 0, 0)},
    "mixed_south": {(10, 10): (154, 20, 226), (610, 470): (154, 245, 91)}, "mixed_above": {(10, 10): (192, 20, 218), (590, 470): (192, 245, 83)},
    "mixed_below": {(10, 10): (230, 20, 210), (550, 470): (230, 245, 75)}, "windy_early": {(30, 10): (40, 27, 246), (530, 470): (40, 241, 117)},
    "ramp_red": {(544, 272): (179, 178, 179), (351, 272): (183, 167, 168), (95, 272): (205, 117, 118)},
    "ramp_fade_20": {(544, 272): (179, 178, 179), (351, 272): (183, 167, 168), (95, 272): (205, 117, 118)},
    "ramp_fade_21": {(544, 272): (178, 173, 176), (351, 272): (182, 124, 145), (95, 272): (190, 21, 77)},
    "ramp_fade_22": {(544, 272): (174, 165, 176), (351, 272): (148, 74, 149), (95, 272): (128, 1, 128)},
    "ramp_fade_24": {(544, 272): (140, 141, 196), (351, 272): (13, 13, 249), (95, 272): (0, 0, 255)},
    "ramp_turn_22": {(544, 272): (174, 165, 176), (351, 272): (148, 74, 149), (95, 272): (128, 1, 128)},
    "ramp_turn_25": {(544, 272): (177, 179, 179), (351, 272): (170, 180, 172), (95, 272): (137, 182, 139)},
    "basin_opaque": {(130, 210): (164, 165, 166), (210, 230): (246, 247, 248), (430, 230): (96, 97, 98), (450, 470): (129, 130, 131)},
    "basin_later": {(190, 210): (17, 18, 19), (330, 190): (197, 198, 199), (410, 210): (147, 148, 149), (590, 470): (231, 232, 233)},
    "basin_clear": {(130, 210): (155, 164, 173), (210, 230): (195, 212, 228), (430, 230): (107, 128, 149), (450, 470): (153, 115, 85)},
    "basin_below": {(10, 190): (119, 159, 199), (390, 370): (178, 99, 40)}, "moving": {(370, 190): (150, 175, 199), (450, 190): (140, 161, 182)},
    "lagoon_clear": {(130, 210): (61, 99, 96), (210, 230): (112, 156, 173), (430, 230): (86, 120, 142), (450, 470): (121, 78, 47)},
    "lagoon_opaque": {(130, 210): (54, 92, 85), (210, 230): (110, 155, 161), (430, 230): (36, 61, 55), (450, 470): (35, 47, 58)},
}


def blocks(width, height, block, pick):
    return bytes(pick(x // block, y // block) for y in range(height) for x in range(width))


def clouds(column, row):
    if column < 4:
        return 0 if (column + row) % 2 else 150 + column * 9 + row * 3
    return 10 + column * 12 + row * 5


TEXTURES.update({
    "sky1": blocks(256, 128, 32, clouds),
    "*water": blocks(64, 64, 16, lambda x, y: 20 + x * 6 + y * 17), "*lava": blocks(64, 64, 16, lambda x, y: 100 + x * 17 + y * 6),
    "*slime": blocks(64, 64, 16, lambda x, y: 60 + x * 11 + y * 9), "*tele": blocks(64, 64, 16, lambda x, y: 5 + x * 40 + y * 13),
})
LIT = (60, 80, 100)
SKIES = {
    "cube": Skybox(dict.fromkeys(Skybox.SIDES, 16)),
    "windy": Skybox(dict.fromkeys(Skybox.SIDES, 32), (0.7, 30, 10, 20)),
    "mixed": Skybox({"rt": 16, "bk": 32, "lf": 0, "ft": 24, "up": 16, "dn": 64}),
    "holed": Skybox({"rt": 16, "bk": 16, "lf": 16, "ft": 0, "up": 16, "dn": 16}),
}


def dome(keys=None):
    low, high = (-300,) * 2, (300,) * 2
    world = [Face(rect(axis, side * 300, low, high, -side), "sky1", special=True) for axis in range(3) for side in (1, -1)]
    world += [
        Face(rect(0, 200, (-150, -60), (-90, 60)), "wall", LIT), Face(rect(0, -200, (60, -80), (150, 20), 1), "wall", LIT),
        Face(rect(1, 200, (-20, -120), (90, -20)), "wall", LIT), Face(rect(1, -200, (-120, 30), (-40, 120), 1), "wall", LIT),
        Face(rect(2, 200, (30, 30), (120, 90)), "lamp", LIT), Face(rect(2, -200, (-120, -90), (-20, 20), 1), "lamp", LIT),
        Face(rect(0, 500, (-200, -200), (200, 200)), "lamp", LIT),
    ]
    hole = cube((-25, -25, -25), (25, 25, 25), "sky1", [None] * 6, special=True)
    return Map(TEXTURES, [world, hole, cube((-10, -10, -10), (10, 10, 10), "wall", [LIT] * 6)], keys=keys)


def basin(special=True, vis=(3, 3), keys=None):
    def slope(style, s, t):
        return 30 + s % 8 * 9, 100 - t % 8 * 8, 50 + s % 4 * 11

    options = {"special": special, "light": None if special else slope}
    world = [Face(rect(0, 280, (150 - 90 * index, -30), (220 - 90 * index, 60)), name, **options)
             for index, name in enumerate(("*lava", "*slime", "*tele", "*water"))]
    world += [
        Face(rect(2, -64, (-300, -400), (300, 400), 1), "*water", **options),
        Face(rect(2, -64, (-300, -400), (300, 400)), "*water", **options),
        Face(rect(0, 300, (-400, -200), (400, 200)), "wall", LIT), Face(rect(2, -200, (-300, -400), (300, 400), 1), "wall", (90, 50, 20)),
        Face(rect(2, 200, (-300, -400), (300, 400)), "sky1", special=True),
    ]
    pool = cube((-20, -20, -20), (20, 20, 20), "*lava", [LIT] * 6, special=special)
    brick = cube((-20, -20, -20), (20, 20, 20), "wall", [LIT] * 6)
    return Map(TEXTURES, [world, pool, brick], splits=(-64,), axis=2, contents=[-1, -3], vis=vis, keys=keys)


def ramp():
    world = []
    for index in range(8):
        distance, slope = 100 * (index + 1), index * 0.2 - 0.7
        world.append(Face(rect(0, distance, (distance * (slope - 0.08), -distance * 0.4), (distance * (slope + 0.08), distance * 0.2)),
                          "lamp", LIT))
    world.append(Face(rect(0, 900, (-990, -990), (990, 990)), "sky1", special=True))
    return Map(TEXTURES, [world], splits=(1000,))


class Fog:
    def __init__(self, density=0, color=(0.3, 0.3, 0.3)):
        self.old = self.now = (density, *color)
        self.done = self.fade = 0

    def values(self, time):
        left = (self.done - time) / self.fade if self.done > time else 0
        return [left * old + (1 - left) * now for old, now in zip(self.old, self.now)]

    def update(self, time, density, color, fade=0):
        if fade:
            self.old = self.values(time)
        self.now, self.fade, self.done = (density, *color), fade, time + fade

    def at(self, time):
        density, *color = self.values(time)
        return (*(floor(min(max(value, 0), 1) * 255 + 0.5) / 255 for value in color), (density * 1.20112241 * 0.85 / 64) ** 2)


levels = {
    "dome": (dome(), BSP29),
    "stormy": (dome({"sky": "windy", "skyfog": "0.3", "_fog": "0.06 0.1 0.4 0.9"}), BSP2),
    "basin": (basin(), BSP29),
    "lagoon": (basin(False, keys={"wateralpha": "0.4", "_lavaalpha": "0.9", "slimealpha ": "0.7", "telealpha": "0.2"}), BSP2),
    "murky": (basin(vis=(3, 2)), BSP29),
    "ramp": (ramp(), BSP29),
}
setup = ["viewsize 120", "fov 90; fov_adapt 0", "crosshair 0; con_notifytime 0; r_dither 0; r_waterwarp 0; gl_polyblend 0", "vid_width 640; vid_height 480; vid_restart"]
steps, jobs = [*setup], {}
current, sky, fog, skyfog, alphas, fallback, lit, placed = None, None, Fog(), 0.5, [1, 0, 0, 0], 1, True, {}


def step(text, job=None, *rest):
    if job:
        jobs[len(steps)] = job, text, *rest
    steps.append(text)


def load(name, box=None, start=None, clouded=0.5, liquids=(1, 0, 0, 0)):
    global current, sky, fog, skyfog
    current, sky, fog, skyfog = name, box, start or Fog(), clouded
    alphas[:] = liquids
    placed.clear()
    step(f"map {name}")
    step(f"dump {name}_dump")


def switch(name, wanted):
    global sky
    sky = wanted
    step(f'sky "{name}"')


def set_fog(time, density, color, fade=0):
    fog.update(time, density, color, fade)
    step(f"at {time} fog {density} {' '.join(map(str, color))} {fade}")


def place(slot, model, origin, angles=(0, 0, 0), alpha=None):
    faces = levels[current][0].models[model]
    placed[slot] = Entity(faces, origin, angles, lit=True, bias=-1 / 1024, alpha=alpha and round(alpha * 254) / 254)
    step(f"place {slot} *{model} 0 {' '.join(map(str, (*origin, *angles)))} {alpha or 0}")


def check(shot, text, view, time, wanted, fog, skyfog, alphas, box, scene, things, passes, least):
    name = text.split()[1]
    if time is None:
        time = shot["time"]
    if abs(shot["clock"] - time) > 1e-4 or shot["sky"] != (box or "") or shot["cubemap"] != bool(box and SKIES[box].cubemap):
        sys.exit(f"{name}: clock {shot['clock']}, sky {shot['sky']}")
    seen = [*shot["fog"], shot["skyfog"], *shot["alphas"]]
    known = [*fog, skyfog if fog[3] else 0, *alphas]
    if max(abs(a - b) for a, b in zip(seen, known)) > 1e-5 or abs(seen[3] - fog[3]) > 1e-9 + fog[3] * 1e-4:
        sys.exit(f"{name}: fog, sky fog and liquid alpha {seen} instead of {known}")
    if box and SKIES[box].wind:
        distance, yaw, period, pitch = SKIES[box].wind
        forward, *_ = angle_vectors((pitch, yaw, 0))
        x, y, z, phase = shot["wind"]
        turn = (time * 0.5 / period) % 1 - 0.5
        if max(abs(a + distance * b) for a, b in zip((z, -x, y), forward)) > 1e-5 or abs(phase - turn) > 1e-4:
            sys.exit(f"{name}: wind {shot['wind']} instead of {forward} at {turn}")
    lighting = Lighting(time=time, fog=fog, skyfog=known[4], alphas=[alpha or wanted["fallback"] for alpha in alphas], sky=SKIES.get(box),
                        lit_water=wanted["lit"])
    pixels = expect(shot, view, things, 32, 24, lighting)
    actual = read(base / name, shot)
    if not actual:
        kinds = {draw[5] for draw in shot["draws"]}
        if not {*passes} <= kinds or any(draw[6] == 1 and draw[5] in (WATER_BLEND, LIT_WATER_BLEND) for draw in shot["draws"]):
            sys.exit(f"{name}: drew passes {kinds} instead of {passes}")
        drawn = rasterize(base / name, shot, scenes[scene], {**pixels, **FIXED.get(name[:-2], {})})
        actual = lambda *pixel: drawn[pixel]
    compare(name, pixels, actual, least)
    for pixel, color in FIXED.get(name[:-2], {}).items():
        seen = actual(*pixel)[0]
        if max(abs(a - b) for a, b in zip(seen, color)) > 3:
            sys.exit(f"{name}: fixed pixel {pixel} is {tuple(seen)} instead of {color}")


def shoot(name, view, time=None, passes=(), least=250):
    step("look " + " ".join(map(str, view)))
    things = [Entity(levels[current][0].models[0], lit=True), *placed.values()]
    box = next((key for key, value in SKIES.items() if value is sky), None)
    wanted = {"lit": lit, "fallback": fallback}
    for path in range(2):
        step(f"batch {path}")
        step(f"shot {name}_{path}" if time is None else f"still {name}_{path} {time}", check, view, time, wanted, fog.at(time or 0), skyfog,
             [*alphas], box, current, things, passes, least)
    step("batch 0")


SIDES = {"east": (0, 0, 0, 0, 0, 0), "north": (0, 0, 0, 0, 90, 0), "west": (0, 0, 0, 0, 180, 0), "south": (0, 0, 0, 0, -90, 0),
         "above": (0, 0, 0, -90, 0, 0), "below": (0, 0, 0, 90, 0, 0)}
TILTED = -40, 30, 20, -25, 40, 15


def around(name, passes):
    for side, view in SIDES.items():
        shoot(f"{name}_{side}", view, 6.5, passes, 200)


load("dome")
shoot("layered_east", SIDES["east"], 3.25, [LAYERED_SKY])
shoot("layered_later", SIDES["east"], 9.5, [LAYERED_SKY])
shoot("layered_above", SIDES["above"], 9.5, [LAYERED_SKY])
shoot("layered_loop", TILTED, passes=[LAYERED_SKY])
switch("cube", SKIES["cube"])
around("cube", [CUBE_SKY])
switch("mixed", SKIES["mixed"])
around("mixed", [SKY_MASK])
place(0, 1, (120, 60, 0), (20, 30, 10))
place(1, 2, (150, -30, 20), (0, 45, 0))
shoot("mixed_moving", (0, 0, 0, 5, 10, 0), 2, [SKY_MASK])
place(0, 1, (120, 0, -30), (50, 10, 0))
shoot("mixed_moved", (0, 0, 0, 5, 10, 0), 2, [SKY_MASK])
switch("windy", SKIES["windy"])
shoot("windy_early", SIDES["east"], 3, [WINDY_SKY], 120)
shoot("windy_late", TILTED, 17, [WINDY_SKY], 120)
switch("holed", SKIES["holed"])
shoot("holed", SIDES["south"], 1, [CUBE_SKY])
uploaded = len(steps)
for title in ("cube", "mixed", "windy", "holed") * 2:
    switch(title, SKIES[title])
settled = len(steps)
switch("nosuch", None)
shoot("layered_missing", TILTED, 5, [LAYERED_SKY])
switch("mixed", SKIES["mixed"])
set_fog(4, 0.1, (0.2, 0.5, 0.8))
shoot("mixed_fog", TILTED, 5, [SKY_MASK])
step("r_skyfog 0.8")
skyfog = 0.8
shoot("mixed_thick", TILTED, 5, [SKY_MASK])
step("vid_width 800; vid_height 600; vid_restart")
shoot("mixed_resized", TILTED, 5, [SKY_MASK])
step("vid_width 640; vid_height 480; vid_restart")
shoot("mixed_restored", TILTED, 5, [SKY_MASK])
switch("", None)
shoot("layered_fog", TILTED, 5, [LAYERED_SKY])

load("stormy", SKIES["windy"], Fog(0.06, (0.1, 0.4, 0.9)), 0.3)
shoot("stormy", TILTED, 8, [WINDY_SKY], 120)
load("dome")
shoot("cleared", TILTED, 8, [LAYERED_SKY])

load("ramp")
FRONT = SIDES["east"]
shoot("ramp_clear", FRONT, 5)
set_fog(10, 0.05, (1, 0, 0))
shoot("ramp_red", FRONT, 10)
set_fog(20, 0.3, (0, 0, 1), 4)
for moment in (20, 21, 22, 24):
    shoot(f"ramp_fade_{moment}", FRONT, moment)
set_fog(22, 0, (0, 1, 0), 4)
shoot("ramp_turn_22", FRONT, 22)
shoot("ramp_turn_25", FRONT, 25)
shoot("ramp_gone", FRONT, 26)

ABOVE, BELOW, UPWARD = (0, 0, 0, 0, 0, 0), (0, 0, -120, 0, 0, 0), (-100, 0, -160, -30, 10, 0)
load("basin")
shoot("basin_opaque", ABOVE, 1.5, [WATER])
shoot("basin_later", ABOVE, 4, [WATER])
shoot("basin_loop", (0, 0, 0, 30, -20, 10), passes=[WATER])
step("r_wateralpha 0.5; r_lavaalpha 0.8; r_slimealpha 0.6; r_telealpha 0.3")
alphas[:] = 0.5, 0.8, 0.6, 0.3
fallback = 0.5
shoot("basin_clear", ABOVE, 1.5, [WATER_BLEND])
shoot("basin_below", BELOW, 1.5, [WATER_BLEND])
shoot("basin_upward", UPWARD, 2.5, [WATER_BLEND])
step("r_lavaalpha 1; r_slimealpha 0")
alphas[:] = 0.5, 1, 0, 0.3
place(0, 1, (120, -20, -70), (10, 20, 30))
place(1, 2, (140, 60, -60), (0, 30, 20))
shoot("crossing", (0, 0, 0, 20, 0, 0), 3, [WATER, WATER_BLEND])
place(0, 1, (130, 0, 10), (10, 40, 30), 0.4)
shoot("moving", (0, 0, 0, 0, 0, 0), 3, [WATER, WATER_BLEND])
place(0, 1, (130, 10, -100), (10, 70, 30), 1)
shoot("sunken", BELOW, 3, [WATER, WATER_BLEND])
set_fog(2, 0.2, (0.5, 0.6, 0.1))
shoot("misty", (0, 0, 0, 20, 0, 0), 3, [WATER, WATER_BLEND])
step("r_wateralpha 1; r_lavaalpha 0; r_slimealpha 0; r_telealpha 0")
fallback = 1

load("lagoon", liquids=(0.4, 0.9, 0.7, 0.2))
shoot("lagoon_clear", ABOVE, 1.5, [LIT_WATER_BLEND])
shoot("lagoon_upward", UPWARD, 2.5, [LIT_WATER_BLEND])
step("r_wateralpha 1; r_wateralpha 0.99; r_wateralpha 1; r_lavaalpha 1; r_slimealpha 1; r_telealpha 1")
alphas[:] = 1, 1, 1, 1
shoot("lagoon_opaque", ABOVE, 1.5, [LIT_WATER])
place(0, 1, (130, 0, 10), (10, 40, 30), 0.4)
shoot("lagoon_moving", ABOVE, 3, [LIT_WATER, LIT_WATER_BLEND])
step("r_litwater 0")
lit = False
shoot("lagoon_unlit", ABOVE, 1.5, [WATER, WATER_BLEND])
step("r_litwater 1; r_lavaalpha 0; r_slimealpha 0; r_telealpha 0; r_wateralpha 0.5")
lit = True
fallback = 0.5
load("murky")
shoot("murky", (0, 0, 0, 10, 0, 0), 2, [WATER, WATER_BLEND])
step("r_wateralpha 0.6")
alphas[0] = fallback = 0.6
shoot("murky_forced", (0, 0, 0, 10, 0, 0), 2, [WATER_BLEND])
step("r_wateralpha 1")
step("disconnect")


def inspect(index):
    job, text, *rest = jobs[index]
    job(states[index], text, *rest)


def run(script, bare=False):
    (Path(temp) / "script.txt").write_text("".join(f"{text}\n" for text in script))
    env = dict(os.environ, HOME=temp, SDL_VIDEODRIVER="dummy", SDL_AUDIODRIVER="dummy")
    env.pop("MTL_DEBUG_LAYER", None)
    if not bare:
        env["MTL_DEBUG_LAYER"] = "1"
    result = subprocess.run([build / "world-test", "-basedir", temp, "-noudp", "-nosteam", "-noaddons"], cwd=temp, env=env,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=240)
    output = result.stdout.decode(errors="replace")
    if result.returncode or "world steps finished" not in output:
        sys.exit(output[-6000:] + f"\nsky failed ({result.returncode})")
    if darwin and not bare and "Metal API Validation Enabled" not in output:
        sys.exit(output[-6000:] + "\nran without Metal validation")
    if not bare and output.count("Map does not appear to be ") != 1:
        sys.exit(output[-6000:] + "\nexpected one warning about a map without transparent water")
    report = json.loads((Path(temp) / "report.json").read_text())
    if len(report) != len(script) or any(now["errors"] for now in report):
        sys.exit(output[-6000:] + f"\nerrors in {[text for text, now in zip(script, report) if now['errors']]}")
    return report


files = assets()
files |= {
    "quake.rc": b"\n",
    "localization/loc_english.txt": b"fixture = test\n",
    "gfx/colormap.lmp": colormap(),
    "progs/player.mdl": files["progs/triangle.mdl"],
    "progs.dat": progs(),
    "gfx/env/windywind.cfg": b"// distance yaw period pitch\nskywind 0.7 30 10 20\n",
}
for name, (level, version) in levels.items():
    files[f"maps/{name}.bsp"] = level.bsp(version)
    files[f"maps/{name}.lit"] = level.lit()
for name, box in SKIES.items():
    for side, size in box.sizes.items():
        if size:
            files[f"gfx/env/{name}{side}.tga"] = tga(box.image(side), size)

with tempfile.TemporaryDirectory(dir=Path(sys.argv[1]).resolve()) as temp:
    build, base = Path(sys.argv[1]).resolve(), Path(temp) / "id1"
    base.mkdir()
    (base / "pak0.pak").write_bytes(pak(files))
    states = run(steps)
    resident = {(now["writes"], now["live"]) for now in states[uploaded:settled]}
    if len(resident) != 1:
        sys.exit(f"switching between loaded skies uploaded or leaked textures: {sorted(resident)}")
    scenes = {}
    for name in levels:
        dump = states[steps.index(f"dump {name}_dump")]
        scenes[name] = {"vertices": [*iter_unpack("<3f4ffI", (base / f"{name}_dump.vertices").read_bytes())],
                        "atlas": (*dump["atlas"][:2], (base / f"{name}_dump.atlas").read_bytes())}
    with ProcessPoolExecutor(3, get_context("fork")) as pool:
        for _ in pool.map(inspect, jobs):
            pass
    if darwin:
        for name in {text.split()[1][:-2] for _, text, *_ in jobs.values() if text.startswith("still ")}:
            for what in ("depth", "stencil"):
                if (base / f"{name}_0.{what}").read_bytes() != (base / f"{name}_1.{what}").read_bytes():
                    sys.exit(f"{name}: the paths drew different {what}")
    timed = [*setup[:-1], "vid_width 1280; vid_height 720; vid_restart", "map dome", "look 0 0 0 0 0 0", "bench", "sky cube", "bench",
             "sky windy", "bench", "sky mixed", "bench", "map lagoon", "look 0 0 0 0 0 0", "bench"]
    reports = [now for text, now in zip(timed, run(timed, True)) if text == "bench"]
    for title, report in zip(("layered sky", "cubemap", "windy cubemap", "six faces", "lit liquids"), reports):
        if report["built"]:
            sys.exit(f"{report['built']} pipelines or samplers built while drawing {title}")
        times = "" if not darwin else "".join(
            f", {what} {median(report['paths'][0][what]):.3f} ms ({min(report['paths'][0][what]):.3f}-{max(report['paths'][0][what]):.3f})"
            for what in ("cpu", "gpu"))
        print(f"{title} at {report['width']}x{report['height']}: {report['paths'][0]['brushes']} calls{times}")
print(f"{len(jobs)} sky, fog and liquid views passed, {sum(map(len, FIXED.values()))} fixed pixels")
