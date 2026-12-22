from array import array
from math import cos, floor, log2, radians, sin, tan
import sys

from bsp import cross, dot, sub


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
    "{lamp": flat(230),
}


def angle_vectors(angles):
    (sp, cp), (sy, cy), (sr, cr) = ((sin(radians(angle)), cos(radians(angle))) for angle in angles)
    return ((cp * cy, cp * sy, -sp), (-sr * sp * cy + cr * sy, -sr * sp * sy - cr * cy, -sr * cp),
            (cr * sp * cy + sr * sy, cr * sp * sy - sr * cy, cr * cp))


class Entity:
    def __init__(self, faces, origin=(0, 0, 0), angles=(0, 0, 0), frame=0, lit=False, bias=0):
        self.faces, self.origin, self.frame, self.lit, self.bias = faces, origin, frame, lit, bias
        forward, right, up = angle_vectors(angles)
        self.axes = forward, tuple(-value for value in right), up


class Lighting:
    def __init__(self, styles=(1,) * 64, lights=(), fullbrights=True):
        self.styles, self.lights, self.fullbrights = styles, lights, fullbrights


STEADY = Lighting()


def add_lights(light, lights, point, normal):
    total = [0, 0, 0]
    for x, y, z, radius, red, green, blue, minlight in lights:
        offset = sub((x, y, z), point)
        height = dot(offset, normal)
        reach = radius - abs(height)
        if reach < minlight:
            continue
        flat_offset = [offset[axis] - normal[axis] * height for axis in range(3)]
        distance = dot(flat_offset, flat_offset) ** 0.5
        strength = min(max((reach - minlight - distance) / 16, 0), 1) * max(reach - distance, 0) / 256
        for channel, color in enumerate((red, green, blue)):
            total[channel] += strength * color
    return [value + max(min(extra, 1 - value), 0) for value, extra in zip(light, total)]


def shade(entity, face, point, place, lighting):
    s, t = (dot(point, vec) + vec[3] for vec in face.vecs)
    name = face.texture if not entity.frame else face.texture.replace("+0", "+a")
    texels = TEXTURES[name][floor(t) % 16 * 16:][:16]
    index, blend = min(texels), (s - 0.5) % 1
    if (texels[floor(s - 0.5) % 16] != 255) * (1 - blend) + (texels[floor(s + 0.5) % 16] != 255) * blend < 0.666:
        return None
    color = palette(index)
    if index >= 224 and lighting.fullbrights:
        return color
    total = [0, 0, 0] if entity.lit is not None else [127.5] * 3
    s, t = (s - face.mins[0]) / 16, (t - face.mins[1]) / 16
    for tap, style in enumerate(face.styles if face.light else ()):
        weight = lighting.styles[style] if style < 64 else 1
        for column, across in ((floor(s), 1 - s % 1), (floor(s) + 1, s % 1)):
            for row, down in ((floor(t), 1 - t % 1), (floor(t) + 1, t % 1)):
                if across * down:
                    luxel = face.light(tap, column, row) if callable(face.light) else face.light
                    for channel in range(3):
                        total[channel] += luxel[channel if entity.lit else 0] * across * down * weight
    normal = [sum(entity.axes[axis][row] * face.normal[axis] for axis in range(3)) for row in range(3)]
    total = add_lights([value / 255 for value in total], lighting.lights, place, normal)
    return tuple(min(255, color[channel] * total[channel] * 2) for channel in range(3))


def trace(origin, direction, entities, lighting=STEADY):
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
            color = shade(entity, face, point, [origin[axis] + direction[axis] * distance for axis in range(3)], lighting)
            if color:
                best = distance, (id(entity), id(face)), color, entity.bias
    return best


def expect(shot, view, entities, columns, rows, lighting=STEADY):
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
                hits.append(trace(eye, ray, entities, lighting))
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


def cluster_mask(shot, cells, pixel, depth):
    (across, down, left, top), (scale, bias) = shot["tiles"], shot["zlog"]
    x, y = floor((pixel[0] + 0.5) * across + left), floor((pixel[1] + 0.5) * down + top)
    index = ((min(max(floor(log2(depth) * scale + bias), 0), 31) * 16 + y) * 32 + x) * 2
    return cells[index] | cells[index + 1] << 32


def fragment(texture, glow, atlas, cutout, uv, lmofs, styles, weights, light_up):
    color = bilinear(texture, uv[0], uv[1], True)
    if cutout and color[3] < 0.666:
        return None
    taps = 1 if styles >> 8 & 255 == 255 else 2 if styles >> 16 & 255 == 255 else 3
    lights = [bilinear(atlas, uv[2] + lmofs * tap, uv[3], False) for tap in range(taps)]
    weights = [weights[style] if style < 64 else 1 for style in styles.to_bytes(4, "little")]
    light = [dot(light, weights) + light[3] * weights[3] for light in lights] if taps == 3 else [
        sum(value * weight for value, weight in zip(channel, weights)) for channel in [*zip(*lights)][:3]]
    light = light_up(light)
    alpha = 1 if cutout else color[3]
    extra = bilinear(glow, uv[0], uv[1], True) if glow else (0, 0, 0)
    return [min(1, value * (1 - alpha) + value * light[channel] * 2 * alpha + extra[channel]) * 255
            for channel, value in enumerate(color[:3])]


def rasterize(path, shot, scene, wanted):
    view = shot["viewproj"]
    left, top, width, height = shot["rect"]
    points = {(x, y): ((x - left + 0.5) / width * 2 - 1, 1 - (y - top + 0.5) / height * 2) for x, y in wanted}
    pixels = dict.fromkeys(points, (CLEAR, 0))
    lights, styles, cells = shot.get("lights", ()), shot.get("styles", STEADY.styles), array("I")
    if lights:
        cells.frombytes(path.with_name(f"{path.name}.clusters").read_bytes())
    indices = array("I", path.with_name(f"{path.name}.indices").read_bytes())
    columns, rows = sorted({x for x, _ in points}), sorted({y for _, y in points})
    for texture, glow, _, first, count, cutout, bias, *world in shot["draws"]:
        moved, places = {}, {}
        image, shine = ((16, 16, path.with_name(f"{path.name}.texture{name}").read_bytes()) if name else None
                        for name in (texture, glow))
        for start in range(first, first + count, 3):
            corners = indices[start:start + 3]
            for index in corners:
                if index not in moved:
                    x, y, z = scene["vertices"][index][:3]
                    x, y, z = (world[row] * x + world[row + 1] * y + world[row + 2] * z + world[row + 3]
                               for row in (0, 4, 8))
                    places[index] = x, y, z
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
                corner, *others = (places[index] for index in corners)
                normal = cross(*(sub(other, corner) for other in others))
                length = dot(normal, normal) ** 0.5
                place = [sum(weight * places[index][axis] for weight, index in zip(weights, corners)) / total for axis in range(3)]

                def light_up(light):
                    mask = cluster_mask(shot, cells, pixel, 1 / total) if lights else 0
                    chosen = [lamp for index, lamp in enumerate(lights) if mask >> index & 1]
                    return add_lights(light, chosen, place, [value / length for value in normal])

                color = fragment(image, shine, scene["atlas"], cutout, uv, *vertices[0][7:], styles, light_up)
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
