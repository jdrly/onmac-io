#!/usr/bin/env zsh
# SPDX-License-Identifier: GPL-3.0-or-later

set -euo pipefail

SCRIPT_DIR=${0:A:h}
REPO_ROOT=${SCRIPT_DIR:h}
Q4PROTO_WORK=${Q4PROTO_WORK:-"$REPO_ROOT/work/q4proto"}
Q4PROTO_TOOLS="$REPO_ROOT/tools/q4proto"
Q4PROTO_PROXY="$Q4PROTO_TOOLS/q4proto_proxy.py"
Q4PROTO_MOCK="$Q4PROTO_TOOLS/mock_server_285.py"

q4p_die() {
  print -u2 -- "q4-proto-harness: error: $*"
  exit 1
}

q4p_has_i386_multilib() {
  [[ -e /lib/ld-linux.so.2 || -e /lib32/ld-linux.so.2 ]]
}

q4p_free_udp_port() {
  python3 -c 'import socket; s=socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()'
}

q4p_usage() {
  cat <<'EOF'
Usage: scripts/q4-proto-harness.zsh <command> [options]

Commands:
  env                    Inspect host architecture, 32-bit x86 multilib, and work/q4proto layout
  test                   Run Python protocol 2.85 unit tests and harness selftest
  selftest               Run loopback mock-server + proxy capture + inspect smoke test
  client-e2e             Run real openQ4-client E2E browser + 2.85 handshake tests against mock_server_285.py
  mock-server [args...]  Start loopback mock protocol 2.85 server (passes args to mock_server_285.py)
  proxy [args...]        Start bidirectional UDP decoding proxy (passes args to q4proto_proxy.py proxy)
  inspect-demo <file>    Inspect a retail .ndmo85 network demo (header + channel decode)
  inspect-capture <file> Summarize a sanitized .q4pcap JSONL capture
  pk4-checksum <files>   Compute id Tech 4 MD4 pak checksums for .pk4 files
  retail-server          Launch local retail quake4ded.x86 in LAN mode (requires i386 multilib and paks)

Environment:
  Q4PROTO_WORK           Scratch directory (default: work/q4proto, gitignored)
  Q4PROTO_RETAIL_DIR     Retail Quake 4 1.4.2 directory containing q4base/ and q4mp/
  Q4PROTO_DED_BIN        Path to Linux quake4ded.x86 binary (default: $Q4PROTO_WORK/retail/quake4ded.x86)
  Q4PROTO_PORT           UDP port for retail-server (default: 28004)
  Q4PROTO_FS_GAME        Mod directory for retail-server (default: q4mp)
  Q4PROTO_MAP            Map for retail-server (default: mp/q4dm1)
  Q4PROTO_PURE           si_pure value for retail-server (default: 1)
EOF
}

q4p_cmd_env() {
  local arch multilib ded_bin ded_present
  arch=$(uname -m)
  if q4p_has_i386_multilib; then
    multilib="available"
  else
    multilib="absent"
  fi
  ded_bin=${Q4PROTO_DED_BIN:-"$Q4PROTO_WORK/retail/quake4ded.x86"}
  if [[ -x "$ded_bin" ]]; then
    ded_present="present"
  else
    ded_present="absent"
  fi
  print -- "host_os=$(uname -s)"
  print -- "host_arch=$arch"
  print -- "i386_multilib=$multilib"
  print -- "python3=$(python3 --version 2>&1)"
  print -- "zsh=$(zsh --version 2>&1)"
  print -- "work_dir=$Q4PROTO_WORK"
  print -- "retail_ded_bin=$ded_bin"
  print -- "retail_ded_state=$ded_present"
  print -- "recommended_server=$([[ "$multilib" == "available" && "$ded_present" == "present" ]] && print retail-server || print mock-server)"
}

q4p_cmd_mock_server() {
  mkdir -p "$Q4PROTO_WORK"
  exec python3 "$Q4PROTO_MOCK" "$@"
}

q4p_cmd_proxy() {
  mkdir -p "$Q4PROTO_WORK/captures"
  exec python3 "$Q4PROTO_PROXY" proxy "$@"
}

q4p_cmd_inspect_demo() {
  [[ $# -ge 1 ]] || q4p_die "inspect-demo requires a .ndmo85 file path"
  exec python3 "$Q4PROTO_PROXY" inspect-demo "$@"
}

q4p_cmd_inspect_capture() {
  [[ $# -ge 1 ]] || q4p_die "inspect-capture requires a .q4pcap file path"
  exec python3 "$Q4PROTO_PROXY" inspect-capture "$@"
}

q4p_cmd_pk4_checksum() {
  [[ $# -ge 1 ]] || q4p_die "pk4-checksum requires at least one .pk4 path"
  exec python3 "$Q4PROTO_PROXY" pk4-checksum "$@"
}

q4p_cmd_retail_server() {
  local ded_bin retail_dir save_dir port fs_game map_name pure_mode
  ded_bin=${Q4PROTO_DED_BIN:-"$Q4PROTO_WORK/retail/quake4ded.x86"}
  retail_dir=${Q4PROTO_RETAIL_DIR:-"$Q4PROTO_WORK/retail"}
  save_dir="$Q4PROTO_WORK/save"
  port=${Q4PROTO_PORT:-28004}
  fs_game=${Q4PROTO_FS_GAME:-q4mp}
  map_name=${Q4PROTO_MAP:-mp/q4dm1}
  pure_mode=${Q4PROTO_PURE:-1}

  if ! q4p_has_i386_multilib; then
    q4p_die "32-bit x86 multilib (/lib/ld-linux.so.2) is not installed on this host; use 'mock-server' on 64-bit-only Linux hosts or run quake4ded.x86 on a 32-bit-capable host"
  fi
  if [[ ! -x "$ded_bin" ]]; then
    q4p_die "retail dedicated binary not found at $ded_bin (place quake4ded.x86 and retail paks under $Q4PROTO_WORK/retail/, never in git)"
  fi
  if [[ ! -d "$retail_dir/q4base" ]]; then
    q4p_die "retail q4base/ directory not found under $retail_dir"
  fi

  mkdir -p "$save_dir/$fs_game"
  exec "$ded_bin" \
    +set fs_basepath "${retail_dir:a}" \
    +set fs_savepath "${save_dir:a}" \
    +set fs_game "$fs_game" \
    +set net_ip 127.0.0.1 \
    +set net_port "$port" \
    +set net_LANServer 1 \
    +set net_serverPunkbusterEnabled 0 \
    +set si_pure "$pure_mode" \
    +set si_gameType DM \
    +set si_maxPlayers 4 \
    +set si_name "q4proto local retail" \
    +set logFile 2 \
    +spawnServer "$map_name"
}

q4p_cmd_selftest() {
  local srv_port prx_port cap_file
  Q4P_ST_TMP="$Q4PROTO_WORK/selftest-$$"
  Q4P_ST_SRV_PID=""
  Q4P_ST_PRX_PID=""
  mkdir -p "$Q4P_ST_TMP"
  srv_port=$(q4p_free_udp_port)
  prx_port=$(q4p_free_udp_port)
  cap_file="$Q4P_ST_TMP/selftest.q4pcap"

  cleanup_selftest() {
    [[ -n "${Q4P_ST_PRX_PID:-}" ]] && kill "$Q4P_ST_PRX_PID" 2>/dev/null || true
    [[ -n "${Q4P_ST_SRV_PID:-}" ]] && kill "$Q4P_ST_SRV_PID" 2>/dev/null || true
    [[ -n "${Q4P_ST_PRX_PID:-}" ]] && wait "$Q4P_ST_PRX_PID" 2>/dev/null || true
    [[ -n "${Q4P_ST_SRV_PID:-}" ]] && wait "$Q4P_ST_SRV_PID" 2>/dev/null || true
    [[ -n "${Q4P_ST_TMP:-}" ]] && rm -rf "$Q4P_ST_TMP"
  }
  trap cleanup_selftest EXIT INT TERM

  python3 "$Q4PROTO_MOCK" --host 127.0.0.1 --port "$srv_port" --idle-timeout 10 --quiet &
  Q4P_ST_SRV_PID=$!
  python3 "$Q4PROTO_PROXY" proxy \
    --listen-host 127.0.0.1 --listen-port "$prx_port" \
    --target-host 127.0.0.1 --target-port "$srv_port" \
    --capture "$cap_file" --idle-timeout 10 --quiet &
  Q4P_ST_PRX_PID=$!

  PYTHONPATH="$REPO_ROOT" python3 - "$prx_port" <<'PY'
import socket, sys, time
from tools.q4proto.mock_server_285 import RETAIL_CLIENT_DATA_CHECKSUM
from tools.q4proto.q4proto_proxy import (
    PROTOCOL_285,
    build_connect,
    build_get_info,
    build_pure_client,
    build_retail_challenge,
    decode_oob,
)

port = int(sys.argv[1])
target = ("127.0.0.1", port)
sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
info = None
for _ in range(15):
    sock.settimeout(0.2)
    sock.sendto(build_get_info(0x5151), target)
    try:
        info = decode_oob(sock.recvfrom(65536)[0])
        break
    except (socket.timeout, ConnectionRefusedError):
        time.sleep(0.1)
assert info is not None and info["protocol"] == "2.85", info
sock.settimeout(2.0)
cid = 12345
sock.sendto(build_retail_challenge(cid, 0), target)
ch = decode_oob(sock.recvfrom(65536)[0])
chal = int(ch["challenge"], 16)
conn = build_connect(PROTOCOL_285, 0, RETAIL_CLIENT_DATA_CHECKSUM, chal, cid, 25000, "HARNESSGUID", "", 0)
sock.sendto(conn, target)
pure = decode_oob(sock.recvfrom(65536)[0])
assert pure["command"] == "pureServer" and pure["format"] == "retail_285", pure
sock.sendto(build_pure_client(chal, cid, [p["checksum"] for p in pure["paks"]], pure["game_paks"][0]["checksum"]), target)
time.sleep(0.05)
sock.sendto(conn, target)
cr = decode_oob(sock.recvfrom(65536)[0])
assert cr["command"] == "connectResponse" and cr["client_num"] == 0, cr
sock.close()
PY

  sleep 0.1
  kill "$Q4P_ST_PRX_PID" "$Q4P_ST_SRV_PID" 2>/dev/null || true
  wait "$Q4P_ST_PRX_PID" 2>/dev/null || true
  wait "$Q4P_ST_SRV_PID" 2>/dev/null || true
  Q4P_ST_PRX_PID=""
  Q4P_ST_SRV_PID=""

  if grep -q "HARNESSGUID" "$cap_file"; then
    q4p_die "selftest failed: GUID leaked into sanitized capture"
  fi
  python3 "$Q4PROTO_PROXY" inspect-capture "$cap_file" >/dev/null
  rm -rf "$Q4P_ST_TMP"
  Q4P_ST_TMP=""
  trap - EXIT INT TERM
  print -- "q4-proto-harness: selftest PASS (mock_port=$srv_port proxy_port=$prx_port)"
}

q4p_cmd_test() {
  (cd "$REPO_ROOT" && python3 -m unittest discover -s tools/q4proto -v)
  q4p_cmd_selftest
}

q4p_cmd_client_e2e() {
  exec python3 "$Q4PROTO_TOOLS/e2e_client_285.py" "$@"
}

cmd=${1:-help}
shift || true

case "$cmd" in
  env|check) q4p_cmd_env "$@" ;;
  test) q4p_cmd_test "$@" ;;
  selftest) q4p_cmd_selftest "$@" ;;
  client-e2e) q4p_cmd_client_e2e "$@" ;;
  mock-server) q4p_cmd_mock_server "$@" ;;
  proxy) q4p_cmd_proxy "$@" ;;
  inspect-demo) q4p_cmd_inspect_demo "$@" ;;
  inspect-capture) q4p_cmd_inspect_capture "$@" ;;
  pk4-checksum) q4p_cmd_pk4_checksum "$@" ;;
  retail-server) q4p_cmd_retail_server "$@" ;;
  help|-h|--help) q4p_usage ;;
  *) q4p_die "unknown command '$cmd' (run with --help)" ;;
esac
