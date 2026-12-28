from concurrent.futures import ProcessPoolExecutor
from copy import copy
import json
from math import cos, floor, pi, radians, sin, tan
from multiprocessing import get_context
import os
from pathlib import Path
from statistics import median
from struct import iter_unpack, pack, unpack
import subprocess
import sys
import tempfile

from bsp import BSP2, Face, Map, cross, dot, rect, sub
from fixture import assets, colormap, lmp, md3, mdl, pak, progs, tga
import md5
from oracle import (CLEAR, FAR, TEXTURES, Entity, Lighting, add_lights, angle_vectors, compare, composite, cone_at, darwin, expect, facing_light, gather, mixed, palette,
                    rasterize, read)


AXES = [(-1, 0, 0), (1, 0, 0), (0, -1, 0), (0, 1, 0), (0, 0, -1), (0, 0, 1)]
MDL_NORMALS = 143, 52, 104, 32, 84, 5
MD3_NORMALS = (64, 128), (64, 0), (64, 191), (64, 64), (128, 0), (0, 0)
WIDTH, HEIGHT = 48, 32
SCALE, ORIGIN = (0.25, 0.2, 0.15), (-32, -25, -18)
STRIPS = {-400: (60, 80, 100), 12: (110, 50, 20), 200: (3, 2, 1)}
HOLEY = 1 << 14


def strip(y):
    return next(light for low, light in reversed(STRIPS.items()) if y >= low)


class Image:
    def __init__(self, rgba, width=WIDTH, height=HEIGHT, glow=None):
        self.width, self.height, self.rgba, self.glow = width, height, rgba, glow
        self.clear = any(alpha != 255 for *_, alpha in rgba)


def fix_edges(rgba):
    fixed = []
    for at, texel in enumerate(rgba):
        if not texel[3]:
            row, column = divmod(at, WIDTH)
            near = [rgba[(row + down) % HEIGHT * WIDTH + (column + across) % WIDTH] for down in (-1, 0, 1) for across in (-1, 0, 1)]
            near = [other[:3] for other in near if other[3]]
            texel = (*(sum(channel) // len(near) for channel in zip(*near)), 0) if near else (0, 0, 0, 0)
        fixed.append(texel)
    return fixed


def indexed(pixels, holey=False, fullbrights=True, colors=None):
    if colors is not None:
        ramps = {16: (colors >> 4) * 16, 96: (colors & 15) * 16}

        def dye(index):
            low = ramps.get(index & ~15)
            return index if low is None else low + (index & 15 if low < 128 else 15 - (index & 15))
        return Image([(*palette(dye(index)), 255) for index in pixels])
    bright = fullbrights and max(value for value in pixels if value < 255) >= 224
    if not holey:
        return Image([(*palette(index), 0 if bright and index >= 224 else 255) for index in pixels])
    base = [(0, 0, 0, 0) if index == 255 else (0, 0, 0, 255) if bright and index >= 224 else (*palette(index), 255) for index in pixels]
    glow = [(0, 0, 0, 0) if index == 255 else (*palette(index), 255) if index >= 224 else (0, 0, 0, 255) for index in pixels]
    return Image(fix_edges(base), glow=fix_edges(glow) if bright else None)


def paint(pick):
    return [pick(row // 16 * 3 + column // 16, row % 16 // 8 * 2 + column % 16 // 8) for row in range(HEIGHT) for column in range(WIDTH)]


def indices(shift, bright=False):
    return bytes(paint(lambda face, part: 0 if not face + part else 224 + face if bright and part == 3 else (face * 23 + part * 41 + shift) % 220 + 1))


def colors(shift, alpha=255):
    return paint(lambda face, part: (40 + face * 31, 60 + part * 47, (shift * 53 + face * 17) % 256, 255 if part % 2 else alpha))


class Mesh:
    def __init__(self, tris, uvs, skins):
        self.tris, self.uvs, self.skins = tris, uvs, skins


class Model:
    def __init__(self, meshes, poses, frames, holey=False, md3=False, bones=None):
        self.meshes, self.poses, self.frames, self.holey, self.md3, self.bones = meshes, poses, frames, holey, md3, bones

    def bounds(self):
        points = [point for pose in self.poses for mesh in pose for point, _ in mesh]
        return [[pick(axis) for axis in zip(*points)] for pick in (min, max)]

    def firsts(self):
        firsts, count = [], 0
        for interval, poses in self.frames:
            firsts.append([count, len(poses), unpack("<f", pack("<f", 0.1 if self.md3 or self.bones else interval))[0]])
            count += len(poses)
        return firsts


def block(low, high, turn=0):
    return [(point, (axis * 2 + side + turn) % 6) for axis in range(3) for side in range(2)
            for point in rect(axis, (low, high)[side][axis], *([corner[other] for other in range(3) if other != axis] for corner in (low, high)),
                              1 if side else -1)]


BLOCK_UVS = []
for index, (point, _) in enumerate(block((0, 0, 0), (1, 1, 1))):
    face = index // 4
    across, down = (point[axis] for axis in range(3) if axis != face // 2)
    BLOCK_UVS.append((face % 3 * 16 + 1 + 13 * across, face // 3 * 16 + 1 + 13 * down))
BLOCK_TRIS = [tuple(face * 4 + corner for corner in corners) for face in (3, 0, 5, 1, 4, 2) for corners in ((0, 1, 2), (0, 2, 3))]
STANCES = [((60, 60, 60), (200, 180, 190), 0), ((80, 40, 90), (180, 220, 250), 1), ((40, 80, 30), (210, 150, 160), 0),
           ((70, 70, 70), (170, 200, 230), 3), ((90, 50, 40), (220, 170, 180), 2)]


def quake(skins, holey=False, flags=0, ahead=0, frames=((0, (0,)), (0, (1,)), (0.2, (2, 3, 4)))):
    origin = ORIGIN[0] + ahead, *ORIGIN[1:]
    poses = [[((120, 120, 120), 0), *block(low, high, turn)] for low, high, turn in (STANCES[pose] for _, group in frames for pose in group)]
    verts = [(0, 0, 0), *((int(at >= 20), s - 24 if at >= 20 else s, t) for at, (s, t) in enumerate(BLOCK_UVS))]
    tris = [(int(min(tri) < 20), *(corner + 1 for corner in tri)) for tri in BLOCK_TRIS]
    raw = [[(*point, MDL_NORMALS[normal]) for point, normal in pose] for pose in poses]
    groups, first = [], 0
    for interval, group in frames:
        groups.append((interval, raw[first:first + len(group)]))
        first += len(group)
    data = mdl((WIDTH, HEIGHT), skins, verts, tris, groups, SCALE, origin, flags | HOLEY * holey)

    def places(pose):
        return [(tuple(value * scale + shift for value, scale, shift in zip(point, SCALE, origin)), AXES[normal]) for point, normal in pose]
    animated = []
    for skin in skins:
        images = [skin] if isinstance(skin, bytes) else skin
        shown = [images[max(at for at in range(len(images)) if at % 4 == slot)] if len(images) > slot else None for slot in range(4)]
        animated.append([shown[slot] or shown[slot % len(images)] for slot in range(4)])
    mesh = Mesh(BLOCK_TRIS, BLOCK_UVS, animated)
    return data, Model([mesh], [[places(pose)[1:]] for pose in poses], frames, holey)


def decode(normal):
    tilt, turn = (value * 2 * pi / 255 for value in normal)
    return cos(turn) * sin(tilt), sin(turn) * sin(tilt), cos(tilt)


def replacement(parts, stances, ahead=0):
    surfaces, meshes = [], []
    poses = [[] for _ in stances]
    for part, (name, skins) in enumerate(parts):
        raw = []
        for pose, (size, lift, turn) in enumerate(stances):
            low, high = (ahead - size, -size, -18 + part * 24 + lift), (ahead + size, size, 2 + part * 24 + lift)
            corners = block([value * 64 for value in low], [value * 64 for value in high], turn)
            raw.append([(0, 0, 0, 0, 0), *((*point, *MD3_NORMALS[normal]) for point, normal in corners)])
            poses[pose].append([(tuple(value / 64 for value in point), decode(MD3_NORMALS[normal])) for point, normal in corners])
        uvs = [(0, 0), *(((s + 0.25) / WIDTH, (t + 0.25) / HEIGHT) for s, t in BLOCK_UVS)]
        surfaces.append((name, [[corner + 1 for corner in tri] for tri in BLOCK_TRIS], uvs, raw))
        meshes.append(Mesh(BLOCK_TRIS, BLOCK_UVS, skins))
    return md3(surfaces), Model(meshes, poses, [(0, (pose,)) for pose in range(len(stances))], md3=True)


JOINTS = [("origin", -1, (0, 0, 0), (0, 0, 0)), ("spine", 0, (0, 0, -8), (0.1, -0.2, 0.3)), ("chest", 1, (0, 1, 4), (-0.3, 0.1, 0.5)),
          ("mount", 2, (4, 6, 8), (0.2, 0.6, -0.1)), ("launcher", 3, (8, 9, 12), (0.5, -0.5, -0.5)), ("head", 2, (1, -2, 20), (0, 0.3, -0.6)),
          ("arm", 2, (-3, -9, 14), (0.4, 0.4, 0.4))]
MOVED = [("origin", None), ("spine", "origin"), ("chest", "spine"), ("head", "chest"), ("launcher", "chest"), ("arm", "chest")]
STILL = {}
CROUCH = {"origin": ((2, 0, 1), (0, 0, 0.1)), "chest": ((1, -2, 2), (0.15, 0.1, 0)), "head": ((0, 2, 1), (0, 0.2, 0.1)), "launcher": ((3, 1, -2), (0.2, 0, 0.1)),
          "arm": ((-2, -2, 1), (0, 0.1, -0.2))}
REACH = {"spine": ((0, 1, 2), (0, -0.1, 0.1)), "chest": ((-2, 1, 1), (-0.1, 0, 0.15)), "head": ((2, 0, 3), (0.1, 0, -0.2)), "launcher": ((-1, 4, 2), (0, 0.25, 0)),
         "arm": ((1, -3, 2), (0.2, 0, 0.1))}
TWIST = {"origin": ((0, 0, 3), (0, 0, -0.3)), "chest": ((2, 2, 0), (0.1, -0.2, 0)), "head": ((-2, 0, 2), (-0.2, 0.1, 0)), "launcher": ((2, 0, 3), (0, 0, 0.3))}
LIGHT = {0: (("spine", 1),), 1: (("spine", 0.6), ("arm", 0.4)), 2: (("chest", 0.5), ("mount", 0.3), ("spine", 0.2)),
         3: (("chest", 0.4), ("arm", 0.3), ("launcher", 0.2), ("mount", 0.1))}
HEAVY = "head", "chest", "mount", "arm", "launcher", "spine"


def skeleton(shaders, skins, stances=(STILL, CROUCH, REACH), holey=False, ahead=0):
    joints = [(name, parent, (spot[0] + ahead, *spot[1:]), quat) for name, parent, spot, quat in JOINTS]
    names = [name for name, *_ in joints]
    bind = {name: (spot, md5.full(quat)) for name, _, spot, quat in joints}
    movers = [name for name, _ in MOVED]
    moving = [(name, movers.index(parent) if parent else -1, 63, (0, 0, 0), (0, 0, 0)) for name, parent in MOVED]
    frames = []
    for stance in stances:
        frames.append([])
        for name, parent in MOVED:
            spot, quat = md5.join(md5.undo(bind[parent]), bind[name]) if parent else bind[name]
            shift, bow = stance.get(name, ((0, 0, 0), (0, 0, 0)))
            spot, quat = md5.join((spot, quat), (shift, md5.full(bow)))
            frames[-1].append((*spot, *(value * (-1 if quat[3] > 0 else 1) for value in quat[:3])))
    surfaces, meshes = [], []
    for part, (shader, images) in enumerate(zip(shaders, skins)):
        verts = []
        for (point, _), (s, t) in zip(block((ahead - 12, -12, -18 + part * 24), (ahead + 12, 12, 2 + part * 24)), BLOCK_UVS):
            corner = (point[0] > ahead) + 2 * (point[1] > 0) + 4 * (point[2] > -8 + part * 24)
            shares = [(HEAVY[(slot + corner) % 6], (0.3, 0.2, 0.1, 0.12, 0.2, 0.08)[slot]) for slot in range(6)] if part else LIGHT[corner % 2 + corner // 4 * 2]
            verts.append((((s + 0.5) / WIDTH, (t + 0.5) / HEIGHT),
                          [(names.index(name), share, md5.place(md5.undo(bind[name]), point)) for name, share in shares]))
        surfaces.append(md5.Surface(shader, verts, BLOCK_TRIS))
        meshes.append(Mesh(BLOCK_TRIS, BLOCK_UVS, images))
    bones = md5.Skeleton(joints, moving, frames, surfaces)
    poses = []
    for pose in bones.poses():
        poses.append([])
        for surface in surfaces:
            poses[-1].append([(md5.skin(pose, influences), md5.turn(bones.bind, pose, influences, normal)[0])
                              for (_, influences), normal in zip(surface.kept(), surface.normals(bones.bind), strict=True)])
    return (bones.mesh(), bones.anim()), Model(meshes, poses, [(0, (pose,)) for pose in range(len(stances))], holey, bones=bones)


SKINS = [indices(3), [indices(30), indices(60, True)], [indices(shift, shift == 90) for shift in (80, 90, 100, 110)],
         [indices(120), indices(130), indices(140)], [indices(shift) for shift in (150, 160, 170, 180, 190, 200)]]
HOLES = bytes(paint(lambda face, part: 255 if part == 0 else 230 if face == 0 and part == 3 else 50 + face * 9 if face % 2 else 20 + face * 15))
CLOTH = bytes(paint(lambda face, part: (0 if not face else 5, 17 + face, 97 + face * 2, 226)[part]))
PAINTS = {name: Image(colors(shift)) for shift, name in enumerate(("twin_body", "twin_body_b", "twin_head", "twin_red", "gun", "metal", "far", "near"))}
PAINTS["glass_0"], PAINTS["glass_1"] = Image(colors(9, 90)), Image(colors(12, 200))
SHINE = paint(lambda face, part: (0, 90, 60, 255) if part == 2 else (0, 0, 0, 255))
PAINTS["glass_0"].glow = PAINTS["glass_1"].glow = SHINE
for shift, name in enumerate(("body_00_00", "body_00_01", "body_01_00", "head_00_00", "head_00_01", "head_01_00", "claw_00_00", "talon_00_00",
                              "web_00_00", "net_00_00"), 13):
    PAINTS[name] = Image(colors(shift))
PAINTS["web_01_00"], PAINTS["net_01_00"] = (Image(fix_edges(colors(shift, 0))) for shift in (4, 6))
PAINTS["body_00_00"].glow = PAINTS["body_00_01"].glow = SHINE
STANDING = [(12, 0, 0), (17, 6, 1), (9, -4, 4)]

old = {name: quake(skins, **options) for name, skins, options in (
    ("guard", SKINS, {}), ("twin", SKINS[:1], {"flags": 64}), ("holey", [HOLES], {"holey": True}), ("glass", [indices(70)], {}),
    ("broken", [indices(45)], {}), ("flame", [indices(200, True)], {}), ("gun", [indices(15)], {"ahead": 40}), ("player", [CLOTH, indices(77)], {}),
    ("low", [indices(25)], {}), ("high", [indices(35)], {}), ("ogre", [indices(65)], {}), ("claw", [indices(75)], {"ahead": 40}),
    ("web", [indices(85)], {"holey": True}))}
new = {name: replacement(parts, STANDING, 30 * (name == "gun")) for name, parts in (
    ("twin", [("body", [[PAINTS["twin_body"], PAINTS["twin_body_b"]] * 2, [PAINTS["twin_red"]] * 4]),
              ("head", [[PAINTS["twin_head"]] * 4, [PAINTS["twin_red"]] * 4])]),
    ("glass", [("glass", [[PAINTS["glass_0"], PAINTS["glass_1"]] * 2])]),
    ("gun", [("gun", [[PAINTS["gun"]] * 4])]),
    ("player", [("metal", [[PAINTS["metal"]] * 4]), ("cloth", [[CLOTH] * 4])]),
    ("low", [("far", [[PAINTS["far"]] * 4])]), ("high", [("near", [[PAINTS["near"]] * 4])]))}
new["player"][1].meshes.reverse()
for pose in new["player"][1].poses:
    pose.reverse()
OGRE = [[[PAINTS[f"{part}_00_00"], PAINTS[f"{part}_00_01"]] * 2, [PAINTS[f"{part}_01_00"]] * 4] for part in ("body", "head")]
boned = {"ogre": skeleton(("body", "head"), OGRE), "claw": skeleton(("claw", "talon"), [[[PAINTS["claw_00_00"]] * 4], [[PAINTS["talon_00_00"]] * 4]], ahead=40),
         "web": skeleton(("web", "net"), [[[PAINTS[f"{part}_0{skin}_00"]] * 4 for skin in range(2)] for part in ("web", "net")], holey=True),
         "player": skeleton(("cloth", "claw"), [[[CLOTH] * 4], [[PAINTS["claw_00_00"]] * 4]])}
reboned = skeleton(("body", "head"), OGRE, (REACH, TWIST, CROUCH))


class Actor:
    def __init__(self, name, frame=0, origin=(0, 0, 0), angles=(0, 0, 0), alpha=0, skin=0, scale=0, colors=None, weapon=False, player=False):
        self.name, self.frame, self.origin, self.angles, self.skin, self.scale = name, frame, origin, angles, skin, scale or 1
        self.alpha, self.colors, self.weapon, self.player = alpha and round(alpha * 254) / 254, colors, weapon, player
        self.moved, self.wide, self.push = None, 1, (0, 0, 0)


class Look:
    fullbrights, overbright, lerp, still, dyed, enhanced, high, order = True, True, 1, (), True, True, False, ("md3", "md5")


def choose(name, look):
    if name in ("high", "ogre") and look.high and look.enhanced:
        return (modded if name == "high" else reboned)[1]
    for kind in look.order if look.enhanced else ():
        if name in (new if kind == "md3" else boned):
            return (new if kind == "md3" else boned)[name][1]
    return old[name][1]


def pose_at(model, actor, look, times):
    frame = actor.frame if 0 <= actor.frame < len(model.frames) else 0
    first, count, interval = model.firsts()[frame]
    now = times[-1]
    if not look.lerp or (look.lerp != 2 and actor.name in look.still):
        pose = first + (int(now / interval) % count if count > 1 else 0)
        return pose, pose, 0
    if count > 1:
        shown, before, start = None, None, None
        for time in times:
            pose = first + int(time / interval) % count
            if pose != shown:
                before, shown, start = shown, pose, time
        if before is None:
            sys.exit(f"{actor.name}: no known pose before {now}")
        return before, shown, min((now - start) / interval, 1)
    if not actor.moved or actor.moved[1] == frame:
        return first, first, 0
    blend = min((now - actor.moved[0]) / 0.1, 1)
    return model.firsts()[actor.moved[1]][0], first, blend


def stand(actor, now):
    if not actor.moved:
        return actor.origin, actor.angles
    start, _, origin, angles = actor.moved
    blend = min((now - start) / 0.1, 1)
    turns = [(new - old + 180) % 360 - 180 for old, new in zip(angles, actor.angles)]
    return mixed(origin, actor.origin, blend), [old + turn * blend for old, turn in zip(angles, turns)]


def light_at(actor, look, lights):
    light = [*strip(actor.origin[1])]
    for x, y, z, radius, red, green, blue, _, *cone in lights:
        offset = sub(actor.origin, (x, y, z))
        reach = radius - dot(offset, offset) ** 0.5
        if reach > 0:
            reach *= cone_at(cone, offset)
            light = [value + reach * color for value, color in zip(light, (red, green, blue))]
    missing = (72 if actor.weapon else 24 if actor.player else 0) - sum(light)
    if missing > 0:
        light = [value + missing / 3 for value in light]
    if look.overbright:
        if sum(light) > 288:
            light = [value * 288 / sum(light) for value in light]
    elif actor.name == "flame" and look.fullbrights:
        light = [256] * 3
    return [value / 200 for value in light]


class Solid:
    def __init__(self, tri, uvs, lights, image, mode, holey, veil, mipped):
        self.a, b, c = tri
        self.b, self.c = sub(b, self.a), sub(c, self.a)
        self.normal = cross(self.c, self.b)
        self.uvs, self.lights, self.image, self.mode, self.holey, self.veil, self.mipped = uvs, lights, image, mode, holey, veil, mipped
        self.density = max(abs(a - b) / dot(side, side) ** 0.5 for side, uv in ((self.b, uvs[1]), (self.c, uvs[2])) for a, b in zip(uv, uvs[0]))

    def hit(self, start, ray):
        facing = dot(self.normal, ray)
        if not facing or facing > 0 and self.mode == "solid":
            return None
        offset = sub(start, self.a)
        distance = -dot(self.normal, offset) / facing
        if distance <= 4:
            return None
        point = [offset[axis] + ray[axis] * distance for axis in range(3)]
        size = dot(self.normal, self.normal)
        v, u = dot(cross(point, self.b), self.normal) / size, dot(cross(self.c, point), self.normal) / size
        return (distance, (1 - u - v, u, v)) if min(u, v, 1 - u - v) >= 0 else None

    def blurred(self, s, t, ray, distance, focal):
        if not self.mipped:
            return False
        steep = abs(dot(self.normal, ray)) / (dot(self.normal, self.normal) * dot(ray, ray)) ** 0.5
        reach = 2 * self.density * distance / focal / steep
        if reach < 1.5:
            return False
        near = [floor(t + down * reach / 2) % HEIGHT * WIDTH + floor(s + across * reach / 2) % WIDTH for across in range(-2, 3) for down in range(-2, 3)]
        return reach > 8 or len({self.image.rgba[at] for at in near}) > 1

    def shade(self, weights, ray, distance, focal):
        s, t = (sum(weight * uv[axis] for weight, uv in zip(weights, self.uvs)) for axis in range(2))
        texels, glows, image = [], [], self.image
        for column, across in ((floor(s), 1 - s % 1), (floor(s) + 1, s % 1)):
            for row, down in ((floor(t), 1 - t % 1), (floor(t) + 1, t % 1)):
                at = row % image.height * image.width + column % image.width
                texels.append((image.rgba[at], across * down))
                glows.append(image.glow[at] if image.glow else (0, 0, 0))
        color = [sum(texel[channel] * weight for texel, weight in texels) for channel in range(4)]
        if self.holey and color[3] < 0.666 * 255:
            return None
        key = {texel[:3 if self.holey else 4] for texel, _ in texels}, {glow[:3] for glow in glows}
        veil = 1 if self.holey else color[3] / 255
        lit = [sum(weight * light[channel] for weight, light in zip(weights, self.lights)) for channel in range(3)]
        result = [min(255, value * (1 - veil) + value * light * veil + extra) for value, light, extra in zip(color, lit, glows[0])]
        return result, (color[3] / 255 if self.veil else 1), object() if len(key[0]) > 1 or len(key[1]) > 1 or self.blurred(s, t, ray, distance, focal) else (*key[0], *key[1])


def build(actor, look, times, lights):
    model = choose(actor.name, look)
    now = times[-1]
    first, second, blend = pose_at(model, actor, look, times)
    origin, (pitch, yaw, roll) = stand(actor, now)
    axes = angle_vectors((-pitch, yaw, roll))
    axes = axes[0], tuple(-value for value in axes[1]), axes[2]
    if actor.weapon:
        origin = [origin[axis] + actor.push[0] * axes[0][axis] - actor.push[1] * axes[1][axis] + actor.push[2] * axes[2][axis] for axis in range(3)]
    base, limit = light_at(actor, look, lights), 2 if look.overbright else 1
    toward = [(axis[0] + axis[2]) / 2 ** 0.5 for axis in axes]
    solids = []
    for part, mesh in enumerate(model.meshes):
        corners, lit = [], []
        for (old_point, old_normal), (new_point, new_normal) in zip(model.poses[first][part], model.poses[second][part]):
            x, y, z = (value * stretch * actor.scale for value, stretch in zip(mixed(old_point, new_point, blend), (1, actor.wide, actor.wide)))
            corners.append(tuple(origin[axis] + axes[0][axis] * x + axes[1][axis] * y + axes[2][axis] * z for axis in range(3)))
            strength = facing_light(old_normal, toward) * (1 - blend) + facing_light(new_normal, toward) * blend
            lit.append([min(max(value * strength, 0), 1) * limit if limit == 2 else min(max(value * strength, 0), 1) for value in base])
        skin = mesh.skins[actor.skin if actor.skin < len(mesh.skins) else 0]
        image = skin[int(now * 10) & 3]
        dyed = actor.colors if part == 0 and look.dyed else None
        if isinstance(image, bytes):
            pixels = skin[0] if dyed is not None else image
            image = indexed(pixels, model.holey, look.fullbrights and not (model.md3 or model.bones), dyed)
            if model.bones and dyed is None:
                image = Image([(0, 0, 0, 255) if index >= 224 else (*palette(index), 255) for index in pixels])
            if (model.md3 or model.bones) and look.fullbrights:
                image.glow = [palette(index) if index >= 224 else (0, 0, 0) for index in pixels]
        elif image.glow and not look.fullbrights:
            image = Image(image.rgba)
        mode = "ghost" if 0 < actor.alpha < 1 else "sheer" if (model.md3 or model.bones) and image.clear else "solid"
        solids += [Solid([corners[at] for at in tri], [mesh.uvs[at] for at in tri], [lit[at] for at in tri], image, mode, model.holey, model.md3,
                         model.md3 or model.bones)
                   for tri in mesh.tris]
    center = [sum(solid.a[axis] for solid in solids) / len(solids) for axis in range(3)]
    reach = max(dot(offset, offset) for solid in solids for corner in (solid.a, [a + b for a, b in zip(solid.a, solid.b)],
                                                                        [a + c for a, c in zip(solid.a, solid.c)])
                for offset in [sub(corner, center)]) ** 0.5
    return actor, solids, center, reach * 1.01


def tracer(shot, built):
    slope = max(tan(radians(fov / 2)) for fov in shot["fov"])
    near, focal = min(max(12 / slope, 0.5), 4), shot["rect"][2] / 2 / slope
    order = {"solid": 0, "sheer": 1, "ghost": 2}
    counts = dict.fromkeys(range(len(built)), 0)

    def look(origin, ray, entities, lighting):
        nearest, key, color, bias, stencil, veils = gather(origin, ray, entities, lighting)
        length, hits = dot(ray, ray), []
        for number, (actor, solids, center, reach) in enumerate(built):
            offset = sub(center, origin)
            along = dot(offset, ray)
            if dot(offset, offset) - along * along / length > reach * reach:
                continue
            for solid in solids:
                hit = solid.hit(origin, ray)
                if hit:
                    hits.append((actor.weapon, order[solid.mode], number, hit, solid))
        limit, sheer = nearest, {hit[2] for hit in hits if hit[1] == 1}
        held, shown = False, {}
        for weapon, _, number, (distance, weights), solid in sorted(hits, key=lambda hit: hit[:3]):
            if weapon and held != weapon:
                color, key = composite(color, key, [veil for veil in veils if veil[0] <= nearest], lighting.order)
                limit, held = float("inf"), weapon
            if distance > limit:
                continue
            shaded = solid.shade(weights, ray, distance, focal)
            if not shaded:
                continue
            tint, alpha, skin = shaded
            if lighting.fog[3]:
                tint = mixed([value * 255 for value in lighting.fog[:3]], tint, 2 ** (-lighting.fog[3] * distance * distance * length))
            shown = {number} if solid.mode == "solid" else {*shown, number}
            if solid.mode == "solid":
                color, key = tint, (id(solid), skin)
            elif solid.mode == "ghost" and not weapon:
                veils.append((distance, (id(solid), skin), tint, (2, number), alpha * built_alpha(solid)))
            else:
                color, key = mixed(color, tint, alpha * (built_alpha(solid) if solid.mode == "ghost" else 1)), (key, id(solid), skin)
            if solid.mode != "ghost":
                nearest, limit, bias = distance, distance, 0
                if weapon:
                    bias = distance * 0.7 * (1 - near * (FAR / distance - 1) / (FAR - near))
        if not held:
            color, key = composite(color, key, [veil for veil in veils if veil[0] <= nearest], lighting.order)
        for number in shown:
            counts[number] += 1
        return nearest, key if len(sheer) < 2 else object(), color, bias, stencil

    alphas = {id(solid): actor.alpha for actor, solids, *_ in built for solid in solids}

    def built_alpha(solid):
        return alphas[id(solid)]
    return look, counts


def hall(entities=()):
    floors = [Face(rect(2, -60, (-100, low), (600, high), 1), "wall", light) for (low, light), high in zip(STRIPS.items(), (12, 200, 400))]
    walls = [Face(rect(0, 400, (-400, -200), (-130, 200)), "sky1", special=True), Face(rect(0, 400, (-130, -200), (130, 200)), "wall", (70, 70, 90)),
             Face(rect(0, 400, (130, -200), (400, 200)), "*water", special=True)]
    return Map(TEXTURES, [floors + walls], splits=(-60,), axis=2, ground=len(floors), contents=[-1, -2], entities=entities)


TEXTURES["*water"] = bytes(20 + (x // 16) * 6 + (y // 16) * 17 for y in range(64) for x in range(64))
room = hall()
modded = quake([indices(99)])
setup = ["viewsize 120", "fov 90; fov_adapt 0", "crosshair 0; con_notifytime 0; r_dither 0; r_waterwarp 0; gl_polyblend 0", "vid_width 640; vid_height 480; vid_restart"]
steps, jobs, cast, chain = [*setup], {}, {}, []
look, weapon = Look(), None


def step(text, job=None, *rest):
    if job:
        jobs[len(steps)] = job, text, *rest
    steps.append(text)
    return len(steps) - 1


def numbers(*values):
    return " ".join(f"{value:g}" for value in values)


def load(name="hall"):
    global weapon
    cast.clear()
    weapon = None
    step(f"map {name}")
    step("dump room")


def place(slot, name, origin, angles=(0, 0, 0), frame=0, alpha=0, skin=0, scale=0):
    seen = cast.get(slot)
    cast[slot] = Actor(name, frame, origin, angles, alpha, skin, scale, seen and seen.colors, player=bool(seen and seen.player))
    step(f"place {slot} progs/{name}.mdl {numbers(frame, *origin, *angles, alpha, skin, scale)}")


def remove(*slots):
    for slot in slots:
        name = cast.pop(slot).name
        step(f"place {slot} progs/{name}.mdl 0 0 0 0 0 0 0 -1")


def turn(slot, frame=None, origin=None, angles=None):
    actor = copy(cast[slot])
    frame, origin, angles = actor.frame if frame is None else frame, origin or actor.origin, angles or actor.angles
    index = step(f"turn {slot} {numbers(frame, *origin, *angles)}")
    actor.moved = index, actor.frame, actor.origin, actor.angles
    actor.frame, actor.origin, actor.angles = frame, origin, angles
    cast[slot] = actor


def adopt(slot, player, colors):
    cast[slot] = Actor("player", colors=colors, player=True)
    step(f"adopt {slot} {player} {colors}")


def hold(name, frame=0, alpha=0):
    global weapon
    weapon = Actor(name, frame, alpha=alpha, weapon=True)
    step(f"hold progs/{name}.mdl {numbers(frame, alpha)}")


def fire(frame):
    global weapon
    weapon, before = copy(weapon), weapon.frame
    weapon.moved = step(f"fire {frame}"), before, None, None
    weapon.frame = frame


def check(shot, text, view, actors, look, before, calls, unseen, fog, grid, least):
    name = text.split()[1]
    now = shot.get("drawn", shot["time"])
    built = []
    for actor in actors:
        actor = copy(actor)
        if actor.moved:
            index, *rest = actor.moved
            actor.moved = states[index]["time"], *rest
        if actor.weapon:
            actor.origin, actor.angles = view[:3], (-view[3], view[4], view[5])
            if actor.moved:
                actor.moved = *actor.moved[:2], actor.origin, actor.angles
        times = [states[index].get("drawn", states[index]["time"]) for index in before] + [now]
        built.append(build(actor, look, times, shot.get("lights", ())))
    if shot["aliases"] != calls:
        sys.exit(f"{name}: {shot['aliases']} model draws instead of {calls}")
    if not darwin and not unseen:
        shapes = {shape for actor in actors for model in [choose(actor.name, look)] for shape in ((2, 3) if model.bones else (int(model.md3),))}
        if {mesh[2] for mesh in shot["meshes"]} != shapes:
            sys.exit(f"{name}: drew other mesh formats than {shapes}")
    if fog and abs(shot["fog"][3] - fog) > fog * 1e-3:
        sys.exit(f"{name}: fog {shot['fog']}")
    lighting = Lighting(shot.get("styles", (1,) * 64), shot.get("lights", ()), look.fullbrights, shot["clock"], shot["fog"], shot["skyfog"])
    trace_models, counts = tracer(shot, built)
    pixels = expect(shot, view, [Entity(room.models[0], lit=True)], *grid, lighting, trace_models)
    hidden = [actor.name for (actor, *_), count in zip(built, counts.values()) if count < 10]
    if len(hidden) > unseen:
        sys.exit(f"{name}: hides {hidden}")
    actual = read(base / name, shot)
    if not actual:
        drawn = rasterize(base / name, shot, scene, pixels)
        actual = lambda *pixel: drawn[pixel]
    compare(name, pixels, actual, least)


def check_bones(shot, text, view, actors, look, before, shown):
    name, lines, look = text.split()[1], [], copy(look)
    look.enhanced = True
    times = [states[index].get("drawn", states[index]["time"]) for index in before] + [shot["drawn"]]
    for actor in actors:
        model = choose(actor.name, look)
        if not model.bones:
            continue
        first, second, blend = pose_at(model, actor, look, times)
        axes = angle_vectors((-actor.angles[0], *actor.angles[1:]))
        poses, joints = [*model.bones.poses()], model.bones.joints
        spots = [mixed(poses[first][at][0], poses[second][at][0], blend) for at in range(len(joints))]
        spots = [tuple(actor.origin[axis] + actor.scale * (axes[0][axis] * x - axes[1][axis] * y + axes[2][axis] * z) for axis in range(3)) for x, y, z in spots]
        lines += [(spots[parent], spots[at]) for at, (_, parent, *_) in enumerate(joints) if parent >= 0 and joints[parent][1] >= 0]
    if not lines:
        sys.exit(f"{name}: no bones to look for")
    actual = read(base / name, shot)
    if not actual:
        bones = [point[:3] for size, points in shot["points"] if not size for point in points if point[3:] == [255, 0, 255, 255]]
        seen = [*zip(bones[::2], bones[1::2])]
        wanted = lines if shown else []
        if len(seen) != len(wanted) or any(abs(a - b) > 1e-3 for line, other in zip(wanted, seen) for spot, place in zip(line, other) for a, b in zip(spot, place)):
            sys.exit(f"{name}: bones {seen} instead of {wanted}")
        return
    forward, right, up = angle_vectors(view[3:])
    left, top, width, height = shot["rect"]
    slopes = [tan(radians(fov / 2)) for fov in shot["fov"]]
    painted = 0
    for start, end in lines:
        for step_ in range(1, 20):
            offset = sub(mixed(start, end, step_ / 20), shot["origin"])
            depth = dot(offset, forward)
            x = floor(left + (dot(offset, right) / depth / slopes[0] + 1) / 2 * width)
            y = floor(top + (1 - dot(offset, up) / depth / slopes[1]) / 2 * height)
            painted += any(actual(x + across, y + down)[0] == b"\xff\0\xff" for across in (-1, 0, 1) for down in (-1, 0, 1))
    if painted != 19 * len(lines) * shown:
        sys.exit(f"{name}: {painted} painted spots on {len(lines)} bones")


FRONT, GRID = (0, 0, 0, 0, 0, 0), (48, 36)


def see(view):
    global sight
    sight = view
    step(f"look {numbers(*view)}")


def shoot(name, *offsets, calls=None, unseen=0, fog=0, grid=GRID, least=500, lit=False):
    actors = [copy(actor) for actor in (*cast.values(), *([weapon] if weapon and showing else []))]
    if calls is None:
        groups = {(id(choose(actor.name, look)), actor.skin, id(actor) if actor.colors and look.dyed else 0, 0 < actor.alpha < 1, actor.weapon):
                  len(choose(actor.name, look).meshes) for actor in actors}
        calls = sum(groups.values())
    before = [len(steps) - 1]
    for number, offset in enumerate(offsets or (0,)):
        shot = f"{name}_{number}"
        text = f"lit {shot}" if lit else f"still {shot} +{offset:g}"
        before = [*before, step(text, check, sight, actors, copy(look), before, calls, unseen, fog, grid, least)]


def expect_model(shot, text, model, path, flags, names):
    kind, bounds = 2 if model.md3 else 0, model.bounds()
    if not model.md3:
        bounds = [[min(low, 120 * scale + shift) for low, scale, shift in zip(bounds[0], SCALE, ORIGIN)], bounds[1]]
    seen = [shot[key] for key in ("kind", "path", "flags", "frames")]
    if seen != [kind, path, flags, len(model.frames)]:
        sys.exit(f"{text}: kind, path, flags and frames {seen} instead of {[kind, path, flags, len(model.frames)]}")
    if max(abs(a - b) for side, box in zip((shot["mins"], shot["maxs"]), bounds) for a, b in zip(side, box)) > 1e-3:
        sys.exit(f"{text}: bounds {shot['mins']} {shot['maxs']} instead of {bounds}")
    if any(abs(a - b) > 1e-6 for seen, known in zip(shot["poses"], model.firsts(), strict=True) for a, b in zip(seen, known)):
        sys.exit(f"{text}: poses {shot['poses']} instead of {model.firsts()}")
    sizes = [(surface["poses"], surface["verts"], surface["indices"]) for surface in shot["surfaces"]]
    if sizes != [(len(model.poses), 24, 36)] * len(model.meshes):
        sys.exit(f"{text}: surface sizes {sizes}")
    images = [[tuple(image) for image in surface["skins"]] for surface in shot["surfaces"]]
    if images != names or not all(shot["buffers"]):
        sys.exit(f"{text}: buffers {shot['buffers']}, skins {images} instead of {names}")


def guard_skins():
    names = []
    for skin, group in enumerate(SKINS):
        images = [group] if isinstance(group, bytes) else group
        title = [f"progs/guard.mdl:frame{skin}" + ("" if isinstance(group, bytes) else f"_{at}") for at in range(len(images))]
        shown = [max((at for at in range(len(images)) if at % 4 == slot), default=slot % len(images)) for slot in range(4)]
        names += [(title[at], "") for at in shown]
    return names


def plain(name, holey=False):
    title = f"progs/{name}.mdl:frame0"
    return [(title, title + "_glow" if holey else "")] * 4


def inspect(name, flags=0, path=1, names=None):
    model = choose(name, look)
    step(f"inspect progs/{name}.mdl", expect_model, model, path, flags, names or [plain(name)])


NOLERP, NOSHADOW, HACK = (int(value) for value in (256, 512, 1024))
TWINS = [[("progs/twin_body", ""), ("progs/twin_body_b", "")] * 2 + [("progs/twin_red", "")] * 4,
         [("progs/twin_head", "")] * 4 + [("progs/twin_red", "")] * 4]
showing = True

load()
see(FRONT)
inspect("guard", names=[guard_skins()])
inspect("twin", 64, names=TWINS)
inspect("holey", HOLEY, names=[plain("holey", True)])
inspect("glass", names=[[("progs/glass_0_0", "progs/glass_0_0_glow"), ("progs/glass_0_1", "progs/glass_0_0_glow")] * 2])
inspect("broken")
shoot("empty", calls=0)
place(0, "guard", (100, -60, 0), (0, 22.5, 0))
place(1, "twin", (110, 40, -10), (0, 45, 0))
place(2, "flame", (150, -90, 55), (22.5, 0, 45))
shoot("standing", 0, 0.1)
turn(0, 1)
shoot("moving_guard", 0.02, 0.05, 0.08, 0.12)
turn(1, 1)
shoot("moving_twin", 0.02, 0.05, 0.08, 0.12)
turn(0, 1, (90, -30, 20), (-45, 180, 22.5))
shoot("walking", 0.03, 0.07, 0.15)
turn(1, 2, (100, 60, 0), (0, -45, 0))
step("r_lerpmodels 0")
turn(1, 0)
look.lerp = 0
shoot("jumping", 0.03)
step("r_lerpmodels 1; r_nolerp_list progs/twin.mdl")
look.lerp, look.still = 1, ("twin",)
inspect("twin", 64 | NOLERP, names=TWINS)
turn(1, 1)
shoot("listed", 0.03)
step("r_lerpmodels 2")
look.lerp = 2
turn(1, 0)
shoot("forced", 0.03)
step("r_lerpmodels 1; reset r_nolerp_list")
look.lerp, look.still = 1, ()
remove(1, 2)
place(0, "guard", (90, 0, 0), (0, 0, 0), 2)
shoot("cycling", 0.21, 0.27, 0.33, 0.44, 0.49)
for skin in range(1, 5):
    place(0, "guard", (80, 0, 0), (0, 22.5, 0), 0, 0, skin)
    shoot(f"skin_{skin}", 0, 0.1, 0.2, 0.3)
place(0, "guard", (80, 0, 0), (0, 22.5, 0), 99, 0, 9)
shoot("bad_frame")
place(0, "guard", (110, -50, 0), (0, 22.5, 0), 1, 0, 0, 1.5)
place(1, "twin", (120, 50, 10), (22.5, 90, -45), 1, 0, 1, 0.5)
shoot("scaled")
place(1, "low", (120, 280, 0), (0, 45, 0))
place(0, "guard", (100, 250, -62), (0, 45, 0))
see((0, 260, 0, 10, 0, 0))
shoot("sunken")
see((0, 0, 0, 0, 180, 0))
shoot("behind", calls=0, unseen=2)
see(FRONT)
remove(1)

place(0, "holey", (70, -20, 0), (0, 22.5, 0))
place(1, "guard", (140, -30, 0))
shoot("holes", 0)
place(0, "holey", (50, 0, 0), (0, 0, 0))
shoot("edges", grid=(160, 120), least=6000)
place(0, "holey", (70, -20, 0), (0, 22.5, 0), 0, 0.5)
shoot("faded_holes")
place(0, "glass", (100, -110, 0), (0, 22.5, 0))
shoot("glass_sky", 0, 0.1)
see((0, 0, 0, 0, 30, 0))
place(0, "glass", (100, 60, 0), (0, 22.5, 0))
shoot("glass_water", 0, 0.1)
see(FRONT)
place(0, "glass", (80, -20, 0), (0, 22.5, 0), 0, 0.6)
shoot("glass_faded")
place(1, "twin", (120, 30, 0), (0, 22.5, 0), 0, 0.4)
place(0, "guard", (100, -50, 0), (0, 22.5, 0), 0, 0.7, 2)
place(2, "guard", (170, 0, 0), (0, 45, 0), 1)
shoot("ghosts", 0, 0.1)
step("batch 1")
shoot("batched", 0)
step("batch 0")
step("fog 0.1 0.2 0.5 0.8")
shoot("misty", 0, fog=(0.1 * 1.20112241 * 0.85 / 64) ** 2)
place(0, "glass", (100, -40, 0), (0, 22.5, 0))
shoot("misty_glass", 0, fog=(0.1 * 1.20112241 * 0.85 / 64) ** 2)
step("fog 0")
place(0, "flame", (80, -30, 0), (0, 22.5, 0))
place(1, "holey", (80, 30, 0), (0, 22.5, 0))
shoot("bright")
step("gl_overbright_models 0")
look.overbright = False
shoot("hacked")
step("gl_fullbrights 0")
look.fullbrights = False
shoot("dull")
step("gl_overbright_models 1")
look.overbright = True
shoot("overbright")
step("gl_fullbrights 1")
look.fullbrights = True
remove(1, 2)
place(0, "guard", (120, -40, 0), (0, 22.5, 0))
place(1, "twin", (120, 40, 0), (0, 22.5, 0))
step("light 5 100 0 20 200 1 0.5 0.25 0 1000 0")
shoot("lamp", lit=True)
step("light 5 100 0 20 0 0 0 0 0 0 0")
remove(1)
place(0, "guard", (26, -14, -4))
hold("gun")
shoot("weapon", 0)
fire(1)
shoot("firing", 0.03, 0.06, 0.12)
hold("gun", 0, 0.5)
shoot("faded_weapon")
hold("glass")
shoot("glass_weapon", 0, 0.1)
hold("guard", 1)
step("cl_gun_x -60; cl_gun_y -60; cl_gun_z 240")
weapon.push = 240 * SCALE[2], -60 * SCALE[0], -60 * SCALE[1]
shoot("pushed_weapon")
step("fov 110")
weapon.wide = tan(radians(55))
weapon.push = 240 * SCALE[2], -60 * SCALE[0] * weapon.wide, -60 * SCALE[1] * weapon.wide
shoot("wide_weapon")
step("cl_gun_fovscale 0")
weapon.wide = 1
weapon.push = 240 * SCALE[2], -60 * SCALE[0], -60 * SCALE[1]
shoot("narrow_weapon")
step("cl_gun_fovscale 1; fov 90; cl_gun_x 0; cl_gun_y 0; cl_gun_z 0")
weapon.push = 0, 0, 0
see((0, 300, 0, 15, 60, 0))
hold("gun", 2)
shoot("dark_weapon", calls=1, unseen=1)
see((-60, -60, 10, 10, 68, 0))
shoot("tilted_weapon")
showing = False
for name, text in {"no_weapon": "r_drawviewmodel 0", "no_entities": "r_drawentities 0", "wide_view": "viewsize 130"}.items():
    kept = dict(cast)
    if name == "no_entities":
        cast.clear()
    step(text)
    if name == "wide_view":
        shoot(name)
    else:
        shoot(name, calls=0 if name == "no_entities" else None)
    cast.update(kept)
    step("r_drawviewmodel 1; r_drawentities 1; viewsize 120")
showing = True
shoot("weapon_again")

hold("gun")
see(FRONT)
place(0, "guard", (110, -50, 60), (0, 22.5, 0))
place(1, "twin", (110, 40, 50), (0, 22.5, 0))
place(2, "broken", (160, 0, 85), (0, 22.5, 0))
shoot("enhanced")
for cycle in range(3):
    step("r_enhancedmodels 0")
    look.enhanced = False
    inspect("twin", 64)
    shoot(f"classic{cycle}")
    step("r_enhancedmodels 1")
    look.enhanced = True
    inspect("twin", 64, names=TWINS)
    shoot(f"enhanced{cycle}")
    step("flush")
    shoot(f"flushed{cycle}")
step("r_enhancedmodels_priority md5")
look.enhanced = False
shoot("no_md3")
step("r_enhancedmodels_priority md5,md3")
look.enhanced = True
shoot("md3_second")
step("reset r_enhancedmodels_priority")
step("vid_restart")
shoot("restarted")


def flex(title):
    place(0, "ogre", (90, -25, 0), (0, 22.5, 0))
    place(1, "ogre", (120, 45, 0), (0, 202.5, 0), 1, 0, 1)
    shoot(f"{title}_bind", 0, 0.1)
    turn(0, 1)
    shoot(f"{title}_key", 0.15)
    turn(0, 2)
    shoot(f"{title}_mid", 0.05, 0.15)


def show_bones(title, shown):
    step(f"still {title} +0", check_bones, sight, [copy(actor) for actor in cast.values()], copy(look), [len(steps) - 1], shown)


remove(2)
hold("claw", 1)
flex("bones")
place(0, "ogre", (110, -50, 60), (0, 22.5, 0), 1)
place(1, "ogre", (110, 40, 50), (0, 202.5, 0), 1, 0, 1)
for cycle in range(3):
    step("r_enhancedmodels 0")
    look.enhanced = False
    shoot(f"boneless{cycle}")
    step("r_enhancedmodels 1")
    look.enhanced = True
    shoot(f"boned{cycle}")
    step("flush")
    shoot(f"reboned{cycle}")
step("vid_restart")
flex("restarted_bones")
step("batch 1")
shoot("batched_bones", 0.15)
step("batch 0")
place(0, "ogre", (90, -25, 0), (22.5, 45, 0), 1, 0, 0, 1.5)
place(1, "guard", (120, 45, 0), (0, 22.5, 0))
show_bones("unshown", False)
step("r_showskel 1")
show_bones("shown", True)
step("r_enhancedmodels 0")
look.enhanced = False
show_bones("no_bones", False)
step("r_enhancedmodels 1; r_showskel 0")
look.enhanced = True
show_bones("hidden", False)
place(0, "ogre", (90, -25, 0), (0, 22.5, 0), 2, 0.5)
place(1, "web", (100, 40, 0), (0, 22.5, 0), 1)
shoot("faded_bones")
place(1, "web", (100, 40, 0), (0, 22.5, 0), 1, 0, 1)
shoot("webbed_bones")
step("light 5 60 0 20 200 1 0.5 0.25 0 1000 0")
place(0, "ogre", (90, -25, 0), (0, 22.5, 0), 1)
shoot("lit_bones", lit=True)
step("light 5 60 0 20 0 0 0 0 0 0 0")
place(2, "broken", (160, 0, 85), (0, 22.5, 0))
stands = [(200 + 60 * row, -120 + 30 * column, -40 + 45 * row) for column in range(8) for row in range(3)]
remove(0, 1, 2)
hold("guard")
for origin in stands:
    step(f"static progs/twin.mdl {numbers(*origin)}")
    cast[f"static{origin}"] = Actor("twin", 0, origin)
shoot("crowd", calls=3, unseen=1)
step("disconnect")
load("spot")
see(FRONT)
place(0, "guard", (110, -40, 0), (0, 22.5, 0))
place(1, "twin", (120, 60, 0), (0, 22.5, 0))
shoot("spot", lit=True)
step("r_dynamic 0")
shoot("spot_off", lit=True)
step("r_dynamic 1")
step("disconnect")

step("maxplayers 4")
load()
see(FRONT)
adopt(0, 2, 0x4D)
place(0, "player", (90, -45, 0), (0, 22.5, 0))
adopt(1, 3, 0xC2)
place(1, "player", (90, 0, 0), (0, 22.5, 0))
adopt(2, 4, 0x10)
place(2, "player", (90, 260, 0), (0, 22.5, 0), 0, 0, 1)
shoot("players", calls=4, unseen=1)
step("gl_nocolors 1")
step("flush")
look.dyed = False
shoot("reloaded_undyed", calls=2, unseen=1)
step("gl_nocolors 0")
look.dyed = True
shoot("dyed_again", calls=4, unseen=1)
place(0, "twin", (90, -45, 0), (0, 22.5, 0))
shoot("painted_player", calls=4, unseen=1)
place(0, "player", (90, -45, 0), (0, 22.5, 0))
step("r_enhancedmodels 0")
look.enhanced = False
shoot("classic_players", calls=2, unseen=1)
step("adopt 1 3 226")
cast[1] = copy(cast[1])
cast[1].colors = 226
shoot("repainted", calls=2, unseen=1)
step("flush")
shoot("flushed_players", calls=2, unseen=1)
step("vid_restart")
shoot("restarted_players", calls=2, unseen=1)
step("gl_nocolors 1")
look.dyed = False
shoot("undyed", calls=1, unseen=1)
step("gl_nocolors 0")
look.dyed = True
step("r_enhancedmodels_priority md5; r_enhancedmodels 1")
look.enhanced, look.order = True, ("md5",)
shoot("boned_players", calls=4, unseen=1)
step("gl_nocolors 1")
look.dyed = False
shoot("undyed_bones", calls=2, unseen=1)
step("gl_nocolors 0; r_enhancedmodels 0; reset r_enhancedmodels_priority")
look.dyed, look.enhanced, look.order = True, False, ("md3", "md5")
see((60, 220, 0, 0, 50, 0))
shoot("dark_player", calls=1, unseen=2)
step("disconnect")
step("maxplayers 1")

step("r_enhancedmodels 1")
look.enhanced = True
load()
see(FRONT)
inspect("low", names=[[("progs/far", "")] * 4])
inspect("high", names=[[("progs/near", "")] * 4])
step("disconnect")
step("game mod")
steps.extend(setup)
load()
see(FRONT)
look.high = True
inspect("low", names=[[("progs/far", "")] * 4])
inspect("high", path=2)
place(0, "low", (100, -40, 0), (0, 22.5, 0))
place(1, "high", (100, 40, 0), (0, 22.5, 0))
shoot("modded")
flex("modded_bones")
step("disconnect")
FAULTS = {
    "cut_header": "is truncated", "cut_skin": "is truncated", "cut_verts": "is truncated", "cut_tris": "is truncated", "cut_frame": "is truncated",
    "cut_group": "is truncated", "bad_corner": "has a bad triangle", "no_poses": "has an empty frame group", "no_skins": "has an empty skin group",
    "bad_skin": "has a bad skin size"}
for name in FAULTS:
    step(f"fetch progs/{name}.mdl")


def patch(data, at, value):
    return data[:at] + pack("<i", value) + data[at + 4:]


def broken_models():
    data = mdl((8, 8), [bytes(64)], [(0, 0, 0), (0, 7, 0), (0, 0, 7)], [(1, 0, 1, 2)], [(0, [[(0, 0, 0, 0), (9, 0, 0, 0), (0, 9, 0, 0)]])],
               (1, 1, 1), (0, 0, 0))
    skins, verts, tris, frames = 84, 84 + 68, 84 + 68 + 36, 84 + 68 + 36 + 16
    grouped = patch(data[:skins], 68, 1) + pack("<2if", 1, 1, 0.1) + bytes(64) + data[verts:frames]
    return {
        "cut_header": data[:60], "cut_skin": data[:skins + 40], "cut_verts": data[:verts + 20], "cut_tris": data[:tris + 9],
        "cut_frame": data[:-5], "cut_group": grouped + pack("<2i8xf", 1, 3, 0.1), "bad_corner": patch(data, tris + 8, 3),
        "no_poses": grouped + pack("<2i8x", 1, 0), "no_skins": patch(data[:skins], 68, 1) + pack("<2i", 1, 0) + data[verts:],
        "bad_skin": patch(data, 52, 0)}


def broken_replacements():
    data = new["gun"][0]
    count, surface = unpack("<i", data[76:80])[0], 108
    return {
        "short": data[:50], "version": patch(data, 4, 14), "no_frames": patch(data, 76, 0), "many_frames": patch(data, 76, 100000),
        "no_surfaces": patch(data, 84, 0), "far_surface": patch(data, 100, len(data)), "negative": patch(data, 100, -8),
        "frames": patch(data, surface + 72, count + 1), "no_verts": patch(data, surface + 80, 0), "many_verts": patch(data, surface + 80, 1 << 28),
        "many_tris": patch(data, surface + 84, 1 << 29), "corner": patch(data, surface + 108, 25), "cut": data[:-1]}


def inspect_job(index):
    job, text, *rest = jobs[index]
    job(states[index], text, *rest)


def run(script, bare=False):
    (Path(temp) / "script.txt").write_text("".join(f"{text}\n" for text in script))
    env = dict(os.environ, HOME=temp, SDL_VIDEODRIVER="dummy", SDL_AUDIODRIVER="dummy")
    env.pop("MTL_DEBUG_LAYER", None)
    if not bare:
        env["MTL_DEBUG_LAYER"] = "1"
    result = subprocess.run([build_dir / "world-test", "-basedir", temp, "-noudp", "-nosteam", "-noaddons"], cwd=temp, env=env,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=240)
    output = result.stdout.decode(errors="replace")
    if result.returncode or "world steps finished" not in output:
        sys.exit(output[-6000:] + f"\nmodels failed ({result.returncode})")
    if darwin and not bare and "Metal API Validation Enabled" not in output:
        sys.exit(output[-6000:] + "\nran without Metal validation")
    report = json.loads((Path(temp) / "report.json").read_text())
    if len(report) != len(script) or any(now["errors"] for now in report):
        sys.exit(output[-6000:] + f"\nerrors in {[text for text, now in zip(script, report) if now['errors']]}")
    return report, output


broken = broken_replacements()
names = [*old, *(f"fault_{name}" for name in broken)]
files = assets()
files |= {
    "quake.rc": b"\n",
    "localization/loc_english.txt": b"fixture = test\n",
    "gfx/colormap.lmp": colormap(),
    "maps/hall.bsp": room.bsp(BSP2),
    "maps/hall.lit": room.lit(),
    "maps/spot.bsp": hall([{"classname": "dynamiclight", "origin": "110 -50 70", "angle": -2, "_color": "1 0.6 0.3", "_shadowlightradius": 200,
                            "_shadowlightconeangle": 45}]).bsp(BSP2),
    "maps/spot.lit": room.lit(),
    "progs.dat": progs(tuple(f"progs/{name}.mdl".encode() for name in ["player", *(name for name in names if name != "player")])),
    "progs/twin.md3_0.skin": b"body,progs/twin_body.tga\nbody,progs/twin_body_b.tga\nhead,progs/twin_head.tga\n",
    "progs/twin_1.skin": b"body,progs/twin_red.tga\r\nhead, progs/twin_red.tga\r\n",
    "progs/twin_2.skin": b"arm,progs/twin_red.tga\n",
    "gfx/ranking.lmp": lmp(bytes(64), 8),
    "progs/cloth.lmp": lmp(CLOTH, WIDTH),
    "progs/cloth_00_00.lmp": lmp(CLOTH, WIDTH),
    "progs/glass_0_0_glow.tga": tga(SHINE, WIDTH, HEIGHT),
    "progs/body_00_00_glow.tga": tga(SHINE, WIDTH, HEIGHT),
    "progs/body_00_00_luma.tga": tga([(255, 255, 255, 255)] * 64, 8),
    "progs/body_00_01_luma.tga": tga(SHINE, WIDTH, HEIGHT),
    "progs/broken.md3": broken["cut"],
}
for name, image in PAINTS.items():
    files[f"progs/{name.replace('glass_', 'glass_0_')}.tga"] = tga(image.rgba, WIDTH, HEIGHT)
for name in ("web_01_00", "net_01_00"):
    files[f"progs/{name}.tga"] = tga(colors({"web": 4, "net": 6}[name[:3]], 0), WIDTH, HEIGHT)
for name, ((mesh, anim), _) in boned.items():
    files |= {f"progs/{name}.md5mesh": mesh, f"progs/{name}.md5anim": anim}
for name, (data, _) in old.items():
    files[f"progs/{name}.mdl"] = data
for name, (data, _) in new.items():
    files[f"progs/{name}.md3"] = data
for name, data in broken.items():
    files |= {f"progs/fault_{name}.mdl": old["low"][0], f"progs/fault_{name}.md3": data}
for name, data in broken_models().items():
    files[f"progs/{name}.mdl"] = data
mod = {"progs/low.md3": new["low"][0], "progs/high.mdl": modded[0], "progs/ogre.md5mesh": reboned[0][0], "progs/ogre.md5anim": reboned[0][1]}

with tempfile.TemporaryDirectory(dir=Path(sys.argv[1]).resolve()) as temp:
    build_dir, base = Path(sys.argv[1]).resolve(), Path(temp) / "id1"
    base.mkdir()
    (base / "pak0.pak").write_bytes(pak(files))
    other = Path(temp) / "mod"
    other.mkdir()
    (other / "pak0.pak").write_bytes(pak(mod))
    states, output = run(steps)
    for name in ("broken", *(f"fault_{name}" for name in broken)):
        if f"progs/{name}.mdl has a broken MD3 replacement" not in output:
            sys.exit(f"{name}: loaded a broken replacement")
    for name, message in FAULTS.items():
        if f"progs/{name}.mdl {message}" not in output:
            sys.exit(output[-3000:] + f"\n{name}: no error about a model that {message}")
    live = {text.split()[1]: now["live"] for text, now in zip(steps, states) if text.startswith("still ")}
    for title, names in (("enhanced", ["enhanced_0", "md3_second_0", "restarted_0"]), ("classic", []), ("flushed", []), ("boneless", []),
                          ("boned", ["bones_mid_1"]), ("reboned", ["restarted_bones_mid_1"])):
        counts = {live[name] for name in (*names, *(f"{title}{cycle}_0" for cycle in range(3)))}
        if len(counts) != 1:
            sys.exit(f"reloading {title} models leaked resources: {counts}")
    dump = states[steps.index("dump room")]
    for path in other.iterdir():
        if path.suffix != ".pak":
            path.rename(base / path.name)
    scene = {"vertices": [*iter_unpack("<3f4ffI", (base / "room.vertices").read_bytes())],
             "atlas": (*dump["atlas"][:2], (base / "room.atlas").read_bytes())}
    with ProcessPoolExecutor(3, get_context("fork")) as pool:
        for _ in pool.map(inspect_job, jobs):
            pass
    crowd = [f"static progs/{name}.mdl {numbers(150 + 12 * (index // 16), -150 + 20 * (index % 16), -40 + index % 3 * 25)}"
             for index, name in enumerate(["twin", "guard"] * 60)]
    timed = [*setup[:-1], "vid_width 1280; vid_height 720; vid_restart", "map hall", "look 0 0 0 0 0 0", "bench", *crowd, "bench"]
    crowd = [f"static progs/ogre.mdl {numbers(150 + 12 * (index // 16), -150 + 20 * (index % 16), -65 + index % 3 * 25)}" for index in range(120)]
    timed += ["disconnect", "map hall", "look 0 0 0 0 0 0", *crowd, "bench"]
    reports = [now for text, now in zip(timed, run(timed, True)[0]) if text == "bench"]
    for title, calls, report in zip(("no models", "120 models", "120 skeletons"), (0, 3, 2), reports, strict=True):
        if report["built"] or report["calls"] != calls:
            sys.exit(f"{title}: {report['calls']} calls, {report['built']} pipelines or samplers built while drawing")
        times = "".join(f", {what} {median(report['paths'][0][what]):.3f} ms ({min(report['paths'][0][what]):.3f}-{max(report['paths'][0][what]):.3f})"
                        for what in (("cpu", "gpu") if darwin else ()))
        print(f"{title} at {report['width']}x{report['height']}: {report['calls']} calls{times}")
print(f"{len(jobs)} model checks passed, {len(broken)} broken replacements and {len(FAULTS)} broken models rejected")
