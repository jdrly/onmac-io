from concurrent.futures import ProcessPoolExecutor
from copy import copy
from itertools import groupby
import json
from math import cos, radians, sin, tan
from multiprocessing import get_context
import os
from pathlib import Path
from statistics import median
from struct import iter_unpack, pack
import subprocess
import sys
import tempfile

from bsp import BSP2, Face, Map, cross, cube, dot, rect, sub
from fixture import assets, colormap, mdl, pak, progs, tga
from oracle import (CUTOUT_BLEND, FADE, FAR, MIX, REPLACE, SKY_BIT, SKY_MASK, SOLID, SOLID_BLEND, SUM, TEXTURES, VEIL_BIT, WATER, WATER_BLEND, Entity,
                    Lighting, Skybox, angle_vectors, compare, composite, darwin, expect, flat, gather, mixed, palette, rasterize, read, tap)


OPAQUE, READ = [1, 1, 0, 0, 0], [1, 0, 0, 0, 0]
VEILED = [0, SUM, FADE], [1, 0, 0, VEIL_BIT, 0]
SPECIAL = {"sky": ([0, 0, 0], [1, 1, 0, SKY_BIT, 0]), "skybox": ([REPLACE, 0, 0], [0, 0, SKY_BIT, 0, 0]),
           "resolve": ([MIX, 0, 0], [0, 0, VEIL_BIT, 0, VEIL_BIT]), "lines": ([MIX, 0, 0], [0, 0, 0, 0, 0])}
TOLERANCE = 2
SIDE = 6
NAMES = {SOLID: "solid", SOLID_BLEND: "glass", CUTOUT_BLEND: "grate", SKY_MASK: "sky", WATER: "water", WATER_BLEND: "liquid"}
VEILS = "glass", "grate", "liquid", "ghost", "round"
SPOTS = {2: [(0.75, 0.75), (0.25, 0.25)], 4: [(0.375, 0.125), (0.875, 0.375), (0.125, 0.625), (0.625, 0.875)]}
LIQUIDS = "*lava", "*slime", "*tele", "*water"
SHINES = 224, 232, 243, 254
FRONT = 0, 0, 0, 0, 0, 0
HALL, TINTS = (60, 80, 100), [(100, 20, 30), (20, 90, 40), (30, 40, 120), (120, 110, 10), (90, 20, 110), (10, 100, 100)]
BOX = Skybox({"rt": 16, "bk": 32, "lf": 16, "ft": 16, "up": 16, "dn": 16})
TEXTURES.update({"*water": flat(20), "*lava": flat(70), "*slime": flat(45), "*tele": flat(5)})
SKINS = {f"shine{index}": flat(color) for index, color in enumerate(SHINES)}
TEXTURES.update(SKINS)


def tile(axis, at, y, z, texture, light=None, **options):
    return Face(rect(axis, at, (y[0], z[0]), (y[1], z[1])), texture, light, **options)


def hall():
    world = [
        tile(0, 400, (-130, 0), (-100, 100), "wall", HALL), tile(0, 400, (0, 60), (-100, 100), "wall", (110, 60, 20)),
        tile(0, 400, (60, 130), (-100, 100), "sky1", special=True), tile(0, 200, (22, 32), (-40, 40), "wall", (20, 110, 40)),
        tile(0, 330, (-88, 10), (-60, 25), "*water", special=True), tile(0, 300, (-30, 80), (-10, 60), "*lava", special=True),
        tile(0, 270, (-60, 50), (-50, 5), "*slime", special=True),
    ]
    low, high = (-10,) * 3, (10,) * 3
    return Map({name: pixels for name, pixels in TEXTURES.items() if name not in SKINS},
               [world, cube(low, high, "wall", TINTS), cube(low, high, "*tele", TINTS, special=True), cube(low, high, "{fence", TINTS)], splits=(-1000,))


CELLS = [((y, z), SHINES[(y >= 0) + 2 * (z >= 0)]) for y in (-SIDE, 0) for z in (-SIDE, 0)]


def pane(ahead=0, shift=(0, 0)):
    return [Face(rect(0, ahead, (y + shift[0], z + shift[1]), (y + shift[0] + SIDE, z + shift[1] + SIDE)), f"shine{SHINES.index(color)}")
            for (y, z), color in CELLS]


def pane_model(faces):
    points = [point for face in faces for point in face.points]
    low = [min(axis) for axis in zip(*points)]
    skin = bytes((0, *SHINES, 0)[column // 8] for _ in range(32) for column in range(48))
    verts = [(0, SHINES.index(color) * 8 + 12, 16) for _, color in CELLS for _ in range(4)]
    tris = [(1, cell * 4, cell * 4 + b, cell * 4 + b + 1) for cell in range(4) for b in (1, 2)]
    pose = [(*(round((value - least) * 10) for value, least in zip(point, low)), 0) for point in points]
    return mdl((48, 32), [skin], verts, tris, [(0, [pose])], (0.1,) * 3, low)


class Frame:
    def __init__(self, *cells, size=(16, 16), origin=(-8, 8)):
        self.cells, self.size, self.origin = cells, size, origin

    def index(self, column, row):
        return self.cells[(row * 2 // self.size[1] * 2 + column * 2 // self.size[0]) % len(self.cells)]

    def texel(self, column, row):
        index = self.index(column, row)
        return (0, 0, 0, 0) if index == 255 else (*palette(index), 1)

    def data(self):
        width, height = self.size
        return pack("<4i", *self.origin, *self.size) + bytes(self.index(column, row) for row in range(height) for column in range(width))


class Sheet:
    def __init__(self, kind, *frames):
        self.kind, self.frames = kind, frames

    def data(self):
        data = pack("<4siifiiifi", b"IDSP", 1, self.kind, 12, 16, 16, len(self.frames), 0, 0)
        for frame in self.frames:
            if isinstance(frame, Frame):
                data += pack("<i", 0) + frame.data()
                continue
            ends, images = frame
            data += pack("<2i", 1 if ends else 2, len(images)) + pack(f"<{len(images)}f", *(ends or [1] * len(images)))
            data += b"".join(image.data() for image in images)
        return data


MARK = Frame(10, 35, 60, 255)
SHEETS = {
    "stand": Sheet(0, MARK), "face": Sheet(1, Frame(15, 40, 255, 80)), "park": Sheet(2, MARK, Frame(30, 255, 55, 75, size=(16, 32), origin=(-3, 20))),
    "decal": Sheet(3, Frame(75, 50, 25, 255)), "spin": Sheet(4, MARK), "tile": Sheet(2, Frame(12, 33, 54, 75)),
    "cycle": Sheet(2, ((0.2, 0.5, 0.9), [Frame(index) for index in (20, 45, 70)]), (None, [Frame(index * 9 + 4) for index in range(8)])),
}
SECTORS = {180: 0, 135: 1, 90: 2, 45: 3, 0: 4, -45: 5, -90: 6, -135: 7}


class Sprite:
    def __init__(self, name, origin, angles, frame):
        self.name, self.origin, self.angles, self.number = name, origin, angles, frame

    def frame(self, time):
        sheet = SHEETS[self.name]
        frame = sheet.frames[self.number if self.number < len(sheet.frames) else 0]
        if isinstance(frame, Frame):
            return frame
        ends, images = frame
        return images[next(index for index, end in enumerate(ends) if time % ends[-1] < end) if ends else SECTORS[self.angles[1]]]

    def axes(self, eye, view):
        (ahead, right, up), kind, tall = view, SHEETS[self.name].kind, (0, 0, 1)
        if kind < 2:
            ahead = sub(self.origin, eye) if kind else ahead
            length = (ahead[0] ** 2 + ahead[1] ** 2) ** 0.5
            return (ahead[1] / length, -ahead[0] / length, 0), tall
        if kind == 3:
            return angle_vectors(self.angles)[1:]
        roll = radians(self.angles[2]) if kind == 4 else 0
        return (tuple(a * cos(roll) + b * sin(roll) for a, b in zip(right, up)), tuple(b * cos(roll) - a * sin(roll) for a, b in zip(right, up)))

    def hit(self, eye, ray, view, time):
        right, up = self.axes(eye, view)
        normal, offset = cross(right, up), sub(self.origin, eye)
        facing = dot(normal, ray)
        if facing >= 0:
            return None
        distance = dot(normal, offset) / facing
        spot = [ray[axis] * distance - offset[axis] for axis in range(3)]
        frame = self.frame(time)
        across, down = dot(spot, right) - frame.origin[0], frame.origin[1] - dot(spot, up)
        if distance <= 4 or not (0 <= across <= frame.size[0] and 0 <= down <= frame.size[1]):
            return None
        color, key = tap(frame.size, frame.texel, across / frame.size[0], down / frame.size[1])
        return None if color[3] < 0.666 else (distance, (self, key), color[:3])


class Scene:
    def __init__(self, view=FRONT, mode="oit", alphas=(0.5, 0.6, 0.4, 0.7), particles=1, fog=None):
        self.view, self.mode, self.alphas, self.particles, self.fog = view, mode, alphas, particles, fog
        self.actors, self.sprites, self.motes, self.weapon = [], [], [], None

    def round(self):
        return bool(self.motes) and self.particles == 1

    def veiled(self):
        return self.alphas[0] < 1 or bool(self.actors) or self.round()

    def layered(self):
        return self.mode == "oit" and self.veiled()

    def far(self, actor):
        points = [[actor.origin[axis] + sum(actor.axes[row][axis] * point[row] for row in range(3)) for axis in range(3)]
                  for face in actor.faces for point in face.points]
        return -sum(max(min(axis), -max(axis), 0) ** 2 for axis in zip(*points)) if self.mode == "sorted" else 0

    def order(self, layer, owner, texture):
        if layer == 3:
            return layer, owner
        if owner not in self.actors:
            return layer, 0, LIQUIDS.index(texture)
        return layer, 1, self.far(owner), self.actors.index(owner)


def surface(actor):
    texture = actor.faces[0].texture
    return "ghost" if actor.layer == 2 else "liquid" if texture[0] == "*" else "grate" if texture[0] == "{" else "glass"


def fade(lighting, color, square):
    return mixed([value * 255 for value in lighting.fog[:3]], color, 2 ** (-lighting.fog[3] * square))


def tracer(scene, shot):
    view, slope = angle_vectors(scene.view[3:]), tan(radians(shot["fov"][0] / 2))
    near = min(max(12 / tan(radians(max(shot["fov"]) / 2)), 0.5), 4)
    held = scene.weapon and [Entity(scene.weapon.faces, scene.view[:3])]

    def look(eye, ray, entities, lighting):
        distance, key, color, bias, stencil, veils = gather(eye, ray, entities, lighting)
        for sprite in scene.sprites:
            hit = sprite.hit(eye, ray, view, lighting.time)
            if hit and hit[0] < distance + 0.01:
                distance, key, color = hit
                color, bias, stencil = fade(lighting, color, distance * distance * dot(ray, ray)), 0, 0
        for index, (x, y, z, tint) in enumerate(scene.motes if scene.particles else ()):
            offset = sub((x, y, z), eye)
            depth, *middle = (dot(offset, axis) for axis in view)
            size = 0.375 * (1.27 if scene.round() else 1) * max(1 + depth * 0.004, 1.08)
            u, v = ((dot(ray, axis) * depth - at) / size for axis, at in zip(view[1:], middle))
            reach = (u * u + v * v) ** 0.5 if scene.round() else max(abs(u), abs(v))
            if not 4 < depth < distance or reach >= 1:
                continue
            tint = fade(lighting, palette(tint), dot(offset, offset))
            if scene.round():
                rim = (1 - reach) * size / depth / slope * shot["rect"][2] / 2
                veils.append((depth, (index, None if rim > 2.5 else object()), tint, (3, index, None), 0.9 if scene.mode == "oit" else 1))
            else:
                distance, key, color, bias, stencil = depth, index, tint, 0, 0
        color, key = composite(color, key, [veil for veil in veils if veil[0] < distance], lighting.order)
        found, mark, tint, *_ = gather(eye, ray, held) if held else [None] * 3
        if mark and scene.weapon.alpha:
            color, key = mixed(color, tint, scene.weapon.alpha), (key, mark)
        elif mark:
            distance, key, color = found, mark, tint
            bias = distance * 0.7 * (1 - near * (FAR / distance - 1) / (FAR - near))
        return distance, key, color, bias, stencil
    return look


MODES = {"oit": "r_oit 1; r_alphasort 1", "sorted": "r_oit 0; r_alphasort 1", "basic": "r_oit 0; r_alphasort 0"}
CLEAR = 1, 1, 1, 1
LEVEL = hall()
MODELS = {"pane": pane_model(pane()), "gun": pane_model(pane(30, (1, -3)))}
setup = ["viewsize 120", "fov 30; fov_adapt 0", "crosshair 0; con_notifytime 0; r_dither 0; r_waterwarp 0; gl_polyblend 0", "vid_width 640; vid_height 480; vid_restart"]
steps, jobs, twins, shown = [*setup, "map hall", "dump hall", 'sky "box"'], {}, [], None


def step(text, job=None, *rest):
    if job:
        jobs[len(steps)] = job, text, *rest
    steps.append(text)


def numbers(*values):
    return " ".join(f"{value:g}" for value in values)


def begin(**options):
    global shown
    shown = Scene(**options)
    step("empty")
    step(f"{MODES[shown.mode]}; r_particles {shown.particles}; r_drawviewmodel 0")
    step("r_wateralpha {}; r_lavaalpha {}; r_slimealpha {}; r_telealpha {}".format(*shown.alphas))
    step("at 0 fog " + numbers(*(shown.fog or (0, 0, 0, 0))))
    step("look " + numbers(*shown.view))


def put(name, origin, yaw=0, alpha=0, frame=0, roll=0):
    step(f"place {len(shown.actors) + len(shown.sprites)} {name} {numbers(frame, *origin, 0, yaw, roll, alpha)}")
    options = {"origin": origin, "angles": (0, yaw, 0), "alpha": round(alpha * 254) / 254 or None}
    if name.endswith(".spr"):
        shown.sprites.append(Sprite(name[6:-4], origin, (0, yaw, roll), frame))
    elif name[0] == "*":
        shown.actors.append(Entity(LEVEL.models[int(name[1:])], lit=True, bias=-1 / 1024, **options))
    else:
        shown.actors.append(Entity(pane(), layer=2, **options))


def hold(alpha=0):
    shown.weapon = Entity(pane(30, (1, -3)), alpha=round(alpha * 254) / 254 or None)
    step(f"hold progs/gun.mdl 0 {alpha}")
    step("r_drawviewmodel 1")


GLASS = [((225, -8, -12), 0), ((180, 4, -4), 90), ((160, -14, 6), 180), ((140, 6, 10), 270)]
GHOSTS = [(112, 6, -5), (100, 1, 0), (88, 4, 4), (76, -3, 7)]
MOTES = [(depth, (index % 5 - 2) * 0.045 * depth + shift * 0.4, (index * 3 % 7 - 3) * 0.045 * depth + shift * 0.2, index * 6 + shift * 5)
         for index in range(14) for depth, shift in ((24 + index * 1.5, 0), (25 + index * 1.5, 1))]


def crowd(way=1, motes=True, holes=True):
    for origin, yaw in GLASS[::way]:
        put("*1", origin, yaw, 0.5)
    put("*2", (240, -24, 14), alpha=0.6)
    if holes:
        put("*3", (125, -14, -14), alpha=0.7)
    for origin in GHOSTS[::way]:
        put("progs/pane.mdl", origin, alpha=0.4)
    put("progs/tile.spr", (210, 8, -20))
    put(f"progs/{'park' if holes else 'tile'}.spr", (130, -22, 12))
    for mote in MOTES[::way] if motes else ():
        shown.motes.append(mote)
        step("particle " + numbers(*mote))


def shoot(name, time=1, samples=1, least=500):
    scene = copy(shown)
    for path in range(2):
        step(f"batch {path}")
        step(f"still {name}_{path} {time}", check if not path else match, scene, time, samples, least)
    step("batch 0")


def sequence(scene):
    solid = sorted((actor for actor in scene.actors if surface(actor) in ("glass", "grate")), key=scene.far)
    passes = ["solid", *["sprites"] * bool(scene.sprites), *["square"] * (bool(scene.motes) and scene.particles == 2), "sky", "skybox"]
    passes += ["water"] * (scene.alphas[0] == 1)
    veils = ["liquid"] * (scene.alphas[0] < 1 or "liquid" in map(surface, scene.actors))
    veils += sorted({*map(surface, solid)}) if scene.mode == "oit" else [name for name, _ in groupby(map(surface, solid))]
    veils += ["ghost"] * ("ghost" in map(surface, scene.actors)) + ["round"] * scene.round()
    return passes + (["veils", *veils, "resolve"] if scene.layered() else veils) + ["weapon", "held"] * bool(scene.weapon)


def operations(shot):
    for kind, number, *state in shot["order"]:
        if kind == "brush":
            kind = NAMES[shot["draws"][number][5]]
        elif kind == "model":
            kind = "held" if shot["meshes"][number][1] else ("model", "sheer", "ghost")[shot["meshes"][number][0]]
        elif kind == "particles":
            kind = "square" if state[1][0] == REPLACE else "round"
        yield kind, state


def check_order(name, scene, shot):
    seen, layout = [*operations(shot)], int(scene.layered())
    passes, wanted = [key for key, _ in groupby(kind for kind, _ in seen)], sequence(scene)
    if passes != wanted:
        sys.exit(f"{name}: drew {passes} instead of {wanted}")
    for kind, state in seen:
        if kind in ("weapon", "veils"):
            continue
        blended = kind in VEILS or (kind == "held" and scene.weapon.alpha)
        plain = [MIX if blended else REPLACE, 0, 0], READ if blended else OPAQUE
        rules = VEILED if layout and kind in VEILS else SPECIAL.get(kind, plain)
        if state != [2 if rules is VEILED else layout, *rules]:
            sys.exit(f"{name}: {kind} draws with {state} instead of {rules}")


def edges(scene, shot, entities, lighting):
    left, top, width, height = shot["rect"]
    eye, (ahead, right, up) = [value + 1 / 32 for value in scene.view[:3]], angle_vectors(scene.view[3:])
    slopes, look, found = [tan(radians(fov / 2)) for fov in shot["fov"]], tracer(scene, shot), {}

    def see(x, y):
        across, over = (x / width * 2 - 1) * slopes[0], (1 - y / height * 2) * slopes[1]
        return look(eye, [ahead[axis] + right[axis] * across + up[axis] * over for axis in range(3)], entities, lighting)[1:3]

    def sample(x, y):
        color = see(x, y)
        return color if all(see(x + dx, y + dy)[0] == color[0] for dx in (-0.07, 0.07) for dy in (-0.07, 0.07)) else None

    lines = [((0, row + 0.5), (1, 0), width) for row in range(6, height, 23)] + [((column + 0.5, 0), (0, 1), height) for column in range(6, width, 29)]
    for (x, y), (across, down), size in lines:
        marks = [(at, see(x + across * at, y + down * at)[0]) for at in range(1, size, 9)]
        for (low, first), (high, last) in zip(marks, marks[1:]):
            while first != last and high - low > 0.05:
                middle = (low + high) / 2
                low, high = (middle, high) if see(x + across * middle, y + down * middle)[0] == first else (low, middle)
            column, row = int(x + across * low), int(y + down * low)
            samples = first != last and [sample(column + a, row + b) for a, b in SPOTS[shot["sampled"]]]
            if samples and all(samples) and len({key for key, _ in samples}) > 1:
                found[left + column, top + row] = average([color for _, color in samples])
    return found


def average(colors):
    return [sum(channel) / len(colors) for channel in zip(*colors)]


def picture(name, shot):
    width, height = shot["size"]
    rgb = (base / f"{name}.rgb").read_bytes()
    return lambda x, y: rgb[((height - 1 - y) * width + x) * 3:][:3]


def smooth(name, scene, shot, entities, lighting, least):
    spots = SPOTS[shot["sampled"]]
    borders, wanted = edges(scene, shot, entities, lighting), expect(shot, scene.view, entities, 48, 36, lighting, tracer(scene, shot))
    wanted = {pixel: color for pixel, (color, *_) in wanted.items()} | borders
    if darwin:
        actual = picture(name, shot)
    else:
        drawn = rasterize(base / name, shot, hall_scene, [(x + a - 0.5, y + b - 0.5) for x, y in wanted for a, b in spots])

        def actual(x, y):
            return average([drawn[x + a - 0.5, y + b - 0.5][0] for a, b in spots])
    if len(borders) < least:
        sys.exit(f"{name}: only {len(borders)} usable edges")
    for pixel, color in wanted.items():
        if max(abs(a - b) for a, b in zip(color, actual(*pixel))) > 3:
            sys.exit(f"{name}: {'edge' if pixel in borders else 'pixel'} {pixel} is {[*actual(*pixel)]} instead of {color}")
    print(f"{name}: {len(borders)} edges and {len(wanted) - len(borders)} pixels match with {len(spots)} samples", flush=True)


def check_work(name, scene, shot, samples):
    if bool(shot["layered"]) != scene.layered():
        sys.exit(f"{name}: drew {'layered' if shot['layered'] else 'plain'} targets")
    if shot["effects"] != [len(scene.sprites), len(scene.motes) if scene.particles else 0, 0]:
        sys.exit(f"{name}: drew {shot['effects']} sprites, particles and lines")
    fitted = max([1, *(count for count, able in zip((2, 4), shot["supported"]) if able and count <= samples)])
    if shot["sampled"] != fitted:
        sys.exit(f"{name}: {shot['sampled']} samples instead of {fitted}")
    if not darwin:
        check_order(name, scene, shot)


def check(shot, text, scene, time, samples, least):
    name = text.split()[1]
    check_work(name, scene, shot, samples)
    density, *tint = scene.fog or (0, 0, 0, 0)
    fog = *(round(value * 255) / 255 for value in tint), (density * 1.20112241 * 0.85 / 64) ** 2
    lighting = Lighting(time=time, alphas=scene.alphas, sky=BOX, fog=fog, skyfog=0.5 * bool(density), order=scene.order if scene.mode != "oit" else None)
    entities = [Entity(LEVEL.models[0], lit=True), *scene.actors]
    if shot["sampled"] > 1:
        smooth(name, scene, shot, entities, lighting, least)
        return
    pixels = expect(shot, scene.view, entities, 48, 36, lighting, tracer(scene, shot))
    actual = read(base / name, shot)
    if not actual:
        drawn = rasterize(base / name, shot, hall_scene, pixels)
        actual = lambda *pixel: drawn[pixel]
    compare(name, pixels, actual, least)


def match(shot, text, scene, time, samples, least):
    name = text.split()[1]
    other = name[:-1] + "0"
    check_work(name, scene, shot, samples)
    if not darwin:
        first = states[steps.index(f"still {other} {time}")]
        if any(shot[key] != first[key] for key in ("draws", "meshes", "sprites", "points", "order")):
            sys.exit(f"{name}: the paths drew different things")
        return
    if max(abs(a - b) for a, b in zip(*((base / f"{path}.rgb").read_bytes() for path in (name, other)))) > 1:
        sys.exit(f"{name}: the paths drew different colors")
    for what in ("depth", "stencil") if shot["sampled"] == 1 else ():
        if (base / f"{name}.{what}").read_bytes() != (base / f"{other}.{what}").read_bytes():
            sys.exit(f"{name}: the paths drew different {what}")


def check_twins(first, second, same, kept):
    shots = [next(now for text, now in zip(steps, states) if text.startswith(f"still {name}_0 ")) for name in (first, second)]
    if darwin:
        images = [(base / f"{name}_0.rgb").read_bytes() for name in (first, second)]
        images = [zip(*[iter(image)] * 3) for image in images]
    else:
        spots = [(x, y) for x in range(4, 640, 9) for y in range(4, 480, 9)]
        images = [[drawn[spot][0] for spot in spots] for drawn in (rasterize(base / f"{name}_0", shot, hall_scene, spots) for name, shot in zip((first, second), shots))]
        batches = [[[batch[6:] for batch in shot["draws"] if batch[5] == SOLID_BLEND], [mesh[12:] for mesh in shot["meshes"]], shot["points"] and shot["points"][0][1]]
                   for shot in shots]
        for one, two in zip(*batches):
            if one != (two if kept else two[::-1]):
                sys.exit(f"{second}: drew {two} after {one}")
    apart = [max(abs(a - b) for a, b in zip(*pair)) for pair in zip(*images)]
    if max(apart) > TOLERANCE if same else sum(gap > 8 for gap in apart) < len(apart) // 100:
        sys.exit(f"{second}: {sum(gap > TOLERANCE for gap in apart)} pixels differ from {first} by up to {max(apart)}")
    print(f"{second}: {'at most ' if same else ''}{max(apart):.2f} from {first} in {len(apart)} pixels", flush=True)


COLORS = {"brush": (128, 128, 255, 127), "alias": (128, 128, 64, 127), "sprite": (255, 64, 64, 127), "healthy": (255, 0, 0, 127),
          "plain": (255, 255, 255, 127), "linked": (170,) * 4, "focused": (255,) * 4, "both": (127, 63, 127, 127), "outgoing": (63, 63, 127, 127),
          "incoming": (127, 63, 63, 127), "trail": (127, 63, 63, 255)}
TAGGED = [("*1", (150, 0, 0), 0, "gate", "door", "me"), ("*1", (200, -36, 14), 0, "switch", "me", "one"), ("*1", (210, 34, 14), 0, "gateway", "two", "door"),
          ("*1", (220, -12, 32), 0, "lift", "me", "door"), ("*1", (230, 40, -30), 5, "ogre", "three", "four"), ("*1", (230, -40, -30), 0, "wall", "five", "six"),
          ("progs/pane.mdl", (170, 0, -26), 0, "torch", "seven", "eight"), ("progs/tile.spr", (170, 24, -26), 0, "bubble", "nine", "ten")]
SHAPES = {"*1": (11, 11, 11), "progs/pane.mdl": (0, SIDE, SIDE), "progs/tile.spr": (8, 8, 8)}
KINDS = "brush", "brush", "brush", "brush", "healthy", "brush", "alias", "sprite"
TRAIL = [(60, -10, -6), (100, -10, -6), (140, -10, -6), (260, 35, 0)]


def stroke(start, end, color):
    return frozenset(tuple(round(value, 2) for value in point) for point in (start, end)), COLORS[color]


def outline(index, color):
    name, origin, *_ = TAGGED[index]
    corners = [[origin[axis] + SHAPES[name][axis] * (corner >> axis & 1 or -1) for axis in range(3)] for corner in range(8)]
    return [stroke(corners[corner], corners[corner | 1 << axis], color) for corner in range(8) for axis in range(3) if not corner >> axis & 1]


def drawn_lines(name, shot):
    batches = [], []
    for kind, number, *state in shot["order"]:
        if kind == "lines":
            tested = state == [0, [MIX, 0, 0], READ]
            if not tested and state != [0, *SPECIAL["lines"]]:
                sys.exit(f"{name}: lines draw with {state}")
            points = shot["points"][number][1]
            batches[tested].extend((frozenset(tuple(round(value, 2) for value in end[:3]) for end in ends), tuple(ends[0][3:]))
                                   for ends in zip(points[::2], points[1::2]))
    return batches


def nearby(shot, seen, point):
    left, top, width, height = shot["rect"]
    depth, right, up = (dot([value - 1 / 32 for value in point], axis) for axis in angle_vectors(FRONT[3:]))
    x, y = ((side * at / depth / tan(radians(fov / 2)) + 1) * size / 2 for side, at, fov, size in zip((1, -1), (right, up), shot["fov"], (width, height)))
    return [seen(left + int(x) + dx, top + int(y) + dy) for dx in (-1, 0, 1) for dy in (-1, 0, 1)]


def check_lines(shot, text, boxes, links, trail):
    name = text.split()[1]
    lines = [line for index, color in boxes.items() for line in outline(index, color)]
    lines += [stroke(TAGGED[0][1], TAGGED[index][1], color) for index, color in links.items()]
    path = [stroke(TRAIL[0], TRAIL[2], "trail"), stroke(TRAIL[2], TRAIL[3], "trail")] if trail else []
    count = len(lines) + sum(1 if color == "both" else 2 for color in links.values()) + 3 * len(path)
    if shot["effects"][2] != count:
        sys.exit(f"{name}: drew {shot['effects'][2]} lines instead of {count}")
    if not darwin:
        for wanted, seen in zip((lines, path), drawn_lines(name, shot)):
            missing = [line for line in wanted if line not in seen]
            if missing:
                sys.exit(f"{name}: missing lines {missing} in {seen}")
        return
    seen = picture(name, shot)
    for ends, color in lines + path:
        start, end = min(ends), max(ends)
        spots = [mixed(start, end, at / 10) for at in ((1, 3, 4, 6, 7, 9) if color[3] == 255 else ())]
        found = sum(any(max(abs(a - b) for a, b in zip(pixel, color)) < 5 for pixel in nearby(shot, seen, spot)) for spot in spots)
        if found < len(spots) // 2 or (found == len(spots) and start == TRAIL[2]):
            sys.exit(f"{name}: painted {found} of {len(spots)} points from {start} to {end}")


for mode in MODES:
    for way in (1, -1):
        begin(mode=mode)
        crowd(way)
        shoot(f"{mode}_{'crowd' if way == 1 else 'turned'}")
    if mode != "sorted":
        twins.append((f"{mode}_crowd", f"{mode}_turned", mode == "oit", False))
for way in (1, -1):
    begin(mode="sorted")
    crowd(way, False)
    shoot(f"bare_{'crowd' if way == 1 else 'turned'}")
twins.append(("bare_crowd", "bare_turned", True, True))

begin()
crowd()
hold()
shoot("armed")
for setting in ("r_drawentities 0", "r_particles 0", "r_wateralpha 1", "r_lavaalpha 1", "r_slimealpha 1", "r_telealpha 1"):
    step(f"at 0 {setting}")
shown = Scene(alphas=CLEAR, particles=0)
shoot("emptied")
step("r_drawentities 1")
begin(fog=(0.2, 0.2, 0.4, 0.8))
crowd()
hold(0.5)
shoot("foggy")
begin(mode="sorted", fog=(0.2, 0.2, 0.4, 0.8))
crowd()
hold(0.5)
shoot("foggy_sorted")
begin(particles=2)
crowd()
shoot("square")
begin(particles=0)
crowd()
shoot("unlit")
begin(alphas=CLEAR)
for origin, yaw in GLASS:
    put("*1", (-origin[0], *origin[1:]), yaw, 0.5)
put("*2", (-240, -24, 14), alpha=0.6)
put("progs/pane.mdl", (-88, 4, 4), alpha=0.4)
shown.actors.clear()
shoot("behind")

TILTED = 0, 0, 0, 4, -3, 11.25
begin(alphas=CLEAR, view=TILTED)
put("progs/stand.spr", (150, 14, 8))
put("progs/face.spr", (150, -40, 4))
put("progs/park.spr", (160, -5, -28), frame=1)
put("progs/spin.spr", (150, -14, 6), roll=22.5)
put("progs/decal.spr", (400, -60, 20), roll=45)
put("progs/decal.spr", (180, 8, -20), 180)
put("progs/stand.spr", (140, -30, -24), frame=7)
shoot("shapes")
begin(alphas=CLEAR)
put("progs/cycle.spr", (150, 24, 12))
for index, yaw in enumerate(SECTORS):
    put("progs/cycle.spr", (150, 24 - index % 4 * 17, -8 - index // 4 * 18 + 36 * (index == 7)), yaw, frame=1)
for index, time in enumerate((0.1, 0.4, 1.7)):
    shoot(f"cycle{index}", time)

for samples in (4, 2):
    step(f"vid_fsaa {samples}")
    for mode in ("oit", "sorted"):
        begin(mode=mode)
        crowd(holes=False)
        hold()
        shoot(f"smooth{samples}_{mode}", samples=samples, least=60)
step("vid_fsaa 4; vid_width 800; vid_height 600; vid_restart")
begin()
crowd(holes=False)
shoot("smooth_resized", samples=4, least=60)
begin(alphas=CLEAR, particles=0)
shoot("smooth_empty", samples=4, least=25)
step("vid_fsaa 0; vid_width 640; vid_height 480; vid_restart")
begin()
crowd()
shoot("settled")

begin(alphas=CLEAR, particles=0)
for slot, (name, origin, *words) in enumerate(TAGGED):
    put(name, origin)
    step(f"tag {slot} {' '.join(map(str, words))}")
NEAR = {1: "incoming", 2: "outgoing", 3: "both"}
PLAIN = dict(enumerate(KINDS))
for name, setting, boxes, links in (
        ("boxes", "r_showbboxes 1", PLAIN | dict.fromkeys(NEAR, "linked") | {0: "focused"}, NEAR),
        ("near_boxes", "r_showbboxes 2", PLAIN | dict.fromkeys(NEAR, "linked") | {0: "focused"}, NEAR),
        ("pale_boxes", "r_showbboxes -1", dict.fromkeys(PLAIN, "plain") | dict.fromkeys(NEAR, "linked") | {0: "focused"}, NEAR),
        ("outgoing", "r_showbboxes 1; r_showbboxes_links 1", PLAIN | {0: "focused", 2: "linked", 3: "linked"}, {2: "outgoing", 3: "outgoing"}),
        ("unlinked", "r_showbboxes_links 0", PLAIN | {0: "focused"}, {}),
        ("healthy", "r_showbboxes_health 1", {4: "healthy"}, {}),
        ("unhealthy", "r_showbboxes_health -1", {index: kind for index, kind in PLAIN.items() if index != 4} | {0: "focused"}, {}),
        ("filtered", "r_showbboxes_health 0; r_showbboxes_filter wall ogre", {4: "healthy", 5: "brush"}, {}),
        ("exact", "r_showbboxes_filter =gate", {0: "focused"}, {}), ("part", "r_showbboxes_filter gate", {0: "focused", 2: "brush"}, {}),
        ("numbered", "r_showbboxes_filter #1", {}, {}),
        ("unfiltered", "r_showbboxes_filter_clear", PLAIN | {0: "focused"}, {}), ("hidden", "r_showbboxes 0", {}, {})):
    step(setting)
    step(f"still {name} 1", check_lines, boxes, links, False)
step("empty")
step("pointfile")
step("still trail 1", check_lines, {}, {}, True)
main, steps = steps, [*setup[:-1], "vid_width 1280; vid_height 720; vid_restart", "map hall", 'sky "box"']
begin(mode="sorted")
crowd()
for setting in ("r_oit 0", "r_oit 1", "vid_fsaa 4"):
    step(setting)
    step("bench")
steps, timed = main, steps


def inspect(index):
    if index < 0:
        check_twins(*twins[index])
        return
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
        sys.exit(output[-6000:] + f"\nblend failed ({result.returncode})")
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
    "maps/hall.bsp": LEVEL.bsp(BSP2),
    "maps/hall.lit": LEVEL.lit(),
    "maps/hall.pts": "".join(f"{numbers(*point)}\n" for point in TRAIL).encode(),
}
files |= {f"progs/{name}.mdl": data for name, data in MODELS.items()} | {f"progs/{name}.spr": sheet.data() for name, sheet in SHEETS.items()}
files["progs.dat"] = progs(tuple(name.encode() for name in files if name.startswith("progs/") and name not in ("progs/triangle.mdl", "progs/fixture.spr")))
files |= {f"gfx/env/box{side}.tga": tga(BOX.image(side), size) for side, size in BOX.sizes.items()}

with tempfile.TemporaryDirectory(dir=Path(sys.argv[1]).resolve()) as temp:
    build, base = Path(sys.argv[1]).resolve(), Path(temp) / "id1"
    base.mkdir()
    (base / "pak0.pak").write_bytes(pak(files))
    states = run(steps)
    dump = states[steps.index("dump hall")]
    hall_scene = {"vertices": [*iter_unpack("<3f4ffI", (base / "hall.vertices").read_bytes())],
                  "atlas": (*dump["atlas"][:2], (base / "hall.atlas").read_bytes())}
    with ProcessPoolExecutor(3, get_context("fork")) as pool:
        for _ in pool.map(inspect, [*jobs, *range(-len(twins), 0)]):
            pass
    counts = {now["sampled"] for now in states}
    if max(counts) == 1:
        sys.exit("no multisampled view")
    for title, report in zip(("sorted", "layered", "multisampled"), (now for text, now in zip(timed, run(timed, True)) if text == "bench")):
        if report["built"]:
            sys.exit(f"{report['built']} pipelines or samplers built while drawing the {title} hall")
        times = "" if not darwin else "".join(
            f", {what} {median(report['paths'][0][what]):.3f} ms ({min(report['paths'][0][what]):.3f}-{max(report['paths'][0][what]):.3f})"
            for what in ("cpu", "gpu"))
        print(f"{title} at {report['width']}x{report['height']}: {report['paths'][0]['brushes']} brush calls{times}")
print(f"{len(jobs)} views and {len(twins)} reversed orders passed with {sorted(counts)} samples")
