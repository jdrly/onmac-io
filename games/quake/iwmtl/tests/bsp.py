from math import ceil, floor
from struct import pack

from fixture import miptex


BSP29, PSB2, BSP2 = pack("<i", 29), b"2PSB", b"BSP2"


def dot(a, b):
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


def cross(a, b):
    return a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]


def sub(a, b):
    return a[0] - b[0], a[1] - b[1], a[2] - b[2]


class Face:
    def __init__(self, points, texture, light=None, styles=(0,), back=False, scale=1, special=False, offset=(0, 0)):
        self.points, self.texture, self.light, self.back, self.special = points, texture, light, back, special
        self.styles = styles
        normal = cross(sub(points[2], points[0]), sub(points[1], points[0]))
        length = dot(normal, normal) ** 0.5
        self.normal = tuple(value / length for value in normal)
        self.dist = dot(self.normal, points[0])
        major = max(range(3), key=lambda axis: abs(self.normal[axis]))
        axes = [axis for axis in range(3) if axis != major]
        self.vecs = [[1 / scale if axis == index else 0 for index in range(3)] + [shift]
                     for axis, shift in zip(axes, offset)]
        spans = [[dot(point, vec) + vec[3] for point in points] for vec in self.vecs]
        self.mins = [16 * floor(min(span) / 16) for span in spans]
        self.extents = [16 * ceil(max(span) / 16) - low for span, low in zip(spans, self.mins)]
        self.width, self.height = (extent // 16 + 1 for extent in self.extents)

    def luxels(self):
        for style in range(len(self.styles)):
            for t in range(self.height):
                for s in range(self.width):
                    yield self.light(style, s, t) if callable(self.light) else self.light


def rect(axis, at, low, high, facing=-1):
    corners = [(low[0], low[1]), (low[0], high[1]), (high[0], high[1]), (high[0], low[1])]
    points = [corner[:axis] + (at,) + corner[axis:] for corner in corners]
    normal = cross(sub(points[2], points[0]), sub(points[1], points[0]))
    return points if normal[axis] * facing > 0 else points[::-1]


def cube(low, high, texture, lights, **options):
    faces = []
    for index, light in enumerate(lights):
        axis, side = index // 2, index % 2
        others = [other for other in range(3) if other != axis]
        faces.append(Face(rect(axis, (low, high)[side][axis], [low[other] for other in others],
                               [high[other] for other in others], 1 if side else -1), texture, light, **options))
    return faces


class Map:
    def __init__(self, textures, models, splits=(100,), vis=None, contents=None, strays=(), axis=0, ground=0, keys=None, entities=()):
        self.textures, self.models, self.vis = textures, models, vis
        self.names = [*textures]
        self.faces = [face for model in models for face in model]
        self.splits, self.axis, self.ground = splits, axis, ground
        edges = [float("inf"), *splits, float("-inf")]
        self.leaves = [[index for index, face in enumerate(models[0])
                        if max(point[axis] for point in face.points) >= low and min(point[axis] for point in face.points) <= high]
                       for high, low in zip(edges, edges[1:])]
        self.contents = contents or [-1] * len(self.leaves)
        self.strays, self.entities = strays, [{"classname": "worldspawn", **(keys or {})}, *entities]

    def lit(self):
        return b"QLIT" + pack("<i", 1) + b"".join(bytes(luxel) for face in self.faces if face.light
                                                 for luxel in face.luxels())

    def lumps(self, version):
        wide, floats = version != BSP29, version == BSP2
        planes, vertices, edges, infos, lighting = {}, {}, {}, {}, bytearray()
        for split in self.splits:
            planes[tuple(float(axis == self.axis) for axis in range(3)), float(split)] = len(planes)
        pairs, surfedges, faces = [(0, 0)], [], bytearray()
        for face in self.faces:
            first = len(surfedges)
            indices = [vertices.setdefault(tuple(map(float, point)), len(vertices)) for point in face.points]
            for pair in zip(indices, indices[1:] + indices[:1]):
                if pair[::-1] in edges:
                    surfedges.append(-edges[pair[::-1]])
                    continue
                if pair not in edges:
                    edges[pair] = len(pairs)
                    pairs.append(pair)
                surfedges.append(edges[pair])
            sign = -1 if face.back else 1
            plane = planes.setdefault((tuple(sign * value for value in face.normal), sign * face.dist), len(planes))
            texture = self.names.index(face.texture) if face.texture in self.textures else 99
            info = infos.setdefault((*map(float, face.vecs[0] + face.vecs[1]), texture, int(face.special)), len(infos))
            offset = -1
            if face.light:
                offset = len(lighting)
                lighting += bytes(luxel[0] for luxel in face.luxels())
            faces += pack("<5i4Bi" if wide else "<2hi2h4Bi", plane, face.back, first, len(indices), info,
                          *(*face.styles, 255, 255, 255)[:4], offset)
        bounds = [-4096] * 3 + [4096] * 3
        box = "6f" if floats else "6h"
        nodes = b"".join(pack(f"<3i{box}2I" if wide else "<i2h6h2H", index, -2 - index,
                              index + 1 if index + 1 < len(self.splits) else -3 - index, *bounds, 0, 0 if index else self.ground)
                         for index in range(len(self.splits)))
        leaf = f"<2i{box}2I4x" if wide else "<2i6h2H4x"
        leafs, marks, visibility = pack(leaf, -2, -1, *bounds, 0, 0), [], b""
        for index, leaves in enumerate(self.leaves):
            leaves = [*leaves, *self.strays]
            leafs += pack(leaf, self.contents[index], index if self.vis else -1, *bounds, len(marks), len(leaves))
            marks += leaves
        if self.vis:
            visibility = bytes(self.vis)
        models, first = b"", 0
        for index, model in enumerate(self.models):
            points = [point for face in model for point in face.points]
            models += pack("<9f7i", *(min(axis) for axis in zip(*points)), *(max(axis) for axis in zip(*points)), 0, 0, 0,
                           0, 0, 0, 0, 0 if index else len(self.leaves), first, len(model))
            first += len(model)
        return [
            "".join((*("{\n" + "".join(f'"{key}" "{value}"\n' for key, value in entity.items()) + "}\n" for entity in self.entities), "\0")).encode(),
            b"".join(pack("<4fi", *normal, dist, 3) for normal, dist in planes),
            miptex(self.textures),
            b"".join(pack("<3f", *vertex) for vertex in vertices),
            visibility,
            nodes,
            b"".join(pack("<8f2i", *info) for info in infos),
            bytes(faces),
            bytes(lighting),
            pack("<3i" if wide else "<i2h", 0, -1, -1),
            leafs,
            pack(f"<{len(marks)}{'I' if wide else 'H'}", *marks),
            b"".join(pack("<2I" if wide else "<2H", *pair) for pair in pairs),
            pack(f"<{len(surfedges)}i", *surfedges),
            models,
        ]

    def bsp(self, version):
        return join(version, self.lumps(version))


def join(version, lumps):
    header, data = bytearray(version), bytearray()
    for lump in lumps:
        header += pack("<ii", 124 + len(data), len(lump))
        data += lump + bytes(-len(lump) % 4)
    return bytes(header + data)
