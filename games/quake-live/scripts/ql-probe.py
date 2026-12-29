import math
import os
import re
import struct
import sys
import zlib


def read_png(path, expected=None):
    data = open(path, "rb").read()
    if not data.startswith(b"\x89PNG\r\n\x1a\n"):
        sys.exit(f"invalid PNG signature in {path}")
    pos = 8
    ihdr = None
    idat = bytearray()
    while pos + 8 <= len(data):
        length, ctype = struct.unpack(">I4s", data[pos:pos + 8])
        chunk = data[pos + 8:pos + 8 + length]
        pos += 12 + length
        if pos > len(data):
            sys.exit(f"truncated PNG chunk in {path}")
        if ctype == b"IHDR":
            if length != 13:
                sys.exit(f"invalid PNG header in {path}")
            ihdr = struct.unpack(">IIBBBBB", chunk)
        elif ctype == b"IDAT":
            idat.extend(chunk)
        elif ctype == b"IEND":
            break
    if not ihdr:
        sys.exit(f"missing IHDR in {path}")
    w, h, bit_depth, color_type, comp, filt, interlace = ihdr
    if not w or not h or comp or filt or interlace:
        sys.exit(f"unsupported PNG dimensions, compression, filter or interlace in {path}")
    if expected and (w, h) != expected:
        sys.exit(f"PNG dimensions {w}x{h} != expected {expected}")
    if bit_depth != 8 or color_type not in (2, 6):
        sys.exit(f"unexpected PNG format bit_depth={bit_depth} color_type={color_type}")
    bpp = 3 if color_type == 2 else 4
    try:
        raw = zlib.decompress(idat)
    except zlib.error as error:
        sys.exit(f"invalid PNG image data in {path}: {error}")
    stride = w * bpp
    if len(raw) < (stride + 1) * h:
        sys.exit(f"truncated PNG image data ({len(raw)} bytes)")

    prev = bytearray(stride)
    rows = []
    for y in range(h):
        off = y * (stride + 1)
        ftype = raw[off]
        row = bytearray(raw[off + 1:off + 1 + stride])
        if ftype == 1:
            for i in range(bpp, stride):
                row[i] = (row[i] + row[i - bpp]) & 0xff
        elif ftype == 2:
            for i in range(stride):
                row[i] = (row[i] + prev[i]) & 0xff
        elif ftype == 3:
            for i in range(stride):
                a = row[i - bpp] if i >= bpp else 0
                row[i] = (row[i] + ((a + prev[i]) >> 1)) & 0xff
        elif ftype == 4:
            for i in range(stride):
                a = row[i - bpp] if i >= bpp else 0
                b = prev[i]
                c = prev[i - bpp] if i >= bpp else 0
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                row[i] = (row[i] + pr) & 0xff
        elif ftype != 0:
            sys.exit(f"unsupported PNG filter type {ftype}")
        if bpp == 3:
            rows.append(row)
        else:
            rgb = bytearray(w * 3)
            for channel in range(3):
                rgb[channel::3] = row[channel::4]
            rows.append(rgb)
        prev = row
    return w, h, rows, len(data)


def ui(path, w, h):
    _, _, rows, size = read_png(path, (w, h))
    unique_colors = set()
    non_black = 0
    bright_pixels = 0
    total_sampled = 0
    border_rows = []
    rows_rgb = []
    for y, row in enumerate(rows):
        gold_hits = 0
        gold_samples = 0
        for x in range(0, w, 16):
            px = x * 3
            r, g, b = row[px], row[px + 1], row[px + 2]
            gold_samples += 1
            if r >= 180 and g >= 130 and b <= 100:
                gold_hits += 1
        if gold_hits * 10 >= gold_samples * 8:
            border_rows.append(y)
        if (y & 1) == 0:
            row_s = []
            for x in range(0, w, 2):
                px = x * 3
                r, g, b = row[px], row[px + 1], row[px + 2]
                row_s.append((r, g, b))
                total_sampled += 1
                if r > 8 or g > 8 or b > 8:
                    non_black += 1
                if r >= 160 or g >= 160 or b >= 160:
                    bright_pixels += 1
                if len(unique_colors) < 64:
                    unique_colors.add((r >> 3, g >> 3, b >> 3))
            rows_rgb.append((y, row_s))

    if non_black < 100:
        sys.exit(f"PNG appears blank/black: only {non_black}/{total_sampled} non-black pixels")
    if len(unique_colors) < 4:
        sys.exit(f"PNG appears uniform/unrendered: only {len(unique_colors)} quantized RGB buckets (bright={bright_pixels})")
    if bright_pixels < 50:
        sys.exit(f"PNG missing bright UI/font foreground pixels: only {bright_pixels}/{total_sampled} bright pixels")

    if not border_rows or max(border_rows) < int(h * 0.45):
        sys.exit(f"console gold border missing or inverted (Y-flip?): border_rows={border_rows} for h={h}")
    border_y = max(border_rows)

    left_text_bright = 0
    top_right_luma_sum = 0
    top_right_count = 0
    version_gold = 0
    half_w = w // 4
    three_quarter_w = (w * 3) // 8
    two_third_w = w // 3
    for y, row_s in rows_rgb:
        if y < border_y - 4:
            for sx in range(0, half_w):
                r, g, b = row_s[sx]
                if r >= 120 or g >= 120 or b >= 120:
                    left_text_bright += 1
            if y < border_y - 40:
                for sx in range(three_quarter_w, len(row_s)):
                    r, g, b = row_s[sx]
                    top_right_luma_sum += (r + g + b)
                    top_right_count += 1
        if border_y - 40 <= y < border_y - 2:
            for sx in range(two_third_w, len(row_s)):
                r, g, b = row_s[sx]
                if r >= 170 and g >= 120 and b <= 100:
                    version_gold += 1

    top_right_mean = (top_right_luma_sum / (top_right_count * 3.0)) if top_right_count else 255.0
    if left_text_bright < 40:
        sys.exit(f"console left-half foreground text missing (X-mirror?): left_text_bright={left_text_bright}")
    if top_right_mean > 45.0:
        sys.exit(f"console top-right backdrop too bright (blend/shader error?): mean_luma={top_right_mean:.1f}")
    if version_gold < 15:
        sys.exit(f"console bottom-right version banner missing (X-mirror/Y-flip?): version_gold={version_gold}")

    print(
        f"PNG OK: {w}x{h} non_black={non_black}/{total_sampled} bright={bright_pixels} "
        f"color_buckets={len(unique_colors)} border_y={border_y} left_text={left_text_bright} "
        f"top_right_luma={top_right_mean:.1f} version_gold={version_gold} ({size} bytes)"
    )


def world(path, w, h, synthetic):
    _, _, rows, size = read_png(path, (w, h))
    unique_colors = set()
    non_black = 0
    total_sampled = 0
    top_r = top_g = top_b = top_n = 0
    bot_r = bot_g = bot_b = bot_n = 0
    for y, row in enumerate(rows):
        if (y & 1) == 0:
            in_top = y < int(h * 0.16)
            in_bot = y >= int(h * 0.80)
            for x in range(0, w, 2):
                px = x * 3
                r, g, b = row[px], row[px + 1], row[px + 2]
                total_sampled += 1
                if r > 8 or g > 8 or b > 8:
                    non_black += 1
                if len(unique_colors) < 128:
                    unique_colors.add((r >> 3, g >> 3, b >> 3))
                if in_top:
                    top_r += r
                    top_g += g
                    top_b += b
                    top_n += 1
                elif in_bot:
                    bot_r += r
                    bot_g += g
                    bot_b += b
                    bot_n += 1

    if non_black * 10 < total_sampled * 5:
        sys.exit(f"3D PNG mostly blank/black: {non_black}/{total_sampled} non-black pixels")
    if len(unique_colors) < 8:
        sys.exit(f"3D PNG appears uniform: only {len(unique_colors)} quantized RGB buckets")

    top_rgb = (top_r / top_n, top_g / top_n, top_b / top_n) if top_n else (0, 0, 0)
    bot_rgb = (bot_r / bot_n, bot_g / bot_n, bot_b / bot_n) if bot_n else (0, 0, 0)
    if synthetic:
        if not (top_rgb[2] > top_rgb[0] + 30.0):
            sys.exit(f"synthetic 3D skybox missing or Y-flipped at top: top_rgb={top_rgb} bot_rgb={bot_rgb}")
        if not (bot_rgb[0] > bot_rgb[2] + 20.0):
            sys.exit(f"synthetic 3D warm lightmapped floor missing or Y-flipped at bottom: top_rgb={top_rgb} bot_rgb={bot_rgb}")

    print(
        f"3D PNG OK: {w}x{h} non_black={non_black}/{total_sampled} color_buckets={len(unique_colors)} "
        f"top_rgb=({top_rgb[0]:.1f},{top_rgb[1]:.1f},{top_rgb[2]:.1f}) "
        f"bot_rgb=({bot_rgb[0]:.1f},{bot_rgb[1]:.1f},{bot_rgb[2]:.1f}) ({size} bytes)"
    )


def basic(path, w, h, expect_grey):
    _, _, rows, size = read_png(path, (w, h))
    non_black = total_sampled = max_chroma = 0
    unique_colors = set()
    for y, row in enumerate(rows):
        if (y & 1) == 0:
            for x in range(0, w, 2):
                px = x * 3
                r, g, b = row[px], row[px + 1], row[px + 2]
                total_sampled += 1
                if r > 8 or g > 8 or b > 8:
                    non_black += 1
                c = max(abs(r - g), abs(g - b), abs(r - b))
                if c > max_chroma:
                    max_chroma = c
                if len(unique_colors) < 64:
                    unique_colors.add((r >> 3, g >> 3, b >> 3))
    if non_black * 10 < total_sampled * 3:
        sys.exit(f"PNG mostly blank/black: {non_black}/{total_sampled} non-black pixels ({path})")
    if len(unique_colors) < 4:
        sys.exit(f"PNG appears uniform: {len(unique_colors)} buckets ({path})")
    if expect_grey and max_chroma > 3:
        sys.exit(f"expected greyscale PNG but max_chroma={max_chroma} ({path})")
    print(f"PNG OK: {w}x{h} non_black={non_black}/{total_sampled} buckets={len(unique_colors)} max_chroma={max_chroma} ({size} bytes)")


def image_pair(first, second):
    w, h, rows, _ = read_png(first)
    a = bytearray().join(rows)
    del rows
    _, _, rows, _ = read_png(second, (w, h))
    return w, h, a, bytearray().join(rows)


def parity(first, second, limit):
    w1, h1, a, b = image_pair(first, second)
    max_mae = float(limit)
    sabs = maxd = diff_px = 0
    for i in range(0, len(a), 3):
        px_d = 0
        for c in range(3):
            d = abs(a[i+c] - b[i+c])
            sabs += d
            if d > px_d:
                px_d = d
        if px_d:
            diff_px += 1
            maxd = max(maxd, px_d)
    mae = sabs / len(a)
    if mae > max_mae:
        sys.exit(f"PNG parity failed: MAE={mae:.6f}/255 > {max_mae}/255 (max_diff={maxd}, diff_px={diff_px}/{w1*h1})")
    print(f"PNG parity OK: {w1}x{h1} MAE={mae:.6f}/255 max_diff={maxd} diff_px={diff_px}/{w1*h1}")


def compare_maps(pdir, *maps):
    failed = False
    for m in maps:
        p1 = os.path.join(pdir, "mtl_home/baseq3/screenshots", f"mtl_{m}.png")
        p2 = os.path.join(pdir, "glmt_home/baseq3/screenshots", f"glmt_{m}.png")
        w1, h1, a, b = image_pair(p1, p2)
        cnt = len(a)
        sabs = ssq = sa = sb = sa2 = sb2 = sab = 0
        for x, y in zip(a, b):
            d = x - y
            sabs += abs(d)
            ssq += d * d
            sa += x
            sb += y
            sa2 += x * x
            sb2 += y * y
            sab += x * y
        mae = (sabs / cnt) / 255.0 * 100.0
        mse = ssq / cnt
        psnr = 99.99 if mse == 0 else 10.0 * math.log10(255.0 * 255.0 / mse)
        ma, mb = sa / cnt, sb / cnt
        cov = sab / cnt - ma * mb
        va = sa2 / cnt - ma * ma
        vb = sb2 / cnt - mb * mb
        corr = cov / math.sqrt(va * vb) if va > 0 and vb > 0 else 0.0
        log = open(os.path.join(pdir, "logs", f"mtl_{m}.log"), errors="replace").read()
        pso_ok = "pso_after_frame1=0" in log
        td_info = ""
        if m != "menu":
            tm = open(os.path.join(pdir, "logs", f"td_mtl_{m}.log"), errors="replace").read()
            tg = open(os.path.join(pdir, "logs", f"td_glmt_{m}.log"), errors="replace").read()
            rm = re.findall(r"[0-9]+ frames [0-9.]+ seconds [0-9.]+ fps", tm)
            rg = re.findall(r"[0-9]+ frames [0-9.]+ seconds [0-9.]+ fps", tg)
            gm = re.findall(r"gpu_avg=([0-9.]+)ms", tm)
            td_info = f" | td_mtl=[{rm[-1] if rm else 'MISSING'}, gpu_avg={gm[-1] if gm else '?'}ms] td_glmt=[{rg[-1] if rg else 'MISSING'}]"
            if not rm or not rg:
                failed = True
        print(f"{m:12s} {w1}x{h1} MAE={mae:5.2f}% PSNR={psnr:5.2f}dB corr={corr:.4f} pso_after1_zero={pso_ok}{td_info}")
        if not pso_ok or mae > 3.0 or corr < 0.95:
            failed = True
    if failed:
        sys.exit("parity check failed threshold or missing timedemo")


def metrics(path, profile, synthetic=False):
    with open(path, errors="replace") as log:
        text = log.read()
    errors = re.findall(
        r"(?i)(?:MTLDebug|Metal (?:API|Shader) Validation|MTLGPUDebug|failed assertion|"
        r"Execution of the command buffer was aborted|renderermtl: command buffer error).*", text
    )
    errors = [e for e in errors if not re.fullmatch(r".*(?:API|Shader) Validation Enabled[.! ]*", e, re.I)]
    if errors:
        sys.exit("Metal validation error(s) detected:\n" + "\n".join(errors[:5]))

    lines = re.findall(r"renderermtl: shutdown complete (.*)", text)
    if not lines:
        sys.exit("missing renderermtl shutdown metrics")
    values = {k: int(v) for k, v in re.findall(r"\b(\w+)=(\d+)(?=\s|$)", lines[-1])}
    fields = "alloc_bytes presenter_threads frames draws alpha_uploads video_uploads pso_total pso_after_frame1 geom_max"
    if profile != "ui":
        fields += " vbo_allocs vbo_bytes vbo_draws vbo_ibo_draws vbo_idx sky_draws fog_draws dlight_draws"
    if profile not in ("ui", "world"):
        fields += " ql_bloom ql_bloom_fused classic_bloom flare_dots screenmap_passes shadow_draws static_tex_untracked"
        fields += " present_pass present_bypass present_inplace"
    missing = set(fields.split()) - values.keys()
    if missing:
        sys.exit(f"missing shutdown counters: {sorted(missing)}")

    def require(*names):
        for name in names:
            if not values[name]:
                sys.exit(f"expected {name} > 0")

    require("draws", "pso_total")
    if values["presenter_threads"] or values["frames"] < 2 or values["pso_after_frame1"]:
        sys.exit(f"unexpected thread, frame or PSO counts: {lines[-1]}")
    if profile == "ui":
        require("alpha_uploads")
        if not 0 < values["geom_max"] <= 4 * 1024 * 1024:
            sys.exit(f"geometry ring high-water out of bounds: {values['geom_max']}")
    elif profile == "world":
        require("vbo_allocs", "vbo_bytes", "vbo_draws", "vbo_ibo_draws", "vbo_idx")
        if synthetic:
            require("sky_draws", "fog_draws", "dlight_draws")
        stats = re.findall(r"renderermtl: stats .*?vbo_draws=(\d+) vbo_ibo_draws=\d+.*?vbo_bytes=(\d+)", text)
        if not all(any(int(row[i]) for row in stats) for i in (0, 1)):
            sys.exit(f"QLM_STATS did not report positive static VBO/IBO counters: {stats}")
    else:
        if profile in ("bloom", "grey", "scale"):
            require("ql_bloom")
        if profile == "bloom" and synthetic:
            require("ql_bloom_fused", "flare_dots")
            if "flare adds:4 tests:2 renders:1" not in text:
                sys.exit("expected one visible and one occluded flare")
        if profile == "grey" and values["ql_bloom_fused"]:
            sys.exit("expected unfused greyscale bloom")
        if profile == "msaa":
            require("classic_bloom")
            if not synthetic:
                require("shadow_draws")

        modes = re.findall(r"renderermtl: init complete .*inplace_gamma=(\d+)", text)
        inplace = modes and modes[-1] == "1"
        if profile == "neutral":
            require("present_bypass")
            if values["present_pass"] or values["present_inplace"]:
                sys.exit("neutral color filter did not bypass presentation")
        elif profile in ("fallback", "scale"):
            require("present_pass")
            if values["present_inplace"]:
                sys.exit("unexpected in-place gamma on fallback path")
        elif profile == "bloom":
            require("present_inplace" if inplace and not values["ql_bloom_fused"] else "present_pass")
        elif profile in ("msaa", "grey", "color", "inplace"):
            require("present_inplace" if inplace else "present_pass")
            if inplace and values["present_pass"]:
                sys.exit("unexpected presentation pass with in-place gamma")
        elif profile != "video":
            sys.exit(f"unknown feature profile: {profile}")
    print(f"{profile} metrics OK: {lines[-1]}")


if __name__ == "__main__":
    command, path, *args = sys.argv[1:]
    if command == "metrics":
        metrics(path, args[0], args[1:] == ["1"])
    elif command == "parity":
        parity(path, *args)
    elif command == "maps":
        compare_maps(path, *args)
    else:
        {"ui": ui, "world": world, "basic": basic}[command](path, *map(int, args))
