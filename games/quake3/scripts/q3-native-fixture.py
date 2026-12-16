#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 QL on Mac contributors
"""Generate and audit a zero-retail synthetic Quake III Arena fixture."""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import struct
import sys
import zipfile
from pathlib import Path
from typing import Dict, List, Optional, Sequence, Tuple

BSP_IDENT = 0x50534249
BSP_VERSION = 46
HEADER_LUMPS = 17

LUMP_ENTITIES = 0
LUMP_SHADERS = 1
LUMP_PLANES = 2
LUMP_NODES = 3
LUMP_LEAFS = 4
LUMP_LEAFSURFACES = 5
LUMP_LEAFBRUSHES = 6
LUMP_MODELS = 7
LUMP_BRUSHES = 8
LUMP_BRUSHSIDES = 9
LUMP_DRAWVERTS = 10
LUMP_DRAWINDEXES = 11
LUMP_FOGS = 12
LUMP_SURFACES = 13
LUMP_LIGHTMAPS = 14
LUMP_LIGHTGRID = 15
LUMP_VISIBILITY = 16

CONTENTS_SOLID = 0x1
CONTENTS_FOG = 0x40
SURF_SKY = 0x4
SURF_NOIMPACT = 0x10
SURF_NOMARKS = 0x20
SURF_NOLIGHTMAP = 0x400
SURF_NONSOLID = 0x4000
SURF_NODLIGHT = 0x20000

MST_PLANAR = 1
MST_FLARE = 4

VM_MAGIC_VER2 = 0x12721445

ZIP_FIXED_TIME = (2026, 1, 1, 0, 0, 0)

COMPILED_QVM_ORIGINS: Dict[str, str] = {
    "vm/qagame.qvm": "compiled:ioq3/code/game",
    "vm/cgame.qvm": "compiled:ioq3/code/cgame",
    "vm/ui.qvm": "compiled:ioq3/code/q3_ui",
}

PROCEDURAL_ORIGIN = "procedural:scripts/q3-native-fixture.py"
VMTEST_ORIGIN = "compiled:tests/q3vm/vmtest.c"

GLYPH_5X7: Dict[str, Tuple[str, ...]] = {
    " ": (".....", ".....", ".....", ".....", ".....", ".....", "....."),
    "!": ("..#..", "..#..", "..#..", "..#..", "..#..", ".....", "..#.."),
    "\"": (".#.#.", ".#.#.", ".....", ".....", ".....", ".....", "....."),
    "#": (".#.#.", "#####", ".#.#.", ".#.#.", "#####", ".#.#.", "....."),
    "$": ("..#..", ".####", "#.#..", ".###.", "..#.#", "####.", "..#.."),
    "%": ("##..#", "##.#.", "..#..", ".#...", "#.##.", "..##.", "....."),
    "&": (".##..", "#..#.", ".##..", "#.#.#", "#..#.", ".##.#", "....."),
    "'": ("..#..", "..#..", ".....", ".....", ".....", ".....", "....."),
    "(": ("...#.", "..#..", ".#...", ".#...", ".#...", "..#..", "...#."),
    ")": (".#...", "..#..", "...#.", "...#.", "...#.", "..#..", ".#..."),
    "*": (".....", "#.#.#", ".###.", "#####", ".###.", "#.#.#", "....."),
    "+": (".....", "..#..", "..#..", "#####", "..#..", "..#..", "....."),
    ",": (".....", ".....", ".....", ".....", "..#..", "..#..", ".#..."),
    "-": (".....", ".....", ".....", "#####", ".....", ".....", "....."),
    ".": (".....", ".....", ".....", ".....", ".....", "..#..", "..#.."),
    "/": ("....#", "...#.", "...#.", "..#..", ".#...", ".#...", "#...."),
    "0": (".###.", "#...#", "#..##", "#.#.#", "##..#", "#...#", ".###."),
    "1": ("..#..", ".##..", "..#..", "..#..", "..#..", "..#..", ".###."),
    "2": (".###.", "#...#", "....#", "..##.", ".#...", "#....", "#####"),
    "3": ("####.", "....#", "....#", ".###.", "....#", "....#", "####."),
    "4": ("...#.", "..##.", ".#.#.", "#..#.", "#####", "...#.", "...#."),
    "5": ("#####", "#....", "####.", "....#", "....#", "#...#", ".###."),
    "6": (".###.", "#....", "####.", "#...#", "#...#", "#...#", ".###."),
    "7": ("#####", "....#", "...#.", "..#..", ".#...", ".#...", ".#..."),
    "8": (".###.", "#...#", "#...#", ".###.", "#...#", "#...#", ".###."),
    "9": (".###.", "#...#", "#...#", ".####", "....#", "....#", ".###."),
    ":": (".....", "..#..", "..#..", ".....", "..#..", "..#..", "....."),
    ";": (".....", "..#..", "..#..", ".....", "..#..", "..#..", ".#..."),
    "<": ("...#.", "..#..", ".#...", "#....", ".#...", "..#..", "...#."),
    "=": (".....", ".....", "#####", ".....", "#####", ".....", "....."),
    ">": (".#...", "..#..", "...#.", "....#", "...#.", "..#..", ".#..."),
    "?": (".###.", "#...#", "....#", "..##.", "..#..", ".....", "..#.."),
    "@": (".###.", "#...#", "#.###", "#.#.#", "#.###", "#....", ".###."),
    "A": (".###.", "#...#", "#...#", "#####", "#...#", "#...#", "#...#"),
    "B": ("####.", "#...#", "#...#", "####.", "#...#", "#...#", "####."),
    "C": (".###.", "#...#", "#....", "#....", "#....", "#...#", ".###."),
    "D": ("####.", "#...#", "#...#", "#...#", "#...#", "#...#", "####."),
    "E": ("#####", "#....", "#....", "####.", "#....", "#....", "#####"),
    "F": ("#####", "#....", "#....", "####.", "#....", "#....", "#...."),
    "G": (".###.", "#...#", "#....", "#.###", "#...#", "#...#", ".###."),
    "H": ("#...#", "#...#", "#...#", "#####", "#...#", "#...#", "#...#"),
    "I": (".###.", "..#..", "..#..", "..#..", "..#..", "..#..", ".###."),
    "J": ("..###", "...#.", "...#.", "...#.", "#..#.", "#..#.", ".##.."),
    "K": ("#...#", "#..#.", "#.#..", "##...", "#.#..", "#..#.", "#...#"),
    "L": ("#....", "#....", "#....", "#....", "#....", "#....", "#####"),
    "M": ("#...#", "##.##", "#.#.#", "#.#.#", "#...#", "#...#", "#...#"),
    "N": ("#...#", "##..#", "#.#.#", "#..##", "#...#", "#...#", "#...#"),
    "O": (".###.", "#...#", "#...#", "#...#", "#...#", "#...#", ".###."),
    "P": ("####.", "#...#", "#...#", "####.", "#....", "#....", "#...."),
    "Q": (".###.", "#...#", "#...#", "#...#", "#.#.#", "#..#.", ".##.#"),
    "R": ("####.", "#...#", "#...#", "####.", "#.#..", "#..#.", "#...#"),
    "S": (".####", "#....", "#....", ".###.", "....#", "....#", "####."),
    "T": ("#####", "..#..", "..#..", "..#..", "..#..", "..#..", "..#.."),
    "U": ("#...#", "#...#", "#...#", "#...#", "#...#", "#...#", ".###."),
    "V": ("#...#", "#...#", "#...#", "#...#", "#...#", ".#.#.", "..#.."),
    "W": ("#...#", "#...#", "#...#", "#.#.#", "#.#.#", "##.##", "#...#"),
    "X": ("#...#", "#...#", ".#.#.", "..#..", ".#.#.", "#...#", "#...#"),
    "Y": ("#...#", "#...#", ".#.#.", "..#..", "..#..", "..#..", "..#.."),
    "Z": ("#####", "....#", "...#.", "..#..", ".#...", "#....", "#####"),
    "[": (".###.", ".#...", ".#...", ".#...", ".#...", ".#...", ".###."),
    "\\": ("#....", ".#...", ".#...", "..#..", "...#.", "...#.", "....#"),
    "]": (".###.", "...#.", "...#.", "...#.", "...#.", "...#.", ".###."),
    "^": ("..#..", ".#.#.", "#...#", ".....", ".....", ".....", "....."),
    "_": (".....", ".....", ".....", ".....", ".....", ".....", "#####"),
    "`": (".#...", "..#..", ".....", ".....", ".....", ".....", "....."),
    "{": ("..##.", ".#...", ".#...", "#....", ".#...", ".#...", "..##."),
    "|": ("..#..", "..#..", "..#..", "..#..", "..#..", "..#..", "..#.."),
    "}": (".##..", "...#.", "...#.", "....#", "...#.", "...#.", ".##.."),
    "~": (".....", ".....", ".#.#.", "#.#.#", ".....", ".....", "....."),
}


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def encode_tga_rgba(width: int, height: int, pixels: bytes) -> bytes:
    if len(pixels) != width * height * 4:
        raise ValueError("pixel buffer size mismatch")
    header = struct.pack(
        "<BBBHHBHHHHBB",
        0,
        0,
        2,
        0,
        0,
        0,
        0,
        0,
        width,
        height,
        32,
        0x08,
    )
    bgra = bytearray(len(pixels))
    row_bytes = width * 4
    for y in range(height):
        src_row = (height - 1 - y) * row_bytes
        dst_row = y * row_bytes
        for x in range(0, row_bytes, 4):
            s = src_row + x
            d = dst_row + x
            bgra[d] = pixels[s + 2]
            bgra[d + 1] = pixels[s + 1]
            bgra[d + 2] = pixels[s]
            bgra[d + 3] = pixels[s + 3]
    return header + bytes(bgra)


def make_floor_tga() -> bytes:
    w = h = 128
    buf = bytearray(w * h * 4)
    for y in range(h):
        for x in range(w):
            tx = (x // 32) & 1
            ty = (y // 32) & 1
            seam = (x % 32 == 0) or (y % 32 == 0)
            if seam:
                r, g, b = 52, 56, 62
            elif tx ^ ty:
                r, g, b = 148, 152, 160
            else:
                r, g, b = 112, 118, 126
            idx = (y * w + x) * 4
            buf[idx : idx + 4] = bytes((r, g, b, 255))
    return encode_tga_rgba(w, h, bytes(buf))


def make_wall_tga() -> bytes:
    w = h = 128
    buf = bytearray(w * h * 4)
    for y in range(h):
        row = y // 16
        offset = 16 if (row & 1) else 0
        for x in range(w):
            mortar = (y % 16 == 0) or (((x + offset) % 32) == 0)
            if mortar:
                r, g, b = 64, 58, 52
            else:
                shade = ((x + y) & 15) * 2
                r = 132 + shade
                g = 116 + shade
                b = 98 + shade
            idx = (y * w + x) * 4
            buf[idx : idx + 4] = bytes((r, g, b, 255))
    return encode_tga_rgba(w, h, bytes(buf))


def make_sky_clouds_tga() -> bytes:
    w = h = 128
    buf = bytearray(w * h * 4)
    for y in range(h):
        for x in range(w):
            u = (x / w) * 2.0 * math.pi
            v = (y / h) * 2.0 * math.pi
            wave = 0.5 + 0.25 * math.sin(u * 2.0 + v) + 0.25 * math.cos(v * 3.0 - u)
            r = int(42 + wave * 110)
            g = int(76 + wave * 124)
            b = int(148 + wave * 96)
            idx = (y * w + x) * 4
            buf[idx : idx + 4] = bytes((r, g, b, 255))
    return encode_tga_rgba(w, h, bytes(buf))


def make_flare_tga() -> bytes:
    w = h = 64
    buf = bytearray(w * h * 4)
    cx = (w - 1) * 0.5
    cy = (h - 1) * 0.5
    radius = w * 0.5
    for y in range(h):
        for x in range(w):
            dx = (x - cx) / radius
            dy = (y - cy) / radius
            d = math.sqrt(dx * dx + dy * dy)
            glow = max(0.0, 1.0 - d)
            intensity = glow * glow
            r = int(min(255, round(255 * intensity)))
            g = int(min(255, round(224 * intensity)))
            b = int(min(255, round(160 * intensity)))
            a = int(min(255, round(255 * intensity)))
            idx = (y * w + x) * 4
            buf[idx : idx + 4] = bytes((r, g, b, a))
    return encode_tga_rgba(w, h, bytes(buf))


def make_crosshair_tga() -> bytes:
    w = h = 64
    buf = bytearray(w * h * 4)
    cx = w // 2
    cy = h // 2
    for y in range(h):
        for x in range(w):
            dx = abs(x - cx)
            dy = abs(y - cy)
            arm = ((dx <= 1 and 5 <= dy <= 16) or (dy <= 1 and 5 <= dx <= 16))
            dot = (dx <= 1 and dy <= 1)
            if arm or dot:
                idx = (y * w + x) * 4
                buf[idx : idx + 4] = bytes((80, 255, 120, 255))
    return encode_tga_rgba(w, h, bytes(buf))


def make_backtile_tga() -> bytes:
    w = h = 64
    buf = bytearray(w * h * 4)
    for y in range(h):
        for x in range(w):
            diag = ((x + y) // 8) & 1
            r, g, b = (64, 76, 98) if diag else (54, 66, 88)
            idx = (y * w + x) * 4
            buf[idx : idx + 4] = bytes((r, g, b, 255))
    return encode_tga_rgba(w, h, bytes(buf))


def make_menuback_tga() -> bytes:
    w = h = 64
    buf = bytearray(w * h * 4)
    for y in range(h):
        for x in range(w):
            diag = ((x + y) // 16) & 1
            r, g, b = (16, 18, 24) if diag else (12, 14, 20)
            idx = (y * w + x) * 4
            buf[idx : idx + 4] = bytes((r, g, b, 255))
    return encode_tga_rgba(w, h, bytes(buf))


def make_bigchars_tga() -> bytes:
    w = h = 256
    buf = bytearray(w * h * 4)
    for code in range(32, 127):
        ch = chr(code)
        key = ch.upper() if "a" <= ch <= "z" else ch
        rows = GLYPH_5X7.get(key)
        if rows is None:
            continue
        cell_x = (code % 16) * 16
        cell_y = (code // 16) * 16
        ox = cell_x + 3
        oy = cell_y + 1
        for gy, row in enumerate(rows):
            for gx, pixel in enumerate(row):
                if pixel != "#":
                    continue
                for sy in range(2):
                    for sx in range(2):
                        px = ox + gx * 2 + sx
                        py = oy + gy * 2 + sy
                        idx = (py * w + px) * 4
                        buf[idx : idx + 4] = bytes((255, 255, 255, 255))
    return encode_tga_rgba(w, h, bytes(buf))


def make_skybox_face_tga(rgb: Tuple[int, int, int]) -> bytes:
    w = h = 32
    buf = bytearray(w * h * 4)
    r0, g0, b0 = rgb
    for y in range(h):
        shade = int((1.0 - y / float(h)) * 18.0)
        for x in range(w):
            r = min(255, r0 + shade)
            g = min(255, g0 + shade)
            b = min(255, b0 + shade)
            idx = (y * w + x) * 4
            buf[idx : idx + 4] = bytes((r, g, b, 255))
    return encode_tga_rgba(w, h, bytes(buf))


def make_procedural_md3(
    model_name: str,
    shader_name: str,
    half: float = 16.0,
    tags: Sequence[Tuple[str, Tuple[float, float, float]]] = (),
) -> bytes:
    md3_ident = 0x33504449
    md3_version = 15
    corners = (
        (-half, -half, -half),
        (half, -half, -half),
        (half, half, -half),
        (-half, half, -half),
        (-half, -half, half),
        (half, -half, half),
        (half, half, half),
        (-half, half, half),
    )
    tris = (
        (0, 2, 1), (0, 3, 2),
        (4, 5, 6), (4, 6, 7),
        (0, 1, 5), (0, 5, 4),
        (1, 2, 6), (1, 6, 5),
        (2, 3, 7), (2, 7, 6),
        (3, 0, 4), (3, 4, 7),
    )
    sts = (
        (0.0, 0.0), (1.0, 0.0), (1.0, 1.0), (0.0, 1.0),
        (0.0, 0.0), (1.0, 0.0), (1.0, 1.0), (0.0, 1.0),
    )
    num_verts = len(corners)
    num_tris = len(tris)

    surf_hdr_size = 108
    ofs_shaders = surf_hdr_size
    shaders_bytes = struct.pack("<64si", shader_name.encode("ascii")[:63], 0)
    ofs_tris = ofs_shaders + len(shaders_bytes)
    tris_bytes = b"".join(struct.pack("<3I", a, b, c) for a, b, c in tris)
    ofs_st = ofs_tris + len(tris_bytes)
    st_bytes = b"".join(struct.pack("<2f", u, v) for u, v in sts)
    ofs_xyz = ofs_st + len(st_bytes)
    xyz_bytes = b"".join(
        struct.pack("<3hh", int(round(x * 64.0)), int(round(y * 64.0)), int(round(z * 64.0)), 0)
        for x, y, z in corners
    )
    surf_end = ofs_xyz + len(xyz_bytes)
    surf_hdr = struct.pack(
        "<i64s5i5I",
        md3_ident,
        b"q3m_cube",
        0,
        1,
        1,
        num_verts,
        num_tris,
        ofs_tris,
        ofs_shaders,
        ofs_st,
        ofs_xyz,
        surf_end,
    )
    surface_bytes = surf_hdr + shaders_bytes + tris_bytes + st_bytes + xyz_bytes

    hdr_size = 108
    frame_bytes = struct.pack(
        "<3f3f3ff16s",
        -half, -half, -half,
        half, half, half,
        0.0, 0.0, 0.0,
        half * math.sqrt(3.0),
        b"idle",
    )
    tags_bytes = b"".join(
        struct.pack(
            "<64s12f",
            tname.encode("ascii")[:63],
            torg[0], torg[1], torg[2],
            1.0, 0.0, 0.0,
            0.0, 1.0, 0.0,
            0.0, 0.0, 1.0,
        )
        for tname, torg in tags
    )
    ofs_frames = hdr_size
    ofs_tags = ofs_frames + len(frame_bytes)
    ofs_surfaces = ofs_tags + len(tags_bytes)
    ofs_end = ofs_surfaces + len(surface_bytes)
    header = struct.pack(
        "<ii64sI4i4I",
        md3_ident,
        md3_version,
        model_name.encode("ascii")[:63],
        0,
        1,
        len(tags),
        1,
        0,
        ofs_frames,
        ofs_tags,
        ofs_surfaces,
        ofs_end,
    )
    return header + frame_bytes + tags_bytes + surface_bytes


def make_player_animation_cfg() -> bytes:
    lines = ["sex m", "footsteps normal", ""]
    for _ in range(32):
        lines.append("0\t1\t0\t15")
    return ("\n".join(lines) + "\n").encode("ascii")


def make_player_skin(shader_name: str, extra_tags: Sequence[str] = ()) -> bytes:
    lines = [f"q3m_cube,{shader_name}"]
    for tag in extra_tags:
        lines.append(f"{tag},")
    return ("\n".join(lines) + "\n").encode("ascii")


def make_minimal_roq() -> bytes:
    header = struct.pack("<HIH", 0x1084, 0xFFFFFFFF, 30)
    quad_info_payload = struct.pack("<HHHH", 64, 64, 8, 4)
    quad_info_chunk = struct.pack("<HIH", 0x1001, len(quad_info_payload), 0) + quad_info_payload

    vq2_entries = bytes(
        [
            40, 40, 40, 40, 128, 128,
            210, 210, 210, 210, 100, 165,
        ]
    )
    vq4_entries = bytes([0, 0, 0, 0, 1, 1, 1, 1])
    codebook_payload = vq2_entries + vq4_entries
    codebook_flags = (2 << 8) | 2
    codebook_chunk = struct.pack("<HIH", 0x1002, len(codebook_payload), codebook_flags) + codebook_payload

    frame_a = bytearray()
    frame_b = bytearray()
    for group in range(8):
        frame_a.extend(struct.pack("<H", 0xAAAA))
        frame_b.extend(struct.pack("<H", 0xAAAA))
        for cell in range(8):
            frame_a.append((group + cell) & 1)
            frame_b.append((group + cell + 1) & 1)
    chunk_a = struct.pack("<HIH", 0x1011, len(frame_a), 0) + bytes(frame_a)
    chunk_b = struct.pack("<HIH", 0x1011, len(frame_b), 0) + bytes(frame_b)

    eof_chunk = struct.pack("<HIH", 0x1084, 0, 0)
    return header + quad_info_chunk + codebook_chunk + chunk_a + chunk_b + eof_chunk


def make_shader_script() -> bytes:
    script = """textures/q3m/floor
{
	{
		map $lightmap
		rgbGen identity
	}
	{
		map textures/q3m/floor.tga
		blendFunc GL_DST_COLOR GL_ZERO
		rgbGen identity
	}
}

textures/q3m/wall
{
	{
		map $lightmap
		rgbGen identity
	}
	{
		map textures/q3m/wall.tga
		blendFunc GL_DST_COLOR GL_ZERO
		rgbGen identity
	}
}

textures/q3m/sky
{
	surfaceparm noimpact
	surfaceparm nolightmap
	surfaceparm sky
	skyparms env/q3m_sky 512 -
	{
		map textures/q3m/sky_clouds.tga
		blendFunc GL_SRC_ALPHA GL_ONE_MINUS_SRC_ALPHA
		tcMod scale 2 2
		tcMod scroll 0.02 0.01
	}
}

textures/q3m/fog
{
	surfaceparm trans
	surfaceparm nonsolid
	surfaceparm fog
	surfaceparm nolightmap
	fogparms ( 0.25 0.45 0.55 ) 384
}

textures/q3m/portal
{
	surfaceparm nolightmap
	surfaceparm nodlight
	portal
	{
		map textures/q3m/wall.tga
		blendFunc GL_ONE GL_ONE_MINUS_SRC_ALPHA
		depthWrite
	}
}

textures/q3m/flare
{
	surfaceparm trans
	surfaceparm nonsolid
	surfaceparm nolightmap
	cull none
	{
		map textures/q3m/flare.tga
		blendFunc GL_ONE GL_ONE
		rgbGen vertex
	}
}

flareShader
{
	cull none
	{
		map textures/q3m/flare.tga
		blendFunc GL_ONE GL_ONE
		rgbGen vertex
	}
}

textures/q3m/cinematic
{
	surfaceparm nolightmap
	{
		videoMap video/q3m_test.roq
		rgbGen identity
	}
}

textures/q3m/pillar
{
	{
		map textures/q3m/wall.tga
		rgbGen lightingDiffuse
	}
}

console
{
	nopicmip
	nomipmaps
	{
		map gfx/2d/backtile.tga
		rgbGen identity
	}
}

menuback
{
	nopicmip
	nomipmaps
	{
		map gfx/2d/menuback.tga
		rgbGen identity
	}
}

menubacknologo
{
	nopicmip
	nomipmaps
	{
		map gfx/2d/menuback.tga
		rgbGen identity
	}
}

gfx/2d/bigchars
{
	nopicmip
	nomipmaps
	{
		map gfx/2d/bigchars.tga
		blendFunc GL_SRC_ALPHA GL_ONE_MINUS_SRC_ALPHA
		rgbGen vertex
	}
}

gfx/2d/crosshaira
{
	nopicmip
	nomipmaps
	{
		map gfx/2d/crosshaira.tga
		blendFunc GL_SRC_ALPHA GL_ONE_MINUS_SRC_ALPHA
		rgbGen identity
	}
}
"""
    return script.encode("ascii")


def make_shaderx_script() -> bytes:
    script = """textures/q3m/screenmap
{
	surfaceparm nolightmap
	{
		screenMap textures/q3m/wall.tga
		rgbGen identity
	}
}
"""
    return script.encode("ascii")


def make_default_cfg() -> bytes:
    cfg = """unbindall
set bot_enable 0
set g_gametype 0
set fraglimit 20
set timelimit 0
"""
    return cfg.encode("ascii")


def vec_sub(a: Tuple[float, float, float], b: Tuple[float, float, float]) -> Tuple[float, float, float]:
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def vec_cross(a: Tuple[float, float, float], b: Tuple[float, float, float]) -> Tuple[float, float, float]:
    return (
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
    )


def vec_dot(a: Tuple[float, float, float], b: Tuple[float, float, float]) -> float:
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


def make_lightmap_atlas(warm: bool = True) -> bytes:
    w = h = 128
    buf = bytearray(w * h * 3)
    for y in range(h):
        for x in range(w):
            dx = (x - 63.5) / 64.0
            dy = (y - 63.5) / 64.0
            dist = math.sqrt(dx * dx + dy * dy)
            spot = max(0.35, 1.0 - 0.55 * dist)
            if warm:
                r = int(min(255, round(240 * spot)))
                g = int(min(255, round(182 * spot)))
                b = int(min(255, round(112 * spot)))
            else:
                r = int(min(255, round(225 * spot)))
                g = int(min(255, round(212 * spot)))
                b = int(min(255, round(192 * spot)))
            idx = (y * w + x) * 3
            buf[idx] = r
            buf[idx + 1] = g
            buf[idx + 2] = b
    return bytes(buf)


def build_q3m_box_bsp() -> bytes:
    shaders: List[Tuple[str, int, int]] = [
        ("textures/q3m/floor", 0, CONTENTS_SOLID),
        ("textures/q3m/wall", 0, CONTENTS_SOLID),
        ("textures/q3m/sky", SURF_SKY | SURF_NOIMPACT | SURF_NOMARKS | SURF_NOLIGHTMAP, CONTENTS_SOLID),
        ("textures/q3m/fog", SURF_NONSOLID | SURF_NOLIGHTMAP, CONTENTS_FOG),
        ("textures/q3m/portal", SURF_NOLIGHTMAP | SURF_NODLIGHT, CONTENTS_SOLID),
        ("textures/q3m/flare", SURF_NONSOLID | SURF_NOLIGHTMAP, 0),
        ("textures/q3m/cinematic", SURF_NOLIGHTMAP, CONTENTS_SOLID),
    ]

    planes: List[Tuple[Tuple[float, float, float], float]] = []
    brushsides: List[Tuple[int, int]] = []
    brushes: List[Tuple[int, int, int]] = []

    def add_plane(normal: Tuple[float, float, float], dist: float) -> int:
        idx = len(planes)
        planes.append((normal, float(dist)))
        return idx

    def add_axial_brush(
        mins: Tuple[float, float, float],
        maxs: Tuple[float, float, float],
        shader_num: int,
    ) -> int:
        first_side = len(brushsides)
        side_defs = (
            ((-1.0, 0.0, 0.0), -mins[0]),
            ((1.0, 0.0, 0.0), maxs[0]),
            ((0.0, -1.0, 0.0), -mins[1]),
            ((0.0, 1.0, 0.0), maxs[1]),
            ((0.0, 0.0, -1.0), -mins[2]),
            ((0.0, 0.0, 1.0), maxs[2]),
        )
        for normal, dist in side_defs:
            pnum = add_plane(normal, dist)
            brushsides.append((pnum, shader_num))
        bnum = len(brushes)
        brushes.append((first_side, 6, shader_num))
        return bnum

    add_axial_brush((-288.0, -288.0, -32.0), (288.0, 288.0, 0.0), 0)
    add_axial_brush((-288.0, -288.0, 256.0), (288.0, 288.0, 288.0), 2)
    add_axial_brush((-288.0, -256.0, 0.0), (-256.0, 256.0, 256.0), 1)
    add_axial_brush((256.0, -256.0, 0.0), (288.0, 256.0, 256.0), 1)
    add_axial_brush((-256.0, -288.0, 0.0), (256.0, -256.0, 256.0), 1)
    add_axial_brush((-256.0, 256.0, 0.0), (256.0, 288.0, 256.0), 1)
    fog_brush_idx = add_axial_brush((64.0, -256.0, 0.0), (256.0, 256.0, 48.0), 3)
    world_brush_count = len(brushes)

    sub1_brush_idx = add_axial_brush((-8.0, -8.0, -8.0), (8.0, 8.0, 8.0), 1)
    sub2_brush_idx = add_axial_brush((-8.0, -8.0, -8.0), (8.0, 8.0, 8.0), 1)

    split_plane_idx = add_plane((0.0, 0.0, 1.0), 128.0)

    drawverts: List[Tuple[Tuple[float, float, float], Tuple[float, float], Tuple[float, float], Tuple[float, float, float], Tuple[int, int, int, int]]] = []
    drawindexes: List[int] = []
    surfaces: List[bytes] = []

    def add_planar_quad(
        verts_xyz: Sequence[Tuple[float, float, float]],
        uvs: Sequence[Tuple[float, float]],
        lm_uvs: Sequence[Tuple[float, float]],
        normal: Tuple[float, float, float],
        shader_num: int,
        fog_num: int,
        lightmap_num: int,
        color: Tuple[int, int, int, int] = (255, 255, 255, 255),
    ) -> None:
        first_vert = len(drawverts)
        for pos, st, lm in zip(verts_xyz, uvs, lm_uvs):
            drawverts.append((pos, st, lm, normal, color))
        ca = vec_sub(verts_xyz[2], verts_xyz[0])
        ba = vec_sub(verts_xyz[1], verts_xyz[0])
        if vec_dot(vec_cross(ca, ba), normal) >= 0.0:
            quad_indices = (0, 1, 2, 0, 2, 3)
        else:
            quad_indices = (0, 2, 1, 0, 3, 2)
        first_index = len(drawindexes)
        drawindexes.extend(quad_indices)
        lm_w = 128 if lightmap_num >= 0 else 0
        lm_h = 128 if lightmap_num >= 0 else 0
        surfaces.append(
            struct.pack(
                "<12i12f2i",
                shader_num,
                fog_num,
                MST_PLANAR,
                first_vert,
                4,
                first_index,
                6,
                lightmap_num,
                0,
                0,
                lm_w,
                lm_h,
                0.0, 0.0, 0.0,
                1.0, 0.0, 0.0,
                0.0, 1.0, 0.0,
                normal[0], normal[1], normal[2],
                0,
                0,
            )
        )

    def add_tiled_quad(
        origin: Tuple[float, float, float],
        u_vec: Tuple[float, float, float],
        v_vec: Tuple[float, float, float],
        normal: Tuple[float, float, float],
        nu: int,
        nv: int,
        uv_scale: Tuple[float, float],
        shader_num: int,
        fog_num: int,
        lightmap_num: int,
    ) -> None:
        for j in range(nv):
            for i in range(nu):
                u0, u1 = i / float(nu), (i + 1) / float(nu)
                v0, v1 = j / float(nv), (j + 1) / float(nv)
                corners = []
                uvs = []
                lms = []
                for tu, tv in ((u0, v0), (u1, v0), (u1, v1), (u0, v1)):
                    corners.append(
                        (
                            origin[0] + u_vec[0] * tu + v_vec[0] * tv,
                            origin[1] + u_vec[1] * tu + v_vec[1] * tv,
                            origin[2] + u_vec[2] * tu + v_vec[2] * tv,
                        )
                    )
                    uvs.append((tu * uv_scale[0], tv * uv_scale[1]))
                    lms.append((0.05 + tu * 0.9, 0.05 + tv * 0.9))
                add_planar_quad(corners, uvs, lms, normal, shader_num, fog_num, lightmap_num)

    def add_flare(
        origin: Tuple[float, float, float],
        color_rgb: Tuple[float, float, float],
        normal: Tuple[float, float, float],
        shader_num: int,
    ) -> None:
        surfaces.append(
            struct.pack(
                "<12i12f2i",
                shader_num,
                -1,
                MST_FLARE,
                0,
                0,
                0,
                0,
                -1,
                0,
                0,
                0,
                0,
                origin[0], origin[1], origin[2],
                color_rgb[0], color_rgb[1], color_rgb[2],
                0.0, 0.0, 0.0,
                normal[0], normal[1], normal[2],
                0,
                0,
            )
        )

    lm_quad = ((0.05, 0.05), (0.95, 0.05), (0.95, 0.95), (0.05, 0.95))

    add_tiled_quad((-256.0, -256.0, 0.0), (320.0, 0.0, 0.0), (0.0, 512.0, 0.0), (0.0, 0.0, 1.0), 4, 4, (2.5, 4.0), 0, -1, 0)
    add_tiled_quad((64.0, -256.0, 0.0), (192.0, 0.0, 0.0), (0.0, 512.0, 0.0), (0.0, 0.0, 1.0), 3, 4, (1.5, 4.0), 0, 0, 0)
    add_planar_quad(
        ((64.0, -256.0, 48.0), (256.0, -256.0, 48.0), (256.0, 256.0, 48.0), (64.0, 256.0, 48.0)),
        ((0.0, 0.0), (1.0, 0.0), (1.0, 1.0), (0.0, 1.0)),
        lm_quad,
        (0.0, 0.0, 1.0),
        3,
        0,
        -1,
    )
    add_planar_quad(
        ((-256.0, -256.0, 256.0), (-256.0, 256.0, 256.0), (256.0, 256.0, 256.0), (256.0, -256.0, 256.0)),
        ((0.0, 0.0), (0.0, 4.0), (4.0, 4.0), (4.0, 0.0)),
        lm_quad,
        (0.0, 0.0, -1.0),
        2,
        -1,
        -1,
    )
    add_tiled_quad((-256.0, -256.0, 0.0), (0.0, 512.0, 0.0), (0.0, 0.0, 256.0), (1.0, 0.0, 0.0), 4, 2, (4.0, 2.0), 1, -1, 1)
    add_tiled_quad((256.0, -256.0, 48.0), (0.0, 512.0, 0.0), (0.0, 0.0, 208.0), (-1.0, 0.0, 0.0), 4, 2, (4.0, 1.6), 1, -1, 1)
    add_tiled_quad((256.0, -256.0, 0.0), (0.0, 512.0, 0.0), (0.0, 0.0, 48.0), (-1.0, 0.0, 0.0), 4, 1, (4.0, 0.4), 1, 0, 1)
    add_tiled_quad((-256.0, -256.0, 0.0), (512.0, 0.0, 0.0), (0.0, 0.0, 256.0), (0.0, 1.0, 0.0), 4, 2, (4.0, 2.0), 1, -1, 1)
    add_tiled_quad((-256.0, 256.0, 0.0), (512.0, 0.0, 0.0), (0.0, 0.0, 256.0), (0.0, -1.0, 0.0), 4, 2, (4.0, 2.0), 1, -1, 1)
    add_planar_quad(
        ((254.0, 48.0, 56.0), (254.0, 176.0, 56.0), (254.0, 176.0, 184.0), (254.0, 48.0, 184.0)),
        ((0.0, 1.0), (1.0, 1.0), (1.0, 0.0), (0.0, 0.0)),
        lm_quad,
        (-1.0, 0.0, 0.0),
        4,
        -1,
        -1,
    )
    add_planar_quad(
        ((254.0, -192.0, 64.0), (254.0, -64.0, 64.0), (254.0, -64.0, 160.0), (254.0, -192.0, 160.0)),
        ((0.0, 1.0), (1.0, 1.0), (1.0, 0.0), (0.0, 0.0)),
        lm_quad,
        (-1.0, 0.0, 0.0),
        6,
        -1,
        -1,
    )
    add_flare((120.0, -40.0, 128.0), (1.0, 0.85, 0.55), (-1.0, 0.0, 0.0), 5)
    add_flare((320.0, 40.0, 128.0), (0.4, 0.8, 1.0), (-1.0, 0.0, 0.0), 5)
    world_surf_count = len(surfaces)

    sub1_first_surf = len(surfaces)
    add_planar_quad(
        ((-8.0, -8.0, -8.0), (-8.0, 8.0, -8.0), (-8.0, 8.0, 8.0), (-8.0, -8.0, 8.0)),
        ((0.0, 1.0), (1.0, 1.0), (1.0, 0.0), (0.0, 0.0)),
        lm_quad,
        (-1.0, 0.0, 0.0),
        1,
        -1,
        1,
    )
    sub1_surf_count = len(surfaces) - sub1_first_surf

    sub2_first_surf = len(surfaces)
    add_planar_quad(
        ((-8.0, -8.0, -8.0), (-8.0, 8.0, -8.0), (-8.0, 8.0, 8.0), (-8.0, -8.0, 8.0)),
        ((0.0, 1.0), (1.0, 1.0), (1.0, 0.0), (0.0, 0.0)),
        lm_quad,
        (-1.0, 0.0, 0.0),
        1,
        -1,
        1,
    )
    sub2_surf_count = len(surfaces) - sub2_first_surf

    world_mins = (-288.0, -288.0, -32.0)
    world_maxs = (288.0, 288.0, 288.0)

    leafsurfaces = list(range(world_surf_count))
    leafbrushes = list(range(world_brush_count))

    lump_entities = (
        '{\n'
        '"classname" "worldspawn"\n'
        '"message" "q3m_box synthetic fixture"\n'
        '"ambient" "24"\n'
        '}\n'
        '{\n'
        '"classname" "info_player_deathmatch"\n'
        '"origin" "-128 0 32"\n'
        '"angle" "0"\n'
        '}\n'
        '{\n'
        '"classname" "light"\n'
        '"origin" "0 0 192"\n'
        '"light" "300"\n'
        '"_color" "1.0 0.9 0.75"\n'
        '}\n'
        '{\n'
        '"classname" "func_bobbing"\n'
        '"model" "*1"\n'
        '"origin" "24 -48 48"\n'
        '"height" "6"\n'
        '"speed" "2"\n'
        '"light" "220"\n'
        '"color" "1.0 0.5 0.15"\n'
        '"model2" "models/q3m/cube.md3"\n'
        '}\n'
        '{\n'
        '"classname" "func_bobbing"\n'
        '"model" "*2"\n'
        '"origin" "128 88 104"\n'
        '"height" "4"\n'
        '"speed" "3"\n'
        '"model2" "models/q3m/screenmap.md3"\n'
        '}\n'
        '{\n'
        '"classname" "misc_portal_surface"\n'
        '"origin" "250 112 120"\n'
        '}\n'
        '\x00'
    ).encode("ascii")

    lump_shaders = b"".join(
        struct.pack("<64sii", name.encode("ascii")[:63], sflags, cflags)
        for name, sflags, cflags in shaders
    )
    lump_planes = b"".join(
        struct.pack("<4f", n[0], n[1], n[2], dist) for n, dist in planes
    )
    lump_nodes = struct.pack(
        "<9i",
        split_plane_idx,
        -1,
        -2,
        -288, -288, -32,
        288, 288, 288,
    )
    leaf0 = struct.pack(
        "<12i",
        0,
        0,
        -288, -288, 128,
        288, 288, 288,
        0, len(leafsurfaces),
        0, len(leafbrushes),
    )
    leaf1 = struct.pack(
        "<12i",
        0,
        0,
        -288, -288, -32,
        288, 288, 128,
        0, len(leafsurfaces),
        0, len(leafbrushes),
    )
    lump_leafs = leaf0 + leaf1
    lump_leafsurfaces = struct.pack(f"<{len(leafsurfaces)}i", *leafsurfaces)
    lump_leafbrushes = struct.pack(f"<{len(leafbrushes)}i", *leafbrushes)
    lump_models = (
        struct.pack(
            "<6f4i",
            world_mins[0], world_mins[1], world_mins[2],
            world_maxs[0], world_maxs[1], world_maxs[2],
            0, world_surf_count,
            0, world_brush_count,
        )
        + struct.pack(
            "<6f4i",
            -8.0, -8.0, -8.0,
            8.0, 8.0, 8.0,
            sub1_first_surf, sub1_surf_count,
            sub1_brush_idx, 1,
        )
        + struct.pack(
            "<6f4i",
            -8.0, -8.0, -8.0,
            8.0, 8.0, 8.0,
            sub2_first_surf, sub2_surf_count,
            sub2_brush_idx, 1,
        )
    )
    lump_brushes = b"".join(
        struct.pack("<3i", fs, ns, sh) for fs, ns, sh in brushes
    )
    lump_brushsides = b"".join(
        struct.pack("<2i", pnum, sh) for pnum, sh in brushsides
    )
    lump_drawverts = b"".join(
        struct.pack(
            "<10f4B",
            pos[0], pos[1], pos[2],
            st[0], st[1],
            lm[0], lm[1],
            norm[0], norm[1], norm[2],
            col[0], col[1], col[2], col[3],
        )
        for pos, st, lm, norm, col in drawverts
    )
    lump_drawindexes = struct.pack(f"<{len(drawindexes)}i", *drawindexes)
    lump_fogs = struct.pack("<64sii", b"textures/q3m/fog", fog_brush_idx, 5)
    lump_surfaces = b"".join(surfaces)
    lump_lightmaps = make_lightmap_atlas(warm=True) + make_lightmap_atlas(warm=False)

    grid_sizes = (64.0, 64.0, 128.0)
    grid_counts = [
        int((grid_sizes[i] * math.floor(world_maxs[i] / grid_sizes[i]) - grid_sizes[i] * math.ceil(world_mins[i] / grid_sizes[i])) / grid_sizes[i]) + 1
        for i in range(3)
    ]
    num_grid_points = grid_counts[0] * grid_counts[1] * grid_counts[2]
    lump_lightgrid = bytes((96, 92, 88, 160, 152, 140, 0, 192)) * num_grid_points

    lump_visibility = struct.pack("<2iB", 1, 1, 0x01)

    lumps_data: List[bytes] = [b""] * HEADER_LUMPS
    lumps_data[LUMP_ENTITIES] = lump_entities
    lumps_data[LUMP_SHADERS] = lump_shaders
    lumps_data[LUMP_PLANES] = lump_planes
    lumps_data[LUMP_NODES] = lump_nodes
    lumps_data[LUMP_LEAFS] = lump_leafs
    lumps_data[LUMP_LEAFSURFACES] = lump_leafsurfaces
    lumps_data[LUMP_LEAFBRUSHES] = lump_leafbrushes
    lumps_data[LUMP_MODELS] = lump_models
    lumps_data[LUMP_BRUSHES] = lump_brushes
    lumps_data[LUMP_BRUSHSIDES] = lump_brushsides
    lumps_data[LUMP_DRAWVERTS] = lump_drawverts
    lumps_data[LUMP_DRAWINDEXES] = lump_drawindexes
    lumps_data[LUMP_FOGS] = lump_fogs
    lumps_data[LUMP_SURFACES] = lump_surfaces
    lumps_data[LUMP_LIGHTMAPS] = lump_lightmaps
    lumps_data[LUMP_LIGHTGRID] = lump_lightgrid
    lumps_data[LUMP_VISIBILITY] = lump_visibility

    header_size = 8 + HEADER_LUMPS * 8
    offset = header_size
    lump_entries: List[Tuple[int, int]] = []
    body = bytearray()
    for data in lumps_data:
        pad = (-offset) & 3
        if pad:
            body.extend(b"\x00" * pad)
            offset += pad
        lump_entries.append((offset, len(data)))
        body.extend(data)
        offset += len(data)

    header = bytearray(struct.pack("<2i", BSP_IDENT, BSP_VERSION))
    for ofs, length in lump_entries:
        header.extend(struct.pack("<2I", ofs, length))
    return bytes(header) + bytes(body)


def build_procedural_assets() -> Dict[str, bytes]:
    return {
        "default.cfg": make_default_cfg(),
        "env/q3m_sky_bk.tga": make_skybox_face_tga((36, 115, 225)),
        "env/q3m_sky_dn.tga": make_skybox_face_tga((28, 72, 138)),
        "env/q3m_sky_ft.tga": make_skybox_face_tga((44, 130, 235)),
        "env/q3m_sky_lf.tga": make_skybox_face_tga((40, 122, 232)),
        "env/q3m_sky_rt.tga": make_skybox_face_tga((40, 122, 232)),
        "env/q3m_sky_up.tga": make_skybox_face_tga((30, 110, 236)),
        "gfx/2d/backtile.tga": make_backtile_tga(),
        "gfx/2d/bigchars.tga": make_bigchars_tga(),
        "gfx/2d/crosshaira.tga": make_crosshair_tga(),
        "gfx/2d/menuback.tga": make_menuback_tga(),
        "maps/q3m_box.bsp": build_q3m_box_bsp(),
        "models/players/sarge/animation.cfg": make_player_animation_cfg(),
        "models/players/sarge/head.md3": make_procedural_md3("models/players/sarge/head.md3", "textures/q3m/pillar", 8.0),
        "models/players/sarge/head_default.skin": make_player_skin("textures/q3m/pillar"),
        "models/players/sarge/icon_default.tga": make_skybox_face_tga((160, 140, 110)),
        "models/players/sarge/lower.md3": make_procedural_md3(
            "models/players/sarge/lower.md3",
            "textures/q3m/pillar",
            12.0,
            tags=(("tag_torso", (0.0, 0.0, 12.0)),),
        ),
        "models/players/sarge/lower_default.skin": make_player_skin("textures/q3m/pillar", ("tag_torso",)),
        "models/players/sarge/upper.md3": make_procedural_md3(
            "models/players/sarge/upper.md3",
            "textures/q3m/pillar",
            12.0,
            tags=(("tag_head", (0.0, 0.0, 12.0)), ("tag_weapon", (8.0, 0.0, 0.0)), ("tag_torso", (0.0, 0.0, 0.0))),
        ),
        "models/players/sarge/upper_default.skin": make_player_skin("textures/q3m/pillar", ("tag_head", "tag_weapon", "tag_torso")),
        "models/q3m/cube.md3": make_procedural_md3("models/q3m/cube.md3", "textures/q3m/pillar", 16.0),
        "models/q3m/screenmap.md3": make_procedural_md3("models/q3m/screenmap.md3", "textures/q3m/screenmap", 14.0),
        "scripts/q3m.shader": make_shader_script(),
        "scripts/q3m.shaderx": make_shaderx_script(),
        "textures/q3m/flare.tga": make_flare_tga(),
        "textures/q3m/floor.tga": make_floor_tga(),
        "textures/q3m/sky_clouds.tga": make_sky_clouds_tga(),
        "textures/q3m/wall.tga": make_wall_tga(),
        "video/q3m_test.roq": make_minimal_roq(),
    }


def validate_qvm_header(data: bytes, label: str) -> None:
    if len(data) < 32:
        raise ValueError(f"{label}: truncated QVM ({len(data)} bytes)")
    magic, ins_count, code_ofs, code_len, data_ofs, data_len, lit_len, bss_len = struct.unpack("<8i", data[:32])
    if magic != VM_MAGIC_VER2:
        raise ValueError(f"{label}: invalid QVM magic 0x{magic & 0xffffffff:08x} (expected VM_MAGIC_VER2)")
    if ins_count <= 0 or code_ofs < 32 or code_len <= 0 or data_ofs < code_ofs + code_len:
        raise ValueError(f"{label}: malformed QVM section layout")
    if data_ofs + data_len + lit_len > len(data) or bss_len < 0:
        raise ValueError(f"{label}: QVM sections exceed file size")


def write_deterministic_pk3(path: Path, entries: Dict[str, bytes]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(path, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=6) as zf:
        for name in sorted(entries.keys()):
            info = zipfile.ZipInfo(filename=name, date_time=ZIP_FIXED_TIME)
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = 0o644 << 16
            zf.writestr(info, entries[name])


def generate_fixture(
    output_dir: Path,
    game_dir: str,
    vm_dir: Optional[Path],
    vmtest_qvm: Optional[Path],
) -> None:
    procedural = build_procedural_assets()
    pk3_entries: Dict[str, bytes] = dict(procedural)
    manifest: Dict[str, object] = {
        "game_dir": game_dir,
        "z_q3m_pk3": {},
        "z_vmtest_pk3": {},
    }

    z_q3m_manifest: Dict[str, Dict[str, object]] = {}
    for name, data in sorted(procedural.items()):
        z_q3m_manifest[name] = {
            "origin": PROCEDURAL_ORIGIN,
            "size": len(data),
            "sha256": sha256_bytes(data),
        }

    if vm_dir is not None:
        for rel_name, origin in sorted(COMPILED_QVM_ORIGINS.items()):
            qvm_path = vm_dir / Path(rel_name).name
            if not qvm_path.is_file():
                raise FileNotFoundError(f"missing compiled QVM: {qvm_path}")
            data = qvm_path.read_bytes()
            validate_qvm_header(data, str(qvm_path))
            pk3_entries[rel_name] = data
            z_q3m_manifest[rel_name] = {
                "origin": origin,
                "size": len(data),
                "sha256": sha256_bytes(data),
            }

    z_q3m_path = output_dir / game_dir / "z_q3m.pk3"
    write_deterministic_pk3(z_q3m_path, pk3_entries)
    manifest["z_q3m_pk3"] = z_q3m_manifest

    if vmtest_qvm is not None:
        if not vmtest_qvm.is_file():
            raise FileNotFoundError(f"missing compiled vmtest QVM: {vmtest_qvm}")
        vt_data = vmtest_qvm.read_bytes()
        validate_qvm_header(vt_data, str(vmtest_qvm))
        vt_pk3_path = output_dir / "vmtest" / "z_vmtest.pk3"
        write_deterministic_pk3(vt_pk3_path, {"vm/qagame.qvm": vt_data})
        manifest["z_vmtest_pk3"] = {
            "vm/qagame.qvm": {
                "origin": VMTEST_ORIGIN,
                "size": len(vt_data),
                "sha256": sha256_bytes(vt_data),
            }
        }

    manifest_path = output_dir / "provenance.json"
    manifest_path.parent.mkdir(parents=True, exist_ok=True)
    manifest_path.write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    print(f"generated {z_q3m_path} ({len(pk3_entries)} entries)")
    if vmtest_qvm is not None:
        print(f"generated {output_dir / 'vmtest' / 'z_vmtest.pk3'} (1 entry)")


def audit_fixture(
    output_dir: Path,
    game_dir: str,
    vm_dir: Optional[Path],
    vmtest_qvm: Optional[Path],
) -> int:
    errors: List[str] = []
    procedural = build_procedural_assets()
    game_path = output_dir / game_dir
    z_q3m_path = game_path / "z_q3m.pk3"
    manifest_path = output_dir / "provenance.json"

    if not z_q3m_path.is_file():
        print(f"AUDIT FAIL: missing {z_q3m_path}", file=sys.stderr)
        return 1

    manifest_q3m: Dict[str, Dict[str, object]] = {}
    manifest_vt: Dict[str, Dict[str, object]] = {}
    if manifest_path.is_file():
        loaded = json.loads(manifest_path.read_text(encoding="utf-8"))
        manifest_q3m = loaded.get("z_q3m_pk3", {})
        manifest_vt = loaded.get("z_vmtest_pk3", {})

    for child in sorted(game_path.iterdir()):
        if child.name != "z_q3m.pk3":
            errors.append(f"unexpected file in {game_path}: {child.name}")

    for home_name in ("home", "home-vmtest"):
        for sub_name in (game_dir, "vmtest"):
            home_game_dir = output_dir / home_name / sub_name
            if home_game_dir.is_dir():
                for extra_pk3 in sorted(home_game_dir.glob("*.pk3")):
                    errors.append(f"unexpected pk3 in homepath {home_game_dir}: {extra_pk3.name}")

    procedural_ok = 0
    compiled_ok = 0
    seen_entries = set()

    with zipfile.ZipFile(z_q3m_path, "r") as zf:
        for info in zf.infolist():
            name = info.filename
            if name in seen_entries:
                errors.append(f"duplicate pk3 entry: {name}")
                continue
            seen_entries.add(name)
            data = zf.read(name)
            actual_sha = sha256_bytes(data)

            if name in procedural:
                expected_sha = sha256_bytes(procedural[name])
                if actual_sha != expected_sha:
                    errors.append(f"procedural mismatch in {z_q3m_path}: {name}")
                else:
                    procedural_ok += 1
            elif name in COMPILED_QVM_ORIGINS:
                try:
                    validate_qvm_header(data, name)
                except ValueError as exc:
                    errors.append(str(exc))
                    continue
                if vm_dir is not None:
                    src_qvm = vm_dir / Path(name).name
                    if not src_qvm.is_file():
                        errors.append(f"compiled source QVM missing for {name}: {src_qvm}")
                        continue
                    if actual_sha != sha256_bytes(src_qvm.read_bytes()):
                        errors.append(f"compiled QVM hash mismatch for {name} against {src_qvm}")
                        continue
                elif name in manifest_q3m:
                    if manifest_q3m[name].get("origin") != COMPILED_QVM_ORIGINS[name] or manifest_q3m[name].get("sha256") != actual_sha:
                        errors.append(f"provenance manifest mismatch for {name}")
                        continue
                else:
                    errors.append(f"unverified QVM entry (no --vm-dir and not in provenance.json): {name}")
                    continue
                compiled_ok += 1
            else:
                errors.append(f"non-generated / unknown entry in {z_q3m_path}: {name}")

    for req in sorted(procedural.keys()):
        if req not in seen_entries:
            errors.append(f"missing procedural entry in {z_q3m_path}: {req}")

    if vm_dir is not None:
        for req_qvm in sorted(COMPILED_QVM_ORIGINS.keys()):
            if req_qvm not in seen_entries:
                errors.append(f"missing compiled QVM entry in {z_q3m_path}: {req_qvm}")

    vt_dir = output_dir / "vmtest"
    vt_pk3 = vt_dir / "z_vmtest.pk3"
    if vmtest_qvm is not None or vt_pk3.is_file():
        if not vt_pk3.is_file():
            errors.append(f"missing vmtest pk3: {vt_pk3}")
        else:
            for child in sorted(vt_dir.iterdir()):
                if child.name != "z_vmtest.pk3":
                    errors.append(f"unexpected file in {vt_dir}: {child.name}")
            with zipfile.ZipFile(vt_pk3, "r") as zf:
                names = zf.namelist()
                if names != ["vm/qagame.qvm"]:
                    errors.append(f"unexpected entries in {vt_pk3}: {names}")
                else:
                    vt_data = zf.read("vm/qagame.qvm")
                    try:
                        validate_qvm_header(vt_data, "vmtest/vm/qagame.qvm")
                    except ValueError as exc:
                        errors.append(str(exc))
                    else:
                        vt_sha = sha256_bytes(vt_data)
                        if vmtest_qvm is not None:
                            if not vmtest_qvm.is_file():
                                errors.append(f"missing --vmtest-qvm source: {vmtest_qvm}")
                            elif vt_sha != sha256_bytes(vmtest_qvm.read_bytes()):
                                errors.append(f"vmtest QVM hash mismatch against {vmtest_qvm}")
                            else:
                                compiled_ok += 1
                        elif "vm/qagame.qvm" in manifest_vt:
                            rec = manifest_vt["vm/qagame.qvm"]
                            if rec.get("origin") != VMTEST_ORIGIN or rec.get("sha256") != vt_sha:
                                errors.append("provenance manifest mismatch for vmtest/vm/qagame.qvm")
                            else:
                                compiled_ok += 1
                        else:
                            errors.append("unverified vmtest QVM (no --vmtest-qvm and not in provenance.json)")

    if errors:
        for err in errors:
            print(f"AUDIT FAIL: {err}", file=sys.stderr)
        return 1

    print(
        f"audit PASS: {procedural_ok} procedural, {compiled_ok} compiled QVM, 0 non-generated files"
    )
    return 0


def parse_args(argv: Optional[Sequence[str]] = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Generate and audit a zero-retail synthetic Quake III Arena fixture."
    )
    parser.add_argument(
        "--output-dir",
        type=Path,
        default=Path("work/q3-native/fixture"),
        help="Fixture root directory (default: work/q3-native/fixture)",
    )
    parser.add_argument(
        "--game-dir",
        default="q3m_fixture",
        help="Basegame directory inside output-dir (default: q3m_fixture)",
    )
    parser.add_argument(
        "--vm-dir",
        type=Path,
        default=None,
        help="Directory containing compiled GPL qagame.qvm, cgame.qvm, ui.qvm",
    )
    parser.add_argument(
        "--vmtest-qvm",
        type=Path,
        default=None,
        help="Path to compiled vmtest.qvm to package into <output-dir>/vmtest/z_vmtest.pk3",
    )
    parser.add_argument(
        "--audit",
        action="store_true",
        help="Audit existing fixture pk3(s) for 100%% procedural/GPL provenance",
    )
    return parser.parse_args(argv)


def main(argv: Optional[Sequence[str]] = None) -> int:
    args = parse_args(argv)
    if args.audit:
        return audit_fixture(args.output_dir, args.game_dir, args.vm_dir, args.vmtest_qvm)
    generate_fixture(args.output_dir, args.game_dir, args.vm_dir, args.vmtest_qvm)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
