from array import array
import json
from math import cos, radians, sin
import os
from pathlib import Path
from statistics import median
from struct import iter_unpack
import subprocess
import sys
import tempfile

from bsp import BSP2, BSP29, Face, Map, cube, dot, rect, sub
from fixture import assets, colormap, pak, progs
from oracle import CUTOUT, LAYERED_SKY, SOLID as OPAQUE, WATER


darwin = sys.platform == "darwin"
SKY, SOLID = -6, -2


def flat(index):
    return bytes([index]) * 256


def slabs():
    textures = {"wall": flat(84), "brick": flat(40), "{glow": (bytes([84]) * 6 + bytes([230]) * 6 + bytes([255]) * 4) * 16,
                "*water": flat(20), "sky1": flat(10), "lamp": flat(230), "last": flat(60)}
    lit = (60, 60, 60)
    world = [
        Face(rect(1, 300, (-700, -200), (700, 200)), "wall", lit),
        Face(rect(1, -300, (-700, -200), (700, 200), 1), "wall", lit),
        Face(rect(2, -200, (-700, -300), (0, 300), 1), "brick", lit),
        Face(rect(2, -200, (0, -300), (700, 300), 1), "brick", lit),
        Face(rect(2, 200, (-700, -300), (700, 300)), "lamp", lit),
        Face(rect(2, -150, (80, -200), (200, 200), 1), "*water", special=True),
        Face(rect(0, 690, (-300, -200), (300, 200)), "last", lit),
        Face(rect(0, -690, (-300, -200), (300, 200), 1), "last", lit),
        Face(rect(0, 450, (-250, -100), (-50, 100)), "{glow", lit),
        Face(rect(0, 450, (50, -100), (250, 100)), "brick", lit),
        Face(rect(0, 650, (-40, -40), (40, 40)), "sky1", special=True),
        Face(rect(0, 20, (-20, -20), (20, 20)), "last", lit),
        Face(rect(0, 20, (-20, -20), (20, 20), 1), "last", lit, back=True),
        Face(rect(0, 250, (-40, -40), (-10, -10)), "brick", lit),
    ]
    box = cube((-16, -16, -16), (16, 16, 16), "brick", [lit] * 6)
    sign = [Face(rect(0, 0, (-30, -30), (30, 30)), "{glow", lit), Face(rect(0, -40, (-30, -30), (30, 30)), "brick", lit)]
    return Map(textures, [world, box, sign], splits=(500, 300, 200, 0, -400), vis=(0b000011, 0b001111, 0b000100, 0b011000, 0b110000, 0, 1),
               contents=[SKY, -1, -1, -1, -1, -1], strays=[len(world), len(world) + 7])


def blind():
    return Map({"wall": flat(84)}, [[Face(rect(0, 400, (-64, -64), (64, 64)), "wall", (9, 9, 9))]], splits=(300, 200, 100), vis=(1, 0, 6))


def void(vis=None, contents=None):
    return Map({"wall": flat(84), "brick": flat(40)}, [
        [Face(rect(0, 400, (-64, -64), (64, 64)), "wall", (9, 9, 9)), Face(rect(0, -400, (-64, -64), (64, 64), 1), "brick", (9, 9, 9))]],
        splits=(100,), vis=vis, contents=contents)


DENSE = 240, 128


def dense():
    textures = {f"t{index}": flat(index % 200 + 1) for index in range(sum(DENSE))}
    names = [*textures]
    world, models = [], []
    for index in range(60 * 60):
        row, column = divmod(index, 60)
        y, z = column * 16 - 480, row * 16 - 480
        world.append(Face(rect(0, 700, (y, z), (y + 16, z + 16)), names[index % DENSE[0]], (60, 60, 60)))
    for index in range(DENSE[1]):
        row, column = divmod(index, 16)
        y, z = column * 40 - 320, row * 40 - 160
        models.append(cube((500, y, z), (520, y + 20, z + 20), names[DENSE[0] + index], [(60, 60, 60)] * 6))
    return Map(textures, [world, *models], splits=(600, 100))


def item():
    return Map({"wall": flat(84)}, [cube((-8, -8, -8), (8, 8, 8), "wall", [(50, 50, 50)] * 6)])


def axes(angles):
    (sp, cp), (sy, cy), (sr, cr) = ((sin(radians(angle)), cos(radians(angle))) for angle in angles)
    return ((cp * cy, cp * sy, -sp), (-sr * sp * cy + cr * sy, -sr * sp * sy - cr * cy, -sr * cp),
            (cr * sp * cy + sr * sy, cr * sp * sy - sr * cy, cr * cp))


def leaves_near(level, x, reach):
    edges = [float("inf"), *level.splits, float("-inf")]
    found, index = [], 0
    for index, split in enumerate(level.splits):
        distance = x - split
        if distance > reach or (not reach and distance > 0):
            return found + [index]
        if distance >= -reach and reach:
            found.append(index)
    return found + [len(edges) - 2]


def visible_leaves(level, x, novis):
    everything = {*range(len(level.leaves))}

    def row(leaf):
        if not level.vis:
            return everything
        return {index for index in everything if level.vis[leaf] >> index & 1}

    here, = leaves_near(level, x, 0)
    if novis or level.contents[here] in (SKY, SOLID):
        return everything
    if any(level.models[0][index].texture.startswith("*") for index in level.leaves[here]):
        return set().union(*(row(leaf) for leaf in leaves_near(level, x, 8) if level.contents[leaf] != SOLID))
    return row(here)


def expected_faces(level, shot, novis, oldsky):
    eye = shot["origin"]
    leaves = visible_leaves(level, eye[0], novis)
    marked = {index for leaf in leaves for index in level.leaves[leaf] if level.contents[leaf] != SKY or oldsky}
    forward, right, up = axes(shot["angles"])
    planes = []
    for across, fov in zip((right, up), shot["fov"]):
        for side in (1, -1):
            planes.append([forward[axis] * sin(radians(fov / 2)) + side * across[axis] * cos(radians(fov / 2)) for axis in range(3)])
    sure, maybe = set(), set()
    for index in marked:
        face = level.models[0][index]
        margins = [dot(face.normal, eye) - face.dist]
        lows, highs = ([pick(axis) for axis in zip(*face.points)] for pick in (min, max))
        for plane in planes:
            corner = [high if value > 0 else low for value, low, high in zip(plane, lows, highs)]
            margins.append(dot(plane, sub(corner, eye)))
        if min(margins) > 0.05:
            sure.add(index)
        if min(margins) > -0.05:
            maybe.add(index)
    return sure, maybe, leaves


def triangles(start, face):
    return {(start, start + corner - 1, start + corner) for corner in range(2, len(face.points))}


def check(name, shot, level, novis, oldsky, statics):
    path = base / name
    vertices = len(path.with_name(f"{name}.vertices").read_bytes()) // 36
    if vertices != sum(len(face.points) for known in (level, item()) for face in known.faces):
        sys.exit(f"{name}: {vertices} vertices")
    sure, maybe, leaves = expected_faces(level, shot, novis, oldsky)
    statics = {model: seen for model, places in statics.items()
               if (seen := [place for place in places if place[1] or leaves_near(level, place[0][0], 0)[0] in leaves])}
    starts, start = [], 0
    for face in level.faces:
        starts.append(start)
        start += len(face.points)
    world = shot["models"][next(iter(shot["models"]))]
    order = [title for title, *_ in world["commands"]]
    pairs = [pair for info in shot["models"].values() for _, *pair in info["commands"]]
    titles = [(model, title) for model, info in shot["models"].items() for title, *_ in info["commands"]]
    results = []
    for batching, seen in enumerate(shot["paths"]):
        commands = [*iter_unpack("<5I", path.with_name(f"{name}_{batching}.commands").read_bytes())]
        indices = array("I", path.with_name(f"{name}_{batching}.indices").read_bytes())
        total, drawn, sets = 0, set(), []
        for number, (count, instances, first, vertex, instance) in enumerate(commands):
            limit = commands[number + 1][2] if number + 1 < len(commands) else len(indices)
            if first != total or first + count > limit or count % 3 or (instances, vertex, instance) != (1, 0, 0):
                sys.exit(f"{name}: command {number} is {commands[number]} below {limit}")
            total = limit
            listed = [*zip(*[iter(indices[first:first + count])] * 3)]
            sets.append({*listed})
            if len(sets[-1]) != len(listed):
                sys.exit(f"{name}: command {number} repeats a triangle")
        for number, title in enumerate(order):
            left = {*sets[number]}
            for index, face in enumerate(level.models[0]):
                wanted = triangles(starts[index], face)
                if face.texture == title and wanted <= left:
                    left -= wanted
                    drawn.add(index)
            if left:
                sys.exit(f"{name}: {title} draws unknown triangles {sorted(left)[:4]}")
        if not sure <= drawn <= maybe:
            sys.exit(f"{name}: path {batching} drew {sorted(drawn)}, expected {sorted(sure)} to {sorted(maybe)} from leaves {leaves}")
        passes = len({kind(title) for title in order})
        if (seen["batched"], seen["encoded"]) != ((seen["brushes"], passes) if batching else (0, seen["brushes"])):
            sys.exit(f"{name}: path {batching} encoded {seen}")
        results.append((sets, drawn))
        if not darwin:
            check_draws(name, seen["draws"], commands, titles, pairs, statics)
    if results[0] != results[1]:
        sys.exit(f"{name}: the paths culled different triangles")
    if darwin:
        compare_images(name, path)
    elif shot["paths"][0]["draws"] != shot["paths"][1]["draws"]:
        sys.exit(f"{name}: the paths drew different calls")
    print(f"{name}: {len(drawn)} of {len(level.models[0])} faces from {len(leaves)} leaves, {seen['brushes']} calls", flush=True)
    return sure


def kind(title):
    return CUTOUT if title[0] == "{" else LAYERED_SKY if title.startswith("sky") else WATER if title[0] == "*" else OPAQUE


def check_draws(name, draws, commands, titles, pairs, statics):
    wanted = []
    groups = [(0, [((0, 0, 0), 0)])] + [(model, places) for model, places in statics.items()]
    for model, places in groups:
        for number, (owner, title) in enumerate(titles):
            if owner != (model or titles[0][0]) :
                continue
            image, glow = pairs[number]
            if (glow > 0) != (title in ("{glow", "sky1")):
                sys.exit(f"{name}: {title} has the material pair {pairs[number]}")
            for (x, y, z), bias in places:
                if commands[number][0]:
                    wanted.append((image, glow, number, commands[number][2], commands[number][0], kind(title), 1, bias,
                                   1, 0, 0, x, 0, 1, 0, y, 0, 0, 1, z))
    actual = [tuple(draw) for draw in draws]
    if sorted(actual) != sorted(wanted) or [draw[5] for draw in actual] != sorted(draw[5] for draw in actual):
        sys.exit(f"{name}: drew {actual}\nexpected {wanted}")


def compare_images(name, path):
    colors = [path.with_name(f"{name}_{batching}.rgb").read_bytes() for batching in range(2)]
    depths = [array("f", path.with_name(f"{name}_{batching}.depth").read_bytes()) for batching in range(2)]
    if len({*map(len, colors)}) != 1 or len({*map(len, depths)}) != 1:
        sys.exit(f"{name}: image sizes differ")
    if colors[0] != colors[1] or depths[0] != depths[1]:
        wrong = sum(a != b for a, b in zip(*colors)), sum(a != b for a, b in zip(*depths))
        sys.exit(f"{name}: {wrong[0]} color bytes and {wrong[1]} depths differ between the paths")


def run(steps, bare=False):
    (Path(temp) / "script.txt").write_text("".join(f"{step}\n" for step in steps))
    env = dict(os.environ, HOME=temp, SDL_VIDEODRIVER="dummy", SDL_AUDIODRIVER="dummy")
    env.pop("MTL_DEBUG_LAYER", None)
    if not bare:
        env["MTL_DEBUG_LAYER"] = "1"
    result = subprocess.run([build / "world-test", "-basedir", temp, "-noudp", "-nosteam", "-noaddons"], cwd=temp, env=env,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=240)
    output = result.stdout.decode(errors="replace")
    if result.returncode or "world steps finished" not in output:
        sys.exit(output[-6000:] + f"\ncull failed ({result.returncode})")
    if darwin and not bare and "Metal API Validation Enabled" not in output:
        sys.exit(output[-6000:] + "\nran without Metal validation")
    states = json.loads((Path(temp) / "report.json").read_text())
    if len(states) != len(steps) or any(now["errors"] for now in states):
        sys.exit(output[-6000:] + f"\nerrors in {[text for text, now in zip(steps, states) if now['errors']]}")
    return states


setup = ["viewsize 120", "fov 90; fov_adapt 0", "crosshair 0; con_notifytime 0; r_dither 0; r_waterwarp 0; gl_polyblend 0", "vid_width 320; vid_height 240; vid_restart"]
steps, checks = [*setup], []
novis = oldsky = False
statics, placed, current = {}, {}, None


def load(name, level):
    global current
    current = level
    statics.clear()
    placed.clear()
    steps.append(f"map {name}")


def look(name, *view):
    if view:
        steps.append("look " + " ".join(map(str, view)))
    known = {model: [*places] for model, places in statics.items()}
    for model, origin in placed.values():
        known.setdefault(model, []).append((origin, -1 / 1024))
    checks.append((len(steps), name, current, novis, oldsky, known))
    steps.append(f"cull {name}")


def stand(model, *origin):
    statics.setdefault(model, []).append((origin, 0))
    steps.append(f"static {model} " + " ".join(map(str, origin)))


def place(slot, model, *origin):
    placed[slot] = model, origin
    steps.append(f"place {slot} {model} 0 " + " ".join(map(str, origin)) + " 0 0 0")


levels = {"slabs": slabs(), "slabs2": slabs(), "blind": blind(), "open": void(), "solid": void((1, 1), [SOLID, -1])}
for name in ("slabs", "slabs2"):
    load(name, levels[name])
    look(f"{name}_near", 100, 0, 0, 0, 0, 0)
    look(f"{name}_back", 100, 0, 0, 0, 180, 0)
    look(f"{name}_again", 100, 0, 0, 0, 0, 0)
    look(f"{name}_still")
    look(f"{name}_portal", 195, 0, 0, 0, 0, 0)
    look(f"{name}_shore", 188, 0, 0, 0, 0, 0)
    look(f"{name}_beyond", 230, 0, 0, 0, 0, 0)
    look(f"{name}_down", 230, 40, 20, 70, 30, 10)
    look(f"{name}_middle", 400, 0, 0, 0, 0, 0)
    look(f"{name}_sky", 600, 0, 0, 0, 0, 0)
    steps.append("r_oldskyleaf 1")
    oldsky = True
    look(f"{name}_oldsky", 400, 0, 0, 0, 0, 0)
    steps.append("r_oldskyleaf 0")
    oldsky = False
    look(f"{name}_dark", -500, 0, 0, 0, 180, 0)
    steps.append("r_novis 1")
    novis = True
    look(f"{name}_novis", -500, 0, 0, 0, 0, 0)
    steps.append("r_novis 0")
    novis = False
    for index, origin in enumerate(((250, -60, 0), (260, 0, 0), (250, 60, 0))):
        stand("*1", *origin)
    stand("*2", 280, 0, 60)
    place(0, "*1", 270, 0, -60)
    look(f"{name}_statics", 195, 0, 0, 0, 0, 0)
    place(0, "*1", 270, 30, -60)
    place(1, "maps/b_box.bsp", 240, -30, -30)
    look(f"{name}_moved")
steps.append("vid_restart")
load("slabs", levels["slabs"])
look("restart", 100, 0, 0, 0, 0, 0)
load("blind", levels["blind"])
look("blind", 250, 0, 0, 0, 0, 0)
stand("maps/b_box.bsp", 280, 0, 0)
look("blind_static")
look("blind_leaf", 150, 0, 0, 0, 0, 0)
load("open", levels["open"])
look("open", 0, 0, 0, 0, 0, 0)
load("solid", levels["solid"])
look("solid", 200, 0, 0, 0, 180, 0)
steps.append("disconnect")

files = assets()
files |= {
    "quake.rc": b"\n",
    "localization/loc_english.txt": b"fixture = test\n",
    "gfx/colormap.lmp": colormap(),
    "progs/player.mdl": files["progs/triangle.mdl"],
    "progs.dat": progs((b"progs/player.mdl", b"maps/b_box.bsp")),
    "maps/b_box.bsp": item().bsp(BSP29),
    "maps/dense.bsp": dense().bsp(BSP2),
}
for name, level in levels.items():
    files[f"maps/{name}.bsp"] = level.bsp(BSP2 if name == "slabs2" else BSP29)

with tempfile.TemporaryDirectory(dir=Path(sys.argv[1]).resolve()) as temp:
    build, base = Path(sys.argv[1]).resolve(), Path(temp) / "id1"
    base.mkdir()
    (base / "pak0.pak").write_bytes(pak(files))
    states, sure = run(steps), {}
    for index, name, *rest in checks:
        sure[name] = check(name, states[index], *rest)
    if not sure["slabs_portal"] - sure["slabs_shore"] or sure["blind"] or sure["blind_leaf"] or sure["slabs_near"] != sure["slabs_again"] or \
            not sure["slabs_oldsky"] - sure["slabs_middle"] or sure["slabs_near"] == sure["slabs_back"] or \
            not sure["slabs_novis"] - sure["slabs_near"]:
        sys.exit(f"a scene lost its purpose: {sure}")
    report = run([*setup[:-1], "vid_width 1280; vid_height 720; vid_restart", "map dense", "look 0 0 0 0 0 0", f"crowd {DENSE[1]}", "bench"], True)[-1]
    single, batch = report["paths"]
    if single["brushes"] != sum(DENSE) or batch["batched"] != sum(DENSE) or single["encoded"] != sum(DENSE) or batch["encoded"] != 1 or report["built"]:
        sys.exit(f"dense scene: {report}")
    print(f"dense scene at {report['width']}x{report['height']}: {len(dense().faces)} faces, {sum(DENSE)} draw calls, {report['built']} pipelines or samplers built while drawing")
    for title, path in (("indirect", single), ("batched", batch)):
        times = "" if not darwin else "".join(
            f", {what} {median(path[what]):.3f} ms ({min(path[what]):.3f}-{max(path[what]):.3f})" for what in ("cpu", "gpu"))
        print(f"  {title}: {path['encoded']} encoded, {100 - 100 * path['batched'] // path['brushes']}% per draw{times}")
print(f"{len(checks)} views match the visibility oracle on both draw paths")
