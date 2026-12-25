import re
from struct import pack, unpack


WINDOWED_OFFLINE = "+set vid_fullscreen 0 +set sys_update_check 0 +set qtv_api_url http://127.0.0.1:9/"
SIZES = {256: (16, 16), 4096: (64, 64), 32768: (256, 128)}


def pak(files):
    directory = bytearray()
    data = bytearray()
    for name, content in files.items():
        directory += pack("<56sii", name.encode(), len(data) + 12, len(content))
        data += content
    return pack("<4sii", b"PACK", len(data) + 12, len(directory)) + data + directory


def registered(common):
    table = common.read_text(errors="replace").split("pop[] =")[1].split("};")[0]
    return {"maps/e2m1.bsp": level(), "gfx/pop.lmp": pack(">128H", *(int(word, 16) for word in re.findall(r"0x[0-9a-f]{4}", table)))}


def assets(skin=bytes(range(64))):
    chars = bytes(range(256)) * 64
    wad = pack("<4sii", b"WAD2", 1, 12 + len(chars)) + chars
    wad += pack("<iiiB3x16s", 12, len(chars), len(chars), 64, b"conchars")
    sprite = pack("<4siifiiif6i", b"IDSP", 1, 0, 6, 8, 8, 1, 0, 0, 0, -4, 4, 8, 8)
    model = pack("<4si10f8if", b"IDPO", 6, 1, 1, 1, 0, 0, 0, 8, 0, 0, 0, 1, 8, 8, 3, 1, 1, 0, 0, 1)
    model += pack("<i", 0) + skin
    model += pack("<9i4i", 0, 0, 0, 0, 7, 0, 0, 0, 7, 1, 0, 1, 2)
    model += pack("<i4s4s16s", 0, bytes(4), bytes([7, 7, 0, 0]), b"triangle")
    model += bytes([0, 0, 0, 0, 7, 0, 0, 0, 0, 7, 0, 0])
    return {
        "progs/triangle.mdl": model,
        "gfx.wad": wad,
        "gfx/palette.lmp": bytes(range(256)) * 3,
        "gfx/colormap.lmp": chars + pack("<i", 32),
        "gfx/conback.lmp": pack("<ii", 64, 64) + bytes(4096),
        "progs/fixture.spr": sprite + bytes(64),
    }


def colormap():
    return b"".join(bytes(index if index >= 224 else (index + row) % 224 for index in range(256)) for row in range(64))


def miptex(textures):
    if not textures:
        return b""
    offsets, data = [], bytearray()
    for name, pixels in textures.items():
        offsets.append(4 + 4 * len(textures) + len(data))
        width, height = SIZES[len(pixels)]
        size = width * height
        data += pack("<16s6I", name.encode(), width, height, 40, 40 + size, 40 + size * 5 // 4, 40 + size * 21 // 16)
        data += pixels + bytes(size * 21 // 64)
    return pack(f"<{1 + len(offsets)}i", len(offsets), *offsets) + data


def level(textures=None, entities=b'{\n"classname" "worldspawn"\n}\n\0'):
    planes = pack("<4fi", 1, 0, 0, 0, 0)
    node = pack("<i2h6h2H", 0, -2, -1, *[-64] * 3, *[64] * 3, 0, 0)
    leafs = b"".join(pack("<ii6h2H4B", contents, -1, *[-64] * 3, *[64] * 3, *bytes(6)) for contents in (-2, -1))
    lumps = {0: entities, 1: planes, 2: miptex(textures), 5: node, 9: pack("<i2h", 0, -1, -2), 10: leafs,
             14: pack("<9f4i3i", *[-64] * 3, *[64] * 3, *bytes(3), *bytes(4), 1, 0, 0)}
    header, data = pack("<i", 29), bytearray()
    for index in range(15):
        lump = lumps.get(index, b"")
        header += pack("<ii", 124 + len(data), len(lump))
        data += lump + bytes(-len(lump) % 4)
    return header + data


def tga(pixels, width, height=None):
    return pack("<3B9x2H2B", 0, 0, 2, width, height or width, 32, 0x28) + b"".join(bytes((blue, green, red, alpha)) for red, green, blue, alpha in pixels)


def mdl(size, skins, verts, tris, frames, scale, origin, flags=0):
    def box(name, pose):
        low, high = ([pick(vertex[axis] for vertex in pose) for axis in range(3)] for pick in (min, max))
        return bytes((*low, 0, *high, 0)) + pack("<16s", name)

    counts = len(skins), *size, len(verts), len(tris), len(frames)
    data = pack("<4si10f8if", b"IDPO", 6, *scale, *origin, 64, 0, 0, 0, *counts, 0, flags, 1)
    for skin in skins:
        data += pack("<i", 0) + skin if isinstance(skin, bytes) else pack(f"<2i{len(skin)}f", 1, len(skin), *[0.1] * len(skin)) + b"".join(skin)
    data += b"".join(pack("<3i", *vert) for vert in verts) + b"".join(pack("<4i", *tri) for tri in tris)
    for index, (interval, poses) in enumerate(frames):
        if interval:
            data += pack("<2i", 1, len(poses)) + bytes(8) + pack(f"<{len(poses)}f", *[interval] * len(poses))
        else:
            data += pack("<i", 0)
        for pose in poses:
            data += box(b"pose%d" % index, pose) + b"".join(bytes(vertex) for vertex in pose)
    return data


def md3(surfaces):
    count, body = len(surfaces[0][3]), b""
    for name, tris, uvs, poses in surfaces:
        parts = [b"".join(pack("<3i", *tri) for tri in tris), b"".join(pack("<2f", *uv) for uv in uvs),
                 b"".join(pack("<3h2B", *vertex) for pose in poses for vertex in pose)]
        places = [108 + sum(map(len, parts[:index])) for index in range(4)]
        body += pack("<4s64s10i", b"IDP3", name.encode(), 0, count, 0, len(uvs), len(tris), places[0], places[0], *places[1:]) + b"".join(parts)
    return pack("<4si64s9i", b"IDP3", 15, b"replacement", 0, count, 0, len(surfaces), 0, 108, 108, 108, 108 + len(body)) + body


def lmp(pixels, width):
    return pack("<ii", width, len(pixels) // width) + pixels


def progs(models=(b"progs/player.mdl",), numbers=None):
    numbers = numbers or {}
    names = [b"", b"classname", b"mapname", b"worldspawn", b"message", *models, *numbers]
    strings = b"\0".join(names) + b"\0"
    _, classname, mapname, worldspawn, message, *others = (strings.index(name + b"\0") for name in names)
    precached, defined = others[:len(models)], others[len(models):]
    address, store_string, store_field, call, precache_model = 30, 33, 37, 52, -20
    globals_ = [82 <= index < 92 for index in range(128)]
    globals_[88] = 4
    globals_[92:94] = 50, 0x3f800000
    globals_[100] = 3
    globals_[101:101 + len(precached)] = precached
    first = 101 + len(precached)
    globals_[first:first + len(numbers)] = (unpack("<i", pack("<f", value))[0] for value in numbers.values())
    code = [(0, 0, 0, 0), (0, 0, 0, 0)]
    for index in range(len(precached)):
        code += (store_string, 101 + index, 4, 0), (call, 100, 0, 0)
    arm = len(code) + 1
    code += (0, 0, 0, 0), (address, 28, 92, 94), (store_field, 93, 94, 0), (0, 0, 0, 0)
    sections = [
        (len(code), b"".join(pack("<H3h", *statement) for statement in code)),
        (2 + len(defined), bytes(8) + pack("<HHi", 0x8001, 34, mapname) + b"".join(pack("<HHi", 2, first + index, name) for index, name in enumerate(defined))),
        (3, bytes(8) + pack("<HHiHHi", 1, 28, classname, 1, 99, message)),
        (5, b"".join(pack("<7i8x", first, 0, 0, 0, name, 0, 0) for first, name in
                     ((0, 0), (1, 0), (2, worldspawn), (precache_model, 0), (arm, 0)))),
        (len(strings), strings + bytes(-len(strings) % 4)),
        (128, pack("<128i", *globals_[:128])),
    ]
    header, data = pack("<ii", 6, 5927), bytearray()
    for count, section in sections:
        header += pack("<ii", 60 + len(data), count)
        data += section
    return header + pack("<i", 105) + data
