#!/bin/zsh
set -euo pipefail
[[ -z "${QOM_LOGS:-}" ]] || export QL_LOGS="$QOM_LOGS"
ROOT="${0:A:h:h}"
SHARED="${ROOT:h}/shared"
if [[ -f "${0:A:h}/common.zsh" ]]; then
  source "${0:A:h}/common.zsh"
else
  source "$SHARED/scripts/common.zsh"
fi

Q3N_WORK="${Q3N_WORK:-$WORK/q3-native}"
Q3N_BUILD="${Q3N_BUILD:-$Q3N_WORK/build}"
Q3N_FIXTURE="${Q3N_FIXTURE:-$Q3N_WORK/fixture}"
Q3N_FIXTURE_GAME="${Q3N_FIXTURE_GAME:-q3m_fixture}"
Q3N_VMTEST_LOOPS="${Q3N_VMTEST_LOOPS:-500000}"
Q3N_VM_MIN_SPEEDUP="${Q3N_VM_MIN_SPEEDUP:-5}"
Q3N_ENTITLEMENTS="${Q3N_ENTITLEMENTS:-$ROOT/scripts/release/quake3-native.entitlements.plist}"

UNAME_S="$(uname -s)"
UNAME_M="$(uname -m)"
case "$UNAME_M" in
  arm64|aarch64) Q3N_ARCH=aarch64 ;;
  x86_64|amd64)  Q3N_ARCH=x86_64 ;;
  *)             Q3N_ARCH="$UNAME_M" ;;
esac

if [[ "$UNAME_S" == Darwin ]]; then
  Q3N_PLATFORM=darwin
  Q3N_NICE=()
else
  Q3N_PLATFORM=linux
  Q3N_NICE=(nice -n 19)
fi

Q3N_DED_EXE="quake3e.ded.$Q3N_ARCH"
Q3N_DED_BIN="${Q3N_DED_BIN:-$Q3N_BUILD/release-$Q3N_PLATFORM-$Q3N_ARCH/$Q3N_DED_EXE}"

say() { print -r -- "[q3-vm-test] $*"; }
die() { print -r -- "[q3-vm-test] FAIL: $*" >&2; exit 1; }

[[ "$Q3N_VMTEST_LOOPS" == <-> && "$Q3N_VMTEST_LOOPS" -gt 0 ]] || \
  die "Q3N_VMTEST_LOOPS must be a positive integer, got '$Q3N_VMTEST_LOOPS'"
[[ "$Q3N_VM_MIN_SPEEDUP" == <-> && "$Q3N_VM_MIN_SPEEDUP" -gt 0 ]] || \
  die "Q3N_VM_MIN_SPEEDUP must be a positive integer, got '$Q3N_VM_MIN_SPEEDUP'"
[[ -x "$Q3N_DED_BIN" ]] || \
  die "dedicated server binary not found: $Q3N_DED_BIN (run scripts/q3-native.zsh build-ded)"
[[ -f "$Q3N_FIXTURE/$Q3N_FIXTURE_GAME/z_q3m.pk3" && -f "$Q3N_FIXTURE/vmtest/z_vmtest.pk3" ]] || \
  die "synthetic fixture not found in $Q3N_FIXTURE (run scripts/q3-native.zsh fixture)"

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/q3-vm-test.XXXXXX")"
cleanup() { rm -rf "$TMP_DIR"; }
trap 'cleanup' EXIT
trap 'cleanup; exit 130' INT
trap 'cleanup; exit 143' TERM

run_vmtest() {
  local bin=$1 vm_game=$2 debug_mode=$3 tag=$4
  local home_dir="$TMP_DIR/home-$tag"
  mkdir -p "$home_dir"
  local -a env_cmd=(env)
  if [[ "$debug_mode" == "unset" ]]; then
    env_cmd+=(-u Q3M_DEBUG)
  else
    env_cmd+=("Q3M_DEBUG=$debug_mode")
  fi
  "${env_cmd[@]}" "${Q3N_NICE[@]}" "$bin" \
    +set fs_basepath "$Q3N_FIXTURE" \
    +set fs_homepath "$home_dir" \
    +set fs_basegame "$Q3N_FIXTURE_GAME" \
    +set fs_game vmtest \
    +set net_enabled 0 \
    +set dedicated 1 \
    +set vm_game "$vm_game" \
    +set sv_pure 0 \
    +set vmtest_loops "$Q3N_VMTEST_LOOPS" \
    +map q3m_box +vminfo +wait 2 +quit 2>&1
}

extract_result_line() {
  print -r -- "$1" | grep -m1 'Q3M_VMTEST_RESULT ' || true
}

extract_field() {
  local line=$1 key=$2
  print -r -- "$line" | sed -n "s/.* ${key}=\([^ ]*\).*/\1/p"
}

LAST_VERIFIED_HASH=""
DARWIN_JIT_UNSUPPORTED_CI=0

verify_parity_and_speedup() {
  local label=$1 bin=$2
  local out_interp out_jit line_interp line_jit
  local h_interp h_jit loops_interp loops_jit ms_interp ms_jit
  local tok_interp tok_jit bsp_interp bsp_jit mode_interp mode_jit
  local eff_jit_ms ratio_prefix ratio

  out_interp="$(run_vmtest "$bin" 1 1 "${label}-interp")" || {
    print -r -- "$out_interp" >&2
    die "$label: interpreter run (vm_game=1) exited non-zero"
  }
  line_interp="$(extract_result_line "$out_interp")"
  [[ -n "$line_interp" ]] || {
    print -r -- "$out_interp" >&2
    die "$label: missing Q3M_VMTEST_RESULT on vm_game=1"
  }
  h_interp="$(extract_field "$line_interp" hash)"
  loops_interp="$(extract_field "$line_interp" loops)"
  ms_interp="$(extract_field "$line_interp" elapsed_ms)"
  tok_interp="$(extract_field "$line_interp" tokens)"
  bsp_interp="$(extract_field "$line_interp" bsp_ok)"
  mode_interp="$(extract_field "$line_interp" vm_game)"

  [[ "$h_interp" =~ ^0x[0-9a-f]{8}$ ]] || die "$label: invalid interpreter hash '$h_interp'"
  [[ "$loops_interp" == "$Q3N_VMTEST_LOOPS" ]] || die "$label: interpreter loops=$loops_interp, wanted $Q3N_VMTEST_LOOPS"
  [[ "$bsp_interp" == "1" ]] || die "$label: interpreter bsp_ok=$bsp_interp, wanted 1"
  [[ "$tok_interp" == <-> && "$tok_interp" -gt 0 ]] || die "$label: interpreter tokens=$tok_interp, wanted >0"
  [[ "$mode_interp" == "1" ]] || die "$label: interpreter vm_game=$mode_interp, wanted 1"
  print -r -- "$out_interp" | grep -qF '[q3m-vm] qagame: interpreted' || \
    die "$label: Q3M_DEBUG=1 did not log '[q3m-vm] qagame: interpreted' on vm_game=1"
  print -r -- "$out_interp" | grep -qF 'qagame : interpreted' || \
    die "$label: vminfo did not report 'qagame : interpreted' on vm_game=1"

  out_jit="$(run_vmtest "$bin" 2 1 "${label}-jit")" || {
    print -r -- "$out_jit" >&2
    die "$label: JIT run (vm_game=2) exited non-zero"
  }
  line_jit="$(extract_result_line "$out_jit")"
  [[ -n "$line_jit" ]] || {
    print -r -- "$out_jit" >&2
    die "$label: missing Q3M_VMTEST_RESULT on vm_game=2"
  }
  h_jit="$(extract_field "$line_jit" hash)"
  loops_jit="$(extract_field "$line_jit" loops)"
  ms_jit="$(extract_field "$line_jit" elapsed_ms)"
  tok_jit="$(extract_field "$line_jit" tokens)"
  bsp_jit="$(extract_field "$line_jit" bsp_ok)"
  mode_jit="$(extract_field "$line_jit" vm_game)"

  [[ "$h_jit" =~ ^0x[0-9a-f]{8}$ ]] || die "$label: invalid JIT hash '$h_jit'"
  [[ "$loops_jit" == "$Q3N_VMTEST_LOOPS" ]] || die "$label: JIT loops=$loops_jit, wanted $Q3N_VMTEST_LOOPS"
  [[ "$bsp_jit" == "1" ]] || die "$label: JIT bsp_ok=$bsp_jit, wanted 1"
  [[ "$tok_jit" == "$tok_interp" ]] || die "$label: JIT tokens=$tok_jit != interpreter tokens=$tok_interp"
  [[ "$mode_jit" == "2" ]] || die "$label: JIT vm_game=$mode_jit, wanted 2"
  [[ "$h_jit" == "$h_interp" ]] || \
    die "$label: hash mismatch: interpreter=$h_interp jit=$h_jit"
  if [[ "$UNAME_S" == Darwin && "$UNAME_M" == arm64 && -n "${CI:-}" && "${Q3N_REQUIRE_JIT:-0}" != 1 ]] && \
     print -r -- "$out_jit" | grep -qF 'pthread_jit_write_protect_np not supported'; then
    print -r -- "$out_jit" | grep -qF '[q3m-vm] qagame: interpreted' || {
      print -r -- "$out_jit" >&2
      die "$label: missing interpreted fallback log when pthread_jit_write_protect_np is unsupported"
    }
    print -r -- "$out_jit" | grep -qF 'qagame : interpreted' || \
      die "$label: vminfo did not report 'qagame : interpreted' on pthread_jit_write_protect_np fallback"
    DARWIN_JIT_UNSUPPORTED_CI=1
    LAST_VERIFIED_HASH="$h_jit"
    say "$label PASS (CI VM without pthread_jit_write_protect_np): clean interpreted fallback, hash=$h_jit loops=$Q3N_VMTEST_LOOPS bsp_ok=1"
    return 0
  fi

  print -r -- "$out_jit" | grep -qF '[q3m-vm] qagame: compiled' || {
    print -r -- "$out_jit" >&2
    die "$label: Q3M_DEBUG=1 did not log '[q3m-vm] qagame: compiled' on vm_game=2"
  }
  print -r -- "$out_jit" | grep -qF 'qagame : compiled on load' || \
    die "$label: vminfo did not report 'qagame : compiled on load' on vm_game=2"
  [[ "$ms_interp" == <-> && "$ms_interp" -gt 0 ]] || \
    die "$label: interpreter elapsed_ms=$ms_interp too small to measure (increase Q3N_VMTEST_LOOPS)"
  [[ "$ms_jit" == <-> && "$ms_jit" -ge 0 ]] || \
    die "$label: invalid JIT elapsed_ms='$ms_jit'"

  if (( ms_jit == 0 )); then
    eff_jit_ms=1
    ratio_prefix=">="
  else
    eff_jit_ms=$ms_jit
    ratio_prefix=""
  fi
  ratio="$(awk -v i="$ms_interp" -v j="$eff_jit_ms" 'BEGIN { printf "%.1f", i / j }')"
  (( ms_interp >= Q3N_VM_MIN_SPEEDUP * eff_jit_ms )) || \
    die "$label: JIT speedup ${ratio_prefix}${ratio}x (${ms_interp}ms interp vs ${ms_jit}ms jit) is below ${Q3N_VM_MIN_SPEEDUP}x"

  LAST_VERIFIED_HASH="$h_jit"
  say "$label PASS: hash=$h_jit loops=$Q3N_VMTEST_LOOPS bsp_ok=1 interp=${ms_interp}ms jit=${ms_jit}ms speedup=${ratio_prefix}${ratio}x"
}

verify_parity_and_speedup "${Q3N_PLATFORM}-${Q3N_ARCH}" "$Q3N_DED_BIN"
host_hash="$LAST_VERIFIED_HASH"

out_quiet="$(run_vmtest "$Q3N_DED_BIN" 2 unset "quiet-check")" || {
  print -r -- "$out_quiet" >&2
  die "default console run without Q3M_DEBUG exited non-zero"
}
[[ -n "$(extract_result_line "$out_quiet")" ]] || die "missing Q3M_VMTEST_RESULT without Q3M_DEBUG"
if print -r -- "$out_quiet" | grep -qF '[q3m-vm]'; then
  die "default console output printed [q3m-vm] when Q3M_DEBUG was unset"
fi
say "quiet-default PASS: [q3m-vm] suppressed when Q3M_DEBUG is unset"

if [[ "$UNAME_S" == Darwin && "$UNAME_M" == arm64 ]]; then
  whence -p codesign >/dev/null || die "codesign is not on the PATH"
  [[ -f "$Q3N_ENTITLEMENTS" ]] || die "missing entitlements plist: $Q3N_ENTITLEMENTS"

  jit_bin="$TMP_DIR/quake3e.ded.aarch64.allow-jit"
  cp "$Q3N_DED_BIN" "$jit_bin"
  chmod +x "$jit_bin"
  codesign -f -s - -o runtime --entitlements "$Q3N_ENTITLEMENTS" "$jit_bin" >/dev/null 2>&1 || \
    die "codesign with allow-jit entitlements failed"
  ent_dump="$(codesign -d --entitlements - --xml "$jit_bin" 2>/dev/null || true)"
  print -r -- "$ent_dump" | grep -qF 'com.apple.security.cs.allow-jit' || \
    die "signed binary missing com.apple.security.cs.allow-jit entitlement"
  if print -r -- "$ent_dump" | grep -qE 'allow-unsigned-executable-memory|disable-library-validation'; then
    die "signed binary carries forbidden entitlement"
  fi
  verify_parity_and_speedup "darwin-arm64-hardened-allow-jit" "$jit_bin"
  [[ "$LAST_VERIFIED_HASH" == "$host_hash" ]] || \
    die "hardened allow-jit hash $LAST_VERIFIED_HASH != host hash $host_hash"

  nojit_bin="$TMP_DIR/quake3e.ded.aarch64.no-jit"
  cp "$Q3N_DED_BIN" "$nojit_bin"
  chmod +x "$nojit_bin"
  codesign -f -s - -o runtime "$nojit_bin" >/dev/null 2>&1 || \
    die "codesign -o runtime (without allow-jit) failed"
  out_nojit="$(run_vmtest "$nojit_bin" 2 1 "hardened-no-jit")" || {
    print -r -- "$out_nojit" >&2
    die "hardened binary without allow-jit crashed or exited non-zero instead of falling back to interpreter"
  }
  line_nojit="$(extract_result_line "$out_nojit")"
  [[ -n "$line_nojit" ]] || {
    print -r -- "$out_nojit" >&2
    die "hardened binary without allow-jit missing Q3M_VMTEST_RESULT"
  }
  h_nojit="$(extract_field "$line_nojit" hash)"
  bsp_nojit="$(extract_field "$line_nojit" bsp_ok)"
  [[ "$h_nojit" == "$host_hash" ]] || \
    die "hardened no-jit fallback hash $h_nojit != expected $host_hash"
  [[ "$bsp_nojit" == "1" ]] || \
    die "hardened no-jit fallback bsp_ok=$bsp_nojit, wanted 1"
  if (( DARWIN_JIT_UNSUPPORTED_CI )); then
    print -r -- "$out_nojit" | grep -qE 'mmap\(MAP_JIT\) failed|pthread_jit_write_protect_np not supported' || \
      die "hardened binary without allow-jit did not log JIT refusal reason"
  else
    print -r -- "$out_nojit" | grep -qF 'mmap(MAP_JIT) failed' || \
      die "hardened binary without allow-jit did not log mmap(MAP_JIT) failure"
  fi
  print -r -- "$out_nojit" | grep -qF '[q3m-vm] qagame: interpreted' || \
    die "hardened binary without allow-jit did not fall back to interpreted mode"
  print -r -- "$out_nojit" | grep -qF 'qagame : interpreted' || \
    die "hardened binary without allow-jit vminfo did not report interpreted"
  say "darwin-arm64-hardened-no-jit PASS: MAP_JIT refused, clean fallback to interpreted, hash=$h_nojit bsp_ok=1"
else
  say "skipped macOS arm64 Hardened Runtime codesign positive/negative tests on $Q3N_PLATFORM-$Q3N_ARCH"
fi

say "PASS"
