#!/bin/zsh
set -euo pipefail
here="${0:A:h}"
bin="$here/.build/FirstStart"
[[ -x "$bin" ]] || { print -u2 "no FirstStart: run app/games/q1native/build.zsh first"; exit 1; }
box=$(mktemp -d /tmp/q1native-handover.XXXXXX)
trap 'rm -rf "$box"' EXIT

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
  env -u QOM_GAME_DIR -u Q1M_DIR -u Q1M_WORK FIRSTSTART_GAME=quake-metal FIRSTSTART_SCRIPT="$box/q1-script" QUAKE_KIT_RESOURCES="$here/.build/Resources" "$bin" --drive "$@"
}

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

print -r -- "$pass passed, $failed failed"
(( failed == 0 )) || { for f in "$box"/out*; do print -r -- "--- ${f:t}"; cat "$f"; done; exit 1; }
