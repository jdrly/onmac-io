from concurrent.futures import ProcessPoolExecutor
from functools import lru_cache, partial
from itertools import product
import json
from math import floor, pi, radians, sin, tan
from multiprocessing import get_context
import os
from pathlib import Path
import random
from struct import unpack, unpack_from
import subprocess
import sys
import tempfile
import zlib

from bsp import BSP29, Face, Map, rect
from fixture import assets, colormap, pak, progs


WIDTH, HEIGHT, TABLE = 320, 240, 128 ** 3
NOISE = 9 / 255
NAIVE, RIEMERSMA, OKLAB = range(3)
OFF, FINE, COARSE, BANDED = range(4)
darwin = sys.platform == "darwin"
PALETTE = [((index >> 5) * 36, (index >> 2 & 7) * 36, (index & 3) * 85) for index in range(256)]
TEXTURES = {"wall": (bytes([140]) * 8 + bytes([93]) * 8) * 8 + (bytes([18]) * 8 + bytes([182]) * 8) * 8, "lamp": bytes([110]) * 256}
FACES = [("wall", 80, rect(0, 220, (-320, -240), (320, 240)), 4), ("lamp", 50, rect(0, 180, (-150, -100), (-30, 30)), 1),
         ("wall", 110, [(150, 20, -90), (150, -10, 70), (150, 110, 90), (150, 130, -40)], 3)]
DEFAULTS = {
    "gamma": 1, "contrast": 1, "vid_fsaa": 1, "r_scale": 1, "r_softemu": OFF, "r_softemu_metric": -1, "r_dither": 0, "r_waterwarp": 0,
    "gl_polyblend": 0, "crosshair": 0, "v_cshift": (0, 0, 0, 0),
}
RED, BLACK = (200, 40, 40, 40), (0, 0, 0, 50)
WATER = 130, 80, 50, 50


def room(contents):
    return Map(TEXTURES, [[Face(points, name, (light,) * 3, scale=scale) for name, light, points, scale in FACES]], contents=[contents] * 2)


SHOTS = [
    ("dry", "base", {}),
    ("dry", "cross", {"crosshair": 1}),
    ("dry", "graded", {"gamma": 0.7, "contrast": 1.4}),
    ("dry", "bright", {"contrast": 5, "crosshair": 1}),
    ("dry", "tinted", {"v_cshift": RED, "gl_polyblend": 1, "crosshair": 1}),
    ("dry", "untinted", {"v_cshift": RED}),
    ("dry", "half", {"r_scale": 2, "crosshair": 1}),
    ("dry", "third", {"r_scale": 3, "v_cshift": RED, "gl_polyblend": 1, "crosshair": 1}),
    ("dry", "quarter", {"r_scale": 4, "gamma": 0.8, "v_cshift": RED, "gl_polyblend": 1, "crosshair": 1}),
    ("dry", "smooth", {"vid_fsaa": 4, "crosshair": 1}),
    ("dry", "smooth_tint", {"vid_fsaa": 4, "gamma": 1.3, "v_cshift": RED, "gl_polyblend": 1, "crosshair": 1}),
    ("dry", "smooth_half", {"vid_fsaa": 4, "r_scale": 2, "v_cshift": RED, "gl_polyblend": 1, "crosshair": 1}),
    ("dry", "dithered", {"r_dither": 1}),
    ("dry", "fine", {"r_softemu": FINE, "crosshair": 1}),
    ("dry", "fine_naive", {"r_softemu": FINE, "r_softemu_metric": NAIVE}),
    ("dry", "fine_riemersma", {"r_softemu": FINE, "r_softemu_metric": RIEMERSMA}),
    ("dry", "fine_dithered", {"r_softemu": FINE, "r_dither": 1, "crosshair": 1}),
    ("dry", "fine_scaled", {"r_softemu": FINE, "r_dither": 1, "r_scale": 3, "gamma": 0.8}),
    ("dry", "fine_tinted", {"r_softemu": FINE, "gamma": 0.8, "contrast": 1.2, "v_cshift": RED, "gl_polyblend": 1, "crosshair": 1}),
    ("dry", "fine_negative", {"r_softemu": FINE, "gamma": 0.8, "v_cshift": (-400, 100, 0, 60), "gl_polyblend": 1}),
    ("dry", "fine_shaded", {"r_softemu": FINE, "v_cshift": BLACK, "gl_polyblend": 1, "crosshair": 1}),
    ("dry", "coarse", {"r_softemu": COARSE, "r_dither": 1}),
    ("dry", "banded", {"r_softemu": BANDED, "r_dither": 1}),
    ("lit", "base", {}),
    ("lit", "banded", {"r_softemu": BANDED, "r_dither": 1}),
    ("wet", "base", {}),
    ("wet", "cross", {"crosshair": 1}),
    ("wet", "warped", {"r_waterwarp": 1, "crosshair": 1}),
    ("wet", "warped_tint", {"r_waterwarp": 1, "gl_polyblend": 1, "crosshair": 1}),
    ("wet", "warped_half", {"r_waterwarp": 1, "r_scale": 2, "gamma": 0.8, "gl_polyblend": 1}),
    ("wet", "warped_smooth", {"r_waterwarp": 1, "vid_fsaa": 4}),
    ("wet", "warped_fine", {"r_waterwarp": 1, "r_softemu": FINE, "gl_polyblend": 1}),
    ("wet", "stretched", {"r_waterwarp": 2}),
]
CAPTURES = {
    "plain": {}, "sampled": {"vid_fsaa": 4, "r_scale": 2, "gamma": 0.8}, "emulated": {"r_softemu": FINE, "r_scale": 3, "contrast": 1.3},
}
CYCLE = [
    {"r_scale": 2}, {"vid_fsaa": 4}, {"r_softemu": FINE, "gamma": 0.8}, {"vid_fsaa": 2, "r_scale": 3, "r_softemu": BANDED},
    {"r_softemu": COARSE, "r_dither": 1},
]
MODES = [(400, 300), (WIDTH, HEIGHT)]


def commands(changes):
    values = [" ".join(map(str, value)) if isinstance(value, tuple) else value for value in (DEFAULTS | changes).values()]
    return "; ".join(f"{name} {value}" for name, value in zip(DEFAULTS, values))


def tinted(map_name, settings):
    if not settings["gl_polyblend"]:
        return None
    color = WATER if map_name == "wet" else settings["v_cshift"]
    return [value / 255 for value in (*color[:3], floor(color[3] * 2.56) if map_name == "wet" else color[3])]


def chosen_metric(map_name, settings):
    wanted = settings["r_softemu_metric"]
    return wanted if wanted >= 0 else NAIVE if settings["r_softemu"] == BANDED and map_name != "lit" else OKLAB


def expand(value):
    return value / 12.92 if value <= 0.04045 else ((value + 0.055) / 1.055) ** 2.4


def measure(color, metric):
    if metric == NAIVE:
        return color
    red, green, blue = map(expand, color)
    if metric == RIEMERSMA:
        return red, green, blue
    cones = [sum(weight * value for weight, value in zip(row, (red, green, blue))) ** (1 / 3) for row in (
        (0.4122214708, 0.5363325363, 0.0514459929), (0.2119034982, 0.6806995451, 0.1073969566), (0.0883024619, 0.2817188376, 0.6299787005))]
    return [scale * sum(weight * value for weight, value in zip(row, cones)) for scale, row in (
        (1.25, (0.2104542553, 0.7936177850, -0.0040720468)), (1, (1.9779984951, -2.4285922050, 0.4505937099)),
        (1.5, (0.0259040371, 0.7827717662, -0.8086757660)))]


def distance(a, b, metric):
    red, green, blue = ((left - right) ** 2 for left, right in zip(a, b))
    if metric != RIEMERSMA:
        return red + green + blue
    mean = (a[0] + b[0]) / 2
    return (2 + mean) * red + 4 * green + (3 - mean) * blue


def check_table(name, table, metric):
    if len(table) != TABLE + 1024:
        sys.exit(f"{name}: palette holds {len(table)} bytes")
    shades = [measure([value / 255 for value in color], metric) for color in PALETTE]
    choice = random.Random(metric)
    cells = [*product((0, 63, 64, 127), repeat=3), *([choice.randrange(128) for _ in range(3)] for _ in range(1500))]
    for red, green, blue in cells:
        color = measure([(value << 1 | value >> 6) / 255 for value in (red, green, blue)], metric)
        away = [distance(color, shade, metric) for shade in shades]
        seen = table[(blue * 128 + green) * 128 + red]
        if away[seen] > min(away) * 1.0001 + 1e-7:
            sys.exit(f"{name}: cell {red} {green} {blue} holds {seen} at {away[seen]} instead of {away.index(min(away))} at {min(away)}")


def regrade(value, settings):
    return clamp(value * clamp(settings["contrast"], 1, 2), 0, 1) ** settings["gamma"]


def mixed(color, blend):
    return color if not blend else [value + (shift - value) * blend[3] for value, shift in zip(color, blend)]


def check_remapped(name, table, settings, blend):
    for index, color in enumerate(PALETTE):
        wanted = [regrade(value, settings) * 255 for value in mixed([value / 255 for value in color], blend)]
        seen = table[TABLE + index * 4:][:3]
        if max(abs(a - b) for a, b in zip(seen, wanted)) > 0.52:
            sys.exit(f"{name}: palette entry {index} became {[*seen]} instead of {wanted}")


def bayer(x, y):
    value = 0
    for bit in range(4):
        across, down = x >> bit & 1, y >> bit & 1
        value = value * 4 + ((across ^ down) << 1 | across)
    return value / 256


def peaked(value):
    centered = value * 2 - 1
    size = 1 - abs(centered) ** 0.5
    return size if centered < 0 else -size


def clamp(value, low, high):
    return min(max(value, low), high)


class Picture:
    def __init__(self, path, size):
        self.width, self.height = size
        self.rgb = path.read_bytes()
        if len(self.rgb) != self.width * self.height * 3:
            sys.exit(f"{path.name}: {len(self.rgb)} bytes")

    def __call__(self, x, y):
        offset = ((self.height - 1 - y) * self.width + x) * 3
        return tuple(self.rgb[offset:offset + 3])


class Finish:
    def __init__(self, name, settings, blend, table):
        self.settings, self.table = settings, table
        self.emulated = settings["r_softemu"]
        self.shift = blend if self.emulated and blend and any(blend[:3]) else None
        self.blend = None if self.shift else blend
        original = settings["gamma"] == 1 and settings["contrast"] == 1 and not self.shift
        self.colors = [*map(tuple, PALETTE)] if original else [tuple(table[TABLE + index * 4:][:3]) for index in range(256)] if table else None

    def ranges(self, color, blended):
        slack = 0.55 / 255
        lows, highs = [value / 255 - slack for value in color], [value / 255 + slack for value in color]
        if blended and self.blend:
            lows, highs = ([value + side * 0.2 / 255 for value in mixed(values, self.blend)] for side, values in ((-1, lows), (1, highs)))
        return [(clamp(low, 0, 1), clamp(high, 0, 1)) for low, high in zip(lows, highs)]

    def entries(self, ranges):
        spans = [range(floor(clamp(low, 0, 1) * 127 + 0.499), floor(clamp(high, 0, 1) * 127 + 0.501) + 1) for low, high in ranges]
        return {self.colors[self.table[(blue * 128 + green) * 128 + red]] for red, green, blue in product(*spans)}

    @lru_cache(None)
    def textured(self, color):
        weight = sum(share * (value / 255) ** 0.5 for share, value in zip((0.25, 0.625, 0.125), color)) * NOISE
        found = set()
        for step in range(-60, 61):
            found |= self.entries(self.grain(self.ranges(color, True), step / 60 * weight))
        return found

    @staticmethod
    def grain(ranges, noise):
        ends = [(low ** 0.5 + noise, high ** 0.5 + noise) for low, high in ranges]
        return [(0 if low < 0 < high else min(low * low, high * high), max(low * low, high * high)) for low, high in ends]

    @lru_cache(None)
    def allowed(self, color, blended, noise):
        ranges = self.ranges(color, blended)
        return self.entries(self.grain(ranges, noise) if noise else ranges)

    def matches(self, seen, color, blended, x, y):
        settings = self.settings
        if self.emulated == COARSE:
            return seen in self.textured(color)
        if self.emulated:
            noise = 0
            if self.emulated == FINE and settings["r_dither"]:
                scale = settings["r_scale"]
                noise = peaked(bayer(floor((x + 0.5) / scale) & 15, floor((y + 0.5) / scale) & 15)) * NOISE
            return seen in self.allowed(color, blended, noise)
        slack = 0.55 + (settings["r_dither"] != 0) * 0.55
        return all(regrade(low, settings) * 255 - slack <= value <= regrade(high, settings) * 255 + slack
                   for value, (low, high) in zip(seen, self.ranges(color, blended)))


def banded_colors():
    colors = {}
    for name, light, *_ in FACES:
        for index in {*TEXTURES[name]}:
            level = floor(light / 255 * 63 + 0.5) / 63
            key = tuple(floor(min(value * light / 255 * 2, 255) + 0.5) for value in PALETTE[index])
            colors[key] = tuple(floor(min(value * level * 2, 255) + 0.5) for value in PALETTE[index])
    return colors


def check_picture(map_name, name, settings, shot, table):
    blend, warp = tinted(map_name, settings), settings["r_waterwarp"] == 1
    read = lambda tag: Picture(base / f"{map_name}_{tag}.rgb", shot["size"])
    plain, crossed, image = read("base"), read("cross" if map_name != "lit" else "base"), read(name)
    finish, scale, smooth = Finish(name, settings, blend, table), settings["r_scale"], settings["vid_fsaa"] > 1
    left, top, width, height = shot["rect"]
    across, down = width // scale, height // scale
    banding = banded_colors() if settings["r_softemu"] == BANDED else None
    glyph = {(x, y) for x in range(WIDTH // 2 - 24, WIDTH // 2 + 24) for y in range(HEIGHT // 2 - 48, HEIGHT // 2 + 24)
             if plain(x, y) != crossed(x, y)}
    if map_name != "lit" and not 4 <= len(glyph) <= 64:
        sys.exit(f"{name}: crosshair covers {len(glyph)} pixels")

    def shaded(color):
        if not banding:
            return color
        known = min(banding, key=lambda key: max(abs(a - b) for a, b in zip(key, color)))
        return banding[known] if max(abs(a - b) for a, b in zip(known, color)) <= 2 else None

    def sources(x, y):
        u, v = (x + 0.5) / width, (y + 0.5) / height
        if warp:
            aspect, amount, time = width / height, 1 / 256, shot["clock"]
            sizes = amount, amount * aspect
            s, t = sizes[0] + u * (1 - 2 * sizes[0]), sizes[1] + (1 - v) * (1 - 2 * sizes[1])
            u, v = s + sizes[0] * sin(t / aspect * 8 * pi + time), 1 - (t + sizes[1] * sin(s * 8 * pi + time))
        texels = [{clamp(floor(place * count + side), 0, count - 1) for side in (-0.04, 0.04)}
                  for place, count in ((u, across), (v, down))]
        if smooth and warp:
            texels = [{clamp(floor(place * count - 0.5) + side, 0, count - 1) for side in (0, 1)}
                      for place, count in ((u, across), (v, down))]
        spread = 0 if scale == 1 and not smooth else 1
        places = [{clamp(floor((texel + 0.5) * size / count) + side, 0, size - 1) for texel in group for side in range(-spread, spread + 1)}
                  for group, size, count in zip(texels, (width, height), (across, down))]
        return {plain(left + column, top + row) for column in places[0] for row in places[1]}

    checked, mixtures, strays, blocks = 0, 0, [], {}
    for y in range(HEIGHT):
        for x in range(WIDTH):
            inside = left <= x < left + width and top <= y < top + height
            seen = image(x, y)
            if not inside:
                wanted = {plain(x, y)}
            elif (x, y) in glyph and settings["crosshair"]:
                wanted, inside = {crossed(x, y)}, False
            else:
                wanted = sources(x - left, y - top)
            if smooth and inside and len(wanted) > 1:
                mixtures += 1
                continue
            colors = [shaded(color) if inside else color for color in wanted]
            if None in colors:
                continue
            checked += 1
            if not any(finish.matches(seen, color, inside, x, y) for color in colors):
                strays.append(f"pixel {x} {y} is {seen}, not from {wanted}")
            if inside and scale > 1 and not warp and not settings["r_dither"]:
                block = floor((x - left + 0.5) * across / width), floor((y - top + 0.5) * down / height)
                if blocks.setdefault(block, seen) != seen:
                    sys.exit(f"{map_name} {name}: pixel {x} {y} is {seen} inside a block of {blocks[block]}")
    if len(strays) > (checked // 400 if scale > 1 else 0):
        sys.exit(f"{map_name} {name}: {len(strays)} strays, first {strays[0]}")
    if checked < WIDTH * HEIGHT * (0.5 if smooth else 0.9):
        sys.exit(f"{map_name} {name}: only {checked} usable pixels")
    changed = sum(plain(x, y) != image(x, y) for y in range(HEIGHT) for x in range(WIDTH))
    if name not in ("base", "cross", "untinted") and not changed:
        sys.exit(f"{map_name} {name}: nothing changed")
    print(f"{map_name} {name}: {checked - len(strays)} of {checked} pixels match, {mixtures} on edges, {changed} changed", flush=True)


def check_frame(map_name, name, settings, shot):
    blend, emulated, frame = tinted(map_name, settings), settings["r_softemu"], shot["frame"]
    left, top, width, height = shot["rect"]
    scale, warp, dither = settings["r_scale"], settings["r_waterwarp"] == 1 and map_name == "wet", settings["r_dither"]
    apart, shifted = scale > 1 or warp, bool(blend and emulated and any(blend[:3]))
    mixing, contrast = bool(blend) and not shifted, clamp(settings["contrast"], 1, 2)
    grade = [settings["gamma"], contrast, NOISE * dither if emulated == FINE else 0, 1 / scale]
    raw = settings["gamma"] == 1 and contrast == 1
    wanted = {
        "passes": 1 + apart, "drawn": "warp" if warp else "scale" if scale > 1 else "blend" if mixing else "", "blended": int(mixing),
        "view": [0, 0, width // scale, height // scale] if apart else [left, top, width, height],
        "output": ("dithered" if grade[2] else "palette") if emulated else "plain" if raw else "graded", "grade": grade,
        "shift": blend if shifted else [0] * 4, "original": int(bool(emulated and raw and not shifted)),
    }
    if apart or mixing:
        wanted |= {"rect": [left, top, width, height], "blend": blend if mixing else [0] * 4}
    if apart:
        wanted["lens"] = [warp / 256, width / height, shot["clock"], int(warp and settings["vid_fsaa"] > 1)]
    for key, value in wanted.items():
        seen, pairs = frame[key], [(value, frame[key])] if not isinstance(value, list) else [*zip(value, frame[key])]
        if any(abs(a - b) > 1e-4 if not isinstance(a, str) else a != b for a, b in pairs):
            sys.exit(f"{map_name} {name}: {key} is {seen} instead of {value}")
    if settings["r_waterwarp"] == 2:
        wave = sin(shot["clock"] * 1.5) * 0.03
        matrix, fov = shot["viewproj"], shot["fov"]
        for index, factor, angle in ((4, 0.97 + wave, fov[0]), (9, 1.03 - wave, fov[1])):
            if abs(abs(1 / matrix[index]) - tan(radians(angle) / 2) * factor) > 1e-4:
                sys.exit(f"{map_name} {name}: projection {matrix[index]} for {angle} degrees at {shot['clock']}")


def inspect(item):
    index, map_name, name, changes = item
    settings, shot = DEFAULTS | changes, states[index]
    screen = {OFF: settings["r_dither"] / 255, COARSE: NOISE * settings["r_dither"]}.get(settings["r_softemu"], 0)
    dither = [screen, screen if settings["r_softemu"] == COARSE else 0]
    if any(abs(a - b) > 1e-6 for a, b in zip(shot["dither"], dither)) or shot["scale"] != settings["r_scale"]:
        sys.exit(f"{map_name} {name}: dither {shot['dither']} at scale {shot['scale']}")
    table = None
    if settings["r_softemu"]:
        table = (base / f"{map_name}_{name}.palette").read_bytes()
        check_table(name, table, chosen_metric(map_name, settings))
        blend = tinted(map_name, settings)
        if settings["gamma"] != 1 or settings["contrast"] != 1 or (blend and any(blend[:3])):
            check_remapped(name, table, settings, blend if blend and any(blend[:3]) else None)
    if not darwin:
        check_frame(map_name, name, settings, shot)
    elif name != "stretched":
        check_picture(map_name, name, settings, shot, table)


def decode_png(data):
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        sys.exit("bad PNG signature")
    width, height, depth, kind, *rest = unpack(">2I5B", data[16:29])
    packed, offset = b"", 8
    while offset < len(data):
        size, tag = unpack_from(">I4s", data, offset)
        body = data[offset + 8:offset + 8 + size]
        if zlib.crc32(tag + body) != unpack_from(">I", data, offset + 8 + size)[0]:
            sys.exit(f"bad PNG {tag} checksum")
        packed += body if tag == b"IDAT" else b""
        offset += size + 12
    channels = {2: 3, 6: 4}.get(kind)
    if depth != 8 or any(rest) or not channels or tag != b"IEND":
        sys.exit(f"unexpected PNG format {depth} {kind} {rest}")
    raw, stride, rows = zlib.decompress(packed), width * channels, []
    if len(raw) != (stride + 1) * height:
        sys.exit(f"PNG holds {len(raw)} bytes")
    above = bytes(stride)
    for start in range(0, len(raw), stride + 1):
        kind, row = raw[start], bytearray(raw[start + 1:start + 1 + stride])
        for index in range(stride):
            before, corner = (row[index - channels], above[index - channels]) if index >= channels else (0, 0)
            up = above[index]
            if kind == 4:
                guess = before + up - corner
                near = min((abs(guess - before), 0, before), (abs(guess - up), 1, up), (abs(guess - corner), 2, corner))[2]
            row[index] = row[index] + (0, before, up, (before + up) // 2, near if kind == 4 else 0)[kind] & 255
        rows.append(row)
        above = row
    return width, height, b"".join(bytes(row[index:index + 3]) for row in rows for index in range(0, stride, channels))


def decode_tga(data):
    skip, mapped, kind, width, height, depth, flags = unpack("<3B9x2H2B", data[:18])
    size = width * height * 3
    pixels = data[18 + skip:]
    if (mapped, kind, depth) != (0, 2, 24) or len(pixels) != size:
        sys.exit(f"unexpected TGA header {mapped, kind, width, height, depth, flags}")
    rows = [pixels[start:start + width * 3] for start in range(0, size, width * 3)]
    if not flags & 0x20:
        rows.reverse()
    return width, height, b"".join(bytes((row[index + 2], row[index + 1], row[index])) for row in rows for index in range(0, width * 3, 3))


def failure(check, item):
    try:
        check(item)
    except SystemExit as error:
        return str(error)


def check_capture(item):
    tag, kind, index = item
    data = next(base.glob(f"{tag}_{kind}*.{kind}")).read_bytes()
    if darwin:
        rgb = (base / f"capture_{tag}.rgb").read_bytes()
        stride = WIDTH * 3
        wanted = b"".join(rgb[start:start + stride] for start in range(len(rgb) - stride, -1, -stride))
    else:
        wanted = bytes(value for y in range(HEIGHT) for x in range(WIDTH)
                       for value in (x * 255 // (WIDTH - 1), y * 255 // (HEIGHT - 1), 64))
    decoded = (base / f"{tag}_{kind}0000.decoded").read_bytes()
    if states[index]["size"] != [WIDTH, HEIGHT]:
        sys.exit(f"{tag} {kind}: client decoded {states[index]['size']}")
    decoded = b"".join(decoded[start:start + 3] for start in range(0, len(decoded), 4))
    if kind == "jpg":
        if data[:2] != b"\xff\xd8" or data[-2:] != b"\xff\xd9" or data[6:11] != b"JFIF\0":
            sys.exit(f"{tag}: bad JPEG header {data[:12]}")
        error = sum(abs(a - b) for a, b in zip(decoded, wanted)) / len(wanted)
        if len(decoded) != len(wanted) or error > 4:
            sys.exit(f"{tag} jpg: {error} mean error")
        return
    if (decode_png if kind == "png" else decode_tga)(data) != (WIDTH, HEIGHT, wanted) or decoded != wanted:
        sys.exit(f"{tag} {kind}: pixels drifted")


steps, shots, captures, cycles, idle = [
    "viewsize 90; hudstyle 0; scr_sbaralpha 1", "fov 90; fov_adapt 0", "con_notifytime 0; gl_texturemode GL_NEAREST", f"vid_width {WIDTH}; vid_height {HEIGHT}; vid_restart",
], [], [], [], []
current = None
for map_name, name, changes in SHOTS:
    if map_name != current:
        steps += [commands({}), f"map {map_name}", "look 0 0 0 0 0 0"]
        current = map_name
    steps.append(commands(changes))
    shots.append((len(steps), map_name, name, changes))
    steps.append(f"post {map_name}_{name}")
steps += [commands({}), "map dry", "look 0 0 0 0 0 0"]
for tag, changes in CAPTURES.items():
    steps += [commands(changes), f"post capture_{tag}"]
    for kind in ("png", "jpg", "tga"):
        steps += [f"cl_screenshotname {tag}_{kind}", f"screenshot {kind}{' 95' * (kind == 'jpg')}"]
        captures.append((tag, kind, len(steps)))
        steps.append(f"decode {tag}_{kind}0000")
for turn in range(20):
    width, height = MODES[turn % len(MODES)]
    steps += [commands(CYCLE[turn % len(CYCLE)]), f"vid_width {width}; vid_height {height}; vid_restart"]
    cycles.append(len(steps))
    steps.append(f"post cycle{turn}")
steps.append(commands(CYCLE[2]))
for turn in range(4):
    idle.append(len(steps))
    steps.append("post idle")
steps.append("gamma 0.9")
regraded = len(steps)
steps += ["post idle", "disconnect"]


def run():
    (Path(temp) / "script.txt").write_text("".join(f"{text}\n" for text in steps))
    env = dict(os.environ, HOME=temp, SDL_VIDEODRIVER="dummy", SDL_AUDIODRIVER="dummy", MTL_DEBUG_LAYER="1")
    result = subprocess.run([build / "world-test", "-basedir", temp, "-noudp", "-nosteam", "-noaddons"], cwd=temp, env=env,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=240)
    output = result.stdout.decode(errors="replace")
    if result.returncode or "world steps finished" not in output:
        sys.exit(output[-6000:] + f"\npostprocessing failed ({result.returncode})")
    if darwin and "Metal API Validation Enabled" not in output:
        sys.exit(output[-6000:] + "\nran without Metal validation")
    report = json.loads((Path(temp) / "report.json").read_text())
    if len(report) != len(steps) or any(now["errors"] for now in report):
        sys.exit(output[-6000:] + f"\nerrors in {[text for text, now in zip(steps, report) if now['errors']]}")
    return report


files = assets()
files |= {
    "quake.rc": b"\n",
    "localization/loc_english.txt": b"fixture = test\n",
    "gfx/palette.lmp": bytes(value for color in PALETTE for value in color),
    "gfx/colormap.lmp": colormap(),
    "progs/player.mdl": files["progs/triangle.mdl"],
    "progs.dat": progs(),
    "maps/dry.bsp": room(-1).bsp(BSP29),
    "maps/lit.bsp": room(-1).bsp(BSP29),
    "maps/lit.lit": room(-1).lit(),
    "maps/wet.bsp": room(-3).bsp(BSP29),
}

if __name__ == "__main__":
    with tempfile.TemporaryDirectory(dir=Path(sys.argv[1]).resolve()) as temp:
        build, base = Path(sys.argv[1]).resolve(), Path(temp) / "id1"
        base.mkdir()
        (base / "pak0.pak").write_bytes(pak(files))
        states = run()
        with ProcessPoolExecutor(3, get_context("fork")) as pool:
            failures = [*filter(None, [*pool.map(partial(failure, inspect), shots), *pool.map(partial(failure, check_capture), captures)])]
        if failures:
            sys.exit("\n".join(failures))
        period = len(CYCLE) * len(MODES)
        for turn, index in enumerate(cycles):
            setting, mode, now = CYCLE[turn % len(CYCLE)], MODES[turn % len(MODES)], states[index]
            if now["size"] != [*mode] or now["scale"] != setting.get("r_scale", 1) or now["composited"] != ("r_scale" in setting):
                sys.exit(f"cycle {turn}: {now['size']} at scale {now['scale']} after vid_restart")
            if turn < period:
                continue
            first = states[cycles[turn - period]]
            if now["live"] != first["live"] or now["sampled"] != first["sampled"]:
                sys.exit(f"cycle {turn}: {now['live']} live and {now['sampled']} samples after {first['live']} and {first['sampled']}")
            for suffix, size in ((".rgb", None), (".palette", TABLE)):
                before, after = (base / f"cycle{number}{suffix}" for number in (turn - period, turn))
                if (suffix == ".palette" and "r_softemu" in setting or suffix == ".rgb" and darwin) and before.read_bytes()[:size] != after.read_bytes()[:size]:
                    sys.exit(f"cycle {turn}: {suffix} changed after vid_restart")
        warm = [states[index]["built"] for index in (*idle, regraded)]
        if any(built != warm[0] for built in warm[:-1]) or warm[-1] != [*warm[0][:3], warm[0][3] + 1]:
            sys.exit(f"warm frames built {warm}")
    print(f"{len(shots)} postprocessed views, {len(captures)} screenshots and {len(cycles)} restarts passed")
