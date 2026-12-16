#!/usr/bin/env python3
import argparse
import struct
import wave
from io import BytesIO
from math import cos, exp, hypot, sin, sqrt, tau
from pathlib import Path

from PIL import Image, ImageColor, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parents[1]
HUD = ROOT / "assets/q2-hud"
WHITE = "#F5F7FA"
GREEN = "#72EE72"
INK = "#0B0E12"


def check_margin(image, name, offset=0):
    bounds = image.getbbox()
    if bounds:
        left, top, right, bottom = bounds
        if min(left, top, image.width - right, image.height - bottom) + offset < 4:
            raise SystemExit(f"insufficient transparent margin: {name}")


def glyph_mask(font, char):
    left, top, right, bottom = font.getbbox(char, anchor="ls")
    mask = Image.new("L", (right - left, bottom - top))
    ImageDraw.Draw(mask).text((-left, -top), char, 255, font, anchor="ls")
    bounds = mask.getbbox()
    if not bounds:
        raise SystemExit(f"empty glyph: {char}")
    return mask.crop(bounds), top + bounds[1]


def digit(glyph, width, height, alert):
    glyph = glyph.resize((round(92 * glyph.width / width), round(148 * glyph.height / height)),
                         Image.Resampling.LANCZOS)
    mask = Image.new("L", (128, 192))
    mask.paste(glyph, ((128 - glyph.width) // 2, (188 - glyph.height) // 2))
    outline = mask.filter(ImageFilter.MaxFilter(15))
    shadow = outline.filter(ImageFilter.GaussianBlur(2))
    image = Image.new("RGBA", mask.size)
    image.paste("#000000AA", (0, 5, 128, 197), shadow)
    image.paste(INK, (0, 0, *mask.size), outline)
    top, bottom = ("#FF453A", "#D92B20") if alert else ("#FFFFFF", "#DCE3EC")
    gradient = Image.linear_gradient("L").resize(image.size)
    image.paste(Image.composite(Image.new("RGB", image.size, bottom),
                                Image.new("RGB", image.size, top), gradient), mask=mask)
    check_margin(image, "digit")
    return image


def symbol(code, color):
    image = Image.new("RGBA", (256, 256))
    draw = ImageDraw.Draw(image)
    if code == 11:
        draw.rectangle((48, 36, 208, 220), color)
    elif code == 13:
        draw.polygon([(60, 32), (208, 128), (60, 224)], color)
    elif code == 15:
        draw.polygon([(32, 99), (120, 99), (120, 40), (224, 128),
                      (120, 216), (120, 157), (32, 157)], color)
    elif code in (16, 17):
        draw.line([(170, 44), (86, 44), (86, 212), (170, 212)], color, 28)
        if code == 17:
            image = image.transpose(Image.Transpose.FLIP_LEFT_RIGHT)
    elif code in (29, 30, 31, 128, 129, 130):
        left = 108 if code in (29, 128) else 28
        right = 147 if code in (31, 130) else 227
        draw.rectangle((left, 114, right, 141), color)
        if left == 108 or right == 147:
            draw.rounded_rectangle((108, 80, 147, 175), 10, color)
    elif code == 131:
        draw.rounded_rectangle((66, 30, 190, 226), 38, "#FFC15C", INK, 14)
    return image.resize((64, 64), Image.Resampling.LANCZOS)


def conchars(path):
    font = ImageFont.truetype(path, 200)
    glyphs = {chr(i): glyph_mask(font, chr(i)) for i in range(33, 127)}
    scale = 38 / glyphs["H"][0].height
    stretch = 36 / glyphs["0"][0].width
    sheet = Image.new("RGBA", (1024, 1024))
    for index in range(256):
        code = index & 127
        color = GREEN if index >= 128 else WHITE
        if 33 <= code <= 126 or 18 <= code <= 27:
            compact = code < 32
            char = str(code - 18) if compact else chr(code)
            glyph, y = glyphs[char]
            size = min(50, round(glyph.width * stretch)), min(50, round(glyph.height * scale))
            mask = Image.new("L", (64, 64))
            mask.paste(glyph.resize(size, Image.Resampling.LANCZOS),
                       ((64 - size[0]) // 2, max(7, min(57 - size[1], 45 + round(y * scale)))))
            cell = Image.new("RGBA", mask.size)
            cell.paste(INK, (0, 0, 64, 64), mask.filter(ImageFilter.MaxFilter(5)))
            cell.paste(color, (0, 0, 64, 64), mask)
            if compact:
                cell = cell.resize((48, 48), Image.Resampling.LANCZOS)
        else:
            cell = symbol(index if 128 <= index <= 131 else code, color)
        offset = (64 - cell.width) // 2
        check_margin(cell, index, offset)
        sheet.paste(cell, (index % 16 * 64 + offset, index // 16 * 64 + offset))
    return sheet


def reticle_distance(name, x, y):
    x = abs(x)
    if name == "ch3":
        return max(abs(y + 24 - x) - 10, x + y - 64) / sqrt(2)
    y = abs(y)
    outer, inner = max(x, y), min(x, y)
    radius = hypot(x, y)
    if name == "ch1":
        return max(inner - 8, outer - 52)
    if name == "ch2":
        return radius - 16
    if name == "ch4":
        return min(abs(radius - 36) - 3, radius - 6)
    if name == "ch5":
        return max(inner - 4, outer - 24)
    if name == "ch6":
        return min((abs(outer - 24) + inner - 7) / sqrt(2), radius - 4)
    if name == "ch7":
        return abs(radius - 32) - 4
    if name in ("ch8", "ch9"):
        start, end = (12, 40) if name == "ch8" else (16, 52)
        arms = max(inner - 4, start - outer, outer - end)
        return arms if name == "ch8" else min(arms, radius - 4)
    if name == "ch10":
        return min(abs(radius - 40) - 3, max(inner - 4, outer - 20))
    if name == "ch11":
        return max(outer - inner - 8, 24 - x - y, x + y - 76) / sqrt(2)
    if name == "ch12":
        return min(max(abs(radius - 38) - 4, (y - x) / sqrt(2)), radius - 5)
    if name == "ch13":
        ticks = max(inner - 3, 42 - outer, outer - 56)
        return min(abs(radius - 30) - 3, ticks, radius - 5)
    if name == "ch14":
        arcs = max(abs(radius - 34) - 4, 12 - y)
        ticks = max(y - 3, 24 - x, x - 54)
        return min(arcs, ticks, radius - 5)
    if name == "ch15":
        return max(abs(inner - 18) - 4, outer - 43)
    if name == "ch16":
        claw = max(abs(radius - 43) - 4, y - 34, 20 - x)
        tip = max(abs(y - 31) - 3, 17 - x, x - 31)
        return min(claw, tip)
    if name == "ch17":
        return radius - 6
    if name == "ch18":
        return radius - 9
    if name == "marker":
        return max(outer - inner - 10, 58 - x - y, x + y - 96) / sqrt(2)
    raise ValueError(name)


def reticle(name):
    samples = [(i + 0.5) / 4 - 64 for i in range(512)]
    outline = 6 if name in ("ch1", "ch2", "ch3") else 3
    ink = (*ImageColor.getrgb(INK), 255)

    def pixel(x, y):
        distance = reticle_distance(name, x, y)
        if distance <= 0:
            return (255, 255, 255, 255)
        if distance <= outline:
            return ink
        if name == "ch18" and hypot(x, y) <= 32:
            return (255, 255, 255, 77)
        return (0, 0, 0, 0)

    image = Image.new("RGBA", (512, 512))
    image.putdata([pixel(x, y) for y in samples for x in samples])
    image = image.resize((128, 128), Image.Resampling.BOX)
    left, top, right, bottom = image.getbbox()
    if min(left, top, 128 - right, 128 - bottom) < 4:
        raise SystemExit(f"insufficient transparent margin: {name}")
    return image


BARLOW = ROOT.parent / "shared/kit/Resources/Fonts/BarlowCondensed-Bold.ttf"
GOLD, ROSE, LIME, ICE, CYAN, VIOLET = "#FFD35A", "#FF706A", "#A9ED66", "#A4BCFF", "#4CEADE", "#D292FF"
AMMO = dict(shells=ROSE, bullets=GOLD, grenades=LIME, rockets="#FF9248", cells=CYAN, slugs=ICE)
WEAPONS = {
    "blaster": ("BL", GOLD), "shotgun": ("SG", ROSE), "sshotgun": ("SSG", ROSE),
    "machinegun": ("MG", GOLD), "chaingun": ("CG", GOLD), "glauncher": ("GL", LIME),
    "rlauncher": ("RL", AMMO["rockets"]), "hyperblaster": ("HB", CYAN),
    "railgun": ("RG", ICE), "bfg": ("BFG", CYAN),
}


def icon(name, color, tag=None):
    image = Image.new("RGBA", (512, 512))
    draw = ImageDraw.Draw(image)

    def poly(points, fill=color, outline=0):
        vertices = [(4*x, 4*y) for x, y in points]
        draw.polygon(vertices, fill)
        if outline:
            draw.line(vertices[-1:] + vertices + vertices[:1], INK, outline*4, joint="curve")

    def box(x, y, w, h, fill=color, radius=0, outline=0):
        draw.rounded_rectangle((4*x, 4*y, 4*(x+w)-1, 4*(y+h)-1), radius*4, fill, INK, outline*4)

    def bolt(fill):
        poly([(64, 28), (87, 28), (69, 54), (88, 54), (48, 96), (57, 67), (40, 67)], fill)

    if tag:
        poly([(8, 19), (100, 19), (120, 39), (120, 109), (28, 109), (8, 89)], color, 6)
        poly([(17, 28), (96, 28), (111, 43), (111, 90), (27, 90), (17, 80)], INK)
        font = ImageFont.truetype(BARLOW, 262 if len(tag) == 2 else 232)
        draw.text((256, 215), tag, WHITE, font, anchor="mm")
        for x in range(40, 98, 18):
            poly([(x, 95), (x+7, 95), (x+3, 103), (x-4, 103)], INK)
    elif name == "health":
        poly([(43, 10), (85, 10), (85, 43), (118, 43), (118, 85), (85, 85),
              (85, 118), (43, 118), (43, 85), (10, 85), (10, 43), (43, 43)], WHITE, 7)
        box(53, 20, 22, 88)
        box(20, 53, 88, 22)
    elif name.endswith("armor") or name.startswith("power"):
        poly([(12, 24), (64, 9), (116, 24), (108, 78), (93, 98), (64, 118),
              (35, 98), (20, 78)], color, 7)
        if name == "powershield":
            bolt(INK)
        elif name == "powerscreen":
            for x in (38, 59, 80):
                box(x, 35, 10, 45, INK, 4)
        else:
            for i in range(("jacketarmor", "combatarmor", "bodyarmor").index(name)+1):
                y = 31+i*20
                poly([(33, y), (64, y+10), (95, y), (93, y+11), (64, y+22), (35, y+11)], INK)
    elif name in ("shells", "bullets"):
        for x in ((25, 64, 103) if name == "bullets" else (42, 86)):
            if name == "bullets":
                poly([(x-15, 58), (x-9, 26), (x, 12), (x+9, 26), (x+15, 58)], WHITE, 5)
            top = 49 if name == "bullets" else 19
            box(x-18, top, 36, 112-top, color, 5, 6)
            box(x-12, 88, 24, 6, INK)
    elif name == "rockets":
        poly([(64, 9), (86, 38), (86, 70), (106, 90), (106, 113), (78, 99),
              (50, 99), (22, 113), (22, 90), (42, 70), (42, 38)], color, 7)
        box(45, 43, 38, 9, INK)
        box(56, 76, 16, 40, WHITE, 4, 4)
    elif name == "grenades":
        box(42, 9, 44, 37, WHITE, 7, 6)
        poly([(77, 12), (99, 12), (120, 55), (108, 60), (90, 26), (77, 26)], WHITE, 5)
        box(21, 31, 86, 87, color, 36, 7)
        for y in (58, 84):
            box(25, y, 78, 7, INK)
        box(60, 35, 8, 78, INK)
    elif name == "cells":
        box(43, 7, 42, 24, WHITE, 5, 5)
        box(22, 20, 84, 99, color, 12, 7)
        bolt(INK)
    elif name == "slugs":
        for x, y in ((12, 35), (47, 12), (82, 35)):
            box(x, y, 34, 114-y, color, 14, 6)
            box(x+5, y+25, 24, 7, INK)
    elif name == "quad":
        poly([(64, 9), (119, 64), (64, 119), (9, 64)], color, 7)
        draw.text((256, 247), "4", INK, ImageFont.truetype(BARLOW, 288), anchor="mm")
    elif name == "invulnerability":
        box(31, 9, 66, 83, color, 33, 6)
        box(49, 27, 30, 55, INK, 15)
        box(16, 49, 96, 68, color, 12, 7)
        box(52, 65, 24, 24, INK, 12)
        box(58, 82, 12, 18, INK)
    elif name == "silencer":
        poly([(10, 44), (32, 44), (66, 16), (66, 112), (32, 84), (10, 84)], color, 7)
        for y in (42, 86):
            draw.line((312, 4*y, 464, 4*(128-y)), INK, 84)
        for y in (42, 86):
            draw.line((312, 4*y, 464, 4*(128-y)), ROSE, 40)
    elif name == "rebreather":
        box(16, 15, 96, 82, color, 28, 7)
        box(29, 30, 70, 24, INK, 9)
        for x in (9, 79):
            box(x, 68, 40, 40, WHITE, 20, 6)
        box(44, 78, 40, 40, color, 20, 6)
    elif name == "envirosuit":
        poly([(9, 36), (43, 15), (64, 34), (85, 15), (119, 36), (112, 90),
              (93, 90), (93, 114), (35, 114), (35, 90), (16, 90)], color, 7)
        box(59, 37, 10, 66, INK)
        box(34, 53, 60, 10, INK)
    else:
        raise ValueError(name)
    return image.resize((128, 128), Image.Resampling.BOX)


def inventory():
    image = Image.new("RGBA", (512, 384))
    draw = ImageDraw.Draw(image)
    draw.rounded_rectangle((5, 5, 506, 378), 20, "#08131CEA", "#3B8A8B", 3)
    for y in (6, 377):
        draw.line((212, y, 300, y), CYAN, 4)
    return image


def font_set(digits, text):
    font = ImageFont.truetype(digits, 256)
    glyphs = {c: glyph_mask(font, c)[0] for c in "0123456789-"}
    width = max(g.width for g in glyphs.values())
    height = max(g.height for g in glyphs.values())
    for prefix in ("num", "anum"):
        for char, glyph in glyphs.items():
            name = "minus" if char == "-" else char
            yield f"{prefix}_{name}.png", digit(glyph, width, height, prefix == "anum")
    yield "conchars.png", conchars(text)


def pictures():
    yield from font_set(BARLOW, HUD / "fonts/NotoSansMono-Bold.ttf")
    for i in range(1, 19):
        yield f"ch{i}.png", reticle(f"ch{i}")
    yield "marker.png", reticle("marker")
    for name, color in dict(health="#F03746", jacketarmor=GREEN, combatarmor=GOLD,
                            bodyarmor=ROSE, powerscreen=CYAN, powershield=CYAN).items():
        yield f"i_{name}.png", icon(name, color)
    for name, color in AMMO.items():
        yield f"a_{name}.png", icon(name, color)
    for name, (tag, color) in WEAPONS.items():
        yield f"w_{name}.png", icon(name, color, tag)
    for name, color in dict(quad=VIOLET, invulnerability=GOLD, silencer=WHITE,
                            rebreather=CYAN, envirosuit=LIME).items():
        yield f"p_{name}.png", icon(name, color)
    yield "inventory.png", inventory()


def marker_sound():
    rate = 44100
    frames = round(rate * 0.055)
    signal = []
    for i in range(frames):
        t = i / rate
        phase = tau * 1480 * t
        attack = sin(tau * 0.25 * min(t / 0.0015, 1)) ** 2
        fade = min((frames - 1 - i) / (rate * 0.005), 1)
        signal.append(attack * exp(-t / 0.009) * fade * (cos(phase) + 0.35 * cos(2 * phase)))

    peak = 32767 * 10 ** (-3 / 20)
    scale = peak / max(map(abs, signal))
    mean = sum(signal) / frames
    total = previous = 0
    pcm = bytearray()
    for sample in signal:
        total += scale * (sample - mean)
        pcm.extend(struct.pack("<h", round(total) - previous))
        previous = round(total)

    data = BytesIO()
    with wave.open(data, "wb") as wav:
        wav.setparams((1, 2, rate, frames, "NONE", "not compressed"))
        wav.writeframes(pcm)
    return data.getvalue()


def write_or_check(path, data, check):
    if check:
        if not path.is_file() or path.read_bytes() != data:
            raise SystemExit(f"missing or stale HUD asset: {path}")
    else:
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    count = generate(HUD / "pics", pictures(), args.check)
    for theme, face in (("q4", "ChakraPetch-Bold"), ("cpma", "RussoOne-Regular"), ("tech", "Rajdhani-Bold")):
        path = HUD / "fonts" / f"{face}.ttf"
        count += generate(HUD / "themes" / theme, font_set(path, path), args.check)
    write_or_check(HUD / "sound/weapons/marker.wav", marker_sound(), args.check)
    print(f"{count} HUD pictures and marker.wav {'verified' if args.check else 'generated'}")


def generate(folder, pictures, check):
    names = set()
    for name, image in pictures:
        names.add(name)
        data = BytesIO()
        image.save(data, format="PNG", compress_level=9, optimize=not name.startswith(("num_", "anum_")))
        write_or_check(folder / name, data.getvalue(), check)
    if names != {path.name for path in folder.glob("*.png")}:
        raise SystemExit("unexpected HUD PNGs")
    return len(names)


if __name__ == "__main__":
    main()
