from math import pi, sin
from struct import pack


def sine(rate, hz, count):
    return [round(16000 * sin(2 * pi * hz * index / rate)) for index in range(count)]


def wav(hz, rate=22050, count=11025):
    data = pack(f"<{count}h", *sine(max(rate, 1), hz, count))
    return (pack("<4si4s", b"RIFF", len(data) + 36, b"WAVE") + pack("<4sihhiihh", b"fmt ", 16, 1, 1, rate, 0, 2, 16)
            + pack("<4si", b"data", len(data)) + data)


def bits(*fields):
    text = "".join(f"{value:0{width}b}" for value, width in fields)
    return int(text.ljust(-len(text) // 8 * -8, "0"), 2).to_bytes(-(-len(text) // 8), "big")


def mp3(line, frames=20):
    pairs = line // 2
    out = bytearray()
    for frame in range(frames):
        side = [(0, 18)]
        main = []
        for granule in range(2):
            negative = (frame * 2 + granule) // 2 % 2
            side += [(pairs + 3, 12), (pairs + 1, 9), (208, 8), (0, 5)] + [(1, 5)] * 3 + [(0, 10)]
            main += [(2 ** pairs - 1, pairs), (1, 2), (negative, 1)]
        body = b"\xff\xfb\x90\xc0" + bits(*side) + bits(*main)
        out += body.ljust(417, b"\0")
    return bytes(out)


def mod():
    sample = bytes(round(100 * sin(2 * pi * index / 16)) & 255 for index in range(32))
    header = b"tone".ljust(20, b"\0") + b"tone".ljust(22, b"\0") + pack(">HBBHH", 16, 0, 64, 0, 16)
    header += pack(">22xHBBHH", 0, 0, 0, 0, 1) * 30 + bytes([1, 127]) + bytes(128) + b"M.K."
    return header + (pack(">HBB", 428, 0x10, 0)).ljust(1024, b"\0") + sample


def index(value):
    out = bytearray([value & 0x3f | (0x40 if value > 0x3f else 0)])
    value >>= 6
    while value:
        out.append(value & 0x7f | (0x80 if value > 0x7f else 0))
        value >>= 7
    return bytes(out)


def umx(kind, content):
    names = kind + b"\0" + bytes(4)
    data = index(0) + index(0) + index(len(content)) + content
    start = 64 + len(names)
    exports = index(0) + index(0) + bytes(4) + index(0) + bytes(4) + index(len(data)) + index(start)
    header = pack("<Ii7i", 0x9e2a83c1, 61, 0, 1, 64, 1, start + len(data), 0, 64)
    return header.ljust(64, b"\0") + names + data + exports.ljust(64, b"\0")
