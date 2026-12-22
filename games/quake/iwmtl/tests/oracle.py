from array import array
from math import cos, floor, log2, pi, radians, sin, tan
from struct import unpack_from
import sys

from bsp import cross, dot, sub
from fixture import SIZES
from md5 import STRIDE, bone_vertex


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
    def __init__(self, faces, origin=(0, 0, 0), angles=(0, 0, 0), frame=0, lit=False, bias=0, alpha=None, layer=1):
        self.faces, self.origin, self.frame, self.lit, self.bias, self.alpha = faces, origin, frame, lit, bias, alpha
        self.layer = layer
        forward, right, up = angle_vectors(angles)
        self.axes = forward, tuple(-value for value in right), up


class Lighting:
    def __init__(self, styles=(1,) * 64, lights=(), fullbrights=True, time=0, fog=(0, 0, 0, 0), skyfog=0, alphas=(1, 1, 1, 1),
                 sky=None, lit_water=True, order=None):
        self.styles, self.lights, self.fullbrights, self.time = styles, lights, fullbrights, time
        self.fog, self.skyfog, self.alphas, self.sky, self.lit_water = fog, skyfog, alphas, sky, lit_water
        self.order = order

    def alpha(self, entity, texture):
        return entity.alpha or self.alphas[next((index for index, name in enumerate(LIQUIDS) if texture.startswith(name)), 0)]


LIQUIDS = "*water", "*lava", "*slime", "*tele"
STEADY = Lighting()


def mixed(color, other, amount):
    return tuple(a * (1 - amount) + b * amount for a, b in zip(color, other))


def tap(size, texels, u, v, edge=None):
    (width, height), total, seen = size, [0, 0, 0, 0], []
    x, y = u * width - 0.5, v * height - 0.5
    for column, across in ((floor(x), 1 - x % 1), (floor(x) + 1, x % 1)):
        for row, down in ((floor(y), 1 - y % 1), (floor(y) + 1, y % 1)):
            if edge and not (0 <= column < width and 0 <= row < height):
                if edge == "drop":
                    return (0, 0, 0, 0), object()
                column, row = min(max(column, 0), width - 1), min(max(row, 0), height - 1)
            texel = texels(column % width, row % height)
            seen.append(texel)
            for channel in range(4):
                total[channel] += texel[channel] * across * down
    return total, seen[0] if len({*seen}) == 1 else object()


def layer(name, left):
    pixels = TEXTURES[name]
    width, height = SIZES[len(pixels)]

    def texel(column, row):
        index = pixels[row * width + column + (0 if left else width // 2)]
        return (0, 0, 0, 0) if left and not index else (*palette(index), 1)
    return (width // 2, height), texel


def layered(direction, name, time):
    x, y, z = direction
    length = (x * x + y * y + 9 * z * z) ** 0.5
    u, v = x / length * 189 / 64, y / length * 189 / 64
    back, first = tap(*layer(name, False), u + time / 16, v + time / 16)
    cloud, second = tap(*layer(name, True), u + time / 8, v + time / 8)
    return mixed(back, cloud, cloud[3]), (first, second)


class Skybox:
    SIDES = {"rt": ((1, 0, 0), (0, -1, 0), (0, 0, 1)), "bk": ((0, 1, 0), (1, 0, 0), (0, 0, 1)), "lf": ((-1, 0, 0), (0, 1, 0), (0, 0, 1)),
             "ft": ((0, -1, 0), (-1, 0, 0), (0, 0, 1)), "up": ((0, 0, 1), (0, -1, 0), (-1, 0, 0)), "dn": ((0, 0, -1), (0, -1, 0), (1, 0, 0))}

    def __init__(self, sizes, wind=None):
        self.sizes, self.wind = sizes, wind
        self.cubemap = len({*filter(None, sizes.values())}) == 1

    def texel(self, side, size, column, row):
        if not self.sizes[side]:
            return 0, 0, 0, 0
        block = row * 4 // size * 4 + column * 4 // size
        place = [*self.SIDES].index(side)
        return 40 + place * 38, 20 + block * 15, 250 - block * 9 - place * 8, 60 + block * 11

    def image(self, side):
        size = self.sizes[side]
        return [self.texel(side, size, column, row) for row in range(size) for column in range(size)]

    def look(self, direction):
        side = max(self.SIDES, key=lambda name: dot(self.SIDES[name][0], direction))
        front, right, top = self.SIDES[side]
        depth, size = dot(front, direction), self.sizes[side] or (max(self.sizes.values()) if self.cubemap else 1)
        u, v = (dot(right, direction) / depth + 1) / 2, (1 - dot(top, direction) / depth) / 2
        if not self.cubemap:
            u, v = (u * (size - 1) + 0.5) / size, (v * (size - 1) + 0.5) / size
        color, key = tap((size, size), lambda column, row: self.texel(side, size, column, row), u, v,
                         "drop" if self.cubemap else "clamp")
        return color, (side, key)

    def color(self, direction, time):
        if not self.wind or not self.cubemap:
            return self.look(direction)
        distance, yaw, period, pitch = self.wind
        forward, *_ = angle_vectors((pitch, yaw, 0))
        length = dot(direction, direction) ** 0.5
        turn = time * 0.5 / period % 1
        samples = [self.look([value / length - distance * shift * ahead for value, ahead in zip(direction, forward)])
                   for shift in (0, turn - 0.5, (turn - 0.5) % 1 - 0.5)]
        (base, _), (first, _), (second, _) = samples
        blend = abs(turn - 0.5) * 2
        clouds = first[3] / 255 * (1 - blend), second[3] / 255 * blend
        return tuple(base[channel] * (1 - sum(clouds)) + first[channel] * clouds[0] + second[channel] * clouds[1] for channel in range(3)), \
            tuple(key for _, key in samples)


def cone_at(cone, away):
    length = dot(away, away) ** 0.5
    return min(max(dot(away, cone) / length + cone[3], 0), 1) if cone[3] < 1 and length else 1


def add_lights(light, lights, point, normal):
    total = [0, 0, 0]
    for x, y, z, radius, red, green, blue, minlight, *cone in lights:
        offset = sub((x, y, z), point)
        height = dot(offset, normal)
        reach = radius - abs(height)
        if reach < minlight:
            continue
        flat_offset = [offset[axis] - normal[axis] * height for axis in range(3)]
        distance = dot(flat_offset, flat_offset) ** 0.5
        strength = min(max((reach - minlight - distance) / 16, 0), 1) * max(reach - distance, 0) / 256
        strength *= cone_at(cone, sub(point, (x, y, z)))
        for channel, color in enumerate((red, green, blue)):
            total[channel] += strength * color
    return [value + max(min(extra, 1 - value), 0) for value, extra in zip(light, total)]


def liquid(face, point, time, footprint):
    pixels = TEXTURES[face.texture]
    width, height = SIZES[len(pixels)]
    s, t = (dot(point, vec) / 128 for vec in face.vecs)
    u, v = (at * 2 + 0.125 * sin(other * 2 * pi + time) for at, other in ((s, t), (t, s)))

    def texel(column, row):
        return *palette(pixels[row * width + column]), 1
    color, key = tap((width, height), texel, u, v)
    reach = footprint * 3 / width
    if any(tap((width, height), texel, u + left * reach, v + top * reach)[1] != key for left in (-1, 1) for top in (-1, 1)):
        key = object()
    return color, key


def shade(entity, face, point, place, lighting, footprint):
    s, t = (dot(point, vec) + vec[3] for vec in face.vecs)
    if face.texture.startswith("*"):
        color, key = liquid(face, point, lighting.time, footprint)
        if face.special or not lighting.lit_water:
            return color[:3], key
        return light_up(entity, face, s, t, place, color[:3], lighting), key
    name = face.texture if not entity.frame else face.texture.replace("+0", "+a")
    texels = TEXTURES[name][floor(t) % 16 * 16:][:16]
    index, blend = min(texels), (s - 0.5) % 1
    if (texels[floor(s - 0.5) % 16] != 255) * (1 - blend) + (texels[floor(s + 0.5) % 16] != 255) * blend < 0.666:
        return None
    color = palette(index)
    if index >= 224 and lighting.fullbrights:
        return color, None
    return light_up(entity, face, s, t, place, color, lighting), None


def light_up(entity, face, s, t, place, color, lighting):
    total = [0, 0, 0] if entity.lit is not None else [127.5] * 3
    s, t = (s - face.mins[0]) / 16, (t - face.mins[1]) / 16
    for index, style in enumerate(face.styles if face.light else ()):
        weight = lighting.styles[style] if style < 64 else 1
        for column, across in ((floor(s), 1 - s % 1), (floor(s) + 1, s % 1)):
            for row, down in ((floor(t), 1 - t % 1), (floor(t) + 1, t % 1)):
                if across * down:
                    luxel = face.light(index, column, row) if callable(face.light) else face.light
                    for channel in range(3):
                        total[channel] += luxel[channel if entity.lit else 0] * across * down * weight
    normal = [sum(entity.axes[axis][row] * face.normal[axis] for axis in range(3)) for row in range(3)]
    total = add_lights([value / 255 for value in total], lighting.lights, place, normal)
    return tuple(min(255, color[channel] * total[channel] * 2) for channel in range(3))


def weigh(alpha, depth):
    return min(max(alpha * alpha * 0.03 / (1e-5 + depth * 1e-7), 1e-2), 3000)


def composite(color, key, veils, order=None):
    if not veils:
        return color, key
    if order:
        for *_, tint, _, alpha in sorted(veils, key=lambda veil: order(*veil[3])):
            color = mixed(color, tint, alpha)
    else:
        clear, total, sums = 1, 0, [0, 0, 0]
        for distance, _, tint, _, alpha in veils:
            weight = alpha * weigh(alpha, distance)
            clear, total = clear * (1 - alpha), total + weight
            sums = [value + channel * weight for value, channel in zip(sums, tint)]
        color = mixed([value / total for value in sums], color, clear)
    return color, (key, *sorted((veil[1] for veil in veils), key=str))


def gather(origin, direction, entities, lighting=STEADY):
    void = float("inf"), None, CLEAR, 0
    solid = pool = void
    veils, reach, stencil = [], dot(direction, direction), 0
    for entity in entities:
        start = [dot(sub(origin, entity.origin), axis) for axis in entity.axes]
        ray = [dot(direction, axis) for axis in entity.axes]
        for face in entity.faces:
            facing = dot(face.normal, ray)
            if facing >= 0:
                continue
            distance = (face.dist - dot(face.normal, start)) / facing
            sky, wet = face.texture.startswith("sky"), face.texture.startswith("*")
            alpha = lighting.alpha(entity, face.texture) if wet else entity.alpha or 1
            best = void if alpha < 1 else pool if wet else solid
            if not 4 < distance < best[0] - 0.01 or not alpha:
                continue
            point = [start[axis] + ray[axis] * distance for axis in range(3)]
            if any(dot(cross(sub(b, a), sub(point, a)), face.normal) > 0
                   for a, b in zip(face.points, face.points[1:] + face.points[:1])):
                continue
            if sky:
                color, key = lighting.sky.color(direction, lighting.time) if lighting.sky else layered(direction, face.texture, lighting.time)
                color = mixed(color, [value * 255 for value in lighting.fog[:3]], lighting.skyfog)
            else:
                place = [origin[axis] + direction[axis] * distance for axis in range(3)]
                shaded = shade(entity, face, point, place, lighting, -distance * reach / facing / 320)
                if not shaded:
                    continue
                color, key = shaded
                if lighting.fog[3]:
                    color = mixed([value * 255 for value in lighting.fog[:3]], color, 2 ** (-lighting.fog[3] * distance * distance * reach))
            hit = distance, (id(entity), id(face), key), color, 0 if sky else entity.bias
            if alpha < 1:
                veils.append((*hit[:3], (0 if wet else entity.layer, entity, face.texture), alpha))
            elif wet:
                pool = hit
            else:
                solid, stencil = hit, int(sky and lighting.sky is not None and not lighting.sky.cubemap)
    distance, key, color, bias = pool if pool[0] < solid[0] - 0.01 else solid
    return distance, key, color, bias, stencil, [veil for veil in veils if veil[0] < distance]


def trace(origin, direction, entities, lighting=STEADY):
    distance, key, color, bias, stencil, veils = gather(origin, direction, entities, lighting)
    color, key = composite(color, key, veils, lighting.order)
    return distance, key, color, bias, stencil


def expect(shot, view, entities, columns, rows, lighting=STEADY, tracer=trace):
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
                hits.append(tracer(eye, ray, entities, lighting))
                if hits[-1][1] != hits[0][1]:
                    break
            else:
                distance, _, color, bias, stencil = hits[0]
                near = min(max(12 / max(slopes), 0.5), 4)
                depth = near * (FAR / distance - 1) / (FAR - near) + bias / distance if distance < float("inf") else 0
                pixels[left + px, top + py] = color, depth, stencil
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


def fragment(texture, glow, atlas, cutout, uv, light_uv, lmofs, styles, weights, light_up):
    color = bilinear(texture, uv[0], uv[1], True)
    if cutout and color[3] < 0.666:
        return None
    taps = 1 if styles >> 8 & 255 == 255 else 2 if styles >> 16 & 255 == 255 else 3
    lights = [bilinear(atlas, light_uv[0] + lmofs * tap, light_uv[1], False) for tap in range(taps)]
    weights = [weights[style] if style < 64 else 1 for style in styles.to_bytes(4, "little")]
    light = [dot(light, weights) + light[3] * weights[3] for light in lights] if taps == 3 else [
        sum(value * weight for value, weight in zip(channel, weights)) for channel in [*zip(*lights)][:3]]
    light = light_up(light)
    alpha = 1 if cutout else color[3]
    extra = bilinear(glow, uv[0], uv[1], True) if glow else (0, 0, 0)
    return [min(1, value * (1 - alpha) + value * light[channel] * 2 * alpha + extra[channel])
            for channel, value in enumerate(color[:3])]


(SOLID, CUTOUT, SOLID_BLEND, CUTOUT_BLEND, LAYERED_SKY, WATER, WATER_BLEND, LIT_WATER, LIT_WATER_BLEND, CUBE_SKY, WINDY_SKY,
 SKY_MASK) = range(12)
DISCARD, REPLACE, MIX, SCALE, SUM, FADE = range(6)
SKY_BIT, VEIL_BIT = 1, 2


class Pixel:
    def __init__(self):
        self.color, self.depth, self.stencil, self.accum, self.reveal = CLEAR, 0, 0, (0, 0, 0, 0), 1

    def passes(self, state, depth):
        test, _, equal, *_ = state[1]
        return not (test and not self.depth <= depth <= 1) and (not equal or self.stencil & equal == equal)

    def merge(self, state, depth, reach, color, alpha=1):
        mixing, (_, write, _, set_, clear) = state
        self.depth = depth if write else self.depth
        self.stencil = (self.stencil | set_) & ~clear
        weight = alpha * weigh(alpha, reach) / 16 if mixing[1] else 0
        tint = *(channel / 255 * weight for channel in color), weight
        self.accum = tuple(a + b for a, b in zip(self.accum, tint)) if mixing[1] == SUM else self.accum
        self.reveal = self.reveal * (1 - alpha) if mixing[2] == FADE else self.reveal
        self.color = {DISCARD: lambda: self.color, REPLACE: lambda: color, MIX: lambda: mixed(self.color, color, alpha),
                      SCALE: lambda: [a * b / 255 for a, b in zip(self.color, color)]}[mixing[0]]()


def cube_sample(image, way):
    size, _, texels = image
    x, y, z = way
    axis = max(range(3), key=lambda axis: abs(way[axis]))
    layer = axis * 2 + (way[axis] < 0)
    across = (-z, z, x, x, x, -x)[layer]
    down = (-y, -y, z, -z, -y, -y)[layer]
    start = layer * (len(texels) // 6)
    return bilinear((size, size, texels[start:start + size * size * 4]), (across / abs(way[axis]) + 1) / 2, (down / abs(way[axis]) + 1) / 2, False)


def sky_fragment(kind, shot, image, front, way):
    way = -way[1], way[2], way[0]
    if kind == LAYERED_SKY:
        length = (way[2] ** 2 + way[0] ** 2 + 9 * way[1] ** 2) ** 0.5
        uv = way[2] / length * 189 / 64, -way[0] / length * 189 / 64
        back, cloud = (bilinear(texture, *(value + shot["clock"] / rate for value in uv), True) for texture, rate in ((image, 16), (front, 8)))
        return [value * (1 - cloud[3]) + other * cloud[3] for value, other in zip(back, cloud[:3])]
    if kind == CUBE_SKY:
        return cube_sample(image, way)[:3]
    *wind, phase = shot["wind"]
    length = dot(way, way) ** 0.5
    base, first, second = (cube_sample(image, [value / length + shift * push for value, push in zip(way, wind)])
                           for shift in (0, phase, phase % 1 - 0.5))
    one, two = first[3] * (1 - abs(phase * 2)), second[3] * abs(phase * 2)
    return [value * (1 - one - two) + a * one + b * two for value, a, b in zip(base[:3], first, second)]


def cover(corners, points, culled=True):
    (ax, ay, az, aw), (bx, by, bz, bw), (cx, cy, cz, cw) = corners
    edges = cross((bx, by, bw), (cx, cy, cw)), cross((cx, cy, cw), (ax, ay, aw)), cross((ax, ay, aw), (bx, by, bw))
    facing = dot((ax, ay, aw), edges[0])
    if facing >= 0 and culled or not facing:
        return
    low, high, bottom, over = -1, 1, -1, 1
    if min(aw, bw, cw) > 0:
        low, high = min(ax / aw, bx / bw, cx / cw), max(ax / aw, bx / bw, cx / cw)
        bottom, over = min(ay / aw, by / bw, cy / cw), max(ay / aw, by / bw, cy / cw)
        if high < -1 or low > 1 or over < -1 or bottom > 1:
            return
    for pixel, (x, y) in points.items():
        if not (low <= x <= high and bottom <= y <= over):
            continue
        weights = [dot(edge, (x, y, 1)) / facing for edge in edges]
        if min(weights) >= 0:
            yield pixel, weights, weights[0] * az + weights[1] * bz + weights[2] * cz


def draw_skybox(shot, state, images, points, pixels):
    view = shot["viewproj"]
    for (front, right, top), name in zip(Skybox.SIDES.values(), shot["skybox"]):
        image = images[name]
        size = image[0]
        corners = []
        for s, t in ((-1, 1), (1, 1), (-1, -1), (1, -1)):
            x, y, z = (front[axis] + right[axis] * s + top[axis] * t for axis in range(3))
            x, y, _, w = (view[row] * x + view[4 + row] * y + view[8 + row] * z for row in range(4))
            corners.append(((x, y, 0, w), ((s + 1) / 2, (1 - t) / 2)))
        for triangle in (corners[:3], corners[1:]):
            for pixel, weights, _ in cover([corner for corner, _ in triangle], points, False):
                if pixels[pixel].passes(state, 0):
                    uv = [sum(weight * place[axis] for weight, (_, place) in zip(weights, triangle)) / sum(weights) for axis in range(2)]
                    color = bilinear(image, *((value * (size - 1) + 0.5) / size for value in uv), True)
                    color = mixed(color[:3], shot["fog"][:3], shot["skyfog"])
                    pixels[pixel].merge(state, 0, 1, [value * 255 for value in color])


MD3, MD5, MD5_HEAVY = 1, 2, 3


def mesh_vertex(data, place, md3):
    if md3:
        *point, tilt, turn = unpack_from("<3H2B", data, place * 8)
        tilt, turn = tilt * 2 * pi / 255, turn * 2 * pi / 255
        return [value - 32768 for value in point], (cos(turn) * sin(tilt), sin(turn) * sin(tilt), cos(tilt))
    x, y, z, _, *normal, _ = unpack_from("<4B4b", data, place * 8)
    return (x, y, z), [max(value / 127, -1) for value in normal]


def facing_light(normal, toward):
    facing = dot(normal, toward)
    return 1 + facing * (13 / 44 if facing < 0 else 1)


def draw_mesh(shot, state, mesh, weapon, buffers, images, points, pixels):
    kind, _, shape, cutout, image, glow, vertices, indices, joints, verts, first, count, *model = mesh
    world, light, alpha, toward, blend, (*poses, limit, bind) = model[:12], model[12:15], model[15], model[16:19], model[19], model[20:]
    view, data, image, glow = shot["viewproj"], buffers[vertices], images[image], images.get(glow)
    order, corners = unpack_from(f"<{count}H", buffers[indices], first * 2), {}
    for index in {*order}:
        if shape < MD5:
            uv = unpack_from("<2f", data, verts + index * 8)
            (old, old_normal), (new, new_normal) = (mesh_vertex(data, pose + index, shape == MD3) for pose in poses)
        else:
            influences = 8 if shape == MD5_HEAVY else 4
            (old, old_normal, uv), (new, new_normal, _) = (
                bone_vertex(data, joints, verts + index * STRIDE[influences], influences, pose, bind) for pose in poses)
        point = mixed(old, new, blend)
        place = [dot(world[row:row + 3], point) + world[row + 3] for row in (0, 4, 8)]
        strength = facing_light(old_normal, toward) * (1 - blend) + facing_light(new_normal, toward) * blend
        corners[index] = ([view[row] * place[0] + view[4 + row] * place[1] + view[8 + row] * place[2] + view[12 + row] for row in range(4)],
                          (*uv, *(min(max(value * strength, 0), limit) for value in light),
                           *sub(place, shot["origin"])))
    for start in range(0, count, 3):
        triangle = [corners[index] for index in order[start:start + 3]]
        for pixel, weights, depth in cover([corner for corner, _ in triangle], points, not kind):
            if weapon:
                depth = 0.7 + 0.3 * depth
            if not pixels[pixel].passes(state, depth):
                continue
            total = sum(weights)
            u, v, *lit = (sum(weight * values[slot] for weight, (_, values) in zip(weights, triangle)) / total for slot in range(8))
            color = bilinear(image, u, v, True)
            if cutout and color[3] < 0.666:
                continue
            extra = bilinear(glow, u, v, True) if glow else (0, 0, 0)
            veil = 1 if cutout else color[3]
            result = [min(1, value * (1 - veil) + value * lit[channel] * veil + extra[channel]) for channel, value in enumerate(color[:3])]
            if shot["fog"][3]:
                result = mixed(shot["fog"], result, 2 ** (-shot["fog"][3] * dot(lit[3:], lit[3:])))
            pixels[pixel].merge(state, depth, 1 / total, [value * 255 for value in result], alpha * (color[3] if shape == MD3 else 1))


def project(view, place):
    return [view[row] * place[0] + view[4 + row] * place[1] + view[8 + row] * place[2] + view[12 + row] for row in range(4)]


def fogged(shot, color, place):
    way = sub(place, shot["origin"])
    return mixed(shot["fog"], color, 2 ** (-shot["fog"][3] * dot(way, way))) if shot["fog"][3] else color


def draw_sprites(shot, state, sprites, points, pixels):
    image, decal, corners = sprites
    width, height = shot["rect"][2:]
    for start in range(0, len(corners), 4):
        for order in ((0, 1, 2), (0, 2, 3)):
            triangle = [corners[start + index] for index in order]
            flat_ = [(x / w, y / w, z / w) for x, y, z, w in (project(shot["viewproj"], corner) for corner in triangle)]
            normal = cross(sub(flat_[1], flat_[0]), sub(flat_[2], flat_[0]))
            slope = max(abs(normal[0]) * 2 / width, abs(normal[1]) * 2 / height) / abs(normal[2])
            bias = decal * (slope + 2 ** (floor(log2(max(z for *_, z in flat_))) - 23))
            for pixel, weights, depth in cover([project(shot["viewproj"], corner) for corner in triangle], points):
                total = sum(weights)
                *place, u, v = (sum(weight * corner[slot] for weight, corner in zip(weights, triangle)) / total for slot in range(5))
                color = bilinear(image, u, v, True)
                if color[3] >= 0.666 and pixels[pixel].passes(state, depth + bias):
                    pixels[pixel].merge(state, depth + bias, 1 / total, [value * 255 for value in fogged(shot, color[:3], place)])


def draw_particles(shot, state, batch, points, pixels):
    size, particles = batch
    slopes, spots = [tan(radians(fov / 2)) for fov in shot["fov"]], shot["rect"][2:]
    for *place, red, green, blue, alpha in particles:
        x, y, z, w = project(shot["viewproj"], place)
        if not 0 <= z <= w:
            continue
        spread = [size * max(1 + w * 0.004, 1.08) / slope for slope in slopes]
        tint = [value * 255 for value in fogged(shot, (red / 255, green / 255, blue / 255), place)]
        for pixel, (across, down) in points.items():
            u, v = (across * w - x) / spread[0], (down * w - y) / spread[1]
            if max(abs(u), abs(v)) > 1 or not pixels[pixel].passes(state, z / w):
                continue
            radius = (u * u + v * v) ** 0.5
            blur = sum(abs(((u + step * 2 * w / spread[0] / spots[0] * (1 - axis)) ** 2 + (v + step * 2 * w / spread[1] / spots[1] * axis) ** 2) ** 0.5
                           - radius) for axis, step in ((0, 1), (1, 1)))
            veiled, round_ = state[0][1] == SUM, state[0][0] != REPLACE
            coverage = min(max((1 - radius) / blur, 0), 1) * alpha / 255 * (0.9 if veiled else 1) if round_ else 1
            pixels[pixel].merge(state, z / w, w, tint, coverage)


def rasterize(path, shot, scene, wanted):
    view = shot["viewproj"]
    left, top, width, height = shot["rect"]
    points = {(x, y): ((x - left + 0.5) / width * 2 - 1, 1 - (y - top + 0.5) / height * 2) for x, y in wanted}
    pixels, weapon = {pixel: Pixel() for pixel in points}, False
    lights, styles, cells = shot.get("lights", ()), shot.get("styles", STEADY.styles), array("I")
    if lights:
        cells.frombytes(path.with_name(f"{path.name}.clusters").read_bytes())
    indices = array("I", path.with_name(f"{path.name}.indices").read_bytes())
    images = {int(name): (*size, path.with_name(f"{path.name}.texture{name}").read_bytes())
              for name, size in shot["sizes"].items() if int(name)}
    buffers = {name: path.with_name(f"{path.name}.mesh{name}").read_bytes() for name in {name for mesh in shot["meshes"] for name in mesh[6:8]}}
    for step, number, _, *state in shot["order"]:
        if step == "weapon":
            weapon = True
        elif step == "resolve":
            for pixel in pixels.values():
                if pixel.passes(state, 0):
                    *tint, total = pixel.accum
                    pixel.merge(state, 0, 1, [min(value / max(total, 1e-6), 1) * 255 for value in tint], 1 - pixel.reveal)
        elif step == "skybox":
            draw_skybox(shot, state, images, points, pixels)
        elif step == "model":
            draw_mesh(shot, state, shot["meshes"][number], weapon, buffers, images, points, pixels)
        elif step == "sprites":
            image, *sprites = shot["sprites"][number]
            draw_sprites(shot, state, (images[image], *sprites), points, pixels)
        elif step == "particles":
            draw_particles(shot, state, shot["points"][number], points, pixels)
        if step != "brush":
            continue
        texture, glow, _, first, count, kind, alpha, bias, *world = shot["draws"][number]
        moved, places = {}, {}
        image, shine = images[texture], images.get(glow)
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
                    moved[index][2] += bias * (kind < LAYERED_SKY or WATER <= kind <= LIT_WATER_BLEND)
            for pixel, weights, depth in cover([moved[index] for index in corners], points):
                if not pixels[pixel].passes(state, depth):
                    continue
                total = sum(weights)
                vertices = [scene["vertices"][index] for index in corners]
                uv = [sum(weight * vertex[3 + axis] for weight, vertex in zip(weights, vertices)) / total for axis in range(4)]
                place = [sum(weight * places[index][axis] for weight, index in zip(weights, corners)) / total for axis in range(3)]
                way = sub(place, shot["origin"])
                if kind == SKY_MASK:
                    pixels[pixel].merge(state, depth, 1 / total, CLEAR)
                    continue
                if kind in (LAYERED_SKY, CUBE_SKY, WINDY_SKY):
                    color = mixed(sky_fragment(kind, shot, image, shine, way), shot["fog"][:3], shot["skyfog"])
                    pixels[pixel].merge(state, depth, 1 / total, [value * 255 for value in color])
                    continue
                corner, *others = (places[index] for index in corners)
                normal = cross(*(sub(other, corner) for other in others))
                length = dot(normal, normal) ** 0.5

                def light_up(light):
                    mask = cluster_mask(shot, cells, pixel, 1 / total) if lights else 0
                    chosen = [lamp for index, lamp in enumerate(lights) if mask >> index & 1]
                    return add_lights(light, chosen, place, [value / length for value in normal])

                light_uv = uv[2:]
                if kind >= WATER:
                    uv = [uv[axis] * 2 + 0.125 * sin(uv[1 - axis] * 2 * pi + shot["clock"]) for axis in range(2)]
                color = bilinear(image, *uv, True)[:3] if kind in (WATER, WATER_BLEND) else fragment(
                    image, shine, scene["atlas"], kind in (CUTOUT, CUTOUT_BLEND), uv, light_uv, *vertices[0][7:], styles, light_up)
                if not color:
                    continue
                if shot["fog"][3]:
                    color = mixed(shot["fog"], color, 2 ** (-shot["fog"][3] * dot(way, way)))
                pixels[pixel].merge(state, depth, 1 / total, [value * 255 for value in color[:3]], alpha)
    return {place: (pixel.color, pixel.depth, pixel.stencil) for place, pixel in pixels.items()}


def read(path, shot):
    if not darwin:
        return None
    width, height = shot["size"]
    rgb, depth = path.with_suffix(".rgb").read_bytes(), array("f")
    depth.frombytes(path.with_suffix(".depth").read_bytes())
    stencil = path.with_suffix(".stencil").read_bytes()
    return lambda x, y: (rgb[((height - 1 - y) * width + x) * 3:][:3], depth[y * width + x], stencil[y * width + x])


def compare(name, wanted, actual, least):
    if len(wanted) < least:
        sys.exit(f"{name}: only {len(wanted)} usable pixels")
    for pixel, (color, depth, stencil) in wanted.items():
        seen, seen_depth, seen_stencil = actual(*pixel)
        if stencil != seen_stencil or max(abs(a - b) for a, b in zip(color, seen)) > 3 or abs(depth - seen_depth) > 2e-5 + depth * 1e-3:
            sys.exit(f"{name}: pixel {pixel} is {tuple(seen)} at depth {seen_depth} in stencil {seen_stencil}, expected {color} at {depth} in {stencil}")
    print(f"{name}: {len(wanted)} pixels match, {len({tuple(color) for color, *_ in wanted.values()})} colors", flush=True)
