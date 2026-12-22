#!/bin/zsh
set -euo pipefail
here=${0:A:h}
work=${QL_WORK:-$here:h/work}
bin=${Q1M_BIN:-${Q1M_WORK:-$work/q1-metal}/bin}
bin=${bin:A}
[[ -x "$bin/ezquake" ]] || { print -u2 "Run scripts/q1-metal.zsh build first"; exit 1; }
check_idle() {
  if [[ "$(uname -s)" == Darwin ]] && pgrep -xi 'ioquakezero[.]arm64|ioquakelive[.]arm64|quakelive[.]exe|q2pro|ezquake|ironwail|openq4|wine|wine64|wineserver'; then
    exit 1
  fi
}
check_idle
box=$(mktemp -d "${TMPDIR:-/tmp}/q1m-play.XXXXXXXX")
trap 'rm -rf "$box"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
if [[ "$(uname -s)" == Darwin ]]; then
  lock=${Q1M_BUILD_LOCK:-/tmp/quake-on-mac.build.lock}
  mkdir "$lock"
  trap 'rmdir "$lock"; rm -rf "$box"' EXIT
fi
export HOME=$box/home
mkdir -p "$HOME"
game="$box/Library/Application Support/Quakes on Mac/games/quake-metal/game"
source_args=(free)
if [[ -n "${Q1M_DEPOT_DIR:-}" ]]; then
  source_args=(depot)
fi
env -u QOM_ROOT -u QOM_SHARED -u Q1M_SEED_DIR QL_WORK="$box" QL_DOWNLOADS="${QL_DOWNLOADS:-$work/downloads}" \
  QOM_GAME_DIR="$box" Q1M_GAME="$game" "$here/q1-metal.zsh" use "${source_args[@]}"
if [[ $source_args[1] == depot ]]; then
  for i in 0 1; do
    cmp "$Q1M_DEPOT_DIR/id1/PAK$i.PAK" "$game/id1/pak$i.pak"
  done
  [[ ! -e "$game/id1/gpl_maps.pk3" ]]
fi
unzip -p "$game/ezquake/ezquake.pk3" sb/sources.txt >"$box/sources"
grep -q Europe "$box/sources"
[[ -s "$game/qw/ktx.pk3" && -s "$game/qw/textures/charsets/1.png" ]]
grep -q '^hud_' "$game/qw/quakemetal-pro.cfg"
grep -qx 'exec quakemetal-pro.cfg' "$game/ezquake/configs/preset.cfg"
cat >"$game/qw/playtest.cfg" <<'CFG'
cfg_save_onquit 0
cl_warnexec 1
cl_maxfps
gl_loadlitfiles
tp_triggers 1
tp_forceTriggers 1
alias f_sbrefreshdone "sb_pingsdump; botmatch"
alias f_spawn "exec botcheck.cfg"
sb_sourcesupdate
CFG
{
  repeat 40 print wait
  print status
  print removebot
  repeat 10 print wait
  print 'botskill 9'
  repeat 10 print wait
  print addbot
  repeat 20 print wait
  print status
  print quit
} >"$game/qw/botcheck.cfg"
cd "$game"
check_idle
SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy Q1M_OFFSCREEN=1 Q1M_EXEC_ON_FRAME1="exec playtest.cfg" \
  python3 -c 'import subprocess,sys; subprocess.run(sys.argv[1:], check=True, timeout=90)' \
  "$bin/ezquake" -basedir "$game" -nosound +set vid_fullscreen 0 +set cl_onload console \
  +set cl_confirmquit 0 +cl_maxfps 0 -condebug
log=qw/qconsole.log
grep -aF "quake-metal/game/qw/ktx.pk3/server.cfg" "$log"
if grep -aE "games/quake/|Can.t register variable|texture sizes bigger than" "$log"; then exit 1; fi
bytes=$(wc -c <"$HOME/.ezquake/servers_data")
[[ $bytes -gt 20 ]]
grep -a -A1 '^cl_maxfps ' "$log" | grep -q 'current value is "0"'
grep -a -A1 '^gl_loadlitfiles ' "$log" | grep -q 'current value is "0"'
grep -aq 'protocol: UDP' "$log"
grep -aEq '^[0-9.]+:[0-9]+ [0-9]+$' "$log"
grep -aq 'Loading vm file qwprogs.qvm' "$log"
grep -aq 'left the game' "$log"
grep -aq 'bot skill changed to "9"' "$log"
[[ $(grep -ac ' 0\.0\.0\.0 ' "$log") == 2 ]]
print "Server discovery ($bytes bytes cached) and local KTX bot match passed"
