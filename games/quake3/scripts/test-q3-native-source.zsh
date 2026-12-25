#!/bin/zsh
set -uo pipefail
repo="${0:A:h:h}"
shared="${repo:h}/shared"
box="${1:-${TMPDIR:-/tmp}/q3-native-source-test.$$}"
[[ "$box" == /* ]] || box="$PWD/$box"
rm -rf "$box"; mkdir -p "$box"
box="${box:A}"

unset Q3N_CACHE XDG_CACHE_HOME Q3N_WORK Q3N_SDL3_PREFIX Q3N_TOOLS
export HOME="$box/home"
mkdir -p "$HOME"
export QL_WORK="$box/work"

pass=0 failed=0
ok() {
  local what=$1; shift
  if "$@" >/dev/null 2>&1; then pass=$((pass + 1)); else failed=$((failed + 1)); print -r -- "FAIL: $what"; fi
}
is() {
  if [[ "$2" == "$3" ]]; then pass=$((pass + 1)); else failed=$((failed + 1)); print -r -- "FAIL: $1: got '$2', wanted '$3'"; fi
}

WANT_Q3_URL="https://github.com/ec-/Quake3e"
WANT_Q3_COMMIT="93a40f91bac25ad3076515148d5b4161863fb068"
WANT_IOQ3_URL="https://github.com/ioquake/ioq3"
WANT_IOQ3_COMMIT="52088b9eae247d8e321c8dc1fb49a879652854f9"
WANT_SDL3_URL="https://github.com/libsdl-org/SDL"
WANT_SDL3_COMMIT="fa2c02bb6e21974a89ea9824bc53c9932abe5f9c"

q() { "$repo/scripts/q3-native.zsh" "$@" 2>&1; }

q3_scripts=(
  "$repo/scripts/q3-native.zsh"
  "$repo/scripts/test-q3-native-source.zsh"
  "$repo"/scripts/test-q3-*.zsh(N)
  "$repo"/scripts/check-q3mtl-*.zsh(N)
  "$repo/app/build.zsh"
  "$repo/app/test-handover.zsh"
)
[[ ! -e "$repo/scripts/check-q3-isolation.zsh" ]] || q3_scripts+=("$repo/scripts/check-q3-isolation.zsh")
typeset -U q3_scripts
for s in "${q3_scripts[@]}"; do
  ok "${s:t} exists and is executable" test -x "$s"
  ok "${s:t} passes zsh -n" zsh -n "$s"
done
ok "scripts/release/quake3-native.zsh exists and passes zsh -n" eval '[[ -s "$repo/scripts/release/quake3-native.zsh" ]] && zsh -n "$repo/scripts/release/quake3-native.zsh"'

got_q3_url=$(sed -n 's/^Q3_URL=//p' "$repo/scripts/q3-native.zsh" | head -1)
got_q3_commit=$(sed -n 's/^Q3_COMMIT=//p' "$repo/scripts/q3-native.zsh" | head -1)
got_ioq3_url=$(sed -n 's/^IOQ3_URL=//p' "$repo/scripts/q3-native.zsh" | head -1)
got_ioq3_commit=$(sed -n 's/^IOQ3_COMMIT=//p' "$repo/scripts/q3-native.zsh" | head -1)
got_sdl3_url=$(sed -n 's/^Q3_SDL3_URL=//p' "$repo/scripts/q3-native.zsh" | head -1)
got_sdl3_commit=$(sed -n 's/^Q3_SDL3_COMMIT=//p' "$repo/scripts/q3-native.zsh" | head -1)

is "Q3_URL matches pinned upstream" "$got_q3_url" "$WANT_Q3_URL"
is "Q3_COMMIT matches pinned SHA" "$got_q3_commit" "$WANT_Q3_COMMIT"
is "IOQ3_URL matches pinned upstream" "$got_ioq3_url" "$WANT_IOQ3_URL"
is "IOQ3_COMMIT matches pinned SHA" "$got_ioq3_commit" "$WANT_IOQ3_COMMIT"
is "Q3_SDL3_URL matches pinned upstream" "$got_sdl3_url" "$WANT_SDL3_URL"
is "Q3_SDL3_COMMIT matches pinned SHA" "$got_sdl3_commit" "$WANT_SDL3_COMMIT"

if [[ -f "$repo/docs/q3-native.md" ]]; then
  ok "docs/q3-native.md exists and records all pinned SHAs" eval '
    [[ -s "$repo/docs/q3-native.md" ]] &&
    grep -qF "$WANT_Q3_COMMIT" "$repo/docs/q3-native.md" &&
    grep -qF "$WANT_IOQ3_COMMIT" "$repo/docs/q3-native.md" &&
    grep -qF "$WANT_SDL3_COMMIT" "$repo/docs/q3-native.md"
  '
fi
ok "patches/quake3e/README.md exists and records pinned Quake3e SHA" eval '
  [[ -s "$repo/patches/quake3e/README.md" ]] &&
  grep -qF "$WANT_Q3_COMMIT" "$repo/patches/quake3e/README.md"
'
ok "Q3 docs contain no em-dashes or en-dashes" eval '
  local -a doc_files=(
    "$repo/patches/quake3e/README.md"
    "$repo/q3mtl/README.md"
    "$repo/q3mtl/DELTA.md"
    "$repo"/release/release-notes/*.md
  )
  [[ ! -f "$repo/docs/q3-native.md" ]] || doc_files+=("$repo/docs/q3-native.md")
  for rf in README.md ART.md; do
    [[ ! -f "$repo/$rf" ]] || doc_files+=("$repo/$rf")
    [[ ! -f "$repo/release/$rf" ]] || doc_files+=("$repo/release/$rf")
  done
  for df in "${doc_files[@]}"; do
    [[ -s "$df" ]] || return 1
  done
  ! grep -n -e $'\''\xe2\x80\x94'\'' -e $'\''\xe2\x80\x93'\'' "${doc_files[@]}"
'
ok "release/AppIcon.icon validates JSON, macOS platform, and 3 pure-vector SVGs" eval '
  python3 -B - "$repo/release/AppIcon.icon" <<PY
import json, os, sys, xml.etree.ElementTree as ET

icon_dir = sys.argv[1]
doc = json.load(open(os.path.join(icon_dir, "icon.json"), encoding="utf-8"))
squares = doc.get("supported-platforms", {}).get("squares", [])
assert isinstance(squares, list) and "macOS" in squares, f"macOS missing: {squares}"
grad = doc.get("fill", {}).get("linear-gradient", [])
assert isinstance(grad, list) and len(grad) >= 2, f"invalid gradient: {grad}"
groups = doc.get("groups", [])
assert [g.get("name") for g in groups] == ["spikes", "crescent", "medallion"], f"unexpected groups: {groups}"
seen = 0
for g in groups:
    layers = g.get("layers", [])
    assert isinstance(layers, list) and len(layers) >= 1, f"empty layers in group {g}"
    for layer in layers:
        name = layer.get("image-name", "")
        assert name and "/" not in name and "\\\\" not in name, f"bad image-name: {name}"
        svg_path = os.path.join(icon_dir, "Assets", name)
        assert os.path.isfile(svg_path) and os.path.getsize(svg_path) > 0, f"missing/empty SVG: {svg_path}"
        root = ET.parse(svg_path).getroot()
        assert root.tag.endswith("svg"), f"not an svg root: {root.tag}"
        assert root.attrib.get("viewBox") == "0 0 1024 1024", f"unexpected viewBox in {name}"
        for elem in root.iter():
            assert not elem.tag.endswith("image"), f"raster <image> forbidden in {name}"
        seen += 1
assert seen == 3, f"expected 3 SVG layers, got {seen}"
PY
'

status_out=$(q status)
is "status outputs key=value lines only" "$(print -r -- "$status_out" | grep -c -v '^[a-z0-9_]*=')" 0
is "status reports pinned quake3e_pin" "$(print -r -- "$status_out" | sed -n 's/^quake3e_pin=//p')" "$WANT_Q3_COMMIT"
is "status reports pinned ioq3_pin" "$(print -r -- "$status_out" | sed -n 's/^ioq3_pin=//p')" "$WANT_IOQ3_COMMIT"
is "status reports pinned sdl3_pin" "$(print -r -- "$status_out" | sed -n 's/^sdl3_pin=//p')" "$WANT_SDL3_COMMIT"
is "fresh sandbox: quake3e_fetched is 0" "$(print -r -- "$status_out" | sed -n 's/^quake3e_fetched=//p')" 0
is "fresh sandbox: ioq3_fetched is 0" "$(print -r -- "$status_out" | sed -n 's/^ioq3_fetched=//p')" 0
is "fresh sandbox: sdl3_fetched is 0" "$(print -r -- "$status_out" | sed -n 's/^sdl3_fetched=//p')" 0
is "fresh sandbox: sdl3_built is 0" "$(print -r -- "$status_out" | sed -n 's/^sdl3_built=//p')" 0
is "fresh sandbox: ded_built is 0" "$(print -r -- "$status_out" | sed -n 's/^ded_built=//p')" 0
is "fresh sandbox: client_built is 0" "$(print -r -- "$status_out" | sed -n 's/^client_built=//p')" 0
is "fresh sandbox: metallib_built is 0" "$(print -r -- "$status_out" | sed -n 's/^metallib_built=//p')" 0
is "fresh sandbox: qvm_tools_built is 0" "$(print -r -- "$status_out" | sed -n 's/^qvm_tools_built=//p')" 0
is "fresh sandbox: fixture_built is 0" "$(print -r -- "$status_out" | sed -n 's/^fixture_built=//p')" 0
is "fresh sandbox: vmtest_built is 0" "$(print -r -- "$status_out" | sed -n 's/^vmtest_built=//p')" 0
is "status reports fixture_game=q3m_fixture" "$(print -r -- "$status_out" | sed -n 's/^fixture_game=//p')" "q3m_fixture"
ok "unknown subcommand exits non-zero with usage" eval '! out=$(q bogus) && [[ "$out" == *"usage:"* ]]'
ok "mod-catalog emits strictly key=value lines and install-mod rejects unknown mod IDs" eval '
  mc=$(q mod-catalog) &&
  [[ "$(print -r -- "$mc" | grep -c -v "^[a-z0-9_]*=")" == 0 ]] &&
  ! q install-mod bogus
'
ok "build-ded fails cleanly when source not fetched" eval '! out=$(q build-ded) && [[ "$out" == *"scripts/q3-native.zsh fetch"* ]]'
ok "build fails cleanly when source not fetched" eval '! out=$(q build) && [[ "$out" == *"scripts/q3-native.zsh fetch"* ]]'
ok "build-client fails cleanly when source not fetched" eval '! out=$(q build-client) && [[ "$out" == *"scripts/q3-native.zsh fetch"* ]]'
ok "shot fails cleanly when client binary is missing" eval '! out=$(q shot) && [[ "$out" == *"scripts/q3-native.zsh build"* ]]'
ok "feature-check fails cleanly when client binary is missing" eval '! out=$(q feature-check) && [[ "$out" == *"scripts/q3-native.zsh build"* ]]'
ok "restart-test fails cleanly when client binary is missing" eval '! out=$(q restart-test) && [[ "$out" == *"scripts/q3-native.zsh build"* ]]'
ok "defaults-check fails cleanly when client binary is missing" eval '! out=$(q defaults-check) && [[ "$out" == *"scripts/q3-native.zsh build"* ]]'
ok "sdl3_cmake_flags enforces static Metal-only and aligned deployment target on Darwin and dummy/no-GL on Linux" eval '
  darwin_flags=$(zsh -c "
    set -euo pipefail
    UNAME_S=Darwin
    unset MACOSX_DEPLOYMENT_TARGET
    eval \"\$(sed -n \"/^sdl3_cmake_flags()/,/^}/p\" \"$repo/scripts/q3-native.zsh\")\"
    sdl3_cmake_flags
  ") &&
  darwin_custom=$(zsh -c "
    set -euo pipefail
    UNAME_S=Darwin
    MACOSX_DEPLOYMENT_TARGET=16.0
    eval \"\$(sed -n \"/^sdl3_cmake_flags()/,/^}/p\" \"$repo/scripts/q3-native.zsh\")\"
    sdl3_cmake_flags
  ") &&
  linux_flags=$(zsh -c "
    set -euo pipefail
    UNAME_S=Linux
    eval \"\$(sed -n \"/^sdl3_cmake_flags()/,/^}/p\" \"$repo/scripts/q3-native.zsh\")\"
    sdl3_cmake_flags
  ") &&
  for req in -DSDL_SHARED=OFF -DSDL_STATIC=ON -DSDL_OPENGL=OFF -DSDL_OPENGLES=OFF -DSDL_VULKAN=OFF -DSDL_METAL=ON -DSDL_TEST_LIBRARY=OFF -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0; do
    print -r -- "$darwin_flags" | grep -qxF -- "$req" || return 1
  done &&
  print -r -- "$darwin_custom" | grep -qxF -- "-DCMAKE_OSX_DEPLOYMENT_TARGET=16.0" &&
  for req in -DSDL_SHARED=OFF -DSDL_STATIC=ON -DSDL_OPENGL=OFF -DSDL_OPENGLES=OFF -DSDL_VULKAN=OFF -DSDL_METAL=OFF -DSDL_X11=OFF -DSDL_WAYLAND=OFF -DSDL_KMSDRM=OFF -DSDL_TEST_LIBRARY=OFF; do
    print -r -- "$linux_flags" | grep -qxF -- "$req" || return 1
  done
'
ok "verify_tga_to_png converts bottom-up TGA to upright PNG and rejects black/uniform/flipped frames (even with thin sky sliver and r_speeds overlay)" eval '
  local tdir="$box/tga-test"
  mkdir -p "$tdir"
  python3 -B - "$tdir" <<PY
import struct, sys
from pathlib import Path

d = Path(sys.argv[1])
w, h = 10, 10
hdr = struct.pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, w, h, 24, 0)

def write_tga(name, top_bgr, bot_bgr):
    buf = bytearray(w * h * 3)
    for y in range(h):
        bgr = top_bgr if y >= h // 2 else bot_bgr
        for x in range(w):
            o = (y * w + x) * 3
            buf[o:o+3] = bytes(bgr)
    (d / name).write_bytes(hdr + bytes(buf))

def write_sliver_tga(name, flipped=False, floor_bgr=(126, 193, 206)):
    sw, sh = 100, 100
    shdr = struct.pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, sw, sh, 24, 0)
    buf = bytearray(sw * sh * 3)
    for y_up in range(sh):
        out_y = (sh - 1 - y_up) if not flipped else y_up
        for x in range(sw):
            if y_up < 3:
                bgr = (0, 200, 255) if (x < 25 or x >= 75) else (160, 130, 110)
            elif y_up < 85:
                bgr = (60, 110, 190)
            else:
                bgr = floor_bgr
            o = (out_y * sw + x) * 3
            buf[o:o+3] = bytes(bgr)
    (d / name).write_bytes(shdr + bytes(buf))

write_tga("ui_good.tga", (180, 180, 220), (35, 35, 45))
write_tga("ui_flipped_both_lit.tga", (35, 35, 45), (180, 180, 220))
write_tga("ui_uniform.tga", (90, 90, 90), (90, 90, 90))
(d / "black.tga").write_bytes(hdr + bytes(w * h * 3))
write_tga("scene3d_good.tga", (230, 120, 40), (80, 130, 180))
write_tga("scene3d_flipped.tga", (80, 130, 180), (230, 120, 40))
write_sliver_tga("scene3d_sliver_good.tga", flipped=False)
write_sliver_tga("scene3d_sliver_flipped.tga", flipped=True)
write_sliver_tga("scene3d_sliver_cool_floor.tga", flipped=False, floor_bgr=(120, 120, 120))
PY
  zsh -c "
    set -euo pipefail
    eval \"\$(sed -n \"/^verify_tga_to_png()/,/^}/p\" \"$repo/scripts/q3-native.zsh\")\"
    verify_tga_to_png \"$tdir/ui_good.tga\" \"$tdir/ui_good.png\" 10 10 ui
    verify_tga_to_png \"$tdir/scene3d_good.tga\" \"$tdir/scene3d_good.png\" 10 10 3d
    verify_tga_to_png \"$tdir/scene3d_sliver_good.tga\" \"$tdir/scene3d_sliver_good.png\" 100 100 3d
  " &&
  python3 -B - "$tdir/ui_good.png" <<PY
import struct, sys, zlib
raw = open(sys.argv[1], "rb").read()
assert raw.startswith(b"\x89PNG\r\n\x1a\n")
w, h, bd, ct, _, _, _ = struct.unpack(">IIBBBBB", raw[16:29])
assert (w, h, bd, ct) == (10, 10, 8, 2)
pos, idat = 8, bytearray()
while pos + 8 <= len(raw):
    ln, ty = struct.unpack(">I4s", raw[pos:pos+8])
    if ty == b"IDAT":
        idat.extend(raw[pos+8:pos+8+ln])
    pos += 12 + ln
img = zlib.decompress(bytes(idat))
stride = 1 + w * 3
assert img[1:4] == bytes((220, 180, 180)), img[1:4]
assert img[9 * stride + 1 : 9 * stride + 4] == bytes((45, 35, 35))
PY
  for bad_case in \
    "black.tga:10:10:ui" \
    "ui_uniform.tga:10:10:ui" \
    "ui_flipped_both_lit.tga:10:10:ui" \
    "scene3d_flipped.tga:10:10:3d" \
    "scene3d_sliver_flipped.tga:100:100:3d" \
    "scene3d_sliver_cool_floor.tga:100:100:3d"; do
    local -a parts=(${(s/:/)bad_case})
    local fname=$parts[1] bw=$parts[2] bh=$parts[3] mode=$parts[4]
    ! zsh -c "
      set -euo pipefail
      eval \"\$(sed -n \"/^verify_tga_to_png()/,/^}/p\" \"$repo/scripts/q3-native.zsh\")\"
      verify_tga_to_png \"$tdir/$fname\" \"$tdir/bad.png\" \"$bw\" \"$bh\" \"$mode\"
    " >/dev/null 2>&1 || return 1
  done
'
ok "verify_q3_feature_log, verify_q3_restart_log, and ../shared/applauncher/flipread.py enforce macOS Q3M_STATS/restart/trace invariants" eval '
  local ldir="$box/log-test"
  mkdir -p "$ldir"
  cat >"$ldir/core-ok.log" <<LOG
q3mtl: init complete device="Apple M5 Max" mode=offscreen size=1280x720 metallib=q3mtl.metallib metallib_load_ms=1.20ms metallib_cached=0 depth_storage=memoryless alloc_bytes=16777216 presenter_threads=0 inplace_gamma=1
q3mtl: stats frames=10 fps=250.0 gpu_avg=0.40ms gpu_p99=0.50ms gpu_worst=0.60ms flip_p50=0.40ms flip_p99=0.50ms shown=0 dropped=0 late=0 phase=0.00ms/0% [0 0 0 0 0 0 0 0 0 0] alloc=16.00MB (16777216) draws=500 vbo_draws=100 vbo_ibo_draws=0 vbo_idx=600 vbo_bytes=16384 frame_p50=4.00ms frame_p99=4.10ms submit_avg=0.20ms submit_p99=0.25ms present_gpu_avg=0.00ms present_gpu_worst=0.00ms
flare adds:8 tests:2 renders:1
q3mtl: shutdown complete alloc_bytes=0 presenter_threads=0 frames=39 draws=2900 pso_total=12 pso_after_frame1=0 geom_max=32768 vbo_allocs=1 vbo_bytes=16384 vbo_draws=300 vbo_ibo_draws=0 vbo_idx=1800 sky_draws=120 fog_draws=80 dlight_draws=60 classic_bloom=0 flare_dots=70 screenmap_passes=35 shadow_draws=140 static_tex_untracked=20 present_pass=0 present_bypass=0 present_inplace=0 present_color_allocs=0 render_encoders=180
LOG
  sed "s/vbo_idx=1800/vbo_idx=0/" "$ldir/core-ok.log" >"$ldir/core-bad-vbo-idx.log"
  cat >"$ldir/single-ok.log" <<LOG
q3mtl: init complete device="Apple M5 Max" mode=offscreen size=1280x720 metallib=q3mtl.metallib metallib_load_ms=0.10ms metallib_cached=1 depth_storage=memoryless alloc_bytes=25165824 presenter_threads=0 inplace_gamma=1
q3mtl: stats frames=10 fps=250.0 gpu_avg=0.35ms gpu_p99=0.45ms gpu_worst=0.50ms flip_p50=0.35ms flip_p99=0.45ms shown=0 dropped=0 late=0 phase=0.00ms/0% [0 0 0 0 0 0 0 0 0 0] alloc=24.00MB (25165824) draws=150 vbo_draws=80 vbo_ibo_draws=0 vbo_idx=480 vbo_bytes=16384 frame_p50=4.00ms frame_p99=4.05ms submit_avg=0.15ms submit_p99=0.20ms present_gpu_avg=0.00ms present_gpu_worst=0.00ms
q3mtl: shutdown complete alloc_bytes=0 presenter_threads=0 frames=29 draws=408 pso_total=12 pso_after_frame1=0 geom_max=16384 vbo_allocs=1 vbo_bytes=16384 vbo_draws=200 vbo_ibo_draws=0 vbo_idx=1200 sky_draws=52 fog_draws=100 dlight_draws=0 classic_bloom=0 flare_dots=0 screenmap_passes=0 shadow_draws=0 static_tex_untracked=20 present_pass=0 present_bypass=0 present_inplace=29 present_color_allocs=0 render_encoders=29
LOG
  sed "s/render_encoders=29/render_encoders=30/" "$ldir/single-ok.log" >"$ldir/single-ok-plus1.log"
  sed "s/pso_after_frame1=0/pso_after_frame1=1/" "$ldir/single-ok.log" >"$ldir/single-bad-pso.log"
  sed "s/present_color_allocs=0/present_color_allocs=1/" "$ldir/single-ok.log" >"$ldir/single-bad-pc.log"
  sed "s/render_encoders=29/render_encoders=28/" "$ldir/single-ok.log" >"$ldir/single-bad-enc-lo.log"
  sed "s/render_encoders=29/render_encoders=31/" "$ldir/single-ok.log" >"$ldir/single-bad-enc-hi.log"
  {
    for i in {0..20}; do
      print -r -- "q3mtl: init complete device=\"Apple M5 Max\" mode=offscreen size=1280x720 metallib=q3mtl.metallib metallib_load_ms=0.10ms metallib_cached=1 depth_storage=memoryless alloc_bytes=16777216 presenter_threads=0 inplace_gamma=1"
      print -r -- "q3mtl: shutdown complete alloc_bytes=0 presenter_threads=0 frames=2 draws=10 pso_total=4 pso_after_frame1=0 geom_max=4096 vbo_allocs=0 vbo_bytes=0 vbo_draws=0 vbo_ibo_draws=0 vbo_idx=0 sky_draws=0 fog_draws=0 dlight_draws=0 classic_bloom=0 flare_dots=0 screenmap_passes=0 shadow_draws=0 static_tex_untracked=0 present_pass=0 present_bypass=0 present_inplace=0 present_color_allocs=0 render_encoders=2"
    done
  } >"$ldir/restart-ok.log"
  sed "2s/presenter_threads=0/presenter_threads=1/" "$ldir/restart-ok.log" >"$ldir/restart-bad-thread.log"
  {
    for i in {0..20}; do
      local ab=$((16777216 + i * 4096))
      print -r -- "q3mtl: init complete device=\"Apple M5 Max\" mode=offscreen size=1280x720 metallib=q3mtl.metallib metallib_load_ms=0.10ms metallib_cached=1 depth_storage=memoryless alloc_bytes=$ab presenter_threads=0 inplace_gamma=1"
      print -r -- "q3mtl: shutdown complete alloc_bytes=0 presenter_threads=0 frames=2 draws=10 pso_total=4 pso_after_frame1=0 geom_max=4096 vbo_allocs=0 vbo_bytes=0 vbo_draws=0 vbo_ibo_draws=0 vbo_idx=0 sky_draws=0 fog_draws=0 dlight_draws=0 classic_bloom=0 flare_dots=0 screenmap_passes=0 shadow_draws=0 static_tex_untracked=0 present_pass=0 present_bypass=0 present_inplace=0 present_color_allocs=0 render_encoders=2"
    done
  } >"$ldir/restart-bad-creep.log"
  python3 -B - "$ldir/q3m.trace" <<PY
import sys
with open(sys.argv[1], "w", encoding="ascii") as f:
    for i in range(40):
        t = 100.0 + i * 0.004
        f.write(f"S {t:.6f}\n")
        f.write(f"F t {t:.6f} {t + 0.001:.6f} {t + 0.0011:.6f} 0.000000 1000 0.000000\n")
PY
  zsh -c "
    set -euo pipefail
    eval \"\$(sed -n \"/^verify_q3_feature_log()/,/^}/p\" \"$repo/scripts/q3-native.zsh\")\"
    eval \"\$(sed -n \"/^verify_q3_restart_log()/,/^}/p\" \"$repo/scripts/q3-native.zsh\")\"
    verify_q3_feature_log \"$ldir/core-ok.log\" core >/dev/null
    ! verify_q3_feature_log \"$ldir/core-bad-vbo-idx.log\" core >/dev/null 2>&1
    verify_q3_feature_log \"$ldir/single-ok.log\" singlepass >/dev/null
    verify_q3_feature_log \"$ldir/single-ok-plus1.log\" singlepass >/dev/null
    ! verify_q3_feature_log \"$ldir/single-bad-pso.log\" singlepass >/dev/null 2>&1
    ! verify_q3_feature_log \"$ldir/single-bad-pc.log\" singlepass >/dev/null 2>&1
    ! verify_q3_feature_log \"$ldir/single-bad-enc-lo.log\" singlepass >/dev/null 2>&1
    ! verify_q3_feature_log \"$ldir/single-bad-enc-hi.log\" singlepass >/dev/null 2>&1
    verify_q3_restart_log \"$ldir/restart-ok.log\" 20 >/dev/null
    ! verify_q3_restart_log \"$ldir/restart-bad-thread.log\" 20 >/dev/null 2>&1
    ! verify_q3_restart_log \"$ldir/restart-bad-creep.log\" 20 >/dev/null 2>&1
  " &&
  python3 -B "$repo/../shared/applauncher/flipread.py" --window 4 "$ldir/q3m.trace" >/dev/null
'
ok "fixture fails cleanly when ioq3 source not fetched" eval '! out=$(q fixture) && [[ "$out" == *"scripts/q3-native.zsh fetch"* ]]'
ok "fixture refuses retail baseq3/demoq3/missionpack game dirs" eval '
  ! out=$(Q3N_FIXTURE_GAME=baseq3 q fixture) && [[ "$out" == *"FS_CheckIdPaks"* ]] &&
  ! out=$(Q3N_FIXTURE_GAME=demoq3 q fixture) && [[ "$out" == *"FS_CheckIdPaks"* ]] &&
  ! out=$(Q3N_FIXTURE_GAME=missionpack q fixture) && [[ "$out" == *"FS_CheckIdPaks"* ]]
'
ok "jit-test fails cleanly when dedicated server binary is missing" eval '! out=$(q jit-test) && [[ "$out" == *"scripts/q3-native.zsh build-ded"* ]]'

ok "scripts/release/quake3-native.entitlements.plist contains ONLY com.apple.security.cs.allow-jit" python3 -B - "$repo/scripts/release/quake3-native.entitlements.plist" <<'PY'
import plistlib, sys

path = sys.argv[1]
raw = open(path, "rb").read()
text = raw.decode("utf-8")
for forbidden in ("allow-unsigned-executable-memory", "disable-library-validation"):
    assert forbidden not in text, f"forbidden entitlement mentioned in plist: {forbidden}"
data = plistlib.loads(raw)
assert data == {"com.apple.security.cs.allow-jit": True}, f"unexpected entitlements dict: {data}"
PY

ok "patches/quake3e/0001-vm-aarch64-map-jit.patch guards MAP_JIT, W^X unwind, icache, and Q3M_DEBUG" python3 -B - "$repo/patches/quake3e/0001-vm-aarch64-map-jit.patch" <<'PY'
import sys

patch = open(sys.argv[1], encoding="utf-8").read()
for needle in (
    "#if defined(__APPLE__) && defined(__aarch64__)",
    "#elif defined(__APPLE__) && defined(__aarch64__)",
    "MAP_PRIVATE | MAP_ANON | MAP_JIT",
    "PROT_READ | PROT_WRITE | PROT_EXEC",
    "pthread_main_np()",
    "pthread_jit_write_protect_supported_np()",
    "pthread_jit_write_protect_np( 0 )",
    "pthread_jit_write_protect_np( 1 )",
    "<libkern/OSCacheControl.h>",
    "sys_icache_invalidate(",
    "Q3M_DEBUG",
):
    assert needle in patch, f"missing expected pattern in 0001-vm-aarch64-map-jit.patch: {needle}"
PY

ok "patches/quake3e/0002-q3mtl-build.patch guards USE_METAL_API, curl, CVAR_ROM, and Metal SDLimp" python3 -B - "$repo/patches/quake3e/0002-q3mtl-build.patch" <<'PY'
import sys

patch = open(sys.argv[1], encoding="utf-8").read()
for needle in (
    "USE_METAL_API",
    "USE_VULKAN_API=0",
    "USE_OPENGL=0",
    "USE_RENDERER_DLOPEN=0",
    "ifeq ($(USE_CURL_DLOPEN),0)",
    "-lcurl",
    "SDL_GetWindowSize( SDL_window, &glw_state.window_width, &glw_state.window_height )",
    "Q3RENDMOBJ",
    "q3mtl.metallib",
    "MTLimp_GetLayer",
    "CVAR_ROM",
    "MTLimp_Init",
    "MTLimp_Shutdown",
):
    assert needle in patch, f"missing expected pattern in 0002-q3mtl-build.patch: {needle}"
PY

ok "patches/quake3e/0004-macos-platform.patch guards __APPLE__ hooks, Metal HUD keys, Fullscreen Space restore, PressAndHold, and SDL3 polish" python3 -B - "$repo/patches/quake3e/0004-macos-platform.patch" <<'PY'
import sys

patch = open(sys.argv[1], encoding="utf-8").read()
for needle in (
    "code/unix/macos_platform.m",
    "-mmacosx-version-min=$(MACOSX_DEPLOYMENT_TARGET)",
    "-fobjc-arc -Wall -Wextra -Werror",
    "ApplePressAndHoldEnabled",
    "SDL_HINT_MAC_PRESS_AND_HOLD",
    "case kVK_F9:",
    "case kVK_F10:",
    "NSWindowDidFailToEnterFullScreenNotification",
    "#define Q3_FULLSCREEN_SPACE_SETTLE 1.0",
    "{ 0.5, 1.0, 2.0, 4.0 }",
    "Sys_SetMacGameplayKeys",
    "Sys_EnsureMacFullscreenSpace",
    "#if defined(__APPLE__) && defined(USE_METAL_API)",
    "MTLimp_HasWindow",
    "MTLimp_PrepareWindowForInit",
    "S_Shutdown();",
    "REF_KEEP_WINDOW",
    "e.wheel.integer_y",
    "SDL_HINT_AUDIO_DEVICE_SAMPLE_FRAMES",
    "vid_restart keep_window",
    'Cvar_Get( "com_maxfpsUnfocused", "0"',
    "#include <stdlib.h>",
    "NSActivityUserInitiatedAllowingIdleSystemSleep | NSActivityLatencyCritical",
    '@"Quake III Native gameplay"',
    "beginActivityWithOptions:",
    "endActivity:",
    "atexit( Q3_EndLatencyActivity )",
):
    assert needle in patch, f"missing expected pattern in 0004-macos-platform.patch: {needle}"
PY

ok "patches/quake3e/0005-q3mac-defaults.patch locks r_fbo=1 (CVAR_ROM), sets crisp Metal defaults, enables Hor+ widescreen FOV (r_fovAspectAdjust 1), skips CD-key prompt, and seeds first-run competitive defaults" python3 -B - "$repo/patches/quake3e/0005-q3mac-defaults.patch" <<'PY'
import sys

patch = open(sys.argv[1], encoding="utf-8").read()
for needle in (
    "#ifdef USE_METAL_API",
    'Cvar_Get( "ui_cdkeychecked", "1", CVAR_ARCHIVE );',
    "#define DEF_COMHUNKMEGS\t\t256",
    "Com_ApplyQ3MacFirstRunDefaults",
    "FS_FOpenFileRead( Q3CONFIG_CFG, NULL, qfalse )",
    "!FS_IsBaseGame( fs_gamedir )",
    'Q_stricmp( fs_gamedir, "missionpack" ) == 0',
    'FS_ActiveModHasMenus()',
    'Q_stricmp( pak->pakGamename, fs_gamedir )',
    'Q_stricmp( dir->gamedir, fs_gamedir )',
    '"Quake III Arena"',
    'r_textureMode = ri.Cvar_Get( "r_textureMode", "GL_LINEAR_MIPMAP_LINEAR", CVAR_ARCHIVE );',
    'r_ext_max_anisotropy = ri.Cvar_Get( "r_ext_max_anisotropy", "16", CVAR_ARCHIVE_ND | CVAR_LATCH );',
    'r_fbo = ri.Cvar_Get( "r_fbo", "1", CVAR_ROM );',
    'r_ext_multisample = ri.Cvar_Get( "r_ext_multisample", "4", CVAR_ARCHIVE_ND | CVAR_LATCH );',
    'r_fovAspectAdjust = ri.Cvar_Get( "r_fovAspectAdjust", "1", CVAR_ARCHIVE );',
    'ri.Cvar_CheckRange( r_fovAspectAdjust, "0", "1", CV_INTEGER );',
    "!( fd->rdflags & RDF_NOWORLDMODEL )",
    "!Q_isnan( fd->fov_x ) && fd->fov_x > 1.0f && fd->fov_x < 179.0f",
    "newFovX > 160.0",
    "expectedUnscaledFovX",
    "goodFovX",
    "goodFovY",
    "fabs( tanHalfGood ) > 1e-4 && fabs( tanHalfBad ) > 1e-4",
    "vieworg_dx=%.2f",
    "VectorCopy( tr.refdef.vieworg, parms.or.origin );",
    "VectorCopy( tr.refdef.vieworg, parms.pvsOrigin );",
    "[q3m-fov]",
    '{ "cg_fov", "110" }',
    '{ "cg_trueLightning", "1" }',
    '{ "cg_enemyModel", "tankjr/pm" }',
    '{ "cg_enemyColors", "iiiii" }',
    '{ "cg_forceColors", "1" }',
    '{ "cg_teamRails", "2" }',
    '{ "rate", "25000" }',
    '{ "snaps", "40" }',
    '{ "cl_maxpackets", "125" }',
    '{ "cl_timeNudge", "0" }',
    '{ "cg_smoothClients", "0" }',
    '{ "cg_predictItems", "0" }',
    '{ "cl_allowDownload", "1" }',
    '{ "cg_bobup", "0" }',
    '{ "cg_bobpitch", "0" }',
    '{ "cg_bobroll", "0" }',
    '{ "cg_runpitch", "0" }',
    '{ "cg_runroll", "0" }',
    '{ "cg_drawTimer", "1" }',
    '{ "cg_crosshairHealth", "0" }',
    '{ "cg_crosshairSize", "20" }',
):
    assert needle in patch, f"missing expected pattern in 0005-q3mac-defaults.patch: {needle}"
for forbidden in (
    '{ "cg_forceModel", "1" }',
    '{ "model", "tankjr" }',
    '{ "headmodel", "tankjr" }',
):
    assert forbidden not in patch, f"forbidden player-model override still in 0005-q3mac-defaults.patch: {forbidden}"
PY

ok "patches/quake3e/0006-sv-master-writable.patch sets five default masters, drops CVAR_INIT, and archives overrides" python3 -B - "$repo/patches/quake3e/0006-sv-master-writable.patch" <<'PY'
import sys

lines = open(sys.argv[1], encoding="utf-8").read().splitlines()
files = [l for l in lines if l.startswith("+++ ")]
assert files == ["+++ b/code/qcommon/common.c"], f"unexpected files: {files}"
masters = (
    ("sv_master1", "MASTER_SERVER_NAME"),
    ("sv_master2", '"directory.ioquake3.org"'),
    ("sv_master3", '"master.maverickservers.com"'),
    ("sv_master4", '"master.ioquake3.org"'),
    ("sv_master5", '"master.quakeservers.net"'),
)
startup = [f'+\tCom_StartupVariable( "{name}" );' for name, _ in masters[3:]]
for sign, flags, slots, before in (("-", "CVAR_INIT", masters[:3], []), ("+", "CVAR_ARCHIVE_ND", masters, startup)):
    got = [l for l in lines if l.startswith(sign) and not l.startswith(sign * 3)]
    want = before + [f'{sign}\tCvar_Get( "{name}", {value}, {flags} );' for name, value in slots]
    assert got == want, f"unexpected {sign} lines: {got}"
PY

if [[ -d "$repo/renderermtl" && -x "$repo/scripts/check-q3mtl-drift.zsh" ]]; then
  ok "check-q3mtl-drift.zsh passes on current repo and rejects tampered shared file" eval '
    "$repo/scripts/check-q3mtl-drift.zsh" >/dev/null 2>&1 &&
    local dbox="$box/drift-test"
    rm -rf "$dbox"
    mkdir -p "$dbox"
    cp -R "$repo/renderermtl" "$dbox/renderermtl"
    cp -R "$repo/q3mtl" "$dbox/q3mtl"
    print -r -- "/* intentional tamper */" >>"$dbox/q3mtl/mtl_draw.m"
    ! out=$(Q3MTL_DRIFT_REPO="$dbox" "$repo/scripts/check-q3mtl-drift.zsh" 2>&1) &&
    [[ "$out" == *"zero unintended drift in q3mtl/mtl_draw.m"* ]]
  '
fi

ok "scripts/q3-native-fixture.py exists and is executable" test -x "$repo/scripts/q3-native-fixture.py"
ok "scripts/q3-native-fixture.py passes python3 syntax check" python3 -B -c "import ast, sys; ast.parse(open(sys.argv[1], encoding='utf-8').read(), filename=sys.argv[1])" "$repo/scripts/q3-native-fixture.py"
ok "tests/q3vm/vmtest.c exists and defines vmMain first" python3 -B - "$repo/tests/q3vm/vmtest.c" <<'PY'
import re, sys

src = open(sys.argv[1], encoding="utf-8").read()
assert src.strip(), "vmtest.c is empty"
funcs = re.findall(r"(?m)^(?:static\s+)?[A-Za-z_][A-Za-z0-9_*\s]*\b([A-Za-z_][A-Za-z0-9_]*)\s*\([^;]*\)\s*\{", src)
assert funcs and funcs[0] == "vmMain", f"vmMain must be the first function definition, got: {funcs[:3]}"
assert "Q3M_VMTEST_RESULT" in src
PY

ok "q3-native-fixture.py generates valid IBSP v46 + RoQ + TGA fixture and passes --audit" python3 -B - "$repo/scripts/q3-native-fixture.py" "$box/fixture-test" <<'PY'
import io, struct, subprocess, sys, zipfile
from pathlib import Path

script = Path(sys.argv[1])
out_dir = Path(sys.argv[2])

subprocess.run(
    [sys.executable, "-B", str(script), "--output-dir", str(out_dir), "--game-dir", "q3m_fixture"],
    check=True,
    stdout=subprocess.PIPE,
    stderr=subprocess.PIPE,
)
audit = subprocess.run(
    [sys.executable, "-B", str(script), "--audit", "--output-dir", str(out_dir), "--game-dir", "q3m_fixture"],
    check=True,
    stdout=subprocess.PIPE,
    stderr=subprocess.PIPE,
    text=True,
)
assert "0 non-generated files" in audit.stdout, audit.stdout

pk3 = out_dir / "q3m_fixture" / "z_q3m.pk3"
with zipfile.ZipFile(pk3, "r") as zf:
    names = set(zf.namelist())
    for req in (
        "default.cfg",
        "env/q3m_sky_up.tga",
        "maps/q3m_box.bsp",
        "models/q3m/cube.md3",
        "models/q3m/screenmap.md3",
        "models/players/sarge/lower.md3",
        "scripts/q3m.shader",
        "scripts/q3m.shaderx",
        "gfx/2d/bigchars.tga",
        "gfx/2d/crosshaira.tga",
        "gfx/2d/menuback.tga",
        "video/q3m_test.roq",
    ):
        assert req in names, f"missing {req}"
    bsp = zf.read("maps/q3m_box.bsp")
    ident, ver = struct.unpack("<2i", bsp[:8])
    assert ident == 0x50534249 and ver == 46
    lumps = [struct.unpack("<2I", bsp[8 + i * 8 : 16 + i * 8]) for i in range(17)]
    for ofs, length in lumps:
        assert ofs + length <= len(bsp)
    ents = bsp[lumps[0][0] : lumps[0][0] + lumps[0][1]].decode("ascii")
    for ent in ("worldspawn", "info_player_deathmatch", "light", "func_bobbing", "misc_portal_surface"):
        assert f'"classname" "{ent}"' in ents, f"missing entity {ent}"
    assert lumps[12][1] == 72, "expected 1 dfog_t"
    assert lumps[14][1] == 2 * 128 * 128 * 3, "expected 2x 128x128 RGB lightmaps for merged atlas"
    surfs_raw = bsp[lumps[13][0] : lumps[13][0] + lumps[13][1]]
    surf_types = [struct.unpack("<i", surfs_raw[i + 8 : i + 12])[0] for i in range(0, len(surfs_raw), 104)]
    assert 1 in surf_types and surf_types.count(4) == 2, f"expected MST_PLANAR and 2 MST_FLARE, got {surf_types}"
    roq = zf.read("video/q3m_test.roq")
    assert struct.unpack("<H", roq[:2])[0] == 0x1084
    assert struct.unpack("<H", roq[8:10])[0] == 0x1001

tamper_pk3 = out_dir / "q3m_fixture" / "z_q3m.pk3"
orig_bytes = tamper_pk3.read_bytes()

with zipfile.ZipFile(tamper_pk3, "a") as zf:
    zf.writestr("maps/retail_leak.bsp", b"not-procedural")
bad = subprocess.run(
    [sys.executable, "-B", str(script), "--audit", "--output-dir", str(out_dir), "--game-dir", "q3m_fixture"],
    stdout=subprocess.PIPE,
    stderr=subprocess.PIPE,
    text=True,
)
assert bad.returncode != 0 and "non-generated" in bad.stderr, bad.stderr

with zipfile.ZipFile(io.BytesIO(orig_bytes), "r") as zf_in:
    with zipfile.ZipFile(tamper_pk3, "w") as zf_out:
        for item in zf_in.infolist():
            data = b"tampered" if item.filename == "maps/q3m_box.bsp" else zf_in.read(item.filename)
            zf_out.writestr(item, data)
bad_mod = subprocess.run(
    [sys.executable, "-B", str(script), "--audit", "--output-dir", str(out_dir), "--game-dir", "q3m_fixture"],
    stdout=subprocess.PIPE,
    stderr=subprocess.PIPE,
    text=True,
)
assert bad_mod.returncode != 0 and "procedural mismatch" in bad_mod.stderr, bad_mod.stderr

tamper_pk3.write_bytes(orig_bytes)
fake_v1_qvm = struct.pack("<8i", 0x12721444, 1, 32, 4, 36, 0, 0, 0) + b"\x00\x00\x00\x00"
with zipfile.ZipFile(tamper_pk3, "a") as zf:
    zf.writestr("vm/qagame.qvm", fake_v1_qvm)
bad_qvm = subprocess.run(
    [sys.executable, "-B", str(script), "--audit", "--output-dir", str(out_dir), "--game-dir", "q3m_fixture"],
    stdout=subprocess.PIPE,
    stderr=subprocess.PIPE,
    text=True,
)
assert bad_qvm.returncode != 0 and "VM_MAGIC_VER2" in bad_qvm.stderr, bad_qvm.stderr

tamper_pk3.write_bytes(orig_bytes)
home_leak = out_dir / "home" / "q3m_fixture" / "leak.pk3"
home_leak.parent.mkdir(parents=True, exist_ok=True)
home_leak.write_bytes(b"PK\x05\x06" + b"\x00" * 18)
bad_home = subprocess.run(
    [sys.executable, "-B", str(script), "--audit", "--output-dir", str(out_dir), "--game-dir", "q3m_fixture"],
    stdout=subprocess.PIPE,
    stderr=subprocess.PIPE,
    text=True,
)
assert bad_home.returncode != 0 and "homepath" in bad_home.stderr, bad_home.stderr
PY

lock_dir="$box/build.lock"
lock_out=$(zsh -c "
  set -euo pipefail
  UNAME_S=Darwin
  export Q3N_BUILD_LOCK='$lock_dir'
  die() { print -r -- \"DIE:\$*\"; exit 1; }
  eval \"\$(sed -n '/^zmodload zsh\/system$/,/^TRAPTERM()/p' '$repo/scripts/q3-native.zsh')\"
  acquire_lock
  x=\$(true)
  ( true )
  [[ -d '$lock_dir' ]] && print held_after_subshells=1 || print held_after_subshells=0
  ( acquire_lock ) && print second_acquired=1 || print second_refused=1
  [[ -d '$lock_dir' ]] && print still_held_after_refusal=1 || print still_held_after_refusal=0
" 2>&1)
is "build lock stays held after acquire_lock and subshells" "$(print -r -- "$lock_out" | grep -c '^held_after_subshells=1$')" 1
is "second concurrent build refused while lock held" "$(print -r -- "$lock_out" | grep -c '^second_refused=1$')" 1
is "build lock still held after refused subshell exits" "$(print -r -- "$lock_out" | grep -c '^still_held_after_refusal=1$')" 1
ok "build lock released on exit" test ! -e "$lock_dir"
mkdir -p "$lock_dir"
ok "refused fetch does not steal existing lock" eval '! Q3N_BUILD_LOCK="$lock_dir" "$repo/scripts/q3-native.zsh" fetch >/dev/null 2>&1 && [[ -d "$lock_dir" ]]'
rmdir "$lock_dir"

ok "patches/quake3e has no stray .rej or .orig files" eval '
  stray=("$repo"/patches/quake3e/*.rej(N) "$repo"/patches/quake3e/*.orig(N))
  (( $#stray == 0 ))
'

check_patch_dir() {
  local dir=$1
  local LC_ALL=C
  local -a plist=("$dir"/*.patch(N))
  local prev=0 p base num
  for p in "${plist[@]}"; do
    base=${p:t}
    [[ "$base" =~ ^[0-9]{4}-[a-z0-9-]+\.patch$ ]] || return 1
    num=$((10#${base[1,4]}))
    (( num > prev )) || return 1
    prev=$num
    grep -q "^diff --git a/" "$p" || return 1
    ! grep -q "^diff --git a/code/SDL3/" "$p" || return 1
  done
}

ok "patches/quake3e patch series names, order, headers, and SDL3 hygiene" check_patch_dir "$repo/patches/quake3e"

bad_series="$box/bad-series"
mkdir -p "$bad_series"
print -r -- "not a diff" >"$bad_series/0001-BAD_NAME.patch"
ok "check_patch_dir rejects badly named or malformed patch" eval '! check_patch_dir "$bad_series"'

ok "apply_patches applies numbered series cleanly and rejects broken patch" eval '
  local sandbox_repo="$box/patch-repo" sandbox_patches="$box/patches-ok" sandbox_bad="$box/patches-bad"
  mkdir -p "$sandbox_repo" "$sandbox_patches" "$sandbox_bad"
  git -C "$sandbox_repo" init --quiet
  git -C "$sandbox_repo" config user.email "test@example.invalid"
  git -C "$sandbox_repo" config user.name "Test"
  print -r -- "line1" >"$sandbox_repo/hello.txt"
  git -C "$sandbox_repo" add hello.txt
  git -C "$sandbox_repo" commit --quiet -m "init"
  cat >"$sandbox_patches/0001-add-two.patch" <<PATCH
diff --git a/hello.txt b/hello.txt
--- a/hello.txt
+++ b/hello.txt
@@ -1 +1,2 @@
 line1
+line2
PATCH
  cat >"$sandbox_patches/0002-add-three.patch" <<PATCH
diff --git a/hello.txt b/hello.txt
--- a/hello.txt
+++ b/hello.txt
@@ -1,2 +1,3 @@
 line1
 line2
+line3
PATCH
  cat >"$sandbox_bad/0001-broken.patch" <<PATCH
diff --git a/hello.txt b/hello.txt
--- a/hello.txt
+++ b/hello.txt
@@ -1 +1,2 @@
 nonexistent-context
+nope
PATCH
  zsh -c "
    set -euo pipefail
    Q3_COMMIT=test
    die() { print -u2 -r -- \"DIE:\$*\"; exit 1; }
    eval \"\$(sed -n \"/^apply_patches()/,/^}/p\" \"$repo/scripts/q3-native.zsh\")\"
    apply_patches \"$sandbox_repo\" \"$sandbox_patches\"
  " &&
  [[ "$(wc -l <"$sandbox_repo/hello.txt" | tr -d " ")" == 3 ]] &&
  [[ "$(tr "\n" "," <"$sandbox_repo/.q3n-patches")" == "0001-add-two.patch,0002-add-three.patch," ]] &&
  ! zsh -c "
    set -euo pipefail
    Q3_COMMIT=test
    die() { print -u2 -r -- \"DIE:\$*\"; exit 1; }
    eval \"\$(sed -n \"/^apply_patches()/,/^}/p\" \"$repo/scripts/q3-native.zsh\")\"
    apply_patches \"$sandbox_repo\" \"$sandbox_bad\"
  " >/dev/null 2>&1
'

check_pristine_patches() {
  local src=$1 patch_dir=$2
  local check_tree="$box/q3e-pristine"
  rm -rf "$check_tree"
  mkdir -p "$check_tree"
  git -C "$src" archive "$WANT_Q3_COMMIT" | tar -x -C "$check_tree" || return 1
  git -C "$check_tree" init --quiet || return 1
  local LC_ALL=C
  local p
  for p in "$patch_dir"/*.patch(N); do
    git -C "$check_tree" apply --check "$p" || return 1
    git -C "$check_tree" apply "$p" || return 1
  done
}

if [[ -d "$repo/work/q3-native/src/quake3e/.git" ]] && \
   [[ "$(git -C "$repo/work/q3-native/src/quake3e" rev-parse HEAD 2>/dev/null || true)" == "$WANT_Q3_COMMIT" ]]; then
  ok "patches/quake3e applies cleanly to pristine pinned Quake3e archive" check_pristine_patches "$repo/work/q3-native/src/quake3e" "$repo/patches/quake3e"
fi

if git -C "$repo" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  ok "git tracks zero retail/generated assets (.pk3/.pak/.bsp/.qvm/.roq/.tga) or work/ files" eval '
    ! git -C "$repo" ls-files | grep -iE "\.(pk3|pak|bsp|qvm|roq|tga)$|^work/|quake3e(\.ded)?\.(x86_64|aarch64)$"
  '
fi

ok "Q3 scaffold files contain zero private paths or workspace pointers" eval '
  local priv="/(Users|home)/[A-Za-z0-9._-]+|7656119[0-9]{10}|(AGENTS|CLAUDE)\.md"
  local q3_wf="$repo/.github/workflows/q3-native.yml"
  [[ -f "$q3_wf" ]] || q3_wf="${repo:h:h}/.github/workflows/q3-native.yml"
  local -a files=(
    "$repo/scripts/q3-native.zsh"
    "$repo/scripts/q3-native-fixture.py"
    "$repo/scripts/test-q3-native-source.zsh"
    "$repo/scripts/test-q3-native-bundle.zsh"
    "$repo/scripts/test-q3-vm.zsh"
    "$repo"/scripts/check-q3mtl-*.zsh(N)
    "$repo/scripts/release/quake3-native.zsh"
    "$repo/scripts/release/quake3-native.entitlements.plist"
    "$repo/tests/q3vm/vmtest.c"
    "$repo/patches/quake3e/README.md"
    "$q3_wf"
    "$repo"/patches/quake3e/*.patch(N)
    "$repo"/q3mtl/*(.N)
    "$repo"/q3mtl/shaders/*(.N)
    "$repo"/q3mtl/tools/*(.N)
    "$repo"/app/*(.N)
    "$repo"/release/*(.N)
    "$repo"/release/release-notes/*(.N)
    "$repo"/release/AppIcon.icon/*(.N)
    "$repo"/release/AppIcon.icon/Assets/*(.N)
  )
  [[ ! -f "$repo/scripts/check-q3-isolation.zsh" ]] || files+=("$repo/scripts/check-q3-isolation.zsh")
  [[ ! -f "$repo/docs/q3-native.md" ]] || files+=("$repo/docs/q3-native.md")
  ! grep -n -E "$priv" "${files[@]}"
'

ok "app contains no em-dashes, en-dashes, or forbidden graphics/emulation stacks" eval '
  local q3ui="$repo/app"
  for f in Q3Theme.swift Q3NativeOnboardingModel.swift Q3NativeOnboardingViews.swift Q3NativeUpdates.swift Q3NativeMain.swift build.zsh test-handover.zsh; do
    [[ -s "$q3ui/$f" ]] || return 1
  done
  ! grep -n -e $'\''\xe2\x80\x94'\'' -e $'\''\xe2\x80\x93'\'' "$q3ui"/*(.N) &&
  ! grep -qE "OpenGL|Vulkan|MoltenVK|libglmt|Rosetta|Zink|Wine" "$q3ui"/*.swift &&
  grep -q -- "-strict-concurrency=complete" "$q3ui/build.zsh" &&
  ! grep -qE "PlatformGame\.swift|OldInstall\.swift" "$q3ui/build.zsh"
'

ok "official Steam App 2200 hero and logo artwork files exist with expected dimensions and sha256" python3 -B - "$repo" <<'PY'
import hashlib, pathlib, struct, sys

root = pathlib.Path(sys.argv[1])
hero = root / "docs/design-assets/q3-steam-library-hero.jpg"
logo = root / "docs/design-assets/q3-steam-logo.png"
art_md = root / "release/ART.md"
if not art_md.is_file():
    art_md = root / "ART.md"
art_text = art_md.read_text(encoding="utf-8")

hero_bytes = hero.read_bytes()
assert hero_bytes.startswith(b"\xff\xd8"), "hero is not a JPEG"
hero_sha = hashlib.sha256(hero_bytes).hexdigest()
assert hero_sha == "5adf605cab4d4957b5f2cc4bb585c3b06e7f379538367aa9d07a0c9c31b323c6", hero_sha
assert hero_sha in art_text, "hero sha256 missing from ART.md"

logo_bytes = logo.read_bytes()
assert logo_bytes.startswith(b"\x89PNG\r\n\x1a\n"), "logo is not a PNG"
w, h, bd, ct = struct.unpack(">IIBB", logo_bytes[16:26])
assert (w, h, bd, ct) == (1280, 720, 8, 6), (w, h, bd, ct)
logo_sha = hashlib.sha256(logo_bytes).hexdigest()
assert logo_sha == "c6d0ac3e3ca3526da0ae8066a8689ea0d7894b3c292d45a305f0680b3081ce7e", logo_sha
assert logo_sha in art_text, "logo sha256 missing from ART.md"
PY

ok "Q3 unified launcher artwork (q3-background.jpg and q3-logo.png), ART.md, shared shell, and copy guardrails pass" python3 -B - "$repo" <<'PY'
import hashlib, pathlib, re, struct, sys

root = pathlib.Path(sys.argv[1])
bg = root / "app/Resources/Art/q3-background.jpg"
logo = root / "app/Resources/Art/q3-logo.png"

bg_bytes = bg.read_bytes()
assert bg_bytes.startswith(b"\xff\xd8"), "q3-background.jpg is not a JPEG"
bg_sha = hashlib.sha256(bg_bytes).hexdigest()
assert bg_sha == "9ceef5314b618dfe49215799e1e1861c9d7224b74ca4065601e0fd8f84d357e0", bg_sha

logo_bytes = logo.read_bytes()
assert logo_bytes.startswith(b"\x89PNG\r\n\x1a\n"), "q3-logo.png is not a PNG"
w, h, bd, ct = struct.unpack(">IIBB", logo_bytes[16:26])
assert (w, h, bd, ct) == (1108, 462, 8, 6), (w, h, bd, ct)
logo_sha = hashlib.sha256(logo_bytes).hexdigest()
assert logo_sha == "ebd3b83923a05d23729aa441121f76d9f7c9ba99bfa10085b55fd629624854bc", logo_sha

for rel in ("ART.md", "release/ART.md"):
    p = root / rel
    if p.is_file():
        txt = p.read_text(encoding="utf-8")
        assert bg_sha in txt, f"q3-background.jpg sha256 missing from {rel}"
        assert logo_sha in txt, f"q3-logo.png sha256 missing from {rel}"

build_src = (root / "app/build.zsh").read_text(encoding="utf-8")
assert "Resources/Art/q3-background.jpg" in build_src
assert "Resources/Art/q3-logo.png" in build_src
assert "launcher-sources.list" in build_src
assert not re.search(r"docs/design-assets|docs/designs", build_src), "app/build.zsh must not depend on docs/design*"

script_src = (root / "scripts/q3-native.zsh").read_text(encoding="utf-8")
assert not re.search(r"docs/design-assets/q3-|docs/designs", script_src), "q3-native.zsh must not depend on docs/design*"

rel_src = (root / "scripts/release/quake3-native.zsh").read_text(encoding="utf-8")
assert 'APP_NAME="Quake III Native"' in rel_src
assert "BUNDLE_ID=cz.jandrly.quake3onmac" in rel_src
assert "Resources/Art/q3-background.jpg" in rel_src
assert "Resources/Art/q3-logo.png" in rel_src

views_src = (root / "app/Q3NativeOnboardingViews.swift").read_text(encoding="utf-8")
for needle in ("Performance HUD", "Quake III Arena"):
    assert needle in views_src, f"missing {needle!r} in Q3NativeOnboardingViews.swift"
assert "Metal Performance HUD" not in views_src
for literal in re.findall(r'"([^"\\]*(?:\\.[^"\\]*)*)"', views_src):
    assert not re.search(r"\bmetal\b", literal, re.I), f"redundant Metal UI copy in Q3NativeOnboardingViews.swift: {literal!r}"
for swift_file in (root / "app").glob("*.swift"):
    txt = swift_file.read_text(encoding="utf-8")
    assert "LAUNCHER_PREVIEW" not in txt, f"LAUNCHER_PREVIEW found in {swift_file.name}"
PY

ok "Q3NativeOnboardingModel backend key contract and UI zero-jargon checks pass" python3 -B - "$repo/app" "$repo/scripts/q3-native.zsh" <<'PY'
import pathlib, re, sys

q3ui = pathlib.Path(sys.argv[1])
script_src = pathlib.Path(sys.argv[2]).read_text(encoding="utf-8")
model_src = (q3ui / "Q3NativeOnboardingModel.swift").read_text(encoding="utf-8")
views_src = (q3ui / "Q3NativeOnboardingViews.swift").read_text(encoding="utf-8")
main_src = (q3ui / "Q3NativeMain.swift").read_text(encoding="utf-8")

emitted = set(re.findall(r'print -r -- "([a-z0-9_]+)=', script_src))
consumed = set()
for src in (model_src, views_src, main_src):
    for key in re.findall(r'(?:status|values|folderLines|looked)\["([a-z0-9_]+)"\]', src):
        consumed.add(key)
missing_keys = sorted(consumed - emitted)
assert not missing_keys, f"Swift UI reads status keys not emitted by q3-native.zsh: {missing_keys}"

jargon = re.compile(r"\b(cvar|qvm|jit|eocd|metallib|applauncher|q3mtl|quake3e|sdl3|fs_game|fs_basepath|fs_homepath|com_maxfps|sv_pure)\b", re.I)
for literal in re.findall(r'"([^"\\]*(?:\\.[^"\\]*)*)"', views_src):
    if literal in ("depot_message", "steam_message"):
        continue
    assert not jargon.search(literal), f"dev jargon in Q3NativeOnboardingViews UI string: {literal!r}"
PY

ok "test-q3-vm.zsh trap cleanup preserves TMP_DIR across subshells and function returns" eval '
  local td
  td=$(zsh -c "
    set -euo pipefail
    TMP_DIR=\$(mktemp -d \"$box/vm-trap.XXXXXX\")
    eval \"\$(sed -n \"/^cleanup()/,/^trap .* TERM$/p\" \"$repo/scripts/test-q3-vm.zsh\")\"
    sub() { print -r -- ok; }
    x=\$(sub)
    [[ -d \"\$TMP_DIR\" ]] || exit 1
    sub >/dev/null
    [[ -d \"\$TMP_DIR\" ]] || exit 1
    print -r -- \"\$TMP_DIR\"
  ") &&
  [[ -n "$td" && ! -e "$td" ]]
'

ok "q3mtl/tools/Makefile default goal builds mtlshadercheck (not a shader .air)" eval '
  out=$(make -n -C "$repo/q3mtl/tools" OUT_DIR="$box/tools-out") &&
  [[ "$out" == *"mtlshadercheck.m"* && "$out" == *"-o $box/tools-out/mtlshadercheck"* && "$out" != *".air"* ]]
'

ok ".github/workflows/q3-native.yml parses as valid YAML, is zero-secret, and runs required linux, arm64, engine, launcher, and gate checks" eval '
  local q3_wf="$repo/.github/workflows/q3-native.yml"
  [[ -f "$q3_wf" ]] || q3_wf="${repo:h:h}/.github/workflows/q3-native.yml"
  python3 -B - "$q3_wf" <<PY
import json, re, subprocess, sys

path = sys.argv[1]
raw = open(path, encoding="utf-8").read()
assert not re.search(r"\bsecrets\s*[.\[]", raw), "workflow must not reference secrets"
try:
    import yaml
    doc = yaml.safe_load(raw)
except ModuleNotFoundError:
    rendered = subprocess.check_output(
        ["ruby", "-ryaml", "-rjson", "-e", "puts JSON.generate(YAML.safe_load(File.read(ARGV[0])))", path],
        text=True,
    )
    doc = json.loads(rendered)
assert isinstance(doc, dict)
on_cfg = doc.get(True) if True in doc else (doc.get("on") if "on" in doc else doc.get("true"))
assert isinstance(on_cfg, dict)
push_branches = set((on_cfg.get("push") or {}).get("branches") or [])
assert "main" in push_branches, f"missing main in push branches: {push_branches}"
pr_branches = set((on_cfg.get("pull_request") or {}).get("branches") or [])
assert "main" in pr_branches, f"missing main in PR branches: {pr_branches}"
assert doc.get("permissions") == {"contents": "read"}
jobs = doc.get("jobs") or {}
assert {"linux", "linux-arm64", "mac-engine", "mac-launcher", "gate"}.issubset(jobs.keys()), f"missing jobs: {jobs.keys()}"
assert jobs["linux-arm64"].get("runs-on") == "ubuntu-24.04-arm"
assert jobs["mac-engine"].get("runs-on") == "nomac"
assert jobs["mac-launcher"].get("runs-on") == "nomac"
assert jobs["gate"].get("if") == "always()"
assert set(jobs["gate"].get("needs") or []) == jobs.keys() - {"gate"}
linux_runs = "\n".join(s.get("run", "") for s in (jobs["linux"].get("steps") or []))
for needle in [
    "test-q3-native-source.zsh",
    "test-q3-native-bundle.zsh",
    "q3-native.zsh fetch",
    "q3-native.zsh build-ded",
    "q3-native.zsh build",
    "check-q3mtl-shim.zsh",
    "check-q3mtl-shaders.zsh",
    "check-q3mtl-drift.zsh",
    "q3-native.zsh fixture",
    "q3-native.zsh shot",
    "q3-native.zsh feature-check",
    "q3-native.zsh restart-test",
    "q3-native.zsh defaults-check",
    "q3-native.zsh jit-test",
]:
    assert needle in linux_runs, f"missing linux step command: {needle}"
arm_runs = "\n".join(s.get("run", "") for s in (jobs["linux-arm64"].get("steps") or []))
for needle in [
    "q3-native.zsh fetch",
    "q3-native.zsh build-ded",
    "q3-native.zsh fixture",
    "q3-native.zsh jit-test",
]:
    assert needle in arm_runs, f"missing linux-arm64 step command: {needle}"
mac_runs = "\n".join(s.get("run", "") for s in (jobs["mac-engine"].get("steps") or []))
for needle in [
    "test-q3-native-bundle.zsh --darwin",
    "check-q3mtl-shim.zsh",
    "check-q3mtl-shaders.zsh",
    "check-q3mtl-drift.zsh",
    "q3-native.zsh fetch",
    "q3-native.zsh build-ded",
    "q3-native.zsh build",
    "q3-native.zsh fixture",
    "q3-native.zsh jit-test",
    "q3-native.zsh shot",
    "q3-native.zsh feature-check",
    "q3-native.zsh restart-test",
    "q3-native.zsh defaults-check",
    "q3-native.zsh bundle",
    "make -C q3mtl/tools check",
    "app/build.zsh",
    "codesign --verify --deep --strict",
    "com.apple.security.cs.allow-jit",
]:
    assert needle in mac_runs, f"missing mac-engine step command: {needle}"
launcher_runs = "\n".join(s.get("run", "") for s in (jobs["mac-launcher"].get("steps") or []))
for needle in ["app/build.zsh --render", "app/test-handover.zsh"]:
    assert needle in launcher_runs, f"missing mac-launcher step command: {needle}"
PY
'

if [[ -x "$repo/scripts/check-q3-isolation.zsh" ]]; then
  iso_repo="$box/iso-repo"
  mkdir -p "$iso_repo"
  git -C "$iso_repo" init --quiet
  git -C "$iso_repo" config user.email "test@example.invalid"
  git -C "$iso_repo" config user.name "Test"
  print -r -- "base" >"$iso_repo/README.md"
  git -C "$iso_repo" add README.md
  git -C "$iso_repo" commit --quiet -m "base"
  base_sha=$(git -C "$iso_repo" rev-parse HEAD)
  mkdir -p "$iso_repo/scripts"
  print -r -- "ok" >"$iso_repo/scripts/q3-native.zsh"
  git -C "$iso_repo" add scripts/q3-native.zsh
  git -C "$iso_repo" commit --quiet -m "q3 only"
  ok "check-q3-isolation.zsh passes on clean Q3-only diff" env Q3_ISOLATION_REPO="$iso_repo" "$repo/scripts/check-q3-isolation.zsh" "$base_sha"

  for bad_path in \
    renderermtl/mtl_device.m \
    glmt/src/context.c \
    app/kit/Package.swift \
    app/games/firststart/QLNativeOnboardingModel.swift \
    patches/ioquakezero/0001-renderermtl-build.patch \
    scripts/ql-native.zsh \
    scripts/test-ql-native-source.zsh \
    scripts/check-mtl-shim.zsh \
    release/quakelive-native/README.md; do
    git -C "$iso_repo" reset --quiet --hard "$base_sha"
    git -C "$iso_repo" clean --quiet -fdx
    mkdir -p "$iso_repo/${bad_path:h}"
    print -r -- "touch" >"$iso_repo/$bad_path"
    git -C "$iso_repo" add "$bad_path"
    git -C "$iso_repo" commit --quiet -m "touch $bad_path"
    ok "check-q3-isolation.zsh rejects $bad_path" eval '
      ! out=$(Q3_ISOLATION_REPO="$iso_repo" "$repo/scripts/check-q3-isolation.zsh" "$base_sha" 2>&1) &&
      [[ "$out" == *"$bad_path"* ]]
    '
  done
fi

ok "scripts/release/quake3-native.zsh declares onmac-io 1.0.1 release metadata, functions, paths, and licenses" zsh -c '
  set -euo pipefail
  repo=$1
  cd "$repo"
  source scripts/release/quake3-native.zsh
  [[ "$GAME" == "quake3-native" ]]
  [[ "$REPO" == "jdrly/onmac-io" ]]
  [[ "$TAG_PREFIX" == "quake3-v" ]]
  [[ "$APP_NAME" == "Quake III Native" ]]
  [[ "$BUNDLE_ID" == "cz.jandrly.quake3onmac" ]]
  [[ "$APP_VERSION" == "1.0.1" ]]
  [[ "$FEED_URL" == "https://quake3.onmac.io/appcast.xml" ]]
  [[ "$MACOS_MIN" == "15.0" ]]
  [[ "$NEEDS_COMPONENTS" == "0" ]]
  [[ "$ENTITLEMENTS" == "scripts/release/quake3-native.entitlements.plist" ]]
  [[ "${ENTITLEMENTS_MACHO[*]}" == "Contents/MacOS/quake3e.aarch64" ]]
  [[ "$ENTITLEMENTS_APP" == "0" ]]
  [[ "$NOTES" == "release/release-notes/1.0.1.md" && -s "$NOTES" ]]
  [[ "$(head -n 1 "$NOTES")" == *"$APP_VERSION"* ]]
  for fn in release_build release_commit release_macho release_check release_verify_signed; do
    (( $+functions[$fn] ))
  done
  [[ "$(print -rl -- "${LICENSES[@]}" | LC_ALL=C sort | tr "\n" ",")" == "BarlowCondensed-OFL.txt,Quake3e-GPL-2.0.txt,SDL3-zlib.txt,Sparkle-LICENSE.txt,applauncher-LGPL-2.1.txt,launcher-kit-MIT.txt," ]]
  for p in "${PUBLIC_PATHS[@]}" "${PUBLIC_NEED[@]}" "${PUBLIC_ART[@]}"; do
    [[ -e "$p" ]] || { print -u2 -r -- "missing release path: $p"; exit 1; }
  done
  for req in ../../.github/workflows/q3-native.yml ../shared/kit/LICENSE ../shared/kit/launcher-sources.list \
             ../shared/kit/Resources/Fonts/BarlowCondensed-Bold.ttf ../shared/kit/Resources/Fonts/BarlowCondensed-OFL.txt \
             app/Resources/Art/q3-background.jpg app/Resources/Art/q3-logo.png \
             release/release-notes/1.0.1.md release/README.md release/ART.md release/LICENSE \
             release/AppIcon.icon/icon.json release/AppIcon.icon/Assets/medallion.svg \
             release/AppIcon.icon/Assets/crescent.svg release/AppIcon.icon/Assets/spikes.svg \
             release/images/quake3.jpg release/images/window.png; do
    (( ${PUBLIC_NEED[(Ie)$req]} )) || { print -u2 -r -- "PUBLIC_NEED missing: $req"; exit 1; }
  done
  for art in app/Resources/Art/q3-background.jpg app/Resources/Art/q3-logo.png \
             docs/design-assets/q3-steam-library-hero.jpg docs/design-assets/q3-steam-logo.png; do
    (( ${PUBLIC_ART[(Ie)$art]} )) || { print -u2 -r -- "PUBLIC_ART missing: $art"; exit 1; }
  done
  for lic in "${LICENSES[@]}"; do
    grep -qF "$lic" app/build.zsh || { print -u2 -r -- "app/build.zsh missing $lic"; exit 1; }
    grep -qF "$lic" app/Q3NativeOnboardingModel.swift || { print -u2 -r -- "Q3NativeOnboardingModel.swift missing $lic"; exit 1; }
  done
' _ "$repo"

ok "release config and docs have zero jdrly/quake3-on-mac leftovers, valid paths, and synced mirrors" eval '
  ! grep -nF "jdrly/quake3-on-mac" \
    "$repo/scripts/release/quake3-native.zsh" \
    "$repo/README.md" "$repo/release/README.md" \
    "$repo/ART.md" "$repo/release/ART.md" \
    "$repo"/release/release-notes/*.md \
    "$repo/docs/q3-native.md" &&
  ! grep -nE "(^|[^/])release/quake3-native/" \
    "$repo/README.md" "$repo/release/README.md" \
    "$repo/ART.md" "$repo/release/ART.md" \
    "$repo"/release/release-notes/*.md \
    "$repo/docs/q3-native.md" &&
  ! grep -nE "(^|[^/])scripts/release-native\.zsh" "$repo/README.md" "$repo/release/README.md" "$repo/docs/q3-native.md" &&
  grep -qF "../shared/scripts/release-native.zsh" "$repo/README.md" &&
  grep -qF "../shared/scripts/release-native.zsh" "$repo/docs/q3-native.md" &&
  grep -qF "https://quake3.onmac.io/appcast.xml" "$repo/README.md" &&
  grep -qF "https://quake3.onmac.io/appcast.xml" "$repo/release/release-notes/1.0.0.md" &&
  grep -qF "https://quake3.onmac.io/appcast.xml" "$repo/docs/q3-native.md" &&
  grep -qF "quake3-v1.0.1" "$repo/README.md" &&
  grep -qF "quake3-v1.0.1" "$repo/docs/q3-native.md" &&
  ! grep -nF "Metal Performance HUD" "$repo"/release/release-notes/*.md "$repo/README.md" "$repo/release/README.md" "$repo/docs/q3-native.md" &&
  [[ -s "$repo/release/README.md" ]] &&
  grep -qF "macOS 15.0" "$repo/README.md" &&
  grep -qF "macOS 15.0" "$repo/release/README.md" &&
  grep -qF "https://quake3.onmac.io/appcast.xml" "$repo/release/README.md" &&
  cmp -s "$repo/ART.md" "$repo/release/ART.md" &&
  cmp -s "$repo/LICENSE" "$repo/release/LICENSE" &&
  [[ -s "$repo/release/images/quake3.jpg" && -s "$repo/release/images/window.png" ]]
'

rm -rf "$box"
print -r -- "$pass checks, $failed failures"
(( failed == 0 ))
