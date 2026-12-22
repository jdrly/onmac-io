from array import array
from concurrent.futures import ProcessPoolExecutor
import json
from math import cos, log2, radians, sin, tan
from multiprocessing import get_context
import os
from pathlib import Path
from statistics import median
from struct import iter_unpack
import subprocess
import sys
import tempfile

from bsp import BSP2, BSP29, Face, Map, cube, dot, rect, sub
from fixture import assets, colormap, pak, progs
from oracle import FAR, TEXTURES, Entity, Lighting, angle_vectors, compare, darwin, expect, rasterize, read


STYLES = {0: "m", 1: "aceg", 2: "az", 3: "mmnmmommommnonmmonqnmmo", 9: "g", 63: "z"}
UNIT = 22 / 256
FIXED = [
    ("r_lerplightstyles 1", 0.05, (1.03125, 0.0859375, 0, 1.03125, 0.515625, 2.1484375)),
    ("r_lerplightstyles 1", 0.35, (1.03125, 0.515625, 2.1484375, 1.03125, 0.515625, 2.1484375)),
    ("r_lerplightstyles 1", 0.175, (1.03125, 0.30078125, 2.1484375, 1.09570312, 0.515625, 2.1484375)),
    ("r_lerplightstyles 2", 0.05, (1.03125, 0.0859375, 1.07421875, 1.03125, 0.515625, 2.1484375)),
    ("r_lerplightstyles 2", 0.35, (1.03125, 0.2578125, 1.07421875, 1.03125, 0.515625, 2.1484375)),
    ("r_lerplightstyles 0", 0.35, (1.03125, 0.515625, 2.1484375, 1.03125, 0.515625, 2.1484375)),
    ("r_flatlightstyles 1", 0.35, (1.03125, 0.2578125, 1.03125, 1.03125, 0.515625, 2.1484375)),
    ("r_flatlightstyles 2", 0.35, (1.03125, 0.515625, 2.1484375, 1.375, 0.515625, 2.1484375)),
    ("r_dynamic 0", 0.35, (1.03125, 0.2578125, 1.03125, 1.03125, 0.515625, 2.1484375)),
]
FRONT = 0, 0, 0, 0, 0, 0
OMNI = 0, 0, 0, 1
BRIGHT, DIM, CANDLE = 4, 8, 64
EFFECTS = {b"EF_QUADLIGHT": 16, b"EF_PENTLIGHT": 32, b"EF_CANDLELIGHT": CANDLE}
FANS = [
    {"classname": "dynamiclight", "origin": "200 -160 60"},
    {"classname": "dynamiclight", "origin": "230 -40 40", "_color": "1 0.5 0.25", "_shadowlightradius": 200, "_shadowlightintensity": 20,
     "_shadowlightstyle": 1},
    {"classname": "dynamiclight", "origin": "120 60 0", "_color": "0.2 0.6 1", "_shadowlightradius": 260, "_shadowlightintensity": 15,
     "_shadowlightconeangle": 45, "angle": 0},
    {"classname": "dynamiclight", "origin": "200 100 40", "_shadowlightconeangle": 60, "_shadowlightradius": 280, "target": "floor", "angle": -1},
    {"classname": "info_notnull", "origin": "200 40 -128", "targetname": "floor"},
    {"classname": "dynamiclight", "origin": "160 -40 -90", "_color": "0 1 0", "_shadowlightradius": 120, "_shadowlightstartfadedistance": 100,
     "_shadowlightendfadedistance": 300},
    {"classname": "dynamiclight", "origin": "180 0 60", "_shadowlightradius": 90, "_shadowlightendfadedistance": 150},
    {"classname": "dynamiclight", "origin": "200 0 100", "_color": "1 0 1", "_shadowlightradius": 150, "spawnflags": 1},
    {"classname": "dynamiclight", "origin": "200 0 0", "_shadowlightradius": 0},
    {"classname": "dynamiclight", "origin": "-400 0 0", "_shadowlightradius": 200},
    {"classname": "light", "origin": "200 0 0", "_shadowlightradius": 200},
]
BROKEN = [{"classname": "dynamiclight", "origin": "200 0 0", **keys} for keys in (
    {"origin": "nan 0 0"}, {"origin": "200 1e30 0"}, {"_color": "-1 0 0"}, {"_color": "1 nan 1"}, {"_shadowlightradius": "inf"}, {"_shadowlightradius": "1e30"},
    {"_color": "0 1 1", "_shadowlightintensity": "inf"}, {"_shadowlightconeangle": 45, "angle": "nan"}, {"_shadowlightendfadedistance": "inf"})]
BROKEN += [{"classname": "info_notnull", "origin": "nan 0 0", "targetname": "floor"}]


def hall(entities=()):
    def pulses(style, s, t):
        return ((30, 5, 5), (6, 24, 6), (7, 7, 20), (3, 9, 15))[style]

    def slope(style, s, t):
        return 10 + s * 5, 150 - t * 4, 20 + style * 30

    floor = [Face(rect(2, -128, (-256, -256), (256, 256), 1), "wall", slope, (0, 1)),
             Face(rect(2, -128, (320, -64), (448, 64), 1), "wall", (40, 80, 120), (73,))]
    walls = [
        Face(rect(0, 256, (-256, -128), (0, 0)), "wall", (12, 20, 28)),
        Face(rect(0, 256, (0, -128), (256, 0)), "wall", pulses, (0, 3)),
        Face(rect(0, 256, (-256, 0), (0, 128)), "wall", pulses, (0, 1, 9)),
        Face(rect(0, 256, (0, 0), (256, 128)), "wall", pulses, (0, 3, 9, 63)),
        Face(rect(0, 200, (-40, -100), (40, -40)), "lamp", (30, 30, 30)),
        Face(rect(0, 190, (60, -100), (120, -40)), "{lamp", (30, 30, 30)),
        Face(rect(0, 180, (-140, -100), (-80, -40)), "{fence", (40, 40, 40), scale=8),
        Face(rect(0, 170, (60, 30), (130, 100)), "+0sign", (30, 40, 50)),
        Face(rect(0, 170, (-130, 30), (-60, 100)), "+0sign", (90, 80, 70), (73,)),
    ]
    box = cube((-24, -24, -24), (24, 24, 24), "wall", [(20 + side * 8, 30, 60 - side * 8) for side in range(6)])
    return Map(TEXTURES, [floor + walls, box], splits=(-128,), axis=2, ground=len(floor), contents=[-1, -2], entities=entities)


def dark():
    return Map(TEXTURES, [[Face(rect(0, 200, (-200, -120), (0, 120)), "wall", (30, 30, 30)),
                           Face(rect(0, 200, (0, -120), (200, 120)), "wall", (30, 30, 30), (1,))]])


def plain():
    return Map(TEXTURES, [[Face(rect(0, 200, (-200, -120), (200, 120)), "wall")]])


def style_values(maps, time):
    values = []
    for style in range(64):
        text = maps.get(style, "")
        if not text:
            values.append(1)
            continue
        levels, tick = [ord(letter) - ord("a") for letter in text], time * 10
        now, then = levels[int(tick) % len(levels)], levels[(int(tick) + 1) % len(levels)]
        values.append((now + (then - now if abs(then - now) < 6 else 0) * (tick % 1)) * UNIT)
    return values


class Lamp:
    def __init__(self, key, origin, radius, color=(1, 1, 1), minlight=0, life=1000, decay=0):
        self.key, self.origin, self.radius, self.color = key, origin, radius, color
        self.minlight, self.life, self.decay = minlight, life, decay

    def step(self):
        return " ".join(map(str, (self.key, *self.origin, self.radius, *self.color, self.minlight, self.life, self.decay)))

    def record(self, move=(0, 0, 0), times=0):
        return [origin + shift * times for origin, shift in zip(self.origin, move)] + [self.radius, *self.color, self.minlight, *OMNI]


def view_axes(shot):
    forward, right, up = angle_vectors(shot["angles"])
    return right, up, forward


def beam(entity, spots, shot, weights, coop):
    def numbers(key, default):
        return [float(value) for value in str(entity.get(key, default)).split()]

    origin, (radius,), (strength,), (width,) = (numbers(*pair) for pair in (("origin", 0), ("_shadowlightradius", 300), ("_shadowlightintensity", 10),
                                                                            ("_shadowlightconeangle", 0)))
    if entity["classname"] != "dynamiclight" or not radius or coop and entity.get("spawnflags"):
        return None
    away = dot(sub(origin, shot["origin"]), sub(origin, shot["origin"])) ** 0.5
    near, far = (numbers(f"_shadowlight{edge}fadedistance", 0)[0] for edge in ("start", "end"))
    strength *= weights[entity.get("_shadowlightstyle", 0)] / 10 * (min(max((far - away) / (far - near), 0), 1) if far else 1)
    cone = OMNI
    if width and ("angle" in entity or "target" in entity):
        toward = {-1: (0, 0, 1), -2: (0, 0, -1)}.get(entity.get("angle"), (cos(radians(entity.get("angle", 0))), sin(radians(entity.get("angle", 0))), 0))
        if "target" in entity:
            toward = sub(spots[entity["target"]], origin)
        length, edge = dot(toward, toward) ** 0.5, cos(radians(width))
        cone = [value / length / (1 - edge) for value in toward] + [edge / (edge - 1)]
    return [*origin, radius, *(value * strength for value in numbers("_color", "1 1 1")), 0, *cone] if strength else None


def beams(level, shot, weights, coop=False):
    spots = {entity["targetname"]: [float(value) for value in entity["origin"].split()] for entity in level.entities if "targetname" in entity and entity not in BROKEN}
    found = [beam(entity, spots, shot, weights, coop) for entity in level.entities if entity not in BROKEN]
    return [lamp for lamp in found if lamp and in_view(shot, lamp)]


def in_view(shot, lamp):
    right, up, forward = view_axes(shot)
    offset = sub(lamp[:3], shot["origin"])
    for across, fov in zip((right, up), shot["fov"]):
        for side in (1, -1):
            plane = [forward[axis] * sin(radians(fov / 2)) + side * across[axis] * cos(radians(fov / 2)) for axis in range(3)]
            if dot(plane, offset) < -lamp[3]:
                return False
    return True


def check_lights(name, shot, wanted):
    seen = shot["lights"]
    if len(seen) != len(wanted) or any(abs(a - b) > 1e-3 for left, right in zip(seen, wanted) for a, b in zip(left, right)):
        wrong = next((pair for pair in zip(seen, wanted) if max(abs(a - b) for a, b in zip(*pair)) > 1e-3), None)
        sys.exit(f"{name}: {len(seen)} lights instead of {len(wanted)}, first difference {wrong}")


def check_styles(name, shot, maps, time):
    wanted = style_values(maps, time)
    wrong = [(style, seen, value) for style, (seen, value) in enumerate(zip(shot["styles"], wanted)) if abs(seen - value) > 1e-4]
    if wrong or len(shot["styles"]) != 64:
        sys.exit(f"{name}: style values {wrong} at {time}")
    return wanted


def check_clusters(name, file, shot, lamps):
    cells = array("I", (base / f"{file}.clusters").read_bytes())
    if len(cells) != 32 * 16 * 32 * 2:
        sys.exit(f"{name}: {len(cells)} cluster words")
    axes, slopes = view_axes(shot), [tan(radians(fov / 2)) for fov in shot["fov"]]
    near = min(max(12 / max(slopes), 0.5), 4)
    edges = [near * (FAR / near) ** (z / 32) for z in range(33)]

    def spans(count, slope):
        sides = [(index / count * 2 - 1) * slope for index in range(count + 1)]
        return [[(min(low * near, low * far), max(high * near, high * far)) for low, high in zip(sides, sides[1:])]
                for near, far in zip(edges, edges[1:])]

    def gaps(ranges, at):
        return [max(low - at, at - high, 0) for low, high in ranges]

    across, up, exact, lit = spans(32, slopes[0]), spans(16, slopes[1]), 0, 0
    wanted, unsure = array("Q", bytes(8 * 16384)), array("Q", bytes(8 * 16384))
    for bit, lamp in enumerate(lamps):
        x, y, z = (dot(axis, sub(lamp[:3], shot["origin"])) for axis in axes)
        low, high = (lamp[3] * 0.999 - 0.02) ** 2, (lamp[3] * 1.001 + 0.02) ** 2
        for plane, depth in enumerate(gaps(zip(edges, edges[1:]), z)):
            if depth * depth > high:
                continue
            columns = [gap * gap + depth * depth for gap in gaps(across[plane], x)]
            for row, gap in enumerate(gaps(up[plane], y)):
                start, gap = (plane * 16 + row) * 32, gap * gap
                if gap > high:
                    continue
                for column, other in enumerate(columns):
                    if gap + other < low:
                        wanted[start + column] |= 1 << bit
                    elif gap + other <= high:
                        unsure[start + column] |= 1 << bit
    for index in range(16384):
        mask = cells[index * 2] | cells[index * 2 + 1] << 32
        if (mask ^ wanted[index]) & ~unsure[index]:
            sys.exit(f"{name}: cluster {index % 32} {index // 32 % 16} {index // 512} holds {mask:x} instead of {wanted[index]:x}")
        exact += not unsure[index]
        lit += mask != 0
    if exact < 16384 * 0.9 or not lit:
        sys.exit(f"{name}: only {exact} certain and {lit} lit clusters")
    return lit


swarm = [{"classname": "dynamiclight", "origin": f"{150 + key} {key % 10 * 40 - 180} {key // 10 * 30 - 90}", "_shadowlightradius": 40} for key in range(70)]
rooms = {"hall": (hall(), BSP29), "fans": (hall(FANS + BROKEN), BSP29), "swarm": (hall(swarm), BSP29), "dark": (dark(), BSP2), "plain": (plain(), BSP29)}
setup = ["viewsize 120", "fov 90; fov_adapt 0", "crosshair 0; con_notifytime 0; r_dither 0; r_waterwarp 0; gl_polyblend 0", "vid_width 640; vid_height 480; vid_restart"]
steps, jobs = [*setup], {}
current, styles, lamps, placed, fullbrights = None, {}, {}, [], True


def step(text, job=None, *rest):
    if job:
        jobs[len(steps)] = job, text, *rest
    steps.append(text)


def load(name):
    global current
    current = name
    styles.clear()
    lamps.clear()
    placed.clear()
    step(f"map {name}")
    step(f"dump {name}_dump")


def set_styles(maps):
    styles.update(maps)
    for style, text in maps.items():
        step(f"style {style} {text}")


def light(*args, **options):
    lamp = Lamp(*args, **options)
    lamps[lamp.key] = lamp
    step(f"light {lamp.step()}")


def forget(key):
    del lamps[key]


def look(view):
    step("look " + " ".join(map(str, view)))


def entities():
    level = rooms[current][0]
    return [Entity(level.models[0], lit=None if current == "plain" else True), *placed]


def picture(name, view, shot, lamp_records, weights, bright, scene, things, least):
    wanted = expect(shot, view, things, 32, 24, Lighting(weights, lamp_records, bright))
    actual = read(base / name, shot)
    if not actual:
        level = base / f"{scene}_dump"
        width, height = states[steps.index(f"dump {scene}_dump")]["atlas"][:2]
        parts = {"vertices": [*iter_unpack("<3f4ffI", level.with_name(f"{level.name}.vertices").read_bytes())],
                 "atlas": (width, height, level.with_name(f"{level.name}.atlas").read_bytes())}
        pixels = rasterize(base / name, shot, parts, wanted)
        actual = lambda *pixel: pixels[pixel]
    compare(name, wanted, actual, least)


def check_shot(shot, text, view, maps, known, bright, scene, things, dynamic, least, coop=False):
    name = text.split()[1]
    weights = check_styles(name, shot, maps, shot["time"])
    records = [lamp.record() for lamp in known if dynamic and in_view(shot, lamp.record())]
    records += beams(rooms[scene][0], shot, weights, coop)[:64 - len(records)] if dynamic else []
    check_lights(name, shot, records)
    if records:
        print(f"{name}: {len(records)} of {len(known)} lights in {check_clusters(name, name, shot, records)} clusters", flush=True)
    picture(name, view, shot, records, weights, bright, scene, things, least)


def shoot(name, view=FRONT, dynamic=True, least=250, coop=False):
    look(view)
    for path in range(2):
        step(f"batch {path}")
        step(f"lit {name}_{path}", check_shot, view, {**styles}, [*lamps.values()], fullbrights, current, entities(), dynamic, least, coop)
    step("batch 0")


def check_burst(shot, text, view, maps, lamp, move, scene, things):
    name = text.split()[1]
    if len({frame["time"] for frame in shot["frames"]}) != 3:
        sys.exit(f"{name}: time stood still")
    counts = []
    for times, frame in enumerate(shot["frames"]):
        records = [lamp.record(move, times)]
        check_lights(f"{name} {times}", frame, records)
        check_styles(name, frame, maps, frame["time"])
        counts.append(check_clusters(f"{name} {times}", f"{name}_{times}", shot, records))
    picture(name, view, shot, records, style_values(maps, shot["time"]), True, scene, things, 250)
    print(f"{name}: three frames in flight kept {counts} clusters apart", flush=True)


def burst(name, lamp, move):
    lamps[lamp.key] = lamp
    for path in range(2):
        step(f"batch {path}")
        step(f"burst {name}_{path} {' '.join(map(str, move))} {lamp.step()}", check_burst, FRONT, {**styles}, lamp, move, current, entities())
    step("batch 0")


def check_tick(shot, text, setting, wanted):
    seen = [shot["styles"][style] for style in (*STYLES,)]
    if max(abs(a - b) for a, b in zip(seen, wanted)) > 1e-5 or shot["styles"][7] != 1:
        sys.exit(f"{setting} at {text}: styles {seen} instead of {wanted}")


def check_sample(shot, text, wanted, hit):
    weights = [int(weight * 256 + 1e-3) / 256 for weight in shot["styles"]]
    wanted = wanted(weights)
    for *color, level, surface in shot["samples"]:
        if max(abs(a - b) for a, b in zip(color, wanted)) > 1 or abs(level - sum(wanted) / 3) > 1.5 or (surface > 0) != hit:
            sys.exit(f"{text}: sampled {shot['samples']} instead of {wanted}")


def check_radius(shot, text, start, decay):
    (seen,), life = shot["lights"], shot["time"] - states[start]["time"]
    if not 0 <= seen[3] - (200 - decay * life) <= decay * 0.11:
        sys.exit(f"{text}: radius {seen[3]} after {life}")


def check_gone(shot, text):
    if shot["lights"]:
        sys.exit(f"{text}: {shot['lights']} outlived their time")


def check_glow(shot, text, effects, candles, things):
    wanted = [(height, low, color) for bit, height, low, color in ((DIM, 0, 200, (1, 1, 1)), (BRIGHT, 16, 400, (1, 1, 1)),
                                                                 (CANDLE if candles else 0, 0, 64, (1, 192 / 255, 120 / 255))) if effects & bit]
    if len(shot["lights"]) != bool(wanted):
        sys.exit(f"{text}: {len(shot['lights'])} lights from effects {effects}")
    for (height, low, color), seen in zip(wanted, shot["lights"]):
        lamp = Lamp(0, (200, 60, 20 + height), seen[3], color)
        if not low <= seen[3] < low + 32:
            sys.exit(f"{text}: radius {seen[3]} from effects {effects}")
        check_shot(shot, text, FRONT, {}, [lamp], True, "hall", things, True, 250)


def check_known(shot, text, wanted):
    if shot["known"] != wanted:
        sys.exit(f"{text}: {shot['known']} instead of {wanted}")


def glow(name, candles):
    load("hall")
    look(FRONT)
    step("ask EX_EXTENDED_EF", check_known, candles)
    step("ask EX_NOTHING", check_known, 0)
    step("place 0 progs/fixture.spr 0 200 60 20 0 0 0")
    for effects in (0, CANDLE, 0, DIM, CANDLE | DIM, CANDLE | BRIGHT, 0):
        step(f"glow 0 {effects}")
        step(f"lit {name}{len(steps)}", check_glow, effects, candles, entities())


load("hall")
start_of_uploads = len(steps)
shoot("unlit")
set_styles(STYLES)
settings = {"r_lerplightstyles": "1", "r_flatlightstyles": "0", "r_dynamic": "1"}
for setting, time, values in FIXED:
    step(setting)
    step(f"tick {time}", check_tick, setting, values)
    name = setting.split()[0]
    step(f"{name} {settings[name]}")
for point, shades in (((0, 0, 0), (16, 16)), ((-256, 100, 20), (0, 22.25)), ((40, -120, 0), (18.5, 8.5))):
    s, t = shades
    step("sample " + " ".join(map(str, point)), check_sample, lambda weights, s=s, t=t: [
        (10 + s * 5) * (weights[0] + weights[1]), (150 - t * 4) * (weights[0] + weights[1]), 20 * weights[0] + 50 * weights[1]], True)
step("sample 384 0 0", check_sample, lambda weights: (41.25, 82.5, 123.75), True)
step("sample 600 0 0", check_sample, lambda weights: (0, 0, 0), False)
shoot("styles")
light(1, (200, -60, 40), 180, (1, 0.5, 0.2))
shoot("one")
light(2, (230, 40, 20), 220, (0.2, 0.4, 1), minlight=32)
light(3, (-300, 0, 0), 150)
light(4, (100, 0, -100), 160, (0.3, 1, 0.3))
placed.append(Entity(rooms["hall"][0].models[1], (140, 60, 10), (20, 30, 10), lit=True, bias=-1 / 1024))
step("place 0 *1 0 140 60 10 20 30 10")
shoot("overlap")
light(5, (235, -85, -36), 60, (0, 0.3, 1))
step("hudstyle 0; scr_sbaralpha 1; viewsize 80")
shoot("tilted", (-60, 30, 20, 10, -20, 15))
step("viewsize 120")
light(6, (120, 65, 65), 420)
shoot("capped")
step("r_dynamic 0")
step("lit frozen", lambda shot, text: check_gone(shot, text))
step("r_dynamic 1")
end_of_uploads = len(steps)
step("gl_fullbrights 0")
fullbrights = False
shoot("masked")
step("gl_fullbrights 1")
fullbrights = True
shoot("unmasked")
for key in (2, 3, 4, 5, 6):
    step(f"light {key} 0 0 0 0 0 0 0 0 0 0")
    forget(key)
burst("moving", Lamp(1, (180, -120, 20), 150, (1, 1, 0.5)), (0, 100, 10))
light(1, (180, 0, 20), 200, decay=100)
aged = len(steps) - 1
step("lit aged", check_radius, aged, 100)
step("wait 6")
step("lit older", check_radius, aged, 100)
light(1, (180, 0, 20), 200, life=0.3)
step("wait 8")
step("lit expired", check_gone)
forget(1)
shoot("darkened")
for key in range(1, 65):
    row, column = divmod(key - 1, 8)
    light(key, (120 + key, column * 55 - 190, row * 28 - 90), 30 + key % 7 * 5, (key % 3 / 2, key % 4 / 3, key % 5 / 4))
shoot("crowd")
load("dark")
shoot("switched", least=200)
set_styles({1: "mamamamamama"})
light(5, (170, 60, 0), 130)
shoot("relit", least=200)
load("plain")
step("sample 0 0 0", lambda shot, text: shot["samples"][0][:4] == [255] * 4 or sys.exit(f"unlit map sampled {shot['samples']}"))
light(6, (170, -60, 0), 130, (1, 0.2, 0.2))
shoot("plain", least=200)
load("hall")
light(1, (200, -60, 40), 180, (1, 0.5, 0.2))
step("vid_restart")
shoot("restarted")
load("fans")
set_styles(STYLES)
shoot("fans")
shoot("fans_near", (100, 0, 0, 0, 0, 0))
shoot("fans_tilted", (-60, 30, 20, 10, -20, 15))
light(1, (200, -60, 40), 180, (1, 0.5, 0.2))
shoot("fans_and_one")
step("r_dynamic 0")
step("lit fans_frozen", check_gone)
step("r_dynamic 1")
load("swarm")
for key in range(1, 4):
    light(key, (200, key * 40 - 80, 40), 60, (1, 0, 0))
shoot("swarm")
load("hall")
look(FRONT)
step("lit after_swarm", check_gone)
step("disconnect")
step("maxplayers 2; deathmatch 0; coop 1")
load("fans")
set_styles(STYLES)
shoot("fans_coop", coop=True)
step("disconnect")
step("maxplayers 1; coop 0")
glow("classic", False)
for game, candles in (("mg3", True), ("id1", False), ("mg3", True)):
    step("disconnect")
    step(f"game {game}")
    steps.extend(setup)
    glow(f"{game}_", candles)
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
        sys.exit(output[-6000:] + f"\nlights failed ({result.returncode})")
    if darwin and not bare and "Metal API Validation Enabled" not in output:
        sys.exit(output[-6000:] + "\nran without Metal validation")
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
    "progs.dat": progs((b"progs/player.mdl", b"progs/fixture.spr")),
}
for name, (level, version) in rooms.items():
    files[f"maps/{name}.bsp"] = level.bsp(version)
    if name != "plain":
        files[f"maps/{name}.lit"] = level.lit()

with tempfile.TemporaryDirectory(dir=Path(sys.argv[1]).resolve()) as temp:
    build, base = Path(sys.argv[1]).resolve(), Path(temp) / "id1"
    base.mkdir()
    (base / "pak0.pak").write_bytes(pak(files))
    other = Path(temp) / "mg3"
    other.mkdir()
    (other / "pak0.pak").write_bytes(pak({"progs.dat": progs((b"progs/player.mdl", b"progs/fixture.spr"), EFFECTS)}))
    states = run(steps)
    for path in other.iterdir():
        if path.suffix != ".pak":
            path.rename(base / path.name)
    uploads = {now["writes"] for now in states[start_of_uploads:end_of_uploads]}
    if len(uploads) != 1:
        sys.exit(f"lighting uploaded textures: {sorted(uploads)}")
    with ProcessPoolExecutor(3, get_context("fork")) as pool:
        for _ in pool.map(inspect, jobs):
            pass
    if darwin:
        for name in {text.split()[1][:-2] for job, text, *_ in jobs.values() if job is check_shot}:
            if (base / f"{name}_0.depth").read_bytes() != (base / f"{name}_1.depth").read_bytes():
                sys.exit(f"{name}: the paths drew different depths")
    crowd = [f"light {Lamp(key, (150, key * 6 - 192, key % 9 * 20 - 80), 200).step()}" for key in range(1, 65)]
    timed = [*setup[:-1], "vid_width 1280; vid_height 720; vid_restart", "map hall", "look 0 0 0 0 0 0", "bench", *crowd[:8], "bench",
             *crowd[8:], "bench"]
    reports = [now for text, now in zip(timed, run(timed, True)) if text == "bench"]
    for count, report in zip((0, 8, 64), reports):
        times = "" if not darwin else "".join(
            f", {what} {median(report['paths'][0][what]):.3f} ms ({min(report['paths'][0][what]):.3f}-{max(report['paths'][0][what]):.3f})"
            for what in ("cpu", "gpu"))
        if report["built"]:
            sys.exit(f"{report['built']} pipelines or samplers built while drawing {count} lights")
        print(f"{count} lights at {report['width']}x{report['height']}{times}")
print(f"{len(jobs)} lighting checks passed, {len(uploads)} texture upload count across {end_of_uploads - start_of_uploads} steps")
