from math import sqrt
from struct import unpack_from

from bsp import cross, dot, sub


VERTEX = {4: "<16f2f4b4B", 8: "<32f2f4b8B"}
STRIDE = {4: 80, 8: 148}
IDENTITY = ((1, 0, 0), (0, 1, 0), (0, 0, 1))
HALF = sqrt(0.5)


def full(quat):
    return *quat, -sqrt(max(0, 1 - dot(quat, quat)))


def rotate(quat, vector):
    twice = [2 * value for value in cross(quat[:3], vector)]
    return tuple(value + quat[3] * turn + bend for value, turn, bend in zip(vector, twice, cross(quat[:3], twice)))


def multiply(first, second):
    axis = [first[3] * b + second[3] * a + c for a, b, c in zip(first[:3], second[:3], cross(first[:3], second[:3]))]
    return *axis, first[3] * second[3] - dot(first[:3], second[:3])


def join(parent, child):
    return tuple(a + b for a, b in zip(parent[0], rotate(parent[1], child[0]))), multiply(parent[1], child[1])


def undo(joint):
    back = *(-value for value in joint[1][:3]), joint[1][3]
    return rotate(back, [-value for value in joint[0]]), back


def place(joint, point):
    return tuple(a + b for a, b in zip(joint[0], rotate(joint[1], point)))


def blend(matrices, joints, points):
    return [sum(a * b for joint, point in zip(joints, points) for a, b in zip(matrices[joint][row * 4:row * 4 + 4], point)) for row in range(3)]


def skin(pose, influences):
    points = [[bias * value for value in place(pose[joint], point)] for joint, bias, point in influences]
    return tuple(map(sum, zip(*points)))


def turn(bind, pose, influences, normal):
    turned = [[bias * value for value in rotate(pose[joint][1], rotate(undo(bind[joint])[1], normal))] for joint, bias, _ in influences]
    total = tuple(map(sum, zip(*turned)))
    length = sqrt(dot(total, total))
    return tuple(value / length for value in total) if length > 1e-2 else (0, 0, 0), length


def bone_vertex(data, joints, at, influences, pose, bind):
    points = [unpack_from("<4f", data, at + slot * 16) for slot in range(influences)]
    *uv, x, y, z, _ = unpack_from("<2f4b", data, at + influences * 16)
    spot, normal = [0, 0, 0], [0, 0, 0]
    for point, joint in zip(points, unpack_from(f"<{influences}B", data, at + influences * 16 + 12)):
        back, bone = (unpack_from("<12f", data, joints + (first + joint) * 48) for first in (bind, pose))
        local = [dot(back[row:row + 3], (x, y, z)) * point[3] for row in (0, 4, 8)]
        for axis, row in enumerate((0, 4, 8)):
            spot[axis] += dot(bone[row:row + 3], point) + bone[row + 3] * point[3]
            normal[axis] += dot(bone[row:row + 3], local)
    length = sqrt(dot(normal, normal))
    return tuple(spot), tuple(value / length for value in normal) if length > 1e-2 else (0, 0, 0), uv


def triple(values):
    return "( " + " ".join(f"{value:.9g}" for value in values) + " )"


class Surface:
    def __init__(self, shader, verts, tris):
        self.shader, self.verts, self.tris = shader, verts, tris

    def text(self):
        first, verts, weights = 0, [], []
        for number, (uv, influences) in enumerate(self.verts):
            verts.append(f"\tvert {number} {triple(uv)} {first} {len(influences)}\n")
            first += len(influences)
            weights += influences
        tris = [f"\ttri {number} {a} {b} {c}\n" for number, (a, b, c) in enumerate(self.tris)]
        weights = [f"\tweight {number} {joint} {bias:.9g} {triple(point)}\n" for number, (joint, bias, point) in enumerate(weights)]
        return (f"mesh {{\n\tshader \"{self.shader}\"\n\n\tnumverts {len(verts)}\n{''.join(verts)}\n\tnumtris {len(tris)}\n{''.join(tris)}"
                f"\n\tnumweights {len(weights)}\n{''.join(weights)}}}\n")

    def kept(self):
        for uv, influences in self.verts:
            heavy = list(influences[:8])
            for extra in influences[8:]:
                lightest = min(range(8), key=lambda slot: heavy[slot][1])
                if heavy[lightest][1] < extra[1]:
                    heavy[lightest] = extra
            total = sum(bias for _, bias, _ in heavy)
            yield uv, [(joint, bias / total, point) for joint, bias, point in heavy]

    def normals(self, bind):
        rest, sums = [skin(bind, influences) for _, influences in self.kept()], {}
        spots = [tuple(round(value, 3) for value in spot) for spot in rest]
        for a, b, c in self.tris:
            normal = cross(sub(rest[c], rest[a]), sub(rest[b], rest[a]))
            for corner in (a, b, c):
                sums[spots[corner]] = [old + new for old, new in zip(sums.get(spots[corner], (0, 0, 0)), normal)]
        return [tuple(value / sqrt(dot(sums[spot], sums[spot])) for value in sums[spot]) for spot in spots]


class Skeleton:
    def __init__(self, joints, moving, frames, surfaces):
        self.joints, self.moving, self.frames, self.surfaces = joints, moving, frames, surfaces
        self.bind = [(pos, full(quat)) for *_, pos, quat in joints]

    def mesh(self):
        joints = "".join(f"\t\"{name}\"\t{parent} {triple(pos)} {triple(quat)}\t\t// {parent}\n" for name, parent, pos, quat in self.joints)
        return (f"MD5Version 10\ncommandline \"\"\n\nnumJoints {len(self.joints)}\nnumMeshes {len(self.surfaces)}\n\njoints {{\n{joints}}}\n\n"
                + "\n".join(surface.text() for surface in self.surfaces)).encode()

    def anim(self):
        offset, hierarchy, base = 0, "", ""
        for name, parent, flags, pos, quat in self.moving:
            hierarchy += f"\t\"{name}\"\t{parent} {flags} {offset}\t// moves\n"
            base += f"\t{triple(pos)} {triple(quat)}\n"
            offset += bin(flags).count("1")
        frames = "".join(f"frame {number} {{\n\t{' '.join(f'{value:.9g}' for values in frame for value in values)}\n}}\n\n"
                         for number, frame in enumerate(self.frames))
        return (f"MD5Version 10\ncommandline \"\"\n\nnumFrames {len(self.frames)}\nnumJoints {len(self.moving)}\nframeRate 10\n"
                f"numAnimatedComponents {offset}\n\nhierarchy {{\n{hierarchy}}}\n\nbounds {{\n\t( -1 -1 -1 ) ( 1 1 1 )\n}}\n\n"
                f"baseframe {{\n{base}}}\n\n{frames}").encode()

    def poses(self):
        for frame in self.frames:
            moved = {}
            for (name, parent, flags, pos, quat), values in zip(self.moving, frame):
                values, channels = iter(values), [*pos, *quat]
                for bit in range(6):
                    if flags >> bit & 1:
                        channels[bit] = next(values)
                local = tuple(channels[:3]), full(channels[3:])
                moved[name] = join(moved[self.moving[parent][0]], local) if parent >= 0 else local
            pose = []
            for index, (name, parent, *_) in enumerate(self.joints):
                still = join(pose[parent], join(undo(self.bind[parent]), self.bind[index])) if parent >= 0 else self.bind[index]
                pose.append(moved.get(name, still))
            yield pose
