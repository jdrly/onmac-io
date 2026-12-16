#!/bin/zsh
set -euo pipefail

SCRIPT_PATH="${0:A}"
ROOT="${SCRIPT_PATH:h:h}"
WORK="${QL_WORK:-$ROOT/work}"
QLN_EXE="ioquakelive.arm64"
QLN_BUILD_LOCK="${QLN_BUILD_LOCK:-/tmp/quake-on-mac.build.lock}"
LOCK_HELD=0
LOCK_OWNER_PID=$$

say() { print -r -- "[ql-ab] $*"; }
die() { print -u2 -r -- "[ql-ab] error: $*"; exit 1; }

usage() {
  cat <<'EOF'
scripts/ql-ab.zsh - Headless 4K (3840x2160) A/B timedemo benchmark: renderermtl vs glmt.

Runs the same Quake Live timedemo off-screen at 3840x2160 (or --size WxH) across
interleaved rounds on:
  - renderermtl (r_enablePostProcess 0, like-for-like vs glmt)
  - glmt        (r_enablePostProcess 0, reference glmt QuakeLive.app via --glmt-app)
  - renderermtl (default QL bloom ON, r_enablePostProcess 1 r_enableBloom 1)

Never modifies glmt/ or either .app bundle,
and never starts Steam, Wine, or any visible window.

Usage:
  scripts/ql-ab.zsh [options]

Options:
  --demo <name|path>   Demo name or .dm_91 path (default: auto-discover first .dm_91)
  --size <WxH>         Render resolution (default: 3840x2160)
  --runs <N>           Interleaved rounds per arm (default: 5)
  --mtl-app <path>     Path to renderermtl QuakeLive.app (default: $WORK/ql-native/QuakeLive.app)
  --glmt-app <path>    Path to reference glmt QuakeLive.app (e.g. from tag ql-native-glmt-working)
  --data <dir>         Baseq3 parent directory containing baseq3/pak00.pk3
  --out <dir>          Output directory for logs and summary.json
  --skip-bloom         Skip the default-bloom renderermtl arm
  --no-probe           Disable read-only Metal command-buffer probe dylib
  --no-gate            Print metrics without failing exit code on acceptance gate
  --parse-dir <dir>    Parse and summarize an existing A/B output directory (offline)
  -h, --help           Show this help
EOF
}

zmodload zsh/system 2>/dev/null || true
release_lock() {
  (( LOCK_HELD )) || return 0
  [[ "${sysparams[pid]:-$$}" == "$LOCK_OWNER_PID" ]] || return 0
  rmdir "$QLN_BUILD_LOCK" 2>/dev/null || true
  LOCK_HELD=0
}
acquire_lock() {
  (( ! LOCK_HELD )) || return 0
  mkdir "$QLN_BUILD_LOCK" 2>/dev/null || die "another build/benchmark holds $QLN_BUILD_LOCK; wait and retry"
  LOCK_HELD=1
  LOCK_OWNER_PID="${sysparams[pid]:-$$}"
}
TRAPEXIT() { release_lock; }
TRAPINT()  { release_lock; exit 130; }
TRAPTERM() { release_lock; exit 143; }

no_game() {
  local hit
  hit=$(ps -axo pid=,comm= 2>/dev/null | awk -v self="$$" -v parent="$PPID" '
    $1 == self || $1 == parent { next }
    {
      cmd = tolower($0)
      sub(/^[[:space:]]*[0-9]+[[:space:]]+/, "", cmd)
      if (cmd ~ /(quakelive|ioquake|wine)/) print $0
    }
  ')
  [[ -z "$hit" ]] || die "a game or Wine process is running; refusing to benchmark ($hit)"
}

file_sha256() {
  local f=$1
  [[ -f "$f" ]] || { print -r -- "missing"; return 0; }
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$f" | awk '{print $1}'
  else
    sha256sum "$f" | awk '{print $1}'
  fi
}

parse_and_summarize() {
  local dir=$1 enforce_gate=$2
  python3 - "$dir" "$enforce_gate" <<'PY'
import json, math, os, re, statistics, sys

out_dir = sys.argv[1]
enforce_gate = int(sys.argv[2])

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
        r"probe cb_total=(\d+) cb_errors=(\d+) gpu_samples=(\d+) "
        r"gpu_avg=([0-9.]+)ms gpu_p50=([0-9.]+)ms gpu_p99=([0-9.]+)ms gpu_max=([0-9.]+)ms "
        r"(?:gpu_warm_avg=([0-9.]+)ms gpu_warm_p50=([0-9.]+)ms gpu_warm_p99=([0-9.]+)ms )?"
        r"alloc_peak_mb=([0-9.]+) alloc_peak_bytes=(\d+) alloc_end_mb=([0-9.]+) alloc_end_bytes=(\d+)",
        txt,
    )
    if not m:
        return {}
    out = {
        "cb_total": int(m.group(1)),
        "cb_errors": int(m.group(2)),
        "gpu_samples": int(m.group(3)),
        "gpu_avg_ms": float(m.group(4)),
        "gpu_p50_ms": float(m.group(5)),
        "gpu_p99_ms": float(m.group(6)),
        "gpu_max_ms": float(m.group(7)),
        "alloc_peak_mb": float(m.group(11)),
        "alloc_end_mb": float(m.group(13)),
    }
    if m.group(8) is not None:
        out["gpu_warm_avg_ms"] = float(m.group(8))
        out["gpu_warm_p50_ms"] = float(m.group(9))
        out["gpu_warm_p99_ms"] = float(m.group(10))
    return out

def parse_run(arm, run_idx):
    log_path = os.path.join(out_dir, f"run_{run_idx}_{arm}.log")
    drv_path = os.path.join(out_dir, f"run_{run_idx}_{arm}_driver.log")
    probe_path = os.path.join(out_dir, f"run_{run_idx}_{arm}_probe.txt")
    rc_path = os.path.join(out_dir, f"run_{run_idx}_{arm}.rc")

    if not os.path.isfile(log_path):
        return {"error": f"missing {os.path.basename(log_path)}"}
    txt = open(log_path, errors="replace").read()
    drv = open(drv_path, errors="replace").read() if os.path.isfile(drv_path) else ""
    rc = int(open(rc_path).read().strip()) if os.path.isfile(rc_path) else 0

    td = re.findall(r"(\d+)\s+frames\s+([0-9.]+)\s+seconds\s+([0-9.]+)\s+fps", txt)
    if not td:
        return {"error": f"missing timedemo line in {os.path.basename(log_path)}", "rc": rc}
    frames, secs, fps = int(td[-1][0]), float(td[-1][1]), float(td[-1][2])

    errors = []
    if rc != 0:
        errors.append(f"exit_code={rc}")
    if frames <= 0:
        errors.append("frames=0")
    bad_val = re.findall(
        r"(?i)(MTLDebug[^\n]*|Metal API Validation[^\n]*|MTLGPUDebug[^\n]*|"
        r"failed assertion[^\n]*|command buffer error[^\n]*)",
        txt + "\n" + drv,
    )
    bad_val = [b for b in bad_val if not re.search(r"API Validation Enabled|Shader Validation Enabled", b, re.I)]
    if bad_val:
        errors.append(f"validation={len(bad_val)}")

    probe = parse_probe(probe_path)
    if meta.get("probe") is True:
        if not probe or probe.get("gpu_samples", 0) <= 0:
            errors.append("missing_probe")
    if probe.get("cb_errors", 0) > 0:
        errors.append(f"cb_errors={probe['cb_errors']}")

    rec = {
        "run": run_idx,
        "rc": rc,
        "frames": frames,
        "seconds": secs,
        "fps": fps,
        "frame_p50_ms": None,
        "frame_p99_ms": None,
        "submit_avg_ms": None,
        "submit_p99_ms": None,
        "submit_worst_ms": None,
        "gpu_avg_ms": probe.get("gpu_avg_ms"),
        "gpu_p50_ms": probe.get("gpu_p50_ms"),
        "gpu_p99_ms": probe.get("gpu_p99_ms"),
        "gpu_max_ms": probe.get("gpu_max_ms"),
        "gpu_warm_avg_ms": probe.get("gpu_warm_avg_ms"),
        "gpu_warm_p50_ms": probe.get("gpu_warm_p50_ms"),
        "gpu_warm_p99_ms": probe.get("gpu_warm_p99_ms"),
        "alloc_peak_mb": probe.get("alloc_peak_mb"),
        "alloc_end_mb": probe.get("alloc_end_mb"),
        "cb_total": probe.get("cb_total"),
        "pso_after_frame1": None,
        "metallib_load_ms": None,
        "depth_storage": None,
        "ql_bloom": None,
        "errors": errors,
    }

    if arm.startswith("mtl"):
        init_m = re.search(
            r"renderermtl: init complete .*metallib_load_ms=([0-9.]+)ms.*depth_storage=([a-z]+)",
            txt,
        )
        if init_m:
            rec["metallib_load_ms"] = float(init_m.group(1))
            rec["depth_storage"] = init_m.group(2)

        shut_m = re.findall(
            r"renderermtl: shutdown complete alloc_bytes=(\d+) presenter_threads=(\d+) "
            r"frames=(\d+) .*?pso_after_frame1=(\d+).*?ql_bloom=(\d+)",
            txt,
        )
        if shut_m:
            alloc_end, threads, _, pso1, qlb = map(int, shut_m[-1])
            rec["pso_after_frame1"] = pso1
            rec["ql_bloom"] = qlb
            if threads != 0:
                errors.append(f"leaked_threads={threads}")
            if pso1 != 0:
                errors.append(f"pso_after_frame1={pso1}")
            if rec["alloc_end_mb"] is None:
                rec["alloc_end_mb"] = alloc_end / (1024.0 * 1024.0)

        stat_lines = re.findall(r"renderermtl: stats [^\n]+", txt)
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
        if arm == "mtl_bloom" and (rec["ql_bloom"] is None or rec["ql_bloom"] <= 0):
            errors.append("ql_bloom=0")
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
        "gpu_avg_ms_median": median(col("gpu_avg_ms")),
        "gpu_avg_ms_range": [min(col("gpu_avg_ms")), max(col("gpu_avg_ms"))] if col("gpu_avg_ms") else None,
        "gpu_p50_ms_median": median(col("gpu_p50_ms")),
        "gpu_p99_ms_median": median(col("gpu_p99_ms")),
        "gpu_p99_ms_range": [min(col("gpu_p99_ms")), max(col("gpu_p99_ms"))] if col("gpu_p99_ms") else None,
        "gpu_warm_p99_ms_median": median(col("gpu_warm_p99_ms")),
        "gpu_warm_p99_ms_range": [min(col("gpu_warm_p99_ms")), max(col("gpu_warm_p99_ms"))] if col("gpu_warm_p99_ms") else None,
        "gpu_max_ms_max": max(col("gpu_max_ms")) if col("gpu_max_ms") else None,
        "alloc_peak_mb_median": median(col("alloc_peak_mb")),
        "alloc_end_mb_median": median(col("alloc_end_mb")),
        "cb_total_median": median(col("cb_total")),
        "pso_after_frame1_max": max(col("pso_after_frame1")) if col("pso_after_frame1") else None,
        "metallib_load_ms_median": median(col("metallib_load_ms")),
        "depth_storage": col("depth_storage")[0] if col("depth_storage") else None,
        "per_run": recs,
    }
    summary["arms"][arm] = agg

print(f"=== Quake Live 4K Off-Screen A/B Benchmark ({meta.get('demo')}, {meta.get('size')}, {runs} interleaved runs/arm) ===")
if meta.get("uptime"):
    print(f"Host: {meta.get('ncpu', '?')} CPUs | {meta.get('uptime')}")
print(
    f"{'Arm':14s} {'Avg FPS (med, range)':24s} {'Frame p99':16s} {'CPU submit':18s} "
    f"{'GPU avg':16s} {'GPU p99':16s} {'Metal MB (pk/end)':18s} {'Err':4s}"
)
print("-" * 130)
for arm in arms:
    a = summary["arms"][arm]
    valid = [r for r in a["per_run"] if "error" not in r]
    def col(k): return [r[k] for r in valid if r.get(k) is not None]
    fps_s = fmt_med_range(col("fps"), "", 1)
    fp99_s = fmt_med_range(col("frame_p99_ms"), "ms", 2)
    if col("submit_avg_ms"):
        sub_s = f"{a['submit_avg_ms_median']:.2f}/{a['submit_p99_ms_median']:.2f}ms" if a["submit_p99_ms_median"] is not None else f"{a['submit_avg_ms_median']:.2f}ms"
    elif col("submit_worst_ms"):
        sub_s = f"worst {a['submit_worst_ms_median']:.2f}ms"
    else:
        sub_s = "n/a"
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
    print(f"{arm:14s} {fps_s:24s} {fp99_s:16s} {sub_s:18s} {gavg_s:16s} {gp99_s:16s} {mem_s:18s} {a['error_count']:<4d}")

gate_ok = not any_errors
gate_reasons = []
if any_errors:
    gate_reasons.append("one or more runs reported errors or missing metrics")

mtl = summary["arms"].get("mtl_nopost")
glmt = summary["arms"].get("glmt_nopost")
if mtl and glmt:
    mfps, gfps = mtl.get("fps_median"), glmt.get("fps_median")
    mgpu, ggpu = mtl.get("gpu_p99_ms_median"), glmt.get("gpu_p99_ms_median")
    if mfps is None or gfps is None:
        gate_ok = False
        gate_reasons.append("missing avg fps on mtl_nopost or glmt_nopost")
    else:
        if mfps >= 980.0 and gfps >= 980.0:
            summary["gate"]["minmsec_ceiling_note"] = (
                f"both arms hit ioquakezero minMsec=1 (~1000 fps) ceiling "
                f"(mtl={mfps:.1f} vs glmt={gfps:.1f} fps; 10 fps clamp tolerance applied); "
                f"GPU ms is the unconstrained metric"
            )
            if mfps + 10.0 < gfps:
                gate_ok = False
                gate_reasons.append(f"mtl_nopost fps ({mfps:.1f}) < glmt_nopost ({gfps:.1f}) beyond 10 fps clamp tolerance")
        elif mfps < gfps:
            gate_ok = False
            gate_reasons.append(f"mtl_nopost fps ({mfps:.1f}) < glmt_nopost ({gfps:.1f})")

    if mgpu is None or ggpu is None:
        gate_ok = False
        gate_reasons.append("missing GPU p99 on mtl_nopost or glmt_nopost")
    elif mgpu > ggpu:
        gate_ok = False
        gate_reasons.append(f"mtl_nopost GPU p99 ({mgpu:.2f}ms) > glmt_nopost ({ggpu:.2f}ms)")

    if mfps is not None and gfps is not None and mgpu is not None and ggpu is not None:
        fps_ratio = mfps / gfps if gfps > 0 else 0.0
        gpu_speedup = ggpu / mgpu if mgpu > 0 else 0.0
        summary["gate"]["fps_ratio"] = round(fps_ratio, 3)
        summary["gate"]["gpu_p99_speedup"] = round(gpu_speedup, 3)
        warm_s = ""
        mwp, gwp = mtl.get("gpu_warm_p99_ms_median"), glmt.get("gpu_warm_p99_ms_median")
        mp50, gp50 = mtl.get("gpu_p50_ms_median"), glmt.get("gpu_p50_ms_median")
        if mp50 is not None and gp50 is not None:
            warm_s += f" | GPU p50 {mp50:.2f}ms vs {gp50:.2f}ms"
        if mwp is not None and gwp is not None:
            warm_s += f" | steady-state (>500f) GPU p99 {mwp:.2f}ms vs {gwp:.2f}ms"
        print(
            f"\nComparison (r_enablePostProcess 0): fps {mfps:.1f} vs {gfps:.1f} ({fps_ratio:.2f}x) | "
            f"GPU p99 {mgpu:.2f}ms vs {ggpu:.2f}ms ({gpu_speedup:.2f}x faster){warm_s}"
        )
        if summary["gate"].get("minmsec_ceiling_note"):
            print("Note:", summary["gate"]["minmsec_ceiling_note"])

summary["gate"]["passed"] = gate_ok
summary["gate"]["reasons"] = gate_reasons
with open(os.path.join(out_dir, "summary.json"), "w", encoding="utf-8") as fh:
    json.dump(summary, fh, indent=2)

if gate_ok:
    if summary["gate"].get("minmsec_ceiling_note"):
        print("VERDICT: PASS (tied within 10 fps tolerance at ~1000 fps minMsec=1 tick clamp; GPU p99 <= glmt, 0 errors)")
    else:
        print("VERDICT: PASS (renderermtl avg fps >= glmt and GPU p99 <= glmt, 0 errors)")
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
#import <objc/runtime.h>
#import <os/lock.h>
#import <stdatomic.h>
#import <stdio.h>
#import <stdlib.h>
#import <string.h>

#define QLAB_MAX_SAMPLES 65536u

static os_unfair_lock s_lock = OS_UNFAIR_LOCK_INIT;
static float          s_gpuMs[QLAB_MAX_SAMPLES];
static uint32_t       s_gpuCount = 0;
static double         s_gpuSum = 0.0;
static uint32_t       s_cbTotal = 0;
static uint32_t       s_cbErrors = 0;
static uint64_t       s_allocPeak = 0;
static uint64_t       s_allocEnd = 0;
static IMP            s_origCommit = NULL;

static int qlab_cmp_float(const void *a, const void *b) {
    float x = *(const float *)a, y = *(const float *)b;
    return (x < y) ? -1 : (x > y) ? 1 : 0;
}

static void qlab_commit(id self, SEL _cmd) {
    if (getenv("QLAB_PROBE_OUT")) {
        id<MTLCommandBuffer> cb = (id<MTLCommandBuffer>)self;
        NSString *lbl = cb.label;
        BOOL skipUpload = (lbl && ([lbl hasPrefix:@"qlm.upload"] || [lbl isEqualToString:@"qlm.readPixels"])) ? YES : NO;
        if (!skipUpload) {
            [cb addCompletedHandler:^(id<MTLCommandBuffer> done) {
                double gpuMs = (done.GPUEndTime - done.GPUStartTime) * 1000.0;
                uint64_t alloc = done.device ? (uint64_t)done.device.currentAllocatedSize : 0;
                BOOL err = (done.status == MTLCommandBufferStatusError);
                os_unfair_lock_lock(&s_lock);
                s_cbTotal++;
                if (err) s_cbErrors++;
                if (alloc > s_allocPeak) s_allocPeak = alloc;
                s_allocEnd = alloc;
                if (gpuMs > 0.0) {
                    s_gpuSum += gpuMs;
                    if (s_gpuCount < QLAB_MAX_SAMPLES) {
                        s_gpuMs[s_gpuCount++] = (float)gpuMs;
                    }
                }
                os_unfair_lock_unlock(&s_lock);
            }];
        }
    }
    ((void (*)(id, SEL))s_origCommit)(self, _cmd);
}

__attribute__((constructor))
static void qlab_probe_init(void) {
    if (!getenv("QLAB_PROBE_OUT")) return;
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
        s_origCommit = method_setImplementation(m, (IMP)qlab_commit);
    }
}

__attribute__((destructor))
static void qlab_probe_fini(void) {
    const char *path = getenv("QLAB_PROBE_OUT");
    if (!path || !*path) return;
    os_unfair_lock_lock(&s_lock);
    uint32_t total = s_cbTotal, errs = s_cbErrors, n = s_gpuCount;
    double avg = n ? (s_gpuSum / (double)n) : 0.0;
    double p50 = 0.0, p99 = 0.0, mx = 0.0;
    double wavg = 0.0, wp50 = 0.0, wp99 = 0.0;
    BOOL hasWarm = (n > 1000u) ? YES : NO;
    if (hasWarm) {
        uint32_t wn = n - 500u;
        float *wcp = (float *)malloc(wn * sizeof(float));
        if (wcp) {
            double wsum = 0.0;
            for (uint32_t i = 0; i < wn; i++) {
                wcp[i] = s_gpuMs[500u + i];
                wsum += wcp[i];
            }
            qsort(wcp, wn, sizeof(float), qlab_cmp_float);
            wavg = wsum / (double)wn;
            wp50 = wcp[wn / 2];
            wp99 = wcp[(uint32_t)((double)(wn - 1) * 0.99)];
            free(wcp);
        } else {
            hasWarm = NO;
        }
    }
    if (n > 0) {
        qsort(s_gpuMs, n, sizeof(float), qlab_cmp_float);
        p50 = s_gpuMs[n / 2];
        p99 = s_gpuMs[(uint32_t)((double)(n - 1) * 0.99)];
        mx = s_gpuMs[n - 1];
    }
    uint64_t pk = s_allocPeak, end = s_allocEnd;
    os_unfair_lock_unlock(&s_lock);

    FILE *fp = fopen(path, "w");
    if (fp) {
        if (hasWarm) {
            fprintf(fp,
                "probe cb_total=%u cb_errors=%u gpu_samples=%u "
                "gpu_avg=%.3fms gpu_p50=%.3fms gpu_p99=%.3fms gpu_max=%.3fms "
                "gpu_warm_avg=%.3fms gpu_warm_p50=%.3fms gpu_warm_p99=%.3fms "
                "alloc_peak_mb=%.2f alloc_peak_bytes=%llu alloc_end_mb=%.2f alloc_end_bytes=%llu\n",
                total, errs, n, avg, p50, p99, mx, wavg, wp50, wp99,
                (double)pk / (1024.0 * 1024.0), (unsigned long long)pk,
                (double)end / (1024.0 * 1024.0), (unsigned long long)end);
        } else {
            fprintf(fp,
                "probe cb_total=%u cb_errors=%u gpu_samples=%u "
                "gpu_avg=%.3fms gpu_p50=%.3fms gpu_p99=%.3fms gpu_max=%.3fms "
                "alloc_peak_mb=%.2f alloc_peak_bytes=%llu alloc_end_mb=%.2f alloc_end_bytes=%llu\n",
                total, errs, n, avg, p50, p99, mx,
                (double)pk / (1024.0 * 1024.0), (unsigned long long)pk,
                (double)end / (1024.0 * 1024.0), (unsigned long long)end);
        }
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
MTL_APP="${QLN_APP:-$WORK/ql-native/QuakeLive.app}"
GLMT_APP=""
DATA=""
OUT_DIR=""
SKIP_BLOOM=0
USE_PROBE=1
ENFORCE_GATE=1
PARSE_DIR=""

while (( $# )); do
  case "$1" in
    --demo)       [[ $# -ge 2 ]] || die "--demo requires a value"; DEMO=$2; shift 2 ;;
    --size)       [[ $# -ge 2 ]] || die "--size requires WxH"; SIZE=$2; shift 2 ;;
    --runs)       [[ $# -ge 2 ]] || die "--runs requires N"; RUNS=$2; shift 2 ;;
    --mtl-app)    [[ $# -ge 2 ]] || die "--mtl-app requires a path"; MTL_APP=$2; shift 2 ;;
    --glmt-app)   [[ $# -ge 2 ]] || die "--glmt-app requires a path"; GLMT_APP=$2; shift 2 ;;
    --data)       [[ $# -ge 2 ]] || die "--data requires a directory"; DATA=$2; shift 2 ;;
    --out)        [[ $# -ge 2 ]] || die "--out requires a directory"; OUT_DIR=$2; shift 2 ;;
    --skip-bloom) SKIP_BLOOM=1; shift ;;
    --no-probe)   USE_PROBE=0; shift ;;
    --no-gate)    ENFORCE_GATE=0; shift ;;
    --parse-dir)  [[ $# -ge 2 ]] || die "--parse-dir requires a directory"; PARSE_DIR=$2; shift 2 ;;
    -h|--help)    usage; exit 0 ;;
    *)            die "unknown option: $1 (see --help)" ;;
  esac
done

if [[ -n "$PARSE_DIR" ]]; then
  parse_and_summarize "$PARSE_DIR" "$ENFORCE_GATE"
  exit $?
fi

[[ "$(uname -s)" == Darwin ]] || die "live A/B execution requires macOS arm64 (use --parse-dir for offline parsing)"
[[ "$SIZE" == <->x<-> ]] || die "invalid --size '$SIZE' (expected WxH, e.g. 3840x2160)"
[[ "$RUNS" == <-> && "$RUNS" -ge 1 ]] || die "invalid --runs '$RUNS' (expected integer >= 1)"

W="${SIZE%x*}"
H="${SIZE#*x}"

[[ -x "$MTL_APP/Contents/MacOS/$QLN_EXE" ]] || die "renderermtl app not found at $MTL_APP (run scripts/ql-native.zsh build)"
[[ -n "$GLMT_APP" ]] || die "--glmt-app <path> is required (build a glmt reference bundle from tag ql-native-glmt-working)"
[[ -x "$GLMT_APP/Contents/MacOS/$QLN_EXE" ]] || die "glmt reference app not found at $GLMT_APP (pass --glmt-app)"
[[ "${MTL_APP:A}" != "${GLMT_APP:A}" ]] || die "--mtl-app and --glmt-app point to the same bundle ($MTL_APP)"

if [[ -z "$DATA" ]]; then
  if [[ -f "$WORK/ql-native/data/current/baseq3/pak00.pk3" ]]; then
    DATA="$WORK/ql-native/data/current"
  fi
fi
[[ -n "$DATA" && -f "$DATA/baseq3/pak00.pk3" ]] || die "pak00.pk3 not found (pass --data or run scripts/ql-native.zsh use ...)"

DEMO_FILE=""
if [[ -n "$DEMO" && -f "$DEMO" ]]; then
  DEMO_FILE="${DEMO:A}"
else
  local -a demo_dirs=(
    "$WORK/ql-native/home/baseq3/demos"
    "$DATA/baseq3/demos"
  )
  local d f
  for d in $demo_dirs; do
    [[ -d "$d" ]] || continue
    if [[ -n "$DEMO" ]]; then
      if [[ -f "$d/$DEMO" ]]; then DEMO_FILE="$d/$DEMO"; break; fi
      if [[ -f "$d/$DEMO.dm_91" ]]; then DEMO_FILE="$d/$DEMO.dm_91"; break; fi
    else
      for f in "$d"/*aerowalk*.dm_91(N[1]) "$d"/*.dm_91(N[1]); do
        [[ -f "$f" ]] || continue
        DEMO_FILE="$f"
        break
      done
      [[ -n "$DEMO_FILE" ]] && break
    fi
  done
fi
[[ -n "$DEMO_FILE" && -f "$DEMO_FILE" ]] || die "no .dm_91 demo found (pass --demo <path-to-demo.dm_91>)"
DEMO_NAME="${${DEMO_FILE:t}%.dm_*}"

OUT_DIR="${OUT_DIR:-$WORK/ql-native/ab-$(date +%Y%m%d-%H%M%S)}"
if [[ -e "$OUT_DIR" ]]; then
  [[ -d "$OUT_DIR" ]] || die "output path exists and is not a directory: $OUT_DIR"
  local -a existing=("$OUT_DIR"/*(ND))
  (( $#existing == 0 )) || die "output directory already exists and is non-empty: $OUT_DIR (choose a new --out path)"
fi

acquire_lock
no_game
mkdir -p "$OUT_DIR"

GLMT_BIN_SHA_BEFORE=$(file_sha256 "$GLMT_APP/Contents/MacOS/$QLN_EXE")
GLMT_LIB_SHA_BEFORE=$(file_sha256 "$GLMT_APP/Contents/MacOS/libglmt.dylib")

PROBE_DYLIB=""
if (( USE_PROBE )); then
  PROBE_DYLIB="$OUT_DIR/libmtlprobe.dylib"
  say "building read-only Metal telemetry probe ($PROBE_DYLIB)"
  build_metal_probe "$PROBE_DYLIB"
fi

local -a ARMS=(mtl_nopost glmt_nopost)
(( SKIP_BLOOM )) || ARMS+=(mtl_bloom)

for arm in $ARMS; do
  mkdir -p "$OUT_DIR/home_$arm/baseq3/demos"
  cp -f "$DEMO_FILE" "$OUT_DIR/home_$arm/baseq3/demos/${DEMO_FILE:t}"
done

UPTIME_STR=$(uptime | sed 's/^[[:space:]]*//')
NCPU=$(sysctl -n hw.ncpu 2>/dev/null || echo "?")

python3 - "$OUT_DIR/meta.json" "$DEMO_NAME" "$DEMO_FILE" "$SIZE" "$RUNS" "$UPTIME_STR" "$NCPU" "$MTL_APP" "$GLMT_APP" "$USE_PROBE" "${ARMS[@]}" <<'PY'
import json, sys
out, demo, demo_file, size, runs, up, ncpu, mtl_app, glmt_app, probe = sys.argv[1:11]
arms = sys.argv[11:]
json.dump({
    "demo": demo,
    "demo_file": demo_file,
    "size": size,
    "runs": int(runs),
    "uptime": up,
    "ncpu": ncpu,
    "mtl_app": mtl_app,
    "glmt_app": glmt_app,
    "probe": bool(int(probe)),
    "arms": arms,
}, open(out, "w", encoding="utf-8"), indent=2)
PY

run_one() {
  local arm=$1 idx=$2
  local arm_home="$OUT_DIR/home_$arm"
  local log="$OUT_DIR/run_${idx}_${arm}.log"
  local drv="$OUT_DIR/run_${idx}_${arm}_driver.log"
  local probe_out="$OUT_DIR/run_${idx}_${arm}_probe.txt"
  local rc_file="$OUT_DIR/run_${idx}_${arm}.rc"
  local -a env_cmd=(env SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy)
  local -a game_args=(
    +set fs_basepath "$DATA"
    +set fs_homepath "$arm_home"
    +set com_maxfps 250
    +set r_swapInterval 0
    +set r_texturebits 32
    +set r_fullscreen 0
    +set r_windowedMode -1
    +set r_windowedWidth "$W"
    +set r_windowedHeight "$H"
    +set timedemo 1
    +set nextdemo quit
  )
  local exe

  no_game
  rm -f "$arm_home/baseq3/qzconfig.cfg" "$arm_home/baseq3/repconfig.cfg"

  if (( USE_PROBE )); then
    env_cmd+=(DYLD_INSERT_LIBRARIES="$PROBE_DYLIB" QLAB_PROBE_OUT="$probe_out")
  fi

  case "$arm" in
    mtl_nopost)
      exe="$MTL_APP/Contents/MacOS/$QLN_EXE"
      env_cmd+=(QLM_OFFSCREEN=1 QLM_PRESENT=tear QLM_STATS=500)
      game_args+=(+set cl_renderer metal +set r_vbo 1 +set r_enablePostProcess 0 +set r_enableBloom 0)
      ;;
    mtl_bloom)
      exe="$MTL_APP/Contents/MacOS/$QLN_EXE"
      env_cmd+=(QLM_OFFSCREEN=1 QLM_PRESENT=tear QLM_STATS=500)
      game_args+=(+set cl_renderer metal +set r_vbo 1 +set r_enablePostProcess 1 +set r_enableBloom 1)
      ;;
    glmt_nopost)
      exe="$GLMT_APP/Contents/MacOS/$QLN_EXE"
      env_cmd+=(GLMT_SDL_OFFSCREEN=1 GLMT_PRESENT=tear GLMT_STATS=500 GLMT_LOG="$drv")
      game_args+=(+set cl_renderer opengl1 +set r_enablePostProcess 0 +set r_enableBloom 0)
      ;;
    *)
      die "unknown arm: $arm"
      ;;
  esac

  game_args+=(+demo "$DEMO_NAME")
  say "round $idx/$RUNS: $arm ($SIZE, $DEMO_NAME)"
  local rc=0
  ( cd "$arm_home" && "${env_cmd[@]}" "$exe" "${game_args[@]}" </dev/null >"$log" 2>&1 ) || rc=$?
  print -r -- "$rc" >"$rc_file"
}

local r k arm_idx n_arms=${#ARMS}
for (( r = 1; r <= RUNS; r++ )); do
  for (( k = 0; k < n_arms; k++ )); do
    arm_idx=$(( ( (r - 1) + k ) % n_arms + 1 ))
    run_one "${ARMS[$arm_idx]}" "$r"
  done
done

GLMT_BIN_SHA_AFTER=$(file_sha256 "$GLMT_APP/Contents/MacOS/$QLN_EXE")
GLMT_LIB_SHA_AFTER=$(file_sha256 "$GLMT_APP/Contents/MacOS/libglmt.dylib")
[[ "$GLMT_BIN_SHA_BEFORE" == "$GLMT_BIN_SHA_AFTER" && "$GLMT_LIB_SHA_BEFORE" == "$GLMT_LIB_SHA_AFTER" ]] ||
  die "glmt reference app SHA-256 changed unexpectedly!"
say "glmt reference app untouched (ioquakelive=${GLMT_BIN_SHA_AFTER[1,12]} libglmt=${GLMT_LIB_SHA_AFTER[1,12]})"

parse_and_summarize "$OUT_DIR" "$ENFORCE_GATE"
