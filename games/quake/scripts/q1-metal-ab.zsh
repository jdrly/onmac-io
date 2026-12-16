#!/bin/zsh
# scripts/q1-metal-ab.zsh - Headless 4K (3840x2160) interleaved A/B benchmark: q1mtl vs glmt.
#
# Runs the same Quake 1 MVD timedemo off-screen at 3840x2160 (or --size WxH) across
# interleaved, rotating-order rounds on:
#   - q1mtl (QuakeNative.app or built ezquake metal binary)
#   - glmt  (untouched work/q1/ezQuake.app)
#
# Collects timedemo FPS, GPU avg/p50/p99/max and Metal currentAllocatedSize via a read-only
# MTLCommandBuffer probe dylib on both arms, frame p50/p99, submit avg/p99, pso_after_frame1,
# present_inplace, enc_per_frame, and flipread.py pacing summary.
#
# Usage:
#   scripts/q1-metal-ab.zsh [options]
#
# Options:
#   --demo <name|path>    Demo name or .mvd path (default: synthetic q1mtl fixture)
#   --size <WxH>          Render resolution (default: 3840x2160)
#   --runs <N>            Interleaved rounds per arm (default: 5)
#   --max-inflight <N>    Symmetric Metal CB in-flight cap in probe (default: 1; 0=unthrottled)
#   --fps <cap>           0=uncapped timedemo (default); >0=paced playdemo at cl_maxfps <cap>
#   --timeout <sec>       Per-run subprocess timeout in seconds (default: 180)
#   --mtl-app <path>      Path to QuakeNative.app or q1mtl binary (default: $WORK/q1-metal/QuakeNative.app)
#   --glmt-app <path>     Path to untouched glmt ezQuake.app or binary (default: $WORK/q1/ezQuake.app)
#   --data <dir>          Quake basedir containing id1/pak0.pak (default: synthetic mkq1fixture)
#   --out <dir>           Output directory for logs, traces, meta.json, summary.json
#   --no-probe            Disable read-only Metal command-buffer probe dylib
#   --no-gate             Print metrics without failing exit code on acceptance gate
#   --parse-dir <dir>     Parse and summarize an existing A/B output directory (offline)
#   -h, --help            Show this help
set -euo pipefail
setopt extendedglob

SCRIPT_PATH="${0:A}"
ROOT="${SCRIPT_PATH:h:h}"
SHARED="${ROOT:h}/shared"
WORK="${QL_WORK:-$ROOT/work}"
Q1M_BUILD_LOCK="${Q1M_BUILD_LOCK:-/tmp/quake-on-mac.build.lock}"
LOCK_HELD=0
LOCK_OWNER_PID=$$

say() { print -r -- "[q1-metal-ab] $*"; }
die() { print -u2 -r -- "[q1-metal-ab] error: $*"; exit 1; }

usage() {
  awk 'NR>1 && /^#/{sub(/^# ?/,""); print; next} NR>1{exit}' "$SCRIPT_PATH"
}

zmodload zsh/system 2>/dev/null || true
release_lock() {
  (( LOCK_HELD )) || return 0
  [[ "${sysparams[pid]:-$$}" == "$LOCK_OWNER_PID" ]] || return 0
  rmdir "$Q1M_BUILD_LOCK" 2>/dev/null || true
  LOCK_HELD=0
}
acquire_lock() {
  (( ! LOCK_HELD )) || return 0
  mkdir "$Q1M_BUILD_LOCK" 2>/dev/null || die "another build/benchmark holds $Q1M_BUILD_LOCK; wait and retry"
  LOCK_HELD=1
  LOCK_OWNER_PID="${sysparams[pid]:-$$}"
}
TRAPEXIT() { release_lock; }
TRAPINT()  { release_lock; exit 130; }
TRAPTERM() { release_lock; exit 143; }

no_game() {
  local hit exe_hit
  hit=$(pgrep -il 'quakelive|ioquake|q2pro|ezquake|quake|wine' 2>/dev/null | awk -v self="$$" -v parent="$PPID" '
    $1 == self || $1 == parent { next }
    { print $0 }
  ' || true)
  [[ -z "$hit" ]] || die "a game or Wine process is running; refusing to benchmark ($hit)"
  exe_hit=$(ps -axww -o pid=,command= 2>/dev/null | awk -v self="$$" -v parent="$PPID" '
    $1 == self || $1 == parent { next }
    tolower($0) ~ /(quakelive_steam|quake4|quake2)\.exe/ { print $0; exit }
  ' || true)
  [[ -z "$exe_hit" ]] || die "a Windows game process is running; refusing to benchmark ($exe_hit)"
}

file_sha256() {
  local f=$1
  [[ -f "$f" ]] || { print -r -- "missing"; return 0; }
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$f" | awk '{print $1}'
  else
    shasum -a 256 "$f" | awk '{print $1}'
  fi
}

resolve_exe() {
  local p="$1" name="$2"
  if [[ -x "$p" && ! -d "$p" ]]; then
    print -r -- "$p"
  elif [[ -x "$p/Contents/MacOS/$name" ]]; then
    print -r -- "$p/Contents/MacOS/$name"
  fi
}

parse_and_summarize() {
  local dir=$1 enforce_gate=$2
  python3 - "$dir" "$enforce_gate" "$SHARED/applauncher/flipread.py" <<'PY'
import json, os, re, statistics, subprocess, sys

out_dir = sys.argv[1]
enforce_gate = int(sys.argv[2])
flipread_py = sys.argv[3]

meta_path = os.path.join(out_dir, "meta.json")
if not os.path.isfile(meta_path):
    sys.exit(f"missing {meta_path}")
meta = json.load(open(meta_path, encoding="utf-8"))

arms = meta.get("arms", [])
runs = int(meta.get("runs", 0))
if not arms or runs <= 0:
    sys.exit("meta.json missing arms or runs")

def median(vals):
    return statistics.median(vals) if vals else None

def fmt_med_range(vals, unit="", prec=2):
    if not vals:
        return "n/a"
    med = statistics.median(vals)
    lo, hi = min(vals), max(vals)
    if len(vals) == 1:
        return f"{med:.{prec}f}{unit}"
    return f"{med:.{prec}f}{unit} ({lo:.{prec}f}..{hi:.{prec}f})"

def parse_probe(path):
    if not os.path.isfile(path):
        return {}
    txt = open(path, errors="replace").read()
    m = re.search(
        r"probe cb_total=(\d+) cb_errors=(\d+)(?: max_inflight=(-?\d+))? gpu_samples=(\d+) "
        r"(?:gpu_union_ms=([0-9.]+) gpu_sum_ms=([0-9.]+) )?"
        r"gpu_avg=([0-9.]+)ms gpu_p50=([0-9.]+)ms gpu_p99=([0-9.]+)ms gpu_max=([0-9.]+)ms "
        r"(?:gpu_top_ms=([0-9.,]+)\s+)?"
        r"alloc_peak_mb=([0-9.]+) alloc_peak_bytes=(\d+) alloc_end_mb=([0-9.]+) alloc_end_bytes=(\d+)",
        txt,
    )
    if not m:
        return {}
    out = {
        "cb_total": int(m.group(1)),
        "cb_errors": int(m.group(2)),
        "max_inflight": int(m.group(3)) if m.group(3) is not None else None,
        "gpu_samples": int(m.group(4)),
        "gpu_union_ms": float(m.group(5)) if m.group(5) is not None else None,
        "gpu_sum_ms": float(m.group(6)) if m.group(6) is not None else None,
        "gpu_cb_avg_ms": float(m.group(7)),
        "gpu_p50_ms": float(m.group(8)),
        "gpu_cb_p99_ms": float(m.group(9)),
        "gpu_max_ms": float(m.group(10)),
        "alloc_peak_mb": float(m.group(12)),
        "alloc_end_mb": float(m.group(14)),
    }
    if m.group(11):
        out["gpu_top_ms"] = [float(x) for x in m.group(11).split(",") if x]
    return out

def parse_flipread(trace_path):
    if not os.path.isfile(trace_path) or os.path.getsize(trace_path) == 0:
        return {}
    swaps = 0
    with open(trace_path, errors="replace") as fh:
        for line in fh:
            if line.startswith("S "):
                swaps += 1
    if swaps < 40 or not os.path.isfile(flipread_py):
        return {"flip_swaps": swaps}
    win = min(100, max(10, swaps // 5))
    proc = subprocess.run(
        [sys.executable, flipread_py, "--window", str(win), trace_path],
        capture_output=True,
        text=True,
    )
    if proc.returncode != 0:
        return {"flip_swaps": swaps}
    out = {"flip_swaps": swaps}
    m = re.search(r"(\d+)\s+swaps,\s+(\d+)\s+unsynced flips", proc.stdout)
    if m:
        out["flip_swaps"] = int(m.group(1))
        out["flip_unsynced"] = int(m.group(2))
    m = re.search(r"held:\s+(\d+)\s+of\s+(\d+)\s+flips\s+\(([0-9.]+)%\);\s+over 15 ms:\s+(\d+)", proc.stdout)
    if m:
        out["flip_held"] = int(m.group(1))
        out["flip_total"] = int(m.group(2))
        out["flip_held_pct"] = float(m.group(3))
        out["flip_over15ms"] = int(m.group(4))
    return out

def parse_run(arm, run_idx):
    log_path = os.path.join(out_dir, f"run_{run_idx}_{arm}.log")
    con_path = os.path.join(out_dir, f"run_{run_idx}_{arm}_con.log")
    drv_path = os.path.join(out_dir, f"run_{run_idx}_{arm}_driver.log")
    probe_path = os.path.join(out_dir, f"run_{run_idx}_{arm}_probe.txt")
    trace_path = os.path.join(out_dir, f"run_{run_idx}_{arm}_flip.trace")
    rc_path = os.path.join(out_dir, f"run_{run_idx}_{arm}.rc")
    wall_path = os.path.join(out_dir, f"run_{run_idx}_{arm}.wall")

    if not os.path.isfile(log_path):
        return {"error": f"missing {os.path.basename(log_path)}"}
    txt = open(log_path, errors="replace").read()
    con = open(con_path, errors="replace").read() if os.path.isfile(con_path) else ""
    drv = open(drv_path, errors="replace").read() if os.path.isfile(drv_path) else ""
    rc = int(open(rc_path).read().strip()) if os.path.isfile(rc_path) else 0
    run_wall_ms = float(open(wall_path).read().strip()) if os.path.isfile(wall_path) else None

    fps_cap = int(meta.get("fps_cap", 0))
    td = re.findall(r"(\d+)\s+frames\s+([0-9.]+)\s+seconds\s+([0-9.]+)\s+fps", con + "\n" + txt)
    if td:
        frames, secs, fps = int(td[-1][0]), float(td[-1][1]), float(td[-1][2])
    elif fps_cap > 0:
        frames = None
        fps = None
        secs = run_wall_ms / 1000.0 if run_wall_ms else 0.0
        if arm.startswith("q1mtl"):
            sm = re.findall(r"q1mtl: shutdown complete .*?frames=(\d+)", txt)
            if sm:
                frames = int(sm[-1])
            st_fps = [float(x) for x in re.findall(r"q1mtl: stats frames=\d+ fps=([0-9.]+)", txt)]
            if len(st_fps) >= 3:
                fps = statistics.median(st_fps[1:-1])
            elif st_fps:
                fps = statistics.median(st_fps)
        else:
            gm = re.findall(r"glmt:\s+([0-9.]+)\s+fps,\s+per frame:", drv)
            if gm:
                vals = [float(x) for x in gm]
                fps = statistics.median(vals[1:-1]) if len(vals) >= 3 else statistics.median(vals)
        if frames is None:
            p_tmp = parse_probe(probe_path)
            frames = p_tmp.get("cb_total")
        if not frames or frames <= 0 or fps is None:
            return {"error": f"missing paced playdemo metrics in run {run_idx} ({arm})", "rc": rc}
    else:
        return {"error": f"missing timedemo line in run {run_idx} ({arm})", "rc": rc}

    errors = []
    if rc != 0:
        errors.append(f"exit_code={rc}")
    if frames <= 0:
        errors.append("frames=0")
    if re.search(r"Host_Error:", con + "\n" + txt):
        errors.append("host_error")
    bad_val = re.findall(
        r"(?i)(q1mtl: command buffer error[^\n]*|MTLCommandBufferStatusError[^\n]*|"
        r"MTLDebug[^\n]*|Metal API Validation[^\n]*|MTLGPUDebug[^\n]*|"
        r"failed assertion[^\n]*|command buffer error[^\n]*)",
        txt + "\n" + drv,
    )
    bad_val = [b for b in bad_val if not re.search(r"API Validation Enabled|Shader Validation Enabled|Frame Capture Enabled", b, re.I)]
    if bad_val:
        errors.append(f"validation={len(bad_val)}")

    probe = parse_probe(probe_path)
    if meta.get("probe") is True:
        if not probe or probe.get("gpu_samples", 0) <= 0:
            errors.append("missing_probe")
    if probe.get("cb_errors", 0) > 0:
        errors.append(f"cb_errors={probe['cb_errors']}")

    gpu_union_ms = probe.get("gpu_union_ms")
    gpu_sum_ms = probe.get("gpu_sum_ms")
    if gpu_union_ms is not None and frames > 0:
        gpu_avg_ms = gpu_union_ms / float(frames)
    else:
        gpu_avg_ms = probe.get("gpu_cb_avg_ms")

    gpu_top = probe.get("gpu_top_ms")
    if gpu_top and frames > 0:
        tail_rank = min(len(gpu_top) - 1, max(0, int(frames * 0.01)))
        gpu_p99_ms = gpu_top[tail_rank]
    else:
        gpu_p99_ms = probe.get("gpu_cb_p99_ms")

    if gpu_union_ms is not None and run_wall_ms is not None and run_wall_ms > 0.0:
        if gpu_union_ms > run_wall_ms * 1.05 + 5.0:
            errors.append(f"gpu_union_exceeds_wall({gpu_union_ms:.1f}ms>{run_wall_ms:.1f}ms)")

    flip = parse_flipread(trace_path)

    rec = {
        "run": run_idx,
        "rc": rc,
        "frames": frames,
        "seconds": secs,
        "run_wall_ms": run_wall_ms,
        "fps": fps,
        "frame_p50_ms": None,
        "frame_p99_ms": None,
        "submit_avg_ms": None,
        "submit_p99_ms": None,
        "submit_worst_ms": None,
        "gpu_union_ms": gpu_union_ms,
        "gpu_sum_ms": gpu_sum_ms,
        "gpu_avg_ms": gpu_avg_ms,
        "gpu_cb_avg_ms": probe.get("gpu_cb_avg_ms"),
        "gpu_p50_ms": probe.get("gpu_p50_ms"),
        "gpu_p99_ms": gpu_p99_ms,
        "gpu_max_ms": probe.get("gpu_max_ms"),
        "alloc_peak_mb": probe.get("alloc_peak_mb"),
        "alloc_end_mb": probe.get("alloc_end_mb"),
        "cb_total": probe.get("cb_total"),
        "pso_after_frame1": None,
        "present_inplace": None,
        "present_post": None,
        "enc_per_frame": None,
        "metallib_load_ms": None,
        "depth_storage": None,
        "flip_swaps": flip.get("flip_swaps"),
        "flip_held_pct": flip.get("flip_held_pct"),
        "flip_over15ms": flip.get("flip_over15ms"),
        "errors": errors,
    }

    if arm.startswith("q1mtl"):
        init_m = re.search(
            r"q1mtl: init complete .*metallib_load_ms=([0-9.]+)ms.*depth_storage=([a-z]+)",
            txt,
        )
        if init_m:
            rec["metallib_load_ms"] = float(init_m.group(1))
            rec["depth_storage"] = init_m.group(2)

        shut_m = re.findall(
            r"q1mtl: shutdown complete mode=full backend=metal alloc_bytes=(\d+) presenter_threads=(\d+) "
            r"pso_count=(\d+) pso_after_frame1=(\d+).*?present_inplace=(\d+) present_post=(\d+) "
            r"render_encoders=(\d+) enc_per_frame=([0-9.]+)",
            txt,
        )
        if shut_m:
            alloc_end, threads, _pso, pso1, pin, ppost, _renc, enc_pf = shut_m[-1]
            rec["pso_after_frame1"] = int(pso1)
            rec["present_inplace"] = int(pin)
            rec["present_post"] = int(ppost)
            rec["enc_per_frame"] = float(enc_pf)
            if int(threads) != 0:
                errors.append(f"leaked_threads={threads}")
            if int(pso1) != 0:
                errors.append(f"pso_after_frame1={pso1}")
            if rec["alloc_end_mb"] is None:
                rec["alloc_end_mb"] = int(alloc_end) / (1024.0 * 1024.0)

        stat_lines = re.findall(r"q1mtl: stats [^\n]+", txt)
        steady = stat_lines[:-1] if len(stat_lines) >= 3 else stat_lines
        f50s, f99s, savgs, sp99s, gavgs, gp99s, gmaxs, allocs = [], [], [], [], [], [], [], []
        for line in steady:
            m = re.search(r"gpu_avg=([0-9.]+)ms", line)
            if m: gavgs.append(float(m.group(1)))
            m = re.search(r"gpu_p99=([0-9.]+)ms", line)
            if m: gp99s.append(float(m.group(1)))
            m = re.search(r"gpu_worst=([0-9.]+)ms", line)
            if m: gmaxs.append(float(m.group(1)))
            m = re.search(r"frame_p50=([0-9.]+)ms", line)
            if m: f50s.append(float(m.group(1)))
            m = re.search(r"frame_p99=([0-9.]+)ms", line)
            if m: f99s.append(float(m.group(1)))
            m = re.search(r"submit_avg=([0-9.]+)ms", line)
            if m: savgs.append(float(m.group(1)))
            m = re.search(r"submit_p99=([0-9.]+)ms", line)
            if m: sp99s.append(float(m.group(1)))
            m = re.search(r"alloc=([0-9.]+)MB", line)
            if m: allocs.append(float(m.group(1)))
        if f50s: rec["frame_p50_ms"] = statistics.median(f50s)
        if f99s: rec["frame_p99_ms"] = statistics.median(f99s)
        if savgs: rec["submit_avg_ms"] = statistics.median(savgs)
        if sp99s: rec["submit_p99_ms"] = statistics.median(sp99s)
        if rec["gpu_avg_ms"] is None and gavgs: rec["gpu_avg_ms"] = statistics.median(gavgs)
        if rec["gpu_p99_ms"] is None and gp99s: rec["gpu_p99_ms"] = statistics.median(gp99s)
        if rec["gpu_max_ms"] is None and gmaxs: rec["gpu_max_ms"] = max(gmaxs)
        if rec["alloc_peak_mb"] is None and allocs: rec["alloc_peak_mb"] = max(allocs)
    else:
        fms = re.findall(
            r"glmt:\s+frame ms:\s+median\s+([0-9.]+),\s+99%\s+([0-9.]+),\s+worst\s+([0-9.]+),.*?backend's worst:\s+submit\s+([0-9.]+)",
            drv,
        )
        steady = fms[:-1] if len(fms) >= 3 else fms
        if steady:
            rec["frame_p50_ms"] = statistics.median(float(x[0]) for x in steady)
            rec["frame_p99_ms"] = statistics.median(float(x[1]) for x in steady)
            rec["submit_worst_ms"] = statistics.median(float(x[3]) for x in steady)

    return rec

summary = {"meta": meta, "arms": {}, "gate": {}}
any_errors = False

for arm in arms:
    recs = [parse_run(arm, i) for i in range(1, runs + 1)]
    err_runs = [r for r in recs if "error" in r or r.get("errors")]
    if err_runs:
        any_errors = True
    valid = [r for r in recs if "error" not in r]
    def col(key):
        return [r[key] for r in valid if r.get(key) is not None]
    agg = {
        "runs": len(valid),
        "error_count": sum(1 if "error" in r else len(r.get("errors", [])) for r in recs),
        "frames_median": median(col("frames")),
        "fps_median": median(col("fps")),
        "fps_range": [min(col("fps")), max(col("fps"))] if col("fps") else None,
        "frame_p50_ms_median": median(col("frame_p50_ms")),
        "frame_p99_ms_median": median(col("frame_p99_ms")),
        "frame_p99_ms_range": [min(col("frame_p99_ms")), max(col("frame_p99_ms"))] if col("frame_p99_ms") else None,
        "submit_avg_ms_median": median(col("submit_avg_ms")),
        "submit_p99_ms_median": median(col("submit_p99_ms")),
        "submit_worst_ms_median": median(col("submit_worst_ms")),
        "gpu_union_ms_median": median(col("gpu_union_ms")),
        "gpu_sum_ms_median": median(col("gpu_sum_ms")),
        "run_wall_ms_median": median(col("run_wall_ms")),
        "gpu_avg_ms_median": median(col("gpu_avg_ms")),
        "gpu_avg_ms_range": [min(col("gpu_avg_ms")), max(col("gpu_avg_ms"))] if col("gpu_avg_ms") else None,
        "gpu_p50_ms_median": median(col("gpu_p50_ms")),
        "gpu_p99_ms_median": median(col("gpu_p99_ms")),
        "gpu_p99_ms_range": [min(col("gpu_p99_ms")), max(col("gpu_p99_ms"))] if col("gpu_p99_ms") else None,
        "gpu_max_ms_max": max(col("gpu_max_ms")) if col("gpu_max_ms") else None,
        "alloc_peak_mb_median": median(col("alloc_peak_mb")),
        "alloc_end_mb_median": median(col("alloc_end_mb")),
        "pso_after_frame1_max": max(col("pso_after_frame1")) if col("pso_after_frame1") else None,
        "present_inplace_median": median(col("present_inplace")),
        "present_post_median": median(col("present_post")),
        "enc_per_frame_median": median(col("enc_per_frame")),
        "flip_held_pct_median": median(col("flip_held_pct")),
        "flip_over15ms_max": max(col("flip_over15ms")) if col("flip_over15ms") else None,
        "metallib_load_ms_median": median(col("metallib_load_ms")),
        "depth_storage": col("depth_storage")[0] if col("depth_storage") else None,
        "per_run": recs,
    }
    summary["arms"][arm] = agg

print(f"=== Quake 1 4K Off-Screen A/B Benchmark ({meta.get('demo')}, {meta.get('size')}, {runs} interleaved runs/arm, max_inflight={meta.get('max_inflight', 'n/a')}, fps_cap={meta.get('fps_cap', 0)}) ===")
if meta.get("uptime"):
    print(f"Host: {meta.get('ncpu', '?')} CPUs | {meta.get('uptime')}")
print(
    f"{'Arm':10s} {'Avg FPS (med, range)':22s} {'Frame p99':16s} {'GPU busy/f':16s} "
    f"{'GPU p99':16s} {'Metal MB (pk/end)':18s} {'PSO1':5s} {'Inpl':6s} {'FlipHeld':9s} {'Err':4s}"
)
print("-" * 128)
for arm in arms:
    a = summary["arms"][arm]
    valid = [r for r in a["per_run"] if "error" not in r]
    def col(k): return [r[k] for r in valid if r.get(k) is not None]
    fps_s = fmt_med_range(col("fps"), "", 1)
    fp99_s = fmt_med_range(col("frame_p99_ms"), "ms", 2)
    gavg_s = fmt_med_range(col("gpu_avg_ms"), "ms", 2)
    gp99_s = fmt_med_range(col("gpu_p99_ms"), "ms", 2)
    if a["alloc_peak_mb_median"] is not None and a["alloc_end_mb_median"] is not None:
        mem_s = f"{a['alloc_peak_mb_median']:.1f} / {a['alloc_end_mb_median']:.1f} MB"
    elif a["alloc_peak_mb_median"] is not None:
        mem_s = f"{a['alloc_peak_mb_median']:.1f} MB"
    elif a["alloc_end_mb_median"] is not None:
        mem_s = f"{a['alloc_end_mb_median']:.1f} MB"
    else:
        mem_s = "n/a"
    pso_s = str(a["pso_after_frame1_max"]) if a["pso_after_frame1_max"] is not None else "n/a"
    inpl_s = f"{int(a['present_inplace_median'])}" if a["present_inplace_median"] is not None else "n/a"
    fh_s = f"{a['flip_held_pct_median']:.1f}%" if a["flip_held_pct_median"] is not None else "n/a"
    print(f"{arm:10s} {fps_s:22s} {fp99_s:16s} {gavg_s:16s} {gp99_s:16s} {mem_s:18s} {pso_s:5s} {inpl_s:6s} {fh_s:9s} {a['error_count']:<4d}")

gate_ok = not any_errors
gate_reasons = []
if any_errors:
    gate_reasons.append("one or more runs reported errors or missing metrics")

q1m = summary["arms"].get("q1mtl")
glmt = summary["arms"].get("glmt")
if q1m and glmt:
    mfps, gfps = q1m.get("fps_median"), glmt.get("fps_median")
    mgavg, ggavg = q1m.get("gpu_avg_ms_median"), glmt.get("gpu_avg_ms_median")
    mgp99, ggp99 = q1m.get("gpu_p99_ms_median"), glmt.get("gpu_p99_ms_median")

    if mgavg is None or ggavg is None:
        gate_ok = False
        gate_reasons.append("missing GPU avg on q1mtl or glmt")
    elif mgavg > ggavg:
        gate_ok = False
        gate_reasons.append(f"q1mtl GPU avg ({mgavg:.2f}ms) > glmt ({ggavg:.2f}ms)")

    if mgp99 is None or ggp99 is None:
        gate_ok = False
        gate_reasons.append("missing GPU p99 on q1mtl or glmt")
    elif mgp99 > ggp99:
        gate_ok = False
        gate_reasons.append(f"q1mtl GPU p99 ({mgp99:.2f}ms) > glmt ({ggp99:.2f}ms)")

    if mfps is not None and gfps is not None and mgavg is not None and ggavg is not None and mgp99 is not None and ggp99 is not None:
        fps_ratio = mfps / gfps if gfps > 0 else 0.0
        gpu_avg_speedup = ggavg / mgavg if mgavg > 0 else 0.0
        gpu_p99_speedup = ggp99 / mgp99 if mgp99 > 0 else 0.0
        summary["gate"]["fps_ratio"] = round(fps_ratio, 3)
        summary["gate"]["gpu_avg_speedup"] = round(gpu_avg_speedup, 3)
        summary["gate"]["gpu_p99_speedup"] = round(gpu_p99_speedup, 3)
        print(
            f"\nComparison: fps {mfps:.1f} vs {gfps:.1f} ({fps_ratio:.2f}x) | "
            f"GPU avg {mgavg:.2f}ms vs {ggavg:.2f}ms ({gpu_avg_speedup:.2f}x) | "
            f"GPU p99 {mgp99:.2f}ms vs {ggp99:.2f}ms ({gpu_p99_speedup:.2f}x)"
        )

summary["gate"]["passed"] = gate_ok
summary["gate"]["reasons"] = gate_reasons
with open(os.path.join(out_dir, "summary.json"), "w", encoding="utf-8") as fh:
    json.dump(summary, fh, indent=2)

if gate_ok:
    print("VERDICT: PASS (q1mtl GPU avg & p99 <= glmt, pso_after_frame1=0, 0 errors)")
else:
    print("VERDICT: FAIL (" + "; ".join(gate_reasons) + ")")
    if enforce_gate:
        sys.exit(1)
PY
}

build_metal_probe() {
  local out_dylib=$1
  local src="${out_dylib%.dylib}.m"
  cat >"$src" <<'OBJC'
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <dispatch/dispatch.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import <stdio.h>
#import <stdlib.h>
#import <string.h>

#define Q1AB_MAX_SAMPLES 65536u
#define Q1AB_TOP_N       256u

typedef struct {
    double start;
    double end;
} q1ab_interval_t;

static os_unfair_lock       s_lock = OS_UNFAIR_LOCK_INIT;
static float                s_gpuMs[Q1AB_MAX_SAMPLES];
static q1ab_interval_t      s_intervals[Q1AB_MAX_SAMPLES];
static uint32_t             s_gpuCount = 0;
static uint32_t             s_intervalCount = 0;
static double               s_gpuSum = 0.0;
static uint32_t             s_cbTotal = 0;
static uint32_t             s_cbErrors = 0;
static uint64_t             s_allocPeak = 0;
static uint64_t             s_allocEnd = 0;
static IMP                  s_origCommit = NULL;
static int                  s_maxInflight = 1;
static dispatch_semaphore_t s_inflightSem = nil;

static int q1ab_cmp_float(const void *a, const void *b) {
    float x = *(const float *)a, y = *(const float *)b;
    return (x < y) ? -1 : (x > y) ? 1 : 0;
}

static int q1ab_cmp_interval(const void *a, const void *b) {
    const q1ab_interval_t *x = (const q1ab_interval_t *)a;
    const q1ab_interval_t *y = (const q1ab_interval_t *)b;
    if (x->start < y->start) return -1;
    if (x->start > y->start) return 1;
    if (x->end < y->end) return -1;
    if (x->end > y->end) return 1;
    return 0;
}

static void q1ab_commit(id self, SEL _cmd) {
    BOOL probing = (getenv("Q1AB_PROBE_OUT") != NULL);
    id<MTLCommandBuffer> cb = (id<MTLCommandBuffer>)self;
    BOOL useSem = (probing && s_maxInflight > 1 && s_inflightSem != nil);

    if (probing) {
        if (useSem) {
            dispatch_semaphore_wait(s_inflightSem, DISPATCH_TIME_FOREVER);
        }
        [cb addCompletedHandler:^(id<MTLCommandBuffer> done) {
            double t0 = done.GPUStartTime;
            double t1 = done.GPUEndTime;
            double gpuMs = (t0 > 0.0 && t1 > t0) ? (t1 - t0) * 1000.0 : 0.0;
            uint64_t alloc = done.device ? (uint64_t)done.device.currentAllocatedSize : 0;
            BOOL err = (done.status == MTLCommandBufferStatusError);
            os_unfair_lock_lock(&s_lock);
            s_cbTotal++;
            if (err) s_cbErrors++;
            if (alloc > s_allocPeak) s_allocPeak = alloc;
            s_allocEnd = alloc;
            if (gpuMs > 0.0) {
                s_gpuSum += gpuMs;
                if (s_gpuCount < Q1AB_MAX_SAMPLES) {
                    s_gpuMs[s_gpuCount++] = (float)gpuMs;
                }
                if (s_intervalCount < Q1AB_MAX_SAMPLES) {
                    s_intervals[s_intervalCount].start = t0;
                    s_intervals[s_intervalCount].end = t1;
                    s_intervalCount++;
                }
            }
            os_unfair_lock_unlock(&s_lock);
            if (useSem) {
                dispatch_semaphore_signal(s_inflightSem);
            }
        }];
    }
    ((void (*)(id, SEL))s_origCommit)(self, _cmd);
    if (probing && s_maxInflight == 1) {
        [cb waitUntilCompleted];
    }
}

__attribute__((constructor))
static void q1ab_probe_init(void) {
    if (!getenv("Q1AB_PROBE_OUT")) return;
    const char *infEnv = getenv("Q1AB_MAX_INFLIGHT");
    if (infEnv && *infEnv) {
        s_maxInflight = atoi(infEnv);
        if (s_maxInflight < 0) s_maxInflight = 0;
    }
    if (s_maxInflight > 1) {
        s_inflightSem = dispatch_semaphore_create((long)s_maxInflight);
    }
    @autoreleasepool {
        Class targetCls = objc_getClass("_MTLCommandBuffer");
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
        if (dev) {
            id<MTLCommandQueue> q = [dev newCommandQueue];
            id<MTLCommandBuffer> cb = q ? [q commandBuffer] : nil;
            if (cb) {
                Class concrete = object_getClass(cb);
                Method mConcrete = class_getInstanceMethod(concrete, @selector(commit));
                Method mBase = targetCls ? class_getInstanceMethod(targetCls, @selector(commit)) : NULL;
                if (mConcrete && (!mBase || method_getImplementation(mConcrete) != method_getImplementation(mBase))) {
                    targetCls = concrete;
                }
            }
        }
        if (!targetCls) return;
        Method m = class_getInstanceMethod(targetCls, @selector(commit));
        if (!m) return;
        s_origCommit = method_setImplementation(m, (IMP)q1ab_commit);
    }
}

__attribute__((destructor))
static void q1ab_probe_fini(void) {
    const char *path = getenv("Q1AB_PROBE_OUT");
    if (!path || !*path) return;
    os_unfair_lock_lock(&s_lock);
    uint32_t total = s_cbTotal, errs = s_cbErrors, n = s_gpuCount, ni = s_intervalCount;
    double sumMs = s_gpuSum;
    double avg = n ? (sumMs / (double)n) : 0.0;
    double p50 = 0.0, p99 = 0.0, mx = 0.0;
    double unionMs = 0.0;
    float top[Q1AB_TOP_N];
    uint32_t topCount = 0;

    if (n > 0) {
        qsort(s_gpuMs, n, sizeof(float), q1ab_cmp_float);
        p50 = s_gpuMs[n / 2];
        p99 = s_gpuMs[(uint32_t)((double)(n - 1) * 0.99)];
        mx = s_gpuMs[n - 1];
        topCount = n < Q1AB_TOP_N ? n : Q1AB_TOP_N;
        for (uint32_t i = 0; i < topCount; i++) {
            top[i] = s_gpuMs[n - 1u - i];
        }
    }
    if (ni > 0) {
        qsort(s_intervals, ni, sizeof(q1ab_interval_t), q1ab_cmp_interval);
        double curS = s_intervals[0].start;
        double curE = s_intervals[0].end;
        double unionSec = 0.0;
        for (uint32_t i = 1; i < ni; i++) {
            if (s_intervals[i].start <= curE) {
                if (s_intervals[i].end > curE) curE = s_intervals[i].end;
            } else {
                unionSec += (curE - curS);
                curS = s_intervals[i].start;
                curE = s_intervals[i].end;
            }
        }
        unionSec += (curE - curS);
        unionMs = unionSec * 1000.0;
    }
    uint64_t pk = s_allocPeak, end = s_allocEnd;
    os_unfair_lock_unlock(&s_lock);

    FILE *fp = fopen(path, "w");
    if (fp) {
        fprintf(fp,
            "probe cb_total=%u cb_errors=%u max_inflight=%d gpu_samples=%u "
            "gpu_union_ms=%.3f gpu_sum_ms=%.3f "
            "gpu_avg=%.3fms gpu_p50=%.3fms gpu_p99=%.3fms gpu_max=%.3fms ",
            total, errs, s_maxInflight, n, unionMs, sumMs, avg, p50, p99, mx);
        if (topCount > 0) {
            fprintf(fp, "gpu_top_ms=");
            for (uint32_t i = 0; i < topCount; i++) {
                fprintf(fp, "%s%.3f", i ? "," : "", top[i]);
            }
            fprintf(fp, " ");
        }
        fprintf(fp,
            "alloc_peak_mb=%.2f alloc_peak_bytes=%llu alloc_end_mb=%.2f alloc_end_bytes=%llu\n",
            (double)pk / (1024.0 * 1024.0), (unsigned long long)pk,
            (double)end / (1024.0 * 1024.0), (unsigned long long)end);
        fclose(fp);
    }
}
OBJC
  clang -fobjc-arc -O2 -dynamiclib -framework Foundation -framework Metal "$src" -o "$out_dylib" ||
    die "failed to build read-only Metal telemetry probe ($src)"
  rm -f "$src"
}

DEMO=""
SIZE="3840x2160"
RUNS=5
MAX_INFLIGHT=1
FPS_CAP=0
TIMEOUT_SECS="${Q1AB_TIMEOUT:-180}"
MTL_APP="${Q1M_APP:-$WORK/q1-metal/QuakeNative.app}"
GLMT_APP="${Q1M_GLMT_APP:-$WORK/q1/ezQuake.app}"
DATA=""
OUT_DIR=""
USE_PROBE=1
ENFORCE_GATE=1
PARSE_DIR=""

while (( $# )); do
  case "$1" in
    --demo)         [[ $# -ge 2 ]] || die "--demo requires a value"; DEMO=$2; shift 2 ;;
    --size)         [[ $# -ge 2 ]] || die "--size requires WxH"; SIZE=$2; shift 2 ;;
    --runs)         [[ $# -ge 2 ]] || die "--runs requires N"; RUNS=$2; shift 2 ;;
    --max-inflight) [[ $# -ge 2 ]] || die "--max-inflight requires N"; MAX_INFLIGHT=$2; shift 2 ;;
    --fps)          [[ $# -ge 2 ]] || die "--fps requires integer >= 0"; FPS_CAP=$2; shift 2 ;;
    --timeout)      [[ $# -ge 2 ]] || die "--timeout requires seconds"; TIMEOUT_SECS=$2; shift 2 ;;
    --mtl-app)      [[ $# -ge 2 ]] || die "--mtl-app requires a path"; MTL_APP=$2; shift 2 ;;
    --glmt-app)     [[ $# -ge 2 ]] || die "--glmt-app requires a path"; GLMT_APP=$2; shift 2 ;;
    --data)         [[ $# -ge 2 ]] || die "--data requires a directory"; DATA=$2; shift 2 ;;
    --out)          [[ $# -ge 2 ]] || die "--out requires a directory"; OUT_DIR=$2; shift 2 ;;
    --no-probe)     USE_PROBE=0; shift ;;
    --no-gate)      ENFORCE_GATE=0; shift ;;
    --parse-dir)    [[ $# -ge 2 ]] || die "--parse-dir requires a directory"; PARSE_DIR=$2; shift 2 ;;
    -h|--help)      usage; exit 0 ;;
    *)              die "unknown option: $1 (see --help)" ;;
  esac
done

if [[ -n "$PARSE_DIR" ]]; then
  parse_and_summarize "$PARSE_DIR" "$ENFORCE_GATE"
  exit $?
fi

if [[ "$(uname -s)" != Darwin ]]; then
  [[ "${Q1AB_ALLOW_NON_DARWIN:-0}" == "1" && "$USE_PROBE" == "0" ]] ||
    die "live A/B execution requires macOS arm64 (use --parse-dir for offline parsing)"
fi
[[ "$SIZE" == <->x<-> ]] || die "invalid --size '$SIZE' (expected WxH, e.g. 3840x2160)"
[[ "$RUNS" == <-> && "$RUNS" -ge 1 ]] || die "invalid --runs '$RUNS' (expected integer >= 1)"
[[ "$MAX_INFLIGHT" == <-> ]] || die "invalid --max-inflight '$MAX_INFLIGHT' (expected integer >= 0)"
[[ "$FPS_CAP" == <-> ]] || die "invalid --fps '$FPS_CAP' (expected integer >= 0)"
[[ "$TIMEOUT_SECS" == <-> && "$TIMEOUT_SECS" -ge 1 ]] || die "invalid --timeout '$TIMEOUT_SECS' (expected integer >= 1)"

W="${SIZE%x*}"
H="${SIZE#*x}"

MTL_BIN=$(resolve_exe "$MTL_APP" "ezquake")
if [[ -z "$MTL_BIN" && -x "$WORK/q1-metal/bin/ezquake" ]]; then
  MTL_BIN="$WORK/q1-metal/bin/ezquake"
fi
[[ -n "$MTL_BIN" && -x "$MTL_BIN" ]] || die "q1mtl binary not found at $MTL_APP (run scripts/q1-metal.zsh build / install)"

MTL_LIB=""
if [[ -f "${MTL_BIN:h}/../Resources/q1mtl.metallib" ]]; then
  MTL_LIB="${MTL_BIN:h}/../Resources/q1mtl.metallib"
elif [[ -f "$WORK/q1-metal/bin/q1mtl.metallib" ]]; then
  MTL_LIB="$WORK/q1-metal/bin/q1mtl.metallib"
fi
if (( USE_PROBE )); then
  [[ -n "$MTL_LIB" && -f "$MTL_LIB" ]] || die "q1mtl.metallib not found for $MTL_BIN"
fi

GLMT_BIN=$(resolve_exe "$GLMT_APP" "ezQuake")
[[ -n "$GLMT_BIN" && -x "$GLMT_BIN" ]] || die "glmt reference binary not found at $GLMT_APP (pass --glmt-app)"
GLMT_LIB="${GLMT_BIN:h}/libglmt.dylib"

OUT_DIR="${OUT_DIR:-$WORK/q1-metal/ab-$(date +%Y%m%d-%H%M%S)}"
if [[ -e "$OUT_DIR" ]]; then
  [[ -d "$OUT_DIR" ]] || die "output path exists and is not a directory: $OUT_DIR"
  local -a existing=("$OUT_DIR"/*(ND))
  (( $#existing == 0 )) || die "output directory already exists and is non-empty: $OUT_DIR (choose a new --out path)"
fi

acquire_lock
no_game
mkdir -p "$OUT_DIR"

GLMT_BIN_SHA_BEFORE=$(file_sha256 "$GLMT_BIN")
GLMT_LIB_SHA_BEFORE=$(file_sha256 "$GLMT_LIB")

PROBE_DYLIB=""
if (( USE_PROBE )); then
  PROBE_DYLIB="$OUT_DIR/libq1abprobe.dylib"
  say "building read-only Metal telemetry probe ($PROBE_DYLIB)"
  build_metal_probe "$PROBE_DYLIB"
fi

local -a ARMS=(q1mtl glmt)
DEMO_NAME="${DEMO:-q1mtl}"

for arm in $ARMS; do
  local arm_dir="$OUT_DIR/base_$arm"
  mkdir -p "$arm_dir" "$OUT_DIR/home_$arm"
  if [[ -n "$DATA" ]]; then
    [[ -f "$DATA/id1/pak0.pak" ]] || die "pak0.pak not found under --data $DATA"
    cp -cR "$DATA/." "$arm_dir/" 2>/dev/null || cp -R "$DATA/." "$arm_dir/"
  else
    local mkfix="$WORK/q1-metal/bin/mkq1fixture"
    [[ -x "$mkfix" ]] || die "mkq1fixture not found at $mkfix (run scripts/q1-metal.zsh build or pass --data)"
    "$mkfix" "$arm_dir" >/dev/null
  fi
  if [[ -n "$DEMO" && -f "$DEMO" ]]; then
    mkdir -p "$arm_dir/qw/demos"
    cp -f "$DEMO" "$arm_dir/qw/demos/${DEMO:t}"
    DEMO_NAME="${DEMO:t}"
  fi
  if (( FPS_CAP > 0 )); then
    cat >"$arm_dir/id1/q1m_ab.cfg" <<CFG
cl_confirmquit 0
cl_maxfps $FPS_CAP
cl_independentPhysics 1
cl_physfps 77
r_swapInterval 0
vid_software_palette 0
vid_framebuffer 0
vid_hwgammacontrol 0
gl_outline 0
tp_triggers 1
tp_forceTriggers 1
demo_benchmarkdumps 0
alias f_demoend "quit"
playdemo $DEMO_NAME
CFG
  else
    cat >"$arm_dir/id1/q1m_ab.cfg" <<CFG
cl_confirmquit 0
cl_maxfps 0
cl_independentPhysics 1
cl_physfps 0
r_swapInterval 0
vid_software_palette 0
vid_framebuffer 0
vid_hwgammacontrol 0
gl_outline 0
tp_triggers 1
tp_forceTriggers 1
demo_benchmarkdumps 0
alias f_demoend "quit"
timedemo $DEMO_NAME
CFG
  fi
done

UPTIME_STR=$(uptime | sed 's/^[[:space:]]*//')
NCPU=$(sysctl -n hw.ncpu 2>/dev/null || nproc 2>/dev/null || echo "?")

python3 - "$OUT_DIR/meta.json" "$DEMO_NAME" "$SIZE" "$RUNS" "$UPTIME_STR" "$NCPU" "$MTL_BIN" "$GLMT_BIN" "$USE_PROBE" "$MAX_INFLIGHT" "$FPS_CAP" "${ARMS[@]}" <<'PY'
import json, sys
out, demo, size, runs, up, ncpu, mtl_bin, glmt_bin, probe, max_inf, fps_cap = sys.argv[1:12]
arms = sys.argv[12:]
json.dump({
    "demo": demo,
    "size": size,
    "runs": int(runs),
    "max_inflight": int(max_inf),
    "fps_cap": int(fps_cap),
    "uptime": up,
    "ncpu": ncpu,
    "mtl_bin": mtl_bin,
    "glmt_bin": glmt_bin,
    "probe": bool(int(probe)),
    "arms": arms,
}, open(out, "w", encoding="utf-8"), indent=2)
PY

run_one() {
  local arm=$1 idx=$2
  local arm_base="$OUT_DIR/base_$arm"
  local arm_home="$OUT_DIR/home_$arm"
  local log="$OUT_DIR/run_${idx}_${arm}.log"
  local con="$OUT_DIR/run_${idx}_${arm}_con.log"
  local drv="$OUT_DIR/run_${idx}_${arm}_driver.log"
  local probe_out="$OUT_DIR/run_${idx}_${arm}_probe.txt"
  local trace_out="$OUT_DIR/run_${idx}_${arm}_flip.trace"
  local rc_file="$OUT_DIR/run_${idx}_${arm}.rc"
  local wall_file="$OUT_DIR/run_${idx}_${arm}.wall"
  local -a env_cmd=(env HOME="$arm_home" SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy)
  local -a game_args=(
    -basedir "$arm_base"
    -nosound
    +set vid_fullscreen 0
    +set vid_win_width "$W"
    +set vid_win_height "$H"
    +set vid_hwgammacontrol 0
    +set cfg_save_onquit 0
    +set cl_onload console
    +set cl_confirmquit 0
    -condebug "$con"
    +exec q1m_ab.cfg
  )
  local exe

  no_game
  rm -f "$con" "$drv" "$probe_out" "$trace_out" "$wall_file"

  if (( USE_PROBE )); then
    env_cmd+=(DYLD_INSERT_LIBRARIES="$PROBE_DYLIB" Q1AB_PROBE_OUT="$probe_out" Q1AB_MAX_INFLIGHT="$MAX_INFLIGHT")
  fi

  case "$arm" in
    q1mtl)
      exe="$MTL_BIN"
      env_cmd+=(Q1M_OFFSCREEN=1 Q1M_PRESENT=tear Q1M_STATS=100 Q1M_FLIP_TRACE="$trace_out")
      [[ -z "$MTL_LIB" ]] || env_cmd+=(Q1M_METALLIB="$MTL_LIB")
      ;;
    glmt)
      exe="$GLMT_BIN"
      env_cmd+=(GLMT_SDL_OFFSCREEN=1 GLMT_PRESENT=tear GLMT_PROGRAM=ezquake GLMT_STATS=100 GLMT_LOG="$drv" GLMT_FLIP_TRACE="$trace_out")
      ;;
    *)
      die "unknown arm: $arm"
      ;;
  esac

  say "round $idx/$RUNS: $arm ($SIZE, $DEMO_NAME)"
  local rc=0
  python3 - "$arm_home" "$log" "$wall_file" "$TIMEOUT_SECS" "$$" "$PPID" "${env_cmd[@]}" "$exe" "${game_args[@]}" <<'PY' || rc=$?
import os, re, subprocess, sys, time

cwd, log_path, wall_path, timeout_s, shell_pid, parent_pid = (
    sys.argv[1], sys.argv[2], sys.argv[3], float(sys.argv[4]), int(sys.argv[5]), int(sys.argv[6])
)
cmd = sys.argv[7:]
ignore_pids = {os.getpid(), shell_pid, parent_pid}

def other_game_running(child_pid):
    skip = ignore_pids | {child_pid}
    try:
        r = subprocess.run(
            ["pgrep", "-il", "quakelive|ioquake|q2pro|ezquake|quake|wine"],
            capture_output=True, text=True, timeout=2,
        )
        for line in r.stdout.splitlines():
            parts = line.strip().split(None, 1)
            if parts and parts[0].isdigit() and int(parts[0]) not in skip:
                return line.strip()
    except Exception:
        pass
    try:
        r = subprocess.run(
            ["ps", "-axww", "-o", "pid=,command="],
            capture_output=True, text=True, timeout=2,
        )
        for line in r.stdout.splitlines():
            parts = line.strip().split(None, 1)
            if len(parts) == 2 and parts[0].isdigit() and int(parts[0]) not in skip:
                if re.search(r"(quakelive_steam|quake4|quake2)\.exe", parts[1], re.I):
                    return line.strip()
    except Exception:
        pass
    return None

t0 = time.monotonic()
with open(log_path, "wb") as lf:
    proc = subprocess.Popen(cmd, cwd=cwd, stdin=subprocess.DEVNULL, stdout=lf, stderr=subprocess.STDOUT)
    rc = 0
    while True:
        polled = proc.poll()
        if polled is not None:
            rc = polled
            break
        elapsed = time.monotonic() - t0
        if elapsed >= timeout_s:
            proc.terminate()
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait()
            lf.write(f"\n[q1-metal-ab] timeout after {timeout_s:.0f}s\n".encode())
            rc = 124
            break
        hit = other_game_running(proc.pid)
        if hit:
            proc.terminate()
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait()
            lf.write(f"\n[q1-metal-ab] aborted: game/Wine started mid-run ({hit})\n".encode())
            rc = 125
            break
        time.sleep(0.25)

wall_ms = (time.monotonic() - t0) * 1000.0
with open(wall_path, "w", encoding="utf-8") as wf:
    wf.write(f"{wall_ms:.3f}\n")
sys.exit(rc)
PY
  print -r -- "$rc" >"$rc_file"
  if (( rc == 125 )); then
    die "aborted mid-run because another game or Wine process started ($log)"
  fi
}

local r k arm_idx n_arms=${#ARMS}
for (( r = 1; r <= RUNS; r++ )); do
  for (( k = 0; k < n_arms; k++ )); do
    arm_idx=$(( ( (r - 1) + k ) % n_arms + 1 ))
    run_one "${ARMS[$arm_idx]}" "$r"
  done
done

GLMT_BIN_SHA_AFTER=$(file_sha256 "$GLMT_BIN")
GLMT_LIB_SHA_AFTER=$(file_sha256 "$GLMT_LIB")
[[ "$GLMT_BIN_SHA_BEFORE" == "$GLMT_BIN_SHA_AFTER" && "$GLMT_LIB_SHA_BEFORE" == "$GLMT_LIB_SHA_AFTER" ]] ||
  die "glmt reference app SHA-256 changed unexpectedly!"
say "glmt reference app untouched (ezQuake=${GLMT_BIN_SHA_AFTER[1,12]} libglmt=${GLMT_LIB_SHA_AFTER[1,12]})"

parse_and_summarize "$OUT_DIR" "$ENFORCE_GATE"
