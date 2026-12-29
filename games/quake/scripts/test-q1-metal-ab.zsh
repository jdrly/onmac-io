#!/bin/zsh
set -uo pipefail
here="${0:A:h}"
repo="${here:h}"

box="${1:-${TMPDIR:-/tmp}/q1-metal-ab-test.$$}"
[[ "$box" == /* ]] || box="$PWD/$box"
rm -rf "$box"; mkdir -p "$box"
box="${box:A}"

export HOME="$box/home"
mkdir -p "$HOME"
export QL_WORK="$box/work"

checks=0 failures=0
ok() {
  local what=$1; shift
  checks=$((checks + 1))
  if "$@" >/dev/null 2>&1; then
    print -r -- "ok   $what"
  else
    failures=$((failures + 1))
    print -r -- "FAIL $what"
  fi
}

ok "q1-metal-ab.zsh exists, is executable, and passes zsh -n" eval '[[ -x "$here/q1-metal-ab.zsh" ]] && zsh -n "$here/q1-metal-ab.zsh"'
ok "q1-metal-ab.zsh --help prints usage cleanly" eval '"$here/q1-metal-ab.zsh" --help | grep -q -- "--max-inflight"'
ok "q1-metal-ab.zsh rejects unknown option" eval '! "$here/q1-metal-ab.zsh" --bogus-flag'

pngcheck_bin="$repo/work/q1-metal/bin/pngcheck"
if [[ ! -x "$pngcheck_bin" ]]; then
  pngcheck_bin="$box/pngcheck"
  cc -O2 -Wall -Wextra -Werror "$repo/q1mtl/tools/pngcheck.c" -lz -lm -o "$pngcheck_bin" >/dev/null 2>&1 || true
fi
ok "pngcheck binary available for PSNR/correlation tests" test -x "$pngcheck_bin"

python3 - "$box" <<'PY'
import os, struct, zlib, sys

box = sys.argv[1]

def write_png(path, w, h, rgb):
    raw = bytearray()
    for y in range(h):
        raw.append(0)
        raw.extend(rgb[y * w * 3:(y + 1) * w * 3])
    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xffffffff)
    ihdr = struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)
    idat = zlib.compress(bytes(raw), 6)
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", idat) + chunk(b"IEND", b""))

w, h = 64, 48
base = bytearray(w * h * 3)
near = bytearray(w * h * 3)
far = bytearray(w * h * 3)
for y in range(h):
    for x in range(w):
        o = (y * w + x) * 3
        r = (x * 4) % 256
        g = (y * 5) % 256
        b = ((x + y) * 3) % 256
        base[o:o+3] = bytes((r, g, b))
        near[o:o+3] = bytes((min(255, r + 2), max(0, g - 2), b))
        far[o:o+3] = bytes((255 - r, 255 - g, 255 - b))

write_png(os.path.join(box, "base.png"), w, h, base)
write_png(os.path.join(box, "same.png"), w, h, base)
write_png(os.path.join(box, "near.png"), w, h, near)
write_png(os.path.join(box, "far.png"), w, h, far)
write_png(os.path.join(box, "black.png"), w, h, bytearray(w * h * 3))
PY

out_same=$("$pngcheck_bin" "$box/base.png" --diff-from "$box/same.png" --min-psnr 30 --min-corr 0.99 2>&1); code_same=$?
ok "pngcheck identical PNGs pass --min-psnr 30 --min-corr 0.99" eval '[[ $code_same == 0 && "$out_same" == *"mae=0.0000"* && "$out_same" == *"corr=1.0000"* ]]'

out_near=$("$pngcheck_bin" "$box/base.png" --diff-from "$box/near.png" --min-psnr 30 --min-corr 0.99 --max-mae 3.0 2>&1); code_near=$?
ok "pngcheck near-identical PNGs pass PSNR>=30 dB, corr>=0.99, MAE<=3" eval '[[ $code_near == 0 && "$out_near" == *"psnr="* && "$out_near" == *"corr="* ]]'

ok "pngcheck inverted PNG fails --min-psnr 30" eval '! "$pngcheck_bin" "$box/base.png" --diff-from "$box/far.png" --min-psnr 30'
ok "pngcheck inverted PNG fails --min-corr 0.50" eval '! "$pngcheck_bin" "$box/base.png" --diff-from "$box/far.png" --min-corr 0.50'

ok "q1-metal.zsh parity --compare passes on near PNGs" env Q1M_PNGCHECK="$pngcheck_bin" "$here/q1-metal.zsh" parity --compare "$box/base.png" "$box/near.png"
ok "q1-metal.zsh parity --compare fails on inverted PNGs" eval '! env Q1M_PNGCHECK="$pngcheck_bin" "$here/q1-metal.zsh" parity --compare "$box/base.png" "$box/far.png"'
ok "q1-metal.zsh parity --compare rejects all-black PNGs" eval '! env Q1M_PNGCHECK="$pngcheck_bin" "$here/q1-metal.zsh" parity --compare "$box/black.png" "$box/black.png"'

mkfix_bin="$repo/work/q1-metal/bin/mkq1fixture"
if [[ ! -x "$mkfix_bin" ]]; then
  mkfix_bin="$box/mkq1fixture"
  cc -O2 -Wall -Wextra -Werror "$repo/q1mtl/tools/mkq1fixture.c" -lm -o "$mkfix_bin" >/dev/null 2>&1 || true
fi
mkdir -p "$QL_WORK/q1-metal/bin"
cp -f "$pngcheck_bin" "$QL_WORK/q1-metal/bin/pngcheck"
cp -f "$mkfix_bin" "$QL_WORK/q1-metal/bin/mkq1fixture"

mkdir -p "$box/standin/glmt" "$box/standin/mtl"
standin() {
  cat >"$1" <<SH
#!/bin/sh
sdir=""
prev=""
for a in "\$@"; do
  if [ "\$prev" = "sshot_dir" ]; then sdir="\$a"; fi
  prev="\$a"
done
mkdir -p "\$sdir"
cp "$box/$2" "\$sdir/q1m_parity.png"
${3:-}
SH
  chmod +x "$1"
}
standin "$box/standin/mtl/ezquake" base.png 'echo "q1mtl: init complete backend=null size=64x48"'
standin "$box/standin/glmt/ezQuake" near.png 'echo "glmt standin" > "$GLMT_LOG"'
standin "$box/standin/glmt/ezQuake_bad" far.png
print -r -- "dummy libglmt" >"$box/standin/glmt/libglmt.dylib"

ok "q1-metal.zsh parity runs stand-in q1mtl vs glmt and passes PSNR>=30 dB" env \
  Q1M_PNGCHECK="$pngcheck_bin" \
  Q1M_PARITY_SIZE=64x48 \
  Q1M_PARITY_MTL_BIN="$box/standin/mtl/ezquake" \
  Q1M_GLMT_BIN="$box/standin/glmt/ezQuake" \
  Q1M_BUILD_LOCK="$box/parity.lock" \
  "$here/q1-metal.zsh" parity q1mtl

ok "q1-metal.zsh parity rejects mismatched stand-in render" eval '! env Q1M_PNGCHECK="$pngcheck_bin" Q1M_PARITY_SIZE=64x48 Q1M_PARITY_MTL_BIN="$box/standin/mtl/ezquake" Q1M_GLMT_BIN="$box/standin/glmt/ezQuake_bad" Q1M_BUILD_LOCK="$box/parity2.lock" "$here/q1-metal.zsh" parity q1mtl'

mkdir -p "$box/mock-busy-bin" "$box/mock-idle-bin" "$box/ab-standin"
cat >"$box/mock-busy-bin/pgrep" <<'SH'
#!/bin/sh
echo "99999 ioquakelive.arm"
exit 0
SH
cat >"$box/mock-idle-bin/pgrep" <<'SH'
#!/bin/sh
exit 1
SH
chmod +x "$box/mock-busy-bin/pgrep" "$box/mock-idle-bin/pgrep"

cat >"$box/ab-standin/mtl_td" <<'SH'
#!/bin/sh
con=""
prev=""
for a in "$@"; do
  if [ "$prev" = "-condebug" ]; then con="$a"; fi
  prev="$a"
done
echo "597 frames   0.5 seconds 1194.0 fps" >"$con"
echo "q1mtl: shutdown complete mode=full backend=metal alloc_bytes=125829120 presenter_threads=0 pso_count=558 pso_after_frame1=0 pso_cvar_rebuild=0 ring_slot_bytes=910512 frames=600 draws=12000 hud_draws=500 world_draws=5000 lm_dirty=10 alias_draws=1000 sprite_draws=500 lm_compute=0 passes=600 clears=600 textures=100 uploads=100 buffers=16 buf_updates=600 states=1000 programs=4 restarts=0 present_inplace=600 present_post=0 render_encoders=600 enc_per_frame=1.00 world_outlines=0"
SH
cat >"$box/ab-standin/glmt_td" <<'SH'
#!/bin/sh
con=""
prev=""
for a in "$@"; do
  if [ "$prev" = "-condebug" ]; then con="$a"; fi
  prev="$a"
done
echo "597 frames   0.6 seconds 995.0 fps" >"$con"
echo "glmt: frame ms: median 1.00, 99% 1.20, worst 1.40, backend's worst: submit 0.40" >"$GLMT_LOG"
SH
cat >"$box/ab-standin/hang_td" <<'SH'
#!/bin/sh
sleep 30
SH
chmod +x "$box/ab-standin/mtl_td" "$box/ab-standin/glmt_td" "$box/ab-standin/hang_td"

busy_out=$(env PATH="$box/mock-busy-bin:$PATH" Q1AB_ALLOW_NON_DARWIN=1 Q1M_BUILD_LOCK="$box/ab-busy.lock" \
  "$here/q1-metal-ab.zsh" --runs 1 --no-probe --no-gate --mtl-app "$box/ab-standin/mtl_td" --glmt-app "$box/ab-standin/glmt_td" --out "$box/ab_busy" 2>&1 || true)
ok "q1-metal-ab.zsh refuses to run when another game process is active" eval '[[ "$busy_out" == *"game or Wine process is running"* && ! -d "$box/ab_busy" ]]'

order_out=$(env PATH="$box/mock-idle-bin:$PATH" Q1AB_ALLOW_NON_DARWIN=1 Q1M_BUILD_LOCK="$box/ab-order.lock" \
  "$here/q1-metal-ab.zsh" --runs 3 --no-probe --no-gate --mtl-app "$box/ab-standin/mtl_td" --glmt-app "$box/ab-standin/glmt_td" --out "$box/ab_order" 2>&1)
ok "q1-metal-ab.zsh executes rounds in rotating interleaved order (A/B, B/A, A/B)" python3 -c '
import re, sys
rounds = re.findall(r"round (\d+)/3: (\w+)", sys.argv[1])
assert rounds == [("1","q1mtl"),("1","glmt"),("2","glmt"),("2","q1mtl"),("3","q1mtl"),("3","glmt")], rounds
' "$order_out"

ok "q1-metal-ab.zsh enforces --timeout on a hanging binary" eval '
  env PATH="$box/mock-idle-bin:$PATH" Q1AB_ALLOW_NON_DARWIN=1 Q1M_BUILD_LOCK="$box/ab-to.lock" \
    "$here/q1-metal-ab.zsh" --runs 1 --timeout 1 --no-probe --no-gate \
    --mtl-app "$box/ab-standin/hang_td" --glmt-app "$box/ab-standin/glmt_td" --out "$box/ab_timeout" >/dev/null 2>&1
  [[ "$(cat "$box/ab_timeout/run_1_q1mtl.rc")" == "124" ]]
'

cp "$box/ab-standin/mtl_td" "$QL_WORK/q1-metal/bin/ezquake"
missing_out=$(env PATH="$box/mock-idle-bin:$PATH" Q1AB_ALLOW_NON_DARWIN=1 Q1M_BUILD_LOCK="$box/ab-missing.lock" \
  "$here/q1-metal-ab.zsh" --runs 1 --no-probe --no-gate --mtl-app "$box/no-such.app" --glmt-app "$box/ab-standin/glmt_td" --out "$box/ab_missing" 2>&1)
code=$?
ok "q1-metal-ab.zsh refuses a missing --mtl-app instead of using the built binary" eval '[[ $code != 0 && "$missing_out" == *"q1mtl binary not found at $box/no-such.app"* ]]'

python3 - "$box" <<'PY'
import json, os, sys

box = sys.argv[1]

def write_ab_case(dirname, mtl_gpu_avg, mtl_gpu_p99, glmt_gpu_avg, glmt_gpu_p99, pso1=0, cb_err=0, bad_wall=False, paced=False):
    d = os.path.join(box, dirname)
    os.makedirs(d, exist_ok=True)
    json.dump({
        "demo": "q1mtl",
        "size": "3840x2160",
        "runs": 3,
        "max_inflight": 1,
        "fps_cap": 77 if paced else 0,
        "uptime": "12:00 up 1 day, load averages: 1.00 1.00 1.00",
        "ncpu": "16",
        "mtl_bin": "/tmp/QuakeMetal.app/Contents/MacOS/ezquake",
        "glmt_bin": "/tmp/ezQuake.app/Contents/MacOS/ezQuake",
        "probe": True,
        "arms": ["q1mtl", "glmt"],
    }, open(os.path.join(d, "meta.json"), "w"), indent=2)

    trace_lines = []
    for f in range(120):
        t = 100.0 + f * 0.002
        trace_lines.append(f"S {t:.6f}\n")
        trace_lines.append(f"F t {t:.6f} {t + 0.001:.6f} {t + 0.0011:.6f} 0.000000 1 0.000000\n")
    trace_txt = "".join(trace_lines)
    timedemo = "" if paced else "597 frames   {} seconds {} fps\n"

    for r in range(1, 4):
        mtl_union = mtl_gpu_avg * 597.0
        glmt_union = glmt_gpu_avg * 597.0
        mtl_top = ",".join(f"{mtl_gpu_p99 + 0.1 - 0.02 * i:.3f}" if i < 5 else f"{mtl_gpu_p99:.3f}" for i in range(12))
        glmt_top = ",".join(f"{glmt_gpu_p99 + 0.1 - 0.02 * i:.3f}" if i < 5 else f"{glmt_gpu_p99:.3f}" for i in range(12))

        open(os.path.join(d, f"run_{r}_q1mtl.rc"), "w").write("0\n")
        open(os.path.join(d, f"run_{r}_q1mtl.wall"), "w").write(f"{100.0 if bad_wall else mtl_union + 300.0:.3f}\n")
        open(os.path.join(d, f"run_{r}_q1mtl_con.log"), "w").write(
            timedemo.format(0.8, 746.2)
        )
        open(os.path.join(d, f"run_{r}_q1mtl.log"), "w").write(
            "q1mtl: init complete backend=metal device=\"Apple M5 Max\" mode=offscreen size=3840x2160 "
            "metallib=q1mtl.metallib metallib_load_ms=2.10ms metallib_cached=0 depth_storage=memoryless "
            "pso_count=558 alloc_bytes=134217728 presenter_threads=0\n"
            "q1mtl: stats frames=100 fps=740.0 gpu_avg=0.95ms gpu_p99=1.20ms gpu_worst=1.40ms "
            "flip_p50=0.80ms flip_p99=1.10ms shown=100 dropped=0 late=0 phase=0.00ms/0% [0 0 0 0 0 0 0 0 0 0] "
            "alloc=140.00MB (146800640) draws=1200 frame_p50=1.32ms frame_p99=1.65ms submit_avg=0.22ms submit_p99=0.35ms "
            "present_gpu_avg=0.00ms present_gpu_worst=0.00ms present_inplace=100 present_post=0 enc_per_frame=1.00\n"
            f"q1mtl: shutdown complete mode=full backend=metal alloc_bytes=125829120 presenter_threads=0 "
            f"pso_count=558 pso_after_frame1={pso1} pso_cvar_rebuild=0 ring_slot_bytes=910512 frames=600 draws=12000 "
            f"hud_draws=500 world_draws=5000 lm_dirty=10 alias_draws=1000 sprite_draws=500 lm_compute=0 "
            f"passes=600 clears=600 textures=100 uploads=100 buffers=16 buf_updates=600 states=1000 programs=4 restarts=0 "
            f"present_inplace=600 present_post=0 render_encoders=600 enc_per_frame=1.00 world_outlines=0\n"
        )
        open(os.path.join(d, f"run_{r}_q1mtl_probe.txt"), "w").write(
            f"probe cb_total=600 cb_errors={cb_err} max_inflight=1 gpu_samples=600 "
            f"gpu_union_ms={mtl_union:.3f} gpu_sum_ms={mtl_union:.3f} "
            f"gpu_avg={mtl_gpu_avg:.3f}ms gpu_p50={mtl_gpu_avg:.3f}ms gpu_p99={mtl_gpu_p99:.3f}ms gpu_max={mtl_gpu_p99 + 0.2:.3f}ms "
            f"gpu_top_ms={mtl_top} "
            f"alloc_peak_mb=148.50 alloc_peak_bytes=155713536 alloc_end_mb=120.00 alloc_end_bytes=125829120\n"
        )
        open(os.path.join(d, f"run_{r}_q1mtl_flip.trace"), "w").write(trace_txt)

        open(os.path.join(d, f"run_{r}_glmt.rc"), "w").write("0\n")
        open(os.path.join(d, f"run_{r}_glmt.wall"), "w").write(f"{glmt_union + 300.0:.3f}\n")
        open(os.path.join(d, f"run_{r}_glmt_con.log"), "w").write(
            timedemo.format(1.2, 497.5)
        )
        open(os.path.join(d, f"run_{r}_glmt.log"), "w").write("glmt run ok\n")
        open(os.path.join(d, f"run_{r}_glmt_driver.log"), "w").write(
            "glmt: 77.0 fps, per frame: draws 100\n"
            "glmt: frame ms: median 1.95, 99% 2.60, worst 3.10, backend's worst: submit 0.85\n"
        )
        open(os.path.join(d, f"run_{r}_glmt_probe.txt"), "w").write(
            f"probe cb_total=600 cb_errors=0 max_inflight=1 gpu_samples=600 "
            f"gpu_union_ms={glmt_union:.3f} gpu_sum_ms={glmt_union:.3f} "
            f"gpu_avg={glmt_gpu_avg:.3f}ms gpu_p50={glmt_gpu_avg:.3f}ms gpu_p99={glmt_gpu_p99:.3f}ms gpu_max={glmt_gpu_p99 + 0.3:.3f}ms "
            f"gpu_top_ms={glmt_top} "
            f"alloc_peak_mb=220.00 alloc_peak_bytes=230686720 alloc_end_mb=180.00 alloc_end_bytes=188743680\n"
        )
        open(os.path.join(d, f"run_{r}_glmt_flip.trace"), "w").write(trace_txt)

write_ab_case("ab_pass", 0.90, 1.25, 1.50, 2.10, pso1=0)
write_ab_case("ab_fail_gpu", 1.80, 2.50, 1.50, 2.10, pso1=0)
write_ab_case("ab_fail_pso", 0.90, 1.25, 1.50, 2.10, pso1=2)
write_ab_case("ab_fail_cberr", 0.90, 1.25, 1.50, 2.10, pso1=0, cb_err=1)
write_ab_case("ab_fail_wall", 0.90, 1.25, 1.50, 2.10, pso1=0, bad_wall=True)
write_ab_case("ab_paced", 0.90, 1.25, 1.50, 2.10, paced=True)
PY

ab_out=$("$here/q1-metal-ab.zsh" --parse-dir "$box/ab_pass" 2>&1)
ok "q1-metal-ab.zsh --parse-dir passes when q1mtl GPU avg/p99 <= glmt and 0 errors" eval '[[ "$ab_out" == *"VERDICT: PASS"* ]]'
ok "q1-metal-ab.zsh writes summary.json with present_inplace, pso_after_frame1, flip_held_pct, alloc_peak_mb" python3 -c '
import json, sys
s = json.load(open(sys.argv[1]))
a = s["arms"]["q1mtl"]
assert s["gate"]["passed"] is True
assert a["pso_after_frame1_max"] == 0
assert a["present_inplace_median"] == 600
assert a["alloc_peak_mb_median"] == 148.5
assert a["flip_held_pct_median"] == 0.0
assert abs(a["gpu_avg_ms_median"] - 0.9) < 1e-4
assert abs(a["gpu_p99_ms_median"] - 1.25) < 1e-4
assert abs(a["gpu_union_ms_median"] - 537.3) < 1e-3
' "$box/ab_pass/summary.json"

ok "q1-metal-ab.zsh --parse-dir fails gate when q1mtl GPU slower than glmt" eval '! "$here/q1-metal-ab.zsh" --parse-dir "$box/ab_fail_gpu"'
ok "q1-metal-ab.zsh --parse-dir --no-gate returns 0 while recording gate.passed=false" eval '"$here/q1-metal-ab.zsh" --no-gate --parse-dir "$box/ab_fail_gpu" && python3 -c "import json,sys; assert json.load(open(sys.argv[1]))[\"gate\"][\"passed\"] is False" "$box/ab_fail_gpu/summary.json"'
ok "q1-metal-ab.zsh --parse-dir fails gate on pso_after_frame1 > 0" eval '! "$here/q1-metal-ab.zsh" --parse-dir "$box/ab_fail_pso"'
ok "q1-metal-ab.zsh --parse-dir fails gate on Metal command buffer error" eval '! "$here/q1-metal-ab.zsh" --parse-dir "$box/ab_fail_cberr"'
ok "q1-metal-ab.zsh --parse-dir fails gate if GPU union time exceeds run wall time" eval '! "$here/q1-metal-ab.zsh" --parse-dir "$box/ab_fail_wall"'

"$here/q1-metal-ab.zsh" --no-gate --parse-dir "$box/ab_paced" >/dev/null 2>&1
ok "q1-metal-ab.zsh counts paced glmt frames from swaps, not command buffers" python3 -c '
import json, sys
a = json.load(open(sys.argv[1]))["arms"]["glmt"]
assert a["runs"] == 3 and a["frames_median"] == 120, a
assert abs(a["gpu_avg_ms_median"] - 1.5 * 597 / 120) < 1e-3, a
' "$box/ab_paced/summary.json"

print -r -- "$checks checks, $failures failures"
[[ -n "${1:-}" ]] || rm -rf "$box"
(( failures == 0 ))
