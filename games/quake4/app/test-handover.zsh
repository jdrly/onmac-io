#!/bin/zsh
set -euo pipefail
here="${0:A:h}"
bin="$here/.build/FirstStart"
[[ -x "$bin" ]] || { print -u2 "no FirstStart: run build.zsh first"; exit 1; }
box=$(mktemp -d /tmp/firststart-handover.XXXXXX)
trap 'rm -rf "$box"' EXIT

cat >"$box/launcher" <<LAUNCHER
#!/bin/sh
{
  echo "APPLAUNCHER_PLAY=\$APPLAUNCHER_PLAY"
  echo "MTL_HUD_ENABLED=\${MTL_HUD_ENABLED-<unset>}"
  echo "QLN_LAUNCH_ARGS=\${QLN_LAUNCH_ARGS-<unset>}"
  echo "Q4M_LAUNCH_ARGS=\${Q4M_LAUNCH_ARGS-<unset>}"
  echo "Q4M_DEBUG=\${Q4M_DEBUG-<unset>}"
  echo "Q4M_STATS=\${Q4M_STATS-<unset>}"
  echo "Q4M_FLIP_TRACE=\${Q4M_FLIP_TRACE-<unset>}"
  echo "count=\$#"
  for a in "\$@"; do echo "argument=\$a"; done
} >"$box/handed"
LAUNCHER
chmod +x "$box/launcher"

pass=0 failed=0
ok() { local what=$1; shift; if "$@" >/dev/null 2>&1; then pass=$((pass + 1)); else failed=$((failed + 1)); print -r -- "FAIL: $what"; fi; }
export FIRSTSTART_STABILITY_SECS=0.4 FIRSTSTART_POLL_SECS=0.1
export QUAKE_KIT_RESOURCES="$here/.build/Resources"

cat >"$box/q4m-script" <<Q4MSCRIPT
#!/bin/zsh
print -r -- "\$*" >>"$box/q4m-calls"
case "\${1:-}" in
  source)
    ready=\$(cat "$box/q4m-ready" 2>/dev/null || print 1)
    hud=\$(cat "$box/q4m-hud" 2>/dev/null || print 0)
    fps=\$(cat "$box/q4m-fps" 2>/dev/null || print 240)
    skip=\$(cat "$box/q4m-skip" 2>/dev/null || print 0)
    dbg=\$(cat "$box/q4m-dbg" 2>/dev/null || print 0)
    imported=\$(cat "$box/q4m-imported-cfg" 2>/dev/null || true)
    starter=\$(cat "$box/q4m-starter-cfg" 2>/dev/null || print 0)
    print -r -- "ready=\$ready"
    print -r -- "source=\$([[ "\$ready" == 1 ]] && print depot || true)"
    print -r -- "data=\$([[ "\$ready" == 1 ]] && print "$box/q4m-depot" || true)"
    print -r -- "in_use_path=\$([[ "\$ready" == 1 ]] && print "$box/q4m-depot" || true)"
    print -r -- "in_use_label=\$([[ "\$ready" == 1 ]] && print 'Steam (macOS)' || true)"
    print -r -- "depot=\$([[ "\$ready" == 1 ]] && print found || print absent)"
    print -r -- "depot_dir=$box/q4m-depot"
    print -r -- "depot_copied=\$ready"
    print -r -- "data_lang_pak=1"
    print -r -- "steam=absent"
    print -r -- "folder_state=none"
    print -r -- "home_config_present=\$([[ -n "\$imported" || "\$starter" == 1 ]] && print yes || print no)"
    print -r -- "home_config_dir=$box/q4m-home/baseoq4"
    print -r -- "detected_config_dir=$box/q4m-old-cfg/q4base"
    print -r -- "detected_config_label=CrossOver (Steam)"
    print -r -- "detected_config_count=2"
    print -r -- "imported_config_from=\$imported"
    print -r -- "starter_config_applied=\$starter"
    print -r -- "map_pack_installed=\$([[ -f "$box/q4m-map-pack" ]] && print 7 || print 0)"
    print -r -- "map_pack_total=7"
    print -r -- "pref_metal_hud=\$hud"
    print -r -- "pref_fps=\$fps"
    print -r -- "pref_skip_launcher=\$skip"
    print -r -- "pref_debug_logging=\$dbg"
    print -r -- "busy=" ;;
  use)
    if [[ -f "$box/fail-once" ]]; then
      rm "$box/fail-once"
      print -r -- "[q4-metal] Import failed"
      exit 1
    fi
    print -r -- 1 >"$box/q4m-ready"
    print -r -- "[q4-metal] Quake 4 Native plays with \$2" ;;
  prefs)
    shift
    case "\${1:-}" in
      get)
        case "\${2:-}" in
          metal_hud) cat "$box/q4m-hud" 2>/dev/null || print 0 ;;
          fps) cat "$box/q4m-fps" 2>/dev/null || print 240 ;;
          skip_launcher) cat "$box/q4m-skip" 2>/dev/null || print 0 ;;
          debug_logging) cat "$box/q4m-dbg" 2>/dev/null || print 0 ;;
          *) exit 1 ;;
        esac ;;
      set)
        shift
        for kv in "\$@"; do
          case "\${kv%%=*}" in
            metal_hud) print -r -- "\${kv#*=}" >"$box/q4m-hud" ;;
            fps) print -r -- "\${kv#*=}" >"$box/q4m-fps" ;;
            skip_launcher) print -r -- "\${kv#*=}" >"$box/q4m-skip" ;;
            debug_logging) print -r -- "\${kv#*=}" >"$box/q4m-dbg" ;;
            *) exit 1 ;;
          esac
        done ;;
      *) exit 1 ;;
    esac ;;
  apply-defaults)
    if [[ -f "$box/q4m-starter-fails" ]]; then
      print -r -- "[q4-metal] Quake 4 is running. Close the game before changing its config."
      exit 1
    fi
    rm -f "$box/q4m-imported-cfg"
    print -r -- 1 >"$box/q4m-starter-cfg"
    print -r -- 240 >"$box/q4m-fps"
    print -r -- "[q4-metal] Applied Starter Config to $box/q4m-home/baseoq4/openQ4Config.cfg" ;;
  import-config)
    src=\${2:-$box/q4m-old-cfg/q4base}
    rm -f "$box/q4m-starter-cfg"
    print -r -- "\$src" >"$box/q4m-imported-cfg"
    print -r -- "[q4-metal] imported 2 config file(s) from \$src" ;;
  install-map-pack)
    if [[ -f "$box/q4m-maps-fail" ]]; then
      print -r -- "[q4-metal] map_q4aero.pk4 does not match its expected checksum. No maps were changed."
      exit 1
    fi
    : >"$box/q4m-map-pack"
    print -r -- "[q4-metal] installed 7 Competitive 1v1 Map Pack map(s)" ;;
  import-maps)
    if [[ -f "$box/q4m-maps-fail" ]]; then
      print -r -- "[q4-metal] Quake 4 is running. Close the game before adding maps."
      exit 1
    fi
    print -r -- "[q4-metal] imported 1 map file(s)" ;;
  collect-logs)
    print -r -- "\${Q4M_SCREEN_LIMIT:-}" >"$box/q4m-screen-limit"
    print -r -- "zip" >"$box/q4m-collected.zip"
    print -r -- "$box/q4m-collected.zip" ;;
esac
Q4MSCRIPT
chmod +x "$box/q4m-script"
q4m_reset() {
  rm -f "$box/handed" "$box/q4m-ready" "$box/q4m-hud" "$box/q4m-fps" "$box/q4m-skip" "$box/q4m-dbg" "$box/q4m-imported-cfg" "$box/q4m-starter-cfg" "$box/q4m-starter-fails" "$box/q4m-screen-limit" "$box/q4m-collected.zip" "$box/q4m-map-pack" "$box/q4m-maps-fail"
  rm -rf "$box/q4m-logs" "$box/q4m-depot"
  : >"$box/q4m-calls"
}
q4m_drive() {
  env -u Q4M_WORK FIRSTSTART_SCRIPT="$box/q4m-script" "$bin" --drive "$@"
}

q4m_reset
print -r -- 0 >"$box/q4m-ready"
code=0; Q4M_STEAM_DEPOT="$box/q4m-depot" q4m_drive watch >"$box/out17" 2>&1 || code=$?
ok "q4-native watch: depot auto-import, manual import, and activateWindow checks pass (exit 0)" test "$code" = 0

q4m_reset
print -r -- 0 >"$box/q4m-ready"
touch "$box/fail-once"
code=0; FIRSTSTART_RETRY=1 Q4M_STEAM_DEPOT="$box/q4m-depot" q4m_drive watch >"$box/out-retry" 2>&1 || code=$?
ok "q4-native watch: retry tracks changed files after a failed import" test "$code" = 0
ok "one failure, one explicit retry and one core-only import" test "$(grep -c '^use depot' "$box/q4m-calls")" = 3

q4m_reset
mkdir -p "$box/q4m-logs"
print -r -- "prev-q4-log" >"$box/q4m-logs/q4-metal.log"
print -r -- "prev-q4-flip" >"$box/q4m-logs/q4-flip-trace.log"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" QOM_LOGS="$box/q4m-logs" FIRSTSTART_METAL_HUD=1 FIRSTSTART_FPS=240 FIRSTSTART_DEBUG_LOGGING=1 q4m_drive launch-options >"$box/out18" 2>&1 || code=$?
ok "q4-native launch-options (HUD=1, FPS=240, Debug=1): handed over (exit 0)" test "$code" = 0
ok "q4-native launch-options: APPLAUNCHER_PLAY=1" grep -qx "APPLAUNCHER_PLAY=1" "$box/handed"
ok "q4-native launch-options: MTL_HUD_ENABLED=1 passed" grep -qx "MTL_HUD_ENABLED=1" "$box/handed"
ok "q4-native launch-options: Q4M_LAUNCH_ARGS=+set com_maxfps 240 passed" grep -qx "Q4M_LAUNCH_ARGS=+set com_maxfps 240" "$box/handed"
ok "q4-native launch-options: Q4M_DEBUG=1, Q4M_STATS=1000, Q4M_FLIP_TRACE passed" eval 'grep -qx "Q4M_DEBUG=1" "$box/handed" && grep -qx "Q4M_STATS=1000" "$box/handed" && grep -qx "Q4M_FLIP_TRACE=$box/q4m-logs/q4-flip-trace.log" "$box/handed"'
ok "q4-native launch-options: debug launch rotated q4-metal.log and q4-flip-trace.log" eval '[[ "$(cat "$box/q4m-logs/q4-metal.log.1")" == "prev-q4-log" && "$(cat "$box/q4m-logs/q4-flip-trace.log.1")" == "prev-q4-flip" ]]'

rm -f "$box/handed"; : >"$box/q4m-calls"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" MTL_HUD_ENABLED=1 Q4M_LAUNCH_ARGS="stale" Q4M_DEBUG=1 Q4M_STATS=500 Q4M_FLIP_TRACE="/tmp/stale.log" FIRSTSTART_METAL_HUD=0 FIRSTSTART_FPS=config FIRSTSTART_DEBUG_LOGGING=0 q4m_drive launch-options >"$box/out19" 2>&1 || code=$?
ok "q4-native launch-options (HUD=0, FPS=config, Debug=0): handed over (exit 0)" test "$code" = 0
ok "q4-native launch-options: MTL_HUD_ENABLED, Q4M_LAUNCH_ARGS, Q4M_DEBUG, Q4M_STATS, Q4M_FLIP_TRACE unset" eval 'grep -qx "MTL_HUD_ENABLED=<unset>" "$box/handed" && grep -qx "Q4M_LAUNCH_ARGS=<unset>" "$box/handed" && grep -qx "Q4M_DEBUG=<unset>" "$box/handed" && grep -qx "Q4M_STATS=<unset>" "$box/handed" && grep -qx "Q4M_FLIP_TRACE=<unset>" "$box/handed"'

q4m_reset
print -r -- 125 >"$box/q4m-fps"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" q4m_drive config-import >"$box/out22" 2>&1 || code=$?
ok "q4-native config-import: explicit import and Starter Config succeed (exit 0)" test "$code" = 0
ok "q4-native config-import: import-config called once with detected dir" eval '[[ "$(grep -c "^import-config $box/q4m-old-cfg/q4base$" "$box/q4m-calls")" == 1 ]]'
ok "q4-native config-import: Starter Config applied once" eval '[[ "$(grep -cx apply-defaults "$box/q4m-calls")" == 1 ]]'

q4m_reset
: >"$box/q4m-starter-fails"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" FIRSTSTART_STARTER_FAIL=1 q4m_drive config-import >"$box/out22c" 2>&1 || code=$?
ok "q4-native starter-fail: failed apply-defaults surfaces error and releases controls (exit 0)" test "$code" = 0
ok "q4-native starter-fail: apply-defaults called once" eval '[[ "$(grep -cx apply-defaults "$box/q4m-calls")" == 1 ]]'

q4m_reset
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" FIRSTSTART_CONFIG_PATH="$box/q4m-explicit/q4max.cfg" q4m_drive config-import >"$box/out22b" 2>&1 || code=$?
ok "q4-native config-import: explicit FIRSTSTART_CONFIG_PATH succeeds (exit 0)" test "$code" = 0
ok "q4-native config-import: import-config called once with explicit file path" eval '[[ "$(grep -c "^import-config $box/q4m-explicit/q4max.cfg$" "$box/q4m-calls")" == 1 ]]'

q4m_reset
code=0; FIRSTSTART_MAPS_PATH="$box/my maps/map_one.pk4" q4m_drive maps >"$box/out-maps" 2>&1 || code=$?
ok "q4-native maps: pack install and custom import succeed (exit 0)" test "$code" = 0
ok "q4-native maps: each map command called once" eval '[[ "$(grep -cx install-map-pack "$box/q4m-calls")" == 1 && "$(grep -cx "import-maps $box/my maps/map_one.pk4" "$box/q4m-calls")" == 1 ]]'

q4m_reset
: >"$box/q4m-maps-fail"
code=0; FIRSTSTART_MAPS_FAIL=1 FIRSTSTART_MAPS_PATH="$box/map_one.pk4" q4m_drive maps >"$box/out-maps-fail" 2>&1 || code=$?
ok "q4-native maps: checksum and running-game failures are shown (exit 0)" test "$code" = 0

q4m_reset
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" q4m_drive collect-logs >"$box/out20" 2>&1 || code=$?
ok "q4-native collect-logs: drive succeeded (exit 0)" test "$code" = 0
ok "q4-native collect-logs: passed Q4M_SCREEN_LIMIT to script" eval '[[ "$(cat "$box/q4m-screen-limit")" == "120 8.3 16.7" ]]'

q4m_reset
print -r -- 1 >"$box/q4m-ready"
print -r -- 1 >"$box/q4m-hud"
print -r -- 240 >"$box/q4m-fps"
print -r -- 1 >"$box/q4m-skip"
print -r -- 1 >"$box/q4m-dbg"
mkdir -p "$box/q4m-logs"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" QOM_LOGS="$box/q4m-logs" FIRSTSTART_SKIP_EXEC=1 q4m_drive skip-launcher >"$box/out21" 2>&1 || code=$?
ok "q4-native skip-launcher: ready + skip=1 hands over immediately (exit 0)" test "$code" = 0
ok "q4-native skip-launcher: saved Q4M_DEBUG=1, Q4M_STATS=1000, Q4M_FLIP_TRACE, Q4M_LAUNCH_ARGS, MTL_HUD_ENABLED applied" eval 'grep -qx "APPLAUNCHER_PLAY=1" "$box/handed" && grep -qx "MTL_HUD_ENABLED=1" "$box/handed" && grep -qx "Q4M_LAUNCH_ARGS=+set com_maxfps 240" "$box/handed" && grep -qx "Q4M_DEBUG=1" "$box/handed" && grep -qx "Q4M_STATS=1000" "$box/handed" && grep -qx "Q4M_FLIP_TRACE=$box/q4m-logs/q4-flip-trace.log" "$box/handed"'

q4m_reset
code=0; env -u APPLAUNCHER_EXECUTABLE -u Q4M_WORK FIRSTSTART_SCRIPT="$box/q4m-script" "$bin" --drive play >"$box/out-alone" 2>&1 || code=$?
ok "q4-native play without a launcher: no handover, and the reason is said" eval '[[ "$code" == 3 ]] && grep -q "opened by itself" "$box/out-alone"'

code=0; APPLAUNCHER_EXECUTABLE="$box/no-such-launcher" q4m_drive play >"$box/out-no-launcher" 2>&1 || code=$?
ok "q4-native play with a missing launcher: no handover, and the reason names the error" eval '[[ "$code" == 3 ]] && grep -q "could not be started: No such file" "$box/out-no-launcher"'

print -r -- "$pass passed, $failed failed"
(( failed == 0 )) || { for f in "$box"/out*; do print -r -- "--- ${f:t}"; cat "$f"; done; [[ ! -f "$box/q4m-calls" ]] || { print -r -- "--- q4m-calls"; cat "$box/q4m-calls"; }; exit 1; }
