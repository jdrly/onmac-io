from hashlib import sha256
import json
from math import floor
import os
from pathlib import Path
from statistics import median
from struct import pack
import subprocess
import sys
import tempfile
from textwrap import wrap
from zipfile import ZipFile

from fixture import assets, colormap, level, lmp, pak, progs


darwin = sys.platform == "darwin"
BLUE, NUDGE, TOLERANCE = (0, 0, 255), 0.61803399 / 4, 3
SHAPES = dict(zip("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.:/()'-,]", (
    "4AHHVHH", "UHHUHHU", "EHGGGHE", "UHHHHHU", "VGGUGGV", "VGGUGGG", "EHGNHHF", "HHHVHHH", "E44444E", "72222IC", "HIKOKIH", "GGGGGGV",
    "HRLLHHH", "HHPLJHH", "EHHHHHE", "UHHUGGG", "EHHHLID", "UHHUKIH", "FGGE11U", "V444444", "HHHHHHE", "HHHHHA4", "HHHLLRH", "HHA4AHH",
    "HHA4444", "V1248GV", "EHJLPHE", "4C4444E", "EH1248V", "V2421HE", "26AIV22", "VGU11HE", "68GUHHE", "V124888", "EHHEHHE", "EHHF12C",
    "00000CC", "0CC0CC0", "011248G", "2488842", "8422248", "4480000", "000V000", "0000448", "E22222E")))


def colour(index):
    if index in (120, 200):
        return (240, 240, 240) if index == 120 else (250, 190, 40)
    return (0, 0, 0) if not index else tuple((index * step + base) % 226 + 15 for step, base in ((59, 20), (97, 140), (151, 70)))


def glyph(code):
    shape = SHAPES.get(chr(code & 127).upper())
    if code & 127 == 32:
        rows = [0] * 8
    elif shape:
        rows = [int(row, 32) << 2 for row in shape]
        rows = [0, *rows] if chr(code & 127).islower() else [*rows, 0]
    else:
        rows = [(code * 37 + row * 91 + 17) & 126 for row in range(8)]
    return [[(200 if code & 128 else 120) if row >> 7 - column & 1 else 0 for column in range(8)] for row in rows]


GLYPHS = [glyph(code) for code in range(256)]


class Picture:
    def __init__(self, name, width, height, solid=False):
        digest = sha256(name.encode()).digest()
        self.width, self.height = width, height
        first, second, third = digest[0] % 80 + 1, digest[1] % 80 + 81, digest[2] % 80 + 161
        self.corners = first, second, third, 250 if solid else 255

    def texel(self, x, y):
        return self.corners[(x * 2 >= self.width) + 2 * (y * 2 >= self.height)]

    def pixels(self):
        return bytes(self.texel(x, y) for y in range(self.height) for x in range(self.width))


class Missing(Picture):
    def __init__(self):
        self.width, self.height, self.corners = 8, 8, (252, 0, 0, 252)


SIZES = {"box_tl": (8, 8), "box_ml": (8, 8), "box_bl": (8, 8), "box_tm": (16, 8), "box_mm": (16, 8), "box_mm2": (16, 8), "box_bm": (16, 8),
         "box_tr": (8, 8), "box_mr": (8, 8), "box_br": (8, 8), "qplaque": (32, 144), "ttl_main": (96, 24), "ttl_sgl": (128, 24),
         "p_option": (144, 24), "ttl_cstm": (184, 24), "mainmenu": (240, 112), "sp_menu": (232, 64)} | {f"menudot{index}": (16, 24) for index in range(1, 7)}
MENU = {name: Picture(name, *size) for name, size in SIZES.items()} | {"conback": Picture("conback", 320, 200, True)}
GUNS = "shotgun", "sshotgun", "nailgun", "snailgun", "rlaunch", "srlaunch", "lightng"
MISSION_GUNS = "laser", "mjolnir", "gren_prox", "prox_gren", "prox"
STATES = "inv", "inv2", *(f"inva{index}" for index in range(1, 6))


def lumps(names, width, height):
    return {name: Picture(name, width, height) for name in names}


COMMON = (lumps([f"{kind}_{digit}" for kind in ("num", "anum") for digit in (*range(10), "minus")], 24, 24) |
          lumps(["num_colon", "num_slash"], 16, 24) | lumps([f"{state}_{gun}" for state in STATES for gun in GUNS], 24, 16) |
          lumps(["sb_shells", "sb_nails", "sb_rocket", "sb_cells", "sb_armor1", "sb_armor2", "sb_armor3", "disc", "net", "turtle",
                 *(f"face{pain}{index}" for pain in ("", "_p") for index in range(1, 6)), "face_invis", "face_invul2", "face_inv2",
                 "face_quad"], 24, 24) |
          lumps(["sb_key1", "sb_key2", "sb_invis", "sb_invuln", "sb_suit", "sb_quad"], 16, 16) |
          lumps([f"sb_sigil{index}" for index in range(1, 5)], 8, 16) | lumps(["sbar", "ibar", "scorebar"], 320, 24) |
          lumps(["backtile"], 64, 64))
HIPNOTIC = lumps([f"{state}_{gun}" for state in STATES for gun in MISSION_GUNS], 24, 16) | lumps(["sb_wsuit", "sb_eshld"], 16, 16)
ROGUE = (lumps(["r_invbar1", "r_invbar2"], 320, 24) | lumps(["r_lava", "r_superlava", "r_gren", "r_multirock", "r_plasma"], 24, 16) |
         lumps(["r_shield1", "r_agrav1"], 16, 16) | lumps(["r_teambord", "r_ammolava", "r_ammomulti", "r_ammoplasma"], 24, 24))
ART = MENU | COMMON | HIPNOTIC | ROGUE
MISSING = Missing()


def wad(pictures, stray=()):
    chars = bytes(GLYPHS[row * 16 + column][y][x] for row in range(16) for y in range(8) for column in range(16) for x in range(8))
    content = {name.encode(): (66, lmp(picture.pixels(), picture.width)) for name, picture in pictures.items()}
    data, table = bytearray(), bytearray()
    for name, (kind, body) in (content | {b"conchars": (68, chars)}).items():
        table += pack("<iiiB3x16s", 12 + len(data), len(body), len(body), kind, name)
        data += body
    for name, place, size in stray:
        table += pack("<iiiB3x16s", place, size, size, 66, name.encode())
    return pack("<4sii", b"WAD2", len(table) // 32, 12 + len(data)) + data + table


class Canvas:
    def __init__(self, scale, left, top, tall=None):
        self.scale, self.left, self.top, self.tall = scale, left, top, tall or scale

    def inside(self, x, y):
        return (x + 0.5 - NUDGE - self.left) / self.scale, (y + 0.5 + NUDGE - self.top) / self.tall

    def pixel(self, x, y):
        return floor(self.left + x * self.scale + NUDGE), floor(self.top + y * self.tall - NUDGE)


class Fill:
    def __init__(self, x, y, width, height, color, alpha):
        self.box, self.color, self.alpha = (x, y, width, height), color, alpha

    def at(self, u, v):
        x, y, width, height = self.box
        if min(abs(u - x), abs(u - x - width), abs(v - y), abs(v - y - height)) < 0.05:
            return None
        return (*self.color, self.alpha if 0 < u - x < width and 0 < v - y < height else 0)

    def points(self):
        x, y, width, height = self.box
        return [(x + width * (i + 0.5) / 9, y + height * (j + 0.5) / 5) for i in range(9) for j in range(5)]


class Image:
    def __init__(self, picture, x, y, alpha=1, part=None, size=None):
        self.picture, self.x, self.y, self.alpha = picture, x, y, alpha
        self.part = part or (0, 0, picture.width, picture.height)
        self.size = size or self.part[2:]

    def at(self, u, v):
        left, top, width, height = self.part
        x, y = (u - self.x) * width / self.size[0] + left, (v - self.y) * height / self.size[1] + top
        if min(abs(x - left), abs(x - left - width), abs(y - top), abs(y - top - height)) < 0.05:
            return None
        if not (left < x < left + width and top < y < top + height):
            return 0, 0, 0, 0
        if min(abs(x - edge * self.picture.width / 2) for edge in range(3)) < 1 or min(abs(y - edge * self.picture.height / 2) for edge in range(3)) < 1:
            return None
        index = self.picture.texel(floor(x), floor(y))
        return (*colour(index), 0 if index == 255 else self.alpha)

    def points(self):
        (width, height), across, down = self.size, max(self.size[0] / 12, 1), max(self.size[1] / 12, 1)
        return [(self.x + (i + 0.5) * across, self.y + (j + 0.5) * down) for i in range(int(width / across)) for j in range(int(height / down))]


class Text:
    def __init__(self, text, x, y, gold=False, size=8, alpha=1, clip=None):
        self.codes = [code | 128 * gold for code in (text.encode("latin-1") if isinstance(text, str) else text)]
        self.x, self.y, self.size, self.alpha, self.clip = x, y, size, alpha, clip

    def at(self, u, v):
        x, y = (u - self.x) * 8 / self.size, (v - self.y) * 8 / self.size
        if self.clip and not self.clip[0] < u < self.clip[1]:
            return 0, 0, 0, 0
        if not (-0.05 < x < len(self.codes) * 8 + 0.05 and -0.05 < y < 8.05):
            return 0, 0, 0, 0
        if min(x % 1, 1 - x % 1, y % 1, 1 - y % 1) < 0.02:
            return None
        index = GLYPHS[self.codes[floor(x / 8)]][floor(y)][floor(x) % 8]
        return (*colour(index), self.alpha if index else 0)

    def points(self):
        step = self.size / 8
        return [(self.x + (column * 8 + i + 0.5) * step, self.y + (j + 0.5) * step) for column in range(len(self.codes)) for i in range(8) for j in range(8)]


class View:
    def __init__(self, width, height, density, scale):
        self.points, self.density, self.wanted = (width, height), density, scale
        self.width, self.height = width * density, height * density

    def scale(self, across, down):
        return max(1, min(self.wanted, self.width / across, self.height / down))

    def menu(self):
        scale = self.scale(320, 200)
        return Canvas(scale, (self.width - 320 * scale) / 2, (self.height - 200 * scale) / 2)

    def bar(self):
        scale = self.scale(320, 1)
        return Canvas(scale, (self.width - 320 * scale) / 2, self.height - 48 * scale)

    def hud(self):
        return Canvas(self.scale(400, 225), 0, 0)

    def console(self):
        self.columns = max(320, min(int(self.width / self.wanted), self.width)) & ~7
        self.rows = self.columns * self.height // self.width
        return Canvas(self.width / self.columns, 0, 0, self.height / self.rows)

    def backdrop(self):
        canvas = self.console()
        return canvas, Image(ART["conback"], 0, 0, size=(self.columns, self.rows))

    def mouse(self, x, y):
        return " ".join(str(floor(value / self.density)) for value in self.menu().pixel(x, y))


def check(name, view, layers, screen):
    if len(screen) != view.width * view.height * 3:
        sys.exit(f"{name}: {len(screen)} bytes")
    seen, tested = 0, set()
    for canvas, layer in layers:
        for point in layer.points():
            x, y = canvas.pixel(*point)
            if (x, y) in tested or not (0 <= x < view.width and 0 <= y < view.height):
                continue
            tested.add((x, y))
            color = BLUE
            for other, above in layers:
                over = above.at(*other.inside(x, y))
                if over is None:
                    break
                shares = over[3] if isinstance(over[3], tuple) else (over[3],) * 3
                color = [under + (channel - under) * share for under, channel, share in zip(color, over, shares)]
            else:
                start = ((view.height - 1 - y) * view.width + x) * 3
                found = screen[start:start + 3]
                if any(abs(have - want) > TOLERANCE for have, want in zip(found, color)):
                    sys.exit(f"{name}: pixel {x},{y} is {tuple(found)}, expected {tuple(round(channel) for channel in color)}")
                seen += 1
    if seen < 300:
        sys.exit(f"{name}: only {seen} pixels")
    return seen


FADE = Fill(-4000, -4000, 9000, 9000, (0, 0, 0), 179 / 255)
TINT = (Fill(-4000, -4000, 9000, 9000, (0, 0, 0), (0.44, 0.57, 0.87)),
        Fill(-4000, -4000, 9000, 9000, (0.095 * 255, 0.08 * 255, 0.045 * 255), (0.7 ** 0.5 + 0.7) / 2))
NOTICE = "\u00c9CLAIR FOUND THE HIDDEN LEVER BEHIND A WATERFALL AND A VERY OLD DOOR STARTS TO OPEN SLOWLY"
TITLE = "THE EXTRAORDINARILY LONG NAME OF A FORGOTTEN CASTLE"


def title(*names):
    return [Image(ART["qplaque"], 16, 4), *(Image(ART[name], (320 - ART[name].width) // 2, 4) for name in names)]


def dot(row, x=54):
    return Image(ART["menudot5"], x, 32 + row * 20)


def main_menu(row):
    items = ART["mainmenu"]
    return [*title("ttl_main"), Image(items, 72, 32, part=(0, 0, 240, 60)), Text("MODS", 74, 93, True, 16),
            Image(items, 72, 112, part=(0, 60, 240, 52)), dot(row)]


def number(value, x, y, low):
    digits = str(min(value, 999))
    return [Image(ART[f"{'anum' if low else 'num'}_{digit}"], x + (3 - len(digits) + index) * 24, y) for index, digit in enumerate(digits)]


def small(value, x, y):
    return Text([32 if digit == " " else 18 + int(digit) for digit in f"{value:3}"], x, y)


def bar(inventory, guns, items, armor, face, ammo, stats, keys=()):
    health, armored, loaded, *counts = stats
    faint = 191 / 255
    return [Image(ART[inventory], 0, 0, faint), *(Image(ART[name], x, 8) for x, name in guns), *(small(count, 48 * index + 10, 0) for index, count in enumerate(counts)),
            *(Image(ART[name], x, 8) for x, name in items), Image(ART["sbar"], 0, 24, faint), *(Image(ART[name], 209, y) for y, name in keys),
            *number(armored, 24, 24, armored <= 25), Image(ART[armor], 0, 24), Image(ART[face], 112, 24), *number(health, 136, 24, health <= 25),
            Image(ART[ammo], 224, 24), *number(loaded, 248, 24, loaded <= 10)]


STATS = 74, 25, 9, 9, 50, 123, 0


def classic():
    return bar("ibar", [(index * 24, f"{'inv2' if index == 2 else 'inv'}_{gun}") for index, gun in enumerate(GUNS)],
               [(192, "sb_key1"), (208, "sb_key2"), (288, "sb_sigil1"), (312, "sb_sigil4")], "sb_armor2", "face2", "sb_shells", STATS)


HUDS = {
    "id1": (0x7f | 1 << 14 | 1 << 8 | 3 << 17 | 1 << 28 | 1 << 31, 4, STATS, classic()),
    "hipnotic": (1 | 1 << 7 | 1 << 16 | 1 << 23 | 3 << 24 | 3 << 17 | 1 << 13 | 1 << 10, 1 << 7, (*STATS[:2], 88, *STATS[3:]), bar(
        "ibar", [(0, "inv_shotgun"), (176, "inv_laser"), (200, "inv2_mjolnir"), (96, "inv_prox")], [(288, "sb_wsuit"), (304, "sb_eshld")],
        "sb_armor1", "face2", "sb_rocket", (*STATS[:2], 88, *STATS[3:]), [(27, "sb_key1"), (36, "sb_key2")])),
    "rogue": (0x11 | 3 << 29 | 1 << 25 | 1 << 26, 4096 << 2, (20, 200, 61, *STATS[3:]), bar(
        "r_invbar1", [(0, "inv_shotgun"), (96, "inv_rlaunch"), (96, "r_gren")], [(288, "r_shield1"), (304, "r_agrav1")], "sb_armor3", "face4", "r_ammolava",
        (20, 200, 61, *STATS[3:]))),
}


def modern(view):
    canvas = view.hud()
    left, bottom, right = 16, floor(view.height / canvas.scale - 58 + 0.5), floor(view.width / canvas.scale - 40 + 0.5)
    health, armor, ammo = STATS[:3]
    return [(canvas, layer) for layer in (
        Image(ART["face2"], left, bottom + 24), *number(health, left + 32, bottom + 24, False), *number(armor, left + 32, bottom, True),
        Image(ART["sb_armor2"], left, bottom), Image(ART["sb_shells"], right, bottom + 24), *number(ammo, right - 80, bottom + 24, True))]


def centered(view, boxed, notice=NOTICE):
    width = view.width / view.menu().scale
    columns = int(min(max(320 + (width - 320) / 4, 320), 400)) >> 3
    *lines, last = wrap(notice.replace("\u00c9", "E"), columns)
    lines = [*(f"{line} " for line in lines), last]
    longest, y = max(map(len, lines)), 70 if len(lines) <= 4 else 48
    if boxed:
        count, alpha = (longest + 3) // 2, 179 / 255
        x, tall = 160 - count * 8 - 8, len(lines) + 1
        rows = [y - 12 + 8 * row for row in range(tall + 2)]
        layers = []
        for column, names in ((x, "tl ml br"), (x + 8 + count * 16, "tr mr br")):
            corner = "bl" if column == x else "br"
            parts = [names.split()[0], *[names.split()[1]] * tall, corner]
            layers += [Image(ART[f"box_{part}"], column, row, alpha) for part, row in zip(parts, rows)]
        for column in range(count):
            parts = ["tm", "mm", *["mm2"] * (tall - 1), "bm"]
            layers += [Image(ART[f"box_{part}"], x + 8 + column * 16, row, alpha) for part, row in zip(parts, rows)]
    else:
        layers = [Fill(160 - (longest + 2) * 4, y - 4, (longest + 2) * 8, len(lines) * 8 + 8, (0, 0, 0), 179 / 255)]
    return [(view.menu(), layer) for layer in (*layers, *(Text(line, (320 - len(line) * 8) // 2, y + index * 8) for index, line in enumerate(lines)))]


def scores(view):
    text = f"{TITLE} (hall)"
    offset = 300 % (len(text) * 8 + 40)
    line = f"{text} /// {text}"
    return [(view.bar(), layer) for layer in (
        Image(ART["scorebar"], 0, 24, 191 / 255), Text("Kills: 3/17", 8, 36), Text("skill 2", 128, 36), Text("Secrets: 1/4", 216, 36), Text(line, -offset, 28, clip=(0, 320)))]


ENTITIES = f'{{\n"classname" "worldspawn"\n"message" "{TITLE}"\n}}\n{{\n"classname" "info_player_start"\n}}\n\0'.encode()
steps, expected = [], {}


def step(text, **values):
    if values:
        expected[len(steps)] = values
    steps.append(text)


shots = {}
ORDERS = {"console": "art text art text", "main": "art fill art text art", "tint": "art fill art text art", "single": "art fill art text art", "skill": "art fill art text",
          "solo": "art fill art", "window": "text fill", "scores": "art text art text", "notice2": "fill text art text art",
          "notice1": "art text art text art", "keys": "art fill art text", "told": "fill text art text art"}


def shot(name, view, layers, clip=None, kind="shot"):
    shots[len(steps)] = name, view, layers, clip
    step(f"{kind} {name}")


def inspect(index, now, folder):
    name, view, layers, clip = shots[index]
    seen = check(name, view, layers, (home / folder / name).read_bytes())
    if darwin:
        return seen
    whole = [0, 0, view.width, view.height]
    clips = [draw[3] for draw in now["draws"] if draw[3] != whole]
    if any(found != clip for found in clips) or bool(clips) != bool(clip):
        sys.exit(f"{name}: clipped to {clips}, expected {clip}")
    kinds = ["art" if draw[0] in ("scrap", "picture") else draw[0] for draw in now["draws"]]
    order = " ".join(kind for index, kind in enumerate(kinds) if not index or kinds[index - 1] != kind)
    if order != ORDERS.get(name.split("_")[1], "art text art"):
        sys.exit(f"{name}: drew {order}")
    return seen


def menus(view, tag):
    backdrop = view.backdrop()
    canvas = view.menu()

    def menu(name, layers):
        shot(f"{tag}_{name}", view, [backdrop, (canvas, FADE), *((canvas, layer) for layer in layers)])

    step("menu_main", state="main")
    for _ in range(6):
        step("key UPARROW")
    expected[len(steps) - 1] = {"main": 0}
    menu("main", main_menu(0))
    step("scr_menubgstyle 3")
    shot(f"{tag}_tint", view, [backdrop, *((canvas, layer) for layer in (*TINT, *main_menu(0)))])
    step("scr_menubgstyle -1")
    step("key UPARROW", main=5)
    step("key DOWNARROW", main=0)
    for row in (4, 1, 3, 5, 0, 2):
        step(f"mouse {view.mouse(150, 32 + row * 20 + 1)}", main=row, state="main")
        step(f"mouse {view.mouse(150, 32 + row * 20 + 18)}", main=row, state="main")
    step(f"click {view.mouse(100, 100)}", main=3, state="mods")
    step("key ESCAPE", state="main")
    step("key ENTER", state="mods")
    step("key ESCAPE", state="main")
    step(f"click {view.mouse(100, 40)}", main=0, state="single")
    for row in (3, 0, 2):
        step(f"mouse {view.mouse(150, 32 + row * 20 + 10)}", single=row)
    step("key DOWNARROW", single=3)
    menu("single", [*title("ttl_sgl"), Image(ART["sp_menu"], 72, 32), Text("LEVELS", 74, 93, True, 16), dot(3)])
    step("key DOWNARROW", single=0)
    step("key UPARROW", single=3)
    step("key ENTER")
    step("wait 1", state="maps")
    step("menu_maps hall", state="skill")
    for row in (2, 0, 3, 1):
        step(f"mouse {view.mouse(150, 48 + row * 16 + 8)}", skill=row)
    step("key DOWNARROW", skill=2)
    menu("skill", [*title("ttl_sgl"), Text(TITLE[:30], 72, 32), *(Text(name, 72, 50 + row * 16, True, 12) for row, name in
                                                                  enumerate(("EASY", "NORMAL", "HARD", "NIGHTMARE"))), Text([12], 56, 84)])


def window(view, tag):
    canvas = view.menu()
    edges = [floor(value + 0.5) for value in (canvas.left + 40 * canvas.scale + NUDGE, canvas.top + 20 * canvas.scale - NUDGE,
                                              canvas.left + 130 * canvas.scale + NUDGE, canvas.top + 70 * canvas.scale - NUDGE)]
    shot(f"{tag}_window", view, [(canvas, layer) for layer in (
        Text("clipped to a window", 100, 32, clip=(40, 130)), Fill(40, 40, 90, 30, colour(200), 1), Fill(20, 40, 300, 100, colour(200), 0),
        Fill(200, 60, 40, 20, colour(120), 1))], [*edges[:2], edges[2] - edges[0], edges[3] - edges[1]], "window")


def console(view, tag):
    step("clear")
    step('echo "Status: READY (12/34)"')
    step('echo "glyphs, numbers 567890"')
    canvas, back = view.backdrop()
    shot(f"{tag}_console", view, [(canvas, back), *((canvas, layer) for layer in (
        Text("Status: READY (12/34)", 8, view.rows - 32), Text("glyphs, numbers 567890", 8, view.rows - 24), Text("]", 8, view.rows - 16)))])


def play(view, tag, game):
    items, weapon, stats, layers = HUDS[game]
    if game == "id1":
        step("key ENTER")
        step("wait 60", chosen=2, map="hall", state="none")
    else:
        step(f"game {game}")
        step("map hall")
    hud = f"hud {items} {weapon} {' '.join(map(str, stats))}"
    step("hudstyle 0")
    step(hud)
    shot(f"{tag}_{game}", view, [(view.bar(), layer) for layer in layers])
    if game != "id1":
        return
    step("+showscores")
    step(hud)
    left, scale = view.bar().left, view.bar().scale
    shot(f"{tag}_scores", view, scores(view), [floor(left + 0.5 + NUDGE), 0, floor(left + 320 * scale + 0.5 + NUDGE) - floor(left + 0.5 + NUDGE), view.height])
    step("-showscores")
    step("hudstyle 2")
    step(hud)
    shot(f"{tag}_modern", view, modern(view))
    for style, boxed in ((2, False), (1, True)):
        step(f"scr_centerprintbg {style}")
        step(hud)
        step("center $fixture_notice")
        shot(f"{tag}_notice{style}", view, centered(view, boxed))
    step("bench")


VIEWS = {"plain": View(640, 480, 1, 1), "dense": View(640, 480, 2, 2), "wide": View(1000, 700, 1, 1.5)}


def enter(view):
    step(f"vid_width {view.points[0]}; vid_height {view.points[1]}; vid_restart")
    for name in ("menu", "sbar", "con", "crosshair"):
        step(f"scr_{name}scale {view.wanted}")
    step(f"scale {view.density}", size=[view.width, view.height])
    step("crosshair 0; scr_centertime 9; con_notifyfade 0; hudstyle 0; gl_polyblend 0")
    step("hud 0 0 100 0 0 0 0 0 0")


for tag, view in [*VIEWS.items(), ("again", VIEWS["dense"])]:
    step("game id1")
    enter(view)
    step("disconnect")
    console(view, tag)
    window(view, tag)
    menus(view, tag)
    for game in HUDS:
        play(view, tag, game)
step("disconnect")


def bare(view):
    canvas, backdrop = view.menu(), view.backdrop()
    items, weapon, stats, _ = HUDS["id1"]
    enter(view)
    step("menu_main", mods=-1)
    shot("bare_main", view, [backdrop, (canvas, FADE), *((canvas, layer) for layer in main_menu(0))])
    step("menu_singleplayer", levels=0)
    for _ in range(3):
        step("key DOWNARROW")
    expected[len(steps) - 1] = {"single": 0}
    shot("bare_solo", view, [backdrop, (canvas, FADE), *((canvas, layer) for layer in (*title("ttl_sgl"), Image(ART["sp_menu"], 72, 32), dot(0)))])
    step("menu_maps", state="maps")
    step("key ENTER", state="maps")
    step("map hall")
    step(f"hud {items} {weapon} {' '.join(map(str, stats))}")
    shot("bare_id1", view, [(view.bar(), layer) for layer in HUDS["id1"][3]])


NAMES = {"none": 0, "main": 1, "single": 2, "maps": 5, "skill": 6, "mods": 18}
NOTICES = {name: f"{name} SAYS THE GATE BELOW THE OLD CHAPEL OPENS ONLY AFTER BOTH LEVERS HAVE BEEN PULLED DOWN" for name in (
    "MG3 FRENCH", "MG3 ENGLISH", "HIPNOTIC ENGLISH", "LOOSE FRENCH", "LOOSE ENGLISH", "PACKED FRENCH", "PACKED GERMAN", "PACKED ENGLISH")}
SPOKEN = {
    "french": {"mg3": "MG3 FRENCH", "id1": "LOOSE FRENCH", "hipnotic": "HIPNOTIC ENGLISH", "rogue": "LOOSE FRENCH"},
    "german": {"mg3": "MG3 ENGLISH", "id1": "PACKED GERMAN", "hipnotic": "HIPNOTIC ENGLISH", "rogue": "PACKED GERMAN"},
    "italian": {"mg3": "MG3 ENGLISH", "id1": "LOOSE ENGLISH", "hipnotic": "HIPNOTIC ENGLISH", "rogue": "LOOSE ENGLISH"},
}
OWN = ["", "impulse 2", ""]
BINDS = {"mg3": ["impulse 225", "impulse 2", "impulse 44"], "hipnotic": ["impulse 226", "impulse 225", ""]}
WEAPONS = {"mg3": [("Laser Cannon", "impulse 225")], "id1": [], "hipnotic": [("Laser Cannon", "impulse 225"), ("Mjolnir", "impulse 226")], "rogue": []}


def keys(view, tag, game, binds):
    custom = [("Grapple", "impulse 44")] if game == "mg3" else []
    first = 18 + 2 * bool(custom)
    rows = [*enumerate(custom, 18), (first, ("Attack", None)), (first + 2 + 8, ("Thunderbolt", None)), *enumerate(WEAPONS[game], first + 11),
            (first + 12 + len(WEAPONS[game]), ("Quick save", None))]
    layers = [Image(ART["ttl_cstm"], 68, -83)]
    for row, (label, command) in rows:
        layers.append(Text(label, 0, row * 8 - 31, True))
        if command:
            layers.append(Text("xyz"[binds.index(command)], 136, row * 8 - 31, True))
    canvas, backdrop = view.backdrop()
    backdrop.points = tuple
    step("menu_keys")
    shot(f"{tag}_keys", view, [(canvas, backdrop), (view.menu(), FADE), *((view.menu(), layer) for layer in layers)])
    step("key ESCAPE")
    step("key ESCAPE")


def campaigns(view, language):
    step("wait 1", font=1, binds=OWN)
    enter(view)
    step(f"language {language}")
    tour = "mg3", "id1", "hipnotic", "rogue"
    for visit, game in enumerate((*tour, *tour[-2::-1], "rogue") if language == "french" else tour):
        tag, hud = f"{language}{visit}", HUDS["id1" if game == "mg3" else game]
        step(f"game {game}", font=1, centered=0, binds=BINDS.get(game, OWN) if visit > 3 else OWN)
        step("hudstyle 0; scr_centerprintbg 2")
        step("disconnect")
        if visit < 4 and game in BINDS:
            for key, command in zip("xyz", BINDS[game]):
                step(f'bind {key} "{command}"')
        if language == "french":
            keys(view, tag, game, BINDS.get(game, OWN))
        step("map hall")
        step(f"hud {hud[0]} {hud[1]} {' '.join(map(str, hud[2]))}")
        step("center $fixture_notice", centered=1)
        shot(f"{tag}_told", view, [*((view.bar(), layer) for layer in hud[3]), *centered(view, False, NOTICES[SPOKEN[language][game]])])


def speech(**texts):
    return {f"localization/loc_{language}.txt": f'fixture_notice = "{NOTICES[name]}"\n'.encode() for language, name in texts.items()}


def settle(root):
    for name, content in speech(french="LOOSE FRENCH", english="LOOSE ENGLISH").items():
        (root / name).parent.mkdir(parents=True, exist_ok=True)
        (root / name).write_bytes(content)
    with ZipFile(root / "QuakeEX.kpf", "w") as archive:
        for name, content in speech(french="PACKED FRENCH", german="PACKED GERMAN", english="PACKED ENGLISH").items():
            archive.writestr(name, content)


def silent(files):
    return {name: content for name, content in files.items() if not name.startswith("localization/")}


def launch(script, games, validate=True, profile=None):
    for game, files in games.items():
        (home / game).mkdir(exist_ok=True)
        (home / game / "pak0.pak").write_bytes(pak(files))
    (home / "script.txt").write_text("".join(f"{text}\n" for text in script))
    env = dict(os.environ, HOME=str(home), SDL_VIDEODRIVER="dummy", SDL_AUDIODRIVER="dummy")
    env.pop("MTL_DEBUG_LAYER", None)
    if validate:
        env["MTL_DEBUG_LAYER"] = "1"
    mode = ("-profile", profile) if profile else ("-nosteam",)
    result = subprocess.run([build / "gui-test", "-basedir", home, "-noudp", "-noaddons", *mode], cwd=home, env=env, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, timeout=240)
    output = result.stdout.decode(errors="replace")
    if darwin and validate and "Metal API Validation Enabled" not in output:
        sys.exit(output[-6000:] + "\nran without Metal validation")
    return result.returncode, output


def run(script, games, validate=True, profile=None):
    code, output = launch(script, games, validate, profile)
    if code or "gui steps finished" not in output:
        sys.exit(output[-6000:] + f"\ngui failed ({code})")
    if profile and "Steam" in output:
        sys.exit(output[-6000:] + "\nlooked for a store")
    report = json.loads((home / "report.json").read_text())
    if len(report) != len(script) or any(now["errors"] for now in report):
        sys.exit(output[-6000:] + f"\nerrors in {[text for text, now in zip(script, report) if now['errors']]}")
    return report


def verify(report, root="."):
    game, seen = "id1", 0
    for index, (text, now) in enumerate(zip(steps, report)):
        wanted = {name: NAMES[value] if name == "state" else value for name, value in expected.get(index, {}).items()}
        found = {name: now[name] for name in wanted}
        if found != wanted:
            sys.exit(f"step {index} ({text}): {found}, expected {wanted}")
        if text.startswith("game "):
            game = text.split()[1]
        elif text == "bench" and now["rewritten"] + now["rebuilt"]:
            sys.exit(f"{now['rewritten']} uploads and {now['rebuilt']} pipelines or samplers in a still frame")
        elif index in shots:
            seen += inspect(index, now, f"{root}/{game}")
    return seen


def base(menu=MENU, pictures=COMMON, room=32768, **options):
    files = assets()
    return files | {
        "quake.rc": b"\n", "gfx/palette.lmp": b"".join(bytes(colour(index)) for index in range(256)), "gfx/colormap.lmp": colormap(),
        "localization/loc_english.txt": f'fixture_notice = "{NOTICE}"\n'.encode(), "progs/player.mdl": files["progs/triangle.mdl"], "progs.dat": progs(),
        "maps/hall.bsp": level(entities=ENTITIES) + bytes(room), "gfx.wad": wad(pictures, **options),
    } | {f"gfx/{name}.lmp": lmp(picture.pixels(), picture.width) for name, picture in menu.items()}


def without(pictures, names):
    return {name: picture for name, picture in pictures.items() if name not in names}


build = Path(sys.argv[1]).resolve()
with tempfile.TemporaryDirectory(dir=build) as temp, tempfile.TemporaryDirectory(dir=build) as profiles:
    home = Path(temp)
    seen = verify(run(steps, {"id1": base(), "hipnotic": {"gfx.wad": wad(COMMON | HIPNOTIC)}, "rogue": {"gfx.wad": wad(COMMON | ROGUE)}}))
    print(f"{len(shots)} shots, {seen} pixels")
    for path in home.glob("*/dense_*"):
        if path.read_bytes() != path.with_name(path.name.replace("dense", "again")).read_bytes():
            sys.exit(f"{path.name} changed after vid_restart")

    quiet = silent(base())
    if run(["game hipnotic"], {"id1": quiet, "hipnotic": {"gfx.wad": wad(COMMON | HIPNOTIC)}})[0]["font"]:
        sys.exit("classic data without localization wraps its text")
    home = Path(profiles) / "data"
    settle(home)
    campaign = {
        "id1": quiet | {"quake.rc": b"exec default.cfg\nexec config.cfg\n", "default.cfg": b'unbindall\nbind y "impulse 2"\n'},
        "mg3": speech(french="MG3 FRENCH", english="MG3 ENGLISH") | {
            "bindlist.lst": b'"impulse 44" "Grapple"\n"+missing" "Nothing"\n'},
        "hipnotic": speech(english="HIPNOTIC ENGLISH") | {"gfx.wad": wad(COMMON | HIPNOTIC)},
        "rogue": {"gfx.wad": wad(COMMON | ROGUE)},
    }
    for language in SPOKEN:
        profile = Path(profiles) / language
        profile.mkdir()
        steps, expected, shots = [], {}, {}
        if language == "italian":
            (home / "QuakeEX.kpf").unlink()
        campaigns(VIEWS["plain"], language)
        seen = verify(run(steps, campaign, profile=profile), profile)
        print(f"{language} campaigns: {len(shots)} shots, {seen} pixels")

    home = Path(temp)
    steps, expected, shots = [], {}, {}
    lost = "ttl_main", "sp_menu", "menudot5", "sbar", "face2"
    outside, short, huge = "sb_shells", "inv_nailgun", "ttl_sgl"
    ART |= dict.fromkeys((*lost, outside, short, huge), MISSING)
    HUDS["id1"] = (*HUDS["id1"][:3], classic())
    bare(VIEWS["dense"])
    damaged = base(without(MENU, (*lost, huge)), without(COMMON, (*lost, outside, short)), 0, stray=((outside, 1 << 30, 584), (short, 12, 4)))
    damaged[f"gfx/{huge}.lmp"] = pack("<ii", 1 << 16, 1 << 16) + bytes(64)
    seen = verify(run(steps, {"id1": damaged}))
    print(f"missing and damaged art: {len(shots)} shots, {seen} pixels")

    if not darwin:
        code, output = launch([], {"id1": base() | {"gfx.wad": wad(COMMON)[:4000]}}, False)
        if code != 1 or "truncated" not in output:
            sys.exit(output[-6000:] + f"\ntruncated gfx.wad: {code}")

    items, weapon, stats, _ = HUDS["id1"]
    steps, titles = [], {}
    enter(VIEWS["dense"])
    for name, setup in (("menu", ["menu_main"]), ("console", ["toggleconsole"]),
                        ("HUD and centerprint", ["map hall", "scr_centerprintbg 1", f"hud {items} {weapon} {' '.join(map(str, stats))}", "center $fixture_notice"])):
        for text in setup:
            step(text)
        titles[len(steps)] = name
        step("bench")
    report = run(steps, {"id1": base()}, False)
    for index, title in titles.items():
        batches, quads = ((report[index][name] - report[index - 1][name]) // 48 for name in ("batches", "quads"))
        times = "".join(f", {what} {median(column):.3f} ms ({min(column):.3f}-{max(column):.3f})" for what, column in
                        zip(("cpu", "gpu")[:1 + darwin], zip(*report[index]["times"])))
        print(f"{title} at 1280x960: {batches} batches, {quads} quads{times}")
