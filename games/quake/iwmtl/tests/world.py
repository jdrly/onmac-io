from array import array
from concurrent.futures import ProcessPoolExecutor
import json
from math import cos, floor, radians, sin, tan
from multiprocessing import get_context
import os
from pathlib import Path
from struct import iter_unpack, pack, pack_into
import subprocess
import sys
import tempfile

from bsp import BSP2, BSP29, PSB2, Face, Map, cross, cube, dot, join, rect, sub
from fixture import assets, colormap, pak, progs


VERSIONS = {"bsp29": BSP29, "2psb": PSB2, "bsp2": BSP2}
CLEAR = (0, 0, 255)
FAR = 65536
darwin = sys.platform == "darwin"


def flat(index):
    return bytes([index]) * 256


def palette(index):
    return tuple((index * 3 + channel) % 256 for channel in range(3))


TEXTURES = {
    "wall": flat(84), "{fence": (bytes([84]) * 8 + bytes([255]) * 8) * 16, "sky1": flat(10), "*water": flat(20),
    "lamp": flat(230), "+0sign": flat(40), "+asign": flat(20), "unused": flat(1),
}


def tile(row, column):
    return 20 + row * 13, 20 + column * 13, 20 + (row * 5 + column * 3) % 8 * 13


def room():
    def gradient(style, s, t):
        return 10 + s * 9, 20 + t * 9, 125 - s * 8

    def pulses(style, s, t):
        return ((40, 5, 5), (6, 30, 6), (7, 7, 20), (3, 9, 15))[style]

    world = [Face(rect(0, 128, (-96, 32), (-32, 96)), "wall", (30, 90, 60))]
    world += [Face(rect(0, 256, (y * 64 - 256, z * 64 - 256), (y * 64 - 192, z * 64 - 192)), "wall", tile(z, y))
              for z in range(8) for y in range(8)]
    world += [
        Face(rect(2, -128, (-992, -992), (1008, 1008), 1), "wall", pulses, (0, 3, 9)),
        Face(rect(1, 192, (64, -64), (256, 64)), "wall", pulses, (0, 5), back=True),
        Face(rect(1, -192, (64, -128), (256, 64), 1), "wall", gradient, offset=(5, -3)),
        Face(rect(2, 128, (64, -64), (256, 64)), "wall", pulses, (0, 1, 2, 3)),
        Face(rect(0, 96, (-20, -60), (20, -20), 1), "wall", (127, 0, 0)),
        Face(rect(0, 200, (-180, -60), (-130, -10)), "lamp", (9, 9, 9)),
        Face(rect(0, 160, (-160, -120), (-32, -60)), "{fence", (70, 100, 40), scale=8),
        Face(rect(0, 150, (40, -100), (100, -40)), "*water", special=True),
        Face(rect(0, 150, (110, -100), (150, -40)), "sky1", special=True),
        Face(rect(0, 180, (-20, 60), (20, 100)), "wall", styles=(0, 3)),
        Face(rect(0, -700, (-300, -100), (300, 200)), "missing"),
        Face(rect(0, 128, (32, 32), (96, 96)), "wall", (90, 30, 60)),
    ]
    lights = [(100, 20, 20), (20, 100, 20), (20, 20, 100), (100, 100, 20), (100, 20, 100), (20, 100, 100)]
    box = cube((-16, -16, -16), (16, 16, 16), "wall", lights)
    poster = [Face(rect(0, 256, (-32, 0), (32, 64)), "wall", (127, 127, 127))]
    sign = [Face(rect(0, 0, (-16, -16), (16, 16)), "+0sign", (60, 60, 60))]
    return Map(TEXTURES, [world, box, poster, sign], splits=(100, -600), vis=(3, 3, 4))


def grid(rows, columns):
    faces = []
    for row in range(rows):
        for column in range(columns):
            x, y = (row - rows // 2) * 16, (column - columns // 2) * 16
            light = 10 + row * 7 % 110, 10 + column * 11 % 110, 10 + (row + column) * 5 % 110
            faces.append(Face(rect(2, 0, (x, y), (x + 16, y + 16), 1), "wall", light))
    return Map({"wall": flat(84)}, [faces], splits=(0,))


def item(light):
    return Map({"wall": flat(84)}, [cube((-8, -8, -8), (8, 8, 8), "wall", [light] * 6)])


def angle_vectors(angles):
    (sp, cp), (sy, cy), (sr, cr) = ((sin(radians(angle)), cos(radians(angle))) for angle in angles)
    return ((cp * cy, cp * sy, -sp), (-sr * sp * cy + cr * sy, -sr * sp * sy - cr * cy, -sr * cp),
            (cr * sp * cy + sr * sy, cr * sp * sy - sr * cy, cr * cp))


class Entity:
    def __init__(self, faces, origin=(0, 0, 0), angles=(0, 0, 0), frame=0, lit=False, bias=0):
        self.faces, self.origin, self.frame, self.lit, self.bias = faces, origin, frame, lit, bias
        forward, right, up = angle_vectors(angles)
        self.axes = forward, tuple(-value for value in right), up


def shade(entity, face, point):
    s, t = (dot(point, vec) + vec[3] for vec in face.vecs)
    name = face.texture if not entity.frame else face.texture.replace("+0", "+a")
    texels = TEXTURES[name][floor(t) % 16 * 16:][:16]
    index, blend = min(texels), (s - 0.5) % 1
    if (texels[floor(s - 0.5) % 16] != 255) * (1 - blend) + (texels[floor(s + 0.5) % 16] != 255) * blend < 0.666:
        return None
    color = palette(index)
    if index >= 224:
        return color
    if not face.light:
        return color if entity.lit is None else (0, 0, 0)
    total = [0, 0, 0]
    s, t = (s - face.mins[0]) / 16, (t - face.mins[1]) / 16
    for style in range(len(face.styles)):
        for column, across in ((floor(s), 1 - s % 1), (floor(s) + 1, s % 1)):
            for row, down in ((floor(t), 1 - t % 1), (floor(t) + 1, t % 1)):
                if across * down:
                    luxel = face.light(style, column, row) if callable(face.light) else face.light
                    for channel in range(3):
                        total[channel] += luxel[channel if entity.lit else 0] * across * down
    return tuple(min(255, color[channel] * total[channel] * 2 / 255) for channel in range(3))


def trace(origin, direction, entities):
    best = float("inf"), None, CLEAR, 0
    for entity in entities:
        start = [dot(sub(origin, entity.origin), axis) for axis in entity.axes]
        ray = [dot(direction, axis) for axis in entity.axes]
        for face in entity.faces:
            facing = dot(face.normal, ray)
            if facing >= 0 or face.special:
                continue
            distance = (face.dist - dot(face.normal, start)) / facing
            if not 4 < distance < best[0] - 0.01:
                continue
            point = [start[axis] + ray[axis] * distance for axis in range(3)]
            if any(dot(cross(sub(b, a), sub(point, a)), face.normal) > 0
                   for a, b in zip(face.points, face.points[1:] + face.points[:1])):
                continue
            color = shade(entity, face, point)
            if color:
                best = distance, (id(entity), id(face)), color, entity.bias
    return best


def expect(shot, view, entities, columns, rows):
    angles = view[3:]
    eye = [value + 1 / 32 for value in view[:3]]
    if shot["origin"] != eye or any(abs((a - b + 180) % 360 - 180) > 0.01 for a, b in zip(shot["angles"], angles)):
        sys.exit(f"wrong view: {shot['origin']} {shot['angles']} instead of {eye} {angles}")
    left, top, width, height = shot["rect"]
    forward, right, up = angle_vectors(angles)
    slopes = [tan(radians(fov / 2)) for fov in shot["fov"]]
    pixels = {}
    for row in range(rows):
        for column in range(columns):
            px, py = int((column + 0.5) * width / columns), int((row + 0.5) * height / rows)
            hits = []
            for dx, dy in ((0, 0), (-2, 0), (2, 0), (0, -2), (0, 2)):
                across = ((px + 0.5 + dx) / width * 2 - 1) * slopes[0]
                over = (1 - (py + 0.5 + dy) / height * 2) * slopes[1]
                ray = [forward[axis] + right[axis] * across + up[axis] * over for axis in range(3)]
                hits.append(trace(eye, ray, entities))
                if hits[-1][1] != hits[0][1]:
                    break
            else:
                distance, _, color, bias = hits[0]
                near = min(max(12 / max(slopes), 0.5), 4)
                depth = near * (FAR / distance - 1) / (FAR - near) + bias / distance if hits[0][1] else 0
                pixels[left + px, top + py] = color, depth
    return pixels


def bilinear(texture, u, v, wrap):
    width, height, texels = texture
    x, y = u * width - 0.5, v * height - 0.5
    total = [0, 0, 0, 0]
    for column, across in ((floor(x), 1 - x % 1), (floor(x) + 1, x % 1)):
        for row, down in ((floor(y), 1 - y % 1), (floor(y) + 1, y % 1)):
            column_, row_ = (column % width, row % height) if wrap else (
                min(max(column, 0), width - 1), min(max(row, 0), height - 1))
            start = (row_ * width + column_) * 4
            for channel in range(4):
                total[channel] += texels[start + channel] * across * down / 255
    return total


def fragment(texture, atlas, cutout, uv, lmofs, styles):
    color = bilinear(texture, uv[0], uv[1], True)
    taps = 1 if styles >> 8 & 255 == 255 else 2 if styles >> 16 & 255 == 255 else 3
    lights = [bilinear(atlas, uv[2] + lmofs * tap, uv[3], False) for tap in range(taps)]
    light = [sum(light) for light in lights] if taps == 3 else [sum(channel) for channel in zip(*lights)]
    if cutout and color[3] < 0.666:
        return None
    alpha = 1 if cutout else color[3]
    return [min(1, value * (1 - alpha) + value * light[channel] * 2 * alpha) * 255
            for channel, value in enumerate(color[:3])]


def rasterize(path, shot, scene, wanted):
    view = shot["viewproj"]
    left, top, width, height = shot["rect"]
    points = {(x, y): ((x - left + 0.5) / width * 2 - 1, 1 - (y - top + 0.5) / height * 2) for x, y in wanted}
    pixels = dict.fromkeys(points, (CLEAR, 0))
    indices = array("I", path.with_name(f"{path.name}.indices").read_bytes())
    columns, rows = sorted({x for x, _ in points}), sorted({y for _, y in points})
    for texture, glow, _, first, count, cutout, bias, *world in shot["draws"]:
        moved, image = {}, (16, 16, path.with_name(f"{path.name}.texture{texture}").read_bytes())
        for start in range(first, first + count, 3):
            corners = indices[start:start + 3]
            for index in corners:
                if index not in moved:
                    x, y, z = scene["vertices"][index][:3]
                    x, y, z = (world[row] * x + world[row + 1] * y + world[row + 2] * z + world[row + 3]
                               for row in (0, 4, 8))
                    moved[index] = [view[row] * x + view[4 + row] * y + view[8 + row] * z + view[12 + row]
                                    for row in range(4)]
                    moved[index][2] += bias
            (ax, ay, az, aw), (bx, by, bz, bw), (cx, cy, cz, cw) = (moved[index] for index in corners)
            edges = (cross((bx, by, bw), (cx, cy, cw)), cross((cx, cy, cw), (ax, ay, aw)), cross((ax, ay, aw), (bx, by, bw)))
            facing = dot((ax, ay, aw), edges[0])
            if facing >= 0:
                continue
            low, high, bottom, over = -1, 1, -1, 1
            if min(aw, bw, cw) > 0:
                low, high = min(ax / aw, bx / bw, cx / cw), max(ax / aw, bx / bw, cx / cw)
                bottom, over = min(ay / aw, by / bw, cy / cw), max(ay / aw, by / bw, cy / cw)
                if high < -1 or low > 1 or over < -1 or bottom > 1:
                    continue
            for pixel in ((x, y) for x in columns for y in rows):
                if pixel not in points:
                    continue
                x, y = points[pixel]
                if not (low <= x <= high and bottom <= y <= over):
                    continue
                weights = [dot(edge, (x, y, 1)) / facing for edge in edges]
                if min(weights) < 0:
                    continue
                depth = weights[0] * az + weights[1] * bz + weights[2] * cz
                if not pixels[pixel][1] <= depth <= 1:
                    continue
                total = sum(weights)
                vertices = [scene["vertices"][index] for index in corners]
                uv = [sum(weight * vertex[3 + axis] for weight, vertex in zip(weights, vertices)) / total for axis in range(4)]
                color = fragment(image, scene["atlas"], cutout, uv, *vertices[0][7:])
                if color:
                    pixels[pixel] = color, depth
    return pixels


def read(path, shot):
    if not darwin:
        return None
    width, height = shot["size"]
    rgb, depth = path.with_suffix(".rgb").read_bytes(), array("f")
    depth.frombytes(path.with_suffix(".depth").read_bytes())
    return lambda x, y: (rgb[((height - 1 - y) * width + x) * 3:][:3], depth[y * width + x])


def compare(name, wanted, actual, least):
    if len(wanted) < least:
        sys.exit(f"{name}: only {len(wanted)} usable pixels")
    for pixel, (color, depth) in wanted.items():
        seen, seen_depth = actual(*pixel)
        if max(abs(a - b) for a, b in zip(color, seen)) > 3 or abs(depth - seen_depth) > 2e-5 + depth * 1e-3:
            sys.exit(f"{name}: pixel {pixel} is {tuple(seen)} at depth {seen_depth}, expected {color} at {depth}")
    print(f"{name}: {len(wanted)} pixels match, {len({color for color, _ in wanted.values()})} colors", flush=True)


def kind(name):
    return 1 if name.startswith("{") else 2 if name.startswith("sky") else 6 if name.startswith("*") else 0


def verify(name, path, shot, maps, lit):
    def load(what):
        return path.with_name(f"{path.name}.{what}").read_bytes()

    width, height, blocks = shot["atlas"]
    atlas = array("I", load("atlas"))
    vertices = [*iter_unpack("<3f4ffI", load("vertices"))]
    indices = array("I", load("indices"))
    commands = [*iter_unpack("<5I", load("commands"))]
    faces = [face for level in maps for face in level.faces]
    if len(atlas) != width * height or len(vertices) != sum(len(face.points) for face in faces):
        sys.exit(f"{name}: {len(vertices)} vertices, {width}x{height} atlas")
    used, black, index = bytearray(width * height), set(), 0
    starts, luxel_bytes = {}, {}
    gray = not any(face.light for face in maps[0].faces)
    for level, bright in zip(maps, lit):
        for face in level.faces:
            starts[id(face)] = index
            corners = vertices[index:index + len(face.points)]
            index += len(face.points)
            tiled = face.special or face.texture not in TEXTURES
            repeat = 128 if face.special else 32 if tiled else 16
            x = y = 0
            for corner, point in zip(corners, face.points):
                s, t = (dot(point, vec) for vec in face.vecs)
                shift = (0, 0) if tiled else (face.vecs[0][3], face.vecs[1][3])
                wanted = *point, (s + shift[0]) / repeat, (t + shift[1]) / repeat
                if tiled:
                    wanted += 0.5 / width, 0.5 / height, 0
                    styles = 0xffffffff
                else:
                    s += face.vecs[0][3] - face.mins[0]
                    t += face.vecs[1][3] - face.mins[1]
                    if corner is corners[0]:
                        x, y = round((corner[5] * width * 16 - 8 - s) / 16), round((corner[6] * height * 16 - 8 - t) / 16)
                    wanted += (x * 16 + 8 + s) / 16 / width, (y * 16 + 8 + t) / 16 / height, face.width / width
                    styles = 0xffffffff if gray or not face.light else int.from_bytes(bytes((*face.styles, 255, 255, 255)[:4]), "little")
                if corner[8] != styles or max(abs(a - b) for a, b in zip(corner, wanted)) > 1e-5 * max(map(abs, wanted)) + 1e-6:
                    sys.exit(f"{name}: vertex {corner} instead of {wanted}, {styles:x}")
            if tiled:
                continue
            taps = min(len(face.styles), 3)
            if not face.light:
                black.add((x, y))
                taps = 1
            if x < 0 or y < 0 or x // 512 != (x + face.width * taps - 1) // 512 or y // 512 != (y + face.height - 1) // 512:
                sys.exit(f"{name}: face at {x},{y} crosses an atlas block")
            luxels = [*face.luxels()] if callable(face.light) else [face.light or (0, 0, 0)] * (face.width * face.height)
            size = face.width * face.height
            for row in range(face.height):
                start = (y + row) * width + x
                if face.light:
                    if any(used[start:start + face.width * taps]):
                        sys.exit(f"{name}: overlapping faces at {x},{y + row}")
                    used[start:start + face.width * taps] = b"\1" * (face.width * taps)
                for column in range(face.width):
                    cell = row * face.width + column
                    values = [[luxel if bright else (luxel[0],) * 3 for luxel in luxels[style * size + cell:][:1]][0]
                              for style in range(len(face.styles))] if callable(face.light) else [
                                  luxels[cell] if bright else (luxels[cell][0],) * 3] * len(face.styles)
                    if len(values) > 2:
                        padded = values + [(0, 0, 0)] * (4 - len(values))
                        values = [bytes(value[channel] for value in padded) for channel in range(3)]
                    else:
                        values = [bytes((*value, 255 if face.light else 0)) for value in values]
                    for tap in range(taps):
                        wanted = 0xff808080 if gray else int.from_bytes(values[tap], "little")
                        if atlas[start + tap * face.width + column] != wanted:
                            sys.exit(f"{name}: wrong luxel at {start + tap * face.width + column}")
    if len(black) > 1 or any(used[y * width + x] for x, y in black) or atlas[0] != 0xff808080:
        sys.exit(f"{name}: unlit faces share {black}")
    models = shot["models"]
    names = [*models]
    if names[0] != f"maps/{name.removesuffix('_again')}.bsp":
        sys.exit(f"{name}: models {names}")
    total = 0
    for model, info in models.items():
        if model.endswith(".mdl"):
            continue
        level = maps[0] if model == names[0] or model[0] == "*" else maps[names.index(model) - names.index("maps/b_box.bsp") + 1]
        members = level.models[int(model[1:]) if model[0] == "*" else 0]
        if model == names[0] and info["first"] or info["first"] < 0:
            sys.exit(f"{name}: {model} starts at {info['first']}")
        order = sorted({(kind(face.texture), level.names.index(face.texture) if face.texture in level.names else 99, face.texture)
                        for face in members})
        if len(order) != len(info["commands"]):
            sys.exit(f"{name}: {model} has commands {info['commands']} instead of {order}")
        for (_, _, texture), command, (title, *_) in zip(order, commands[info["first"]:], info["commands"]):
            wanted = array("I")
            for face in members:
                if face.texture == texture:
                    start = starts[id(face)]
                    for corner in range(2, len(face.points)):
                        wanted.extend((start, start + corner - 1, start + corner))
            count = command[0] if model == names[0] else len(wanted)
            drawn, whole = ([*zip(*[iter(corners)] * 3)] for corners in (indices[total:total + count], wanted))
            if title != texture and texture != "missing" or command != (count, 1, total, 0, 0) or count > len(wanted) or \
                    (not {*drawn} <= {*whole} or len({*drawn}) < len(drawn) if model == names[0] else drawn != whole):
                sys.exit(f"{name}: {model} {texture} draws {command}")
            total += len(wanted)
    if total != len(indices) or sum(len(info["commands"]) for info in models.values()) != len(commands):
        sys.exit(f"{name}: {len(indices)} indices, {len(commands)} commands")
    world, marks = maps[0], [*iter_unpack("<2I", load("marks"))]
    leaves = [[] for _ in world.leaves]
    for packed, surface in marks:
        leaves[packed >> 1].append(surface)
    if any(packed & 1 for packed, _ in marks) or [sorted(leaf) for leaf in leaves] != world.leaves:
        sys.exit(f"{name}: marks differ")
    surfaces = [*iter_unpack("<4f4I3fI3fI", load("surfaces"))]
    if len(surfaces) != len(world.faces):
        sys.exit(f"{name}: {len(surfaces)} surfaces")
    for face, surface in zip(world.faces, surfaces):
        corners = [*zip(*face.points)]
        if surface[6:8] != (len(face.points), starts[id(face)]) or max(abs(a - b) for a, b in zip(
                surface[:4] + surface[8:11] + surface[12:15], (*face.normal, face.dist, *map(min, corners), *map(max, corners)))) > 1e-3:
            sys.exit(f"{name}: surface {surface}")
    print(f"{name}: {len(vertices)} vertices, {len(indices)} indices, {len(marks)} marks and {blocks} lightmap blocks match", flush=True)
    return {"vertices": vertices, "atlas": (width, height, load("atlas"))}


def unlit():
    return Map({"wall": flat(84), "lamp": flat(230)}, [[
        Face(rect(0, 128, (-64, -64), (0, 64)), "wall", styles=(0, 3)), Face(rect(0, 128, (0, -64), (64, 64)), "wall"),
        Face(rect(0, 160, (-160, -120), (160, 120)), "lamp", styles=(0, 1, 2, 3))]])


def broken(version):
    wide, base = version != BSP29, Map({"wall": flat(84)}, [
        [Face(rect(0, 128, (-64, -64), (64, 64)), "wall", (9, 9, 9))], cube((-8,) * 3, (8,) * 3, "wall", [(9, 9, 9)] * 6)], splits=(100, 0))

    def edit(lump, layout, offset, value):
        lumps = base.lumps(version)
        data = bytearray(lumps[lump])
        pack_into(layout, data, offset, value)
        lumps[lump] = bytes(data)
        return join(version, lumps)

    def replace(lump, value):
        lumps = base.lumps(version)
        lumps[lump] = value
        return join(version, lumps)

    def header(lump, offset, size):
        data = bytearray(base.bsp(version))
        pack_into("<2i", data, 4 + lump * 8, offset, size)
        return bytes(data)

    number, short = ("<i", 4) if wide else ("<h", 2), "<I" if wide else "<H"
    size = {BSP29: 28, PSB2: 32, BSP2: 44}[version]
    marks = size - 4 - 2 * (4 if wide else 2)
    whole = base.bsp(version)
    fatal = {
        "header": whole[:60],
        "short": whole[:2],
        "version": b"\x1e\0\0\0" + whole[4:],
        "lump": header(7, len(whole) - 4, 4096),
        "offset": header(3, -16, 48),
        "size": header(7, 124, 21),
        "firstedge": edit(7, "<i", 8 if wide else 4, 1 << 20),
        "numedges": edit(7, number[0], 12 if wide else 8, -4),
        "plane": edit(7, number[0], 0, 999),
        "texinfo": edit(7, number[0], 16 if wide else 10, 999),
        "surfedge": edit(13, "<i", 0, -(1 << 31)),
        "edge": edit(12, short, 4 * (2 if wide else 1), 60000),
        "mark": edit(11, short, 0, 60000),
        "leafmarks": edit(10, short, size + marks, 60000),
        "contents": edit(10, "<i", size, 5),
        "leafs": replace(10, b""),
        "cycle": edit(5, number[0], {BSP29: 24, PSB2: 32, BSP2: 44}[version] + 4, 1),
        "nodeplane": edit(5, "<i", 0, 999),
        "nodes": replace(5, b""),
        "models": replace(14, b""),
        "modelfaces": edit(14, "<i", 60, 999),
        "visleafs": edit(14, "<i", 52, 999),
        "extents": edit(6, "<f", 4, 100),
        "nan": edit(6, "<f", 12, float("nan")),
        "textures": edit(2, "<i", 0, 1 << 28),
        "entities": replace(0, b""),
    }
    flattened = base.lumps(version)
    data = bytearray(flattened[7])
    for offset in range(0, len(data), 28 if wide else 20):
        pack_into(number[0], data, offset + (12 if wide else 8), 2)
    flattened[7] = bytes(data)
    tolerated = {
        "lines": join(version, flattened),
        "light": edit(7, "<i", 24 if wide else 16, 1 << 20),
        "vis": edit(10, "<i", size + 4, 1 << 20),
        "miptex": edit(2, "<i", 4, 1 << 20),
        "texture": edit(6, "<i", 32, 7),
        "child": edit(5, number[0], 4, -999),
    }
    return fatal, tolerated


rooms = {f"room_{name}": (room(), version, name != "2psb") for name, version in VERSIONS.items()}
seen = Map({"wall": flat(84)}, [[Face(rect(0, 128, (-64, -64), (64, 64)), "wall", (9, 9, 9))],
                               cube((-8,) * 3, (8,) * 3, "wall", [(9, 9, 9)] * 6)], splits=range(200, -1, -20), vis=(0,) * 12)
grids = {f"grid_{name}": (grid(*((130, 130) if version == BSP29 else (272, 256))), version, True)
         for name, version in VERSIONS.items()}
items = [(item((50, 50, 50)), False), (item(None), False)]
files = assets()
files |= {
    "quake.rc": b"\n",
    "localization/loc_english.txt": b"fixture = test\n",
    "gfx/colormap.lmp": colormap(),
    "progs/player.mdl": files["progs/triangle.mdl"],
    "progs.dat": progs((b"progs/player.mdl", b"maps/b_box.bsp", b"maps/b_dark.bsp")),
    "maps/b_box.bsp": items[0][0].bsp(BSP29),
    "maps/b_dark.bsp": items[1][0].bsp(BSP2),
}
for name, (level, version, bright) in (rooms | grids).items():
    files[f"maps/{name}.bsp"] = level.bsp(version)
    if bright:
        files[f"maps/{name}.lit"] = level.lit()
fatal, tolerated = [], []
for name, version in VERSIONS.items():
    files[f"maps/unlit_{name}.bsp"] = unlit().bsp(version)
    files[f"maps/seen_{name}.bsp"] = seen.bsp(version)
    for group, names in zip(broken(version), (fatal, tolerated)):
        for what, data in group.items():
            names.append(f"{what}_{name}")
            files[f"maps/{what}_{name}.bsp"] = data

steps = ["viewsize 120", "fov 90; fov_adapt 0", "crosshair 0; con_notifytime 0", "vid_width 640; vid_height 480; vid_restart"]
groups = {}


def step(text, check=None, group="session"):
    if check:
        groups.setdefault(group, []).append((len(steps), check))
    steps.append(text)


def ready(state, now, text):
    if not now["spawned"] or now["statics"] or now["efrags"]:
        sys.exit(f"{text}: {now}")
    if state.setdefault(text, now["live"]) != now["live"]:
        sys.exit(f"{text} leaked: {now} instead of {state[text]}")


def load(name):
    step(f"map {name}", ready)


def dump(name, maps, lit):
    def check(state, now, text):
        state["scene"] = verify(name, base / f"{name}_dump", now, maps, lit)
    step(f"dump {name}_dump", check, name)


def shoot(name, view, entities, draws=None, columns=28, rows=21, least=200):
    step("look " + " ".join(map(str, view)))

    def check(state, now, text):
        wanted = expect(now, view, entities, columns, rows)
        actual = read(base / name, now)
        if not actual:
            pixels = rasterize(base / name, now, state["scene"], wanted)
            actual = lambda *pixel: pixels[pixel]
        compare(name, wanted, actual, least)
        if draws is not None and now["brushes"] != draws:
            sys.exit(f"{name}: {now['brushes']} draws instead of {draws}")
    step(f"shot {name}", check, name.rpartition("_")[0])


def tour(name, level, bright, again):
    world, box, poster, sign = level.models
    load(name)
    dump(f"{name}{again}", [level, *(item for item, _ in items)], [bright, *(lit for _, lit in items)])
    shoot(f"{name}{again}_0", (0, 0, 0, 0, 0, 0), [Entity(world, lit=bright)], 4)
    placed = [
        ("*1", (120, -10, 0), (0, 0, 0), 0, box, bright), ("*2", (0, 0, 0), (0, 0, 0), 0, poster, bright),
        ("*3", (110, 60, 0), (0, 0, 0), 1, sign, bright), ("maps/b_box.bsp", (140, 20, -40), (0, 45, 0), 0, items[0][0].faces, False),
        ("maps/b_dark.bsp", (140, -40, -20), (0, 0, 0), 0, items[1][0].faces, False),
    ]
    for turn in range(2):
        if turn:
            placed[0] = "*1", (100, 5, 20), (20, 30, 10), 0, box, bright
        for slot, (model, origin, angles, frame, *_) in enumerate(placed):
            step(f"place {slot} {model} {frame} " + " ".join(map(str, origin + angles)))
        entities = [Entity(world, lit=bright)] + [Entity(faces, origin, angles, frame, lit, -1 / 1024)
                                                 for _, origin, angles, frame, faces, lit in placed]
        if turn:
            step("viewsize 80")
        shoot(f"{name}{again}_{1 + turn}", ((0, 0, 0, 0, 0, 0), (-60, 30, 0, 10, -20, 5))[turn], entities, 9)
    step("viewsize 120")
    shoot(f"{name}{again}_3", (0, 0, 0, 0, 180, 0), [Entity(world, lit=bright)], 4)


def statics():
    step("static *1 -800 0 0")
    counts = []

    def check(state, now, text):
        counts.append(now["brushes"])
        if now["statics"] != 1 or now["efrags"] < 2 or len(counts) == 2 and counts[1] != counts[0] + 1:
            sys.exit(f"static entity: {now} after {counts}")
    step("r_novis 0", check)
    step("r_novis 1", check)
    step("r_novis 0")


for name, (level, version, bright) in rooms.items():
    tour(name, level, bright, "")
    statics()
    grid_name = name.replace("room", "grid")
    level, _, bright = grids[grid_name]
    load(grid_name)
    dump(grid_name, [level, *(item for item, _ in items)], [bright, *(lit for _, lit in items)])
    corner = level.faces[-1].points[0]
    shoot(f"{grid_name}_0", (corner[0] - 100, corner[1] - 100, 60, 90, 0, 0), [Entity(level.models[0], lit=bright)], 1, 5, 4, 8)


def visible(state, now, text):
    if now["statics"] != 1 or now["brushes"] != 2:
        sys.exit(f"cut visibility hid a static entity: {now}")


def empty(state, now, text):
    if not now["spawned"] or now["brushes"]:
        sys.exit(f"{text} drew faces without triangles: {now}")


def rejected(state, now, text):
    if now["spawned"] or now["errors"]:
        sys.exit(f"{text} accepted a broken map: {now}")


for name in fatal:
    step(f"map {name}", rejected)
for name in tolerated:
    load(name)
for name in VERSIONS:
    load(f"unlit_{name}")
    dump(f"unlit_{name}", [unlit(), *(item for item, _ in items)], [False, *(lit for _, lit in items)])
    shoot(f"unlit_{name}_0", (0, 0, 0, 0, 0, 0), [Entity(unlit().models[0], lit=None)], 2, 16, 12, 100)
    load(f"seen_{name}")
    step("static *1 30 0 0")
    step("viewsize 120", visible)
name, (level, version, bright) = next(iter(rooms.items()))
step("vid_restart")
tour(name, level, bright, "_again")
step("disconnect")
step("game bare")
for name in VERSIONS:
    step(f"map lines_{name}", empty)
step("disconnect")


def inspect(group):
    state = {}
    for index, check in groups[group]:
        check(state, states[index], steps[index])


with tempfile.TemporaryDirectory(dir=Path(sys.argv[1]).resolve()) as temp:
    build, base = Path(sys.argv[1]).resolve(), Path(temp) / "id1"
    base.mkdir()
    (base / "pak0.pak").write_bytes(pak(files))
    (Path(temp) / "bare").mkdir()
    (Path(temp) / "bare/progs.dat").write_bytes(progs((b"progs/player.mdl",)))
    (Path(temp) / "script.txt").write_text("".join(f"{text}\n" for text in steps))
    env = dict(os.environ, HOME=temp, SDL_VIDEODRIVER="dummy", SDL_AUDIODRIVER="dummy", MTL_DEBUG_LAYER="1")
    try:
        result = subprocess.run([build / "world-test", "-basedir", temp, "-noudp", "-nosteam", "-noaddons"],
                                cwd=temp, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=240)
    except subprocess.TimeoutExpired as error:
        sys.exit((error.stdout or b"").decode(errors="replace")[-6000:] + "\nworld timed out")
    output = result.stdout.decode(errors="replace")
    if result.returncode or "world steps finished" not in output:
        sys.exit(output[-6000:] + f"\nworld failed ({result.returncode})")
    for name in VERSIONS:
        if f"Mod_LoadModel: maps/short_{name}.bsp is truncated" not in output:
            sys.exit(output[-6000:] + f"\nread past the end of short_{name}")
    if darwin and "Metal API Validation Enabled" not in output:
        sys.exit(output[-6000:] + "\nran without Metal validation")
    states = json.loads((Path(temp) / "report.json").read_text())
    if len(states) != len(steps) or any(now["errors"] for now in states):
        sys.exit(output[-6000:] + f"\n{len(states)} of {len(steps)} steps, errors in {[text for text, now in zip(steps, states) if now['errors']]}")
    with ProcessPoolExecutor(3, get_context("fork")) as pool:
        for _ in pool.map(inspect, groups):
            pass
    print(output.strip().splitlines()[-1])
print(f"{len(rooms) + len(grids) + 2 * len(VERSIONS)} maps, {len(fatal)} rejected and {len(tolerated)} repaired maps passed")
