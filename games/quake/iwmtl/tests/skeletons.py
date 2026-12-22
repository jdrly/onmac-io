import json
import os
from pathlib import Path
from struct import iter_unpack, unpack
import subprocess
import sys
import tempfile

from fixture import assets, level, lmp, md3, mdl, pak, progs, tga
from md5 import HALF, IDENTITY, STRIDE, VERTEX, Skeleton, Surface, blend, bone_vertex, join, rotate, skin, turn, undo
from oracle import TEXTURES, darwin


PLACE_SLACK, NORMAL_SLACK = 1e-3, 0.02


def near(title, seen, wanted, slack):
    if len(seen) != len(wanted) or any(not abs(a - b) <= slack for a, b in zip(seen, wanted)):
        sys.exit(f"{title}: {[*seen]} instead of {[*wanted]}")


def shaded(folder, name, part, data, layout, model, verts):
    frames, bones = len(model.frames), len(model.joints)
    places, influences, start = layout
    if not darwin:
        return [[[bone_vertex(data, places, start + vertex * STRIDE[influences], influences, frame * bones, frames * bones)[:2]]
                 for vertex in range(verts)] for frame in range(frames)]
    values = [value[:3] for value in iter_unpack("<4f", (folder / f"{name}.skin{part}").read_bytes())]
    if len(values) != 4 * verts * frames:
        sys.exit(f"{name}: {len(values)} skinned values in surface {part}")
    pairs = [[*zip(values[at:at + 4:2], values[at + 1:at + 4:2])] for at in range(0, len(values), 4)]
    return [[[pairs[frame * verts + vertex][0], pairs[(frame - 1) % frames * verts + vertex][1]] for vertex in range(verts)]
            for frame in range(frames)]


def check(shot, name, folder, model, path=1):
    if [shot["kind"], shot["bones"], shot["frames"], shot["path"]] != [1, len(model.joints), len(model.frames), path]:
        sys.exit(f"{name}: kind {shot['kind']}, {shot['bones']} bones, {shot['frames']} frames, path {shot['path']}")
    if [pose[:2] for pose in shot["poses"]] != [[frame, 1] for frame in range(len(model.frames))]:
        sys.exit(f"{name}: poses {shot['poses']}")
    data, indices = ((folder / f"{name}.{what}").read_bytes() for what in ("vertices", "indices"))
    layouts, at, first = [], 0, 0
    for surface in model.surfaces:
        influences = 8 if max(len(vertex[1]) for vertex in surface.verts) > 4 else 4
        layouts.append([influences, at, first])
        at += STRIDE[influences] * len(surface.verts)
        first += len(surface.tris) * 6
    places = (at + 15) // 16 * 16
    block = 48 * len(model.joints)
    sizes = shot["layouts"], shot["places"], len(data), len(indices)
    if sizes != (layouts, places, places + block * (len(model.frames) + 1), first):
        sys.exit(f"{name}: layout {sizes} instead of {(layouts, places, places + block * (len(model.frames) + 1), first)}")

    matrices = [*iter_unpack("<12f", data[places:])]
    poses = [*model.poses(), [undo(joint) for joint in model.bind]]
    for number, (matrix, joint) in enumerate(zip(matrices, (joint for pose in poses for joint in pose), strict=True)):
        turned = [rotate(joint[1], axis) for axis in IDENTITY]
        wanted = [value for row in range(3) for value in (*(axis[row] for axis in turned), joint[0][row])]
        near(f"{name}: matrix {number}", matrix, wanted, 2e-4)

    bounds = [], []
    for part, (surface, (influences, start, first), seen) in enumerate(zip(model.surfaces, layouts, shot["surfaces"], strict=True)):
        if [*unpack(f"<{len(surface.tris) * 3}H", indices[first:first + len(surface.tris) * 6])] != [at for tri in surface.tris for at in tri]:
            sys.exit(f"{name}: wrong triangles in surface {part}")
        if [image for image, _ in seen["skins"]] != [f"progs/{surface.shader}_00_00"] * 4:
            sys.exit(f"{name}: skins {seen['skins']}")
        rest = [skin(model.bind, influence) for _, influence in surface.kept()]
        bounds[0].extend(rest)
        normals = surface.normals(model.bind)
        skinned = shaded(folder, name, part, data, (places, *layouts[part][:2]), model, len(surface.verts))
        end = start + STRIDE[influences] * len(surface.verts)
        for number, (vertex, (uv, wanted)) in enumerate(zip(iter_unpack(VERTEX[influences], data[start:end]), surface.kept(), strict=True)):
            title = f"{name}: surface {part}, vertex {number}"
            points = [vertex[slot * 4:slot * 4 + 4] for slot in range(influences)]
            joints = vertex[-influences:]
            wanted += [(0, 0, (0, 0, 0))] * (influences - len(wanted))
            if [*joints] != [joint for joint, *_ in wanted]:
                sys.exit(f"{title}: joints {joints}")
            for point, (_, bias, local) in zip(points, wanted):
                near(title, point, [*(value * bias for value in local), bias], 2e-5)
            near(title, vertex[influences * 4:influences * 4 + 2], uv, 1e-6)
            near(title, vertex[-influences - 4:-influences], [*(127 * value for value in normals[number]), 0], 1.01)
            for frame, pose in enumerate(poses[:-1]):
                moved = blend(matrices[frame * len(model.joints):], joints, points)
                near(f"{title}, frame {frame}", moved, skin(pose, wanted), PLACE_SLACK)
                normal, length = turn(model.bind, pose, wanted, normals[number])
                for spot, facing in skinned[frame][number]:
                    near(f"{title}, skinned frame {frame}", spot, skin(pose, wanted), PLACE_SLACK)
                    if length > 0.1:
                        near(f"{title}, normal in frame {frame}", facing, normal, NORMAL_SLACK / length)
                    if model is still:
                        near(f"{title}, bind normal", facing, normals[number], NORMAL_SLACK)
    near(f"{name}: bounds", shot["mins"] + shot["maxs"], [pick(axis) for pick in (min, max) for axis in zip(*bounds[0])], 1e-3)


def expect_kind(shot, name, kind, path=1):
    if [shot["kind"], shot["path"]] != [kind, path] or not all(shot["buffers"]):
        sys.exit(f"{name}: kind {shot['kind']} and path {shot['path']} instead of {kind} and {path}")


def spread(count, seed, joints):
    influences = []
    for index in range(count):
        point = tuple((seed * (axis + 3) + index * (7 + axis * 4)) % 23 - 11.5 for axis in range(3))
        influences.append((joints[(seed + index) % len(joints)], 1 + (seed * 5 + index * 3) % 7, point))
    total = sum(bias for _, bias, _ in influences)
    return [(joint, bias / total, point) for joint, bias, point in influences]


def shape(shader, counts, joints, seed):
    verts = [((number / 8, 1 - number / 8), spread(count, seed + number, joints)) for number, count in enumerate(counts)]
    verts.append(((0.75, 0.25), verts[1][1]))
    return Surface(shader, verts, [(0, 1, 2), (0, 2, 3), (3, len(verts) - 1, 0), (2, 1, 3)])


OGRE = [("origin", -1, (0, 0, 0), (0, 0, 0)), ("Bip01 Spine", 0, (2, -1, 30), (0.1, -0.2, 0.3)), ("mount", 1, (6, 9, 41), (-0.3, 0.1, 0.5)),
        ("launcher", 2, (18, 12, 44), (0.2, 0.6, -0.1)), ("rocket", 3, (30, 13, 47), (0.5, -0.5, -0.5)), ("head", 1, (3, -2, 55), (0, 0.3, -0.6)),
        ("strap", 5, (5, -4, 60), (0.7, 0.1, 0)), ("buckle", 6, (6, -5, 63), (0, 0, -0.9)), ("Bip01 L Arm", 1, (-4, -14, 40), (0.4, 0.4, 0.4))]
MOVES = [("origin", -1, 0, (1, 2, 3), (0, 0, 0.2)), ("Bip01 Spine", 0, 5, (0, 4, 31), (0.2, 0.1, -0.3)), ("camera", 0, 63, (0, 0, 0), (0, 0, 0)),
         ("lens", 2, 1, (0, 0, 9), (0, 0, 0)), ("Bip01 L Arm", 1, 56, (-6, -12, 9), (0, 0, 0)), ("head", 1, 34, (1, 0, 24), (0.3, 0, 0.1)),
         ("launcher", 1, 63, (0, 0, 0), (0, 0, 0)), ("rocket", 6, 16, (12, 1, 2), (-0.2, 0.9, 0.1))]
FRAMES = [[(), (1.5 * n, 30 + n), (n, n, n, 0.1, 0.1, 0.1), (n,), (0.1 * n, -0.5, 0.2), (0.5 * n, 0.4 - 0.2 * n),
           (16 - n, 13 + 2 * n, 12, 0.3, 0.2 * n, -0.5), (0.3 * n,)] for n in range(4)]
FRAMES[3][1] = 9, 28
ogre = Skeleton(OGRE, MOVES, FRAMES, [shape("ogre_body", (1, 2, 3, 4), (0, 1, 5, 6, 7, 8), 3), shape("ogre_gun", (5, 3, 1, 2), (1, 2, 3, 4, 8), 11),
                                      shape("ogre_strap", (2, 2, 2, 1), (6, 7), 5), shape("ogre_swarm", (8, 9, 12, 10), range(9), 17)])
hinge = Skeleton([("root", -1, (0, 0, 0), (0, 0, 0)), ("arm", 0, (10, 0, 0), (0, 0, -HALF)), ("hand", 1, (10, 10, 0), (0, 0, 0))],
                 [("root", -1, 0, (0, 0, 0), (0, 0, 0)), ("arm", 0, 36, (0, 0, 0), (0, 0, 0))], [[(), (20, 0)], [(), (30, HALF)]],
                 [Surface("ogre_body", [((0, 0), [(1, 1, (5, 0, 0))]), ((1, 0), [(2, 1, (1, 0, 0))]), ((0, 1), [(0, 0.5, (2, 4, 6)), (2, 0.5, (0, 0, 8))])],
                          [(0, 1, 2)])])
HINGED = [[(5, 0, 20), (10, -1, 20), (6, 2, 17)], [(0, -5, 30), (-1, -10, 30), (1, -3, 22)]]
still = Skeleton(OGRE, [(name, parent, 0, *(join(undo(ogre.bind[parent]), ogre.bind[at]) if parent >= 0 else ogre.bind[at]))
                        for at, (name, parent, *_) in enumerate(OGRE)], [[()] * len(OGRE)] * 2, ogre.surfaces)
still.moving = [(*rest, spot, [value * (1 if turned[3] < 0 else -1) for value in turned[:3]]) for *rest, spot, turned in still.moving]
other = Skeleton(OGRE, MOVES, FRAMES[1:], [shape("ogre_body", (4, 4, 4, 3), range(9), 29)])

classic = mdl((8, 8), [bytes(64)], [(0, 0, 0), (0, 7, 0), (0, 0, 7)], [(1, 0, 1, 2)], [(0, [[(0, 0, 0, 0), (9, 0, 0, 0), (0, 9, 0, 0)]])], (1, 1, 1), (0, 0, 0))
statue = md3([("stone", [(0, 1, 2)], [(0, 0), (1, 0), (0, 1)], [[(0, 0, 0, 0, 0), (640, 0, 0, 0, 0), (0, 640, 0, 0, 0)]])])
MESH, ANIM = hinge.mesh().decode(), hinge.anim().decode()
JOINT, BAD = "bad parent", 'found "a bad number"'
FAULTS = {
    "version": ("Version 10", "Version 11", None, 'expected "10"'),
    "cut": (MESH[-30:], "", None, "expected"),
    "no_joints": ("numJoints 3", "numJoints 0", None, "bad bone count"),
    "many_joints": ("numJoints 3", "numJoints 257", None, "bad bone count"),
    "no_meshes": ("numMeshes 1", "numMeshes 0", None, "bad mesh count"),
    "many_meshes": ("numMeshes 1", "numMeshes 4000000000", None, "bad mesh count"),
    "loop": ('"arm"\t0', '"arm"\t2', None, JOINT),
    "own_parent": ('"arm"\t0', '"arm"\t1', None, JOINT),
    "far_parent": ('"arm"\t0', '"arm"\t9223372036854775807', None, JOINT),
    "low_parent": ('"arm"\t0', '"arm"\t-2', None, JOINT),
    "no_verts": ("numverts 3", "numverts 0", None, "bad vertex count"),
    "many_verts": ("numverts 3", "numverts 4294967299", None, "bad vertex count"),
    "vert": ("vert 2", "vert 3", None, "vertex index 3 out of bounds"),
    "no_tris": ("numtris 1", "numtris 0", None, "bad triangle count"),
    "many_tris": ("numtris 1", "numtris 1431655766", None, "bad triangle count"),
    "all_tris": (None, "", "", "bad triangle count"),
    "tri": ("tri 0", "tri 1", None, "triangle index 1 out of bounds"),
    "corner": ("tri 0 0 1 2", "tri 0 0 1 3", None, "vertex index 3 out of bounds"),
    "many_weights": ("numweights 4", "numweights 768614336404564651", None, "bad weight count"),
    "weight": ("weight 3", "weight 4", None, "weight index 4 out of bounds"),
    "bone": ("weight 3 2", "weight 3 3", None, "bone index 3 out of bounds"),
    "range": (") 2 2\n", ") 3 2\n", None, "weight index out of bounds"),
    "wrap": (") 2 2\n", ") 18446744073709551615 2\n", None, "weight index out of bounds"),
    "negative": ("vert 2", "vert -1", None, "vertex index -1 out of bounds"),
    "nan": ("weight 3 2 0.5", "weight 3 2 nan", None, BAD),
    "huge": ("weight 3 2 0.5", "weight 3 2 1e99", None, BAD),
    "word": ("( 1 0 ) 1 1", "( 1 x ) 1 1", None, BAD),
    "flat": ("( 5 0 0 )", "( 5 0 )", None, BAD),
    "loose": ("( 0 0 ) 0 1", "( 0 0 )", None, BAD),
    "no_anim": (None, "", "", "has no poses"),
    "anim_version": (None, "Version 10", "Version 9", 'expected "10"'),
    "anim_cut": (None, ANIM[-6:], "", 'expected "}"'),
    "no_poses": (None, "numFrames 2", "numFrames 0", "has a bad pose count"),
    "many_poses": (None, "numFrames 2", "numFrames 1025", "has a bad pose count"),
    "few_poses": (None, "numFrames 2", "numFrames 3", "has 2 of 3 poses"),
    "pose": (None, "frame 1", "frame 2", "invalid pose index 2"),
    "many_values": (None, "Components 2", "Components 4000000000", "is truncated"),
    "many_moves": (None, "numJoints 2", "numJoints 1000000", "is truncated"),
    "repeated_pose": (None, "frame 1", "frame 0", "pose 0 is repeated"),
    "anim_word": (None, '"arm"\t0', '"arm"\tx', BAD),
    "few_fields": (None, "0 36 0", "0 36", BAD),
    "few_values": (None, "\t30 ", "\t", BAD),
    "flags": (None, "0 36 0", "0 100 0", "unsupported flags"),
    "offset": (None, "0 36 0", "0 36 3", "bad offset"),
    "offset_end": (None, "0 36 0", "0 36 1", "bad offset"),
    "offset_wrap": (None, "0 36 0", "0 36 18446744073709551615", "bad offset"),
    "anim_order": (None, '"root"\t-1', '"root"\t1', JOINT),
    "orphan": (None, '"arm"\t0', '"arm"\t-1', "wrong parent"),
    "stranger": (None, '"root"', '"rope"', "unknown parent"),
    "twice": (None, '"arm"', '"root"', "is duplicated"),
    "few_bases": (None, "baseframe {\n\t( 0 0 0 ) ( 0 0 0 )\n", "baseframe {\n", 'expected "("'),
}

images = {f"progs/ogre_{name}_00_00.tga": tga([(shade, 90, 200, 255)] * 64, 8) for shade, name in ((30, "body"), (60, "gun"), (90, "strap"), (120, "swarm"))}
files = assets() | images | {
    "quake.rc": b"\n",
    "localization/loc_english.txt": b"fixture = test\n",
    "gfx/ranking.lmp": lmp(bytes(64), 8),
    "maps/hall.bsp": level(TEXTURES),
    "progs.dat": progs((b"progs/player.mdl", b"progs/ogre.mdl")),
    "progs/statue.md3": statue,
}
for name, model in {"ogre": ogre, "hinge": hinge, "still": still, "statue": hinge, "old": hinge, "new": hinge}.items():
    files |= {f"progs/{name}.mdl": classic, f"progs/{name}.md5mesh": model.mesh(), f"progs/{name}.md5anim": model.anim()}
files["progs/player.mdl"] = classic
for name, (old, changed, moved, _) in FAULTS.items():
    mesh, anim = MESH, ANIM
    if old:
        if MESH.count(old) < 1:
            sys.exit(f"{name}: nothing to break")
        mesh = mesh.replace(old, changed, 1)
    elif changed:
        if ANIM.count(changed) < 1:
            sys.exit(f"{name}: nothing to break")
        anim = ANIM.replace(changed, moved, 1)
    if name == "all_tris":
        mesh = mesh.replace("numMeshes 1", "numMeshes 200") + "mesh { shader a numverts 1 numtris 90000 numweights 1 }\n" * 199 + "//" + "x" * 1000000
    files |= {f"progs/{name}.mdl": classic, f"progs/{name}.md5mesh": mesh.encode()}
    if name != "no_anim":
        files[f"progs/{name}.md5anim"] = anim.encode()
mod = {"progs/old.mdl": classic, "progs/new.md5mesh": other.mesh(), "progs/new.md5anim": other.anim()}

steps, jobs = ["developer 1"], {}


def step(text):
    steps.append(text)


def bones(shot, name, model=None, kind=0, path=1):
    jobs[len(steps)] = shot, model, kind, path
    step(f"bones {shot} progs/{name}.mdl")


for name, points in (("first", HINGED), ("ogre", None)):
    bones(name, "hinge" if points else "ogre", hinge if points else ogre)
bones("still", "still", still)
bones("statue", "statue", kind=2)
step("map hall")
step("place 0 progs/ogre.mdl 3 90 0 0 0 0 0")
for cycle in range(3):
    step("r_enhancedmodels 0")
    bones(f"plain{cycle}", "ogre")
    step("r_enhancedmodels 1")
    bones(f"again{cycle}", "ogre", ogre)
    step("flush")
    bones(f"flushed{cycle}", "ogre", ogre)
step("r_enhancedmodels_priority md3")
bones("md3_only", "ogre")
step("r_enhancedmodels_priority md5,md3")
bones("md5_first", "statue", hinge)
step("reset r_enhancedmodels_priority")
bones("md3_first", "statue", kind=2)
step("vid_restart")
bones("restarted", "ogre", ogre)
step("disconnect")
for name in FAULTS:
    bones(f"fault_{name}", name)
bones("after_faults", "hinge", hinge)
step("game mod")
bones("modded_mdl", "old", path=2)
bones("modded_md5", "new", other)
bones("modded_ogre", "ogre", ogre)

build_dir = Path(sys.argv[1]).resolve()
with tempfile.TemporaryDirectory(dir=build_dir) as temp:
    base, extra = Path(temp) / "id1", Path(temp) / "mod"
    for folder, content in ((base, files), (extra, mod)):
        folder.mkdir()
        (folder / "pak0.pak").write_bytes(pak(content))
    (Path(temp) / "script.txt").write_text("".join(f"{text}\n" for text in steps))
    env = dict(os.environ, HOME=temp, SDL_VIDEODRIVER="dummy", SDL_AUDIODRIVER="dummy", MTL_DEBUG_LAYER="1")
    result = subprocess.run([build_dir / "world-test", "-basedir", temp, "-noudp", "-nosteam", "-noaddons"], cwd=temp, env=env,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=240)
    output = result.stdout.decode(errors="replace")
    if result.returncode or "world steps finished" not in output or darwin and "Metal API Validation Enabled" not in output:
        sys.exit(output[-6000:] + f"\nskeletons failed ({result.returncode})")
    report = json.loads((Path(temp) / "report.json").read_text())
    if len(report) != len(steps) or any(now["errors"] for now in report):
        sys.exit(output[-6000:] + "\nerrors while loading")
    switched, live = steps.index("game mod"), {}
    for index, (shot, model, kind, path) in jobs.items():
        live[shot] = report[index]["live"]
        if model:
            check(report[index], shot, extra if index > switched else base, model, path)
        else:
            expect_kind(report[index], shot, kind, path)
    data = (base / "first.vertices").read_bytes()
    places = report[1]["places"]
    matrices = [*iter_unpack("<12f", data[places:])]
    for frame, wanted in enumerate(HINGED):
        for vertex, spot in zip(iter_unpack(VERTEX[4], data[:3 * STRIDE[4]]), wanted, strict=True):
            points = [vertex[slot * 4:slot * 4 + 4] for slot in range(4)]
            near(f"hinge, frame {frame}", blend(matrices[frame * 3:], vertex[-4:], points), spot, 1e-4)
    for title in ("plain", "again", "flushed"):
        if len({live[f"{title}{cycle}"] for cycle in range(3)}) != 1:
            sys.exit(f"reloading leaked resources: {live}")
    if live["again0"] != live["restarted"]:
        sys.exit(f"vid_restart leaked resources: {live}")
    if "progs/ogre.mdl uses up to 12 influences per vertex" not in output:
        sys.exit("no warning about dropped influences")
    lines = output.splitlines()
    for name, (*_, message) in FAULTS.items():
        if not any(f"progs/{name}." in line and message in line for line in lines):
            sys.exit("\n".join(line for line in lines if f"progs/{name}." in line) + f"\n{name}: no warning with {message}")
print(f"{sum(1 for _, model, *_ in jobs.values() if model)} skeletons matched, {len(FAULTS)} broken replacements fell back")
