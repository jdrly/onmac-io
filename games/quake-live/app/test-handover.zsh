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
  echo "QLM_DEBUG=\${QLM_DEBUG-<unset>}"
  echo "QLM_STATS=\${QLM_STATS-<unset>}"
  echo "QLM_FLIP_TRACE=\${QLM_FLIP_TRACE-<unset>}"
  if [ -f "$box/slow-save" ]; then
    echo "saved=\$(cat "$box/qln-hud")/\$(cat "$box/qln-fps")"
  fi
  echo "count=\$#"
  for a in "\$@"; do echo "argument=\$a"; done
} >"$box/handed"
LAUNCHER
chmod +x "$box/launcher"

pass=0 failed=0
ok() { local what=$1; shift; if "$@" >/dev/null 2>&1; then pass=$((pass + 1)); else failed=$((failed + 1)); print -r -- "FAIL: $what"; fi; }
export QUAKE_KIT_RESOURCES="$here/.build/Resources"

cat >"$box/qln-script" <<QLNSCRIPT
#!/bin/zsh
print -r -- "\$*" >>"$box/qln-calls"
case "\${1:-}" in
  source)
    ready=\$(cat "$box/qln-ready" 2>/dev/null || print 1)
    src=\$(cat "$box/qln-source" 2>/dev/null || print depot)
    hud=\$(cat "$box/qln-hud" 2>/dev/null || print 0)
    fps=\$(cat "$box/qln-fps" 2>/dev/null || print config)
    skip=\$(cat "$box/qln-skip" 2>/dev/null || print 0)
    dbg=\$(cat "$box/qln-dbg" 2>/dev/null || print 0)
    imported=\$(cat "$box/qln-imported-cfg" 2>/dev/null || true)
    print -r -- "ready=\$ready"
    print -r -- "source=\$([[ "\$ready" == 1 ]] && print "\$src" || true)"
    if [[ "\$src" == folder ]]; then
      print -r -- "in_use_path=\$([[ "\$ready" == 1 ]] && print "$box/qln-folder-a" || true)"
      print -r -- "in_use_label=\$([[ "\$ready" == 1 ]] && print 'Existing Quake Live folder' || true)"
      print -r -- "depot=absent"
      print -r -- "depot_dir=$box/qln-depot"
      print -r -- "depot_copied=0"
      print -r -- "folder=$box/qln-folder-a"
      print -r -- "folder_state=\$([[ "\$ready" == 1 ]] && print ok || print none)"
      print -r -- "folder_message=\$([[ "\$ready" == 1 ]] && print 'pak00.pk3 and bin.pk3 found.' || true)"
    else
      print -r -- "in_use_path=\$([[ "\$ready" == 1 ]] && print "$box/qln-depot" || true)"
      print -r -- "in_use_label=\$([[ "\$ready" == 1 ]] && print 'Steam (macOS)' || true)"
      print -r -- "depot=\$([[ "\$ready" == 1 ]] && print found || print absent)"
      print -r -- "depot_dir=$box/qln-depot"
      print -r -- "depot_copied=\$ready"
      print -r -- "folder_state=none"
    fi
    print -r -- "data_binpk3=1"
    print -r -- "data_webpak=1"
    print -r -- "steam=absent"
    print -r -- "home_config_present=\$([[ -n "\$imported" ]] && print yes || print no)"
    print -r -- "home_config_dir=$box/qln-home/baseq3"
    print -r -- "detected_config_dir=$box/qln-old-cfg/baseq3"
    print -r -- "detected_config_label=CrossOver (Steam)"
    print -r -- "detected_config_count=3"
    [[ "\$imported" != starter ]] || imported=""
    print -r -- "imported_config_from=\$imported"
    print -r -- "pref_metal_hud=\$hud"
    print -r -- "pref_fps=\$fps"
    print -r -- "pref_skip_launcher=\$skip"
    print -r -- "pref_debug_logging=\$dbg"
    print -r -- "busy=" ;;
  prefs)
    shift
    case "\${1:-}" in
      get)
        case "\${2:-}" in
          metal_hud) cat "$box/qln-hud" 2>/dev/null || print 0 ;;
          fps) cat "$box/qln-fps" 2>/dev/null || print config ;;
          skip_launcher) cat "$box/qln-skip" 2>/dev/null || print 0 ;;
          debug_logging) cat "$box/qln-dbg" 2>/dev/null || print 0 ;;
          *) exit 1 ;;
        esac ;;
      set)
        [[ ! -f "$box/slow-save" ]] || sleep 0.3
        shift
        for kv in "\$@"; do
          case "\${kv%%=*}" in
            metal_hud) print -r -- "\${kv#*=}" >"$box/qln-hud" ;;
            fps) print -r -- "\${kv#*=}" >"$box/qln-fps" ;;
            skip_launcher) print -r -- "\${kv#*=}" >"$box/qln-skip" ;;
            debug_logging) print -r -- "\${kv#*=}" >"$box/qln-dbg" ;;
            *) exit 1 ;;
          esac
        done ;;
      *) exit 1 ;;
    esac ;;
  collect-logs)
    print -r -- "\${QLN_SCREEN_LIMIT:-}" >"$box/qln-screen-limit"
    print -r -- "zip" >"$box/collected.zip"
    print -r -- "$box/collected.zip" ;;
  check)
    print -r -- "folder=\$3"
    if [[ -f "\$3/baseq3/pak00.pk3" ]]; then
      print -r -- "folder_state=ok"
      print -r -- "folder_message=pak00.pk3 and bin.pk3 found."
      print -r -- "folder_binpk3=1"
    else
      print -r -- "folder_state=missing"
      print -r -- "folder_message=No pak00.pk3 in that folder."
      print -r -- "folder_binpk3=0"
    fi ;;
  use)
    print -r -- "[ql-native] The disk is full."
    exit 1 ;;
  apply-defaults)
    print starter >"$box/qln-imported-cfg" ;;
  import-config)
    src=\${2:-$box/qln-old-cfg/baseq3}
    print -r -- "\$src" >"$box/qln-imported-cfg"
    print -r -- "[ql-native] imported 3 config file(s) from \$src" ;;
esac
QLNSCRIPT
chmod +x "$box/qln-script"
qln_reset() {
  rm -f "$box/handed" "$box/qln-ready" "$box/qln-source" "$box/qln-hud" "$box/qln-fps" "$box/qln-skip" "$box/qln-dbg" "$box/qln-imported-cfg" "$box/qln-screen-limit" "$box/collected.zip"
  rm -rf "$box/qln-logs"
  : >"$box/qln-calls"
}
qln_drive() {
  env -u QLN_WORK FIRSTSTART_SCRIPT="$box/qln-script" "$bin" --drive "$@"
}

qln_reset
mkdir -p "$box/qln-folder-a/baseq3" "$box/qln-folder-b/baseq3" "$box/qln-folder-empty"
: >"$box/qln-folder-a/baseq3/pak00.pk3"
: >"$box/qln-folder-b/baseq3/pak00.pk3"
print -r -- folder >"$box/qln-source"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" FIRSTSTART_OTHER_FOLDER="$box/qln-folder-b" FIRSTSTART_INVALID_FOLDER="$box/qln-folder-empty" qln_drive cancel-source-change >"$box/out-cancel-source" 2>&1 || code=$?
ok "ql-native cancel-source-change: Back after picking another folder hands over without importing it" eval '
  [[ "$code" == 0 ]] && grep -qx "APPLAUNCHER_PLAY=1" "$box/handed" &&
  ! grep -q "^use " "$box/qln-calls"'

qln_reset
touch "$box/slow-save"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" qln_drive play-pending >"$box/out-pending" 2>&1 || code=$?
rm "$box/slow-save"
ok "ql-native Play waits for HUD and FPS to reach disk before handover" eval '
  [[ "$code" == 0 ]] && grep -qx "saved=1/125" "$box/handed" &&
  grep -qx "MTL_HUD_ENABLED=1" "$box/handed" &&
  grep -qx "QLN_LAUNCH_ARGS=+set com_maxfps 125" "$box/handed"'

qln_reset
mkdir -p "$box/qln-logs"
print -r -- "prev-log" >"$box/qln-logs/ql-native.log"
print -r -- "prev-flip" >"$box/qln-logs/flip-trace.log"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" QOM_LOGS="$box/qln-logs" FIRSTSTART_METAL_HUD=1 FIRSTSTART_FPS=250 FIRSTSTART_DEBUG_LOGGING=1 qln_drive launch-options >"$box/out13" 2>&1 || code=$?
ok "ql-native launch-options (HUD=1, FPS=250, Debug=1): handed over (exit 0)" test "$code" = 0
ok "ql-native launch-options: APPLAUNCHER_PLAY=1" grep -qx "APPLAUNCHER_PLAY=1" "$box/handed"
ok "ql-native launch-options: MTL_HUD_ENABLED=1 passed" grep -qx "MTL_HUD_ENABLED=1" "$box/handed"
ok "ql-native launch-options: QLN_LAUNCH_ARGS=+set com_maxfps 250 passed" grep -qx "QLN_LAUNCH_ARGS=+set com_maxfps 250" "$box/handed"
ok "ql-native launch-options: QLM_DEBUG=1 and QLM_STATS=1000 passed when debug logging enabled" eval 'grep -qx "QLM_DEBUG=1" "$box/handed" && grep -qx "QLM_STATS=1000" "$box/handed" && grep -qx "QLM_FLIP_TRACE=$box/qln-logs/flip-trace.log" "$box/handed"'
ok "ql-native launch-options: debug launch rotated ql-native.log and flip-trace.log" eval '[[ "$(cat "$box/qln-logs/ql-native.log.1")" == "prev-log" && "$(cat "$box/qln-logs/flip-trace.log.1")" == "prev-flip" ]]'
ok "ql-native launch-options: prefs set persisted" grep -q "^prefs set " "$box/qln-calls"
ok "ql-native launch-options: import-config never called on play" eval '! grep -q "^import-config" "$box/qln-calls"'

rm -f "$box/handed"; : >"$box/qln-calls"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" MTL_HUD_ENABLED=1 QLN_LAUNCH_ARGS="stale" QLM_DEBUG=1 QLM_STATS=500 QLM_FLIP_TRACE="/tmp/stale.log" FIRSTSTART_METAL_HUD=0 FIRSTSTART_FPS=config FIRSTSTART_DEBUG_LOGGING=0 qln_drive launch-options >"$box/out14" 2>&1 || code=$?
ok "ql-native launch-options (HUD=0, FPS=config, Debug=0): handed over (exit 0)" test "$code" = 0
ok "ql-native launch-options: MTL_HUD_ENABLED unset when off" grep -qx "MTL_HUD_ENABLED=<unset>" "$box/handed"
ok "ql-native launch-options: QLN_LAUNCH_ARGS unset on Config" grep -qx "QLN_LAUNCH_ARGS=<unset>" "$box/handed"
ok "ql-native launch-options: QLM_DEBUG, QLM_STATS, QLM_FLIP_TRACE unset when debug off" eval 'grep -qx "QLM_DEBUG=<unset>" "$box/handed" && grep -qx "QLM_STATS=<unset>" "$box/handed" && grep -qx "QLM_FLIP_TRACE=<unset>" "$box/handed"'
ok "ql-native launch-options (Config): import-config never called" eval '! grep -q "^import-config" "$box/qln-calls"'

qln_reset
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" qln_drive collect-logs >"$box/out15b" 2>&1 || code=$?
ok "ql-native collect-logs: drive succeeded (exit 0)" test "$code" = 0
ok "ql-native collect-logs: passed QLN_SCREEN_LIMIT to script" eval '[[ "$(cat "$box/qln-screen-limit")" == "120 8.3 16.7" ]]'

qln_reset
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" qln_drive config-import >"$box/out15" 2>&1 || code=$?
ok "ql-native config-import: Starter Config applied once" eval '[[ "$(grep -cx apply-defaults "$box/qln-calls")" == 1 ]]'
ok "ql-native config-import: explicit import succeeds (exit 0)" test "$code" = 0
ok "ql-native config-import: import-config called once with detected dir" eval '[[ "$(grep -c "^import-config $box/qln-old-cfg/baseq3$" "$box/qln-calls")" == 1 ]]'

qln_reset
print -r -- 1 >"$box/qln-ready"
print -r -- 1 >"$box/qln-hud"
print -r -- 125 >"$box/qln-fps"
print -r -- 1 >"$box/qln-skip"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" FIRSTSTART_SKIP_EXEC=1 FIRSTSTART_OPTION_HELD=1 qln_drive skip-launcher >"$box/out16a" 2>&1 || code=$?
ok "ql-native skip-launcher: Option held prevents fast-path exec (exit 0)" test "$code" = 0
ok "ql-native skip-launcher: Option held did not launch game" test ! -e "$box/handed"

code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" FIRSTSTART_SKIP_EXEC=1 FIRSTSTART_UPDATE_PENDING=1 qln_drive skip-launcher >"$box/out16b" 2>&1 || code=$?
ok "ql-native skip-launcher: pending update prevents fast-path exec (exit 0)" test "$code" = 0
ok "ql-native skip-launcher: pending update did not launch game" test ! -e "$box/handed"

print -r -- 0 >"$box/qln-ready"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" FIRSTSTART_SKIP_EXEC=1 FIRSTSTART_EXPECT_NO_EXEC=1 qln_drive skip-launcher >"$box/out16c" 2>&1 || code=$?
ok "ql-native skip-launcher: missing data prevents fast-path exec (exit 0)" test "$code" = 0
ok "ql-native skip-launcher: missing data did not launch game" test ! -e "$box/handed"

print -r -- 1 >"$box/qln-ready"
print -r -- 0 >"$box/qln-skip"
: >"$box/qln-calls"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" FIRSTSTART_SKIP_EXEC=1 FIRSTSTART_EXPECT_NO_EXEC=1 qln_drive skip-launcher >"$box/out16e" 2>&1 || code=$?
ok "ql-native skip-launcher: skip=0 short-circuits without running source (exit 0)" test "$code" = 0
ok "ql-native skip-launcher: skip=0 did not run source" eval '! grep -qx "source" "$box/qln-calls"'
ok "ql-native skip-launcher: skip=0 did not launch game" test ! -e "$box/handed"

mkdir -p "$box/qln-work"
: >"$box/qln-calls"
code=0; QLN_WORK="$box/qln-work" APPLAUNCHER_EXECUTABLE="$box/launcher" FIRSTSTART_SCRIPT="$box/qln-script" FIRSTSTART_SKIP_EXEC=1 FIRSTSTART_EXPECT_NO_EXEC=1 "$bin" --drive skip-launcher >"$box/out16f" 2>&1 || code=$?
ok "ql-native skip-launcher: missing prefs.conf in QLN_WORK returns without spawning script (exit 0)" test "$code" = 0
ok "ql-native skip-launcher: QLN_WORK fast-check made zero script calls" test ! -s "$box/qln-calls"

print -r -- 1 >"$box/qln-skip"
print -r -- 1 >"$box/qln-dbg"
mkdir -p "$box/qln-logs"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" QOM_LOGS="$box/qln-logs" FIRSTSTART_SKIP_EXEC=1 qln_drive skip-launcher >"$box/out16d" 2>&1 || code=$?
ok "ql-native skip-launcher: ready + skip=1 hands over immediately (exit 0)" test "$code" = 0
ok "ql-native skip-launcher: APPLAUNCHER_PLAY=1 set" grep -qx "APPLAUNCHER_PLAY=1" "$box/handed"
ok "ql-native skip-launcher: saved MTL_HUD_ENABLED=1 applied" grep -qx "MTL_HUD_ENABLED=1" "$box/handed"
ok "ql-native skip-launcher: saved QLN_LAUNCH_ARGS=+set com_maxfps 125 applied" grep -qx "QLN_LAUNCH_ARGS=+set com_maxfps 125" "$box/handed"
ok "ql-native skip-launcher: saved debug_logging=1 sets QLM_DEBUG, QLM_STATS, QLM_FLIP_TRACE" eval 'grep -qx "QLM_DEBUG=1" "$box/handed" && grep -qx "QLM_STATS=1000" "$box/handed" && grep -qx "QLM_FLIP_TRACE=$box/qln-logs/flip-trace.log" "$box/handed"'

qln_reset
print -r -- folder >"$box/qln-source"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" FIRSTSTART_FOLDER="$box/qln-folder-b" qln_drive folder >"$box/out-folder-fails" 2>&1 || code=$?
ok "ql-native folder: a failed import says why and does not start the installed copy" eval '
  [[ "$code" == 3 && ! -e "$box/handed" ]] && grep -qx "use folder $box/qln-folder-b" "$box/qln-calls" &&
  grep -q "not handed over: The disk is full" "$box/out-folder-fails"'

qln_reset
code=0; env -u APPLAUNCHER_EXECUTABLE -u QLN_WORK FIRSTSTART_SCRIPT="$box/qln-script" "$bin" --drive play-pending >"$box/out-alone" 2>&1 || code=$?
ok "ql-native play without a launcher: no handover, and the reason is said" eval '[[ "$code" == 3 ]] && grep -q "opened by itself" "$box/out-alone"'

qln_reset
code=0; APPLAUNCHER_EXECUTABLE="$box/no-such-launcher" qln_drive play-pending >"$box/out-no-launcher" 2>&1 || code=$?
ok "ql-native play with a missing launcher: no handover, and the reason names the error" eval '[[ "$code" == 3 ]] && grep -q "could not be started: No such file" "$box/out-no-launcher"'

print -r -- "$pass passed, $failed failed"
(( failed == 0 )) || { for f in "$box"/out*; do print -r -- "--- ${f:t}"; cat "$f"; done; [[ ! -f "$box/qln-calls" ]] || { print -r -- "--- qln-calls"; cat "$box/qln-calls"; }; exit 1; }
