#!/bin/zsh
set -euo pipefail
here="${0:A:h}"
bin="$here/.build/FirstStart"
[[ -x "$bin" ]] || { print -u2 "no FirstStart: run app/build.zsh first"; exit 1; }
box=$(mktemp -d /tmp/q3native-handover.XXXXXX)
trap 'rm -rf "$box"' EXIT

sized_zip() {
  local f=$1 sz=${2:-256}
  mkdir -p "${f:h}"
  : >"$f"
  truncate -s "$sz" "$f" 2>/dev/null || dd if=/dev/zero of="$f" bs=1 count=0 seek="$sz" 2>/dev/null
  printf 'PK\003\004' | dd of="$f" bs=1 count=4 conv=notrunc 2>/dev/null
  printf 'PK\005\006' | dd of="$f" bs=1 count=4 seek=$((sz - 22)) conv=notrunc 2>/dev/null
}

mkdir -p "$box/good/baseq3" "$box/empty"
for i in {0..8}; do
  sized_zip "$box/good/baseq3/pak${i}.pk3" 256
done

cat >"$box/launcher" <<LAUNCHER
#!/bin/sh
{
  echo "APPLAUNCHER_PLAY=\$APPLAUNCHER_PLAY"
  echo "MTL_HUD_ENABLED=\${MTL_HUD_ENABLED-<unset>}"
  echo "Q3N_FPS=\${Q3N_FPS-<unset>}"
  echo "Q3N_FPS_IN_ARGS=\${Q3N_FPS_IN_ARGS-<unset>}"
  echo "Q3N_LAUNCH_ARGS=\${Q3N_LAUNCH_ARGS-<unset>}"
  echo "Q3M_DEBUG=\${Q3M_DEBUG-<unset>}"
  echo "Q3M_STATS=\${Q3M_STATS-<unset>}"
  echo "Q3M_FLIP_TRACE=\${Q3M_FLIP_TRACE-<unset>}"
  echo "count=\$#"
  for a in "\$@"; do echo "argument=\$a"; done
} >"$box/handed"
LAUNCHER

cat >"$box/q3-script" <<Q3SCRIPT
#!/bin/zsh
print -r -- "\$*" >>"$box/q3-calls"
case "\${1:-}" in
  source)
    ready=\$(cat "$box/q3-ready" 2>/dev/null || print 1)
    src=\$(cat "$box/q3-source" 2>/dev/null || print depot)
    ta=\$(cat "$box/q3-ta" 2>/dev/null || print 0)
    hud=\$(cat "$box/q3-hud" 2>/dev/null || print 0)
    fps=\$(cat "$box/q3-fps" 2>/dev/null || print 125)
    skip=\$(cat "$box/q3-skip" 2>/dev/null || print 0)
    dbg=\$(cat "$box/q3-dbg" 2>/dev/null || print 0)
    mod=\$(cat "$box/q3-mod" 2>/dev/null || print baseq3)
    imported=\$(cat "$box/q3-imported-cfg" 2>/dev/null || true)
    mods_ids="baseq3,cpma"
    mods_list="baseq3:Quake III Arena|cpma:CPMA"
    mods_count=2
    if [[ "\$ta" == 1 ]]; then
      mods_ids="baseq3,missionpack,cpma"
      mods_list="baseq3:Quake III Arena|missionpack:Team Arena|cpma:CPMA"
      mods_count=3
    fi
    osp_inst=0
    if [[ -f "$box/q3-mod-osp" ]]; then
      osp_inst=1
      mods_ids="\${mods_ids},osp"
      mods_list="\${mods_list}|osp:OSP"
      mods_count=\$((mods_count + 1))
    fi
    mod_catalog="cpma:CPMA 1.53:16.9 MB:1|cpma-mappack:CPMA Mappack:122.5 MB:0|osp:OSP 1.03a:55.9 MB:\${osp_inst}|defrag:DeFRaG 1.91.27:4.0 MB:0"
    print -r -- "ready=\$ready"
    print -r -- "source=\$([[ "\$ready" == 1 ]] && print "\$src" || true)"
    print -r -- "baseq3_ready=\$ready"
    print -r -- "baseq3_paks=\$([[ "\$ready" == 1 ]] && print 9 || print 0)"
    print -r -- "missionpack_ready=\$ta"
    print -r -- "missionpack_paks=\$([[ "\$ta" == 1 ]] && print 1 || print 0)"
    print -r -- "in_use_path=\$([[ "\$ready" == 1 ]] && print "$box/q3-depot" || true)"
    print -r -- "in_use_label=\$([[ "\$ready" == 1 ]] && print 'Steam (macOS)' || true)"
    print -r -- "depot=\$([[ "\$ready" == 1 && "\$src" == depot ]] && print found || print absent)"
    print -r -- "depot_dir=$box/q3-depot"
    print -r -- "depot_paks=\$([[ "\$ready" == 1 && "\$src" == depot ]] && print 9 || print 0)"
    print -r -- "depot_copied=\$([[ "\$ready" == 1 && "\$src" == depot ]] && print 1 || print 0)"
    print -r -- "steam=absent"
    print -r -- "ta_depot=\$([[ "\$ta" == 1 ]] && print found || print absent)"
    print -r -- "ta_depot_dir=$box/q3-ta-depot"
    print -r -- "ta_depot_paks=\$([[ "\$ta" == 1 ]] && print 1 || print 0)"
    print -r -- "ta_steam=absent"
    if [[ -f "$box/q3-folder" ]]; then
      print -r -- "folder=\$(cat "$box/q3-folder")"
      print -r -- "folder_state=ok"
      print -r -- "folder_message=baseq3 pak0.pk3..pak8.pk3 found."
    else
      print -r -- "folder_state=none"
    fi
    print -r -- "home_dir=$box/q3-home"
    print -r -- "mods_dir=$box/q3-home"
    print -r -- "mod_selected=\$mod"
    print -r -- "mods_count=\$mods_count"
    print -r -- "mods_ids=\$mods_ids"
    print -r -- "mods_list=\$mods_list"
    print -r -- "mod_catalog=\$mod_catalog"
    print -r -- "home_config_present=\$([[ -n "\$imported" || -f "$box/q3-defaults-applied" ]] && print yes || print no)"
    print -r -- "home_config_dir=$box/q3-home/baseq3"
    print -r -- "detected_config_dir=$box/q3-old-cfg/baseq3"
    print -r -- "detected_config_label=Steam (macOS)"
    print -r -- "detected_config_count=2"
    print -r -- "imported_config_from=\$imported"
    print -r -- "pref_fps=\$fps"
    print -r -- "pref_metal_hud=\$hud"
    print -r -- "pref_skip_launcher=\$skip"
    print -r -- "pref_debug_logging=\$dbg"
    print -r -- "pref_mod=\$mod"
    print -r -- "busy=" ;;
  check)
    if [[ -f "\$3/baseq3/pak0.pk3" && -f "\$3/baseq3/pak8.pk3" ]]; then
      print -r -- "folder=\$3"
      print -r -- "folder_state=ok"
      print -r -- "folder_message=baseq3 pak0.pk3..pak8.pk3 found."
    else
      print -r -- "folder=\$3"
      print -r -- "folder_state=missing"
      print -r -- "folder_message=No baseq3/pak0.pk3..pak8.pk3 in that folder."
    fi ;;
  use)
    case "\$2" in
      depot)
        if [[ -f "$box/q3-fail-depot-once" ]]; then
          rm -f "$box/q3-fail-depot-once"
          print -r -- "[q3-native] simulated transient depot failure"
          exit 1
        fi
        print -r -- 1 >"$box/q3-ready"
        print -r -- depot >"$box/q3-source" ;;
      folder)
        [[ ! -f "$box/use-fails" ]] || { print -r -- "[q3-native] The disk is full."; exit 1; }
        [[ -f "\$3/baseq3/pak0.pk3" ]] || { print -r -- "[q3-native] missing paks"; exit 1; }
        print -r -- "\$3" >"$box/q3-folder"
        print -r -- 1 >"$box/q3-ready"
        print -r -- folder >"$box/q3-source" ;;
      *) exit 1 ;;
    esac ;;
  import)
    if [[ "\$2" == missionpack ]]; then
      print -r -- 1 >"$box/q3-ta"
    else
      exit 1
    fi ;;
  prefs)
    shift
    case "\${1:-}" in
      get)
        case "\${2:-}" in
          metal_hud) cat "$box/q3-hud" 2>/dev/null || print 0 ;;
          fps) cat "$box/q3-fps" 2>/dev/null || print 125 ;;
          skip_launcher) cat "$box/q3-skip" 2>/dev/null || print 0 ;;
          debug_logging) cat "$box/q3-dbg" 2>/dev/null || print 0 ;;
          mod) cat "$box/q3-mod" 2>/dev/null || print baseq3 ;;
          *) exit 1 ;;
        esac ;;
      set)
        shift
        for kv in "\$@"; do
          case "\${kv%%=*}" in
            metal_hud) print -r -- "\${kv#*=}" >"$box/q3-hud" ;;
            fps) print -r -- "\${kv#*=}" >"$box/q3-fps" ;;
            skip_launcher) print -r -- "\${kv#*=}" >"$box/q3-skip" ;;
            debug_logging) print -r -- "\${kv#*=}" >"$box/q3-dbg" ;;
            mod) print -r -- "\${kv#*=}" >"$box/q3-mod" ;;
            *) exit 1 ;;
          esac
        done ;;
      *) exit 1 ;;
    esac ;;
  collect-logs)
    print -r -- "\${Q3N_SCREEN_LIMIT:-}" >"$box/q3-screen-limit"
    print -r -- "zip" >"$box/collected.zip"
    print -r -- "$box/collected.zip" ;;
  import-config)
    src=\${2:-$box/q3-old-cfg/baseq3}
    print -r -- "\$src" >"$box/q3-imported-cfg"
    print -r -- "[q3-native] imported 2 config file(s) from \$src" ;;
  apply-defaults)
    print -r -- 1 >"$box/q3-defaults-applied"
    print -r -- "[q3-native] applied Starter Config to $box/q3-home/baseq3/q3config.cfg" ;;
  sync-config)
    print -r -- 1 >"$box/q3-synced"
    print -r -- "[q3-native] synced config to 1 mod(s): cpma" ;;
  install-mod)
    sleep 0.3
    if [[ "\${2:-}" == "\${MOCK_FAIL_MOD:-}" ]]; then
      print -r -- "[q3-native] download failed for \${2:-}"
      exit 1
    fi
    if [[ "\${2:-}" == osp ]]; then
      print -r -- 1 >"$box/q3-mod-osp"
      print -r -- "[q3-native] installed OSP 1.03a into $box/q3-home/osp"
    else
      exit 1
    fi ;;
esac
Q3SCRIPT
chmod +x "$box/launcher" "$box/q3-script"

pass=0 failed=0
ok() { local what=$1; shift; if "$@" >/dev/null 2>&1; then pass=$((pass + 1)); else failed=$((failed + 1)); print -r -- "FAIL: $what"; fi; }

q3_reset() {
  rm -f "$box/handed" "$box/q3-ready" "$box/q3-source" "$box/q3-ta" "$box/q3-hud" "$box/q3-fps" "$box/q3-skip" \
    "$box/q3-dbg" "$box/q3-mod" "$box/q3-mod-osp" "$box/q3-folder" "$box/q3-imported-cfg" "$box/q3-defaults-applied" "$box/q3-synced" "$box/q3-screen-limit" "$box/collected.zip" "$box/q3-fail-depot-once"
  rm -rf "$box/q3-logs" "$box/q3-depot" "$box/q3-ta-depot" "$box/q3-home"
  : >"$box/q3-calls"
}
export FIRSTSTART_STABILITY_SECS=0.4 FIRSTSTART_POLL_SECS=0.1
q3_drive() {
  env -u Q3N_WORK QOM_LOGS="${QOM_LOGS:-$box/logs}" FIRSTSTART_GAME=quake3 FIRSTSTART_SCRIPT="$box/q3-script" QUAKE_KIT_RESOURCES="$here/.build/Resources" "$bin" --drive "$@"
}

q3_reset
print -r -- 0 >"$box/q3-ready"
: >"$box/q3-fail-depot-once"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" Q3N_STEAM_DEPOT="$box/q3-depot" FIRSTSTART_FAIL_DEPOT_ONCE=1 q3_drive watch >"$box/out1" 2>&1 || code=$?
ok "watch: depot 2200/2201 watcher validates 9 ZIPs, blocks temp files, guards retry on failure, auto-clones, and activates window" test "$code" = 0
ok "watch: script received use depot exactly twice (one failure, one explicit retry)" eval '[[ "$(grep -cx "use depot" "$box/q3-calls")" == 2 ]]'

q3_reset
print -r -- 1 >"$box/q3-ready"
print -r -- 0 >"$box/q3-ta"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" Q3N_STEAM_TA_DEPOT="$box/q3-ta-depot" q3_drive watch-ta >"$box/out2" 2>&1 || code=$?
ok "watch-ta: depot 2350/2351 watcher validates pak0.pk3, blocks truncated/temp files, auto-imports Team Arena, and exposes mod" test "$code" = 0
ok "watch-ta: script received import missionpack" grep -qx "import missionpack" "$box/q3-calls"

q3_reset
print -r -- 0 >"$box/q3-ready"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" FIRSTSTART_FOLDER="$box/empty" q3_drive folder >"$box/out3a" 2>&1 || code=$?
ok "folder: invalid folder refused without calling use" eval '[[ "$code" != 0 ]] && ! grep -q "^use " "$box/q3-calls" && [[ ! -e "$box/handed" ]]'

q3_reset
print -r -- 0 >"$box/q3-ready"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" FIRSTSTART_FOLDER="$box/good" q3_drive folder >"$box/out3b" 2>&1 || code=$?
ok "folder: valid folder checked, imported, and handed over" test "$code" = 0
ok "folder: APPLAUNCHER_PLAY=1 set" grep -qx "APPLAUNCHER_PLAY=1" "$box/handed"

rm -f "$box/handed"; : >"$box/q3-calls"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" FIRSTSTART_BACK=1 FIRSTSTART_FOLDER="$box/empty" q3_drive folder >"$box/out3c" 2>&1 || code=$?
ok "folder: Back after picking another folder plays the installed files without importing" eval '[[ "$code" == 0 && -e "$box/handed" ]] && ! grep -q "^use " "$box/q3-calls"'

rm -f "$box/handed"; touch "$box/use-fails"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" FIRSTSTART_FOLDER="$box/good" q3_drive folder >"$box/out3d" 2>&1 || code=$?
rm "$box/use-fails"
ok "folder: a failed import says why and does not start the installed copy" eval '[[ "$code" == 3 && ! -e "$box/handed" ]] && grep -q "not handed over: The disk is full" "$box/out3d"'

q3_reset
mkdir -p "$box/q3-logs"
print -r -- "prev-log" >"$box/q3-logs/q3-native.log"
print -r -- "prev-flip" >"$box/q3-logs/flip-trace.log"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" QOM_LOGS="$box/q3-logs" FIRSTSTART_METAL_HUD=1 FIRSTSTART_FPS=0 FIRSTSTART_MOD=cpma FIRSTSTART_DEBUG_LOGGING=1 q3_drive launch-options >"$box/out4" 2>&1 || code=$?
ok "launch-options (HUD=1, FPS=0, MOD=cpma, Debug=1): handed over" test "$code" = 0
ok "launch-options: APPLAUNCHER_PLAY=1" grep -qx "APPLAUNCHER_PLAY=1" "$box/handed"
ok "launch-options: MTL_HUD_ENABLED=1" grep -qx "MTL_HUD_ENABLED=1" "$box/handed"
ok "launch-options: Q3N_FPS=0 and Q3N_FPS_IN_ARGS=1" eval 'grep -qx "Q3N_FPS=0" "$box/handed" && grep -qx "Q3N_FPS_IN_ARGS=1" "$box/handed"'
ok "launch-options: Q3N_LAUNCH_ARGS passes com_maxfps 0, fs_game cpma, and logfile 2" grep -qx "Q3N_LAUNCH_ARGS=+set com_maxfps 0 +set fs_game cpma +set logfile 2" "$box/handed"
ok "launch-options: debug sets Q3M_DEBUG=1, Q3M_STATS=250, Q3M_FLIP_TRACE" eval 'grep -qx "Q3M_DEBUG=1" "$box/handed" && grep -qx "Q3M_STATS=250" "$box/handed" && grep -qx "Q3M_FLIP_TRACE=$box/q3-logs/flip-trace.log" "$box/handed"'
ok "launch-options: debug rotated q3-native.log and flip-trace.log" eval '[[ "$(cat "$box/q3-logs/q3-native.log.1")" == "prev-log" && "$(cat "$box/q3-logs/flip-trace.log.1")" == "prev-flip" ]]'
ok "launch-options: prefs persisted and import-config never called" eval 'grep -q "^prefs set " "$box/q3-calls" && ! grep -q "^import-config" "$box/q3-calls"'

rm -f "$box/handed"; : >"$box/q3-calls"
mkdir -p "$box/q3-home/cpma/hud"
print -r -- '!DEFAULT {}' >"$box/q3-home/cpma/hud/q3mac4k.cfg"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" QOM_LOGS="$box/q3-logs" FIRSTSTART_METAL_HUD=0 FIRSTSTART_FPS=125 FIRSTSTART_MOD=cpma FIRSTSTART_DEBUG_LOGGING=0 q3_drive launch-options >"$box/out4b" 2>&1 || code=$?
ok "launch-options (first-run CPMA with q3mac4k.cfg and no cpma/q3config.cfg): passes +set ch_file q3mac4k" eval '
  [[ "$code" == 0 ]] &&
  grep -qx "Q3N_LAUNCH_ARGS=+set com_maxfps 125 +set fs_game cpma +set ch_file q3mac4k" "$box/handed"'

rm -f "$box/handed"; : >"$box/q3-calls"
print -r -- 'seta ch_file "myhud"' >"$box/q3-home/cpma/q3config.cfg"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" QOM_LOGS="$box/q3-logs" FIRSTSTART_METAL_HUD=0 FIRSTSTART_FPS=125 FIRSTSTART_MOD=cpma FIRSTSTART_DEBUG_LOGGING=0 q3_drive launch-options >"$box/out4c" 2>&1 || code=$?
ok "launch-options (existing cpma/q3config.cfg): omits +set ch_file q3mac4k" eval '
  [[ "$code" == 0 ]] &&
  grep -qx "Q3N_LAUNCH_ARGS=+set com_maxfps 125 +set fs_game cpma" "$box/handed"'
rm -rf "$box/q3-home"

rm -f "$box/handed"; : >"$box/q3-calls"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" MTL_HUD_ENABLED=1 Q3M_DEBUG=1 Q3M_STATS=500 Q3M_FLIP_TRACE="/tmp/stale.log" FIRSTSTART_METAL_HUD=0 FIRSTSTART_FPS=0 FIRSTSTART_MOD=baseq3 FIRSTSTART_DEBUG_LOGGING=0 q3_drive launch-options >"$box/out5" 2>&1 || code=$?
ok "launch-options (HUD=0, FPS=0, MOD=baseq3, Debug=0): handed over" test "$code" = 0
ok "launch-options: HUD and debug env unset, Q3N_LAUNCH_ARGS=+set com_maxfps 0" eval '
  grep -qx "MTL_HUD_ENABLED=<unset>" "$box/handed" &&
  grep -qx "Q3N_FPS=0" "$box/handed" &&
  grep -qx "Q3N_LAUNCH_ARGS=+set com_maxfps 0" "$box/handed" &&
  grep -qx "Q3M_DEBUG=<unset>" "$box/handed" &&
  grep -qx "Q3M_STATS=<unset>" "$box/handed" &&
  grep -qx "Q3M_FLIP_TRACE=<unset>" "$box/handed"'

q3_reset
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" q3_drive config-import >"$box/out6" 2>&1 || code=$?
ok "config-import: explicit import, Starter Config, Sync to Mods, Open Folder, and Open Mods Folder succeed" test "$code" = 0
ok "config-import: import-config, apply-defaults, and sync-config each called once" eval '
  [[ "$(grep -c "^import-config $box/q3-old-cfg/baseq3$" "$box/q3-calls")" == 1 &&
     "$(grep -c "^apply-defaults$" "$box/q3-calls")" == 1 &&
     "$(grep -c "^sync-config$" "$box/q3-calls")" == 1 ]]'

q3_reset
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" q3_drive collect-logs >"$box/out7" 2>&1 || code=$?
ok "collect-logs: succeeds and passes Q3N_SCREEN_LIMIT" eval '[[ "$code" == 0 && "$(cat "$box/q3-screen-limit")" == "120 8.3 16.7" ]]'

q3_reset
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" MOCK_FAIL_MOD=defrag q3_drive mod-install >"$box/out7b" 2>&1 || code=$?
ok "mod-install: downloads osp, refuses duplicate while busy, refreshes Game / Mod picker, and surfaces error on failure" test "$code" = 0
ok "mod-install: script received install-mod osp once and install-mod defrag once" eval '
  [[ "$(grep -c "^install-mod osp$" "$box/q3-calls")" == 1 && "$(grep -c "^install-mod defrag$" "$box/q3-calls")" == 1 ]]'

q3_reset
print -r -- 1 >"$box/q3-ready"
print -r -- 1 >"$box/q3-ta"
print -r -- 1 >"$box/q3-hud"
print -r -- 125 >"$box/q3-fps"
print -r -- missionpack >"$box/q3-mod"
print -r -- 1 >"$box/q3-skip"
print -r -- 1 >"$box/q3-dbg"

code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" FIRSTSTART_SKIP_EXEC=1 FIRSTSTART_OPTION_HELD=1 q3_drive skip-launcher >"$box/out8a" 2>&1 || code=$?
ok "skip-launcher: Option held prevents fast-path exec" eval '[[ "$code" == 0 && ! -e "$box/handed" ]]'

code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" FIRSTSTART_SKIP_EXEC=1 FIRSTSTART_UPDATE_PENDING=1 q3_drive skip-launcher >"$box/out8b" 2>&1 || code=$?
ok "skip-launcher: pending update prevents fast-path exec" eval '[[ "$code" == 0 && ! -e "$box/handed" ]]'

mkdir -p "$box/q3-work"
: >"$box/q3-calls"
code=0; Q3N_WORK="$box/q3-work" APPLAUNCHER_EXECUTABLE="$box/launcher" FIRSTSTART_GAME=quake3 FIRSTSTART_SCRIPT="$box/q3-script" QUAKE_KIT_RESOURCES="$here/.build/Resources" FIRSTSTART_SKIP_EXEC=1 FIRSTSTART_EXPECT_NO_EXEC=1 "$bin" --drive skip-launcher >"$box/out8c" 2>&1 || code=$?
ok "skip-launcher: missing prefs.conf in Q3N_WORK short-circuits without spawning script" eval '[[ "$code" == 0 && ! -s "$box/q3-calls" ]]'

mkdir -p "$box/q3-logs"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" QOM_LOGS="$box/q3-logs" FIRSTSTART_SKIP_EXEC=1 q3_drive skip-launcher >"$box/out8d" 2>&1 || code=$?
ok "skip-launcher: ready + skip=1 hands over immediately with saved Team Arena, 125 fps, HUD, and debug" eval '
  [[ "$code" == 0 ]] &&
  grep -qx "APPLAUNCHER_PLAY=1" "$box/handed" &&
  grep -qx "MTL_HUD_ENABLED=1" "$box/handed" &&
  grep -qx "Q3N_FPS=125" "$box/handed" &&
  grep -qx "Q3N_LAUNCH_ARGS=+set com_maxfps 125 +set fs_game missionpack +set logfile 2" "$box/handed" &&
  grep -qx "Q3M_DEBUG=1" "$box/handed"'

print -r -- "$pass passed, $failed failed"
(( failed == 0 )) || { for f in "$box"/out*; do print -r -- "--- ${f:t}"; cat "$f"; done; exit 1; }
