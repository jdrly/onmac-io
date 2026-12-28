#!/bin/zsh
set -euo pipefail
here="${0:A:h}"
bin="$here/.build/FirstStart"
[[ -x "$bin" ]] || { print -u2 "no FirstStart: run app/build.zsh first"; exit 1; }
box=$(mktemp -d /tmp/q1native-handover.XXXXXX)
trap 'rm -rf "$box"' EXIT

parts=(drive import skip-rerelease skip-classic play-rerelease play-classic other-picks repeat-launch missing-campaign missing-mod)
if (( ! $# )); then
  pids=() passed=0 failed=()
  for part in $parts; do
    zsh "$0" $part >"$box/$part.log" 2>&1 &
    pids+=($!)
  done
  for (( i = 1; i <= $#parts; i++ )); do
    print -r -- "--- $parts[i]"
    code=0
    wait $pids[i] || code=$?
    cat "$box/$parts[i].log"
    counts=$(sed -n '$s/^\([1-9][0-9]*\) passed, 0 failed$/\1/p' "$box/$parts[i].log")
    if (( code == 0 )) && [[ -n "$counts" ]]; then passed=$((passed + counts)); else failed+=($parts[i]); fi
  done
  print -r -- "$passed passed in $#parts parts, failed parts: ${failed:-none}"
  exit $(( $#failed > 0 ))
fi
part=$1
(( ${parts[(Ie)$part]} )) || { print -u2 -r -- "unknown part $part: $parts"; exit 1; }

pak() {
  python3 -c 'import struct, sys
names = [n.encode() for n in sys.argv[2:]]
body = b"x" * 64 * len(names)
d = b"".join(n.ljust(56, b"\0") + struct.pack("<ii", 12 + 64 * i, 64) for i, n in enumerate(names))
open(sys.argv[1], "wb").write(b"PACK" + struct.pack("<ii", 12 + len(body), len(d)) + body + d)' "$@"
}

mkdir -p "$box/good/ID1" "$box/empty"
pak "$box/good/ID1/PAK0.PAK" maps/start.bsp
pak "$box/good/ID1/PAK1.PAK" maps/e2m1.bsp

cat >"$box/launcher" <<LAUNCHER
#!/bin/sh
{
  echo "APPLAUNCHER_PLAY=\$APPLAUNCHER_PLAY"
  echo "MTL_HUD_ENABLED=\${MTL_HUD_ENABLED-<unset>}"
  echo "Q1M_FPS=\${Q1M_FPS-<unset>}"
  echo "Q1M_FPS_IN_ARGS=\${Q1M_FPS_IN_ARGS-<unset>}"
  echo "Q1M_LAUNCH_ARGS=\${Q1M_LAUNCH_ARGS-<unset>}"
  echo "Q1M_DEBUG=\${Q1M_DEBUG-<unset>}"
  echo "Q1M_STATS=\${Q1M_STATS-<unset>}"
  echo "Q1M_FLIP_TRACE=\${Q1M_FLIP_TRACE-<unset>}"
  echo "count=\$#"
  for a in "\$@"; do echo "argument=\$a"; done
} >"$box/handed"
LAUNCHER

cat >"$box/q1-script" <<Q1SCRIPT
#!/bin/zsh
print -r -- "\$*" >>"$box/q1-calls"
case "\${1:-}" in
  source)
    ready=\$(cat "$box/q1-ready" 2>/dev/null || print 1)
    src=\$(cat "$box/q1-source" 2>/dev/null || print depot)
    hud=\$(cat "$box/q1-hud" 2>/dev/null || print 0)
    fps=\$(cat "$box/q1-fps" 2>/dev/null || print 308)
    skip=\$(cat "$box/q1-skip" 2>/dev/null || print 0)
    dbg=\$(cat "$box/q1-dbg" 2>/dev/null || print 0)
    imported=\$(cat "$box/q1-imported-cfg" 2>/dev/null || true)
    print -r -- "ready=\$ready"
    print -r -- "source=\$([[ "\$ready" == 1 ]] && print "\$src" || true)"
    print -r -- "data=\$([[ "\$ready" == 1 ]] && print "$box/q1-game" || true)"
    print -r -- "data_kind=\$([[ "\$ready" == 1 ]] && ([[ "\$src" == free ]] && print free || print full) || print unknown)"
    print -r -- "in_use_path=\$([[ "\$ready" == 1 ]] && print "$box/q1-depot" || true)"
    print -r -- "in_use_label=\$([[ "\$ready" == 1 ]] && print 'Steam (macOS)' || true)"
    print -r -- "depot=\$([[ "\$ready" == 1 && "\$src" == depot ]] && print found || print absent)"
    print -r -- "depot_state=\$([[ "\$ready" == 1 && "\$src" == depot ]] && print found || print absent)"
    print -r -- "depot_dir=$box/q1-depot"
    print -r -- "depot_paks=\$([[ "\$ready" == 1 && "\$src" == depot ]] && print 2 || print 0)"
    print -r -- "depot_bytes=0"
    print -r -- "depot_message="
    print -r -- "steam=absent"
    print -r -- "steam_app=running"
    if [[ -f "$box/q1-folder" ]]; then
      print -r -- "folder=\$(cat "$box/q1-folder")"
      print -r -- "folder_state=ok"
      print -r -- "folder_message=pak1.pak found."
    else
      print -r -- "folder_state=none"
    fi
    print -r -- "free=\$([[ "\$ready" == 1 ]] && print ready || print absent)"
    print -r -- "free_message="
    print -r -- "home_config_present=\$([[ -n "\$imported" || -f "$box/q1-defaults-applied" ]] && print yes || print no)"
    print -r -- "home_config_dir=$box/q1-game/ezquake/configs"
    print -r -- "detected_config_dir=$box/q1-old-cfg/ezquake/configs"
    print -r -- "detected_config_label=Quakes on Mac (Quake)"
    print -r -- "detected_config_count=2"
    print -r -- "imported_config_from=\$imported"
    print -r -- "pref_fps=\$fps"
    print -r -- "pref_metal_hud=\$hud"
    print -r -- "pref_skip_launcher=\$skip"
    print -r -- "pref_debug_logging=\$dbg"
    print -r -- "busy=" ;;
  check)
    if [[ -f "\$3/ID1/PAK1.PAK" || -f "\$3/id1/pak1.pak" ]]; then
      print -r -- "folder=\$3"
      print -r -- "folder_state=ok"
      print -r -- "folder_message=pak1.pak found."
    else
      print -r -- "folder=\$3"
      print -r -- "folder_state=missing"
      print -r -- "folder_message=No pak1.pak in that folder."
    fi ;;
  use)
    case "\$2" in
      depot)
        if [[ -f "$box/fail-first" ]]; then
          rm "$box/fail-first"
          exit 1
        fi
        print -r -- 1 >"$box/q1-ready"
        print -r -- depot >"$box/q1-source" ;;
      folder)
        [[ ! -f "$box/use-fails" ]] || { print -r -- "[q1-metal] The disk is full."; exit 1; }
        [[ -f "\$3/ID1/PAK1.PAK" || -f "\$3/id1/pak1.pak" ]] || { print -r -- "[q1-metal] missing pak1.pak"; exit 1; }
        print -r -- "\$3" >"$box/q1-folder"
        print -r -- 1 >"$box/q1-ready"
        print -r -- folder >"$box/q1-source" ;;
      free)
        print -r -- 1 >"$box/q1-ready"
        print -r -- free >"$box/q1-source" ;;
      *) exit 1 ;;
    esac ;;
  pref|prefs)
    shift
    case "\${1:-}" in
      get)
        case "\${2:-}" in
          metal_hud) cat "$box/q1-hud" 2>/dev/null || print 0 ;;
          fps) cat "$box/q1-fps" 2>/dev/null || print 308 ;;
          skip_launcher) cat "$box/q1-skip" 2>/dev/null || print 0 ;;
          debug_logging) cat "$box/q1-dbg" 2>/dev/null || print 0 ;;
          *) exit 1 ;;
        esac ;;
      set)
        shift
        for kv in "\$@"; do
          case "\${kv%%=*}" in
            metal_hud) print -r -- "\${kv#*=}" >"$box/q1-hud" ;;
            fps) print -r -- "\${kv#*=}" >"$box/q1-fps" ;;
            skip_launcher) print -r -- "\${kv#*=}" >"$box/q1-skip" ;;
            debug_logging) print -r -- "\${kv#*=}" >"$box/q1-dbg" ;;
            *) exit 1 ;;
          esac
        done ;;
      *) exit 1 ;;
    esac ;;
  collect-logs)
    print -r -- "\${Q1M_SCREEN_LIMIT:-}" >"$box/q1-screen-limit"
    print -r -- "zip" >"$box/collected.zip"
    print -r -- "$box/collected.zip" ;;
  import-config)
    src=\${2:-$box/q1-old-cfg/ezquake/configs}
    print -r -- "\$src" >"$box/q1-imported-cfg"
    print -r -- "[q1-metal] imported 2 config file(s) from \$src" ;;
  pro-defaults)
    print -r -- 1 >"$box/q1-defaults-applied"
    print -r -- "[q1-metal] applied pro defaults to $box/q1-game/qw/quakemetal-pro.cfg" ;;
esac
Q1SCRIPT
chmod +x "$box/launcher" "$box/q1-script"

pass=0 failed=0
ok() { local what=$1; shift; if "$@" >/dev/null 2>&1; then pass=$((pass + 1)); else failed=$((failed + 1)); print -r -- "FAIL: $what"; fi; }

q1_reset() {
  rm -f "$box/handed" "$box/q1-ready" "$box/q1-source" "$box/q1-hud" "$box/q1-fps" "$box/q1-skip" \
    "$box/q1-dbg" "$box/q1-folder" "$box/q1-imported-cfg" "$box/q1-defaults-applied" "$box/q1-screen-limit" "$box/collected.zip"
  rm -rf "$box/q1-logs" "$box/q1-depot" "$box/q1-game" "$box/q1-work"
  : >"$box/q1-calls"
}
q1_drive() {
  env -u QOM_GAME_DIR -u Q1M_DIR -u Q1M_WORK QOM_LOGS="${QOM_LOGS:-$box/logs}" FIRSTSTART_GAME=quake-metal FIRSTSTART_SCRIPT="$box/q1-script" QUAKE_KIT_RESOURCES="$here/.build/Resources" "$bin" --drive "$@"
}

done_part() {
  print -r -- "$pass passed, $failed failed"
  (( failed == 0 )) || { for f in "$box"/out* "$box"/logs/*(N); do print -r -- "--- ${f:t}"; cat "$f"; done; exit 1; }
  exit 0
}

if [[ $part == drive ]]; then
q1_reset
print -r -- 0 >"$box/q1-ready"
: >"$box/fail-first"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" Q1M_DEPOT_DIR="$box/q1-depot" q1_drive watch >"$box/out1" 2>&1 || code=$?
ok "watch: depot 2310/2311 watcher validates PACK headers, blocks temp/bad files, auto-imports, and activates window" test "$code" = 0
ok "watch: waits for 1.0s of stability" grep -Fqx "ok    depot stable for 1.0s before import" "$box/out1"
ok "watch: retries failed import after depot changes" test "$(grep -cx 'use depot' "$box/q1-calls")" = 2

q1_reset
print -r -- 0 >"$box/q1-ready"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" FIRSTSTART_FOLDER="$box/empty" q1_drive folder >"$box/out2a" 2>&1 || code=$?
ok "folder: invalid folder refused without calling use" eval '[[ "$code" != 0 ]] && ! grep -q "^use " "$box/q1-calls" && [[ ! -e "$box/handed" ]]'

q1_reset
print -r -- 0 >"$box/q1-ready"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" FIRSTSTART_FOLDER="$box/good" q1_drive folder >"$box/out2b" 2>&1 || code=$?
ok "folder: valid folder checked, imported, and handed over" test "$code" = 0
ok "folder: APPLAUNCHER_PLAY=1 set" grep -qx "APPLAUNCHER_PLAY=1" "$box/handed"

rm -f "$box/handed"; : >"$box/q1-calls"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" FIRSTSTART_BACK=1 FIRSTSTART_FOLDER="$box/empty" q1_drive folder >"$box/out2e" 2>&1 || code=$?
ok "folder: Back after picking another folder plays the installed files without importing" eval '[[ "$code" == 0 && -e "$box/handed" ]] && ! grep -q "^use " "$box/q1-calls"'

rm -f "$box/handed"; touch "$box/use-fails"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" FIRSTSTART_FOLDER="$box/good" q1_drive folder >"$box/out2f" 2>&1 || code=$?
rm "$box/use-fails"
ok "folder: a failed import says why and does not start the installed copy" eval '[[ "$code" == 3 && ! -e "$box/handed" ]] && grep -q "not handed over: The disk is full" "$box/out2f"'

q1_reset
print -r -- 0 >"$box/q1-ready"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" q1_drive free >"$box/out2c" 2>&1 || code=$?
ok "free: nQuake shareware calls use free and hands over" eval '[[ "$code" == 0 ]] && grep -qx "use free" "$box/q1-calls" && grep -qx "APPLAUNCHER_PLAY=1" "$box/handed"'

q1_reset
mkdir -p "$box/q1-logs"
print -r -- "prev-log" >"$box/q1-logs/q1-metal.log"
print -r -- "prev-flip" >"$box/q1-logs/flip-trace.log"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" QOM_LOGS="$box/q1-logs" FIRSTSTART_METAL_HUD=1 FIRSTSTART_FPS=231 FIRSTSTART_DEBUG_LOGGING=1 q1_drive launch-options >"$box/out3" 2>&1 || code=$?
ok "launch-options (HUD=1, FPS=231, Debug=1): handed over" test "$code" = 0
ok "launch-options: APPLAUNCHER_PLAY=1" grep -qx "APPLAUNCHER_PLAY=1" "$box/handed"
ok "launch-options: MTL_HUD_ENABLED=1" grep -qx "MTL_HUD_ENABLED=1" "$box/handed"
ok "launch-options: Q1M_FPS=231 and Q1M_FPS_IN_ARGS=1" eval 'grep -qx "Q1M_FPS=231" "$box/handed" && grep -qx "Q1M_FPS_IN_ARGS=1" "$box/handed"'
ok "launch-options: Q1M_LAUNCH_ARGS passes cl_maxfps 231 and -condebug" grep -qx "Q1M_LAUNCH_ARGS=+cl_maxfps 231 -condebug" "$box/handed"
ok "launch-options: debug sets Q1M_STATS=1000 and Q1M_FLIP_TRACE" eval 'grep -qx "Q1M_STATS=1000" "$box/handed" && grep -qx "Q1M_FLIP_TRACE=$box/q1-logs/flip-trace.log" "$box/handed"'
ok "launch-options: debug rotated q1-metal.log and flip-trace.log" eval '[[ "$(cat "$box/q1-logs/q1-metal.log.1")" == "prev-log" && "$(cat "$box/q1-logs/flip-trace.log.1")" == "prev-flip" ]]'
ok "launch-options: prefs persisted and import-config never called" eval 'grep -q "^prefs set " "$box/q1-calls" && ! grep -q "^import-config" "$box/q1-calls"'

rm -f "$box/handed"; : >"$box/q1-calls"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" MTL_HUD_ENABLED=1 Q1M_DEBUG=1 Q1M_STATS=500 Q1M_FLIP_TRACE="/tmp/stale.log" FIRSTSTART_METAL_HUD=0 FIRSTSTART_FPS=0 FIRSTSTART_DEBUG_LOGGING=0 q1_drive launch-options >"$box/out4" 2>&1 || code=$?
ok "launch-options (HUD=0, FPS=0, Debug=0): handed over" test "$code" = 0
ok "launch-options: HUD and debug env unset, Q1M_LAUNCH_ARGS=+cl_maxfps 0 (no -condebug)" eval '
  grep -qx "MTL_HUD_ENABLED=<unset>" "$box/handed" &&
  grep -qx "Q1M_FPS=0" "$box/handed" &&
  grep -qx "Q1M_LAUNCH_ARGS=+cl_maxfps 0" "$box/handed" &&
  grep -qx "Q1M_DEBUG=<unset>" "$box/handed" &&
  grep -qx "Q1M_STATS=<unset>" "$box/handed" &&
  grep -qx "Q1M_FLIP_TRACE=<unset>" "$box/handed"'

q1_reset
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" q1_drive config-import >"$box/out5" 2>&1 || code=$?
ok "config-import: explicit import, Pro Defaults, and Open Folder succeed" test "$code" = 0
ok "config-import: import-config and pro-defaults each called once" eval '
  [[ "$(grep -c "^import-config $box/q1-old-cfg/ezquake/configs$" "$box/q1-calls")" == 1 &&
     "$(grep -c "^pro-defaults$" "$box/q1-calls")" == 1 ]]'

q1_reset
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" q1_drive collect-logs >"$box/out6" 2>&1 || code=$?
ok "collect-logs: succeeds and passes Q1M_SCREEN_LIMIT" eval '[[ "$code" == 0 && "$(cat "$box/q1-screen-limit")" == "120 8.3 16.7" ]]'

q1_reset
print -r -- 1 >"$box/q1-ready"
print -r -- 1 >"$box/q1-hud"
print -r -- 231 >"$box/q1-fps"
print -r -- 1 >"$box/q1-skip"
print -r -- 1 >"$box/q1-dbg"

code=0; env -u QOM_GAME_DIR -u Q1M_DIR -u Q1M_WORK FIRSTSTART_GAME=quake-metal FIRSTSTART_SCRIPT="$box/q1-script" QUAKE_KIT_RESOURCES="$here/.build/Resources" "$bin" --test-handover >"$box/out7a" 2>&1 || code=$?
ok "--test-handover: PACK validation, launchArguments, and fast-path decision self-tests pass" test "$code" = 0

code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" FIRSTSTART_SKIP_EXEC=1 FIRSTSTART_OPTION_HELD=1 q1_drive skip-launcher >"$box/out7b" 2>&1 || code=$?
ok "skip-launcher: Option held prevents fast-path exec" eval '[[ "$code" == 0 && ! -e "$box/handed" ]]'

code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" FIRSTSTART_SKIP_EXEC=1 FIRSTSTART_UPDATE_PENDING=1 q1_drive skip-launcher >"$box/out7c" 2>&1 || code=$?
ok "skip-launcher: pending update prevents fast-path exec" eval '[[ "$code" == 0 && ! -e "$box/handed" ]]'

mkdir -p "$box/q1-work"
: >"$box/q1-calls"
code=0; QOM_GAME_DIR="$box/q1-work" APPLAUNCHER_EXECUTABLE="$box/launcher" FIRSTSTART_GAME=quake-metal FIRSTSTART_SCRIPT="$box/q1-script" QUAKE_KIT_RESOURCES="$here/.build/Resources" FIRSTSTART_SKIP_EXEC=1 FIRSTSTART_EXPECT_NO_EXEC=1 "$bin" --drive skip-launcher >"$box/out7d" 2>&1 || code=$?
ok "skip-launcher: missing prefs.conf in QOM_GAME_DIR short-circuits without spawning script" eval '[[ "$code" == 0 && ! -s "$box/q1-calls" ]]'

print -r -- game=rerelease/id1 >"$box/q1-work/prefs.conf"
code=0; QOM_GAME_DIR="$box/q1-work" APPLAUNCHER_EXECUTABLE="$box/launcher" FIRSTSTART_GAME=quake-metal FIRSTSTART_SCRIPT="$box/q1-script" QUAKE_KIT_RESOURCES="$here/.build/Resources" FIRSTSTART_SKIP_EXEC=1 FIRSTSTART_EXPECT_NO_EXEC=1 "$bin" --drive skip-launcher >"$box/out7f" 2>&1 || code=$?
ok "skip-launcher: prefs.conf with only a saved campaign neither hands over nor spawns the script" eval '[[ "$code" == 0 && ! -e "$box/handed" && ! -s "$box/q1-calls" ]]'

mkdir -p "$box/q1-logs"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" QOM_LOGS="$box/q1-logs" FIRSTSTART_SKIP_EXEC=1 q1_drive skip-launcher >"$box/out7e" 2>&1 || code=$?
ok "skip-launcher: ready + skip=1 hands over immediately with saved 231 fps, HUD, and debug (-condebug + Q1M_STATS=1000 + Q1M_FLIP_TRACE)" eval '
  [[ "$code" == 0 ]] &&
  grep -qx "APPLAUNCHER_PLAY=1" "$box/handed" &&
  grep -qx "MTL_HUD_ENABLED=1" "$box/handed" &&
  grep -qx "Q1M_FPS=231" "$box/handed" &&
  grep -qx "Q1M_LAUNCH_ARGS=+cl_maxfps 231 -condebug" "$box/handed" &&
  grep -qx "Q1M_STATS=1000" "$box/handed" &&
  grep -qx "Q1M_FLIP_TRACE=$box/q1-logs/flip-trace.log" "$box/handed"'
done_part
fi

app="${box:A}/Quake Native.app"
player="$box/player data"
clean=(env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$box/home" TMPDIR="${TMPDIR:-/tmp}" APPLAUNCHER_NO_ALERT=1
  QL_WORK="$box/work" QL_DOWNLOADS="$box/downloads" QOM_GAME_DIR="$player" QOM_LOGS="$box/logs")
mkdir -p "$box/home" "$player/sp/data" "$player/game/id1"

if [[ $part == import ]]; then
python3 -B - "$box" <<'FIXTURE'
import io, os, struct, sys, zipfile
from pathlib import Path

box = Path(sys.argv[1])

def pak(path, *names):
    body = table = b""
    for name in names:
        size = 256 if name == "gfx/pop.lmp" else 64
        table += name.encode().ljust(56, b"\0") + struct.pack("<ii", 12 + len(body), size)
        body += b"x" * size
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(b"PACK" + struct.pack("<ii", 12 + len(body), len(table)) + body + table)

def rerelease(root):
    pak(root / "id1/pak0.pak", "maps/start.bsp", "progs.dat", "gfx.wad", "gfx/pop.lmp", "maps/e2m1.bsp")
    out = io.BytesIO()
    with zipfile.ZipFile(out, "w") as archive:
        archive.writestr("localization/loc_english.txt", "a = b\n")
    (root / "QuakeEX.kpf").write_bytes(out.getvalue())

depot = box / "steam depot/depot_2311"
pak(depot / "id1/pak0.pak", "maps/start.bsp", "progs.dat", "gfx.wad")
pak(depot / "id1/pak1.pak", "gfx/pop.lmp", "maps/e2m1.bsp")
rerelease(depot / "rerelease")
copy = box / "My Games/Quake/rerelease"
rerelease(copy)
pak(copy / "mg1/pak0.pak", "maps/mge1m1.bsp")
pak(box / "My Mod 1.8/pak0.pak", "maps/mine.bsp")
for root in (depot, box / "My Games", box / "My Mod 1.8"):
    for entry in (root, *root.rglob("*")):
        os.utime(entry, (1767225600, 1767225600))
FIXTURE
cat >"$box/held-script" <<HELD
#!/bin/zsh
if [[ "\${1:-}:\${2:-}" == sp:import && -e "$box/hold" ]]; then
  trap 'exit 143' TERM
  : >"$box/hold.held"
  while true; do sleep 0.1; done
fi
exec zsh "$here/../scripts/q1-metal.zsh" "\$@"
HELD
: >"$box/hold"
code=0
"${clean[@]}" QOM_GAME_DIR="$box/import data" Q1M_DEPOT_DIR="$box/steam depot/depot_2311" APPLAUNCHER_EXECUTABLE="$box/launcher" \
  FIRSTSTART_GAME=quake-metal FIRSTSTART_SCRIPT="$box/held-script" QUAKE_KIT_RESOURCES="$here/.build/Resources" \
  FIRSTSTART_HOLD="$box/hold" FIRSTSTART_MOD="$box/My Mod 1.8" FIRSTSTART_FOLDER="$box/My Games/Quake" \
  perl -e 'alarm shift; exec { $ARGV[0] } @ARGV' 180 "$bin" --drive single-import >"$box/out8" 2>&1 || code=$?
ok "single-import: cancel, retry, late expansion, mod and folder imports with the real script" test "$code" = 0
done_part
fi

"${clean[@]}" Q1M_BUNDLE=shared Q1M_FIRSTSTART="$here/.build" Q1M_APP="$app" zsh "$here/../scripts/q1-metal.zsh" bundle-conf >"$box/out-bundle" 2>&1 ||
  { cat "$box/out-bundle"; exit 1; }
cp -R "$here/.build/Frameworks" "$app/Contents/Frameworks"
print -r -- free >"$player/source"
pak "$player/game/id1/pak0.pak" maps/start.bsp

campaigns=(rerelease/{id1,hipnotic,rogue,dopa,mg1,mg3} classic/{id1,hipnotic,rogue})
picks=($campaigns "rerelease/my mod")
print -rl -- sp_schema=1 "sp_installed=${(j:,:)campaigns}" "sp_rerelease_mods=my mod:local" >"$box/sp-status"

for engine in MacOS/ezquake MacOS/ironwail Helpers/q1-sp; do
  cat >"$app/Contents/$engine" <<ENGINE
#!/bin/zsh
[[ "\${0:t}:\${1:-}" != q1-sp:status ]] || { cat "$box/sp-status"; exit; }
{
  print -r -- "engine=\${0:t}"
  for name in HOME MTL_HUD_ENABLED Q1M_SP_FLAVOR Q1M_SP_GAME Q1M_FPS Q1M_FPS_IN_ARGS Q1M_LAUNCH_ARGS Q1M_VIDEO Q1M_PRESENT Q1M_STATS Q1M_FLIP_TRACE Q1M_DEBUG APPLAUNCHER_PLAY APPLAUNCHER_PROFILE; do
    print -r -- "\$name=\${(P)name-<unset>}"
  done
  sed -n 's/^game=/saved=/p' "$player/prefs.conf"
  for argument in "\$@"; do print -r -- "argument=\$argument"; done
} >>"$box/started"
[[ "\${0:t}" != q1-sp ]] || exec "\$5" "\${@[6,-1]}"
ENGINE
  chmod +x "$app/Contents/$engine"
done

saved() { print -rl -- "game=$1" "skip_launcher=$2" metal_hud="$3" fps=231 debug_logging=1 >"$player/prefs.conf"; }
typeset -F SECONDS
app_env=("${clean[@]}" MTL_HUD_ENABLED=1 Q1M_FPS=60 Q1M_FPS_IN_ARGS=0 Q1M_LAUNCH_ARGS="+map stale"
  Q1M_VIDEO="+set vid_width 640" Q1M_STATS=1 Q1M_FLIP_TRACE=/stale Q1M_DEBUG=1 Q1M_SP_FLAVOR=remaster Q1M_SP_GAME=stale)
limited=(perl -e 'alarm shift; exec { $ARGV[0] } @ARGV' 60)
open_app() {
  local binary=$1 pick=$2
  rm -f "$box/started"
  code=0
  "${app_env[@]}" FIRSTSTART_PICK="$pick" "${limited[@]}" "$app/Contents/MacOS/$binary" "${extra[@]}" >"$box/out-app" 2>&1 || code=$?
}
open_window() {
  local pid
  local -F began=$SECONDS
  rm -f "$box/started" "$box/ready"
  "${app_env[@]}" FIRSTSTART_PICK= FIRSTSTART_READY="$box/ready" "${limited[@]}" "$app/Contents/MacOS/launch" >"$box/out-app" 2>&1 &
  pid=$!
  while [[ ! -e "$box/ready" ]] && (( SECONDS - began < 8 )) && kill -0 $pid 2>/dev/null; do sleep 0.1; done
  if [[ -e "$box/ready" ]]; then
    printf 'app: the window loaded after %.1f s\n' $(( SECONDS - began ))
    sleep 2
  else
    printf 'app: no loaded window, watched the process for %.1f s\n' $(( SECONDS - began ))
  fi
  kill -TERM $pid 2>/dev/null || true
  code=0
  wait $pid || code=$?
}
stayed_open() { [[ "$code" == 143 && -e "$box/ready" ]]; }
sp_env() {
  print -rl -- "HOME=$player/sp/home" "MTL_HUD_ENABLED=$2" "Q1M_SP_FLAVOR=${1%%/*}" "Q1M_SP_GAME=${1#*/}" \
    Q1M_{FPS,FPS_IN_ARGS,LAUNCH_ARGS,VIDEO,PRESENT,STATS,FLIP_TRACE,DEBUG}"=<unset>" APPLAUNCHER_{PLAY,PROFILE}"=<unset>" "saved=$1"
}
sp_wanted() {
  local pick=$1 hud=$2; shift 2
  print -r -- engine=q1-sp
  sp_env "$pick" "$hud"
  print -rl -- argument={run,"$player/sp","${pick%%/*}","${pick#*/}","$app/Contents/MacOS/ironwail",-fullscreen}
  for argument in "$@"; do print -r -- "argument=$argument"; done
  print -r -- engine=ironwail
  sp_env "$pick" "$hud"
  print -r -- argument=-fullscreen
  for argument in "$@"; do print -r -- "argument=$argument"; done
}
qw_wanted() {
  print -rl -- engine=ezquake "HOME=$player/home" MTL_HUD_ENABLED=1 Q1M_SP_{FLAVOR,GAME}"=<unset>" Q1M_FPS=231 Q1M_FPS_IN_ARGS=1 \
    "Q1M_LAUNCH_ARGS=+cl_maxfps 231 -condebug" "Q1M_VIDEO=+set vid_width 640" Q1M_PRESENT=async Q1M_STATS=1000 \
    "Q1M_FLIP_TRACE=$box/logs/flip-trace.log" "Q1M_DEBUG=<unset>" APPLAUNCHER_{PLAY,PROFILE}"=<unset>" saved=qw \
    argument={-basedir,"$player/game",+set,vid_width,640,+cl_maxfps,231,-condebug,+set,vid_hwgammacontrol,0}
  for argument in "$@"; do print -r -- "argument=$argument"; done
}
started_is() {
  local what=$1 wanted=$2 got
  got=$(cat "$box/started" 2>/dev/null || true)
  if [[ "$got" == "$wanted" ]]; then
    pass=$((pass + 1))
  else
    failed=$((failed + 1))
    print -r -- "FAIL: $what (exit $code)"
    diff <(print -r -- "$wanted") <(print -r -- "$got") || true
    cat "$box/out-app"
  fi
}

case $part in
  skip-rerelease|skip-classic)
    extra=()
    for pick in ${(M)picks:#${part#skip-}/*}; do
      saved "$pick" 1 1
      open_app launch ""
      started_is "app: skip-launcher starts $pick through the sp profile" "$(sp_wanted "$pick" 1)"
    done ;;
  play-rerelease|play-classic)
    extra=(--drive single)
    for pick in ${(M)picks:#${part#play-}/*}; do
      saved qw 0 0
      open_app launch "$pick"
      started_is "app: Play saves and starts $pick with nothing from QuakeWorld" "$(sp_wanted "$pick" 1 $extra)"
    done ;;
  other-picks)
    extra=()
    saved qw 1 1
    open_app launch ""
    started_is "app: skip-launcher starts QuakeWorld through the qw profile" "$(qw_wanted +menu_main)"
    saved "rerelease/my mod" 0 1
    extra=(--drive single)
    open_app launch classic/id1
    started_is "app: a new choice wins over the saved mod" "$(sp_wanted classic/id1 "<unset>" $extra)"
    extra=(--drive play)
    saved qw 0 1
    open_app launch ""
    started_is "app: Play starts QuakeWorld with its own settings" "$(qw_wanted $extra)"
    extra=(--drive single)
    saved qw 0 0
    open_app FirstStart rerelease/mg3
    started_is "app: a window opened by itself starts nothing" ""
    ok "app: a window opened by itself says why" eval '[[ "$code" == 3 ]] && grep -q "opened by itself" "$box/out-app"' ;;
  repeat-launch)
    extra=(--drive single)
    saved qw 0 0
    open_app launch rerelease/id1
    started_is "app: the game before a repeat launch starts and exits" "$(sp_wanted rerelease/id1 1 $extra)"
    extra=()
    print -r -- game=rerelease/id1 >"$player/prefs.conf"
    for launch in first second; do
      open_window
      started_is "app: $launch launch after a game with only a saved campaign starts nothing" ""
      ok "app: $launch launch after a game with only a saved campaign stays on the window" stayed_open
    done ;;
  missing-*)
    print -rl -- sp_schema=1 sp_installed=rerelease/id1 sp_rerelease_mods= >"$box/sp-status"
    pick=rerelease/mg1 says="not imported yet"
    [[ $part != missing-mod ]] || pick="rerelease/my mod" says="no longer in Quake"
    extra=(--drive single)
    saved qw 0 0
    open_app launch "$pick"
    started_is "app: Play does not start a missing $pick" ""
    ok "app: a missing $pick offers recovery" eval '[[ "$code" == 4 ]] && grep -q "$says" "$box/logs/q1-metal.log"'
    extra=()
    saved "$pick" 1 1
    open_window
    started_is "app: skip-launcher with a missing $pick starts nothing" ""
    ok "app: skip-launcher with a missing $pick stays on the window" stayed_open ;;
esac

done_part
