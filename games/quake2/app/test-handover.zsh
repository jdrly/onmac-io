#!/bin/zsh
set -euo pipefail
here="${0:A:h}"
repo="${here:h}"
bin="${FIRSTSTART_BIN:-$here/.build/FirstStart}"
bin="${bin:A}"
resources="${bin:h}/Resources"
if [[ "${bin:h:t}" == MacOS ]]; then
  resources="${bin:h:h}/Resources"
  export Q2M_APP="${bin:h:h:h}"
fi
script="${FIRSTSTART_SCRIPT:-$repo/scripts/q2-metal.zsh}"
[[ -x "$bin" ]] || { print -u2 "no FirstStart: run app/build.zsh first"; exit 1; }
box=$(mktemp -d /tmp/q2native-handover.XXXXXX)
trap 'rm -rf "$box"' EXIT

make_pack() {
  local f=$1 sz=${2:-256} valid=${3:-1}
  mkdir -p "${f:h}"
  python3 - "$f" "$sz" "$valid" <<'PY'
import struct, sys
path, sz, valid = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
total = max(sz, 140)
dirofs = total - 128
dirlen = 128
buf = bytearray(total)
buf[0:4] = b"PACK"
struct.pack_into("<II", buf, 4, dirofs, dirlen)
if valid:
    for idx, (name, pos, length) in enumerate([(b"pics/a.pcx", 12, 4), (b"pics/b.pcx", 16, 4)]):
        off = dirofs + idx * 64
        buf[off:off+len(name)] = name
        struct.pack_into("<II", buf, off + 56, pos, length)
with open(path, "wb") as out:
    out.write(buf)
PY
}

mkdir -p "$box/good/baseq2" "$box/empty"
for i in 0 1 2; do
  make_pack "$box/good/baseq2/pak${i}.pak" 256 1
done

cat >"$box/launcher" <<LAUNCHER
#!/bin/sh
{
  echo "APPLAUNCHER_PLAY=\$APPLAUNCHER_PLAY"
  echo "MTL_HUD_ENABLED=\${MTL_HUD_ENABLED-<unset>}"
  echo "Q2M_FPS=\${Q2M_FPS-<unset>}"
  echo "Q2M_FPS_IN_ARGS=\${Q2M_FPS_IN_ARGS-<unset>}"
  echo "Q2M_LAUNCH_ARGS=\${Q2M_LAUNCH_ARGS-<unset>}"
  echo "Q2M_STATS=\${Q2M_STATS-<unset>}"
  echo "Q2M_FLIP_TRACE=\${Q2M_FLIP_TRACE-<unset>}"
  echo "count=\$#"
  for a in "\$@"; do echo "argument=\$a"; done
} >"$box/handed"
LAUNCHER

cat >"$box/q2-script" <<Q2SCRIPT
#!/bin/zsh
print -r -- "\$*" >>"$box/q2-calls"
probe_pak_valid() {
  local f=\$1
  [[ -f "\$f" ]] || return 1
  local sz
  sz=\$(stat -f %z "\$f" 2>/dev/null || stat -c %s "\$f" 2>/dev/null || print 0)
  (( sz >= 140 )) || return 1
  local b
  b=\$(dd if="\$f" bs=1 skip=\$((sz - 128)) count=1 2>/dev/null | LC_ALL=C tr -d '\0')
  [[ -n "\$b" ]]
}
case "\${1:-}" in
  source)
    ready=\$(cat "$box/q2-ready" 2>/dev/null || print 1)
    src=\$(cat "$box/q2-source" 2>/dev/null || print depot)
    hud=\$(cat "$box/q2-hud" 2>/dev/null || print 0)
    fps=\$(cat "$box/q2-fps" 2>/dev/null || print 240)
    skip=\$(cat "$box/q2-skip" 2>/dev/null || print 0)
    dbg=\$(cat "$box/q2-dbg" 2>/dev/null || print 0)
    free_state=\$(cat "$box/q2-free" 2>/dev/null || print absent)
    extras=\$(cat "$box/q2-extras" 2>/dev/null || true)
    removable=\$(cat "$box/q2-removable" 2>/dev/null || print 0)
    imported=\$(cat "$box/q2-imported-cfg" 2>/dev/null || true)
    depot_extras=""
    depot_extras_pending=""
    if [[ -f "$box/q2-depot/xatrix/pak0.pak" ]]; then
      if probe_pak_valid "$box/q2-depot/xatrix/pak0.pak"; then
        depot_extras="xatrix"
      else
        depot_extras_pending="xatrix"
      fi
    fi
    print -r -- "ready=\$ready"
    print -r -- "source=\$([[ "\$ready" == 1 ]] && print "\$src" || true)"
    print -r -- "data=\$([[ "\$ready" == 1 ]] && print "$box/q2-data" || true)"
    print -r -- "data_kind=\$([[ "\$src" == free ]] && print free || print full)"
    print -r -- "baseq2_ready=\$ready"
    print -r -- "baseq2_paks=\$([[ "\$ready" == 1 ]] && print 3 || print 0)"
    print -r -- "extras=\$extras"
    print -r -- "in_use_path=\$([[ "\$ready" == 1 ]] && print "$box/q2-depot" || true)"
    print -r -- "in_use_label=\$([[ "\$ready" == 1 ]] && print 'Steam (macOS)' || true)"
    print -r -- "depot=\$([[ "\$ready" == 1 && "\$src" == depot ]] && print found || print absent)"
    print -r -- "depot_dir=$box/q2-depot"
    print -r -- "depot_paks=\$([[ "\$ready" == 1 && "\$src" == depot ]] && print 3 || print 0)"
    print -r -- "depot_bytes=206500000"
    print -r -- "depot_total=3957274288"
    print -r -- "depot_copied=\$([[ "\$ready" == 1 && "\$src" == depot ]] && print 1 || print 0)"
    print -r -- "depot_message="
    print -r -- "depot_extras=\$depot_extras"
    print -r -- "depot_extras_pending=\$depot_extras_pending"
    print -r -- "depot_removable=\$removable"
    print -r -- "steam=absent"
    print -r -- "steam_dir="
    print -r -- "steam_label="
    print -r -- "steam_paks=0"
    print -r -- "steam_copied=0"
    print -r -- "steam_message="
    print -r -- "steam_app=running"
    if [[ -f "$box/q2-folder" ]]; then
      print -r -- "folder=\$(cat "$box/q2-folder")"
      print -r -- "folder_state=ok"
      print -r -- "folder_message=pak0.pak found."
    else
      print -r -- "folder="
      print -r -- "folder_state=none"
      print -r -- "folder_message="
    fi
    print -r -- "folder_extras="
    print -r -- "imported_from="
    print -r -- "free=\$free_state"
    print -r -- "free_bytes=0"
    print -r -- "free_total=39015499"
    print -r -- "free_message="
    print -r -- "import_bytes=0"
    print -r -- "import_total=0"
    print -r -- "home_dir=$box/q2-home"
    print -r -- "home_config_present=\$([[ -n "\$imported" || -f "$box/q2-defaults-applied" ]] && print yes || print no)"
    print -r -- "home_config_dir=$box/q2-home/baseq2"
    print -r -- "detected_config_dir=$box/q2-old-cfg/baseq2"
    print -r -- "detected_config_label=Steam (Quakes on Mac bottle)"
    print -r -- "detected_config_count=2"
    print -r -- "imported_config_from=\$imported"
    print -r -- "pref_config_preset=\$(cat "$box/q2-defaults-applied" 2>/dev/null || true)"
    print -r -- "pref_fps=\$fps"
    print -r -- "pref_metal_hud=\$hud"
    print -r -- "pref_skip_launcher=\$skip"
    print -r -- "pref_debug_logging=\$dbg"
    print -r -- "bundle_dir=$box/Q2PROMetal.app"
    print -r -- "bundle_ready=1"
    print -r -- "busy=" ;;
  check)
    if [[ -f "\$3/baseq2/pak0.pak" ]]; then
      print -r -- "folder=\$3"
      print -r -- "folder_state=ok"
      print -r -- "folder_message=pak0.pak found."
      print -r -- "folder_extras="
    else
      print -r -- "folder=\$3"
      print -r -- "folder_state=missing"
      print -r -- "folder_message=No Quake II files (baseq2/pak0.pak) in that folder."
      print -r -- "folder_extras="
    fi ;;
  use)
    case "\$2" in
      depot)
        print -r -- 1 >"$box/q2-ready"
        print -r -- depot >"$box/q2-source" ;;
      folder)
        [[ ! -f "$box/use-fails" ]] || { print -r -- "[q2-metal] The disk is full."; exit 1; }
        [[ -f "\$3/baseq2/pak0.pak" ]] || { print -r -- "[q2-metal] missing paks"; exit 1; }
        print -r -- "\$3" >"$box/q2-folder"
        print -r -- 1 >"$box/q2-ready"
        print -r -- folder >"$box/q2-source" ;;
      free)
        print -r -- ready >"$box/q2-free"
        print -r -- 1 >"$box/q2-ready"
        print -r -- free >"$box/q2-source" ;;
      *) exit 1 ;;
    esac ;;
  import)
    if [[ "\$2" == extras ]]; then
      if probe_pak_valid "$box/q2-depot/xatrix/pak0.pak"; then
        print -r -- "xatrix" >"$box/q2-extras"
      else
        print -r -- "[q2-metal] no complete expansions found"
        exit 1
      fi
    else
      exit 1
    fi ;;
  remove-depot-download)
    print -r -- 0 >"$box/q2-removable"
    print -r -- "[q2-metal] moved Steam depot download to Trash" ;;
  prefs)
    shift
    case "\${1:-}" in
      get)
        case "\${2:-}" in
          metal_hud) cat "$box/q2-hud" 2>/dev/null || print 0 ;;
          fps) cat "$box/q2-fps" 2>/dev/null || print 240 ;;
          skip_launcher) cat "$box/q2-skip" 2>/dev/null || print 0 ;;
          debug_logging) cat "$box/q2-dbg" 2>/dev/null || print 0 ;;
          *) exit 1 ;;
        esac ;;
      set)
        shift
        for kv in "\$@"; do
          case "\${kv%%=*}" in
            metal_hud) print -r -- "\${kv#*=}" >"$box/q2-hud" ;;
            fps) print -r -- "\${kv#*=}" >"$box/q2-fps" ;;
            skip_launcher) print -r -- "\${kv#*=}" >"$box/q2-skip" ;;
            debug_logging) print -r -- "\${kv#*=}" >"$box/q2-dbg" ;;
            *) exit 1 ;;
          esac
        done ;;
      *) exit 1 ;;
    esac ;;
  collect-logs)
    print -r -- "\${Q2M_SCREEN_LIMIT:-}" >"$box/q2-screen-limit"
    print -r -- "zip" >"$box/collected.zip"
    print -r -- "$box/collected.zip" ;;
  import-config)
    src=\${2:-$box/q2-old-cfg/baseq2}
    print -r -- "\$src" >"$box/q2-imported-cfg"
    print -r -- "[q2-metal] imported 2 config file(s) from \$src" ;;
  apply-defaults)
    print -r -- "\$2" >"$box/q2-defaults-applied"
    print -r -- "[q2-metal] applied \$2 to $box/q2-home/baseq2/config.cfg" ;;
esac
Q2SCRIPT
chmod +x "$box/launcher" "$box/q2-script"

pass=0 failed=0
ok() { local what=$1; shift; if "$@" >/dev/null 2>&1; then pass=$((pass + 1)); else failed=$((failed + 1)); print -r -- "FAIL: $what"; fi; }

q2_reset() {
  rm -f "$box/handed" "$box/q2-ready" "$box/q2-source" "$box/q2-hud" "$box/q2-fps" "$box/q2-skip" \
    "$box/q2-dbg" "$box/q2-free" "$box/q2-extras" "$box/q2-removable" "$box/q2-folder" \
    "$box/q2-imported-cfg" "$box/q2-defaults-applied" "$box/q2-screen-limit" "$box/collected.zip"
  rm -rf "$box/q2-logs" "$box/q2-depot" "$box/q2-home" "$box/q2-work"
  : >"$box/q2-calls"
}
export FIRSTSTART_STABILITY_SECS=0.4 FIRSTSTART_POLL_SECS=0.1
q2_drive() {
  env -u Q2M_WORK -u Q2M_LOGS QOM_LOGS="${QOM_LOGS:-$box/logs}" FIRSTSTART_GAME=quake2-native FIRSTSTART_SCRIPT="$box/q2-script" QUAKE_KIT_RESOURCES="$resources" "$bin" --drive "$@"
}

q2_reset
print -r -- 0 >"$box/q2-ready"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" Q2M_STEAM_DEPOT="$box/q2-depot" Q2M_PAK0_FULL=256 q2_drive watch >"$box/out1" 2>&1 || code=$?
ok "watch: depot 2320/2321 watcher validates 3 PACKs, rejects zero-dir pak2, blocks baseq2/.downloading, ignores rerelease/, auto-imports, and activates window" test "$code" = 0
ok "watch: script received use depot" grep -qx "use depot" "$box/q2-calls"

q2_reset
print -r -- 1 >"$box/q2-ready"
print -r -- depot >"$box/q2-source"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" Q2M_STEAM_DEPOT="$box/q2-depot" q2_drive extras >"$box/out2" 2>&1 || code=$?
ok "extras: pending xatrix detected, completed xatrix offers Import, importExtras adds xatrix to status.extras" test "$code" = 0
ok "extras: script received import extras" grep -qx "import extras" "$box/q2-calls"

q2_reset
print -r -- 0 >"$box/q2-ready"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" FIRSTSTART_FOLDER="$box/empty" q2_drive folder >"$box/out3a" 2>&1 || code=$?
ok "folder: invalid folder refused without calling use" eval '[[ "$code" != 0 ]] && ! grep -q "^use " "$box/q2-calls" && [[ ! -e "$box/handed" ]]'

q2_reset
print -r -- 0 >"$box/q2-ready"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" FIRSTSTART_FOLDER="$box/good" q2_drive folder >"$box/out3b" 2>&1 || code=$?
ok "folder: valid folder checked, imported, and handed over" test "$code" = 0
ok "folder: APPLAUNCHER_PLAY=1 set" grep -qx "APPLAUNCHER_PLAY=1" "$box/handed"

rm -f "$box/handed"; : >"$box/q2-calls"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" FIRSTSTART_BACK=1 FIRSTSTART_FOLDER="$box/empty" q2_drive folder >"$box/out3c" 2>&1 || code=$?
ok "folder: Back after picking another folder plays the installed files without importing" eval '[[ "$code" == 0 && -e "$box/handed" ]] && ! grep -q "^use " "$box/q2-calls"'

rm -f "$box/handed"; touch "$box/use-fails"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" FIRSTSTART_FOLDER="$box/good" q2_drive folder >"$box/out3d" 2>&1 || code=$?
rm "$box/use-fails"
ok "folder: a failed import says why and does not start the installed copy" eval '[[ "$code" == 3 && ! -e "$box/handed" ]] && grep -q "not handed over: The disk is full" "$box/out3d"'

q2_reset
print -r -- 0 >"$box/q2-ready"
print -r -- absent >"$box/q2-free"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" q2_drive free >"$box/out4" 2>&1 || code=$?
ok "free: startFreeDemo calls use free and hands over" eval '[[ "$code" == 0 ]] && grep -qx "use free" "$box/q2-calls" && grep -qx "APPLAUNCHER_PLAY=1" "$box/handed"'

q2_reset
print -r -- 1 >"$box/q2-ready"
print -r -- depot >"$box/q2-source"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" q2_drive play >"$box/out5" 2>&1 || code=$?
ok "play: ready source hands over directly without calling use" eval '[[ "$code" == 0 ]] && ! grep -q "^use " "$box/q2-calls" && grep -qx "APPLAUNCHER_PLAY=1" "$box/handed"'

q2_reset
mkdir -p "$box/q2-logs"
print -r -- "prev-log" >"$box/q2-logs/q2-metal.log"
print -r -- "prev-flip" >"$box/q2-logs/q2-flip-trace.log"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" QOM_LOGS="$box/q2-logs" FIRSTSTART_METAL_HUD=1 FIRSTSTART_FPS=0 FIRSTSTART_DEBUG_LOGGING=1 q2_drive launch-options >"$box/out6a" 2>&1 || code=$?
ok "launch-options (HUD=1, FPS=0, Debug=1): handed over" test "$code" = 0
ok "launch-options: APPLAUNCHER_PLAY=1 and MTL_HUD_ENABLED=1" eval 'grep -qx "APPLAUNCHER_PLAY=1" "$box/handed" && grep -qx "MTL_HUD_ENABLED=1" "$box/handed"'
ok "launch-options: Q2M_FPS=0 and Q2M_FPS_IN_ARGS=1" eval 'grep -qx "Q2M_FPS=0" "$box/handed" && grep -qx "Q2M_FPS_IN_ARGS=1" "$box/handed"'
ok "launch-options: Q2M_LAUNCH_ARGS passes r_maxfps 0 and developer 1" grep -qx "Q2M_LAUNCH_ARGS=+set r_maxfps 0 +set developer 1" "$box/handed"
ok "launch-options: debug sets Q2M_STATS=250 and Q2M_FLIP_TRACE" eval 'grep -qx "Q2M_STATS=250" "$box/handed" && grep -qx "Q2M_FLIP_TRACE=$box/q2-logs/q2-flip-trace.log" "$box/handed"'
ok "launch-options: debug rotated q2-metal.log and q2-flip-trace.log" eval '[[ "$(cat "$box/q2-logs/q2-metal.log.1")" == "prev-log" && "$(cat "$box/q2-logs/q2-flip-trace.log.1")" == "prev-flip" ]]'
ok "launch-options: prefs persisted and import-config never called" eval 'grep -q "^prefs set " "$box/q2-calls" && ! grep -q "^import-config" "$box/q2-calls"'

rm -f "$box/handed"; : >"$box/q2-calls"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" MTL_HUD_ENABLED=1 Q2M_STATS=500 Q2M_FLIP_TRACE="/tmp/stale.log" FIRSTSTART_METAL_HUD=0 FIRSTSTART_FPS=125 FIRSTSTART_DEBUG_LOGGING=0 q2_drive launch-options >"$box/out6b" 2>&1 || code=$?
ok "launch-options (HUD=0, FPS=125, Debug=0): unsets HUD/debug env and passes r_maxfps 125" eval '
  [[ "$code" == 0 ]] &&
  grep -qx "MTL_HUD_ENABLED=<unset>" "$box/handed" &&
  grep -qx "Q2M_FPS=125" "$box/handed" &&
  grep -qx "Q2M_LAUNCH_ARGS=+set r_maxfps 125" "$box/handed" &&
  grep -qx "Q2M_STATS=<unset>" "$box/handed" &&
  grep -qx "Q2M_FLIP_TRACE=<unset>" "$box/handed"'

q2_reset
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" q2_drive config >"$box/out7" 2>&1 || code=$?
ok "config: explicit import, both presets, Open Folder, and Open Game Folder succeed" test "$code" = 0
ok "config: import-config and both presets called, Starter reapplied" eval '
  [[ "$(grep -c "^import-config $box/q2-old-cfg/baseq2$" "$box/q2-calls")" == 1 &&
     "$(grep -c "^apply-defaults default$" "$box/q2-calls")" == 1 &&
     "$(grep -c "^apply-defaults starter$" "$box/q2-calls")" == 2 ]]'

q2_reset
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" q2_drive collect-logs >"$box/out8" 2>&1 || code=$?
ok "collect-logs: succeeds and passes Q2M_SCREEN_LIMIT" eval '[[ "$code" == 0 && "$(cat "$box/q2-screen-limit")" == "120 8.3 16.7" ]]'

q2_reset
print -r -- 1 >"$box/q2-ready"
print -r -- 1 >"$box/q2-removable"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" q2_drive remove-depot >"$box/out9" 2>&1 || code=$?
ok "remove-depot: false keeps depot, true calls remove-depot-download and clears depot_removable" eval '
  [[ "$code" == 0 && "$(grep -c "^remove-depot-download$" "$box/q2-calls")" == 1 ]]'

q2_reset
print -r -- 1 >"$box/q2-ready"
print -r -- 1 >"$box/q2-hud"
print -r -- 125 >"$box/q2-fps"
print -r -- 1 >"$box/q2-skip"
print -r -- 1 >"$box/q2-dbg"

code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" FIRSTSTART_SKIP_EXEC=1 FIRSTSTART_OPTION_HELD=1 q2_drive skip-launcher >"$box/out10a" 2>&1 || code=$?
ok "skip-launcher: Option held prevents fast-path exec" eval '[[ "$code" == 0 && ! -e "$box/handed" ]]'

code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" FIRSTSTART_SKIP_EXEC=1 FIRSTSTART_UPDATE_PENDING=1 q2_drive skip-launcher >"$box/out10b" 2>&1 || code=$?
ok "skip-launcher: pending update prevents fast-path exec" eval '[[ "$code" == 0 && ! -e "$box/handed" ]]'

mkdir -p "$box/q2-work"
: >"$box/q2-calls"
code=0; Q2M_WORK="$box/q2-work" APPLAUNCHER_EXECUTABLE="$box/launcher" FIRSTSTART_GAME=quake2-native FIRSTSTART_SCRIPT="$box/q2-script" QUAKE_KIT_RESOURCES="$resources" FIRSTSTART_SKIP_EXEC=1 FIRSTSTART_EXPECT_NO_EXEC=1 "$bin" --drive skip-launcher >"$box/out10c" 2>&1 || code=$?
ok "skip-launcher: missing prefs.conf in Q2M_WORK short-circuits without spawning script" eval '[[ "$code" == 0 && ! -s "$box/q2-calls" ]]'

mkdir -p "$box/q2-logs"
code=0; APPLAUNCHER_EXECUTABLE="$box/launcher" QOM_LOGS="$box/q2-logs" FIRSTSTART_SKIP_EXEC=1 q2_drive skip-launcher >"$box/out10d" 2>&1 || code=$?
ok "skip-launcher: ready + skip=1 hands over immediately with saved 125 fps, HUD, and debug" eval '
  [[ "$code" == 0 ]] &&
  grep -qx "APPLAUNCHER_PLAY=1" "$box/handed" &&
  grep -qx "MTL_HUD_ENABLED=1" "$box/handed" &&
  grep -qx "Q2M_FPS=125" "$box/handed" &&
  grep -qx "Q2M_FPS_IN_ARGS=1" "$box/handed" &&
  grep -qx "Q2M_LAUNCH_ARGS=+set r_maxfps 125 +set developer 1" "$box/handed" &&
  grep -qx "Q2M_STATS=250" "$box/handed"'

e2e_home="$box/e2e-home"
e2e_work="$box/e2e-work"
e2e_logs="$box/e2e-logs"
e2e_depot="$e2e_home/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamapps/content/app_2320/depot_2321"
mkdir -p "$e2e_home" "$e2e_work" "$e2e_logs"
rm -f "$box/handed"
code=0
HOME="$e2e_home" Q2M_WORK="$e2e_work" Q2M_LOGS="$e2e_logs" QOM_LOGS="$e2e_logs" \
  Q2M_STEAM_Q2_DIR="" Q2M_PAK0_FULL=256 \
  APPLAUNCHER_EXECUTABLE="$box/launcher" \
  FIRSTSTART_GAME=quake2-native \
  FIRSTSTART_SCRIPT="${script:A}" \
  QUAKE_KIT_RESOURCES="$resources" \
  "$bin" --drive watch >"$box/out11a" 2>&1 || code=$?
ok "e2e real q2-metal.zsh: watch auto-imports synthetic depot without copying rerelease/" eval '
  [[ "$code" == 0 ]] &&
  [[ -f "$e2e_work/data/depot/baseq2/pak0.pak" ]] &&
  [[ -f "$e2e_work/data/depot/baseq2/pak2.pak" ]] &&
  [[ ! -e "$e2e_work/data/depot/rerelease" ]]'

code=0
HOME="$e2e_home" Q2M_WORK="$e2e_work" Q2M_LOGS="$e2e_logs" QOM_LOGS="$e2e_logs" \
  Q2M_STEAM_Q2_DIR="" Q2M_PAK0_FULL=256 \
  APPLAUNCHER_EXECUTABLE="$box/launcher" \
  FIRSTSTART_GAME=quake2-native \
  FIRSTSTART_SCRIPT="${script:A}" \
  QUAKE_KIT_RESOURCES="$resources" \
  "$bin" --drive play >"$box/out11b" 2>&1 || code=$?
ok "e2e real q2-metal.zsh: play hands over to launcher with default 240 fps" eval '
  [[ "$code" == 0 ]] &&
  grep -qx "APPLAUNCHER_PLAY=1" "$box/handed" &&
  grep -qx "Q2M_FPS=240" "$box/handed" &&
  grep -qx "Q2M_FPS_IN_ARGS=1" "$box/handed" &&
  grep -qx "Q2M_LAUNCH_ARGS=+set r_maxfps 240" "$box/handed"'

print -r -- "$pass passed, $failed failed"
(( failed == 0 )) || { for f in "$box"/out*; do print -r -- "--- ${f:t}"; cat "$f"; done; exit 1; }
